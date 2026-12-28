import SwiftUI
import UIKit
import XCTest
@testable import FXEventAnalyzer

private struct PreviewStubProvider: MarketAnalysisProviding {
    let outcome: Result<MarketComparison, Error>

    func loadComparison(pairSymbol: String) async throws -> MarketComparison {
        try outcome.get()
    }
}

/// 画面の見た目を PNG にして書き出すテスト(HQ が CI の成果物から画面を確認するため)。
/// 環境変数 SCREEN_PREVIEW_DIR(xcodebuild では TEST_RUNNER_SCREEN_PREVIEW_DIR)が無いときはスキップする。
/// 本番コードは変更しない。ハブと同じく幅 234 の V5 キャンバスを 393pt の画面幅に拡大して描く。
@MainActor
final class ScreenPreviewRenderTests: XCTestCase {
    private static let screenWidth: CGFloat = 393
    private static let screenHeight: CGFloat = 1500

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["SCREEN_PREVIEW_DIR"], !path.isEmpty else {
            throw XCTSkip("SCREEN_PREVIEW_DIR is not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// 幅 214 の中身を、ハブと同じ拡大率(393/234)で画面に載せて PNG にする。
    private func render<Content: View>(name: String, settle: TimeInterval = 2.0, @ViewBuilder content: () -> Content) throws {
        let scale = Self.screenWidth / V5P.W
        let root = ZStack(alignment: .top) {
            V5GlowBackground()
            content()
                .frame(width: 214)
                .padding(.top, 60 / scale)
                .scaleEffect(scale, anchor: .top)
        }
        .frame(width: Self.screenWidth, height: Self.screenHeight, alignment: .top)
        .background(Color(red: 0.004, green: 0.020, blue: 0.055))
        .environment(\.colorScheme, .dark)
        try renderRoot(name: name, settle: settle, size: CGSize(width: Self.screenWidth, height: Self.screenHeight), root: root)
    }

    /// 画面全体(V5Viewport を使う画面)を 393x852 で描く。
    private func renderFullScreen<Content: View>(name: String, settle: TimeInterval = 2.5, scrollToBottom: Bool = false, @ViewBuilder content: () -> Content) throws {
        let size = CGSize(width: Self.screenWidth, height: 852)
        let root = NavigationStack { content() }
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        try renderRoot(name: name, settle: settle, size: size, root: root, scrollToBottom: scrollToBottom)
    }

    private func findScrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        for sub in view.subviews { found += findScrollViews(in: sub) }
        return found
    }

    private func renderRoot<Root: View>(name: String, settle: TimeInterval, size: CGSize, root: Root, scrollToBottom: Bool = false) throws {
        let directory = try outputDirectory()
        let bounds = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = UIColor(red: 0.004, green: 0.020, blue: 0.055, alpha: 1)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: bounds)
        window.frame = bounds
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        spin(settle)
        host.view.layoutIfNeeded()
        if scrollToBottom {
            for scroll in findScrollViews(in: host.view) where scroll.contentSize.height > scroll.bounds.height {
                scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom), animated: false)
            }
            spin(0.8)
            host.view.layoutIfNeeded()
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        guard let data = image.pngData() else {
            XCTFail("could not encode PNG for \(name)")
            return
        }
        try data.write(to: directory.appendingPathComponent("\(name).png"))
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Splash(起動の進捗)

    private func renderSplash(name: String, steps: [LaunchProgress.Step], slow: Bool = false) throws {
        let progress = LaunchProgress(
            slowThreshold: .zero,
            sleep: { duration in
                if duration == .zero { return }
                try await Task.sleep(for: .seconds(100_000))
            }
        )
        if slow { progress.begin() }
        for step in steps { progress.finish(step) }
        let viewModel = SplashViewModel(
            authService: MockAuthService(), apiClient: MockAPIClient(), progress: progress, onFinished: { _ in }
        )
        let size = CGSize(width: Self.screenWidth, height: 852)
        let root = SplashView(viewModel: viewModel, autoStart: false)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        try renderRoot(name: name, settle: 1.0, size: size, root: root)
    }

    func testRenderSplashProgress0() throws {
        try renderSplash(name: "splash-progress-0", steps: [])
    }

    func testRenderSplashProgress50() throws {
        try renderSplash(name: "splash-progress-50", steps: [.session, .home])
    }

    func testRenderSplashProgress75() throws {
        try renderSplash(name: "splash-progress-75", steps: [.session, .home, .entitlements])
    }

    func testRenderSplashWakingServer() throws {
        try renderSplash(name: "splash-waking-server", steps: [], slow: true)
    }

    func testRenderPriceBandSample() throws {
        try render(name: "priceband-sample") {
            PriceBandRootView(mode: .sample)
        }
    }

    func testRenderPriceBandDailyPreparing() throws {
        try render(name: "priceband-daily-preparing") {
            PriceBandRootView(mode: .sample, initialTimeframe: .daily)
        }
    }

    func testRenderPriceBandHourly() throws {
        try render(name: "priceband-hourly") {
            PriceBandRootView(mode: .sample, initialTimeframe: .h1)
        }
    }

    /// 鮮度つき(meta.data_as_of)の固定 JSON。`hoursAgo` 時間前が最終更新。
    private func withFreshness(_ json: String, hoursAgo: Double, stale: Bool) -> String {
        let asOf = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 3600))
        return json.replacingOccurrences(
            of: #""plan":"FREE""#,
            with: #""plan":"FREE","data_as_of":{"as_of":"\#(asOf)","is_stale":\#(stale),"stale_after_hours":13}"#
        )
    }

    func testRenderMarketAnalysisUSDJPY() throws {
        let result = try MarketFixtures.comparison(withFreshness(MarketFixtures.usdjpy, hoursAgo: 2, stale: false))
        try render(name: "market-usdjpy") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "USDJPY")
        }
    }

    func testRenderMarketAnalysisGBPUSD() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.gbpusd)
        try render(name: "market-gbpusd") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "GBPUSD")
        }
    }

    func testRenderMarketAnalysisEURJPY() throws {
        let result = try MarketFixtures.comparison(withFreshness(MarketFixtures.eurjpy, hoursAgo: 20, stale: true))
        try render(name: "market-eurjpy") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "EURJPY")
        }
    }

    func testRenderCommunityMyMenu() throws {
        try renderFullScreen(name: "community-mymenu") {
            CommunityMyMenuView(
                apiClient: MockAPIClient(), tabSelection: .constant(0),
                flags: .default
            )
        }
    }

    // MARK: - みんなの分析: ランキング・分析履歴・アプリの分析との比較(架空のデータ。書き込みは無い)

    private func mockClient(_ path: String, _ value: Any) -> MockAPIClient {
        let api = MockAPIClient()
        api.results[path] = .success(value)
        return api
    }

    func testRenderCommunityRankingPopularity() throws {
        let api = mockClient("community/rankings", CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularityDesign))
        try renderFullScreen(name: "community-ranking-popularity") {
            CommunityRankingView(apiClient: api, tabSelection: .constant(0), flags: CommunityFeatureFlags(followEnabled: true))
        }
    }

    func testRenderCommunityRankingStreak() throws {
        let api = mockClient("community/rankings", CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.streak))
        try renderFullScreen(name: "community-ranking-streak") {
            CommunityRankingView(apiClient: api, tabSelection: .constant(0), initialType: .streak, flags: CommunityFeatureFlags(followEnabled: true))
        }
    }

    /// 予想が OFF(既定)のとき、分析精度は偽の数値を出さず「準備中」と出す。
    func testRenderCommunityRankingAccuracyPreparing() throws {
        let api = mockClient("community/rankings", CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyPreparing))
        try renderFullScreen(name: "community-ranking-accuracy-preparing") {
            CommunityRankingView(apiClient: api, tabSelection: .constant(0), initialType: .accuracy, flags: CommunityFeatureFlags(followEnabled: true))
        }
    }

    func testRenderCommunityRankingAccuracyReady() throws {
        let api = mockClient("community/rankings", CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyReady))
        try renderFullScreen(name: "community-ranking-accuracy") {
            CommunityRankingView(apiClient: api, tabSelection: .constant(0), initialType: .accuracy, flags: CommunityFeatureFlags(followEnabled: true))
        }
    }

    func testRenderCommunityAuthorProfile() throws {
        let api = mockClient("community/authors/a1/profile", CommunityRankingFixtures.decode(CommunityAuthorProfile.self, CommunityRankingFixtures.profile))
        try renderFullScreen(name: "community-author-profile") {
            CommunityAuthorProfileView(apiClient: api, authorId: "a1", tabSelection: .constant(0))
        }
    }

    func testRenderCommunityHistory() throws {
        let api = mockClient("community/me/history", CommunityRankingFixtures.decode(CommunityHistoryResponse.self, CommunityRankingFixtures.history))
        try renderFullScreen(name: "community-history") {
            CommunityHistoryView(apiClient: api, tabSelection: .constant(0))
        }
    }

    func testRenderCommunityHistoryPreparing() throws {
        let api = mockClient("community/me/history", CommunityRankingFixtures.decode(CommunityHistoryResponse.self, CommunityRankingFixtures.historyPreparing))
        try renderFullScreen(name: "community-history-preparing") {
            CommunityHistoryView(apiClient: api, tabSelection: .constant(0))
        }
    }

    func testRenderCommunityComparisonMatch() throws {
        let api = mockClient("community/posts/p1/comparison", CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonMatch))
        try renderFullScreen(name: "community-comparison-match") {
            CommunityComparisonView(apiClient: api, postId: "p1")
        }
    }

    func testRenderCommunityComparisonUnknown() throws {
        let api = mockClient("community/posts/p1/comparison", CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonDiffer))
        try renderFullScreen(name: "community-comparison-unknown") {
            CommunityComparisonView(apiClient: api, postId: "p1")
        }
    }

    /// 価格データの準備ができるまで、アプリの分析は「準備中」。
    func testRenderCommunityComparisonPreparing() throws {
        let api = mockClient("community/posts/p1/comparison", CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonPreparing))
        try renderFullScreen(name: "community-comparison-preparing") {
            CommunityComparisonView(apiClient: api, postId: "p1")
        }
    }

    func testRenderCommunityNoticeList() throws {
        let page = try CommunityPollFixtures.decoder().decode(
            CommunityNoticePage.self, from: CommunityPollFixtures.data(CommunityPollFixtures.noticePageTwoWithMore)
        )
        let api = MockAPIClient()
        api.result = .success(CommunityNoticePage(items: page.items, unreadCount: page.unreadCount, hasMore: false, nextOffset: nil))
        let viewModel = CommunityNoticeViewModel(service: CommunityNoticeService(apiClient: api))
        try renderFullScreen(name: "community-notices") {
            CommunityNoticeListView(viewModel: viewModel, tabSelection: .constant(0))
        }
    }

    // MARK: - 入口(設定の「みんなの分析」・通知一覧の「運営からのお知らせ」)

    func testRenderSettingsWithCommunityRow() throws {
        try renderFullScreen(name: "settings-community") {
            SettingsView(
                apiClient: MockAPIClient(), authService: MockAuthService(),
                onSignOut: {}, tabSelection: .constant(4)
            )
        }
    }

    /// 通知の記録があり、運営からのお知らせ(未読 2 件)があるとき(先頭に固定の行)。
    func testRenderNotificationListWithNotice() throws {
        let store = NotificationsStore.shared
        store.removeAll()
        store.recordSystem(targetID: "preview", title: "通知設定を更新しました", body: "通知の条件を変更しました。", now: Date().addingTimeInterval(-3600))
        defer { store.removeAll() }
        let page = try CommunityPollFixtures.decoder().decode(
            CommunityNoticePage.self, from: CommunityPollFixtures.data(CommunityPollFixtures.noticePageTwoWithMore)
        )
        let api = MockAPIClient()
        api.results["community/me/notices"] = .success(CommunityNoticePage(items: page.items, unreadCount: page.unreadCount, hasMore: false, nextOffset: nil))
        try renderFullScreen(name: "notifications-community-notice") {
            NotificationListView(apiClient: api, tabSelection: .constant(0))
        }
    }

    // MARK: - 分析ハブ全体(ヘッダー・4 区分・中身・ボトムバー)

    private func hubScreen(name: String, tab: StrategyAnalysisTab, scrollToBottom: Bool = false) throws {
        let result = try MarketFixtures.comparison(withFreshness(MarketFixtures.usdjpy, hoursAgo: 20, stale: true))
        let builders = StrategyAnalysisSectionBuilders(
            marketAnalysis: {
                AnyView(MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "USDJPY"))
            },
            priceRangeAnalysis: { AnyView(PriceBandRootView(mode: .sample)) }
        )
        try renderFullScreen(name: name, settle: 3.0, scrollToBottom: scrollToBottom) {
            StrategyAnalysisHubView(
                apiClient: MockAPIClient(), tabSelection: .constant(1),
                builders: builders, initialTab: tab
            )
        }
    }

    func testRenderHubPriceRange() throws {
        try hubScreen(name: "hub-pricerange", tab: .priceRangeAnalysis)
    }

    func testRenderHubMarket() throws {
        try hubScreen(name: "hub-market", tab: .marketAnalysis)
    }

    func testRenderHubMarketBottom() throws {
        try hubScreen(name: "hub-market-bottom", tab: .marketAnalysis, scrollToBottom: true)
    }

    // MARK: - みんなの分析(架空のデータを ScriptedAPIClient から流して描く)

    private func communityHub(name: String, client: ScriptedAPIClient, scrollToBottom: Bool = false, planStore: PlanStore? = nil,
                              flags: CommunityFeatureFlags = CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: true, followEnabled: true, recommendedEnabled: true)) throws {
        // 既定は PRO プランの利用者(見出しの右に金色の PRO バッジ。ハブの見出しは 4 区分で共通)。
        let pro = proPlanStore()
        let builders = StrategyAnalysisSectionBuilders(
            communityAnalysis: {
                AnyView(CommunityFeedRootView(apiClient: client, tabSelection: .constant(0), embedded: true, flags: flags))
            }
        )
        try renderFullScreen(name: name, settle: 4.0, scrollToBottom: scrollToBottom) {
            StrategyAnalysisHubView(
                apiClient: client, tabSelection: .constant(1),
                builders: builders, initialTab: .communityAnalysis, planStore: planStore ?? pro
            )
        }
    }

    func testRenderHubCommunity() throws {
        try communityHub(name: "hub-community", client: CommunityPreviewFixtures.client())
    }

    /// Pro プランの利用者(ヘッダー右に PRO バッジが出る)。
    func testRenderHubCommunityPro() throws {
        try renderHubCommunityPro(name: "hub-community-pro", flags: CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: true, followEnabled: true, recommendedEnabled: true))
    }

    /// 本番の既定(予想 OFF)の見た目。予想のタグは出ず、絞り込みの題名は「投票」。
    func testRenderHubCommunityPredictionsOff() throws {
        try renderHubCommunityPro(name: "hub-community-pred-off", flags: .default)
    }

    private func renderHubCommunityPro(name: String, flags: CommunityFeatureFlags) throws {
        let api = MockAPIClient()
        api.results["entitlements"] = .success(EntitlementsResponse(features: [], plan: .pro, limits: nil))
        let store = PlanStore()
        // 同期のテストのまま読み込みを待つ(async にすると画面の .task が進まない。上の詳細画面の注記と同じ)。
        let loaded = expectation(description: "plan loaded")
        Task { await store.load(apiClient: api); loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        try communityHub(name: name, client: CommunityPreviewFixtures.client(), planStore: store, flags: flags)
    }

    func testRenderHubCommunityScrolled() throws {
        try communityHub(name: "hub-community-scrolled", client: CommunityPreviewFixtures.client(), scrollToBottom: true)
    }

    func testRenderHubCommunityEmpty() throws {
        try communityHub(
            name: "hub-community-empty",
            client: CommunityPreviewFixtures.client(feed: .success(CommunityPreviewFixtures.emptyFeedPage))
        )
    }

    func testRenderHubCommunityError() throws {
        try communityHub(
            name: "hub-community-error",
            client: CommunityPreviewFixtures.client(feed: .failure(APIError.server(code: .internalError, message: "m", httpStatus: 500)))
        )
    }

    /// 同期のテストにする: async だと main actor を塞いだまま RunLoop を回すため、詳細画面の `.task`(コメント読み込み)が
    /// 進まず、コメントが読み込み中のまま描かれていた(ハブの描画は同期のテストなので進む)。
    func testRenderCommunityDetail() throws {
        let client = CommunityPreviewFixtures.client()
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        Task { await access.load() }
        let post = CommunityPreviewFixtures.decode(CommunityPost.self, CommunityPreviewFixtures.postCPI)
        try renderFullScreen(name: "community-detail", settle: 4.0) {
            CommunityPostDetailView(apiClient: client, post: post, access: access)
                .environment(\.communityFeatureFlags, CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: true, followEnabled: true, recommendedEnabled: true, commentLikesEnabled: true))
        }
    }

    /// 返信を開いた状態のコメント一覧(「返信 N件を表示」を押したあと)。
    func testRenderCommunityCommentReplies() throws {
        let client = CommunityPreviewFixtures.client()
        let list = CommunityCommentListViewModel(service: CommunityCommentService(apiClient: client), postId: CommunityPreviewFixtures.postIdCPI)
        Task {
            await list.load()
            await list.toggleReplies(parentId: "c0000000-0000-4000-8000-000000000201")
        }
        try renderFullScreen(name: "community-comment-replies", settle: 3.0) {
            ScrollView {
                CommunityCommentsSectionView(list: list, onReport: { _ in }, onBlock: { _ in }, onDelete: { _ in }, onReply: { _ in }, likesEnabled: true, totalCount: 50)
                    .padding(.horizontal, CommunityMetrics.cardMargin)
                    .padding(.top, 60)
            }
        }
    }

    /// Pro プランの利用者のストア(作成画面の見出しの右に PRO バッジが出る。ハブと同じ規則)。
    private func proPlanStore() -> PlanStore {
        let api = MockAPIClient()
        api.results["entitlements"] = .success(EntitlementsResponse(features: [], plan: .pro, limits: nil))
        let store = PlanStore()
        let loaded = expectation(description: "plan loaded")
        Task { await store.load(apiClient: api); loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        return store
    }

    func testRenderCommunityCompose() throws {
        let client = CommunityPreviewFixtures.client()
        let store = proPlanStore()
        try renderFullScreen(name: "community-compose", settle: 3.0) {
            CommunityFlowChrome(title: "分析を投稿", composeStyle: true, planStore: store, onBack: {}) {
                CommunityComposeView(
                    apiClient: client,
                    options: CommunityComposeOptions(predictionsEnabled: false),
                    onPosted: { _ in },
                    onClose: { _ in },
                    onTermsRequired: {}
                )
            }
        }
    }

    /// 入力済み(タイトル・本文あり。投稿するが押せる状態)。PRO プランの表示(王冠のバッジ)も確かめる。
    func testRenderCommunityComposeFilled() throws {
        let client = CommunityPreviewFixtures.client()
        let store = proPlanStore()
        try renderFullScreen(name: "community-compose-filled", settle: 3.0) {
            CommunityFlowChrome(title: "分析を投稿", composeStyle: true, planStore: store, onBack: {}) {
                CommunityComposeView(
                    apiClient: client,
                    options: CommunityComposeOptions(predictionsEnabled: false),
                    onPosted: { _ in },
                    onClose: { _ in },
                    onTermsRequired: {},
                    initialTitle: "米雇用統計は強めの予想",
                    initialBody: "市場予想を上回れば 150 円台を再び試す展開を想定しています。発表直後の値動きが大きくなりやすいので注意したいです。",
                    initialPairId: "20000000-0000-0000-0000-000000000002"
                )
            }
        }
    }

    /// チップにないペア(「その他」のメニューの中のもの)を選んだ状態。
    func testRenderCommunityComposeOtherPair() throws {
        let client = CommunityPreviewFixtures.client()
        let store = proPlanStore()
        try renderFullScreen(name: "community-compose-otherpair", settle: 3.0) {
            CommunityFlowChrome(title: "分析を投稿", composeStyle: true, planStore: store, onBack: {}) {
                CommunityComposeView(
                    apiClient: client,
                    options: CommunityComposeOptions(predictionsEnabled: false),
                    onPosted: { _ in },
                    onClose: { _ in },
                    onTermsRequired: {},
                    initialPairId: "20000000-0000-0000-0000-000000000004"
                )
            }
        }
    }

    func testRenderCommunityConsent() throws {
        let client = CommunityPreviewFixtures.newUserClient()
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        try renderFullScreen(name: "community-consent", settle: 3.0) {
            CommunityPostFlowView(apiClient: client, access: access, onFinished: { _ in })
        }
    }

    func testRenderCommunityDisplayName() async throws {
        let client = CommunityPreviewFixtures.newUserClient()
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        let flow = CommunityPostFlowViewModel(access: access, apiClient: client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "ユーザー4821"
        try renderFullScreen(name: "community-displayname", settle: 2.0) {
            ZStack {
                CommunityFeedView(apiClient: client, access: access, onOpenPost: { _ in }, onCompose: {}, embedded: false)
                CommunityFlowChrome(title: "分析・予想を投稿", dimmed: true, transparentBackdrop: true, onBack: {}) {
                    CommunityDisplayNameStepView(flow: flow)
                }
            }
        }
    }
}
