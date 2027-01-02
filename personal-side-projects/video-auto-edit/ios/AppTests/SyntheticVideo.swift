import AVFoundation
import CoreMedia
import Foundation
@testable import AIVideoEdit

/// 別々のキューから触る値の入れ物
final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}

/// テストの中で作る合成の動画(実際の動画・音声ファイルはリポジトリに入れない)
enum SyntheticVideo {
    enum Pattern {
        /// 色の違う場面(seed で色が変わる)。細かい格子(鮮明さ)と動く四角(動き)を入れる
        case scene(seed: Int)
        /// 真っ黒(使えない映像)
        case black
        /// 左半分が赤・右半分が青(縦持ちの回転の確認用。縦に表示すると上が赤・下が青になる)
        case leftRedRightBlue
        /// 横の真ん中(30〜70%)が緑、外側が赤紫(SNS の切り抜きの確認用。真ん中を縦いっぱいに切り抜けば全面が緑)
        case centerBand
    }

    /// 縦持ちで撮った動画の回転(iPhone と同じ。画素は横長で、表示で 90° 回す)
    static func portraitTransform(bufferHeight h: Int) -> CGAffineTransform {
        CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0)
    }

    static func write(to url: URL, width: Int, height: Int, seconds: Double, fps: Int = 30, pattern: Pattern,
                      transform: CGAffineTransform = .identity, toneHz: Double? = nil, startOffset: Double = 0) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        vin.expectsMediaDataInRealTime = false
        vin.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vin, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(vin)
        let sr = 44100.0
        var ain: AVAssetWriterInput?
        var fmt: CMAudioFormatDescription?
        if toneHz != nil {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: sr, AVEncoderBitRateKey: 64000,
            ])
            a.expectsMediaDataInRealTime = false
            writer.add(a)
            ain = a
            var asbd = AudioStreamBasicDescription(
                mSampleRate: sr, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                           magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        }
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "SyntheticVideo", code: 1) }
        writer.startSession(atSourceTime: .zero)

        // 映像と音を別々のキューで、書き込み側の準備ができたときに渡す(Apple の推奨のやり方。
        // 1 つのループで両方を待つと、片方の入力が相手を待って止まることがある)
        let frames = Int(seconds * Double(fps))
        let totalAudio = Int(seconds * sr)
        let chunk = 4410
        let group = DispatchGroup()
        let failure = Locked<Error?>(nil)

        group.enter()
        let videoDone = Locked(false)
        let next = Locked(0)                 // 次に書く映像のフレーム
        let parts = VideoWriterParts(writer: writer, input: vin, adaptor: adaptor)
        vin.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.video")) {
            let (writer, vin, adaptor) = (parts.writer, parts.input, parts.adaptor)
            guard !videoDone.value else { return }
            while vin.isReadyForMoreMediaData {
                var err: Error?
                let f = next.value
                if f < frames, writer.status == .writing {
                    if let pool = adaptor.pixelBufferPool {
                        var pbOut: CVPixelBuffer?
                        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
                        if let pb = pbOut {
                            draw(pb, frame: f, pattern: pattern)
                            // startOffset: 映像が少し遅れて始まる動画(最初のコマの時刻が 0 より後)
                            let pts = CMTimeAdd(CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)),
                                                CMTime(seconds: startOffset, preferredTimescale: 600))
                            if adaptor.append(pb, withPresentationTime: pts) {
                                next.value = f + 1
                                continue
                            }
                            err = writer.error ?? NSError(domain: "SyntheticVideo", code: 6)
                        } else { err = NSError(domain: "SyntheticVideo", code: 4) }
                    } else { err = NSError(domain: "SyntheticVideo", code: 3) }
                } else if writer.status != .writing {
                    err = writer.error ?? NSError(domain: "SyntheticVideo", code: 7)
                }
                if let err { failure.value = err }
                videoDone.value = true
                vin.markAsFinished()
                group.leave()
                return
            }
        }

        if let ain, let fmt, let hz = toneHz {
            group.enter()
            let audioDone = Locked(false)
            let pos = Locked(0)              // 次に書く音のサンプル位置
            let audioParts = WriterParts(writer: writer, input: ain)
            ain.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.audio")) {
                let (writer, ain) = (audioParts.writer, audioParts.input)
                guard !audioDone.value else { return }
                while ain.isReadyForMoreMediaData {
                    let audioPos = pos.value
                    if audioPos < totalAudio, writer.status == .writing {
                        let n = min(chunk, totalAudio - audioPos)
                        let samples = (0..<n).map { Float(0.3 * sin(2 * Double.pi * hz * Double(audioPos + $0) / sr)) }
                        if let sb = makeAudioBuffer(samples, start: audioPos, sampleRate: sr, format: fmt), ain.append(sb) {
                            pos.value = audioPos + n
                            continue
                        }
                        failure.value = writer.error ?? NSError(domain: "SyntheticVideo", code: 8)
                    }
                    audioDone.value = true
                    ain.markAsFinished()
                    group.leave()
                    return
                }
            }
        }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { c.resume() }
        }
        if let err = failure.value {
            writer.cancelWriting()
            throw err
        }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? NSError(domain: "SyntheticVideo", code: 5) }
    }

    static func makeAudioBuffer(_ samples: [Float], start: Int, sampleRate: Double, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let bytes = samples.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let st = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard st == noErr else { return nil }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: samples.count,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sb)
        return sb
    }

    static func draw(_ pb: CVPixelBuffer, frame: Int, pattern: Pattern) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        let box = (x: (frame * 3) % max(1, w - h / 4), y: h / 3, size: h / 4)
        for y in 0..<h {
            for x in 0..<w {
                var (r, g, b): (Int, Int, Int)
                switch pattern {
                case .black:
                    (r, g, b) = (0, 0, 0)
                case .scene(let seed):
                    let hues = [(200, 120, 60), (60, 140, 210), (90, 190, 90), (210, 190, 80)]
                    let c = hues[seed % hues.count]
                    let shade = 0.75 + 0.25 * Double(y) / Double(h)
                    (r, g, b) = (Int(Double(c.0) * shade), Int(Double(c.1) * shade), Int(Double(c.2) * shade))
                    if (x / 6 + y / 6) % 2 == 0 { (r, g, b) = (r * 3 / 4, g * 3 / 4, b * 3 / 4) }     // 細かい格子(鮮明さ)
                case .leftRedRightBlue:
                    (r, g, b) = x < w / 2 ? (230, 60, 60) : (60, 60, 230)
                    if x % 16 == 0 || y % 16 == 0 { (r, g, b) = (r * 2 / 3, g * 2 / 3, b * 2 / 3) }
                case .centerBand:
                    (r, g, b) = x >= w * 3 / 10 && x < w * 7 / 10 ? (50, 200, 70) : (210, 50, 200)
                    if x % 16 == 0 || y % 16 == 0 { (r, g, b) = (r * 2 / 3, g * 2 / 3, b * 2 / 3) }
                }
                if case .scene = pattern, x >= box.x && x < box.x + box.size && y >= box.y && y < box.y + box.size {
                    (r, g, b) = (245, 245, 245)                                                      // 動く白い四角
                }
                let i = y * bpr + x * 4
                p[i] = UInt8(clamping: b)
                p[i + 1] = UInt8(clamping: g)
                p[i + 2] = UInt8(clamping: r)
                p[i + 3] = 255
            }
        }
    }
}

/// 10 bit の HLG(HDR)の HEVC 動画。iPhone で HDR 撮影した動画の代わり(左半分が赤・右半分が青)。
/// シミュレーターで HEVC の 10 bit を書けないときは false を返す(そのときは実機だけで確かめる)
enum HLGVideo {
    static func write(to url: URL, width: Int, height: Int, seconds: Double, fps: Int = 30) async throws -> Bool {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel"],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { return false }
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        vin.expectsMediaDataInRealTime = false
        let fmt = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vin, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: fmt,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(vin) else { return false }
        writer.add(vin)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * Double(fps))
        for f in 0..<frames {
            while !vin.isReadyForMoreMediaData {
                if writer.status != .writing { return false }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { return false }
            fill(pb, frame: f)
            CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else { return false }
        }
        vin.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    /// BT.2020 の Y'CbCr(10 bit、狭い範囲)。値は 16 bit の上位 10 bit に入れる
    static func yuv(_ r: Double, _ g: Double, _ b: Double) -> (y: UInt16, cb: UInt16, cr: UInt16) {
        let y = 0.2627 * r + 0.6780 * g + 0.0593 * b
        let cb = (b - y) / 1.8814, cr = (r - y) / 1.4746
        func q(_ v: Double) -> UInt16 { UInt16(max(0, min(1023, v.rounded()))) << 6 }
        return (q(64 + 876 * y), q(512 + 896 * cb), q(512 + 896 * cr))
    }

    static func fill(_ pb: CVPixelBuffer, frame: Int) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let red = yuv(0.75, 0.25, 0.25), blue = yuv(0.25, 0.25, 0.75), line = yuv(0.45, 0.45, 0.45)
        let box = (x: (frame * 3) % max(1, w / 2), y: h / 3, size: h / 4)
        if let yb = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            for y in 0..<h {
                let row = (yb + y * bpr).assumingMemoryBound(to: UInt16.self)
                for x in 0..<w {
                    var v = x < w / 2 ? red.y : blue.y
                    if x % 16 == 0 || y % 16 == 0 { v = line.y }                       // 格子(鮮明さ)
                    if x >= box.x && x < box.x + box.size && y >= box.y && y < box.y + box.size { v = line.y }   // 動く四角
                    row[x] = v
                }
            }
        }
        if let cb = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            for y in 0..<(h / 2) {
                let row = (cb + y * bpr).assumingMemoryBound(to: UInt16.self)
                for x in 0..<(w / 2) {
                    let c = 2 * x < w / 2 ? red : blue
                    row[2 * x] = c.cb
                    row[2 * x + 1] = c.cr
                }
            }
        }
    }
}
