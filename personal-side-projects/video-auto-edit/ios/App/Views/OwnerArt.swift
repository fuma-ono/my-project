import QuartzCore
import SwiftUI
import UIKit

// オーナーの画面の原画(2026-12-29。ホーム・作る前の確認・処理中)を画面にする部品。
// 原画は iPhone 6.9 インチ(440pt 幅)の 852×1847 画素。寸法はすべて原画の画素(m)で書き、k = 画面の欄の幅 / 852 で pt にする
// (6.9 インチでは k = 0.5164 = 1pt あたり 1.936 画素)。背景の絵は原画から切り出した板(Owner*Plate、tools/owner_screens.py)。
// 板は縮めるだけで、縦横の比は変えない。文字・ボタン・カードはアプリが描く(原画の寸法・色に合わせる)

/// 原画の寸法と色
enum OwnerArt {
    /// 原画の幅(画素)
    static let mockWidth: CGFloat = 852
    /// 原画の高さ(ホームは 1847、ほかは 1846)
    static let homeHeight: CGFloat = 1847
    static let screenHeight: CGFloat = 1846
    /// 6.9 インチの k(440 / 852)。文字の大きさはこれを基準(1 倍)にする
    static let k69: CGFloat = 440 / 852

    /// 欄の幅(画面の幅。iPad・横向きでは真ん中の欄)。560pt より広くしない(広い画面で絵と文字が大きくなりすぎないように)
    static func columnWidth(_ screenWidth: CGFloat) -> CGFloat { min(screenWidth, 560) }

    /// 窓の安全な領域(状態の表示・ホームのバー・横のノッチ)。画面は .ignoresSafeArea() で描くので、GeometryReader の値は 0 になる。そのため窓から読む
    @MainActor
    static func windowInsets() -> UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        return window?.safeAreaInsets ?? .zero
    }

    /// 上の帯のボタン(‹・ホームの印・リセット)の押す所を、状態の表示にかけない(2027-01-01 QA: 13 mini・16e・Plus の「シェアする」で、
    /// 44pt の押す所の上の 9〜24pt が状態の表示の中にあった)。印の見た目の位置(真ん中 cy)は変えず、押す所だけを下へずらす。
    /// 戻り値: 押す所の真ん中(position の y)と、その中で印を動かす量(offset の y。0 か負)
    @MainActor
    static func headerHit(cy: CGFloat, side: CGFloat) -> (center: CGFloat, dy: CGFloat) {
        let safeTop = windowInsets().top
        // 印の真ん中が状態の表示の中にあるとき(無いはず)は前のまま
        let top = cy >= safeTop ? max(cy - side / 2, safeTop) : cy - side / 2
        let center = top + side / 2
        return (center, cy - center)
    }

    /// 縦の短い iPhone(ホームボタンのある 16:9 の iPhone SE など。状態の表示が 20pt と低く、下にホームのバーが無い)
    static func isShortPhone(_ size: CGSize) -> Bool { size.width <= 440 && size.height < size.width * 2 }

    /// 縦の短い iPhone で、画面の上を詰める量(pt)。原画の上の余白は 6.9 インチの状態の表示(62pt = 120 画素)の分なので、
    /// 状態の表示の低い SE ではその差を詰める(全体を上へずらすだけ。絵の縮め・広げはしない)。ほかの iPhone・iPad では 0
    static func topLift(_ size: CGSize, k: CGFloat) -> CGFloat {
        isShortPhone(size) ? max(0, (120 * k - 24).rounded()) : 0
    }

    // MARK: 色(原画から取った値)

    /// 地の黒 #07080C(ホームの見出しのまわり)
    static let ink = Color(red: 0x07 / 255, green: 0x08 / 255, blue: 0x0C / 255)
    /// 強調の柿色 #FA7A0E(「1本」「試す」・見出しの印)
    static let orange = Color(red: 0xFA / 255, green: 0x7A / 255, blue: 0x0E / 255)
    /// 主ボタンの面(上 #FE9016 → 下 #F45A04。左上が明るい)
    static let buttonTop = Color(red: 0xFE / 255, green: 0x92 / 255, blue: 0x1A / 255)
    static let buttonBottom = Color(red: 0xF2 / 255, green: 0x55 / 255, blue: 0x03 / 255)
    /// 「コントラストを上げる」の主ボタンの面(白い文字が 4.5:1 以上: 上 #C24A00 で 4.9:1、下 #A63A00 で 6.5:1)
    static let buttonTopHigh = Color(red: 0xC2 / 255, green: 0x4A / 255, blue: 0x00 / 255)
    static let buttonBottomHigh = Color(red: 0xA6 / 255, green: 0x3A / 255, blue: 0x00 / 255)
    /// 主ボタンのまわりの光
    static let buttonGlow = Color(red: 1, green: 0x6A / 255, blue: 0x10 / 255)
    /// カードの面 #1B1B20(上)→ #17181D(下)
    static let cardTop = Color(red: 0x1D / 255, green: 0x1D / 255, blue: 0x22 / 255)
    static let cardBottom = Color(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1D / 255)
    /// カードの縁(明るい細い線)
    static let cardEdge = Color.white.opacity(0.10)
    /// 本文の白・補足の灰色(地 #07080C の上でどちらも 4.5:1 より高い: 0.82 の白で 12:1、0.62 で 6.8:1)
    static let text = Color.white
    static let textSoft = Color.white.opacity(0.82)
    static let textDim = Color.white.opacity(0.70)
}

/// 文字の大きさ: 原画の 6.9 インチの pt(design)× 画面の倍率(z = k / k69)× 文字の大きさの設定(標準で 1)
struct OwnerScale {
    /// 1 画素(原画)= k pt
    let k: CGFloat
    /// 文字の大きさの設定の倍率(標準 = 1)
    let type: CGFloat
    var z: CGFloat { k / OwnerArt.k69 }
    /// 原画の画素 → pt
    func m(_ px: CGFloat) -> CGFloat { px * k }
    /// 文字の pt(6.9 インチの標準の文字の大きさで design pt)
    func font(_ design: CGFloat) -> CGFloat { design * z * type }
}

// MARK: - 板(背景の絵)の一部

/// 板(原画から切り出した背景の絵)の rect(原画の画素)の所を、k 倍で描く。縦横の比は変えない。
/// fade*: その辺から内側へ、原画の画素でその幅だけ透明から不透明へなめらかに(ほかの絵・地の色とつなぐ所だけ)
struct PlatePiece: View {
    let name: String
    let plateSize: CGSize
    let rect: CGRect
    let k: CGFloat
    var fadeTop: CGFloat = 0
    var fadeBottom: CGFloat = 0
    var fadeLeading: CGFloat = 0
    var fadeTrailing: CGFloat = 0

    var body: some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .frame(width: plateSize.width * k, height: plateSize.height * k)
            .offset(x: -rect.minX * k, y: -rect.minY * k)
            .frame(width: rect.width * k, height: rect.height * k, alignment: .topLeading)
            .clipped()
            .mask(Self.fade(length: rect.height, start: fadeTop, end: fadeBottom, axis: .vertical))
            .mask(Self.fade(length: rect.width, start: fadeLeading, end: fadeTrailing, axis: .horizontal))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// 両端からのフェードの帯(長さ length の中で、始め start・終わり end の画素)
    static func fade(length: CGFloat, start: CGFloat, end: CGFloat, axis: Axis) -> LinearGradient {
        let a = min(0.5, max(0, start / max(1, length)))
        let b = min(0.5, max(0, end / max(1, length)))
        var stops: [Gradient.Stop] = []
        stops.append(.init(color: a > 0 ? .clear : .black, location: 0))
        if a > 0 { stops.append(.init(color: .black, location: a)) }
        if b > 0 { stops.append(.init(color: .black, location: 1 - b)) }
        stops.append(.init(color: b > 0 ? .clear : .black, location: 1))
        return LinearGradient(stops: stops,
                              startPoint: axis == .vertical ? .top : .leading,
                              endPoint: axis == .vertical ? .bottom : .trailing)
    }
}

/// オーナーの原画の画面の板(できあがりは 2026-12-31 から。原画は 850×1850)
enum OwnerPlate {
    case home, prepare, working, result

    var name: String {
        switch self {
        case .home: return "OwnerHomePlate"
        case .prepare: return "OwnerPreparePlate"
        case .working: return "OwnerWorkingPlate"
        case .result: return "OwnerResultPlate"
        }
    }

    var size: CGSize {
        if self == .result { return CGSize(width: ResultLayout.mockWidth, height: ResultLayout.mockHeight) }
        return CGSize(width: OwnerArt.mockWidth, height: self == .home ? OwnerArt.homeHeight : OwnerArt.screenHeight)
    }

    /// 上の絵と下の絵の分かれ目(原画の画素)。上は内容と一緒に動き(スクロール)、下は画面の下に付ける。
    /// 6.9 インチの標準の文字の大きさでは、2 つはちょうど原画どおりにつながる(重なる所は同じ画素)
    var split: CGFloat {
        switch self {
        case .home: return 1010
        case .prepare: return 830
        case .working: return 1140
        case .result: return 1000
        }
    }
}

/// 画面の背景: 地の黒 + 板の下の部分(画面の下に付ける)+ 広い画面では四隅の光。
/// 板の上の部分は内容と一緒に描く(`PlateTop`)
struct PlateBackdrop: View {
    let plate: OwnerPlate
    let k: CGFloat
    /// 欄の幅(画面より狭いとき、左右をなめらかに地の黒へ)
    let column: CGFloat

    var body: some View {
        GeometryReader { geo in
            let s = plate.size
            let narrow = column < geo.size.width - 1
            ZStack(alignment: .bottom) {
                OwnerArt.ink
                if narrow {
                    // 広い画面: 画面の左上・右下の角にも原画の角の光
                    // 写真の札(絵の真ん中)より上だけ
                    PlatePiece(name: plate.name, plateSize: s, rect: CGRect(x: 0, y: 0, width: 300, height: 360),
                               k: k, fadeBottom: 180, fadeTrailing: 170)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    PlatePiece(name: plate.name, plateSize: s,
                               rect: CGRect(x: s.width - 340, y: s.height - 560, width: 340, height: 560),
                               k: k, fadeTop: 280, fadeLeading: 200)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                let bottom = PlatePiece(name: plate.name, plateSize: s,
                                        rect: CGRect(x: 0, y: plate.split, width: s.width, height: s.height - plate.split),
                                        k: k, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
                // 画面の下に付ける(縦の短い画面でも、下の角の光が画面の下に来るように)
                bottom.frame(width: column)
                if geo.size.height >= s.height * k - 1 && geo.size.height <= s.height * k + 8 {
                    // 縦が原画の高さとほぼ同じ(6.9 インチなど、iPhone の縦): 上の部分とちょうどつながる所(原画の split の行)に置く。
                    // 原画は 6.9 インチの画面より 5 画素短いので、その下の数 pt には、上の「画面の下に付けた」絵の最後の行が見える
                    bottom.frame(width: column)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, plate.split * k)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// 板の上の部分(内容と一緒に動く)。下の端は、下の部分とつなぐために 70 画素で透明へ
struct PlateTop: View {
    let plate: OwnerPlate
    let k: CGFloat
    let narrow: Bool
    /// 写真の札(絵)より上だけ(とても大きな文字で、文字が絵に重ならないように)。原画の画素の高さ
    var topOnly: CGFloat? = nil

    var body: some View {
        let s = plate.size
        if let h = topOnly {
            PlatePiece(name: plate.name, plateSize: s, rect: CGRect(x: 0, y: 0, width: s.width, height: h),
                       k: k, fadeBottom: h * 0.45, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
        } else {
            PlatePiece(name: plate.name, plateSize: s, rect: CGRect(x: 0, y: 0, width: s.width, height: plate.split + 70),
                       k: k, fadeBottom: 70, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
        }
    }
}

// MARK: - 自分の動画のコマ(板のサンプルの写真の札の上に重ねる)

/// 板の上の写真の札 1 枚の 4 つの角(原画の画素、左上・右上・右下・左下。札の白い縁の外側の接線の交点)
struct CardQuad: Sendable, Equatable {
    let tl: CGPoint, tr: CGPoint, br: CGPoint, bl: CGPoint

    /// 札の幅・高さの目安(原画の画素。上の辺・左の辺の長さ)
    var width: CGFloat { hypot(tr.x - tl.x, tr.y - tl.y) }
    var height: CGFloat { hypot(bl.x - tl.x, bl.y - tl.y) }

    /// 原画の画素の 4 点を k 倍した点。grow: 真ん中から外へ広げる画素(板のサンプルの札の縁がはみ出して見えないように)
    func scaled(_ k: CGFloat, grow: CGFloat = 3) -> [CGPoint] {
        let cx = (tl.x + tr.x + br.x + bl.x) / 4, cy = (tl.y + tr.y + br.y + bl.y) / 4
        return [tl, tr, br, bl].map { p in
            let dx = p.x - cx, dy = p.y - cy, d = max(1, hypot(dx, dy))
            return CGPoint(x: (p.x + dx / d * grow) * k, y: (p.y + dy / d * grow) * k)
        }
    }

    /// 幅 w・高さ h の四角を、4 つの点(左上・右上・右下・左下)に写す射影(CATransform3D の行ベクトルの形)。
    /// Heckbert の正方形 → 四角形の式。写せない(3 点が一直線)ときは nil
    static func projection(width w: CGFloat, height h: CGFloat, to p: [CGPoint]) -> CATransform3D? {
        guard p.count == 4, w > 0, h > 0 else { return nil }
        let (x0, y0, x1, y1) = (p[0].x, p[0].y, p[1].x, p[1].y)
        let (x2, y2, x3, y3) = (p[2].x, p[2].y, p[3].x, p[3].y)
        let dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2
        let sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3
        let den = dx1 * dy2 - dx2 * dy1
        guard abs(den) > 1e-9 else { return nil }
        let g = (sx * dy2 - dx2 * sy) / den
        let hh = (dx1 * sy - sx * dy1) / den
        // 正方形 (u, v) ∈ [0,1]² → 四角形: x = (a u + b v + c) / (g u + h v + 1)
        let a = x1 - x0 + g * x1, b = x3 - x0 + hh * x3, c = x0
        let d = y1 - y0 + g * y1, e = y3 - y0 + hh * y3, f = y0
        // u = x / w, v = y / h
        var t = CATransform3DIdentity
        t.m11 = a / w; t.m21 = b / h; t.m41 = c
        t.m12 = d / w; t.m22 = e / h; t.m42 = f
        t.m13 = 0; t.m23 = 0; t.m33 = 1; t.m43 = 0
        t.m14 = g / w; t.m24 = hh / h; t.m44 = 1
        return t
    }

    /// 射影で点を写す(テスト用)
    static func apply(_ t: CATransform3D, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let w = x * t.m14 + y * t.m24 + t.m44
        return CGPoint(x: (x * t.m11 + y * t.m21 + t.m41) / w, y: (x * t.m12 + y * t.m22 + t.m42) / w)
    }
}

/// 写真の札 1 枚(白い縁・角丸)を、板の上の札の 4 つの角に合わせて重ねる。描くのは自分の動画のコマ(サンプルの時は描かない)
struct QuadCard<Content: View>: View {
    let quad: CardQuad
    let k: CGFloat
    /// 角の丸み・縁の太さ(原画の画素)
    var radius: CGFloat = 30
    var border: CGFloat = 6
    @ViewBuilder let content: () -> Content

    var body: some View {
        // 札を原画の画素の大きさで作ってから、4 つの角に写す(写すと k 倍の点になる)
        let w = quad.width, h = quad.height
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let card = ZStack {
            Rectangle().fill(Color(white: 0.16))
            content()
        }
        .frame(width: w, height: h)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(white: 0.93), lineWidth: border))
        .frame(width: w, height: h, alignment: .topLeading)
        if let t = CardQuad.projection(width: w, height: h, to: quad.scaled(k)) {
            card
                .projectionEffect(ProjectionTransform(t))
                .frame(width: 1, height: 1, alignment: .topLeading)    // 写した先の位置は板の左上からの絶対位置
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
        }
    }
}

/// 自分の動画のコマの絵(札の中をいっぱいに埋める)。まだ無いときは読み込み中の印
struct FrameFill: View {
    let image: UIImage?
    var loading = false

    var body: some View {
        GeometryReader { g in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
            } else if loading {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - 主ボタン(柿色のカプセル)

/// オーナーの原画の主ボタン: 柿色のカプセル(上が明るい縦のグラデーション + 左上の明るさ)、まわりに柿色の光。
/// 押せない時は暗い灰色の面に読める灰色の文字
struct OwnerPrimaryButtonStyle: ButtonStyle {
    let height: CGFloat
    var glow: CGFloat = 16
    /// 処理の途中(保存中など)。押せないが、柿色の面のまま(できあがりの「保存しています」)
    var busy = false
    /// まわりの光の濃さ(できあがりの原画は弱い光)
    var glowOpacity: Double = 0.55
    func makeBody(configuration: Configuration) -> some View {
        OwnerPrimaryButton(configuration: configuration, height: height, glow: glow, busy: busy, glowOpacity: glowOpacity)
    }
}

private struct OwnerPrimaryButton: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let glow: CGFloat
    let busy: Bool
    let glowOpacity: Double
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = Capsule(style: .continuous)
        let lit = isEnabled || busy
        // 「コントラストを上げる」: 白い文字が 4.5:1 以上になる濃い柿色(ふつうの設定では原画の色のまま)
        let high = contrast == .increased
        configuration.label
            .foregroundStyle(lit ? Color.white : Color.white.opacity(0.62))
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                if lit {
                    ZStack {
                        shape.fill(LinearGradient(colors: high ? [OwnerArt.buttonTopHigh, OwnerArt.buttonBottomHigh]
                                                               : [OwnerArt.buttonTop, OwnerArt.buttonBottom],
                                                  startPoint: .top, endPoint: .bottom))
                        // 左上の明るさ・右の少し濃い所(原画のボタンの面)
                        shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.04)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                        shape.strokeBorder(.white.opacity(0.16), lineWidth: 1)
                    }
                    .shadow(color: OwnerArt.buttonGlow.opacity(glowOpacity), radius: glow * 0.9, y: glow * 0.15)
                } else {
                    shape.fill(Color.white.opacity(0.12))
                }
            }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// 暗いガラスの面(カード・行・チップ・処理中のカプセル)
struct GlassFill: View {
    var radius: CGFloat? = nil          // nil = カプセル
    var top: Color = OwnerArt.cardTop
    var bottom: Color = OwnerArt.cardBottom
    var edge: Color = OwnerArt.cardEdge

    var body: some View {
        if let radius {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [edge, edge.opacity(0.4)], startPoint: .top, endPoint: .bottom),
                                            lineWidth: 1))
        } else {
            let shape = Capsule(style: .continuous)
            shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [edge, edge.opacity(0.4)], startPoint: .top, endPoint: .bottom),
                                            lineWidth: 1))
        }
    }
}

/// 文の中の 1 語だけ柿色にする(「選ぶだけで1本に」の「1本」など)。語が無ければ全体を白で
func highlighted(_ text: String, _ word: String) -> AttributedString {
    var s = AttributedString(text)
    s.foregroundColor = OwnerArt.text
    if let r = s.range(of: word) { s[r].foregroundColor = OwnerArt.orange }
    return s
}

extension View {
    /// iOS 26 のスクロールの上の端のぼかし(内容が帯の下に入ったときの効果)を出さない。原画の背景の絵がそのまま見えるように
    func noTopEdgeEffect() -> some View {
        modifier(NoTopEdgeEffect())
    }
}

private struct NoTopEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

// MARK: - ほかの画面の部品(できあがり・シート・このアプリについて。2026-12-30)
// オーナーの原画の 3 画面と同じ言葉で描く: 地の黒 #07080C、暗いガラスのカード(GlassFill)、柿色の縦の棒の見出し、
// 柿色のカプセルの主ボタン(OwnerPrimaryButtonStyle)、ガラスのカプセルの 2 番目のボタン(「変更」「中止」と同じ)、
// 選んだ印(柿色の丸に白いチェック / 白い輪)、強調の柿色 #FA7A0E。原画の画素ではなく文字の大きさの設定で伸びる pt で書く
// (原画の 6.9 インチの値: 見出しの棒 9×28 画素 = 4.6×14.5pt、カードの角 32 画素 = 16.5pt)

extension OwnerArt {
    /// シートの地(地の黒より 1 段明るい。後ろの暗くなった画面とシートの端を見分ける)
    static let sheet = Color(red: 0x0D / 255, green: 0x0E / 255, blue: 0x13 / 255)
    /// カードの角(原画の「選択した動画」のカード 32 画素)
    static let cardRadius: CGFloat = 16
    /// 柿色の薄い面(アイコンの丸・「戻す」「直した」の面)。カードの上で柿色の文字が 4.5:1 以上
    static let orangeSoft = OwnerArt.orange.opacity(0.16)
    /// 消した字幕など、退いたカードの面
    static let recessed = Color.white.opacity(0.035)
}

/// 原画の板(作る前の確認の板)の角の光だけを、画面の角に薄く置く。絵の無い滑らかな光だけを使う
/// (左上 = 原画の (0,0)-(300,360)、右下 = (512,1286)-(852,1846)。どちらもフィルム・写真の札が無い所)。
/// 文字・動画の後ろには置かない(右下は画面の下の余白、左上は上の帯の後ろ)
struct OwnerCornerGlow: View {
    var topLeading = false
    var bottomTrailing = true
    /// 光の強さ(1 = 原画のまま)
    var strength: Double = 1
    /// 大きさの倍率(1 = 6.9 インチの原画と同じ。シートでは小さく)
    var scale: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let k = OwnerArt.columnWidth(geo.size.width) / OwnerArt.mockWidth * scale
            let s = OwnerPlate.prepare.size
            ZStack {
                if topLeading {
                    PlatePiece(name: OwnerPlate.prepare.name, plateSize: s, rect: CGRect(x: 0, y: 0, width: 300, height: 360),
                               k: k, fadeBottom: 180, fadeTrailing: 170)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if bottomTrailing {
                    PlatePiece(name: OwnerPlate.prepare.name, plateSize: s,
                               rect: CGRect(x: s.width - 340, y: s.height - 560, width: 340, height: 560),
                               k: k, fadeTop: 280, fadeLeading: 200)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .opacity(strength)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 見出し(左に柿色の縦の棒。作る前の確認の「選択した動画」「仕上がりスタイル」と同じ形)
struct OwnerSectionHeader: View {
    let text: String
    @ScaledMetric(relativeTo: .subheadline) private var bar: CGFloat = 14.5

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 12) {
            Capsule()
                .fill(OwnerArt.orange)
                .frame(width: 4.6, height: bar)
            Text(text)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// 暗いガラスのカード(原画の「選択した動画」のカードの面)
    func ownerCard(padding: CGFloat = 16, radius: CGFloat = OwnerArt.cardRadius) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassFill(radius: radius))
    }

    /// シートの見た目: 原画の地の色・右下に角の光(小さく薄く)・柿色の印
    func ownerSheet(glow: Bool = true) -> some View {
        modifier(OwnerSheetModifier(glow: glow))
    }
}

private struct OwnerSheetModifier: ViewModifier {
    let glow: Bool
    func body(content: Content) -> some View {
        let base = content
            .tint(OwnerArt.orange)
            .environment(\.colorScheme, .dark)
        if #available(iOS 18.0, *) {
            base
                .presentationBackground { background }
                .presentationDragIndicator(.visible)
                .presentationSizing(.form)
        } else {
            base
                .presentationBackground { background }
                .presentationDragIndicator(.visible)
        }
    }

    private var background: some View {
        ZStack {
            OwnerArt.sheet
            if glow { OwnerCornerGlow(bottomTrailing: true, strength: 0.75, scale: 0.8) }
        }
    }
}

/// 2 番目のボタン: 暗いガラスのカプセルに白い文字(原画の「変更」「中止」と同じ面)。主ボタンと同じ高さ
struct OwnerGlassButtonStyle: ButtonStyle {
    var height: CGFloat = 56
    var fullWidth = true
    func makeBody(configuration: Configuration) -> some View {
        OwnerGlassButton(configuration: configuration, height: height, fullWidth: fullWidth)
    }
}

private struct OwnerGlassButton: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.headline.weight(.bold))
            .foregroundStyle(isEnabled ? OwnerArt.text : OwnerArt.textDim)
            .labelStyle(SpacedLabelStyle())
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
            .background(GlassFill(top: Color(white: 0.17), bottom: Color(white: 0.135), edge: .white.opacity(0.12)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 小さなガラスのチップ(「外す」「動画を選ぶ」。原画の「変更」と同じ形): 高さ 34(当たりは 44)。soft は柿色の薄い面(「戻す」)
struct OwnerChipStyle: ButtonStyle {
    var soft = false
    func makeBody(configuration: Configuration) -> some View {
        OwnerChip(configuration: configuration, soft: soft)
    }
}

private struct OwnerChip: View {
    let configuration: ButtonStyleConfiguration
    let soft: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(!isEnabled ? OwnerArt.textDim : (soft ? OwnerArt.orange : OwnerArt.text))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 34)
            .background {
                if soft {
                    Capsule().fill(OwnerArt.orangeSoft)
                        .overlay(Capsule().strokeBorder(OwnerArt.orange.opacity(0.45), lineWidth: 1))
                } else {
                    GlassFill(top: Color(white: 0.17), bottom: Color(white: 0.145), edge: .white.opacity(0.09))
                }
            }
            .opacity(isEnabled ? 1 : 0.6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 選んだ印(作る前の確認のスタイルのカードと同じ): 柿色の丸に白いチェック / 薄い白い輪
struct OwnerSelectMark: View {
    let selected: Bool
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 23

    var body: some View {
        Group {
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Circle().fill(OwnerArt.orange))
            } else {
                Circle()
                    .fill(Color.black.opacity(0.35))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.8))
                    .frame(width: size * 0.84, height: size * 0.84)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 選べるカードの面: 暗いガラス、選んだときは柿色の太い縁と光(スタイルのカードと同じ)
struct OwnerSelectableFill: View {
    let selected: Bool
    var radius: CGFloat = OwnerArt.cardRadius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [OwnerArt.cardTop, OwnerArt.cardBottom], startPoint: .top, endPoint: .bottom))
            if selected {
                shape.strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.20),
                                                           Color(red: 0.98, green: 0.45, blue: 0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 3.5)
                    .shadow(color: OwnerArt.buttonGlow.opacity(0.7), radius: 9)
            } else {
                shape.strokeBorder(OwnerArt.cardEdge, lineWidth: 1)
            }
        }
    }
}

/// アイコンの丸(柿色の印に柿色の薄い面。できあがりの道具・音楽・このアプリについて)
struct OwnerIconBadge: View {
    let systemName: String
    var size: CGFloat = 34
    var font: Font = .body.weight(.semibold)

    var body: some View {
        Image(systemName: systemName)
            .font(font)
            .foregroundStyle(OwnerArt.orange)
            .frame(width: size, height: size)
            .background(Circle().fill(OwnerArt.orangeSoft))
            .accessibilityHidden(true)
    }
}

/// 知らせの一覧(暗いガラス・`info.circle`)。できあがりの「素材が少ないため…」など
struct OwnerNotesCard: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(notes, id: \.self) { OwnerNoteLine(text: $0) }
        }
        .ownerCard(padding: 13, radius: 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notesCard")
    }
}

struct OwnerNoteLine: View {
    let text: String
    var body: some View {
        Label {
            Text(text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.footnote)
        .foregroundStyle(OwnerArt.textSoft)
    }
}

/// 板の rect(原画の画素)の所を、縦横べつの倍率で width × height(pt)に描く(なめらかな光だけの所を、縦の短い画面で伸び縮みさせるため)。
/// fade*: その辺から内側へ、pt でその幅だけ透明から不透明へ
struct StretchPiece: View {
    let name: String
    let plateSize: CGSize
    let rect: CGRect
    let width: CGFloat
    let height: CGFloat
    var fadeTop: CGFloat = 0
    var fadeBottom: CGFloat = 0
    var fadeLeading: CGFloat = 0
    var fadeTrailing: CGFloat = 0

    var body: some View {
        let sx = width / max(1, rect.width), sy = height / max(1, rect.height)
        Image(name)
            .resizable()
            .interpolation(.high)
            .frame(width: plateSize.width * sx, height: plateSize.height * sy)
            .offset(x: -rect.minX * sx, y: -rect.minY * sy)
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
            .mask(PlatePiece.fade(length: height, start: fadeTop, end: fadeBottom, axis: .vertical))
            .mask(PlatePiece.fade(length: width, start: fadeLeading, end: fadeTrailing, axis: .horizontal))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// スクロールした中身が状態の表示・上のボタンの後ろに来たときだけ、画面の上を地の黒で薄く覆う(止まっている時は何も描かない = 原画どおり)
struct ScrolledScrim: View {
    let visible: Bool
    let height: CGFloat

    var body: some View {
        LinearGradient(stops: [.init(color: OwnerArt.ink.opacity(0.96), location: 0),
                               .init(color: OwnerArt.ink.opacity(0.85), location: 0.55),
                               .init(color: OwnerArt.ink.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .top)
            .opacity(visible ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: visible)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// スクロールの中身の上の端が、名前の座標で上へ動いたか(4pt より多く)を知らせる
    func reportScrolled(in space: String, _ onChange: @escaping (Bool) -> Void) -> some View {
        background(GeometryReader { g in
            let y = g.frame(in: .named(space)).minY
            Color.clear
                .onAppear { onChange(y < -4) }
                .onChange(of: y < -4) { _, v in onChange(v) }
        })
    }
}
