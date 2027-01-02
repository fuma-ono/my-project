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
    /// ホームのコマの帯 #2B1712(前のアイコンの帯の色。2026-12-29 からアイコンはオーナーの原画)
    static let band = Color(red: 0x2B / 255, green: 0x17 / 255, blue: 0x12 / 255)
    /// ホームの大きなコマの影の色 #3A1A10
    static let heroShadow = Color(red: 0x3A / 255, green: 0x1A / 255, blue: 0x10 / 255)
}

extension Color {
    /// アクセントの色の上の文字(前からの名前。Palette.onAccent と同じ)
    static let onAccent = Palette.onAccent
}

// MARK: - ボタン(仕様 6.1。主ボタン・2 番目のボタン・チップは 2026-12-30 からオーナーの原画の形 = OwnerArt.swift)

/// アイコンと文字の間を 8pt に(仕様 6.1)
struct SpacedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}

/// 文字だけのボタン(原画の強調の柿色 #FA7A0E の文字、44pt の当たり)
struct TextButtonStyle: ButtonStyle {
    var font: Font = .headline
    /// 文字の色(nil なら柿色、消すボタンは DestructiveText)。「すべて元に戻す」は補足の白(柿色の「元に戻す」と見分けるため)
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
            .foregroundStyle(!isEnabled ? OwnerArt.textDim
                             : (color ?? (configuration.role == .destructive ? Palette.destructiveText : OwnerArt.orange)))
            .multilineTextAlignment(.center)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 押した時に少し薄くするだけ(カード・タイル)
struct PressDimStyle: ButtonStyle {
    var pressed: Double = 0.7
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? pressed : 1)
    }
}

// MARK: - 高さを読む

extension View {
    /// 自分の高さを読む(iPad の横のできあがりで、右の欄の高さに使う)
    func readHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { onChange(g.size.height) }
                .onChange(of: g.size.height) { _, h in onChange(h) }
        })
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

// MARK: - 道具のタイル(仕様 6.7。2026-12-30 から面は原画の暗いガラス、印は柿色)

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
                    OwnerIconBadge(systemName: item.icon, size: 44, font: .title3.weight(.semibold))
                }
                Spacer(minLength: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.value)
                        .font(.subheadline)
                        .foregroundStyle(OwnerArt.textSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: h, maxHeight: .infinity, alignment: .topLeading)
            .background(GlassFill(radius: OwnerArt.cardRadius))
            .contentShape(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous))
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
                    OwnerIconBadge(systemName: item.icon, size: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.value)
                        .font(.footnote)
                        .foregroundStyle(OwnerArt.textSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity, alignment: .leading)
            .background(GlassFill(radius: OwnerArt.cardRadius))
            .contentShape(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous))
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

/// アプリの印: アプリアイコンと同じ画像(オーナーの原画から tools/make_icon.py が切り出して縮めた BrandMark.imageset。
/// 64pt の 1x/2x/3x = 64・128・192px)を、アプリの角丸で切り抜いて置くだけ。コードで描き直さない(2026-12-29 オーナーの指示
/// 「アイコンはこれにしてください ピクセル単位で再現すること」)。飾りなので読み上げには出さない
struct BrandMark: View {
    var size: CGFloat = 28

    /// 角丸の半径(大きさに対する割合。ホーム 28pt で 7、このアプリについて 64pt で 14 = 仕様の値)
    nonisolated static func cornerRadius(_ size: CGFloat) -> CGFloat { size * (size >= 48 ? 0.219 : 0.25) }

    /// アセットの名前(App/Assets.xcassets/BrandMark.imageset)
    nonisolated static let assetName = "BrandMark"

    var body: some View {
        Image(Self.assetName)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius(size), style: .continuous))
            .accessibilityHidden(true)
    }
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

// MARK: - スタイルの名前

/// 編集スタイルの画面での名前(中の名前は vlog / sns / cinema)
extension EditStyle {
    /// できあがりの日付の行・共有の題名で使う短い名前
    var displayName: String {
        switch id {
        case "sns": return "SNS"
        case "cinema": return "ゆったり"
        case "energetic": return "エネルギッシュ"
        default: return "Vlog"
        }
    }

    /// 作る前の確認のスタイルのカードの名前(SNS だけ「SNS用（縦）」。できあがりの見出しと言い方をそろえる)
    var cardName: String { id == "sns" ? "SNS用（縦）" : displayName }

    var isPortrait: Bool { orientation == .portrait }
}
