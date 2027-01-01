import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO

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

/// 「サンプル動画で試す」の動画。景色はコードで作った絵を手持ちのカメラのように動かして描き、環境音もコードで作る
/// (撮影した映像・他人の素材は使わない)。
/// 審査やお試しで、写真に動画が無い端末でもアプリを試せるようにする
enum SampleVideoMaker {
    enum Scene: Int, CaseIterable, Sendable {
        case seaSunset, park, nightCity

        var name: String {
            switch self {
            case .seaSunset: return "海の夕暮れ"
            case .park: return "公園"
            case .nightCity: return "夜の街"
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
    /// now: 撮影日時の基準(既定は今。テストでは日付で字の形が変わらないように決めた日を渡す)
    static func make(in dir: URL, width: Int = 960, height: Int = 540, seconds: Double = 7, now: Date = Date(),
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> [(URL, String)] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [(URL, String)] = []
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

    // MARK: - 景色の描き方
    //
    // 動かない絵(空・海・芝生・街の光のぼけ)は tools/sample_plates.py がコードで作った 1600×1000 の絵(App/SampleScenes、
    // 写真・他人の素材は使っていない)。動く部分はここで描く: 手持ちのゆれ・ゆっくり寄る・露出のゆらぎ・周辺減光・粒状感、
    // 海は波(3 つの時刻の絵を順に重ねる)と寄せる泡、公園は手前の葉のゆれと木もれ日のちらつき、夜の街は走る車の光のぼけ

    /// 絵の大きさ(板の座標。左上が原点)
    static let plateW = 1600.0, plateH = 1000.0
    /// 海の絵の中の、動く海の帯と泡の帯の行(tools/sample_plates.py の書き出しと同じ)
    static let seaRows: ClosedRange<Double> = 512...775
    static let foamTop = 695.0
    /// 夕暮れの太陽の真ん中(板の上の位置。幅・高さに対する割合)
    static let sunsetSun = (x: 0.66, y: 0.43)

    /// 手持ちのカメラ(秒 t の、ずれ(出力の画素)・回転(ラジアン)・寄り(倍))。場面ごとに揺れ方を変える
    static func camera(_ scene: Scene, w: Double, t: Double) -> (dx: Double, dy: Double, rot: Double, zoom: Double) {
        let ph = [0.0, 1.7, 3.1][scene.rawValue]
        let a = 0.0035 * w
        let tau = 2 * Double.pi
        let dx = a * (0.6 * sin(tau * 0.23 * t + ph) + 0.3 * sin(tau * 0.61 * t + 2 * ph) + 0.1 * sin(tau * 1.37 * t + 3 * ph))
        let dy = a * (0.6 * sin(tau * 0.19 * t + ph + 1) + 0.3 * sin(tau * 0.71 * t + ph + 2) + 0.1 * sin(tau * 1.53 * t + ph))
        let rot = 0.0025 * (0.7 * sin(tau * 0.17 * t + ph) + 0.3 * sin(tau * 0.53 * t + 2 * ph))
        return (dx, dy, rot, 1.06 + 0.012 * min(t, 7) / 7)
    }

    /// 夕暮れの太陽の、コマの上の横の位置(0〜1)。見本の切り抜き(SampleFrames.sunsetFocusX)に使う
    static func sunsetSunX(w: Double, h: Double, t: Double) -> Double {
        let cam = camera(.seaSunset, w: w, t: t)
        let sc = max(w / plateW, h / plateH) * cam.zoom
        let px = (sunsetSun.x - 0.5) * plateW * sc, py = (sunsetSun.y - 0.5) * plateH * sc
        return (w / 2 + cam.dx + px * cos(cam.rot) - py * sin(cam.rot)) / w
    }

    static func draw(_ scene: Scene, _ ctx: CGContext, w: Double, h: Double, t: Double) {
        let art = SampleArt.shared
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .medium
        // 手持ちのカメラ: 出力の真ん中に板の真ん中を置き、ずらして・回して・寄る(板が画面を必ず覆う大きさ)
        let cam = camera(scene, w: w, t: t)
        let sc = max(w / plateW, h / plateH) * cam.zoom
        ctx.translateBy(x: w / 2 + cam.dx, y: h / 2 + cam.dy)
        ctx.rotate(by: cam.rot)
        ctx.scaleBy(x: sc, y: sc)
        ctx.translateBy(x: -plateW / 2, y: -plateH / 2)
        let full = CGRect(x: 0, y: 0, width: plateW, height: plateH)
        let tau = 2 * Double.pi
        switch scene {
        case .seaSunset:
            drawImage(art.sea, in: full, ctx)
            // 波: 3 つの時刻の海を 0.6 秒ごとに重ねて移る(きらめきが瞬き、波が動いて見える)
            if art.seaWater.count == 3 {
                let rows = CGRect(x: 0, y: seaRows.lowerBound, width: plateW, height: seaRows.upperBound - seaRows.lowerBound)
                let step = t / 0.6
                let i = Int(step) % 3
                let f = smooth(step - floor(step))
                drawImage(art.seaWater[i], in: rows, ctx)
                ctx.setAlpha(CGFloat(f))
                drawImage(art.seaWater[(i + 1) % 3], in: rows, ctx)
                ctx.setAlpha(1)
            }
            // 寄せては返す泡(6.5 秒で 1 往復)
            if let foam = art.seaFoam {
                let y = foamTop + 7 * sin(tau * t / 6.5)
                drawImage(foam, in: CGRect(x: 0, y: y, width: plateW, height: Double(foam.height)), ctx)
            }
        case .park:
            drawImage(art.park, in: full, ctx)
            // 手前の葉(ぼけている)は風でゆれる。葉のすき間の日差しがちらつく
            let sway = (x: 4 * sin(tau * 0.37 * t), y: 2 * sin(tau * 0.29 * t + 1))
            drawImage(art.parkLeaves, in: full.offsetBy(dx: sway.x, dy: sway.y), ctx)
            let flicker = 0.05 + 0.05 * sin(tau * 0.9 * t) * sin(tau * 0.37 * t + 0.5)
            radialGlow(ctx, center: CGPoint(x: 0.80 * plateW, y: 0.05 * plateH), radius: 380,
                       color: (1, 0.98, 0.9), alpha: max(0, flicker))
        case .nightCity:
            drawImage(art.night, in: full, ctx)
            // 走る車のライト(ピントは窓の雨つぶ = 外の光は丸くぼける)。濡れた道に映る光も
            ctx.setBlendMode(.plusLighter)
            let k = 2 * tan(0.36)
            let cars: [(x: Double, z0: Double, v: Double, red: Bool)] = [(-6.0, 140, -16, false), (-2.4, 14, 9, true)]
            for car in cars {
                let z = max(6, car.z0 + car.v * t)
                for side in [-0.8, 0.8] {
                    let px = (0.40 + (car.x + side) / (z * 1.6 * k)) * plateW
                    let py = (0.52 + 0.8 / (z * k)) * plateH
                    let r = 15 + 60 / z
                    let g = (car.red ? 0.5 : 0.9) * min(1, 30 / z)
                    let img = car.red ? art.bokehRed : art.bokehWhite
                    ctx.setAlpha(CGFloat(g))
                    drawImage(img, in: CGRect(x: px - r, y: py - r, width: 2 * r, height: 2 * r), ctx)
                    ctx.setAlpha(CGFloat(g * 0.25))
                    let ry = py + 2.2 / (z * k) * plateH
                    drawImage(img, in: CGRect(x: px - r, y: ry - r, width: 2 * r, height: 2 * r), ctx)
                }
            }
            ctx.setAlpha(1)
            ctx.setBlendMode(.normal)
        }
        ctx.restoreGState()

        // ここからは画面に付いたもの(カメラの揺れで動かない): 露出のゆらぎ・周辺減光・粒状感
        let ph = [0.0, 1.7, 3.1][scene.rawValue]
        let exposure = 0.03 + 0.03 * sin(tau * 0.21 * t + ph)
        ctx.setFillColor(CGColor(gray: 0, alpha: CGFloat(exposure)))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        vignette(ctx, w: w, h: h, strength: [0.30, 0.25, 0.35][scene.rawValue])
        grain(ctx, w: w, h: h, frame: Int((t * 30).rounded()), scene: scene)
    }

    static func smooth(_ x: Double) -> Double {
        let v = min(1, max(0, x))
        return v * v * (3 - 2 * v)
    }

    /// 左上が原点の描画先に、絵を上下を正しく置く
    static func drawImage(_ img: CGImage?, in rect: CGRect, _ ctx: CGContext) {
        guard let img else { return }
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    static func radialGlow(_ ctx: CGContext, center: CGPoint, radius: Double, color: (Double, Double, Double), alpha: Double) {
        guard alpha > 0, let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: [rgb(color.0, color.1, color.2, alpha), rgb(color.0, color.1, color.2, 0)] as CFArray,
                                            locations: [0, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(radius), options: [])
    }

    /// レンズの周辺減光(四隅が暗い)
    static func vignette(_ ctx: CGContext, w: Double, h: Double, strength: Double) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [rgb(0, 0, 0, 0), rgb(0, 0, 0, 0), rgb(0, 0, 0, strength * 0.45), rgb(0, 0, 0, strength)] as CFArray,
                                 locations: [0, 0.45, 0.75, 1]) else { return }
        ctx.saveGState()
        ctx.translateBy(x: w / 2, y: h / 2)
        ctx.scaleBy(x: 1, y: h / w)
        let r = CGFloat(w / 2 * 2.0.squareRoot())
        ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// 撮像素子のざらつき(1 コマごとに違う模様。1 画素の細かさ。夜は強く、暗い所にも出す)
    static func grain(_ ctx: CGContext, w: Double, h: Double, frame: Int, scene: Scene) {
        let tiles = SampleArt.shared.grain
        guard !tiles.isEmpty else { return }
        let t = ctx.userSpaceToDeviceSpaceTransform
        let deviceScale = max(1, (t.a * t.a + t.b * t.b).squareRoot())
        let size = Double(SampleArt.grainSize) / deviceScale
        let ox = -size * hash(frame &* 7 &+ 1), oy = -size * hash(frame &* 13 &+ 5)
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setBlendMode(.overlay)
        ctx.setAlpha(CGFloat([0.10, 0.08, 0.20][scene.rawValue]))
        ctx.draw(tiles[frame % tiles.count], in: CGRect(x: ox, y: oy, width: size, height: size), byTiling: true)
        if scene == .nightCity {
            ctx.setBlendMode(.screen)
            ctx.setAlpha(0.05)
            ctx.draw(tiles[(frame + 2) % tiles.count], in: CGRect(x: oy, y: ox, width: size, height: size), byTiling: true)
        }
        ctx.restoreGState()
    }

    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    /// 決まった乱数(毎回同じ絵・同じ音)
    static func hash(_ x: Int) -> Double {
        var v = UInt64(truncatingIfNeeded: x) &* 0x9E3779B97F4A7C15
        v ^= v >> 31
        v = v &* 0xBF58476D1CE4E5B9
        v ^= v >> 29
        return Double(v % 1_000_000) / 1_000_000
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

/// サンプルの景色の絵(アプリに同梱した App/SampleScenes の JPEG・PNG。tools/sample_plates.py がコードで作った)と、
/// 動かすための部品(粒状感の模様・光のぼけ)。読み込みは最初に使うときに 1 回だけ。無ければ黒い画面になる(落ちない)
final class SampleArt: @unchecked Sendable {
    // 安全な理由: 作った後は変えない(CGImage は変更できない入れ物)
    static let shared = SampleArt()
    static let grainSize = 256

    let sea: CGImage?
    let seaWater: [CGImage]
    let seaFoam: CGImage?
    let park: CGImage?
    let parkLeaves: CGImage?
    let night: CGImage?
    let grain: [CGImage]
    let bokehWhite: CGImage?
    let bokehRed: CGImage?

    private init() {
        func load(_ name: String, _ ext: String) -> CGImage? {
            guard let url = Bundle(for: SampleArt.self).url(forResource: name, withExtension: ext),
                  let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        sea = load("sample-sea", "jpg")
        seaWater = (0..<3).compactMap { load("sample-sea-water-\($0)", "jpg") }
        seaFoam = load("sample-sea-foam", "png")
        park = load("sample-park", "jpg")
        parkLeaves = load("sample-park-leaves", "png")
        night = load("sample-night", "jpg")
        grain = (0..<4).compactMap { Self.makeGrain(seed: $0) }
        bokehWhite = Self.makeBokeh(r: 1.0, g: 0.95, b: 0.85)
        bokehRed = Self.makeBokeh(r: 1.0, g: 0.15, b: 0.10)
    }

    /// 粒状感の模様(灰色 128 のまわりに、二つの一様乱数の和の分布)
    static func makeGrain(seed: Int) -> CGImage? {
        let n = grainSize
        var px = [UInt8](repeating: 128, count: n * n)
        for i in 0..<(n * n) {
            let a = SampleVideoMaker.hash(i &* 2 &+ seed &* 1_000_003)
            let b = SampleVideoMaker.hash(i &* 2 &+ 1 &+ seed &* 1_000_003)
            px[i] = UInt8(max(0, min(255, (128 + (a + b - 1) * 127).rounded())))
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 光のぼけ 1 つ(丸く、ふちが少し明るい。スマホのレンズのぼけ)
    static func makeBokeh(r: Double, g: Double, b: Double) -> CGImage? {
        let n = 64
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let c = Double(n) / 2, rad = c - 2
        for y in 0..<n {
            for x in 0..<n {
                let d = (((Double(x) + 0.5 - c) * (Double(x) + 0.5 - c) + (Double(y) + 0.5 - c) * (Double(y) + 0.5 - c))).squareRoot()
                let m = max(0, min(1, rad + 1 - d)) * (0.8 + 0.2 * pow(min(1, d / rad), 4))
                ctx.setFillColor(CGColor(srgbRed: CGFloat(r * m), green: CGFloat(g * m), blue: CGFloat(b * m), alpha: CGFloat(m)))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return ctx.makeImage()
    }
}
