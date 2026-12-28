import SwiftUI

/// 投稿の流れの画面(同意・表示名・作成・編集)が共有する小さな部品。【仮】見た目は既存の設定系・V5 の色(紺・青・シアン)だけで組む。
/// 最終のデザインが来たら、このファイルと各画面の見た目だけを差し替える(状態・文言は ViewModel と Text 表にある)。

/// 主ボタン(青)。通信中はスピナー。
struct CommunityFlowPrimaryButton: View {
    @Environment(\.flowUnit) private var k
    let title: String
    var isLoading = false
    var isEnabled = true
    var accessibilityId = "community.flow.primary"
    var labelPx: CGFloat = 26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    FlowText.text(title, px: labelPx)
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 76 * k)
            .background(
                Capsule()
                    .fill(CommunityPalette.primaryGradient)
                    .overlay(Capsule().stroke(CommunityPalette.primaryBorder, lineWidth: 2 * k))
                    .shadow(color: Color(red: 0, green: 120 / 255, blue: 1).opacity(0.5), radius: 7 * k)
            )
            .opacity(isEnabled || isLoading ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 副ボタン(枠線)。
struct CommunityFlowSecondaryButton: View {
    @Environment(\.flowUnit) private var k
    let title: String
    var isEnabled = true
    var accessibilityId = "community.flow.secondary"
    var labelPx: CGFloat = 26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FlowText.text(title, px: labelPx)
                .foregroundStyle(CommunityPalette.linkLight)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 76 * k)
                .background(
                    Capsule()
                        .fill(CommunityPalette.outlineFill)
                        .overlay(Capsule().stroke(CommunityPalette.outlineBorder, lineWidth: 2 * k))
                )
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 入力欄の見た目(角丸・紺の塗り・枠)。
struct CommunityFlowFieldStyle: ViewModifier {
    @Environment(\.flowUnit) private var k
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.white)
            .padding(.horizontal, 24 * k)
            .padding(.vertical, 12 * k)
            .background(
                RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
                    .fill(CommunityPalette.optionFill)
                    .overlay(RoundedRectangle(cornerRadius: 20 * k, style: .continuous).stroke(CommunityPalette.optionBorder, lineWidth: 2 * k))
            )
    }
}

extension View {
    func communityFlowField() -> some View {
        modifier(CommunityFlowFieldStyle())
    }
}

/// エラー・注意の一文(赤)。
struct CommunityFlowErrorText: View {
    let text: String
    var accessibilityId = "community.flow.error"
    @Environment(\.flowUnit) private var k

    var body: some View {
        FlowText.text(text, px: 19)
            .foregroundStyle(V5P.red)
            .lineSpacing(0)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(accessibilityId)
    }
}

/// 補足の一文(淡い青)。
struct CommunityFlowCaption: View {
    let text: String
    var px: CGFloat = 19

    var body: some View {
        FlowText.text(text, px: px)
            .foregroundStyle(CommunityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 投稿の流れの画面は実寸(pt)で組む。見本は 852px 幅なので、1px = 画面の幅 / 852 pt。`CommunityFlowChrome` が環境に入れる。
private struct FlowUnitKey: EnvironmentKey {
    static let defaultValue: CGFloat = 393.0 / 852.0
}

extension EnvironmentValues {
    var flowUnit: CGFloat {
        get { self[FlowUnitKey.self] }
        set { self[FlowUnitKey.self] = newValue }
    }
}

/// 見本の px で指定する文字(`NotoText` 経由。表示設定の倍率が効く)。
struct FlowText: View {
    @Environment(\.flowUnit) private var k
    let string: String
    let px: CGFloat

    static func text(_ string: String, px: CGFloat) -> FlowText { FlowText(string: string, px: px) }

    var body: some View {
        NotoText.text(string, size: px * k)
    }
}

/// 見本の px で指定する入力欄用のフォント。
struct FlowFontModifier: ViewModifier {
    @Environment(\.flowUnit) private var k
    let px: CGFloat
    func body(content: Content) -> some View {
        content.font(.custom("NotoSansJP-SemiBold", fixedSize: px * k * NotoText.scale))
    }
}

extension View {
    func flowFont(px: CGFloat) -> some View { modifier(FlowFontModifier(px: px)) }
    /// 見本の px を pt にした縦の余白。
    func flowGap(_ px: CGFloat) -> some View { modifier(FlowGapModifier(px: px)) }
}

private struct FlowGapModifier: ViewModifier {
    @Environment(\.flowUnit) private var k
    let px: CGFloat
    func body(content: Content) -> some View { content.padding(.top, px * k) }
}

/// 投稿の流れの画面の枠(見本 s1_07・s1_20・s1_27 と同じ背景・見出し)。V5 の光の背景に、
/// 左に水色の「‹ 戻る」、中央に題名を置く。戻るは流れの取り消し(キャンセル)と同じ。
/// 見出しは見本の位置(帯の上端 118px・高さ 63px)に置き、`dimmed` のとき(同意・表示名の上に重ねる画面)は暗くする。
struct CommunityFlowChrome<Content: View>: View {
    let title: String
    var isBackEnabled = true
    var dimmed = false
    /// true のとき背景を塗らず、下の画面(フィード)を暗くして見せる(表示名の下シート用。見出しの題名は隠す)。
    var transparentBackdrop = false
    /// true のとき作成画面の見た目(新デザイン)にする。見出しの右に「?」(ガイドライン)と PRO バッジ(PRO プランのときだけ)、
    /// 見出しの下に青い区切り線、画面の下に操作できないタブバーを出す。
    var composeStyle = false
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    @ObservedObject private var plan: PlanStore

    init(
        title: String,
        isBackEnabled: Bool = true,
        dimmed: Bool = false,
        transparentBackdrop: Bool = false,
        composeStyle: Bool = false,
        planStore: PlanStore = .shared,
        onBack: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.isBackEnabled = isBackEnabled
        self.dimmed = dimmed
        self.transparentBackdrop = transparentBackdrop
        self.composeStyle = composeStyle
        _plan = ObservedObject(wrappedValue: planStore)
        self.onBack = onBack
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / 852
            VStack(spacing: 0) {
                Color.clear.frame(height: composeStyle ? Self.composeHeaderTop(proxy: proxy) : 118 * k)
                ZStack {
                    NotoText.text(title, size: 43.59 * k)
                        .foregroundStyle(Color.white)
                        .opacity(transparentBackdrop ? 0 : 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .center)
                    HStack(spacing: 0) {
                        Button(action: onBack) {
                            HStack(spacing: 19 * k) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 40 * k, weight: .bold))
                                NotoText.text("戻る", size: 34.96 * k)
                            }
                            .foregroundStyle(V5P.cyan)
                            .padding(.leading, 35 * k)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isBackEnabled)
                        // 表示名の下シートでは、見本どおり戻るの文字は出さない(暗くした背景を押すと閉じる)。
                        .opacity(transparentBackdrop ? 0 : 1)
                        .allowsHitTesting(!transparentBackdrop)
                        .accessibilityIdentifier("community.postFlow.cancel")
                        Spacer()
                        if composeStyle, StrategyAnalysisHubHeaderRules.showsProBadge(plan: plan.plan) {
                            // PRO バッジはハブ(イベント戦略分析)の見出しと同じ部品・同じ位置(右端 224.9/234)。
                            CommunityComposeProBadge()
                                .padding(.trailing, (V5P.W - 207 - 18) * 852 / V5P.W * k)
                        }
                    }
                }
                .frame(height: (composeStyle ? 62 : 63) * k)
                .opacity(dimmed ? 0.4 : 1)
                if composeStyle {
                    Color.clear.frame(height: 30.5 * k)
                    LinearGradient(
                        colors: [CommunityPalette.hex(0x0A4292), CommunityPalette.hex(0x0996FF), CommunityPalette.hex(0x094AA4)],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(height: 3 * k)
                    .accessibilityHidden(true)
                }
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if composeStyle {
                    // 下のタブバーの分だけ空ける(タブバー自体は下の overlay で、他の画面と同じ `V5BottomBar` を描く)。
                    Color.clear.frame(height: Self.tabBarReserve(proxy: proxy))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .environment(\.flowUnit, k)
        }
        .background(
            ZStack {
                if transparentBackdrop {
                    Color.black.opacity(0.6)
                        .contentShape(Rectangle())
                        .onTapGesture { if isBackEnabled { onBack() } }
                        .accessibilityHidden(true)
                } else {
                    DesignTokens.Colors.backgroundPrimary
                    V5GlowBackground()
                    if dimmed { Color.black.opacity(0.4) }
                }
            }
            .ignoresSafeArea()
        )
        .ignoresSafeArea(.container, edges: .top)
        .overlay {
            if composeStyle {
                // 他の画面(`V5Viewport` の中の `V5BottomBar`)と同じ部品・同じ縮尺・同じ位置。
                // 実機では作成画面は fullScreenCover で出るので、下のシェルのタブバーは隠れる。ここで描くこの1本だけが見える。
                // 投稿の作成中に別タブへ飛ばないよう、操作は受けない。
                GeometryReader { geo in
                    let scale = min(geo.size.width / V5P.W, geo.size.height / V5P.H)
                    ZStack {
                        V5BottomBar(selected: .constant(1))
                            .frame(width: V5P.W, height: V5P.H)
                            .scaleEffect(scale)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    /// 作成画面の見出し帯の上端。ハブ(`StrategyAnalysisHubHeader`・`V5Viewport`)の題名の中心線
    /// (キャンバス上 y=35.4)と帯の中心が同じ高さになるように、`V5Viewport` と同じ縮尺・レターボックスで求める。
    private static func composeHeaderTop(proxy: GeometryProxy) -> CGFloat {
        let fullWidth = proxy.size.width
        let fullHeight = proxy.size.height + proxy.safeAreaInsets.bottom
        let scale = min(fullWidth / V5P.W, fullHeight / V5P.H)
        let gap = (fullHeight - V5P.H * scale) / 2
        let k = fullWidth / 852
        return max(0, gap + 35.4 * scale - 31 * k)
    }

    /// タブバーの上端から画面の下端までの高さ(`V5Viewport` の縮尺とレターボックスの隙間を含む)から、下の安全領域を引いた値。
    private static func tabBarReserve(proxy: GeometryProxy) -> CGFloat {
        let bottomInset = proxy.safeAreaInsets.bottom
        let fullWidth = proxy.size.width
        let fullHeight = proxy.size.height + bottomInset
        let scale = min(fullWidth / V5P.W, fullHeight / V5P.H)
        let gap = (fullHeight - V5P.H * scale) / 2
        return max(0, gap + V5BottomBar.barHeightV5 * scale - bottomInset)
    }
}
