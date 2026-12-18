import AVFoundation
import CoreMedia
import Foundation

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
    }

    /// 縦持ちで撮った動画の回転(iPhone と同じ。画素は横長で、表示で 90° 回す)
    static func portraitTransform(bufferHeight h: Int) -> CGAffineTransform {
        CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0)
    }

    static func write(to url: URL, width: Int, height: Int, seconds: Double, fps: Int = 30, pattern: Pattern,
                      transform: CGAffineTransform = .identity, toneHz: Double? = nil) async throws {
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
        vin.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.video")) {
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
                            if adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) {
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
            ain.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.audio")) {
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
