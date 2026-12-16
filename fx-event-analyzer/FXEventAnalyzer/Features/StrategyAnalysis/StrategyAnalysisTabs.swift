import SwiftUI

/// 分析画面の上部 4 区分(デザイン見本 stages_v7 の flows / s1_01: イベント分析 / 市場分析 / 価格帯分析 / みんなの分析)。
/// A 側ブランチ(claude/fx-strategy-analysis-4tabs)の `StrategyAnalysisTab` を、統合ブランチへ手で移植したもの
/// (記録: community_v1/impl_reports/UI_4tabs_port_report.txt)。
/// - イベント分析 = 既存の戦略分析(`StrategyAnalysisView` の本体)。
/// - 市場分析・価格帯分析 = 「準備中」(先行実装済みの部品は `StrategyAnalysisSectionBuilders` から後でつなぐ)。
/// - みんなの分析 = `CommunityFeedRootView` が出来るまでは `CommunityRootSkeletonView`(同じくビルダー経由)。
enum StrategyAnalysisTab: Int, CaseIterable, Identifiable {
    case eventAnalysis
    case marketAnalysis
    case priceRangeAnalysis
    case communityAnalysis

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .eventAnalysis: return "イベント分析"
        case .marketAnalysis: return "市場分析"
        case .priceRangeAnalysis: return "価格帯分析"
        case .communityAnalysis: return "みんなの分析"
        }
    }

    /// 見本のアイコンに合わせた SF Symbol。
    var icon: String {
        switch self {
        case .eventAnalysis: return "chart.line.uptrend.xyaxis"
        case .marketAnalysis: return "chart.bar.fill"
        case .priceRangeAnalysis: return "slider.vertical.3"
        case .communityAnalysis: return "person.2.fill"
        }
    }

    /// UI テスト用の識別子。既存の慣習どおり ASCII のみ(日本語の識別子は XCUITest で見つけられなかった実績が A 側にある)。
    var testIdentifier: String {
        switch self {
        case .eventAnalysis: return "eventAnalysis"
        case .marketAnalysis: return "marketAnalysis"
        case .priceRangeAnalysis: return "priceRangeAnalysis"
        case .communityAnalysis: return "communityAnalysis"
        }
    }

    /// 区分が「準備中」の見出し・説明(中身が無い区分だけ使う)。架空の値は出さない。
    var comingSoonSubtitle: String {
        switch self {
        case .eventAnalysis: return "イベントごとの値動きの傾向"
        case .marketAnalysis: return "市場全体の動き"
        case .priceRangeAnalysis: return "価格帯ごとの傾向"
        case .communityAnalysis: return "みんなの分析"
        }
    }
}

/// 4 区分の選択状態(画面に依存しない純ロジック)。表示する区分の絞り込み(機能フラグ)と、選択の整合を持つ。
/// 選べない区分(表示していない区分)を選ぶ操作は無視し、現在の選択を保つ。
struct StrategyAnalysisContainerState: Equatable {
    private(set) var selection: StrategyAnalysisTab
    let availableTabs: [StrategyAnalysisTab]

    /// `availableTabs` が空のときは全区分を使う。`initial` が表示区分に無いときは先頭の表示区分にする。
    init(availableTabs: [StrategyAnalysisTab] = StrategyAnalysisTab.allCases, initial: StrategyAnalysisTab = .eventAnalysis) {
        let tabs = availableTabs.isEmpty ? StrategyAnalysisTab.allCases : availableTabs
        self.availableTabs = tabs
        self.selection = tabs.contains(initial) ? initial : (tabs.first ?? .eventAnalysis)
    }

    /// 選択を変える。表示していない区分なら何もせず false を返す。
    @discardableResult
    mutating func select(_ tab: StrategyAnalysisTab) -> Bool {
        guard availableTabs.contains(tab) else { return false }
        selection = tab
        return true
    }

    /// 機能フラグによる表示区分。みんなの分析を出さないときは 3 区分になる(順序は見本どおり)。
    static func tabs(communityEnabled: Bool) -> [StrategyAnalysisTab] {
        StrategyAnalysisTab.allCases.filter { communityEnabled || $0 != .communityAnalysis }
    }
}

/// 4 区分への入口(指標タブの分析入口)の出し分け。
/// 現状は定数で常に有効(DEBUG 限定にはしない)。みんなの分析そのものは、サーバー側の許可リスト
/// (NOT_INVITED)と書き込み停止(WRITES_PAUSED)で制御される。出し分けを端末側でも行いたくなったら、
/// この 1 か所を差し替える(サーバーの entitlements フラグ・Info.plist のキー・リモート設定など。報告書に案を記録)。
enum StrategyAnalysisEntryPolicy {
    /// 指標タブに 4 区分への入口を出すか。
    static let isHubEntryVisible = true
    /// 4 区分のうち、みんなの分析を出すか。
    static let isCommunityTabVisible = true

    static var visibleTabs: [StrategyAnalysisTab] {
        StrategyAnalysisContainerState.tabs(communityEnabled: isCommunityTabVisible)
    }
}

/// 区分ごとの中身を差し込むビルダー。未設定(nil)の区分は「準備中」を表示する。
/// 先行実装済みの部品(市場分析・価格帯分析・イベント戦略 Y1)や、別担当の CommunityFeedRootView は、
/// 後でここへ 1 行ずつ差し込むだけでつなげる(このブランチでは取り込まない)。
struct StrategyAnalysisSectionBuilders {
    var eventAnalysis: (() -> AnyView)?
    var marketAnalysis: (() -> AnyView)?
    var priceRangeAnalysis: (() -> AnyView)?
    var communityAnalysis: (() -> AnyView)?

    init(
        eventAnalysis: (() -> AnyView)? = nil,
        marketAnalysis: (() -> AnyView)? = nil,
        priceRangeAnalysis: (() -> AnyView)? = nil,
        communityAnalysis: (() -> AnyView)? = nil
    ) {
        self.eventAnalysis = eventAnalysis
        self.marketAnalysis = marketAnalysis
        self.priceRangeAnalysis = priceRangeAnalysis
        self.communityAnalysis = communityAnalysis
    }

    func builder(for tab: StrategyAnalysisTab) -> (() -> AnyView)? {
        switch tab {
        case .eventAnalysis: return eventAnalysis
        case .marketAnalysis: return marketAnalysis
        case .priceRangeAnalysis: return priceRangeAnalysis
        case .communityAnalysis: return communityAnalysis
        }
    }

    /// 既定の構成。みんなの分析は、CommunityFeedRootView が出来るまで既存の骨組み(組み込み表示)を出す。
    /// CommunityFeedRootView を差し込むときは、`communityAnalysis` の中身をそれに置き換える。
    static func standard(apiClient: APIClient, tabSelection: Binding<Int>) -> StrategyAnalysisSectionBuilders {
        StrategyAnalysisSectionBuilders(
            marketAnalysis: {
                AnyView(MarketAnalysisRootView(service: MarketAnalysisService(apiClient: apiClient)))
            },
            priceRangeAnalysis: {
                // 既定は見本表示(架空データ)。サーバーの price_band_real_enabled が true のときだけ実データ(PriceBandEntryView)。
                AnyView(PriceBandEntryView(apiClient: apiClient))
            },
            communityAnalysis: {
                AnyView(CommunityFeedRootView(apiClient: apiClient, tabSelection: tabSelection, embedded: true))
            }
        )
    }
}

/// 非イベント区分(市場分析・価格帯分析・みんなの分析、およびイベント指定の無い入口でのイベント分析)の中身。
/// ビルダーがあればそれを、無ければ「準備中」を出す。
struct StrategyAnalysisSectionContent: View {
    let tab: StrategyAnalysisTab
    let builders: StrategyAnalysisSectionBuilders
    /// ビルダーが無いときの説明文。
    var fallbackMessage: String = "分析データ準備中"

    var body: some View {
        if let build = builders.builder(for: tab) {
            build()
        } else {
            VStack(alignment: .leading, spacing: 7) {
                StrategySectionHeaderCard(icon: tab.icon, title: tab.title, subtitle: tab.comingSoonSubtitle)
                StrategyAnalysisComingSoonCard(message: fallbackMessage)
                    .accessibilityIdentifier("strategyAnalysisComingSoon_\(tab.testIdentifier)")
            }
        }
    }
}

/// 4 区分の切り替え(見本 s1_01: アイコン+ラベルの等幅の列、列の間に細い縦の区切り線、上に横線、
/// 選択中は明るい青の文字+その下に青い下線。角丸の枠は付けない)。
/// 他のカードと同じ ScrollView の中に置いて一緒にスクロールする(ScrollView の外に出す構成は A 側の CI で
/// 高さの伝播不良によるタップ不能を起こした)。
struct StrategyAnalysisTabBar: View {
    @Binding var selection: StrategyAnalysisTab
    var tabs: [StrategyAnalysisTab] = StrategyAnalysisTab.allCases

    /// ネオン調(見本 s1_01: 選択中は明るい青の文字・アイコンに青い光、その下に太く光る青い下線)。
    private static let selectedColor = Color(red: 0.10, green: 0.68, blue: 1.0)
    private static let glowColor = Color(red: 0.0, green: 0.78, blue: 1.0)
    /// 非選択は青みの灰色(沈んだ色)。
    private static let unselectedColor = Color(red: 0.55, green: 0.64, blue: 0.78)
    private static let dividerColor = Color(red: 0.35, green: 0.62, blue: 0.92).opacity(0.3)

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Self.dividerColor).frame(height: 0.6)
            HStack(spacing: 0) {
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    tabCell(tab)
                    if index < tabs.count - 1 {
                        Rectangle().fill(Self.dividerColor).frame(width: 0.6, height: 22).padding(.bottom, 4)
                    }
                }
            }
            Rectangle().fill(Self.dividerColor).frame(height: 0.6)
        }
        .frame(width: 214)
    }

    private func tabCell(_ tab: StrategyAnalysisTab) -> some View {
        let isSelected = tab == selection
        let color = isSelected ? Self.selectedColor : Self.unselectedColor
        let glow = isSelected ? Self.glowColor : Color.clear
        return VStack(spacing: 3) {
            Image(systemName: tab.icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(color)
                .shadow(color: glow.opacity(0.9), radius: 3)
                .shadow(color: glow.opacity(0.55), radius: 7)
            NotoText.text(tab.title, size: 6.1)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: glow.opacity(0.8), radius: 2.5)
            underline(isSelected: isSelected)
                .padding(.top, 4)
        }
        .padding(.top, 5)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        // V5BottomBar と同じ理由(Button でもシステム既定のハイライトが写り込む)で onTapGesture。
        .onTapGesture { selection = tab }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("strategyAnalysisTab_\(tab.testIdentifier)")
    }

    /// 選択中だけ見える、セル幅いっぱいの太い下線(青のグラデーション + 光)。非選択は同じ高さの透明(高さを変えない)。
    @ViewBuilder private func underline(isSelected: Bool) -> some View {
        if isSelected {
            ZStack {
                Capsule()
                    .fill(Self.glowColor)
                    .frame(height: 2.2)
                    .blur(radius: 3)
                    .opacity(0.9)
                Capsule()
                    .fill(LinearGradient(
                        colors: [Self.selectedColor, Color(red: 0.0, green: 0.82, blue: 1.0), Self.selectedColor],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(height: 1.8)
                    .shadow(color: Self.glowColor.opacity(0.95), radius: 2)
            }
            .padding(.horizontal, 1)
            .frame(height: 5)
        } else {
            Color.clear.frame(height: 5)
        }
    }
}

/// 4 区分の画面の見出し(ハブ全体で共通)。オーナー指示(2026-12-15): 題名は「イベント戦略分析」。
/// 右に金色の王冠の PRO バッジ(見本 s1_33)。出すのは Pro プランの利用者だけ(見本 s1_34 の案 b・c の見た目を、
/// 購入できない状態でバッジが出ないよう Pro 限定にした)。V5Header は共通部品のため触らず、右端に重ねる。
enum StrategyAnalysisHubHeaderRules {
    static let title = "イベント戦略分析"

    static func showsProBadge(plan: EntitlementsResponse.Plan) -> Bool {
        plan == .pro
    }
}

struct StrategyAnalysisHubHeader: View {
    let onBack: () -> Void
    @ObservedObject private var planStore: PlanStore

    init(onBack: @escaping () -> Void, planStore: PlanStore = .shared) {
        self.onBack = onBack
        _planStore = ObservedObject(wrappedValue: planStore)
    }

    var body: some View {
        Group {
            V5Header(title: StrategyAnalysisHubHeaderRules.title, back: true, onBack: onBack)
            if StrategyAnalysisHubHeaderRules.showsProBadge(plan: planStore.plan) {
                proBadge
                    // V5Header の右端(余白 16pt 相当)・タイトルと同じ高さ(centerY 34.9)に合わせる。
                    .position(x: V5P.W - 9.5 - 17.5, y: 34.9)
            }
        }
    }

    private var proBadge: some View {
        HStack(spacing: 2) {
            Image(systemName: "crown.fill").font(.system(size: 6.5, weight: .bold))
            NotoText.text("PRO", size: 6.6)
        }
        .foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.0))
        .frame(width: 35, height: 14)
        .background(
            Capsule().fill(LinearGradient(
                colors: [Color(red: 1.0, green: 0.82, blue: 0.40), Color(red: 1.0, green: 0.70, blue: 0.20)],
                startPoint: .top, endPoint: .bottom
            ))
        )
        .accessibilityLabel("PRO")
        .accessibilityIdentifier("strategyAnalysisProBadge")
    }
}

/// 「準備中」のプレースホルダー。架空の値は一切描かない。
struct StrategyAnalysisComingSoonCard: View {
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NotoText.text(message, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
    }
}

/// 各区分の見出しカード(アイコン+タイトル+サブタイトル)。
struct StrategySectionHeaderCard: View {
    let icon: String
    let title: String
    let subtitle: String
    var iconColor: Color = V5P.cyan

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 1) {
                NotoText.text(title, size: 12.81).foregroundStyle(.white)
                NotoText.text(subtitle, size: 7.57).foregroundStyle(SettingsCardStyle.subtitleColor)
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
    }
}

/// 指標タブからの入口で開く、イベント指定の無い 4 区分の画面。
/// イベント分析はイベントごとの画面(イベント詳細 → トレード戦略分析)で開くため、ここでは案内のカードを出す。
/// 初期選択はみんなの分析(この入口から実際に操作できる区分)。
struct StrategyAnalysisHubView: View {
    @Binding var tabSelection: Int
    @State private var container: StrategyAnalysisContainerState
    @Environment(\.dismiss) private var dismiss
    private let builders: StrategyAnalysisSectionBuilders
    private let planStore: PlanStore

    init(
        apiClient: APIClient,
        tabSelection: Binding<Int>,
        availableTabs: [StrategyAnalysisTab] = StrategyAnalysisEntryPolicy.visibleTabs,
        builders: StrategyAnalysisSectionBuilders? = nil,
        initialTab: StrategyAnalysisTab = .communityAnalysis,
        planStore: PlanStore = .shared
    ) {
        self.planStore = planStore
        _tabSelection = tabSelection
        _container = State(initialValue: StrategyAnalysisContainerState(availableTabs: availableTabs, initial: initialTab))
        self.builders = builders ?? .standard(apiClient: apiClient, tabSelection: tabSelection)
    }

    var body: some View {
        V5Viewport {
            StrategyAnalysisHubHeader(onBack: { dismiss() }, planStore: planStore)
            hubBody
                .frame(width: 214)
                .padding(.top, 8)
                .frame(width: V5P.W, height: 398, alignment: .top)
                .position(x: V5P.W / 2, y: 54 + 398 / 2)
            V5BottomBar(selected: $tabSelection)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var selectionBinding: Binding<StrategyAnalysisTab> {
        Binding(get: { container.selection }, set: { _ = container.select($0) })
    }

    /// みんなの分析は、フィード自身がスクロールする(外側のスクロールと入れ子にしない)。タブバーは上に固定し、
    /// 残りの高さをすべてフィードに渡す。他の区分は従来どおり、タブバーごとスクロールする。
    @ViewBuilder private var hubBody: some View {
        if StrategyAnalysisLayout.usesOwnScroll(container.selection) {
            VStack(alignment: .leading, spacing: 7) {
                StrategyAnalysisTabBar(selection: selectionBinding, tabs: container.availableTabs)
                StrategyAnalysisSectionContent(tab: container.selection, builders: builders)
                    .frame(maxHeight: .infinity)
            }
            .accessibilityIdentifier("strategyAnalysisHubContent")
        } else {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 7) {
                    StrategyAnalysisTabBar(selection: selectionBinding, tabs: container.availableTabs)
                    StrategyAnalysisSectionContent(
                        tab: container.selection,
                        builders: builders,
                        fallbackMessage: container.selection == .eventAnalysis
                            ? "イベントごとの分析は、イベント詳細の「トレード戦略分析」から開きます。"
                            : "分析データ準備中"
                    )
                }
                .padding(.bottom, 8)
            }
            .accessibilityIdentifier("strategyAnalysisHubContent")
        }
    }
}

/// 区分ごとのレイアウトの規則(純粋なロジック。テスト用に分けた)。
enum StrategyAnalysisLayout {
    /// 中身が自分でスクロールする区分(外側のスクロールで包まない)。
    static func usesOwnScroll(_ tab: StrategyAnalysisTab) -> Bool {
        tab == .communityAnalysis
    }
}
