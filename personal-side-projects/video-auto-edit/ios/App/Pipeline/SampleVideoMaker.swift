import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// AVFoundation の書き込みの部品(Sendable ではない)を、requestMediaDataWhenReady の閉包に渡すための入れ物。
/// 安全な理由: 各入力(と adaptor)は、その入力に渡した直列のキューの中だけで使う。writer は両方のキューから status・error を
/// 読むだけ(AVAssetWriter の決まった使い方)。finishWriting / cancelWriting は、両方のキューが終わった(DispatchGroup)後に 1 か所で呼ぶ
struct WriterParts: @unchecked Sendable {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
}

/// 映像の入力と、その入力の画素の入れ物(adaptor)。WriterParts と同じ決まりで使う
struct VideoWriterParts: @unchecked Sendable {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
}

/// 映像と音をコードで描いて、動画ファイルに書く(サンプル動画・テスト用。第三者の素材は使わない)
enum MovieWriter {
    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var v: T
        init(_ v: T) { self.v = v }
        var value: T {
            get { lock.lock(); defer { lock.unlock() }; return v }
            set { lock.lock(); v = newValue; lock.unlock() }
        }
    }

    /// draw: (左上が原点の描画先, フレーム番号, 秒)。audio: (標本の番号) → -1〜1(nil なら音なし)。
    /// creationDate は撮影日時のメタデータ(com.apple.quicktime.creationdate)
    static func write(to url: URL, width: Int, height: Int, seconds: Double, fps: Int = 30, creationDate: String? = nil,
                      sampleRate: Double = 44100, audio: (@Sendable (Int) -> Float)? = nil,
                      draw: @escaping @Sendable (CGContext, Int, Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        if let creationDate {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataCreationDate
            item.value = creationDate as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            writer.metadata = [item]
        }
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        vin.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vin, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(vin)
        var ain: AVAssetWriterInput?
        var fmt: CMAudioFormatDescription?
        if audio != nil {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: sampleRate, AVEncoderBitRateKey: 96000,
            ])
            a.expectsMediaDataInRealTime = false
            writer.add(a)
            ain = a
            var asbd = AudioStreamBasicDescription(
                mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                           magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        }
        guard writer.startWriting() else { throw writer.error ?? VAEError.renderFailed("動画を作れません") }
        writer.startSession(atSourceTime: .zero)

        // 映像と音は別々のキューで、書き込み側の準備ができたときに渡す(片方が相手を待って止まらないように)
        let frames = Int(seconds * Double(fps))
        let totalAudio = Int(seconds * sampleRate)
        let group = DispatchGroup()
        let failure = Box<Error?>(nil)

        group.enter()
        let videoDone = Box(false)
        let next = Box(0)
        let parts = VideoWriterParts(writer: writer, input: vin, adaptor: adaptor)
        vin.requestMediaDataWhenReady(on: DispatchQueue(label: "moviewriter.video")) {
            let (writer, vin, adaptor) = (parts.writer, parts.input, parts.adaptor)
            guard !videoDone.value else { return }
            while vin.isReadyForMoreMediaData {
                let f = next.value
                var err: Error?
                if f < frames, writer.status == .writing {
                    var pbOut: CVPixelBuffer?
                    if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut) }
                    if let pb = pbOut {
                        render(pb, frame: f, t: Double(f) / Double(fps), draw: draw)
                        if adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) {
                            next.value = f + 1
                            continue
                        }
                        err = writer.error ?? VAEError.renderFailed("映像を書けません")
                    } else {
                        err = VAEError.renderFailed("映像の準備に失敗")
                    }
                } else if writer.status != .writing {
                    err = writer.error ?? VAEError.renderFailed("書き込みが止まりました")
                }
                if let err { failure.value = err }
                videoDone.value = true
                vin.markAsFinished()
                group.leave()
                return
            }
        }

        if let ain, let fmt, let audio {
            group.enter()
            let audioDone = Box(false)
            let pos = Box(0)
            let chunk = 4410
            let audioParts = WriterParts(writer: writer, input: ain)
            ain.requestMediaDataWhenReady(on: DispatchQueue(label: "moviewriter.audio")) {
                let (writer, ain) = (audioParts.writer, audioParts.input)
                guard !audioDone.value else { return }
                while ain.isReadyForMoreMediaData {
                    let p = pos.value
                    if p < totalAudio, writer.status == .writing {
                        let n = min(chunk, totalAudio - p)
                        let samples = (0..<n).map { max(-1, min(1, audio(p + $0))) }
                        if let sb = audioBuffer(samples, start: p, sampleRate: sampleRate, format: fmt), ain.append(sb) {
                            pos.value = p + n
                            continue
                        }
                        failure.value = writer.error ?? VAEError.renderFailed("音を書けません")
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
        if writer.status != .completed { throw writer.error ?? VAEError.renderFailed("動画を書き終えられません") }
    }

    static func render(_ pb: CVPixelBuffer, frame: Int, t: Double, draw: (CGContext, Int, Double) -> Void) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        ctx.translateBy(x: 0, y: CGFloat(CVPixelBufferGetHeight(pb)))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, frame, t)
    }

    static func audioBuffer(_ samples: [Float], start: Int, sampleRate: Double, format: CMAudioFormatDescription) -> CMSampleBuffer? {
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
}

/// 「サンプル動画で試す」の動画。景色をコードで描き、環境音もコードで作る(撮影した映像・他人の素材は使わない)。
/// 審査やお試しで、写真に動画が無い端末でもアプリを試せるようにする
enum SampleVideoMaker {
    enum Scene: Int, CaseIterable, Sendable {
        case seaSunset, park, nightCity

        var name: String {
            switch self {
            case .seaSunset: return "サンプル(海の夕暮れ)"
            case .park: return "サンプル(公園)"
            case .nightCity: return "サンプル(夜の街)"
            }
        }
    }

    /// 撮影日時の文字列(端末の時差つき)。サンプルは「今日」撮ったことにする
    static func creationString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f.string(from: date)
    }

    /// サンプル動画を dir に作る。戻り値: (ファイル, 名前)
    static func make(in dir: URL, width: Int = 960, height: Int = 540, seconds: Double = 7,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> [(URL, String)] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [(URL, String)] = []
        let now = Date()
        for scene in Scene.allCases {
            try Task.checkCancellation()
            let url = dir.appendingPathComponent("sample-\(scene.rawValue).mov")
            let w = Double(width), h = Double(height)
            try await MovieWriter.write(
                to: url, width: width, height: height, seconds: seconds,
                creationDate: creationString(now.addingTimeInterval(Double(scene.rawValue - 3) * 1800)),
                audio: { i in ambience(scene, i) },
                draw: { ctx, _, t in draw(scene, ctx, w: w, h: h, t: t) })
            out.append((url, scene.name))
            progress(Double(out.count) / Double(Scene.allCases.count))
        }
        return out
    }

    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    static func gradient(_ ctx: CGContext, _ top: CGColor, _ bottom: CGColor, y0: Double, y1: Double) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray,
                                 locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: -10, y: y0, width: 100_000, height: y1 - y0))
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
        ctx.restoreGState()
    }

    /// 決まった乱数(毎回同じ絵・同じ音)
    static func hash(_ x: Int) -> Double {
        var v = UInt64(truncatingIfNeeded: x) &* 0x9E3779B97F4A7C15
        v ^= v >> 31
        v = v &* 0xBF58476D1CE4E5B9
        v ^= v >> 29
        return Double(v % 1_000_000) / 1_000_000
    }

    static func draw(_ scene: Scene, _ ctx: CGContext, w: Double, h: Double, t: Double) {
        switch scene {
        case .seaSunset:
            gradient(ctx, rgb(0.98, 0.55, 0.30), rgb(0.55, 0.30, 0.55), y0: 0, y1: h * 0.62)
            let sunY = h * (0.30 + 0.025 * t)                          // 沈んでいく太陽
            ctx.setFillColor(rgb(1.0, 0.86, 0.55))
            ctx.fillEllipse(in: CGRect(x: w * 0.62, y: sunY, width: h * 0.16, height: h * 0.16))
            gradient(ctx, rgb(0.20, 0.25, 0.45), rgb(0.08, 0.12, 0.30), y0: h * 0.62, y1: h)
            for k in 0..<14 {                                         // 波のきらめき
                let y = h * 0.64 + Double(k) * h * 0.026
                ctx.setStrokeColor(rgb(1.0, 0.75, 0.5, 0.35 + 0.3 * hash(k)))
                ctx.setLineWidth(CGFloat(1.5 + Double(k) * 0.15))
                ctx.beginPath()
                var x = 0.0
                while x <= w {
                    let yy = y + 3 * sin(x / (30 + Double(k) * 4) + t * (1.2 + 0.1 * Double(k)))
                    if x == 0 { ctx.move(to: CGPoint(x: x, y: yy)) } else { ctx.addLine(to: CGPoint(x: x, y: yy)) }
                    x += 8
                }
                ctx.strokePath()
            }
            for k in 0..<3 {                                          // 飛んでいく鳥
                let x = (w * (0.1 + 0.2 * Double(k)) + t * w * 0.05).truncatingRemainder(dividingBy: w)
                let y = h * (0.18 + 0.05 * Double(k)) + 4 * sin(t * 3 + Double(k))
                ctx.setStrokeColor(rgb(0.15, 0.1, 0.2))
                ctx.setLineWidth(2)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x - 10, y: y - 4 * sin(t * 8)))
                ctx.addLine(to: CGPoint(x: x, y: y))
                ctx.addLine(to: CGPoint(x: x + 10, y: y - 4 * sin(t * 8)))
                ctx.strokePath()
            }
        case .park:
            gradient(ctx, rgb(0.35, 0.62, 0.95), rgb(0.75, 0.88, 1.0), y0: 0, y1: h * 0.6)
            for k in 0..<4 {                                          // 流れる雲
                let x = (w * hash(k + 10) + t * w * (0.02 + 0.01 * Double(k))).truncatingRemainder(dividingBy: w * 1.2) - w * 0.1
                let y = h * (0.08 + 0.08 * Double(k))
                ctx.setFillColor(rgb(1, 1, 1, 0.9))
                for j in 0..<3 {
                    ctx.fillEllipse(in: CGRect(x: x + Double(j) * h * 0.07, y: y - Double(j % 2) * h * 0.03, width: h * 0.14, height: h * 0.08))
                }
            }
            ctx.setFillColor(rgb(0.30, 0.62, 0.28))
            ctx.fillEllipse(in: CGRect(x: -w * 0.2, y: h * 0.52, width: w * 0.9, height: h * 0.6))
            ctx.setFillColor(rgb(0.24, 0.55, 0.25))
            ctx.fillEllipse(in: CGRect(x: w * 0.35, y: h * 0.56, width: w * 0.9, height: h * 0.6))
            for k in 0..<7 {                                          // 木
                let x = w * (0.05 + 0.14 * Double(k)), y = h * (0.50 + 0.04 * hash(k))
                ctx.setFillColor(rgb(0.42, 0.28, 0.16))
                ctx.fill(CGRect(x: x + h * 0.03, y: y + h * 0.08, width: h * 0.025, height: h * 0.12))
                ctx.setFillColor(rgb(0.12 + 0.1 * hash(k + 3), 0.45 + 0.15 * hash(k + 5), 0.18))
                let sway = 2 * sin(t * 1.5 + Double(k))
                ctx.fillEllipse(in: CGRect(x: x + sway, y: y - h * 0.02, width: h * 0.09, height: h * 0.12))
            }
            for k in 0..<40 {                                         // 花
                let x = w * hash(k * 7 + 1), y = h * (0.75 + 0.22 * hash(k * 7 + 2))
                ctx.setFillColor(rgb(1, 0.5 + 0.5 * hash(k), 0.6 * hash(k + 9)))
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: 6, height: 6))
            }
            let bx = w * (0.15 + 0.7 * (0.5 + 0.5 * sin(t * 0.9)))     // 弾むボール
            let by = h * 0.80 - abs(sin(t * 3.0)) * h * 0.2
            ctx.setFillColor(rgb(0.95, 0.3, 0.25))
            ctx.fillEllipse(in: CGRect(x: bx, y: by, width: h * 0.06, height: h * 0.06))
        case .nightCity:
            gradient(ctx, rgb(0.10, 0.12, 0.35), rgb(0.35, 0.25, 0.45), y0: 0, y1: h * 0.7)
            for k in 0..<60 {                                         // 星
                ctx.setFillColor(rgb(1, 1, 0.9, 0.4 + 0.6 * abs(sin(t * 2 + Double(k)))))
                ctx.fillEllipse(in: CGRect(x: w * hash(k + 100), y: h * 0.35 * hash(k + 200), width: 2.5, height: 2.5))
            }
            for k in 0..<12 {                                         // ビルと窓
                let bw = w * (0.06 + 0.04 * hash(k + 300)), x = w * Double(k) / 12
                let top = h * (0.25 + 0.3 * hash(k + 400))
                ctx.setFillColor(rgb(0.16, 0.16, 0.26))
                ctx.fill(CGRect(x: x, y: top, width: bw, height: h - top))
                var yy = top + 8
                var r = 0
                while yy < h * 0.85 {
                    var xx = x + 6
                    var c = 0
                    while xx < x + bw - 8 {
                        let on = hash(k * 1000 + r * 37 + c + Int(t * 0.8) * 7) > 0.45
                        ctx.setFillColor(on ? rgb(1.0, 0.85, 0.45) : rgb(0.22, 0.22, 0.32))
                        ctx.fill(CGRect(x: xx, y: yy, width: 6, height: 8))
                        xx += 12
                        c += 1
                    }
                    yy += 16
                    r += 1
                }
            }
            ctx.setFillColor(rgb(0.25, 0.25, 0.3))
            ctx.fill(CGRect(x: 0, y: h * 0.85, width: w, height: h * 0.15))
            for k in 0..<5 {                                          // 走る車の光
                let x = (t * w * (0.15 + 0.05 * Double(k)) + w * hash(k + 500)).truncatingRemainder(dividingBy: w + 40) - 20
                ctx.setFillColor(k % 2 == 0 ? rgb(1, 0.95, 0.7) : rgb(1, 0.2, 0.2))
                ctx.fillEllipse(in: CGRect(x: x, y: h * (0.88 + 0.03 * Double(k % 3)), width: 14, height: 6))
            }
        }
    }

    /// 環境音(コードで合成。音量は小さめ)
    static func ambience(_ scene: Scene, _ i: Int) -> Float {
        let t = Double(i) / 44100
        let noise = hash(i &* 31 &+ scene.rawValue) * 2 - 1
        switch scene {
        case .seaSunset:                                              // 寄せては返す波
            let swell = 0.5 + 0.5 * sin(2 * Double.pi * t / 3.5)
            return Float(0.18 * noise * (0.3 + 0.7 * swell))
        case .park:                                                   // 鳥のさえずり + 風
            let chirpPhase = t.truncatingRemainder(dividingBy: 1.3)
            var v = 0.04 * noise
            if chirpPhase < 0.12 {
                let f = 2800 + 1600 * chirpPhase / 0.12
                v += 0.12 * sin(2 * Double.pi * f * t) * sin(Double.pi * chirpPhase / 0.12)
            }
            return Float(v)
        case .nightCity:                                              // 低い街のざわめき
            return Float(0.06 * noise + 0.05 * sin(2 * Double.pi * 70 * t) + 0.02 * sin(2 * Double.pi * 140 * t))
        }
    }
}
