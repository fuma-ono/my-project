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

/// 文字を画像にする(UIKit。日本語はシステムのフォント = ヒラギノ角ゴシック)
enum TextRenderer {
    /// 字幕の見た目(Python の字幕の「clean」: 太めのゴシック、白、黒の縁取りとやわらかい影)。
    /// 明るい場面でも暗い場面でも読めるように: 縁取りは角を丸く(とがった飛び出しを作らない)、
    /// 縁取りの外にぼかした暗い影を敷いて、細かい模様の上でも文字の形を浮かせる。字体はシステムのフォントだけ
    static func subtitleFont(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: CGFloat(size), weight: .bold) }
    static let outlineMult = 0.075
    /// 影のぼかしの大きさ(縁取りの太さに対する倍率)と濃さ
    static let haloMult = 1.2
    static let haloAlpha = 0.6

    static func subtitleOutline(_ fontSize: Double) -> Double { max(2, (fontSize * outlineMult).rounded()) }
    static func halo(_ outline: Double) -> Double { max(2, (outline * haloMult).rounded()) }

    /// 字幕の文字の幅(画素)。行分けで、画面の幅に収まるかを測る
    static func measure(fontSize: Double) -> (String) -> Double {
        let font = subtitleFont(fontSize)
        let outline = subtitleOutline(fontSize)
        return { s in Double(NSAttributedString(string: s, attributes: [.font: font]).size().width) * 1.04 + 2 * outline }
    }

    /// 縁取りつきの文字を描いた画像。lines は行のリスト(中央ぞろえ)。shadow は影のぼかしの大きさ(画素)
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
        let bounds = text.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                       context: nil)
        let pad = CGFloat(outline * 2 + shadow * 2 + 2)
        let size = CGSize(width: ceil(bounds.width + 2 * pad), height: ceil(bounds.height + 2 * pad))
        guard size.width > 0, size.height > 0 else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let rect = CGRect(x: pad, y: pad, width: bounds.width, height: bounds.height)
            // 縁取りの角を丸くする(既定の「とがった角」だと、A・V・ツなどの角から縁取りが長く飛び出す)
            ctx.cgContext.setLineJoin(.round)
            ctx.cgContext.setLineCap(.round)
            // 縁取り(影つき)→ 白い文字 の順に描く
            let stroke = NSMutableAttributedString(attributedString: text)
            let full = NSRange(location: 0, length: stroke.length)
            stroke.addAttribute(.foregroundColor, value: UIColor(white: 0.06, alpha: 1), range: full)
            stroke.addAttribute(.strokeColor, value: UIColor(white: 0.06, alpha: 1), range: full)
            stroke.addAttribute(.strokeWidth, value: outline * 2 / Double(font.pointSize) * 100, range: full)
            if shadow > 0 {
                // 縁取りの周りに、少し下へずらしたぼかしの影(明るく細かい背景の上でも、文字のまとまりが見える)
                let sh = NSShadow()
                sh.shadowOffset = CGSize(width: 0, height: shadow * 0.35)
                sh.shadowBlurRadius = CGFloat(shadow)
                sh.shadowColor = UIColor(white: 0, alpha: haloAlpha)
                stroke.addAttribute(.shadow, value: sh, range: full)
            }
            stroke.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let fill = NSMutableAttributedString(attributedString: text)
            fill.addAttribute(.foregroundColor, value: UIColor.white, range: NSRange(location: 0, length: fill.length))
            fill.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            _ = ctx
        }
        return img.cgImage
    }

    /// 字幕の表示 → 重ねる文字。画面の下の中央(下から高さの 8%)
    static func subtitleOverlays(_ events: [SubtitleEvent], width: Int, height: Int, fontSize: Double) -> [TextOverlay] {
        let font = subtitleFont(fontSize)
        let outline = subtitleOutline(fontSize)
        let blur = halo(outline)
        var out: [TextOverlay] = []
        for e in events {
            guard let cg = image(lines: e.lines, font: font, outline: outline, shadow: blur) else { continue }
            let x = (Double(width) - Double(cg.width)) / 2
            let y = Double(height) * 0.08 - outline * 2 - blur * 2 - 2
            let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: CGFloat(x), y: CGFloat(max(0, y))))
            out.append(TextOverlay(image: ci, start: e.s, end: e.e, fadeIn: 0.08, fadeOut: 0.08))
        }
        return out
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
        let extra = halo(outline) * 2 - outline
        let x = look.align == .lowerLeft ? Double(width) * look.marginL - outline * 2 - extra : (Double(width) - Double(cg.width)) / 2
        let y = Double(height) * look.marginV - extra
        let (s0, s1) = TitlePlanner.span(style: title.style, total: total)
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: CGFloat(max(0, x)), y: CGFloat(y)))
        return TextOverlay(image: ci, start: s0, end: s1, fadeIn: look.fadeIn, fadeOut: look.fadeOut)
    }
}
