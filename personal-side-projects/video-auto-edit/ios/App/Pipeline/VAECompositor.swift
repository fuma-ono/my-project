import AVFoundation
import CoreImage
import Foundation
import Metal
import VAECore

/// 1 区間の映像の描き方(VAEInstruction が持つ)
struct LayerSpec: @unchecked Sendable {
    var trackID: CMPersistentTrackID
    var index: Int
    /// 完成動画の中で区間が始まる時刻と長さ(ディゾルブの重なり tail は含まない)
    var start: Double
    var dur: Double
    var tail: Double
    var orientation: CGImagePropertyOrientation
    /// 露出補正のガンマ(FFmpeg の eq=gamma と同じ。1 = 変えない)
    var gamma: Double
    /// 切り抜いて全面にするときの横の位置(0〜1)。nil は全体を見せて余白をぼかす
    var cropX: Double?
    var kenBurns: Bool
    var fadeIn: Double
    var fadeOut: Double
}

/// 合成の速さの工夫(どれを使うかを書き出しごとに選ぶ。速さを比べるテストで切り替える)
struct CompositingTweaks: OptionSet, Sendable {
    let rawValue: Int
    /// その範囲に出る文字だけを見る(文字の無い範囲では、コマごとの文字の処理をしない)。結果は同じ
    static let skipIdleText = CompositingTweaks(rawValue: 1)
    /// 彩度・コントラストの調整を、各層ではなく重ねた後に 1 回(ディゾルブの間だけ見た目がわずかに違う)
    static let singleColorPass = CompositingTweaks(rawValue: 2)
    /// 余白のぼかしを 1/4 に縮めた画で行う
    static let fastBlur = CompositingTweaks(rawValue: 4)
    /// 書き出しごとに CIContext を作らず、アプリで 1 つの CIContext(Metal があれば Metal)を使い回す。結果は同じ
    static let sharedContext = CompositingTweaks(rawValue: 8)
    /// 書き出しの間に変わらない画(字幕・タイトルの文字、帯の端のマスク)を、Core Image の作業用の形にして覚えておく
    /// (コマごとに CGImage から変換しない)。結果は同じ
    static let cachedStatics = CompositingTweaks(rawValue: 16)
    /// いちばん下の区間が不透明なとき(フェード・ディゾルブの途中でないとき)は、黒の下地に重ねない(全面の重ね合わせが 1 回減る)。
    /// 結果は同じ(書き出す画素は乗算済みなので、半透明の端の画素も黒に重ねたのと同じ色になる)
    static let opaqueBase = CompositingTweaks(rawValue: 32)
    /// 合成の依頼を、1 本の直列のキューではなく、2〜3 本のキューで並べて描く(CPU で組み立てる間に、前のコマを GPU が描ける)
    static let concurrentFrames = CompositingTweaks(rawValue: 64)
    /// 元のコマ・書き出すコマの画素の入れ物を、GPU(Metal)が直接読み書きできる IOSurface にしてもらう(Core Image が
    /// CPU で写し替えない)。結果は同じ。速さのテスト(2026-12-28)で、合成の 1 コマが 1080p の単体の測定(8 ms)の 25〜60 倍
    /// (360p で 200〜500 ms)かかっていたため
    static let surfaceBuffers = CompositingTweaks(rawValue: 128)
    /// 前からの形(2026-12-28 まで): 結果の変わらない skipIdleText だけ。速さのテストで新しい形と比べる
    static let legacy: CompositingTweaks = [.skipIdleText]
    /// 既定: 結果の変わらない工夫をすべて(色の調整を 1 回・ぼかしを縮小 は見た目がわずかに変わり、CI で速くならなかったので入れない)
    static let standard: CompositingTweaks = [.skipIdleText, .sharedContext, .cachedStatics, .opaqueBase, .concurrentFrames, .surfaceBuffers]
    /// 速さのテストで比べる形(= 既定)
    static let fast: CompositingTweaks = standard
}

/// アプリで 1 つの CIContext(CompositingTweaks.sharedContext)。CIContext はどのスレッドから使ってもよい
final class SharedCIContext: @unchecked Sendable {
    static let shared = SharedCIContext()
    let context: CIContext
    /// Metal(GPU)で描けるか。CI の仮想マシンのシミュレーターなどでは false(CPU で描く)
    let usesMetal: Bool
    private init() {
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
            usesMetal = true
        } else {
            context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
            usesMetal = false
        }
    }
}

/// 合成を並べて描くためのキュー(CompositingTweaks.concurrentFrames)。依頼ごとに順に割り当てる
final class CompositorLanes: @unchecked Sendable {
    /// 同時に描くコマの数。CPU のコアが少ない端末では 2
    static let count = max(2, min(3, ProcessInfo.processInfo.activeProcessorCount - 1))
    private let lock = NSLock()
    private let queues: [DispatchQueue]
    private var i = 0
    init() {
        queues = (0..<Self.count).map { DispatchQueue(label: "vae.compositor.lane\($0)", qos: .userInitiated) }
    }
    func next() -> DispatchQueue {
        lock.lock()
        defer { lock.unlock() }
        i = (i + 1) % queues.count
        return queues[i]
    }
}

/// 合成の取り消しの世代(別々のスレッドから触る)
final class GenerationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var v = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return v }
    func increment() { lock.lock(); v += 1; lock.unlock() }
}

/// 重ねる文字の一覧(変更しない)
final class OverlaySet: @unchecked Sendable {
    let items: [TextOverlay]
    init(_ items: [TextOverlay]) { self.items = items }
}

/// 時間の範囲ごとの描き方。layers は下から順(ディゾルブでは、入ってくる区間が下、出ていく区間が上)
final class VAEInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let layers: [LayerSpec]
    /// 映像の上に重ねる文字(字幕・タイトル)。すべての範囲で同じものを共有する
    let overlays: OverlaySet
    /// この範囲に出る文字だけ(速い形。文字の無い範囲では空なので、コマごとの文字の処理をしない)
    let activeOverlays: [TextOverlay]
    /// 合成の速さの工夫
    let tweaks: CompositingTweaks
    /// 色の仕上げ(スタイルの彩度・コントラストと、再編集の依頼の明るさ。前からの 3 つのスタイルは彩度 1.08・コントラスト 1.03)
    let grade: ColorGrade

    init(timeRange: CMTimeRange, layers: [LayerSpec], overlays: OverlaySet = OverlaySet([]), tweaks: CompositingTweaks = .standard,
         grade: ColorGrade = .standard) {
        self.timeRange = timeRange
        self.layers = layers
        self.overlays = overlays
        self.tweaks = tweaks
        self.grade = grade
        let a = timeRange.start.seconds, b = timeRange.end.seconds
        self.activeOverlays = overlays.items.filter { $0.end > a && $0.start < b }
        let ids = Array(Set(layers.map { $0.trackID })).sorted()
        self.requiredSourceTrackIDs = ids.isEmpty ? nil : ids.map { NSNumber(value: $0) }
        super.init()
    }
}

/// 映像の合成(Core Image)。Python の FFmpeg のフィルター(eq=gamma・切り抜き・ぼかした余白・zoompan・xfade・fade・
/// 彩度とコントラストの軽い調整)を、同じ考え方で 1 コマずつ行う
class VAECompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "vae.compositor", qos: .userInitiated)
    /// 並べて描くときのキュー(concurrentFrames)
    private let lanes = CompositorLanes()
    /// 書き出しは SDR の ITU-R BT.709(VideoRenderer が合成の色の情報も 709 にする)
    static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!
    /// 取り消し(cancelAllPendingVideoCompositionRequests)で増やす。古い世代の、まだ始まっていない依頼は描かずに終える
    private let generation = GenerationCounter()
    /// 書き出しごとの CIContext(前からの形。sharedContext の工夫では使わない。最初のコマで作る)
    private lazy var context: CIContext = {
        // GPU(Metal)が無い環境(CI の仮想マシンのシミュレーターなど)では CPU で描く
        if MTLCreateSystemDefaultDevice() != nil {
            return CIContext(options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    }()
    private let contextLock = NSLock()
    private func ownContext() -> CIContext {
        contextLock.lock()
        defer { contextLock.unlock() }
        return context
    }

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    /// GPU が直接読み書きできる画素の入れ物(IOSurface・Metal)の指定(VAECompositorSurface)
    static let surfaceAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    /// HDR(HLG・Dolby Vision・PQ)の動画は、AVFoundation に SDR(BT.709)へ変換してから渡してもらう。
    /// 8 bit の BGRA で受け取り、SDR の H.264 で書き出すため(HDR のまま受けると色が白っぽく・暗くずれる)
    var supportsHDRSourceFrames: Bool { false }
    /// 広色域(Display P3)も 709 に変換して受け取る
    var supportsWideColorSourceFrames: Bool { false }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let gen = generation.value
        let concurrent = (request.videoCompositionInstruction as? VAEInstruction)?.tweaks.contains(.concurrentFrames) ?? false
        let perf = PerfStats.shared
        perf.enter("export.compose.inflight")
        let waited = perf.begin("export.compose.queueWait")
        (concurrent ? lanes.next() : queue).async { [self] in
            perf.end(waited)
            defer { perf.leave("export.compose.inflight") }
            if gen != generation.value {                                   // 取り消された依頼は描かない
                request.finishCancelledRequest()
                return
            }
            autoreleasepool {
                do {
                    request.finish(withComposedVideoFrame: try compose(request))
                } catch {
                    request.finish(with: error)
                }
            }
        }
    }

    /// 書き出しの取り消し・シーク: まだ描いていない依頼は、描かずに取り消しとして終える
    func cancelAllPendingVideoCompositionRequests() {
        generation.increment()
    }

    private func compose(_ request: AVAsynchronousVideoCompositionRequest) throws -> CVPixelBuffer {
        guard let inst = request.videoCompositionInstruction as? VAEInstruction,
              let out = request.renderContext.newPixelBuffer() else {
            throw VAEError.renderFailed("映像の合成の準備に失敗")
        }
        let perf = PerfStats.shared
        let frameTok = perf.begin("export.compose.frame")
        defer { perf.end(frameTok) }
        let size = request.renderContext.size
        let canvas = CGRect(origin: .zero, size: size)
        let t = request.compositionTime.seconds
        let tweaks = inst.tweaks
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        var base: CIImage? = tweaks.contains(.opaqueBase) ? nil : black
        for layer in inst.layers {
            guard let src = request.sourceFrame(byTrackID: layer.trackID) else { continue }
            if perf.enabled {                                               // 速さのテストで、画素の入れ物の種類を数える
                perf.add(CVPixelBufferGetIOSurface(src) != nil ? "export.buffer.source.iosurface" : "export.buffer.source.plain", 0)
            }
            let img = Self.layerImage(layer, source: CIImage(cvPixelBuffer: src), t: t, canvas: size, tweaks: tweaks, grade: inst.grade)
            if let below = base {
                base = img.composited(over: below)
            } else {
                // いちばん下の区間: 不透明なら黒の下地は要らない(opaqueBase)
                base = Self.alpha(layer, t: t) >= 0.999 ? img : img.composited(over: black)
            }
        }
        var image = base ?? black
        if inst.tweaks.contains(.singleColorPass) {
            // 彩度とコントラストの軽い調整は、重ねた後に 1 回(ディゾルブで 2 回しない。結果はほぼ同じ)
            image = Self.graded(image, inst.grade).cropped(to: canvas)
        }
        // 字幕・タイトル。速い形では、この範囲に出る文字だけを見る(文字の無い範囲では何もしない)
        for o in inst.tweaks.contains(.skipIdleText) ? inst.activeOverlays : inst.overlays.items {
            let a = o.alpha(at: t)
            guard a > 0.001 else { continue }
            var img = tweaks.contains(.cachedStatics) ? o.image.insertingIntermediate(cache: true) : o.image
            if a < 0.999 {
                img = img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
            }
            image = img.composited(over: image).cropped(to: canvas)
        }
        if perf.enabled {
            perf.add(CVPixelBufferGetIOSurface(out) != nil ? "export.buffer.output.iosurface" : "export.buffer.output.plain", 0)
        }
        let ctx = tweaks.contains(.sharedContext) ? SharedCIContext.shared.context : ownContext()
        let renderTok = perf.begin("export.compose.render")
        ctx.render(image, to: out, bounds: canvas, colorSpace: Self.colorSpace)
        perf.end(renderTok)
        Self.tag709(out)
        return out
    }

    /// 書き出す画素に BT.709 の色の情報を付ける(エンコーダーが 709 として扱うように)
    static func tag709(_ pb: CVPixelBuffer) {
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    /// 動画の回転の情報(preferredTransform)から、画像の向き。左右・上下の反転(前面カメラの鏡像・編集アプリの反転)も扱う
    static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-3 }
        func m(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> Bool { near(t.a, a) && near(t.b, b) && near(t.c, c) && near(t.d, d) }
        if m(0, 1, -1, 0) { return .right }          // 縦持ちで撮った動画(90° 右に回す)
        if m(0, -1, 1, 0) { return .left }
        if m(-1, 0, 0, -1) { return .down }
        if m(-1, 0, 0, 1) { return .upMirrored }     // 左右の反転
        if m(1, 0, 0, -1) { return .downMirrored }   // 上下の反転
        if m(0, 1, 1, 0) { return .leftMirrored }    // 左上と右下を結ぶ線での反転(縦持ち + 左右の反転)
        if m(0, -1, -1, 0) { return .rightMirrored }
        return .up
    }

    static func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }

    /// 区間の時刻 t での不透明度(フェードイン・最後のフェードアウト・次の区間へのディゾルブ)
    static func alpha(_ layer: LayerSpec, t: Double) -> Double {
        var a = 1.0
        if layer.fadeIn > 0 { a *= clamp01((t - layer.start) / layer.fadeIn) }                       // 最初のフェードイン
        if layer.fadeOut > 0 { a *= clamp01((layer.start + layer.dur - t) / layer.fadeOut) }         // 最後のフェードアウト
        if layer.tail > 0 && t > layer.start + layer.dur {                                           // 次の区間へのディゾルブ
            a *= clamp01(1 - (t - layer.start - layer.dur) / layer.tail)
        }
        return a
    }

    /// 色の仕上げ(彩度・コントラスト。明るさの依頼があれば露出も)。standard は前からの CIColorControls だけ(結果は前と同じ)
    static func graded(_ image: CIImage, _ g: ColorGrade) -> CIImage {
        var img = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: g.saturation, kCIInputContrastKey: g.contrast])
        if abs(g.exposure) > 1e-6 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: g.exposure])
        }
        return img
    }

    static func layerImage(_ layer: LayerSpec, source: CIImage, t: Double, canvas: CGSize,
                           tweaks: CompositingTweaks = .standard, grade: ColorGrade = .standard) -> CIImage {
        var img = source.oriented(layer.orientation)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let iw = img.extent.width, ih = img.extent.height
        let cw = canvas.width, ch = canvas.height
        let rect = CGRect(origin: .zero, size: canvas)
        if abs(layer.gamma - 1) > 1e-3 {                                  // 暗い場面の露出補正(出力 = 入力^(1/gamma))
            img = img.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1.0 / layer.gamma])
        }
        func scaled(_ s: CGFloat, dx: CGFloat? = nil) -> CIImage {
            let x = dx ?? (cw - iw * s) / 2
            return img.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: x, y: (ch - ih * s) / 2)))
        }
        let fill = max(cw / iw, ch / ih), fit = min(cw / iw, ch / ih)
        var placed: CIImage
        if let cx = layer.cropX {                                         // 切り抜いて全面(SNS、Q-23)
            placed = scaled(fill, dx: -(iw * fill - cw) * CGFloat(cx))
        } else if (fill - fit) / fit < 0.01 {                             // 向きが同じ: そのまま全面
            placed = scaled(fill)
        } else {                                                          // 向きが違う: 全体を見せて、余白はぼかした同じ映像
            let sigma = Double(min(cw, ch)) / 1080 * 24
            var bg: CIImage
            if tweaks.contains(.fastBlur) {
                // ぼかしは 1/4 に縮めた画で行い、元の大きさに戻す(ぼかした後は細かさが残らないので見た目は同じ。計算は約 1/16)
                let k: CGFloat = 0.25
                bg = img.transformed(by: CGAffineTransform(scaleX: fill * k, y: fill * k)
                        .concatenating(CGAffineTransform(translationX: (cw * k - iw * fill * k) / 2, y: (ch * k - ih * fill * k) / 2)))
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: sigma * Double(k))
                    .transformed(by: CGAffineTransform(scaleX: 1 / k, y: 1 / k))
            } else {
                bg = scaled(fill).clampedToExtent().applyingGaussianBlur(sigma: sigma)
            }
            bg = bg.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08]).cropped(to: rect)
            // 帯(全体を見せた映像)の端を約 36 画素(1080 のとき)でぼかした余白になじませる(はっきりした線を出さない)
            let front = scaled(fit)
            if var mask = BandMask.shared.mask(band: front.extent.intersection(rect), canvas: rect) {
                if tweaks.contains(.cachedStatics) { mask = mask.insertingIntermediate(cache: true) }
                placed = front.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: mask])
            } else {
                placed = front.composited(over: bg)
            }
        }
        if layer.kenBurns {                                               // 止まった画は、区間の終わりまでに 6% ゆっくり寄る
            let p = clamp01((t - layer.start) / max(1e-3, layer.dur + layer.tail))
            let z = CGFloat(1 + RenderPlanner.kbZoom * p)
            placed = placed.transformed(by: CGAffineTransform(translationX: -cw / 2, y: -ch / 2)
                .concatenating(CGAffineTransform(scaleX: z, y: z))
                .concatenating(CGAffineTransform(translationX: cw / 2, y: ch / 2)))
        }
        placed = placed.cropped(to: rect)
        if !tweaks.contains(.singleColorPass) {                          // singleColorPass では、重ねた後に 1 回だけ調整する
            placed = Self.graded(placed, grade).cropped(to: rect)
        }
        let a = alpha(layer, t: t)
        if a < 0.999 {
            placed = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
        }
        return placed
    }
}


/// 元のコマ・書き出すコマを IOSurface(GPU が直接読み書きできる入れ物)で受け渡す合成(CompositingTweaks.surfaceBuffers)。
/// ほかは VAECompositor と同じ。
/// (YUV のまま受け取る形も 2026-12-28 に測ったが、CI で 9% 遅く・色の差 2.2 だったのでやめた。IOS_APP.md)
final class VAECompositorSurface: VAECompositor, @unchecked Sendable {
    override var sourcePixelBufferAttributes: [String: any Sendable]? { Self.surfaceAttributes }
    override var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.surfaceAttributes }
}

/// 帯の端をなじませるための、ぼかした白い帯の画像(帯の位置と画面の大きさごとに 1 回だけ作って使い回す)
final class BandMask: @unchecked Sendable {
    static let shared = BandMask()
    private let lock = NSLock()
    private var cache: [String: CIImage] = [:]
    private lazy var context: CIContext = {
        if MTLCreateSystemDefaultDevice() != nil { return CIContext(options: [.cacheIntermediates: false]) }
        return CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    }()

    /// なじませる幅(画素)。短辺 1080 で 36
    static func feather(canvas: CGRect) -> CGFloat { CGFloat(Double(min(canvas.width, canvas.height)) / 1080 * 36) }

    /// 帯の内側を白(1)、帯の外を透明(0)にし、画面の中にある帯の端だけを feather の幅でなめらかにした画像
    func mask(band: CGRect, canvas: CGRect) -> CIImage? {
        guard !band.isNull, band.width > 1, band.height > 1 else { return nil }
        let f = Self.feather(canvas: canvas)
        guard f >= 1 else { return nil }
        let key = "\(Int(band.minX)),\(Int(band.minY)),\(Int(band.width)),\(Int(band.height))/\(Int(canvas.width))x\(Int(canvas.height))"
        lock.lock()
        defer { lock.unlock() }
        if let m = cache[key] { return m }
        // 画面の端に接している辺はぼかさない(外へ広げる)。画面の中にある辺は、半分内側を境にぼかす
        let left = band.minX <= canvas.minX + 1 ? -2 * f : f / 2
        let right = band.maxX >= canvas.maxX - 1 ? -2 * f : f / 2
        let bottom = band.minY <= canvas.minY + 1 ? -2 * f : f / 2
        let top = band.maxY >= canvas.maxY - 1 ? -2 * f : f / 2
        let r = CGRect(x: band.minX + left, y: band.minY + bottom, width: band.width - left - right, height: band.height - bottom - top)
        guard r.width > 0, r.height > 0 else { return nil }
        let soft = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: r)
            .applyingGaussianBlur(sigma: Double(f) / 3)
            .cropped(to: canvas)
        guard let cg = context.createCGImage(soft, from: canvas) else { return nil }
        let img = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
        if cache.count > 16 { cache.removeAll() }
        cache[key] = img
        return img
    }
}
