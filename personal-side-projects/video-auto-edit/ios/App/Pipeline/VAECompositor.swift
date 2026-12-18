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

    init(timeRange: CMTimeRange, layers: [LayerSpec], overlays: OverlaySet = OverlaySet([])) {
        self.timeRange = timeRange
        self.layers = layers
        self.overlays = overlays
        let ids = Array(Set(layers.map { $0.trackID })).sorted()
        self.requiredSourceTrackIDs = ids.isEmpty ? nil : ids.map { NSNumber(value: $0) }
        super.init()
    }
}

/// 映像の合成(Core Image)。Python の FFmpeg のフィルター(eq=gamma・切り抜き・ぼかした余白・zoompan・xfade・fade・
/// 彩度とコントラストの軽い調整)を、同じ考え方で 1 コマずつ行う
final class VAECompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "vae.compositor", qos: .userInitiated)
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let context: CIContext = {
        // GPU(Metal)が無い環境(CI の仮想マシンのシミュレーターなど)では CPU で描く
        if MTLCreateSystemDefaultDevice() != nil {
            return CIContext(options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    }()

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            autoreleasepool {
                do {
                    request.finish(withComposedVideoFrame: try compose(request))
                } catch {
                    request.finish(with: error)
                }
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}

    private func compose(_ request: AVAsynchronousVideoCompositionRequest) throws -> CVPixelBuffer {
        guard let inst = request.videoCompositionInstruction as? VAEInstruction,
              let out = request.renderContext.newPixelBuffer() else {
            throw VAEError.renderFailed("映像の合成の準備に失敗")
        }
        let size = request.renderContext.size
        let canvas = CGRect(origin: .zero, size: size)
        let t = request.compositionTime.seconds
        var image = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        for layer in inst.layers {
            guard let src = request.sourceFrame(byTrackID: layer.trackID) else { continue }
            image = Self.layerImage(layer, source: CIImage(cvPixelBuffer: src), t: t, canvas: size).composited(over: image)
        }
        for o in inst.overlays.items {                                   // 字幕・タイトル
            let a = o.alpha(at: t)
            guard a > 0.001 else { continue }
            var img = o.image
            if a < 0.999 {
                img = img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
            }
            image = img.composited(over: image).cropped(to: canvas)
        }
        context.render(image, to: out, bounds: canvas, colorSpace: Self.colorSpace)
        return out
    }

    /// 動画の回転の情報(preferredTransform)から、画像の向き
    static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-3 }
        if near(t.a, 0) && near(t.b, 1) && near(t.c, -1) && near(t.d, 0) { return .right }      // 縦持ちで撮った動画
        if near(t.a, 0) && near(t.b, -1) && near(t.c, 1) && near(t.d, 0) { return .left }
        if near(t.a, -1) && near(t.b, 0) && near(t.c, 0) && near(t.d, -1) { return .down }
        return .up
    }

    static func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }

    static func layerImage(_ layer: LayerSpec, source: CIImage, t: Double, canvas: CGSize) -> CIImage {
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
            let bg = scaled(fill).clampedToExtent()
                .applyingGaussianBlur(sigma: Double(min(cw, ch)) / 1080 * 24)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08])
                .cropped(to: rect)
            placed = scaled(fit).composited(over: bg)
        }
        if layer.kenBurns {                                               // 止まった画は、区間の終わりまでに 6% ゆっくり寄る
            let p = clamp01((t - layer.start) / max(1e-3, layer.dur + layer.tail))
            let z = CGFloat(1 + RenderPlanner.kbZoom * p)
            placed = placed.transformed(by: CGAffineTransform(translationX: -cw / 2, y: -ch / 2)
                .concatenating(CGAffineTransform(scaleX: z, y: z))
                .concatenating(CGAffineTransform(translationX: cw / 2, y: ch / 2)))
        }
        placed = placed.cropped(to: rect)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.08, kCIInputContrastKey: 1.03])
            .cropped(to: rect)
        var a = 1.0
        if layer.fadeIn > 0 { a *= clamp01((t - layer.start) / layer.fadeIn) }                       // 最初のフェードイン
        if layer.fadeOut > 0 { a *= clamp01((layer.start + layer.dur - t) / layer.fadeOut) }         // 最後のフェードアウト
        if layer.tail > 0 && t > layer.start + layer.dur {                                           // 次の区間へのディゾルブ
            a *= clamp01(1 - (t - layer.start - layer.dur) / layer.tail)
        }
        if a < 0.999 {
            placed = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
        }
        return placed
    }
}
