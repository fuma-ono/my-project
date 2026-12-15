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

    func testRenderPriceBandSample() throws {
        try render(name: "priceband-sample") {
            PriceBandRootView(mode: .sample)
        }
    }

    func testRenderMarketAnalysisUSDJPY() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.usdjpy)
        try render(name: "market-usdjpy") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "USDJPY")
        }
    }

    func testRenderMarketAnalysisEURJPY() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.eurjpy)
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

    // MARK: - 分析ハブ全体(ヘッダー・4 区分・中身・ボトムバー)

    private func hubScreen(name: String, tab: StrategyAnalysisTab, scrollToBottom: Bool = false) throws {
        let result = try MarketFixtures.comparison(MarketFixtures.usdjpy)
        let builders = StrategyAnalysisSectionBuilders(
            marketAnalysis: {
                AnyView(MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "USDJPY"))
            },
            priceRangeAnalysis: { AnyView(PriceBandRootView(mode: .sample)) }
        )
        try renderFullScreen(name: name, settle: 3.0, scrollToBottom: scrollToBottom) {
            StrategyAnalysisHubView(
                apiClient: MockAPIClient(), tabSelection: .constant(0),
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

    // MARK: - みんなの分析(架空のデータを ScriptedAPIClient から流して描く)

    private func communityHub(name: String, client: ScriptedAPIClient, scrollToBottom: Bool = false) throws {
        let builders = StrategyAnalysisSectionBuilders(
            communityAnalysis: {
                AnyView(CommunityFeedRootView(apiClient: client, tabSelection: .constant(0), embedded: true))
            }
        )
        try renderFullScreen(name: name, settle: 4.0, scrollToBottom: scrollToBottom) {
            StrategyAnalysisHubView(
                apiClient: client, tabSelection: .constant(0),
                builders: builders, initialTab: .communityAnalysis
            )
        }
    }

    func testRenderHubCommunity() throws {
        try communityHub(name: "hub-community", client: CommunityPreviewFixtures.client())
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

    func testRenderCommunityDetail() async throws {
        let client = CommunityPreviewFixtures.client()
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        await access.load()
        let post = CommunityPreviewFixtures.decode(CommunityPost.self, CommunityPreviewFixtures.postCPI)
        // 詳細の読み込みが完了しない原因の切り分け(失敗なら CI の注釈に出る)。
        let fetched = try await CommunityPostService(apiClient: client).fetchPost(id: post.id)
        XCTAssertEqual(fetched.id, post.id)
        let comments = try await CommunityCommentService(apiClient: client).fetchComments(postId: post.id)
        XCTAssertEqual(comments.items.count, 3)
        let detailVM = CommunityPostDetailViewModel(
            postService: CommunityPostService(apiClient: client),
            commentService: CommunityCommentService(apiClient: client),
            reactionService: CommunityReactionService(apiClient: client),
            postId: post.id, initialPost: post
        )
        await detailVM.load()
        XCTAssertEqual(detailVM.comments.state, .loaded(comments.items), "state=\(detailVM.comments.state) refreshFailed=\(detailVM.refreshFailed)")
        try renderFullScreen(name: "community-detail", settle: 8.0) {
            CommunityPostDetailView(apiClient: client, post: post, access: access)
        }
    }

    func testRenderCommunityCompose() throws {
        let client = CommunityPreviewFixtures.client()
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        try renderFullScreen(name: "community-compose", settle: 3.0) {
            CommunityPostFlowView(
                apiClient: client, access: access,
                options: CommunityComposeOptions(predictionsEnabled: false),
                onFinished: { _ in }
            )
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
        flow.draftName = "為替ウォッチャー"
        try renderFullScreen(name: "community-displayname", settle: 2.0) {
            VStack(spacing: 0) {
                HStack {
                    Text(CommunityFeedText.cancel.text).foregroundStyle(V5P.cyan)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                CommunityDisplayNameStepView(flow: flow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(SettingsCardStyle.cardFill.ignoresSafeArea())
        }
    }
}
