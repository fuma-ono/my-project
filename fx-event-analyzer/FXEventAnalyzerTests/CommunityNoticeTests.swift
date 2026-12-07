import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I3 お知らせ(GET /community/me/notices、PUT /community/me/notices/:id/read)の単体テスト。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。

// MARK: - DTO

final class CommunityNoticeModelsTests: XCTestCase {
    private func decodePage(_ json: String) throws -> CommunityNoticePage {
        try CommunityPollFixtures.decoder().decode(CommunityNoticePage.self, from: CommunityPollFixtures.data(json))
    }

    func testPageDecodesReadAndUnreadItemsWithOffsetPaging() throws {
        let page = try decodePage(CommunityPollFixtures.noticePageTwoWithMore)

        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.unreadCount, 1)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextOffset, 2)

        let read = page.items[0]
        XCTAssertEqual(read.id, "00000000-0000-4000-8000-000000000003")
        XCTAssertEqual(read.noticeKey.raw, "post_removed.spam")
        XCTAssertEqual(read.noticeKey.base, .postRemoved)
        XCTAssertEqual(read.noticeKey.reason, "spam")
        XCTAssertEqual(read.targetType, .post)
        XCTAssertEqual(read.targetId, "33333333-3333-4333-8333-333333333333")
        XCTAssertNotNil(read.readAt)
        XCTAssertFalse(read.isUnread)

        let unread = page.items[1]
        XCTAssertEqual(unread.noticeKey.base, .userWarned)
        XCTAssertNil(unread.noticeKey.reason)
        XCTAssertNil(unread.targetType)
        XCTAssertNil(unread.targetId)
        XCTAssertNil(unread.readAt)
        XCTAssertTrue(unread.isUnread)
        // 日付は小数秒なし・Z 付き。
        XCTAssertEqual(read.createdAt, Date(timeIntervalSince1970: 1_796_083_200 + 180))
        XCTAssertEqual(read.readAt, Date(timeIntervalSince1970: 1_796_083_200 + 3_600))
    }

    func testLastPageHasNoNextOffsetAndUnknownValuesAreTolerated() throws {
        let page = try decodePage(CommunityPollFixtures.noticePageLast)

        XCTAssertFalse(page.hasMore)
        XCTAssertNil(page.nextOffset)
        XCTAssertEqual(page.unreadCount, 2)
        let item = page.items[0]
        XCTAssertEqual(item.noticeKey.base, .unknown)
        XCTAssertEqual(item.noticeKey.raw, "brand_new_action.some_reason")
        XCTAssertEqual(item.noticeKey.reason, "some_reason")
        XCTAssertEqual(item.targetType, .unknown)
        XCTAssertNil(item.targetId)
    }

    func testEmptyPageDecodes() throws {
        let page = try decodePage(CommunityPollFixtures.noticePageEmpty)

        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.unreadCount, 0)
        XCTAssertFalse(page.hasMore)
        XCTAssertNil(page.nextOffset)
    }

    func testReadResponseDecodes() throws {
        let data = CommunityPollFixtures.data(CommunityPollFixtures.noticeReadResponse)
        let response = try CommunityPollFixtures.decoder().decode(CommunityNoticeReadResponse.self, from: data)

        XCTAssertEqual(response.id, "00000000-0000-4000-8000-000000000001")
        XCTAssertEqual(response.readAt, Date(timeIntervalSince1970: 1_796_083_200 + 2 * 86_400 + 10 * 3_600))
    }

    func testEveryBaseKeyIsParsedAndUnknownKeysFallBack() {
        let baseKeys = [
            "post_held", "post_hidden", "post_restored", "post_removed", "comment_hidden", "comment_removed",
            "user_warned", "user_suspended", "user_banned"
        ]
        for raw in baseKeys {
            XCTAssertEqual(CommunityNoticeKey(raw: raw).base.rawValue, raw)
            XCTAssertNil(CommunityNoticeKey(raw: raw).reason)
            // 理由つきでも基本のキーで引ける。
            XCTAssertEqual(CommunityNoticeKey(raw: raw + ".spam").base.rawValue, raw)
            XCTAssertEqual(CommunityNoticeKey(raw: raw + ".spam").reason, "spam")
        }
        XCTAssertEqual(CommunityNoticeBaseKey.allCases.count, baseKeys.count + 1)
        XCTAssertEqual(CommunityNoticeKey(raw: "something_new").base, .unknown)
        XCTAssertEqual(CommunityNoticeKey(raw: "").base, .unknown)
        XCTAssertNil(CommunityNoticeKey(raw: "").reason)
    }

    func testWithReadAtOnlyChangesReadAt() {
        let item = CommunityPollFixtures.notice("n1")
        let date = Date(timeIntervalSince1970: 1_764_100_000)
        let read = item.withReadAt(date)

        XCTAssertEqual(read.readAt, date)
        XCTAssertEqual(read.id, item.id)
        XCTAssertEqual(read.noticeKey, item.noticeKey)
        XCTAssertEqual(read.createdAt, item.createdAt)
    }

    func testMissingRequiredKeyFailsToDecode() {
        XCTAssertThrowsError(try decodePage("{ \"items\": [] }"))
    }
}

// MARK: - サービス

final class CommunityNoticeServiceTests: XCTestCase {
    func testFetchNoticesWithoutArgumentsSendsNoQuery() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.noticePage([], unread: 0, nextOffset: nil))

        _ = try await CommunityNoticeService(apiClient: apiClient).fetchNotices()

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/notices")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
    }

    func testFetchNoticesSendsOffsetLimitAndUnreadOnly() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.noticePage([], unread: 0, nextOffset: nil))

        _ = try await CommunityNoticeService(apiClient: apiClient).fetchNotices(offset: 20, limit: 50, unreadOnly: true)

        let items = apiClient.lastEndpoint?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "offset" })?.value, "20")
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "50")
        XCTAssertEqual(items.first(where: { $0.name == "unread_only" })?.value, "true")
    }

    func testMarkReadPutsToTheReadPath() async throws {
        let apiClient = MockAPIClient()
        let response = CommunityNoticeReadResponse(id: "n1", readAt: Date(timeIntervalSince1970: 1_764_100_000))
        apiClient.result = .success(response)

        let result = try await CommunityNoticeService(apiClient: apiClient).markRead(id: "n1")

        XCTAssertEqual(result, response)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/notices/n1/read")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }
}

// MARK: - 文言テーブル(【仮】)と失敗の分類

final class CommunityNoticeTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityNoticeText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testEveryBaseKeyHasADistinctGatedMessageAndUnknownIsGeneric() {
        let known = CommunityNoticeBaseKey.allCases.filter { $0 != .unknown }
        let messages = known.map { CommunityNoticeText.message(for: CommunityNoticeKey(raw: $0.rawValue)) }
        XCTAssertEqual(Set(messages.map { $0.text }).count, known.count)
        for message in messages {
            XCTAssertEqual(message.gate, .c14)
            XCTAssertNotEqual(message, CommunityNoticeText.generic)
        }
        XCTAssertEqual(CommunityNoticeText.message(for: CommunityNoticeKey(raw: "never_seen")), CommunityNoticeText.generic)
        // 理由つきでも基本のキーの文言(理由の文言は最終仕様の後)。
        XCTAssertEqual(
            CommunityNoticeText.message(for: CommunityNoticeKey(raw: "post_removed.spam")),
            CommunityNoticeText.postRemoved
        )
    }

    func testFailureMessageDelegatesToTheModerationTable() {
        XCTAssertEqual(
            CommunityNoticeText.message(for: .network), CommunityModerationText.message(for: .network)
        )
    }
}

/// お知らせの API(community/ の経路)が reason つきのラッパーを投げても、失敗の分類を誤らない(`CommunityModerationFailure` を使う)。
final class CommunityNoticeWrappedFailureTests: XCTestCase {
    func testWrappedErrorsAreClassified() {
        XCTAssertEqual(
            CommunityModerationFailure.from(CommunityPollFixtures.wrapped(.forbidden, 403, reason: "ACCOUNT_RESTRICTED")),
            .accountRestricted
        )
        XCTAssertEqual(
            CommunityModerationFailure.from(CommunityPollFixtures.wrapped(.notFound, 404, reason: "SOMETHING_NEW")),
            .notFound
        )
        XCTAssertEqual(
            CommunityModerationFailure.from(CommunityPollFixtures.wrapped(.validationError, 422, reason: "SOMETHING_NEW")),
            .invalid
        )
    }
}

// MARK: - ViewModel

@MainActor
final class CommunityNoticeViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityNoticeViewModel {
        CommunityNoticeViewModel(service: CommunityNoticeService(apiClient: apiClient))
    }

    private func offset(of endpoint: Endpoint?) -> String? {
        endpoint?.queryItems.first(where: { $0.name == "offset" })?.value
    }

    func testInitialStateIsLoading() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.state, .loading)
        XCTAssertEqual(viewModel.unreadCount, 0)
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadShowsTheNoticesAndTheUnreadCount() async {
        let page = CommunityPollFixtures.noticePage(["a", "b"], unread: 2, nextOffset: nil)
        let apiClient = MockAPIClient()
        apiClient.result = .success(page)
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(page.items))
        XCTAssertEqual(viewModel.unreadCount, 2)
        XCTAssertFalse(viewModel.hasMore)
    }

    func testLoadWithNothingIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.noticePage([], unread: 0, nextOffset: nil))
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

        apiClient.result = .success(CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded([CommunityPollFixtures.notice("a")]))
        XCTAssertEqual(viewModel.unreadCount, 1)
    }

    func testLoadMoreAppendsTheNextPageByOffset() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a", "b"], unread: 3, nextOffset: 2),
            CommunityPollFixtures.noticePage(["c"], unread: 3, nextOffset: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded(["a", "b", "c"].map { CommunityPollFixtures.notice($0) }))
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertNil(offset(of: apiClient.endpoints.first))
        XCTAssertEqual(offset(of: apiClient.endpoints.last), "2")
    }

    func testLoadMoreSkipsRowsThatAreAlreadyShown() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a", "b"], unread: 2, nextOffset: 2),
            CommunityPollFixtures.noticePage(["b", "c"], unread: 3, nextOffset: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(viewModel.state, .loaded(["a", "b", "c"].map { CommunityPollFixtures.notice($0) }))
        XCTAssertEqual(viewModel.unreadCount, 3)
    }

    func testLoadMoreFailureKeepsTheListAndCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: 1),
            APIError.transport("offline"),
            CommunityPollFixtures.noticePage(["b"], unread: 1, nextOffset: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()
        XCTAssertEqual(viewModel.state, .loaded([CommunityPollFixtures.notice("a")]))
        XCTAssertTrue(viewModel.loadMoreFailed)
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.loadMore()
        XCTAssertEqual(viewModel.state, .loaded(["a", "b"].map { CommunityPollFixtures.notice($0) }))
        XCTAssertFalse(viewModel.loadMoreFailed)
    }

    func testLoadMoreWithoutANextOffsetDoesNothing() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.loadMore()

        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }

    func testLoadMoreBeforeTheFirstLoadDoesNothing() async {
        let apiClient = MockAPIClient()
        let viewModel = makeViewModel(apiClient)

        await viewModel.loadMore()

        XCTAssertTrue(apiClient.requestedPaths.isEmpty)
        XCTAssertEqual(viewModel.state, .loading)
    }

    func testMarkReadUpdatesTheRowAndDecrementsTheUnreadCount() async {
        let readAt = Date(timeIntervalSince1970: 1_764_100_000)
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a", "b"], unread: 2, nextOffset: nil),
            CommunityNoticeReadResponse(id: "a", readAt: readAt)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.markRead(id: "a")

        XCTAssertEqual(
            viewModel.state,
            .loaded([CommunityPollFixtures.notice("a").withReadAt(readAt), CommunityPollFixtures.notice("b")])
        )
        XCTAssertEqual(viewModel.unreadCount, 1)
        XCTAssertTrue(viewModel.markingReadIds.isEmpty)
        XCTAssertNil(viewModel.markReadFailure)
        XCTAssertEqual(apiClient.endpoints.last?.path, "community/me/notices/a/read")
        XCTAssertEqual(apiClient.endpoints.last?.method, .put)
    }

    func testMarkReadOnAnAlreadyReadNoticeSendsNothing() async {
        let apiClient = MockAPIClient()
        let readPage = CommunityNoticePage(
            items: [CommunityPollFixtures.notice("a", read: true)], unreadCount: 0, hasMore: false, nextOffset: nil
        )
        apiClient.result = .success(readPage)
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.markRead(id: "a")

        XCTAssertEqual(apiClient.requestedPaths.count, 1)
        XCTAssertEqual(viewModel.unreadCount, 0)
    }

    func testMarkReadOnAnUnknownNoticeSendsNothing() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.markRead(id: "missing")

        XCTAssertEqual(apiClient.requestedPaths.count, 1)
        XCTAssertEqual(viewModel.unreadCount, 1)
    }

    func testMarkReadFailureKeepsTheRowUnreadAndCanBeRetried() async {
        let readAt = Date(timeIntervalSince1970: 1_764_100_000)
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil),
            CommunityPollFixtures.wrapped(.notFound, 404, reason: "SOMETHING_NEW"),
            CommunityNoticeReadResponse(id: "a", readAt: readAt)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.markRead(id: "a")
        XCTAssertEqual(viewModel.state, .loaded([CommunityPollFixtures.notice("a")]))
        XCTAssertEqual(viewModel.unreadCount, 1)
        XCTAssertEqual(viewModel.markReadFailure, .notFound)

        await viewModel.markRead(id: "a")
        XCTAssertEqual(viewModel.state, .loaded([CommunityPollFixtures.notice("a").withReadAt(readAt)]))
        XCTAssertEqual(viewModel.unreadCount, 0)
        XCTAssertNil(viewModel.markReadFailure)
    }

    func testReloadClearsAMarkReadFailure() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil),
            APIError.transport("offline"),
            CommunityPollFixtures.noticePage(["a"], unread: 1, nextOffset: nil)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        await viewModel.markRead(id: "a")
        XCTAssertEqual(viewModel.markReadFailure, .network)

        await viewModel.load()

        XCTAssertNil(viewModel.markReadFailure)
    }

    func testUnreadCountNeverGoesBelowZero() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPollFixtures.noticePage(["a"], unread: 0, nextOffset: nil),
            CommunityNoticeReadResponse(id: "a", readAt: Date(timeIntervalSince1970: 1_764_100_000))
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.markRead(id: "a")

        XCTAssertEqual(viewModel.unreadCount, 0)
    }
}

// MARK: - 実クライアント(スタブ)経由

private final class NoticeStubURLProtocol: URLProtocol {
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
final class CommunityNoticeThroughRealClientTests: XCTestCase {
    func testLoadAndMarkReadThroughTheRealClient() async {
        let pageBody = Data(CommunityPollFixtures.noticePageTwoWithMore.utf8)
        let readBody = Data(CommunityPollFixtures.noticeReadResponse.utf8)
        NoticeStubURLProtocol.handler = { request in
            if request.httpMethod == "PUT" { return (200, readBody) }
            return (200, pageBody)
        }
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityNoticeThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NoticeStubURLProtocol.self]
        let client = URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
        let viewModel = CommunityNoticeViewModel(service: CommunityNoticeService(apiClient: client))

        await viewModel.load()
        XCTAssertEqual(viewModel.unreadCount, 1)
        XCTAssertTrue(viewModel.hasMore)

        await viewModel.markRead(id: "00000000-0000-4000-8000-000000000001")

        XCTAssertEqual(viewModel.unreadCount, 0)
        guard case .loaded(let items) = viewModel.state else {
            XCTFail("expected loaded, got \(viewModel.state)")
            return
        }
        XCTAssertFalse(items[1].isUnread)
    }
}
