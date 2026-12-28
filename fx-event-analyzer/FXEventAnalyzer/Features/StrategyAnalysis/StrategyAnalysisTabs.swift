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

/// 4 区分の切り替え(見本 s1_01 を 1 画素ずつ計測した値。単位は V5 キャンバス: 見本の px ÷ 3.641)。
/// 上に細い横線(左右が薄れる)、アイコン+ラベルの等幅の 4 列(列の間に細い縦線)、選択中は青のアイコン・ラベルと
/// 細い青の下線(淡い光)、下端にごく淡い横線。非選択は白に近い灰色。角丸の枠は付けない。
/// 他のカードと同じ ScrollView の中に置いて一緒にスクロールする(ScrollView の外に出す構成は A 側の CI で
/// 高さの伝播不良によるタップ不能を起こした)。
enum StrategyAnalysisTabBarMetrics {
    /// 全体の高さ(上の横線の上端から下端の横線まで)。
    static let height: CGFloat = 35
    /// 4 列の合計幅(見本は 214 の列より左右に 2 ずつはみ出す)。
    static let rowWidth: CGFloat = 218
    static let columnWidth: CGFloat = 54.5
    /// 見本の中心位置(上の横線の上端を 0 とする)。
    static let iconCenterY: CGFloat = 12.5
    static let labelCenterY: CGFloat = 25.75
    static let underlineCenterY: CGFloat = 34.85
    static let underlineThickness: CGFloat = 1.1
    static let underlineWidth: CGFloat = 51
    static let dividerTop: CGFloat = 6.3
    static let dividerHeight: CGFloat = 23.3
    static let iconSize: CGFloat = 11.5
    static let labelSize: CGFloat = 6.1
}

struct StrategyAnalysisTabBar: View {
    @Binding var selection: StrategyAnalysisTab
    var tabs: [StrategyAnalysisTab] = StrategyAnalysisTab.allCases

    // 見本(s1_01)から採った色。
    private static let selectedIcon = Color(red: 2 / 255, green: 164 / 255, blue: 250 / 255)
    private static let selectedLabel = Color(red: 6 / 255, green: 228 / 255, blue: 254 / 255)
    private static let underlineColor = Color(red: 1 / 255, green: 160 / 255, blue: 249 / 255)
    private static let unselectedIcon = Color(red: 200 / 255, green: 198 / 255, blue: 198 / 255)
    private static let unselectedLabel = Color(red: 220 / 255, green: 214 / 255, blue: 215 / 255)
    private static let dividerColor = Color(red: 8 / 255, green: 52 / 255, blue: 99 / 255)
    private static let bottomLineColor = Color(red: 1 / 255, green: 26 / 255, blue: 58 / 255)
    private static let topLine = Gradient(stops: [
        .init(color: Color(red: 1 / 255, green: 34 / 255, blue: 74 / 255), location: 0),
        .init(color: Color(red: 3 / 255, green: 43 / 255, blue: 90 / 255), location: 0.05),
        .init(color: Color(red: 6 / 255, green: 54 / 255, blue: 108 / 255), location: 0.1),
        .init(color: Color(red: 10 / 255, green: 74 / 255, blue: 144 / 255), location: 0.23),
        .init(color: Color(red: 10 / 255, green: 74 / 255, blue: 144 / 255), location: 0.77),
        .init(color: Color(red: 6 / 255, green: 57 / 255, blue: 114 / 255), location: 0.9),
        .init(color: Color(red: 3 / 255, green: 43 / 255, blue: 89 / 255), location: 0.96),
        .init(color: Color(red: 1 / 255, green: 36 / 255, blue: 78 / 255), location: 1)
    ])

    typealias M = StrategyAnalysisTabBarMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(LinearGradient(gradient: Self.topLine, startPoint: .leading, endPoint: .trailing))
                .frame(width: 214, height: 0.5)
            Rectangle().fill(Self.bottomLineColor)
                .frame(width: 214, height: 0.5)
                .offset(y: M.height - 0.5)
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    tabCell(tab)
                }
            }
            .frame(width: M.columnWidth * CGFloat(tabs.count), height: M.height, alignment: .topLeading)
            // 4 区分のとき 218 幅(214 の列の中央に置く)。3 区分以下でも列幅は同じにして、右へ詰める。
            .offset(x: -(M.rowWidth - 214) / 2)
        }
        .frame(width: 214, height: M.height, alignment: .topLeading)
    }

    private func tabCell(_ tab: StrategyAnalysisTab) -> some View {
        let isSelected = tab == selection
        let isLast = tab == tabs.last
        let iconColor = isSelected ? Self.selectedIcon : Self.unselectedIcon
        let labelColor = isSelected ? Self.selectedLabel : Self.unselectedLabel
        return ZStack(alignment: .topLeading) {
            Image(systemName: tab.icon)
                .font(.system(size: M.iconSize, weight: .semibold))
                .foregroundStyle(iconColor)
                .shadow(color: isSelected ? Self.selectedIcon.opacity(0.5) : .clear, radius: 1.2)
                .frame(width: M.columnWidth, height: 16)
                .offset(y: M.iconCenterY - 8)
            NotoText.text(tab.title, size: M.labelSize)
                .foregroundStyle(labelColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: isSelected ? Self.selectedLabel.opacity(0.3) : .clear, radius: 1)
                .frame(width: M.columnWidth, height: 9)
                .offset(y: M.labelCenterY - 4.5)
            if !isLast {
                Rectangle().fill(Self.dividerColor)
                    .frame(width: 0.5, height: M.dividerHeight)
                    .offset(x: M.columnWidth - 0.25, y: M.dividerTop)
            }
            if isSelected {
                // 見本の光は下線のすぐ外側で約 0.26 の濃さ、約 4 で消える。
                ZStack {
                    Capsule().fill(Self.underlineColor)
                        .frame(width: M.underlineWidth, height: M.underlineThickness)
                        .blur(radius: 1.6)
                    Capsule().fill(Self.underlineColor)
                        .frame(width: M.underlineWidth, height: M.underlineThickness)
                }
                .frame(width: M.columnWidth, height: 6)
                .offset(y: M.underlineCenterY - 3)
            }
        }
        .frame(width: M.columnWidth, height: M.height, alignment: .topLeading)
        .contentShape(Rectangle())
        // V5BottomBar と同じ理由(Button でもシステム既定のハイライトが写り込む)で onTapGesture。
        .onTapGesture { selection = tab }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("strategyAnalysisTab_\(tab.testIdentifier)")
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
            // 戻るボタンは V5Header(共通部品)のまま。題名は見本(s1_01・s1_33)の大きさ(「みんなの分析」で約 12)に合わせて、
            // 空の題名の V5Header の上に別に置く。
            V5Header(title: "", back: true, onBack: onBack)
            NotoText.text(StrategyAnalysisHubHeaderRules.title, size: Self.titleSize)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .position(x: V5P.W / 2, y: Self.titleCenterY)
            if StrategyAnalysisHubHeaderRules.showsProBadge(plan: planStore.plan) {
                proBadge
                    // 見本 s1_33: 右端 224.9・幅 35.9・高さ 13.7。
                    .position(x: 207, y: Self.titleCenterY + 0.4)
            }
        }
    }

    /// 見本の題名の大きさ(「みんなの分析」6 文字の幅 70.6)と、戻るボタンの中心線(キャンバス上)。
    private static let titleSize: CGFloat = 12
    private static let titleCenterY: CGFloat = 35.4

    private var proBadge: some View {
        StrategyAnalysisProBadge()
    }
}

/// 金色の王冠の PRO バッジ(ハブの見出し)。`scale` で拡大でき、「分析を投稿」の見出しも同じ部品を使う。
struct StrategyAnalysisProBadge: View {
    var scale: CGFloat = 1
    var accessibilityId = "strategyAnalysisProBadge"

    var body: some View {
        HStack(spacing: 2 * scale) {
            Image(systemName: "crown.fill").font(.system(size: 6.5 * scale, weight: .bold))
            NotoText.text("PRO", size: 6.6 * scale)
        }
        .foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.0))
        .frame(width: 36 * scale, height: 13.7 * scale)
        .background(
            Capsule().fill(LinearGradient(
                colors: [
                    Color(red: 253 / 255, green: 212 / 255, blue: 108 / 255),
                    Color(red: 252 / 255, green: 196 / 255, blue: 88 / 255)
                ],
                startPoint: .top, endPoint: .bottom
            ))
        )
        .accessibilityLabel("PRO")
        .accessibilityIdentifier(accessibilityId)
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
    private static let bodyTop: CGFloat = 51.25
    private static let bodyBottom: CGFloat = 459.6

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
            // 上端は見本の上の横線(題名の中心 +15.85)。下端は下部タブの上(見本の帯と下部タブの間隔 3.7 を残す)。
            hubBody
                .frame(width: 214)
                .frame(width: V5P.W, height: Self.bodyBottom - Self.bodyTop, alignment: .top)
                // 下部タブの上で切る(一覧のカードが下部タブに重ならないように。2026-12-21 オーナー指示)。
                .clipped()
                .position(x: V5P.W / 2, y: (Self.bodyTop + Self.bodyBottom) / 2)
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
                    // 下部タブの上の線(本体の下端より 9 上)で一覧を止める。カードが下部タブにかからないように(2026-12-21 オーナー指示)。
                    .padding(.bottom, StrategyAnalysisLayout.ownScrollBottomInset)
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
    /// 自前でスクロールする区分の下端を、下部タブの線より上で止めるための余白。
    static let ownScrollBottomInset: CGFloat = 9

    static func usesOwnScroll(_ tab: StrategyAnalysisTab) -> Bool {
        tab == .communityAnalysis
    }
}
