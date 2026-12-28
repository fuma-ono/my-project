import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I2 コメント(一覧・作成・削除)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

// MARK: - DTO のデコード

final class CommunityCommentModelsTests: XCTestCase {
    func testPageDecodesPublishedHeldAndFrame() throws {
        let data = CommunityCommentFixtures.data(CommunityCommentFixtures.pagePublishedHeldAndFrame)
        let page = try CommunityCommentFixtures.decoder().decode(CommunityCommentPage.self, from: data)

        XCTAssertEqual(page.items.count, 3)
        XCTAssertEqual(page.nextCursor, "CURSOR-2")

        let first = page.items[0]
        XCTAssertEqual(first.id, "c0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(first.postId, "bbbbbbbb-0000-4000-8000-000000000001")
        XCTAssertEqual(first.state, .published)
        XCTAssertTrue(first.state.showsBody)
        XCTAssertEqual(first.body, "参考になります。(サンプル)")
        XCTAssertEqual(first.author?.id, "aaaaaaaa-0000-4000-8000-000000000002")
        XCTAssertNil(first.author?.handle)
        XCTAssertEqual(first.author?.displayName, "ユーザー0002")
        XCTAssertEqual(first.isMine, false)
        XCTAssertFalse(first.isOwn)
        XCTAssertEqual(first.createdAt, CommunityCommentFixtures.sampleDate)

        let held = page.items[1]
        XCTAssertEqual(held.state, .held)
        XCTAssertTrue(held.state.showsBody)
        XCTAssertEqual(held.author?.handle, "taro")
        XCTAssertTrue(held.isOwn)

        let frame = page.items[2]
        XCTAssertEqual(frame.state, .moderated)
        XCTAssertFalse(frame.state.showsBody)
        XCTAssertNil(frame.postId)
        XCTAssertNil(frame.body)
        XCTAssertNil(frame.author)
        XCTAssertNil(frame.isMine)
        XCTAssertFalse(frame.isOwn)
    }

    func testUnknownFieldsNullAuthorAndUnknownStateDoNotFailTheDecode() throws {
        let data = CommunityCommentFixtures.data(CommunityCommentFixtures.pageUnknownFieldsNullsAndUnknownState)
        let page = try CommunityCommentFixtures.decoder().decode(CommunityCommentPage.self, from: data)

        XCTAssertEqual(page.items.count, 2)
        XCTAssertNil(page.items[0].author)
        XCTAssertEqual(page.items[0].body, "作者が null のコメント")
        XCTAssertEqual(page.items[1].state, .unknown)
        XCTAssertFalse(page.items[1].state.showsBody)
        XCTAssertNil(page.nextCursor)
    }

    func testEmptyItemsDecodeWithAndWithoutCursor() throws {
        let withCursor = try CommunityCommentFixtures.decoder().decode(
            CommunityCommentPage.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.pageEmptyWithCursor)
        )
        XCTAssertEqual(withCursor.items.count, 0)
        XCTAssertEqual(withCursor.nextCursor, "CURSOR-SKIP")

        let last = try CommunityCommentFixtures.decoder().decode(
            CommunityCommentPage.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.pageEmptyLast)
        )
        XCTAssertEqual(last.items.count, 0)
        XCTAssertNil(last.nextCursor)
    }

    func testCreatedPublishedAndHeldDecodeAsAnItem() throws {
        let published = try CommunityCommentFixtures.decoder().decode(
            CommunityCommentItem.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.created201)
        )
        XCTAssertEqual(published.state, .published)
        XCTAssertTrue(published.isOwn)

        let held = try CommunityCommentFixtures.decoder().decode(
            CommunityCommentItem.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.created202Held)
        )
        XCTAssertEqual(held.state, .held)
        XCTAssertEqual(held.body, "確認中になるコメント")
    }

    func testDateWithFractionalSecondsIsAlsoRead() throws {
        let json = """
        { "id": "c1", "state": "MODERATED", "created_at": "2026-12-02T01:02:03.500000+00:00" }
        """
        let item = try CommunityCommentFixtures.decoder().decode(
            CommunityCommentItem.self, from: CommunityCommentFixtures.data(json)
        )
        XCTAssertEqual(item.createdAt.timeIntervalSince1970, 1_796_173_323.5, accuracy: 0.001)
    }

    func testEveryStateRawValueIsDecoded() {
        let pairs: [(String, CommunityCommentItemState)] = [
            ("PUBLISHED", .published), ("HELD", .held), ("MODERATED", .moderated),
            ("UNDER_REVIEW", .underReview), ("DELETED_BY_AUTHOR", .deletedByAuthor)
        ]
        for (raw, expected) in pairs {
            XCTAssertEqual(CommunityCommentItemState(rawValue: raw), expected)
        }
        XCTAssertFalse(CommunityCommentItemState.underReview.showsBody)
        XCTAssertFalse(CommunityCommentItemState.deletedByAuthor.showsBody)
    }

    func testCreateRequestEncodesOnlyTheBodyKey() throws {
        let data = try JSONEncoder().encode(CommunityCommentCreateRequest(body: "こんにちは"))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?.count, 1)
        XCTAssertEqual(object?["body"] as? String, "こんにちは")
    }
}

// MARK: - 入力の検証(backend の communityText(200) と同じ規則)

final class CommunityCommentValidationTests: XCTestCase {
    func testTrimmedTextIsValid() {
        XCTAssertEqual(CommunityCommentValidation.validate("  こんにちは \n"), .valid("こんにちは"))
    }

    func testEmptyAndWhitespaceOnlyAreEmpty() {
        XCTAssertEqual(CommunityCommentValidation.validate(""), .empty)
        XCTAssertEqual(CommunityCommentValidation.validate("  \n\t "), .empty)
    }

    func testExactlyTheLimitIsValidAndOneOverIsTooLong() {
        XCTAssertEqual(CommunityCommentValidation.maxLength, 200)
        let atLimit = String(repeating: "あ", count: 200)
        XCTAssertEqual(CommunityCommentValidation.validate(atLimit), .valid(atLimit))
        XCTAssertEqual(
            CommunityCommentValidation.validate(String(repeating: "あ", count: 201)), .tooLong(count: 201)
        )
    }

    func testLengthIsCountedInCodePointsNotUTF16Units() {
        // 絵文字 1 つ = 1 コードポイント(UTF-16 では 2 単位)。200 個ちょうどは有効。
        let emoji = String(repeating: "😀", count: 200)
        XCTAssertEqual(CommunityCommentValidation.count(of: emoji), 200)
        XCTAssertTrue(CommunityCommentValidation.validate(emoji).isValid)
        XCTAssertFalse(CommunityCommentValidation.validate(emoji + "😀").isValid)
    }

    func testTrimIsAppliedBeforeCounting() {
        let text = "  " + String(repeating: "a", count: 200) + "  "
        XCTAssertTrue(CommunityCommentValidation.validate(text).isValid)
    }
}

// MARK: - Service

final class CommunityCommentServiceTests: XCTestCase {
    func testFetchCommentsWithoutCursorSendsNoQuery() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentPage(items: [], nextCursor: nil))

        _ = try await CommunityCommentService(apiClient: apiClient).fetchComments(postId: "p1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/comments")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }

    func testFetchCommentsSendsCursorAndLimit() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentPage(items: [], nextCursor: nil))

        _ = try await CommunityCommentService(apiClient: apiClient).fetchComments(postId: "p1", cursor: "CURSOR-2", limit: 20)

        let items = apiClient.lastEndpoint?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "cursor" })?.value, "CURSOR-2")
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "20")
    }

    func testCreatePostsTheBodyToTheCommentsPath() async throws {
        let apiClient = MockAPIClient()
        let created = CommunityCommentFixtures.comment("c9", isMine: true)
        apiClient.result = .success(created)

        let result = try await CommunityCommentService(apiClient: apiClient).create(postId: "p1", body: "こんにちは")

        XCTAssertEqual(result, created)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/comments")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .post)
        let body = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(object?["body"] as? String, "こんにちは")
        XCTAssertEqual(object?.count, 1)
    }

    func testDeleteUsesTheCommentsPathWithDelete() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunityCommentService(apiClient: apiClient).delete(commentId: "c1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/comments/c1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testServiceRethrowsTheClientError() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .notFound, message: "m", httpStatus: 404))
        do {
            _ = try await CommunityCommentService(apiClient: apiClient).fetchComments(postId: "p1")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, APIError.server(code: .notFound, message: "m", httpStatus: 404))
        }
    }
}

// MARK: - エラー分類(真理値表)

final class CommunityCommentFailureTests: XCTestCase {
    private func server(_ code: APIErrorCode, _ status: Int) -> APIError {
        .server(code: code, message: "m", httpStatus: status)
    }

    func testReasonThroughTheWrapper() {
        let cases: [(APIErrorCode, Int, String, CommunityCommentFailure)] = [
            (.forbidden, 403, "TERMS_NOT_ACCEPTED", .termsNotAccepted),
            (.forbidden, 403, "ACCOUNT_RESTRICTED", .accountRestricted),
            (.forbidden, 403, "NOT_INVITED", .notInvited),
            (.serviceUnavailable, 503, "WRITES_PAUSED", .writesPaused),
            (.serviceUnavailable, 503, "WRITE_MODE_UNAVAILABLE", .writeModeUnavailable),
            (.rateLimited, 429, "COOLDOWN", .cooldown),
            (.rateLimited, 429, "DAILY_LIMIT", .dailyLimit),
            (.rateLimited, 429, "MINUTE_LIMIT", .minuteLimit),
            (.validationError, 422, "FILTER_CONTACT", .filterRejected),
            (.validationError, 422, "FILTER_URL", .filterRejected),
            (.validationError, 422, "FILTER_DUPLICATE", .filterRejected),
            (.validationError, 422, "FILTER_NG_WORD", .filterRejected),
            (.validationError, 422, "FILTER_REJECTED", .filterRejected),
            (.serviceUnavailable, 503, "FILTER_UNAVAILABLE", .filterUnavailable),
            (.validationError, 422, "INVALID_PARENT_COMMENT", .invalidParent),
            (.validationError, 422, "PARENT_IS_REPLY", .parentIsReply),
            (.validationError, 422, "SORT_DISABLED", .sortDisabled),
            (.forbidden, 403, "COMMENT_LIKES_DISABLED", .commentLikesDisabled)
        ]
        for (code, status, reason, expected) in cases {
            let wrapped = CommunityCommentFixtures.wrapped(code, status: status, reason: reason)
            XCTAssertEqual(CommunityCommentFailure.from(wrapped), expected, reason)
        }
    }

    func testUnknownReasonFallsBackToCodeAndStatus() {
        let cases: [(APIErrorCode, Int, CommunityCommentFailure)] = [
            (.rateLimited, 429, .rateLimited),
            (.forbidden, 403, .forbidden),
            (.validationError, 422, .invalid),
            (.notFound, 404, .notFound),
            (.conflict, 409, .conflict),
            (.unauthorized, 401, .loginRequired),
            (.serviceUnavailable, 503, .server)
        ]
        for (code, status, expected) in cases {
            let wrapped = CommunityCommentFixtures.wrapped(code, status: status, reason: "SOMETHING_NEW")
            XCTAssertEqual(CommunityCommentFailure.from(wrapped), expected, "\(code)")
        }
    }

    func testWithoutTheWrapperClassifiesByCodeAndStatus() {
        XCTAssertEqual(CommunityCommentFailure.from(server(.unauthorized, 401)), .loginRequired)
        XCTAssertEqual(CommunityCommentFailure.from(server(.forbidden, 403)), .forbidden)
        XCTAssertEqual(CommunityCommentFailure.from(server(.notFound, 404)), .notFound)
        XCTAssertEqual(CommunityCommentFailure.from(server(.conflict, 409)), .conflict)
        XCTAssertEqual(CommunityCommentFailure.from(server(.validationError, 422)), .invalid)
        XCTAssertEqual(CommunityCommentFailure.from(server(.rateLimited, 429)), .rateLimited)
        XCTAssertEqual(CommunityCommentFailure.from(server(.internalError, 500)), .server)
        XCTAssertEqual(CommunityCommentFailure.from(server(.serviceUnavailable, 503)), .server)
    }

    func testReasonArgumentIsUsedWhenTheErrorIsNotWrapped() {
        XCTAssertEqual(
            CommunityCommentFailure.from(server(.rateLimited, 429), reason: "COOLDOWN"), .cooldown
        )
        XCTAssertEqual(
            CommunityCommentFailure.from(APIError.unexpectedStatus(403), reason: "NOT_INVITED"), .notInvited
        )
    }

    func testClientSideErrors() {
        XCTAssertEqual(CommunityCommentFailure.from(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.transport("offline")), .network)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.decoding("bad")), .server)
        XCTAssertEqual(CommunityCommentFailure.from(URLError(.notConnectedToInternet)), .network)
    }

    func testUnexpectedStatus() {
        XCTAssertEqual(CommunityCommentFailure.from(APIError.unexpectedStatus(401)), .loginRequired)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.unexpectedStatus(403)), .forbidden)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.unexpectedStatus(404)), .notFound)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.unexpectedStatus(429)), .rateLimited)
        XCTAssertEqual(CommunityCommentFailure.from(APIError.unexpectedStatus(502)), .server)
    }

    func testFailureForReasonStrings() {
        XCTAssertNil(CommunityCommentFailure.failure(forReason: nil))
        XCTAssertNil(CommunityCommentFailure.failure(forReason: "SOMETHING_NEW"))
        XCTAssertNil(CommunityCommentFailure.failure(forReason: "ALREADY_REPORTED"))
        XCTAssertEqual(CommunityCommentFailure.failure(forReason: "COOLDOWN"), .cooldown)
        XCTAssertEqual(CommunityCommentFailure.failure(forReason: "FILTER_X"), .filterRejected)
        XCTAssertEqual(CommunityCommentFailure.failure(forReason: "FILTER_UNAVAILABLE"), .filterUnavailable)
    }
}

// MARK: - 一覧の ViewModel

@MainActor
final class CommunityCommentListViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityCommentListViewModel {
        CommunityCommentListViewModel(service: CommunityCommentService(apiClient: apiClient), postId: "p1")
    }

    private func cursor(of endpoint: Endpoint) -> String? {
        endpoint.queryItems.first(where: { $0.name == "cursor" })?.value
    }

    func testInitialStateIsLoading() {
        XCTAssertEqual(makeViewModel(MockAPIClient()).state, .loading)
    }

    func testLoadShowsTheItems() async {
        let page = CommunityCommentFixtures.page(["a", "b"], nextCursor: nil)
        let apiClient = MockAPIClient()
        apiClient.result = .success(page)
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(page.items))
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/comments")
    }

    func testLoadWithNoCommentsIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentFixtures.page([], nextCursor: nil))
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

        apiClient.result = .success(CommunityCommentFixtures.page(["a"], nextCursor: nil))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a")]))
    }

    func testLoadFailureViaWrapperIsClassified() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityCommentFixtures.wrapped(.notFound, status: 404, reason: "POST_GONE"))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .error(.notFound))
    }

    func testLoadSkipsEmptyPagesThatStillHaveACursor() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page([], nextCursor: "C1"),
            CommunityCommentFixtures.page([], nextCursor: "C2"),
            CommunityCommentFixtures.page(["a"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(client)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a")]))
        XCTAssertEqual(client.endpoints.count, 3)
        XCTAssertNil(cursor(of: client.endpoints[0]))
        XCTAssertEqual(cursor(of: client.endpoints[1]), "C1")
        XCTAssertEqual(cursor(of: client.endpoints[2]), "C2")
    }

    func testAutoSkipStopsAtTheLimitAndTheCursorCanBeContinued() async {
        var queue: [Any] = []
        for index in 0...CommunityCommentListViewModel.maxEmptyPageSkips {
            queue.append(CommunityCommentFixtures.page([], nextCursor: "C\(index)"))
        }
        queue.append(CommunityCommentFixtures.page(["z"], nextCursor: nil))
        let client = SequentialMockAPIClient(queue)
        let viewModel = makeViewModel(client)

        await viewModel.load()

        // 最初の 1 回 + 読み飛ばし 5 回 = 6 回で止まり、空のまま続きがある。
        XCTAssertEqual(client.endpoints.count, 1 + CommunityCommentListViewModel.maxEmptyPageSkips)
        XCTAssertEqual(viewModel.state, .empty)
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("z")]))
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadMoreAppendsTheNextPage() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page(["a"], nextCursor: "C1"),
            CommunityCommentFixtures.page(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(client)
        await viewModel.load()
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a"), CommunityCommentFixtures.comment("b")]))
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertEqual(cursor(of: client.endpoints[1]), "C1")
        XCTAssertFalse(viewModel.isLoadingMore)
    }

    func testLoadMoreWithoutACursorDoesNothing() async {
        let client = SequentialMockAPIClient([CommunityCommentFixtures.page(["a"], nextCursor: nil)])
        let viewModel = makeViewModel(client)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(client.endpoints.count, 1)
    }

    func testLoadMoreFailureKeepsTheListAndCanBeRetried() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page(["a"], nextCursor: "C1"),
            APIError.transport("offline"),
            CommunityCommentFixtures.page(["b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(client)
        await viewModel.load()

        await viewModel.loadMore()
        XCTAssertTrue(viewModel.loadMoreFailed)
        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a")]))
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()
        XCTAssertFalse(viewModel.loadMoreFailed)
        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a"), CommunityCommentFixtures.comment("b")]))
    }

    func testLoadMoreDropsCommentsAlreadyInTheList() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page(["a"], nextCursor: "C1"),
            CommunityCommentFixtures.page(["a", "b"], nextCursor: nil)
        ])
        let viewModel = makeViewModel(client)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a"), CommunityCommentFixtures.comment("b")]))
    }

    func testAppendCreatedAddsToTheTopOfTheLatestSortAndIgnoresDuplicates() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentFixtures.page(["a"], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        let mine = CommunityCommentFixtures.comment("m", isMine: true)

        viewModel.appendCreated(mine)
        viewModel.appendCreated(mine)

        // 既定の並びは「最新」(sort=latest)。自分のコメントは先頭に出る。
        XCTAssertEqual(viewModel.state, .loaded([mine, CommunityCommentFixtures.comment("a")]))
    }

    func testAppendCreatedTurnsEmptyIntoLoadedButIsIgnoredWhileLoading() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentFixtures.page([], nextCursor: nil))
        let viewModel = makeViewModel(apiClient)
        let mine = CommunityCommentFixtures.comment("m", isMine: true)

        viewModel.appendCreated(mine)
        XCTAssertEqual(viewModel.state, .loading)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .empty)
        viewModel.appendCreated(mine)
        XCTAssertEqual(viewModel.state, .loaded([mine]))
    }

    func testDeleteRemovesTheCommentAndBecomesEmptyWhenNoneLeft() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page(["a", "b"], nextCursor: nil),
            EmptyResponse(),
            EmptyResponse()
        ])
        let viewModel = makeViewModel(client)
        await viewModel.load()

        await viewModel.delete(commentId: "a")
        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("b")]))
        XCTAssertEqual(client.endpoints[1].path, "community/comments/a")
        XCTAssertEqual(client.endpoints[1].method, .delete)
        XCTAssertTrue(viewModel.deletingIds.isEmpty)
        XCTAssertNil(viewModel.deleteFailure)

        await viewModel.delete(commentId: "b")
        XCTAssertEqual(viewModel.state, .empty)
    }

    func testDeleteFailureKeepsTheCommentAndReportsTheFailure() async {
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.page(["a"], nextCursor: nil),
            CommunityCommentFixtures.wrapped(.serviceUnavailable, status: 503, reason: "WRITES_PAUSED")
        ])
        let viewModel = makeViewModel(client)
        await viewModel.load()

        await viewModel.delete(commentId: "a")

        XCTAssertEqual(viewModel.state, .loaded([CommunityCommentFixtures.comment("a")]))
        XCTAssertEqual(viewModel.deleteFailure, .writesPaused)
        XCTAssertTrue(viewModel.deletingIds.isEmpty)
    }

    func testDeleteIsIgnoredWhileTheSameCommentIsBeingDeleted() async {
        let apiClient = DelayedAPIClient(delay: .milliseconds(200))
        apiClient.result = .success(EmptyResponse())
        let viewModel = makeViewModel(apiClient)

        let first = Task { await viewModel.delete(commentId: "a") }
        var spins = 0
        while viewModel.deletingIds.isEmpty && spins < 1000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(viewModel.deletingIds.contains("a"))

        await viewModel.delete(commentId: "a")
        await first.value

        XCTAssertEqual(apiClient.requestedPaths, ["community/comments/a"])
        XCTAssertTrue(viewModel.deletingIds.isEmpty)
    }
}

// MARK: - 作成の ViewModel

@MainActor
final class CommunityCommentComposerViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityCommentComposerViewModel {
        CommunityCommentComposerViewModel(service: CommunityCommentService(apiClient: apiClient), postId: "p1")
    }

    private func decoded(_ json: String) throws -> CommunityCommentItem {
        try CommunityCommentFixtures.decoder().decode(CommunityCommentItem.self, from: CommunityCommentFixtures.data(json))
    }

    func testInitialStateCannotSubmitAnEmptyDraft() {
        let viewModel = makeViewModel(MockAPIClient())
        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertEqual(viewModel.validation, .empty)
        XCTAssertFalse(viewModel.canSubmit)
    }

    func testSubmitWithAnInvalidDraftSendsNothing() async {
        let apiClient = MockAPIClient()
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "   "

        let result = await viewModel.submit()

        XCTAssertNil(result)
        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertTrue(apiClient.requestedPaths.isEmpty)

        viewModel.draft = String(repeating: "あ", count: 201)
        XCTAssertEqual(viewModel.validation, .tooLong(count: 201))
        XCTAssertFalse(viewModel.canSubmit)
        _ = await viewModel.submit()
        XCTAssertTrue(apiClient.requestedPaths.isEmpty)
    }

    func testSubmitSendsTheTrimmedBodyAndClearsTheDraft() async throws {
        let created = try decoded(CommunityCommentFixtures.created201)
        let apiClient = MockAPIClient()
        apiClient.result = .success(created)
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "  はじめてのコメント \n"

        let result = await viewModel.submit()

        XCTAssertEqual(result, created)
        XCTAssertEqual(viewModel.state, .submitted(created))
        XCTAssertEqual(viewModel.draft, "")
        let body = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(object?["body"] as? String, "はじめてのコメント")
    }

    func testHeldCommentIsReportedAsHeld() async throws {
        let created = try decoded(CommunityCommentFixtures.created202Held)
        let apiClient = MockAPIClient()
        apiClient.result = .success(created)
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "確認中になるコメント"

        let result = await viewModel.submit()

        XCTAssertEqual(result, created)
        XCTAssertEqual(viewModel.state, .held(created))
        XCTAssertEqual(viewModel.draft, "")
    }

    func testEveryRejectionReasonBecomesAFailedStateAndKeepsTheDraft() async {
        let cases: [(APIErrorCode, Int, String, CommunityCommentFailure)] = [
            (.rateLimited, 429, "COOLDOWN", .cooldown),
            (.rateLimited, 429, "DAILY_LIMIT", .dailyLimit),
            (.rateLimited, 429, "MINUTE_LIMIT", .minuteLimit),
            (.validationError, 422, "FILTER_URL", .filterRejected),
            (.validationError, 422, "FILTER_CONTACT", .filterRejected),
            (.validationError, 422, "FILTER_DUPLICATE", .filterRejected),
            (.serviceUnavailable, 503, "FILTER_UNAVAILABLE", .filterUnavailable),
            (.forbidden, 403, "TERMS_NOT_ACCEPTED", .termsNotAccepted),
            (.forbidden, 403, "ACCOUNT_RESTRICTED", .accountRestricted),
            (.forbidden, 403, "NOT_INVITED", .notInvited),
            (.serviceUnavailable, 503, "WRITES_PAUSED", .writesPaused),
            (.serviceUnavailable, 503, "WRITE_MODE_UNAVAILABLE", .writeModeUnavailable)
        ]
        for (code, status, reason, expected) in cases {
            let apiClient = MockAPIClient()
            apiClient.result = .failure(CommunityCommentFixtures.wrapped(code, status: status, reason: reason))
            let viewModel = makeViewModel(apiClient)
            viewModel.draft = "コメント"

            let result = await viewModel.submit()

            XCTAssertNil(result, reason)
            XCTAssertEqual(viewModel.state, .failed(expected), reason)
            XCTAssertEqual(viewModel.draft, "コメント", reason)
            XCTAssertTrue(viewModel.canSubmit, reason)
        }
    }

    func testNotFoundAndNetworkFailures() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .notFound, message: "Post not found.", httpStatus: 404))
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "コメント"

        _ = await viewModel.submit()
        XCTAssertEqual(viewModel.state, .failed(.notFound))

        apiClient.result = .failure(APIError.transport("offline"))
        _ = await viewModel.submit()
        XCTAssertEqual(viewModel.state, .failed(.network))
    }

    func testAfterAFailureTheSameDraftCanBeSentAgain() async throws {
        let created = try decoded(CommunityCommentFixtures.created201)
        let client = SequentialMockAPIClient([
            CommunityCommentFixtures.wrapped(.rateLimited, status: 429, reason: "COOLDOWN"),
            created
        ])
        let viewModel = makeViewModel(client)
        viewModel.draft = "コメント"

        _ = await viewModel.submit()
        XCTAssertEqual(viewModel.state, .failed(.cooldown))

        let result = await viewModel.submit()
        XCTAssertEqual(result, created)
        XCTAssertEqual(viewModel.state, .submitted(created))
        XCTAssertEqual(client.endpoints.count, 2)
    }

    func testDismissResultReturnsToIdleAndKeepsTheDraft() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "コメント"
        _ = await viewModel.submit()

        viewModel.dismissResult()

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertEqual(viewModel.draft, "コメント")
    }

    func testSecondSubmitWhileSendingIsIgnored() async throws {
        let created = try decoded(CommunityCommentFixtures.created201)
        let apiClient = DelayedAPIClient(delay: .milliseconds(200))
        apiClient.result = .success(created)
        let viewModel = makeViewModel(apiClient)
        viewModel.draft = "コメント"

        let first = Task { await viewModel.submit() }
        var spins = 0
        while !viewModel.isSubmitting && spins < 1000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(viewModel.isSubmitting)
        XCTAssertFalse(viewModel.canSubmit)

        let second = await viewModel.submit()
        _ = await first.value

        XCTAssertNil(second)
        XCTAssertEqual(apiClient.requestedPaths, ["community/posts/p1/comments"])
        XCTAssertEqual(viewModel.state, .submitted(created))
    }
}

// MARK: - 文言テーブル(【仮】)

final class CommunityCommentTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityCommentText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testEveryFailureHasAMessage() {
        let failures: [CommunityCommentFailure] = [
            .notConfigured, .loginRequired, .accountRestricted, .notInvited, .termsNotAccepted, .forbidden,
            .writesPaused, .writeModeUnavailable, .notFound, .cooldown, .dailyLimit, .minuteLimit, .rateLimited,
            .filterRejected, .filterUnavailable, .invalid, .invalidParent, .parentIsReply, .sortDisabled, .commentLikesDisabled,
            .conflict, .network, .server
        ]
        for failure in failures {
            XCTAssertFalse(CommunityCommentText.message(for: failure).text.isEmpty)
        }
    }

    func testRateLimitMessagesAreDistinguishedAndFilterDoesNotRevealTheReason() {
        XCTAssertNotEqual(
            CommunityCommentText.message(for: .cooldown), CommunityCommentText.message(for: .dailyLimit)
        )
        XCTAssertEqual(
            CommunityCommentText.message(for: .minuteLimit), CommunityCommentText.message(for: .rateLimited)
        )
        for word in ["URL", "連絡先", "NG", "禁止語"] {
            XCTAssertFalse(CommunityCommentText.errorMessageFilterRejected.text.contains(word))
        }
    }

    func testValidationMessages() {
        XCTAssertNil(CommunityCommentText.message(for: .valid("a")))
        XCTAssertEqual(CommunityCommentText.message(for: .empty), CommunityCommentText.validationEmpty)
        XCTAssertEqual(CommunityCommentText.message(for: .tooLong(count: 201)), CommunityCommentText.validationTooLong)
    }

    func testGatedTextsKeepTheirGate() {
        XCTAssertEqual(CommunityCommentText.heldNotice.gate, .c14)
        XCTAssertEqual(CommunityCommentText.submittedHeld.gate, .c13)
        XCTAssertEqual(CommunityCommentText.errorMessageTermsNotAccepted.gate, .a5)
        XCTAssertEqual(CommunityCommentText.send.gate, .ungated)
    }
}

// MARK: - 実クライアント(スタブ)経由

/// URLProtocol で応答を返し、`URLSessionAPIClient` → サービス → VM → 状態まで通す(他のテストの URLProtocol とは別の名前)。
private final class CommentStubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.handler?(request) ?? (200, Data("{}".utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class CommunityCommentThroughRealClientTests: XCTestCase {
    private func makeClient() -> URLSessionAPIClient {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityCommentThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommentStubURLProtocol.self]
        return URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
    }

    func testCooldownRejectionThroughRealClient() async {
        let body = Data(CommunityCommentFixtures.errorCooldown.utf8)
        CommentStubURLProtocol.handler = { _ in (429, body) }
        let viewModel = CommunityCommentComposerViewModel(
            service: CommunityCommentService(apiClient: makeClient()), postId: "p1"
        )
        viewModel.draft = "続けて送るコメント"

        let result = await viewModel.submit()

        XCTAssertNil(result)
        XCTAssertEqual(viewModel.state, .failed(.cooldown))
        XCTAssertEqual(viewModel.draft, "続けて送るコメント")
    }

    func testHeldCreateAndListThroughRealClient() async {
        let heldBody = Data(CommunityCommentFixtures.created202Held.utf8)
        let listBody = Data(CommunityCommentFixtures.pagePublishedHeldAndFrame.utf8)
        CommentStubURLProtocol.handler = { request in
            request.httpMethod == "POST" ? (202, heldBody) : (200, listBody)
        }
        let service = CommunityCommentService(apiClient: makeClient())
        let composer = CommunityCommentComposerViewModel(service: service, postId: "p1")
        let list = CommunityCommentListViewModel(service: service, postId: "p1")
        composer.draft = "確認中になるコメント"

        await list.load()
        let created = await composer.submit()

        XCTAssertEqual(created?.state, .held)
        if case .held(let item) = composer.state {
            XCTAssertEqual(item.id, "c0000000-0000-4000-8000-000000000022")
        } else {
            XCTFail("expected .held, got \(composer.state)")
        }
        if case .loaded(let items) = list.state {
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items[1].state, .held)
        } else {
            XCTFail("expected .loaded, got \(list.state)")
        }
        XCTAssertTrue(list.hasMore)
    }
}
