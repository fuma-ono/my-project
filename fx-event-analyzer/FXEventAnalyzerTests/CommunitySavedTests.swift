import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I4 保存一覧(GET /community/me/saves)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

final class CommunitySavedModelsTests: XCTestCase {
    func testPageDecodesAPublishedItemAndAFrame() throws {
        let data = CommunityModerationFixtures.data(CommunityModerationFixtures.savedPagePublishedAndFrame)
        let page = try CommunityModerationFixtures.decoder().decode(CommunitySavedPage.self, from: data)

        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.nextCursor, "CURSOR-2")

        let first = page.items[0]
        XCTAssertEqual(first.id, "80000000-0000-0000-0000-000000000001")
        XCTAssertEqual(first.state, .published)
        XCTAssertTrue(first.state.showsBody)
        XCTAssertEqual(first.title, "米CPI発表後の値動きについて(サンプル)")
        XCTAssertEqual(first.author?.displayName, "FXトレーダーK(サンプル)")
        XCTAssertNil(first.author?.handle)
        XCTAssertEqual(first.fxPair?.symbol, "USD/JPY")
        XCTAssertEqual(first.event?.name, "米CPI")
        XCTAssertEqual(first.prediction?.direction, "UP")
        XCTAssertEqual(first.prediction?.windowMinutes, 15)
        XCTAssertEqual(first.likeCount, 342)
        XCTAssertEqual(first.commentCount, 12)
        XCTAssertEqual(first.saveCount, 48)
        XCTAssertEqual(first.savedByMe, true)

        let frame = page.items[1]
        XCTAssertEqual(frame.state, .moderated)
        XCTAssertFalse(frame.state.showsBody)
        XCTAssertNil(frame.title)
        XCTAssertNil(frame.body)
        XCTAssertNil(frame.author)
    }

    func testUnknownStateDecodesAsUnknownInsteadOfFailing() throws {
        let data = CommunityModerationFixtures.data(CommunityModerationFixtures.savedPageUnknownState)
        let page = try CommunityModerationFixtures.decoder().decode(CommunitySavedPage.self, from: data)

        XCTAssertEqual(page.items.first?.state, .unknown)
        XCTAssertEqual(page.items.first?.state.showsBody, false)
        XCTAssertNil(page.nextCursor)
    }

    func testEveryStateRawValueIsDecoded() {
        let pairs: [(String, CommunitySavedItemState)] = [
            ("PUBLISHED", .published), ("HELD", .held), ("MODERATED", .moderated),
            ("UNDER_REVIEW", .underReview), ("DELETED_BY_AUTHOR", .deletedByAuthor)
        ]
        for (raw, expected) in pairs {
            XCTAssertEqual(CommunitySavedItemState(rawValue: raw), expected)
        }
        XCTAssertTrue(CommunitySavedItemState.held.showsBody)
        XCTAssertFalse(CommunitySavedItemState.deletedByAuthor.showsBody)
    }
}

final class CommunitySavedServiceTests: XCTestCase {
    func testFetchSavesWithoutCursorSendsNoQuery() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunitySavedPage(items: [], nextCursor: nil))

        _ = try await CommunitySavedService(apiClient: apiClient).fetchSaves()

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/saves")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
    }

    func testFetchSavesSendsCursorAndLimit() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunitySavedPage(items: [], nextCursor: nil))

        _ = try await CommunitySavedService(apiClient: apiClient).fetchSaves(cursor: "CURSOR-2", limit: 20)

        let items = apiClient.lastEndpoint?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "cursor" })?.value, "CURSOR-2")
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "20")
    }

    func testUnsaveDeletesThePostSavePath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunitySavedService(apiClient: apiClient).unsave(postId: "p1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/save")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }
}

@MainActor
final class CommunitySavedViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunitySavedViewModel {
        CommunitySavedViewModel(service: CommunitySavedService(apiClient: apiClient))
    }

    private func cursor(of endpoint: Endpoint?) -> String? {
        endpoint?.queryItems.first(where: { $0.name == "cursor" })?.value
    }

    func testInitialStateIsLoading() {
        XCTAssertEqual(makeViewModel(MockAPIClient()).state, .loading)
    }

    func testLoadShowsTheItems() async {
        let page = CommunityModerationFixtures.savedPage(["a", "b"], nextCursor: nil)
        let apiClient = MockAPIClient()
        apiClient.result = .success(page)
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(page.items))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadWithNothingSavedIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityModerationFixtures.savedPage([], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .empty)
    }

    func testLoadFailureIsAnErrorThatCanBeRetried() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .unauthorized, message: "no token", httpStatus: 401))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.loginRequired))

        apiClient.result = .success(CommunityModerationFixtures.savedPage(["a"], nextCursor: nil))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded([CommunityModerationFixtures.savedFrame("a", state: .published)]))
    }

    func testLoadMoreAppendsTheNextPageWithTheCursor() async {
        let apiClient = SequentialMockAPIClient([
            CommunityModerationFixtures.savedPage(["a"], nextCursor: "C1"),
            CommunityModerationFixtures.savedPage(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded([
            CommunityModerationFixtures.savedFrame("a", state: .published),
            CommunityModerationFixtures.savedFrame("b", state: .published)
        ]))
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertEqual(cursor(of: apiClient.endpoints.last), "C1")
        XCTAssertFalse(viewModel.isLoadingMore)
    }

    func testLoadMoreFailureKeepsTheListAndCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            CommunityModerationFixtures.savedPage(["a"], nextCursor: "C1"),
            APIError.transport("offline"),
            CommunityModerationFixtures.savedPage(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()
        XCTAssertTrue(viewModel.loadMoreFailed)
        XCTAssertTrue(viewModel.hasMore)
        XCTAssertEqual(viewModel.state, .loaded([CommunityModerationFixtures.savedFrame("a", state: .published)]))

        await viewModel.loadMore()
        XCTAssertFalse(viewModel.loadMoreFailed)
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadMoreWithoutANextPageDoesNothing() async {
        let apiClient = SequentialMockAPIClient([CommunityModerationFixtures.savedPage(["a"], nextCursor: nil)])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testEmptyPageWithACursorIsSkippedUntilItemsArrive() async {
        let apiClient = SequentialMockAPIClient([
            CommunityModerationFixtures.savedPage([], nextCursor: "SKIP1"),
            CommunityModerationFixtures.savedPage(["a"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded([CommunityModerationFixtures.savedFrame("a", state: .published)]))
        XCTAssertEqual(apiClient.endpoints.count, 2)
        XCTAssertEqual(cursor(of: apiClient.endpoints.last), "SKIP1")
    }

    func testEmptyPagesAreSkippedOnlyUpToTheLimit() async {
        var queue: [Any] = []
        for _ in 0..<(CommunitySavedViewModel.maxEmptyPageSkips + 3) {
            queue.append(CommunityModerationFixtures.savedPage([], nextCursor: "SKIP"))
        }
        let apiClient = SequentialMockAPIClient(queue)
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(apiClient.endpoints.count, CommunitySavedViewModel.maxEmptyPageSkips + 1)
        XCTAssertEqual(viewModel.state, .empty)
    }

    func testLoadMoreContinuesFromEmptyStateWhenSkipLimitWasReached() async {
        var queue: [Any] = []
        for _ in 0..<(CommunitySavedViewModel.maxEmptyPageSkips + 1) {
            queue.append(CommunityModerationFixtures.savedPage([], nextCursor: "SKIP"))
        }
        queue.append(CommunityModerationFixtures.savedPage(["a"], nextCursor: nil))
        let apiClient = SequentialMockAPIClient(queue)
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .empty)
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded([CommunityModerationFixtures.savedFrame("a", state: .published)]))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testUnsaveRemovesTheItemAndEndsEmptyWhenLast() async {
        let apiClient = SequentialMockAPIClient([
            CommunityModerationFixtures.savedPage(["a"], nextCursor: nil),
            EmptyResponse()
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.unsave(postId: "a")

        XCTAssertEqual(viewModel.state, .empty)
        XCTAssertTrue(viewModel.unsavingIds.isEmpty)
        XCTAssertNil(viewModel.unsaveFailure)
        XCTAssertEqual(apiClient.endpoints.last?.path, "community/posts/a/save")
        XCTAssertEqual(apiClient.endpoints.last?.method, .delete)
    }

    func testUnsaveFailureKeepsTheItem() async {
        let apiClient = SequentialMockAPIClient([
            CommunityModerationFixtures.savedPage(["a", "b"], nextCursor: nil),
            APIError.server(code: .notFound, message: "gone", httpStatus: 404)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.unsave(postId: "a")

        XCTAssertEqual(viewModel.unsaveFailure, .notFound)
        XCTAssertEqual(viewModel.state, .loaded([
            CommunityModerationFixtures.savedFrame("a", state: .published),
            CommunityModerationFixtures.savedFrame("b", state: .published)
        ]))
    }
}
