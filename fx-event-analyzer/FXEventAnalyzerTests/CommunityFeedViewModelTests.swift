import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1 のフィードの ViewModel の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

/// エンドポイントごとに答えを決めるクライアント(古い応答が遅れて届く場面のテスト用)。
private final class CommunityFeedRoutedAPIClient: APIClient {
    private let handler: (Endpoint) async throws -> Any

    init(_ handler: @escaping (Endpoint) async throws -> Any) {
        self.handler = handler
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let value = try await handler(endpoint)
        guard let typed = value as? T else {
            throw APIError.decoding("CommunityFeedRoutedAPIClient: result does not match requested type \(T.self)")
        }
        return typed
    }
}

@MainActor
final class CommunityFeedViewModelTests: XCTestCase {
    private func makeViewModel(
        _ apiClient: APIClient,
        filter: CommunityFeedFilter = CommunityFeedFilter(),
        pageSize: Int? = nil
    ) -> CommunityFeedViewModel {
        CommunityFeedViewModel(service: CommunityPostService(apiClient: apiClient), filter: filter, pageSize: pageSize)
    }

    private func query(_ endpoint: Endpoint?, _ name: String) -> String? {
        endpoint?.queryItems.first(where: { $0.name == name })?.value
    }

    private func posts(_ ids: [String]) -> [CommunityPost] {
        ids.map { CommunityFeedFixtures.post($0) }
    }

    func testInitialStateIsIdle() {
        XCTAssertEqual(makeViewModel(MockAPIClient()).state, .idle)
    }

    func testLoadShowsTheItems() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page(["a", "b"], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(posts(["a", "b"])))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadSendsThePageSizeAsLimit() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page(["a"], nextCursor: nil))

        await makeViewModel(apiClient, pageSize: 20).load()

        XCTAssertEqual(query(apiClient.lastEndpoint, "limit"), "20")
    }

    func testLoadWithNothingIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .empty)
    }

    func testLoadFailureIsAnErrorThatCanBeReloaded() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .unauthorized, message: "no token", httpStatus: 401))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.loginRequired))

        apiClient.result = .success(CommunityFeedFixtures.page(["a"], nextCursor: nil))
        await viewModel.reload()
        XCTAssertEqual(viewModel.state, .loaded(posts(["a"])))
    }

    func testLoadFailureClassifiesNetworkErrors() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .error(.network))
    }

    func testLoadFailureClassifiesWrappedReasonErrors() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: .forbidden, status: 403, reason: "ACCOUNT_RESTRICTED"))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .error(.accountRestricted))
    }

    func testLoadMoreAppendsTheNextPageWithTheCursor() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page(["a"], nextCursor: "C1"),
            CommunityFeedFixtures.page(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded(posts(["a", "b"])))
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertEqual(query(apiClient.endpoints.last, "cursor"), "C1")
        XCTAssertFalse(viewModel.isLoadingMore)
    }

    func testLoadMoreKeepsTheFilterInTheQuery() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page(["a"], nextCursor: "C1"),
            CommunityFeedFixtures.page(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient, filter: CommunityFeedFilter(fxPairId: "p1"))
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(query(apiClient.endpoints.last, "fx_pair_id"), "p1")
    }

    func testLoadMoreFailureKeepsTheListAndCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page(["a"], nextCursor: "C1"),
            APIError.transport("offline"),
            CommunityFeedFixtures.page(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()
        XCTAssertTrue(viewModel.loadMoreFailed)
        XCTAssertTrue(viewModel.hasMore)
        XCTAssertEqual(viewModel.state, .loaded(posts(["a"])))

        await viewModel.loadMore()
        XCTAssertFalse(viewModel.loadMoreFailed)
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertEqual(viewModel.state, .loaded(posts(["a", "b"])))
    }

    func testLoadMoreWithoutANextPageDoesNothing() async {
        let apiClient = SequentialMockAPIClient([CommunityFeedFixtures.page(["a"], nextCursor: nil)])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testLoadMoreBeforeLoadDoesNothing() async {
        let apiClient = SequentialMockAPIClient([])
        let viewModel = makeViewModel(apiClient)

        await viewModel.loadMore()

        XCTAssertEqual(apiClient.endpoints.count, 0)
        XCTAssertEqual(viewModel.state, .idle)
    }

    func testEmptyPageWithACursorIsSkippedUntilItemsArrive() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page([], nextCursor: "SKIP1"),
            CommunityFeedFixtures.page(["a"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(posts(["a"])))
        XCTAssertEqual(apiClient.endpoints.count, 2)
        XCTAssertEqual(query(apiClient.endpoints.last, "cursor"), "SKIP1")
    }

    func testEmptyPagesAreSkippedOnlyUpToTheLimit() async {
        var queue: [Any] = []
        for _ in 0..<(CommunityFeedViewModel.maxEmptyPageSkips + 3) {
            queue.append(CommunityFeedFixtures.page([], nextCursor: "SKIP"))
        }
        let apiClient = SequentialMockAPIClient(queue)
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(apiClient.endpoints.count, CommunityFeedViewModel.maxEmptyPageSkips + 1)
        XCTAssertEqual(viewModel.state, .empty)
        XCTAssertTrue(viewModel.hasMore)
    }

    func testLoadMoreContinuesFromEmptyStateWhenSkipLimitWasReached() async {
        var queue: [Any] = []
        for _ in 0..<(CommunityFeedViewModel.maxEmptyPageSkips + 1) {
            queue.append(CommunityFeedFixtures.page([], nextCursor: "SKIP"))
        }
        queue.append(CommunityFeedFixtures.page(["a"], nextCursor: nil))
        let apiClient = SequentialMockAPIClient(queue)
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .empty)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded(posts(["a"])))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testApplyFilterReloadsFromTheTopWithTheNewFilter() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page(["a"], nextCursor: "C1"),
            CommunityFeedFixtures.page(["z"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.applyFilter(CommunityFeedFilter(eventId: "e1", kind: .analysis))

        XCTAssertEqual(viewModel.filter, CommunityFeedFilter(eventId: "e1", kind: .analysis))
        XCTAssertEqual(viewModel.state, .loaded(posts(["z"])))
        XCTAssertEqual(query(apiClient.endpoints.last, "event_id"), "e1")
        XCTAssertEqual(query(apiClient.endpoints.last, "kind"), "analysis")
        XCTAssertNil(query(apiClient.endpoints.last, "cursor"))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testApplyingTheSameFilterDoesNotReload() async {
        let apiClient = SequentialMockAPIClient([CommunityFeedFixtures.page(["a"], nextCursor: nil)])
        let viewModel = makeViewModel(apiClient, filter: CommunityFeedFilter(fxPairId: "p1"))
        await viewModel.load()

        await viewModel.applyFilter(CommunityFeedFilter(fxPairId: "p1"))

        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testFilterWithNoMatchesIsEmpty() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.page(["a"], nextCursor: nil),
            CommunityFeedFixtures.page([], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.applyFilter(CommunityFeedFilter(fxPairId: "none"))

        XCTAssertEqual(viewModel.state, .empty)
    }

    func testAStaleResponseAfterAFilterChangeIsDiscarded() async {
        let client = CommunityFeedRoutedAPIClient { endpoint in
            let pair = endpoint.queryItems.first(where: { $0.name == "fx_pair_id" })?.value
            if pair == "old" {
                try? await Task.sleep(for: .milliseconds(300))
                return CommunityFeedFixtures.page(["old-post"], nextCursor: "OLD-CURSOR")
            }
            return CommunityFeedFixtures.page(["new-post"], nextCursor: nil)
        }
        let viewModel = makeViewModel(client, filter: CommunityFeedFilter(fxPairId: "old"))

        let first = Task { await viewModel.load() }
        try? await Task.sleep(for: .milliseconds(50))
        await viewModel.applyFilter(CommunityFeedFilter(fxPairId: "new"))
        await first.value

        XCTAssertEqual(viewModel.state, .loaded(posts(["new-post"])))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testRemovePostDropsItAndEndsEmptyWhenLast() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page(["a", "b"], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        viewModel.removePost(id: "a")
        XCTAssertEqual(viewModel.state, .loaded(posts(["b"])))
        viewModel.removePost(id: "b")
        XCTAssertEqual(viewModel.state, .empty)
        viewModel.removePost(id: "unknown")
        XCTAssertEqual(viewModel.state, .empty)
    }

    func testReplacePostSwapsTheItem() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page(["a", "b"], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        let edited = CommunityFeedFixtures.post("a", title: "新しいタイトル")
        viewModel.replacePost(edited)

        XCTAssertEqual(viewModel.state, .loaded([edited, CommunityFeedFixtures.post("b")]))
    }

    func testPrependPostAddsToTheTopOnlyOnce() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page(["a"], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        viewModel.prependPost(CommunityFeedFixtures.post("n"))
        viewModel.prependPost(CommunityFeedFixtures.post("n"))

        XCTAssertEqual(viewModel.state, .loaded(posts(["n", "a"])))
    }

    func testPrependPostBeforeLoadIsIgnored() {
        let viewModel = makeViewModel(MockAPIClient())

        viewModel.prependPost(CommunityFeedFixtures.post("n"))

        XCTAssertEqual(viewModel.state, .idle)
    }
}
