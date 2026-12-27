import SwiftUI
import UIKit
import VAECore

// 画面の部品(デザイン v4「動画が主役の、あたたかい道具」。vae-eval/design-v4/DESIGN_SPEC.md)。
// 色は Asset Catalog の色(ライト・ダーク・コントラストを上げる設定で変わる)だけを使う。システムの灰色は画面の面に使わない。
// 書体はシステムの書体(ヒラギノ角ゴ・SF Pro)だけ。`.rounded` は使わない(英字だけ丸くなり日本語と混ざるため)。
// 文言の決まり: 数字・英字と日本語の間に半角スペースを入れない。かっこは全角（）

/// 色の名前(仕様 3.1)。名前は Asset Catalog の colorset と同じ
enum Palette {
    /// 柿色(ライト #C8402A / ダーク #FF8A66)。主ボタンの面・選んだ印・進み具合・文字のボタン
    static let accent = Color("AccentColor")
    /// 主ボタンの上の文字(ライト 白 / ダーク #1A0D08)
    static let onAccent = Color("OnAccent")
    /// 生成り(ライト #FAF7F2 / ダーク #121110)。ホーム・作る前の確認・シートの地
    static let background = Color("AppBackground")
    /// カード・タイルの面
    static let surface = Color("Surface")
    /// 2 番目のボタン・チップ・押せない主ボタンの面
    static let neutralFill = Color("NeutralFill")
    /// 区切り線・カードの縁
    static let hairline = Color("Hairline")
    static let textPrimary = Color("TextPrimary")
    /// 補足の文字(コントラストを上げる設定では本文と同じ色)
    static let textSecondary = Color("TextSecondary")
    /// 印だけ(選んでいない丸など)。意味のある文には使わない
    static let textTertiary = Color("TextTertiary")
    static let accentSoft = Color("AccentSoft")
    static let accentSoftText = Color("AccentSoftText")
    static let warnFill = Color("WarnFill")
    static let warnIcon = Color("WarnIcon")
    /// 消す・破棄の文字(ライト #B3261E / ダーク #FF7A6E。システムの赤は生成りの上で 3.3:1 と読みにくいため)
    static let destructiveText = Color("DestructiveText")
    /// 処理中・できあがりの暗い舞台(ライトでも同じ #0B0B0C)
    static let stage = Color("StageBackground")
    /// ホームのコマの帯(アイコンの帯と同じ色 #2B1712)
    static let band = Color(red: 0x2B / 255, green: 0x17 / 255, blue: 0x12 / 255)
    /// ホームの大きなコマの影の色 #3A1A10
    static let heroShadow = Color(red: 0x3A / 255, green: 0x1A / 255, blue: 0x10 / 255)
    /// アイコンの前のコマの縁の色 #FFF8F3
    static let iconCard = Color(red: 1, green: 0xF8 / 255, blue: 0xF3 / 255)
    /// アイコンの地のグラデーション(#FF9A62 → #D9482A)。グラデーションはアイコンだけに使う
    static var iconGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 1, green: 0x9A / 255, blue: 0x62 / 255), Color(red: 0xD9 / 255, green: 0x48 / 255, blue: 0x2A / 255)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    /// アクセントの色の上の文字(前からの名前。Palette.onAccent と同じ)
    static let onAccent = Palette.onAccent
}

// MARK: - ボタン(仕様 6.1)

/// 主ボタン(1 つの画面に 1 つだけ): 柿色の面・角 16・高さ最小 56。押せない時は NeutralFill の面に読める灰色の文字
struct PrimaryButtonStyle: ButtonStyle {
    /// 横幅いっぱい(false なら自分の幅)
    var fullWidth = true
    var height: CGFloat = 56
    /// 処理の途中(保存中など)。押せないが、柿色の面のまま
    var busy = false
    func makeBody(configuration: Configuration) -> some View {
        FilledButton(configuration: configuration, primary: true, fullWidth: fullWidth, height: height, busy: busy)
    }
}

/// 2 番目のボタン: 主と同じ形で NeutralFill の面
struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth = true
    var height: CGFloat = 56
    func makeBody(configuration: Configuration) -> some View {
        FilledButton(configuration: configuration, primary: false, fullWidth: fullWidth, height: height, busy: false)
    }
}

private struct FilledButton: View {
    let configuration: ButtonStyleConfiguration
    let primary: Bool
    let fullWidth: Bool
    let height: CGFloat
    let busy: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 文字の大きさの設定に合わせて高さを伸ばす(56 を基準に)
    @ScaledMetric(relativeTo: .headline) private var scaled: CGFloat = 56

    private var fill: Color {
        if primary { return (isEnabled || busy) ? Palette.accent : Palette.neutralFill }
        return Palette.neutralFill
    }

    private var foreground: Color {
        if primary { return (isEnabled || busy) ? Palette.onAccent : Palette.textSecondary }
        return isEnabled ? Palette.textPrimary : Palette.textTertiary
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        configuration.label
            .font(.headline)
            .foregroundStyle(foreground)
            .tint(foreground)
            .multilineTextAlignment(.center)
            .labelStyle(SpacedLabelStyle())
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height * scaled / 56)
            .background(shape.fill(fill))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// アイコンと文字の間を 8pt に(仕様 6.1)
struct SpacedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}

/// 文字だけのボタン(柿色の文字、44pt の当たり)
struct TextButtonStyle: ButtonStyle {
    var font: Font = .headline
    /// 文字の色(nil なら柿色、消すボタンは DestructiveText)。「すべて元に戻す」は TextSecondary(柿色の「元に戻す」と見分けるため)
    var color: Color?
    func makeBody(configuration: Configuration) -> some View {
        TextButton(configuration: configuration, font: font, color: color)
    }
}

private struct TextButton: View {
    let configuration: ButtonStyleConfiguration
    let font: Font
    let color: Color?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(font)
            .foregroundStyle(!isEnabled ? Palette.textTertiary
                             : (color ?? (configuration.role == .destructive ? Palette.destructiveText : Palette.accent)))
            .multilineTextAlignment(.center)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 小さなチップ(「選び直す」「外す」など): カプセル・高さ 32(当たりは 44)
struct ChipButtonStyle: ButtonStyle {
    /// 柿色の薄い面(「戻す」)
    var soft = false
    func makeBody(configuration: Configuration) -> some View {
        ChipButton(configuration: configuration, soft: soft)
    }
}

private struct ChipButton: View {
    let configuration: ButtonStyleConfiguration
    let soft: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(!isEnabled ? Palette.textTertiary : (soft ? Palette.accentSoftText : Palette.textPrimary))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background(Capsule().fill(soft ? Palette.accentSoft : Palette.neutralFill))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 押した時に少し薄くするだけ(カード・タイル)
struct PressDimStyle: ButtonStyle {
    var pressed: Double = 0.7
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? pressed : 1)
    }
}

// MARK: - カード(仕様 6.2)

/// カードの面: Surface・角 16・影 1 段(ライトだけ)。ダークとコントラストを上げる設定では 1pt の Hairline の縁で分ける
struct CardShape: View {
    var fill: Color = Palette.surface
    var radius: CGFloat = 16
    /// 選んだ時の縁(柿色)の太さ。0 なら無し
    var selectedBorder: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let hairline = (scheme == .dark || contrast == .increased) && selectedBorder == 0
        shape.fill(fill)
            .shadow(color: scheme == .light ? .black.opacity(0.06) : .clear, radius: 1.5, y: 1)
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: hairline ? 1 : 0))
            .overlay(shape.strokeBorder(Palette.accent, lineWidth: selectedBorder))
    }
}

struct CardBackground: ViewModifier {
    var padding: CGFloat = 16
    var fill: Color = Palette.surface
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardShape(fill: fill, radius: radius))
    }
}

extension View {
    func card(padding: CGFloat = 16, fill: Color = Palette.surface, radius: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding, fill: fill, radius: radius))
    }

    /// 自分の高さを読む(iPad の横のできあがりで、右の欄の高さに使う)
    func readHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { onChange(g.size.height) }
                .onChange(of: g.size.height) { _, h in onChange(h) }
        })
    }
}

// MARK: - 知らせ(仕様 6.3)

/// 知らせの一覧(Surface の面・角 14)
struct NotesCard: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(notes, id: \.self) { n in
                NoteLine(text: n)
            }
        }
        .card(padding: 13, radius: 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notesCard")
    }
}

/// `info.circle` + 補足の文字
struct NoteLine: View {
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
        .foregroundStyle(Palette.textSecondary)
    }
}

// MARK: - サムネイル(仕様 6.4)

/// 選んだ動画の絵(4:3、角 12、長さを右下に)。width が nil なら、渡された幅いっぱい(iPad の格子)
struct ClipThumbnail: View {
    let clip: StagedClip
    var width: CGFloat? = 112
    /// 大きな絵(iPad)。長さの札を少し大きくする
    var large = false

    var body: some View {
        Rectangle()
            .fill(Palette.neutralFill)
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .frame(width: width)
            .overlay {
                if let img = clip.thumbnail {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else if clip.loading {
                    ProgressView()
                } else if clip.failed {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let d = clip.duration {
                    Text(d < 1 ? "1秒未満" : Format.duration(d))
                        .font((large ? Font.footnote : Font.caption2).weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, large ? 8 : 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.45)))
                        .padding(large ? 8 : 6)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)   // 絵の上の小さな札は大きくしない(絵が隠れる。読み上げでは長さを読む)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(clip.failed ? "\(clip.name)、読み込めませんでした"
                                : "\(clip.name)\(clip.duration.map { "、" + Format.seconds($0) } ?? "")")
    }
}

// MARK: - スタイルの見本(仕様 6.5)

/// ユーザーの 1 本目の動画の絵で、仕上がりの違い(横・縦と字幕・映画の帯)を小さく見せる。読み上げには出さない
struct StylePreview: View {
    let styleID: String
    /// 1 本目の動画の絵(無ければサンプルのコマ、それも無ければ NeutralFill の面)
    let image: UIImage?
    /// 撮影日(Vlog の見本の左上に「12.24」)
    var day: TitlePlanner.Day?
    var scale: CGFloat = 1
    /// SNS の縦の見本で、絵のどこを真ん中にするか(横の位置 0〜1)。サンプルの夕暮れは太陽が右寄りなので、そこに合わせる
    var focusX: CGFloat = 0.5

    var body: some View {
        content
            .frame(width: 80 * scale, height: 64 * scale)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch styleID {
        case EditStyle.sns.id:
            frame(width: 36 * scale, height: 64 * scale, radius: 7 * scale, focusX: focusX)
                .overlay(alignment: .bottom) {
                    // 字幕の白い横棒(下から 25%)
                    RoundedRectangle(cornerRadius: 2.5 * scale, style: .continuous)
                        .fill(.white.opacity(0.9))
                        .frame(width: 36 * scale * 0.7, height: 5 * scale)
                        .padding(.bottom, 64 * scale * 0.25 - 2.5 * scale)
                }
        case EditStyle.cinema.id:
            frame(width: 80 * scale, height: 45 * scale, radius: 8 * scale)
                .overlay {
                    // 上下の黒い帯(各 高さの 15%)
                    VStack(spacing: 0) {
                        Color.black.opacity(0.7).frame(height: 45 * scale * 0.15)
                        Spacer(minLength: 0)
                        Color.black.opacity(0.7).frame(height: 45 * scale * 0.15)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8 * scale, style: .continuous))
                }
        default:
            frame(width: 80 * scale, height: 45 * scale, radius: 8 * scale)
                .overlay(alignment: .topLeading) {
                    if let day {
                        Text("\(day.month).\(day.day)")
                            .font(.system(size: 9 * scale, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 1)
                            .padding(.leading, 6 * scale)
                            .padding(.top, 4 * scale)
                    }
                }
        }
    }

    private func frame(width: CGFloat, height: CGFloat, radius: CGFloat, focusX: CGFloat = 0.5) -> some View {
        Rectangle()
            .fill(Palette.neutralFill)
            .frame(width: width, height: height)
            .overlay {
                if let image {
                    let shownW = Self.filledWidth(image.size, width: width, height: height)
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: shownW, height: max(height, width * image.size.height / max(1, image.size.width)))
                        .offset(x: Self.cropOffset(shownWidth: shownW, width: width, focusX: focusX))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// 枠を埋めるように広げた絵の幅
    nonisolated static func filledWidth(_ image: CGSize, width: CGFloat, height: CGFloat) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return width }
        return max(width, height * image.width / image.height)
    }

    /// 絵の focusX の位置が枠の真ん中に来るように、横にずらす量(絵の端が枠の中に入らない範囲で)
    nonisolated static func cropOffset(shownWidth: CGFloat, width: CGFloat, focusX: CGFloat) -> CGFloat {
        let limit = max(0, (shownWidth - width) / 2)
        return min(limit, max(-limit, (0.5 - focusX) * shownWidth))
    }
}

// MARK: - 道具のタイル(仕様 6.7)

/// できあがりの道具(SNS用（縦）も作る・字幕を直す・音楽・AIが選んだ場面)
struct ToolItem: Identifiable {
    let id: String
    let title: String
    let value: String
    let icon: String
    /// 読み上げの名前(「SNS用（縦）も作る」など)
    let speech: String
    /// 読み上げの値(無ければ読まない)
    let speechValue: String?
    let action: () -> Void
}

struct ToolTile: View {
    let item: ToolItem
    /// 名前と値を縦に(iPad の 4 列)
    var vertical = false
    /// アイコンの丸を出す(とても大きな文字では出さない)
    var showsIcon = true
    /// 大きなタイルの高さ(iPad の縦のできあがり)。あるときは、上にアイコン、下に名前と値
    var largeHeight: CGFloat?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if let h = largeHeight { large(h) } else { regular }
    }

    /// iPad の縦のできあがりの大きなタイル: 上の左にアイコンの丸(44)、下の左に名前と値(2026-12-26、下の 3 割が空いた件)
    private func large(_ h: CGFloat) -> some View {
        Button(action: item.action) {
            VStack(alignment: .leading, spacing: 0) {
                if showsIcon {
                    Image(systemName: item.icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Palette.accentSoft))
                }
                Spacer(minLength: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.value)
                        .font(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: h, maxHeight: .infinity, alignment: .topLeading)
            .background(CardShape())
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressDimStyle())
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(item.speech)
        .accessibilityValue(item.speechValue ?? "")
        .accessibilityIdentifier(item.id)
    }

    private var regular: some View {
        Button(action: item.action) {
            let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                  : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
                if showsIcon {
                    Image(systemName: item.icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Palette.accentSoft))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.value)
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity, alignment: .leading)
            .background(CardShape())
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressDimStyle())
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(item.speech)
        .accessibilityValue(item.speechValue ?? "")
        .accessibilityIdentifier(item.id)
    }
}

/// 道具のタイルの格子: 2 列(奇数の時は最後を 2 列分)。iPad の縦は 4 列の大きなタイル。とても大きな文字では 1 列
struct ToolGrid: View {
    let items: [ToolItem]
    var columns = 2
    var showsIcon = true
    /// 大きなタイルの高さ(iPad の縦のできあがり)。nil なら中身の高さ
    var largeHeight: CGFloat?

    /// iPad の縦のできあがりの大きなタイルの高さ: 4 列の 1 つの幅の 0.85 倍(120〜210)。テストから使う
    nonisolated static func largeTileHeight(width: CGFloat, columns: Int = 4, spacing: CGFloat = 12) -> CGFloat {
        let n = CGFloat(max(1, columns))
        let tile = (width - spacing * (n - 1)) / n
        return min(210, max(120, (tile * 0.85).rounded()))
    }

    /// 行に分ける(テストから使う)
    nonisolated static func rows<T>(_ items: [T], columns: Int) -> [[T]] {
        let n = max(1, columns)
        return stride(from: 0, to: items.count, by: n).map { Array(items[$0..<min($0 + n, items.count)]) }
    }

    var body: some View {
        let rows = Self.rows(items, columns: columns)
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(row) { item in
                        ToolTile(item: item, vertical: columns >= 4, showsIcon: showsIcon, largeHeight: largeHeight)
                            .gridCellColumns(row.count == 1 && columns > 1 ? columns : 1)
                    }
                }
            }
        }
        // 自分の高さ(行ごとに中身の高さ)のまま。外から高さを広げられても、タイルを縦に伸ばさない(iPad の縦のできあがり)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - アプリの印(仕様 8.1・11)

/// アプリアイコン(tools/AppIcon.svg)と同じ形の小さな印: 柿色のグラデーションの角丸に、撮った動画のコマ 3 枚(前の 1 枚は夕暮れの絵)と、
/// それを束ねるフィルムの帯。再生の三角は使わない(小さな大きさで有名な動画アプリの印に見えないように。2026-12-25)。
/// 座標は SVG の 1024 の格子のまま書き、大きさに合わせて縮める。40pt より小さいときは帯の穴を省く。飾りなので読み上げには出さない
struct BrandMark: View {
    var size: CGFloat = 28

    /// 角丸の半径(大きさに対する割合。ホーム 28pt で 7、このアプリについて 64pt で 14 = 仕様の値)
    nonisolated static func cornerRadius(_ size: CGFloat) -> CGFloat { size * (size >= 48 ? 0.219 : 0.25) }

    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 1024
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: 512, y: 506)
            let card = CGRect(x: -250, y: -175, width: 500, height: 350)
            // 後ろの 2 枚(白 0.34・0.60)
            for (dx, dy, deg, alpha) in [(-30.0, -84.0, -11.0, 0.34), (24.0, -46.0, 7.0, 0.60)] {
                var c = ctx
                c.translateBy(x: dx, y: dy)
                c.rotate(by: .degrees(deg))
                c.fill(Path(roundedRect: card, cornerRadius: 60, style: .continuous), with: .color(.white.opacity(alpha)))
            }
            ctx.translateBy(x: 0, y: 40)
            // 前のコマ: 生成りの縁と、夕暮れの空・太陽
            ctx.fill(Path(roundedRect: card, cornerRadius: 60, style: .continuous), with: .color(Palette.iconCard))
            let win = CGRect(x: -214, y: -139, width: 428, height: 278)
            var w = ctx
            w.clip(to: Path(roundedRect: win, cornerRadius: 34, style: .continuous))
            w.fill(Path(win), with: .linearGradient(Gradient(colors: [Self.skyTop, Self.skyBottom]),
                                                    startPoint: CGPoint(x: 0, y: win.minY), endPoint: CGPoint(x: 0, y: win.maxY)))
            w.fill(Path(ellipseIn: CGRect(x: -140, y: -80, width: 140, height: 140)), with: .color(Self.sun))
            // 帯(コマより左右 40 はみ出す)と、裏へ回り込む折り目
            let band = CGRect(x: -290, y: 10, width: 580, height: 120)
            ctx.fill(Path(roundedRect: band, cornerRadius: 14, style: .continuous), with: .color(Palette.band))
            for x in [-290.0, 266.0] {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 10, width: 24, height: 120), cornerRadius: 10, style: .continuous),
                         with: .color(.black.opacity(0.38)))
            }
            // フィルムの穴(小さいと潰れるので 40pt 以上だけ)
            if sz.width >= 40 {
                for i in 0..<8 {
                    let x = -243 + Double(i) * 66
                    for y in [28.0, 96.0] {
                        ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: 36, height: 22), cornerRadius: 6, style: .continuous),
                                 with: .color(Self.hole))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: Self.cornerRadius(size), style: .continuous).fill(Palette.iconGradient))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius(size), style: .continuous))
        .accessibilityHidden(true)
    }

    private static let skyTop = Color(red: 1, green: 0xB2 / 255, blue: 0x7A / 255)
    private static let skyBottom = Color(red: 0xA8 / 255, green: 0x6F / 255, blue: 0xB8 / 255)
    private static let sun = Color(red: 1, green: 0xE6 / 255, blue: 0xA3 / 255)
    private static let hole = Color(red: 1, green: 0xF1 / 255, blue: 0xE6 / 255)
}

// MARK: - サンプルのコマ

/// サンプル動画の景色(海の夕暮れ・公園・雨の夜の街。コードで作った絵を手持ちのカメラのように描く)を 1 コマだけ絵にする
/// (ホームのコマの重なり・見本に使う)。撮影した映像・他人の素材は使わない。描くのは最初に使うときに 1 回だけ
@MainActor
enum SampleFrames {
    static let sunset = make(.seaSunset, t: 2.5)
    /// 夕暮れの太陽の横の位置(絵の上で 0.66、手持ちの寄りでコマの上では約 0.67。SampleVideoMaker.sunsetSunX と同じ)
    nonisolated static let sunsetFocusX: CGFloat = 0.67
    static let park = make(.park, t: 2.0)
    static let night = make(.nightCity, t: 2.0)

    private static func make(_ scene: SampleVideoMaker.Scene, t: Double) -> UIImage {
        let size = CGSize(width: 480, height: 300)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 2
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            // UIKit の描画先は左上が原点(サンプル動画を描く関数と同じ向き)
            SampleVideoMaker.draw(scene, ctx.cgContext, w: Double(size.width), h: Double(size.height), t: t)
        }
    }
}

// MARK: - 上の端

extension View {
    /// スクロールした中身がナビゲーションバーの文字の下に透けないようにする(iOS 26 は硬い端、それより前は生成りのバー)
    func solidTopEdge() -> some View {
        modifier(SolidTopEdge())
    }
}

private struct SolidTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(.hard, for: .top)
                .toolbarBackground(Palette.background, for: .navigationBar)
        } else {
            content
                .toolbarBackground(Palette.background, for: .navigationBar)
        }
    }
}

// MARK: - シート

extension View {
    /// シートの共通の見た目: 生成りの地・つまみを出す・iPad はフォームの大きさ(iOS 18 以上)
    func appSheet() -> some View {
        modifier(AppSheetModifier())
    }
}

private struct AppSheetModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .presentationBackground(Palette.background)
                .presentationDragIndicator(.visible)
                .presentationSizing(.form)
        } else {
            content
                .presentationBackground(Palette.background)
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - スタイルの名前

/// 編集スタイルの画面での名前(中の名前は vlog / sns / cinema)
extension EditStyle {
    /// できあがりの日付の行・共有の題名で使う短い名前
    var displayName: String {
        switch id {
        case "sns": return "SNS"
        case "cinema": return "ゆったり"
        default: return "Vlog"
        }
    }

    /// 作る前の確認のスタイルのカードの名前(SNS だけ「SNS用（縦）」。できあがりの見出しと言い方をそろえる)
    var cardName: String { id == "sns" ? "SNS用（縦）" : displayName }

    var isPortrait: Bool { orientation == .portrait }
}
