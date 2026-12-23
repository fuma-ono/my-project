import SwiftUI

/// 『分析を投稿』画面(オーナーの新デザイン、852px 幅の見本)の部品。寸法は見本の px で持ち、`flowUnit`(= 画面幅 / 852)で pt にする。
/// 状態・文言・送信の流れは `CommunityComposeView` / `CommunityPostFlowText` が持つ。ここは見た目と、通貨ペアのチップの選び方(純粋な関数)だけ。

// MARK: 通貨ペアのチップ

/// 作成画面の通貨ペアの出し方。API の候補(`fx_pair_id` と `symbol`)はそのまま使い、送信する値は変えない。
/// 画面には先頭の 3 つをチップにし、残りは「その他」のメニューに入れる。
enum CommunityComposePairChips {
    /// チップに出すペア(見本の並び)。
    static let primarySymbols = ["USDJPY", "EURUSD", "GBPJPY"]

    /// "USD/JPY" と "USDJPY" を同じに扱うための鍵。
    static func key(_ symbol: String) -> String {
        symbol.replacingOccurrences(of: "/", with: "").uppercased()
    }

    /// 画面に出す名前(スラッシュ付き)。6 文字の通貨コード 2 つでなければそのまま。
    static func displayName(_ symbol: String) -> String {
        FXPairSymbol.displayName(key(symbol))
    }

    static func displayName(_ item: CommunityPairFilterItem) -> String {
        displayName(item.symbol)
    }

    /// チップに対応する候補(読み込めていなければ nil)。
    static func item(forPrimary symbol: String, in items: [CommunityPairFilterItem]) -> CommunityPairFilterItem? {
        items.first { key($0.symbol) == key(symbol) }
    }

    /// 「その他」のメニューに入れる候補(チップにしないもの。API の並びのまま)。
    static func others(in items: [CommunityPairFilterItem]) -> [CommunityPairFilterItem] {
        items.filter { !primarySymbols.contains(key($0.symbol)) }
    }

    /// 選択中のペアがチップ以外なら、その候補(「その他」を選択の見た目にする)。
    static func selectedOther(selectedId: String?, in items: [CommunityPairFilterItem]) -> CommunityPairFilterItem? {
        guard let selectedId, let item = items.first(where: { $0.fxPairId == selectedId }) else { return nil }
        return primarySymbols.contains(key(item.symbol)) ? nil : item
    }

    /// 同じものをもう一度選ぶと外す(任意の項目)。
    static func toggled(current: String?, picked: String) -> String? {
        current == picked ? nil : picked
    }
}

// MARK: 色

enum CommunityComposePalette {
    static let fieldFill = CommunityPalette.hex(0x012256)
    static let bodyFill = CommunityPalette.hex(0x03255B)
    static let noticeFill = CommunityPalette.hex(0x082A5E)
    static let fieldBorder = CommunityPalette.hex(0x2573E0)
    static let fieldGlow = Color(red: 0.0, green: 0.5, blue: 1.0)
    static let chipFill = CommunityPalette.hex(0x011D49)
    static let chipBorder = CommunityPalette.hex(0x144EA7)
    static let chipSelectedFill = CommunityPalette.hex(0x0160C5)
    static let chipSelectedBorder = CommunityPalette.hex(0x08EDFE)
    static let iconBlue = CommunityPalette.hex(0x5C9CFF)
    static let iconCyan = CommunityPalette.hex(0x01C7ED)
    static let placeholder = CommunityPalette.hex(0x81A9F7)
    static let chipText = CommunityPalette.hex(0xECF8FF)
    static let notice = CommunityPalette.hex(0xFFF461)
    static let helpIcon = CommunityPalette.hex(0xCEDCFC)
    static let goldTop = CommunityPalette.hex(0xFADE6C)
    static let goldBottom = CommunityPalette.hex(0xF6D04E)
    static let goldText = Color(red: 0.16, green: 0.10, blue: 0.0)
    static let submitLeft = CommunityPalette.hex(0x0B86FF)
    static let submitRight = CommunityPalette.hex(0x4636F0)
}

// MARK: 枠(ネオン)

/// 入力欄・行・注意の枠。角丸の紺の塗りに、青い枠線と淡い青の光。`radius` は見本の px。
struct CommunityComposeBox: View {
    @Environment(\.flowUnit) private var k
    var radius: CGFloat = 36
    var fill: Color = CommunityComposePalette.fieldFill
    var border: Color = CommunityComposePalette.fieldBorder
    var lineWidth: CGFloat = 3
    var glow: CGFloat = 0.35

    var body: some View {
        RoundedRectangle(cornerRadius: radius * k, style: .continuous)
            .fill(fill)
            .overlay(
                RoundedRectangle(cornerRadius: radius * k, style: .continuous)
                    .strokeBorder(border, lineWidth: lineWidth * k)
            )
            .shadow(color: CommunityComposePalette.fieldGlow.opacity(glow), radius: 8 * k)
    }
}

// MARK: ヘッダーの右側

/// 金色の王冠の PRO バッジ。出すのは PRO プランのときだけ(ハブの見出しと同じ規則 `StrategyAnalysisHubHeaderRules`)。
struct CommunityComposeProBadge: View {
    @Environment(\.flowUnit) private var k

    var body: some View {
        HStack(spacing: 6 * k) {
            Image(systemName: "crown.fill")
                .font(.system(size: 28 * k, weight: .bold))
            NotoText.text("PRO", size: 29 * k)
        }
        .foregroundStyle(CommunityComposePalette.goldText)
        .frame(width: 119 * k, height: 53 * k)
        .background(
            Capsule().fill(LinearGradient(
                colors: [CommunityComposePalette.goldTop, CommunityComposePalette.goldBottom],
                startPoint: .top, endPoint: .bottom
            ))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PRO")
        .accessibilityIdentifier("community.postFlow.proBadge")
    }
}

/// 見出しの右の「?」。押すと投稿のガイドラインを出す。
struct CommunityComposeHelpButton: View {
    @Environment(\.flowUnit) private var k
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 44 * k, weight: .medium))
                .foregroundStyle(CommunityComposePalette.helpIcon)
                .frame(width: 52 * k, height: 53 * k)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CommunityPostFlowText.helpButtonLabel.text)
        .accessibilityIdentifier("community.postFlow.help")
    }
}

/// 「?」で開く案内。既存の投稿のガイドライン(同意画面の要約と同じ文)をそのまま出す。
struct CommunityComposeHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(CommunityPostFlowText.guidelineHeading.text)
                .font(.headline)
                .foregroundStyle(Color.white)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(CommunityPostFlowText.guidelineItems.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Text("・")
                    Text(item.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
                .foregroundStyle(CommunityPalette.textBody)
            }
            Spacer(minLength: 0)
            CommunityFlowPrimaryButton(title: CommunityPostFlowText.close.text, accessibilityId: "community.postFlow.help.close") {
                dismiss()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignTokens.Colors.backgroundPrimary.ignoresSafeArea())
        .presentationDetents([.medium])
        .accessibilityIdentifier("community.postFlow.help.sheet")
    }
}

// MARK: 下のボタン

/// 「✕ キャンセル」(枠線)。
struct CommunityComposeCancelButton: View {
    @Environment(\.flowUnit) private var k
    let title: String
    var isEnabled = true
    var accessibilityId = "community.compose.cancelBottom"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20 * k) {
                Image(systemName: "xmark")
                    .font(.system(size: 30 * k, weight: .semibold))
                NotoText.text(title, size: 29 * k)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 103 * k)
            .background(CommunityComposeBox(radius: 52, fill: CommunityPalette.hex(0x011F4E), glow: 0.3))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 「✈ 投稿する」(明るい青のグラデーションと光)。入力が整うまでは少し落とす。
struct CommunityComposeSubmitButton: View {
    @Environment(\.flowUnit) private var k
    let title: String
    var isLoading = false
    var isEnabled = true
    var accessibilityId = "community.compose.submit"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    HStack(spacing: 20 * k) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 40 * k, weight: .semibold))
                        NotoText.text(title, size: 30 * k)
                    }
                    .foregroundStyle(Color.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 103 * k)
            .background(
                Capsule()
                    .fill(LinearGradient(
                        colors: [CommunityComposePalette.submitLeft, CommunityComposePalette.submitRight],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [CommunityComposePalette.chipSelectedBorder, CommunityComposePalette.fieldBorder],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 3 * k
                        )
                    )
                    .shadow(color: Color(red: 0, green: 0.55, blue: 1).opacity(0.75), radius: 20 * k)
            )
            .opacity(isEnabled || isLoading ? 1 : 0.92)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .accessibilityIdentifier(accessibilityId)
    }
}

// MARK: 下のタブバー(操作できない飾り)

/// 見本の下のタブバー(ホーム / 指標 / カレンダー / 検索 / 設定。指標が選択)。`V5BottomBar` をそのまま縮尺して載せる。
/// 投稿の作成中はタップを受けない(操作できず、読み上げにも出さない)。
struct CommunityComposeFooterBar: View {
    /// 画面の幅(pt)。
    let width: CGFloat
    /// 見本での高さ(px)。
    static let heightPx: CGFloat = 202

    var body: some View {
        let k = width / 852
        let s = width / V5P.W
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 70 * k, topTrailingRadius: 70 * k, style: .continuous)
                .fill(LinearGradient(colors: [CommunityPalette.hex(0x002A62), CommunityPalette.hex(0x00163A)], startPoint: .top, endPoint: .bottom))
            UnevenRoundedRectangle(topLeadingRadius: 70 * k, topTrailingRadius: 70 * k, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [CommunityComposePalette.fieldBorder, CommunityComposePalette.chipBorder], startPoint: .top, endPoint: .bottom),
                    lineWidth: 3 * k
                )
            V5BottomBar(selected: .constant(1))
                .frame(width: V5P.W, height: V5P.H)
                .scaleEffect(s, anchor: .bottom)
                .frame(width: width, height: 39 * s, alignment: .bottom)
                .clipped()
            Capsule()
                .fill(V5P.cyan)
                .frame(width: 108 * k, height: 6 * k)
                .offset(y: 125 * k)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, (262 - 54) * k)
        }
        .frame(width: width, height: Self.heightPx * k, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
// retrigger CI
// retrigger CI 2
