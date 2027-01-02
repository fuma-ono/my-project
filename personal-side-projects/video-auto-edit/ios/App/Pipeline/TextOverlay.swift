import CoreImage
import Foundation
import UIKit
import VAECore

/// 映像に焼き込む文字(字幕・冒頭のタイトル)。文字は書き出しの前に 1 回だけ画像にしておき、合成のときに重ねる
struct TextOverlay: @unchecked Sendable {
    /// 文字の画像(左下が原点の Core Image の座標に置いたもの)
    var image: CIImage
    var start: Double
    var end: Double
    var fadeIn: Double
    var fadeOut: Double

    /// 時刻 t での不透明度(0 なら出さない)
    func alpha(at t: Double) -> Double {
        guard t >= start && t < end else { return 0 }
        var a = 1.0
        if fadeIn > 0 { a = min(a, (t - start) / fadeIn) }
        if fadeOut > 0 { a = min(a, (end - t) / fadeOut) }
        return max(0, min(1, a))
    }
}

/// 並べて作った結果を、番号の順に集める入れ物(別々のスレッドから set する)
final class Slots<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T?]
    init(_ n: Int) { items = [T?](repeating: nil, count: n) }
    func set(_ i: Int, _ v: T) { lock.lock(); items[i] = v; lock.unlock() }
    /// 作れなかったもの(nil)を除いて、番号の順に
    var values: [T] { lock.lock(); defer { lock.unlock() }; return items.compactMap { $0 } }
}

/// 文字を画像にする(UIKit。日本語はシステムのフォント = ヒラギノ角ゴシック)
enum TextRenderer {
    /// 字幕の見た目(Python の字幕の「clean」: 太めのゴシック、白、黒の縁取りとやわらかい影)。
    /// 明るい場面でも暗い場面でも読めるように: 縁取りは角を丸く(とがった飛び出しを作らない)、途切れず、
    /// 縁取りの外にぼかした暗い影を敷いて、細かい模様の上でも文字の形を浮かせる。字体はシステムのフォントだけ
    static func subtitleFont(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: CGFloat(size), weight: .bold) }
    static let outlineMult = 0.075
    /// 縁取りの色(ほぼ黒)
    static let outlineGray = 0.06
    /// 縁取りの外側の端の位置: 文字の中の画素の中心からの距離 = 太さ + この値(端の 1 画素はなめらかに)
    static let outlineReach = 1.5
    /// 影のぼかしの大きさ(縁取りの太さに対する倍率。ぼかしの標準偏差はその半分)と濃さ
    static let haloMult = 1.2
    static let haloAlpha = 0.75

    static func subtitleOutline(_ fontSize: Double) -> Double { max(2, (fontSize * outlineMult).rounded()) }
    static func halo(_ outline: Double) -> Double { max(2, (outline * haloMult).rounded()) }

    /// 字幕の文字の幅(画素)。行分けで、画面の幅に収まるかを測る
    static func measure(fontSize: Double) -> (String) -> Double {
        let font = subtitleFont(fontSize)
        let outline = subtitleOutline(fontSize)
        return { s in Double(NSAttributedString(string: s, attributes: [.font: font]).size().width) * 1.04 + 2 * outline }
    }

    /// 縁取りつきの文字を描いた画像。lines は行のリスト(中央ぞろえ)。shadow は影のぼかしの大きさ(画素)。
    /// 文字(白)を 1 回だけ描き、縁取り・影はその形から画素で作る:
    /// - 縁取り = 文字の形をどの向きにも同じ距離だけ太らせたもの(ユークリッド距離。角は丸く、途切れず、飛び出さない。
    ///   文字の大きさの違う部分 = 曜日などでも同じ太さ)。UIKit の縁取り(strokeWidth)は、字の大きさごとの割合で太さが変わり、
    ///   角のつなぎ方も描き方まかせで、CI で縁取りの途切れ・小さい字の細い縁取りが出たので使わない
    /// - 影 = 縁取りの形をぼかして少し下へずらしたもの(明るく細かい背景の上でも文字のまとまりが見える)
    static func image(lines: [String], font: UIFont, outline: Double, kern: Double = 0, shadow: Double = 2,
                      align: NSTextAlignment = .center, extra: [(String, UIFont)] = []) -> CGImage? {
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineSpacing = font.pointSize * 0.12
        let text = NSMutableAttributedString(string: lines.joined(separator: "\n"),
                                             attributes: [.font: font, .paragraphStyle: para, .kern: kern])
        for (s, f) in extra {                                  // 同じ行に続ける小さな文字(曜日など)
            text.append(NSAttributedString(string: s, attributes: [.font: f, .paragraphStyle: para, .kern: kern]))
        }
        text.addAttribute(.foregroundColor, value: UIColor.white, range: NSRange(location: 0, length: text.length))
        let bounds = text.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                       context: nil)
        let pad = CGFloat(outline * 2 + shadow * 2 + 2)
        let size = CGSize(width: ceil(bounds.width + 2 * pad), height: ceil(bounds.height + 2 * pad))
        guard size.width > 0, size.height > 0 else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            text.draw(with: CGRect(x: pad, y: pad, width: bounds.width, height: bounds.height),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        guard let cg = img.cgImage, let px = MediaIO.rgba(cg) else { return nil }
        let w = px.width, h = px.height, n = w * h
        // 文字の不透明度(0〜1)。画素の中心が文字の中(0.5 以上)の画素からの距離で縁取りを作る
        var fill = [Double](repeating: 0, count: n)
        var inside = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let a = Double(px.bytes[i * 4 + 3]) / 255
            fill[i] = a
            inside[i] = a >= 0.5
        }
        let dist2 = squaredDistances(from: inside, width: w, height: h)
        // 縁取りの外側の端 = 文字の端から outline 画素(文字の端は、中の画素の中心から約 0.5 画素外。端の 1 画素はなめらかに)
        let reach = outline + outlineReach
        var ring = [Double](repeating: 0, count: n)
        for i in 0..<n { ring[i] = max(fill[i], min(1, max(0, reach - dist2[i].squareRoot()))) }
        var halo = [Double](repeating: 0, count: n)
        if shadow > 0 {
            let blurred = gaussianBlur(ring, width: w, height: h, sigma: shadow * 0.5)
            let dy = Int((shadow * 0.35).rounded())                  // 少し下へ(画像の行は上から)
            for y in 0..<h where y - dy >= 0 && y - dy < h {
                for x in 0..<w { halo[y * w + x] = blurred[(y - dy) * w + x] * haloAlpha }
            }
        }
        // 下から 影(黒)→ 縁取り(暗い灰色)→ 文字(白)の順に重ねる(乗算済みの RGBA)
        var out = [UInt8](repeating: 0, count: n * 4)
        for i in 0..<n {
            let f = fill[i], o = ring[i], s = halo[i]
            let a2 = o + s * (1 - o)
            let c2 = outlineGray * o
            let a = f + a2 * (1 - f)
            let c = min(a, f + c2 * (1 - f))
            let cb = UInt8(max(0, min(255, (c * 255).rounded())))
            out[i * 4] = cb
            out[i * 4 + 1] = cb
            out[i * 4 + 2] = cb
            out[i * 4 + 3] = UInt8(max(0, min(255, (a * 255).rounded())))
        }
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 各画素から、いちばん近い seeds の画素までの距離の 2 乗(ユークリッド距離、厳密)。seeds が無ければ大きな値。
    /// Felzenszwalb & Huttenlocher の方法(縦・横の 1 次元の変換を 2 回)。画素の数に比例する時間
    static func squaredDistances(from seeds: [Bool], width w: Int, height h: Int) -> [Double] {
        let far = 1e20
        var g = [Double](repeating: far, count: w * h)
        for i in 0..<(w * h) where seeds[i] { g[i] = 0 }
        let m = max(w, h)
        var f = [Double](repeating: 0, count: m)
        var d = [Double](repeating: 0, count: m)
        var v = [Int](repeating: 0, count: m)
        var z = [Double](repeating: 0, count: m + 1)
        // f[0..<len] の 1 次元の変換 → d[0..<len]
        func transform(_ len: Int) {
            var k = 0
            v[0] = 0
            z[0] = -Double.infinity
            z[1] = Double.infinity
            var q = 1
            while q < len {
                // q の放物線が、今いちばん下の放物線 v[k] より下になる位置 s。z[0] = −∞ なので k は 0 より下がらない
                var s = ((f[q] + Double(q * q)) - (f[v[k]] + Double(v[k] * v[k]))) / Double(2 * (q - v[k]))
                while s <= z[k] {
                    k -= 1
                    s = ((f[q] + Double(q * q)) - (f[v[k]] + Double(v[k] * v[k]))) / Double(2 * (q - v[k]))
                }
                k += 1
                v[k] = q
                z[k] = s
                z[k + 1] = Double.infinity
                q += 1
            }
            k = 0
            for q in 0..<len {
                while z[k + 1] < Double(q) { k += 1 }
                let dq = Double(q - v[k])
                d[q] = dq * dq + f[v[k]]
            }
        }
        for x in 0..<w {
            for y in 0..<h { f[y] = g[y * w + x] }
            transform(h)
            for y in 0..<h { g[y * w + x] = d[y] }
        }
        for y in 0..<h {
            for x in 0..<w { f[x] = g[y * w + x] }
            transform(w)
            for x in 0..<w { g[y * w + x] = d[x] }
        }
        return g
    }

    /// ガウスぼかし(縦・横に分けて。画像の外は 0)
    static func gaussianBlur(_ src: [Double], width w: Int, height h: Int, sigma: Double) -> [Double] {
        guard sigma > 0, w > 0, h > 0 else { return src }
        let r = max(1, Int((sigma * 3).rounded(.up)))
        var kernel = (-r...r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let sum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / sum }
        var tmp = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var acc = 0.0
                for k in max(-r, -x)...min(r, w - 1 - x) { acc += src[y * w + x + k] * kernel[k + r] }
                tmp[y * w + x] = acc
            }
        }
        var out = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var acc = 0.0
                for k in max(-r, -y)...min(r, h - 1 - y) { acc += tmp[(y + k) * w + x] * kernel[k + r] }
                out[y * w + x] = acc
            }
        }
        return out
    }

    /// 字幕の文字の下端の、画面の下からの高さ(画面の高さに対する割合)。横の動画は 8%。
    /// 縦の動画(SNS)は 23%: SNS のアプリは画面の下に説明・ボタンを重ねるので、字幕が隠れない高さにする(2026-12-23)
    static func subtitleBottom(width: Int, height: Int) -> Double { height > width ? 0.23 : 0.08 }

    /// 字幕の表示 → 重ねる文字。画面の下の中央(下から subtitleBottom の高さ)
    static func subtitleOverlays(_ events: [SubtitleEvent], width: Int, height: Int, fontSize: Double) -> [TextOverlay] {
        let bottom = subtitleBottom(width: width, height: height)
        let font = subtitleFont(fontSize)
        let outline = subtitleOutline(fontSize)
        let blur = halo(outline)
        // 表示ごとの画像は互いに関係ないので、CPU のコアの数だけ並べて作る(順番と中身は 1 つずつ作ったときと同じ)
        let slots = Slots<TextOverlay>(events.count)
        DispatchQueue.concurrentPerform(iterations: events.count) { k in
            let e = events[k]
            guard let cg = image(lines: e.lines, font: font, outline: outline, shadow: blur) else { return }
            let x = (Double(width) - Double(cg.width)) / 2
            let y = Double(height) * bottom - outline * 2 - blur * 2 - 2
            let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: CGFloat(x), y: CGFloat(max(0, y))))
            slots.set(k, TextOverlay(image: ci, start: e.s, end: e.e, fadeIn: 0.08, fadeOut: 0.08))
        }
        return slots.values
    }

    /// 冒頭のタイトル → 重ねる文字(Vlog = 左下・日付と曜日、シネマ = 下寄りの中央・字間を空けて)
    static func titleOverlay(_ title: TitlePlanner.Title, width: Int, height: Int, total: Double) -> TextOverlay? {
        guard let look = TitlePlanner.looks[title.style] else { return nil }
        let short = Double(min(width, height))
        let fs = max(24, (short * look.size).rounded(.down))
        let outline = max(1, (fs * look.outline).rounded())
        let font = UIFont.systemFont(ofSize: CGFloat(fs), weight: look.bold ? .bold : .light)
        let kern = fs * look.spacing
        var extra: [(String, UIFont)] = []
        if !title.sub.isEmpty {
            extra.append(("  " + title.sub, UIFont.systemFont(ofSize: CGFloat(max(12, (fs * look.subSize).rounded(.down))),
                                                              weight: look.bold ? .bold : .regular)))
        }
        guard let cg = image(lines: [title.main], font: font, outline: outline, kern: kern, shadow: halo(outline),
                             align: look.align == .lowerLeft ? .left : .center, extra: extra) else { return nil }
        // 影の分だけ画像の余白が広い。文字の位置は前と同じ(左の余白・下からの高さ)にそろえる
        let shift = halo(outline) * 2 - outline
        let x = look.align == .lowerLeft ? Double(width) * look.marginL - outline * 2 - shift : (Double(width) - Double(cg.width)) / 2
        let y = Double(height) * look.marginV - shift
        let (s0, s1) = TitlePlanner.span(style: title.style, total: total)
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: CGFloat(max(0, x)), y: CGFloat(y)))
        return TextOverlay(image: ci, start: s0, end: s1, fadeIn: look.fadeIn, fadeOut: look.fadeOut)
    }
}
