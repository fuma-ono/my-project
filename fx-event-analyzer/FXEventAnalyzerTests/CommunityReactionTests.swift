import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I2 いいね・保存の追加の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

// MARK: - DTO のデコードと状態

final class CommunityReactionModelsTests: XCTestCase {
    func testLikeResponsesDecode() throws {
        let added = try CommunityCommentFixtures.decoder().decode(
            CommunityReactionLikeResponse.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.likeAdded)
        )
        XCTAssertEqual(added, CommunityReactionLikeResponse(liked: true, likeCount: 3))

        let removed = try CommunityCommentFixtures.decoder().decode(
            CommunityReactionLikeResponse.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.likeRemoved)
        )
        XCTAssertEqual(removed, CommunityReactionLikeResponse(liked: false, likeCount: 2))
    }

    func testSaveResponseDecodes() throws {
        let added = try CommunityCommentFixtures.decoder().decode(
            CommunityReactionSaveResponse.self, from: CommunityCommentFixtures.data(CommunityCommentFixtures.saveAdded)
        )
        XCTAssertEqual(added, CommunityReactionSaveResponse(saved: true, saveCount: 5))
    }

    func testUnknownFieldsAreIgnored() throws {
        let json = #"{ "liked": true, "like_count": 0, "future": [1, 2] }"#
        let response = try CommunityCommentFixtures.decoder().decode(
            CommunityReactionLikeResponse.self, from: CommunityCommentFixtures.data(json)
        )
        XCTAssertEqual(response, CommunityReactionLikeResponse(liked: true, likeCount: 0))
    }

    func testStateSettersTouchOnlyTheirOwnKindAndNeverGoBelowZero() {
        let state = CommunityReactionState(liked: true, likeCount: 1, saved: false, saveCount: 4)

        XCTAssertEqual(
            state.settingLike(false, count: -1),
            CommunityReactionState(liked: false, likeCount: 0, saved: false, saveCount: 4)
        )
        XCTAssertEqual(
            state.settingSave(true, count: 5),
            CommunityReactionState(liked: true, likeCount: 1, saved: true, saveCount: 5)
        )
        XCTAssertEqual(state.settingSave(false, count: -3).saveCount, 0)
    }
}

// MARK: - Service

final class CommunityReactionServiceTests: XCTestCase {
    func testLikeIsPutOnTheLikePath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityReactionLikeResponse(liked: true, likeCount: 3))

        let response = try await CommunityReactionService(apiClient: apiClient).like(postId: "p1")

        XCTAssertEqual(response, CommunityReactionLikeResponse(liked: true, likeCount: 3))
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/like")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }

    func testUnlikeIsDeleteOnTheLikePath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityReactionLikeResponse(liked: false, likeCount: 2))

        let response = try await CommunityReactionService(apiClient: apiClient).unlike(postId: "p1")

        XCTAssertEqual(response.liked, false)
        XCTAssertEqual(response.likeCount, 2)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/like")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testSaveIsPutOnTheSavePath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityReactionSaveResponse(saved: true, saveCount: 5))

        let response = try await CommunityReactionService(apiClient: apiClient).save(postId: "p1")

        XCTAssertEqual(response, CommunityReactionSaveResponse(saved: true, saveCount: 5))
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/save")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
    }

    func testUnsaveDelegatesToTheSavedServicePath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunityReactionService(apiClient: apiClient).unsave(postId: "p1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/save")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }
}

// MARK: - エラー分類(真理値表)

final class CommunityReactionFailureTests: XCTestCase {
    private func server(_ code: APIErrorCode, _ status: Int) -> APIError {
        .server(code: code, message: "m", httpStatus: status)
    }

    func testWithoutTheWrapper() {
        XCTAssertEqual(CommunityReactionFailure.from(server(.unauthorized, 401)), .loginRequired)
        XCTAssertEqual(CommunityReactionFailure.from(server(.forbidden, 403)), .forbidden)
        XCTAssertEqual(CommunityReactionFailure.from(server(.notFound, 404)), .notFound)
        XCTAssertEqual(CommunityReactionFailure.from(server(.validationError, 422)), .invalid)
        XCTAssertEqual(CommunityReactionFailure.from(server(.rateLimited, 429)), .rateLimited)
        XCTAssertEqual(CommunityReactionFailure.from(server(.internalError, 500)), .server)
        XCTAssertEqual(CommunityReactionFailure.from(server(.serviceUnavailable, 503)), .server)
        XCTAssertEqual(CommunityReactionFailure.from(server(.conflict, 409)), .server)
    }

    func testWithTheWrapperTheUnderlyingErrorIsClassified() {
        let cases: [(APIErrorCode, Int, String, CommunityReactionFailure)] = [
            (.notFound, 404, "SOMETHING", .notFound),
            (.forbidden, 403, "ACCOUNT_RESTRICTED", .forbidden),
            (.forbidden, 403, "NOT_INVITED", .forbidden),
            (.rateLimited, 429, "DAILY_LIMIT", .rateLimited),
            (.serviceUnavailable, 503, "WRITES_PAUSED", .server),
            (.unauthorized, 401, "SOMETHING", .loginRequired)
        ]
        for (code, status, reason, expected) in cases {
            let wrapped = CommunityCommentFixtures.wrapped(code, status: status, reason: reason)
            XCTAssertEqual(CommunityReactionFailure.from(wrapped), expected, "\(code) \(reason)")
        }
    }

    func testClientSideErrorsAndUnexpectedStatus() {
        XCTAssertEqual(CommunityReactionFailure.from(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.transport("offline")), .network)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.decoding("bad")), .server)
        XCTAssertEqual(CommunityReactionFailure.from(URLError(.timedOut)), .network)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(401)), .loginRequired)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(403)), .forbidden)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(404)), .notFound)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(422)), .invalid)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(429)), .rateLimited)
        XCTAssertEqual(CommunityReactionFailure.from(APIError.unexpectedStatus(502)), .server)
    }
}

// MARK: - ViewModel(楽観的更新・ロールバック・連打の防止)

@MainActor
final class CommunityReactionViewModelTests: XCTestCase {
    private let initial = CommunityReactionState(liked: false, likeCount: 2, saved: false, saveCount: 4)

    private func makeViewModel(_ apiClient: APIClient, initial: CommunityReactionState? = nil) -> CommunityReactionViewModel {
        CommunityReactionViewModel(
            service: CommunityReactionService(apiClient: apiClient), postId: "p1", initial: initial ?? self.initial
        )
    }

    func testInitialStateIsTheGivenOne() {
        let viewModel = makeViewModel(MockAPIClient())
        XCTAssertEqual(viewModel.state, initial)
        XCTAssertFalse(viewModel.isLikeInFlight)
        XCTAssertFalse(viewModel.isSaveInFlight)
        XCTAssertNil(viewModel.failure)
    }

    func testLikeSucceedsAndTakesTheServerCount() async {
        // サーバーの件数(10)が楽観的な値(3)と違うとき、サーバーの値で確定する(カウントの整合)。
        let client = SequentialMockAPIClient([CommunityReactionLikeResponse(liked: true, likeCount: 10)])
        let viewModel = makeViewModel(client)

        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: true, likeCount: 10, saved: false, saveCount: 4))
        XCTAssertEqual(client.endpoints[0].path, "community/posts/p1/like")
        XCTAssertEqual(client.endpoints[0].method, .put)
        XCTAssertFalse(viewModel.isLikeInFlight)
        XCTAssertNil(viewModel.failure)
    }

    func testUnlikeUsesDeleteAndTakesTheServerCount() async {
        let liked = CommunityReactionState(liked: true, likeCount: 3, saved: false, saveCount: 0)
        let client = SequentialMockAPIClient([CommunityReactionLikeResponse(liked: false, likeCount: 2)])
        let viewModel = makeViewModel(client, initial: liked)

        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: false, likeCount: 2, saved: false, saveCount: 0))
        XCTAssertEqual(client.endpoints[0].method, .delete)
    }

    func testLikeFailureRollsBackAndReportsTheFailure() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .notFound, message: "Post not found.", httpStatus: 404))
        let viewModel = makeViewModel(apiClient)

        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, initial)
        XCTAssertEqual(viewModel.failure, .notFound)
        XCTAssertFalse(viewModel.isLikeInFlight)
    }

    func testUnlikeFailureRollsBackToLiked() async {
        let liked = CommunityReactionState(liked: true, likeCount: 3, saved: true, saveCount: 1)
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient, initial: liked)

        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, liked)
        XCTAssertEqual(viewModel.failure, .network)
    }

    func testOptimisticUpdateIsVisibleWhileTheRequestIsInFlight() async {
        let apiClient = DelayedAPIClient(delay: .milliseconds(200))
        apiClient.result = .success(CommunityReactionLikeResponse(liked: true, likeCount: 3))
        let viewModel = makeViewModel(apiClient)

        let task = Task { await viewModel.toggleLike() }
        var spins = 0
        while !viewModel.isLikeInFlight && spins < 1000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(viewModel.isLikeInFlight)
        XCTAssertEqual(viewModel.state.liked, true)
        XCTAssertEqual(viewModel.state.likeCount, 3)

        await task.value
        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: true, likeCount: 3, saved: false, saveCount: 4))
    }

    func testRapidSecondTapOnTheSameKindIsIgnored() async {
        let apiClient = DelayedAPIClient(delay: .milliseconds(200))
        apiClient.result = .success(CommunityReactionLikeResponse(liked: true, likeCount: 3))
        let viewModel = makeViewModel(apiClient)

        let first = Task { await viewModel.toggleLike() }
        var spins = 0
        while !viewModel.isLikeInFlight && spins < 1000 {
            spins += 1
            await Task.yield()
        }
        await viewModel.toggleLike()
        await first.value

        XCTAssertEqual(apiClient.requestedPaths, ["community/posts/p1/like"])
        XCTAssertEqual(viewModel.state.liked, true)
        XCTAssertEqual(viewModel.state.likeCount, 3)
    }

    func testLikeAndSaveAreIndependentAndRollbackOnlyTouchesItsOwnKind() async {
        // いいねは成功・保存は失敗: 保存だけが元に戻り、いいねの結果は残る。
        let client = SequentialMockAPIClient([
            CommunityReactionLikeResponse(liked: true, likeCount: 3),
            APIError.server(code: .rateLimited, message: "slow", httpStatus: 429)
        ])
        let viewModel = makeViewModel(client)

        await viewModel.toggleLike()
        await viewModel.toggleSave()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: true, likeCount: 3, saved: false, saveCount: 4))
        XCTAssertEqual(viewModel.failure, .rateLimited)
    }

    func testSaveSucceedsAndTakesTheServerCount() async {
        let client = SequentialMockAPIClient([CommunityReactionSaveResponse(saved: true, saveCount: 9)])
        let viewModel = makeViewModel(client)

        await viewModel.toggleSave()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: false, likeCount: 2, saved: true, saveCount: 9))
        XCTAssertEqual(client.endpoints[0].path, "community/posts/p1/save")
        XCTAssertEqual(client.endpoints[0].method, .put)
    }

    func testUnsaveDecrementsOptimisticallyAndNeverGoesBelowZero() async {
        let saved = CommunityReactionState(liked: false, likeCount: 0, saved: true, saveCount: 0)
        let client = SequentialMockAPIClient([EmptyResponse()])
        let viewModel = makeViewModel(client, initial: saved)

        await viewModel.toggleSave()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: false, likeCount: 0, saved: false, saveCount: 0))
        XCTAssertEqual(client.endpoints[0].path, "community/posts/p1/save")
        XCTAssertEqual(client.endpoints[0].method, .delete)
    }

    func testUnsaveFailureRollsBack() async {
        let saved = CommunityReactionState(liked: false, likeCount: 2, saved: true, saveCount: 4)
        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityCommentFixtures.wrapped(.forbidden, status: 403, reason: "ACCOUNT_RESTRICTED"))
        let viewModel = makeViewModel(apiClient, initial: saved)

        await viewModel.toggleSave()

        XCTAssertEqual(viewModel.state, saved)
        XCTAssertEqual(viewModel.failure, .forbidden)
    }

    func testFailureIsClearedByTheNextAttemptAndByDismiss() async {
        let client = SequentialMockAPIClient([
            APIError.transport("offline"),
            CommunityReactionLikeResponse(liked: true, likeCount: 3)
        ])
        let viewModel = makeViewModel(client)

        await viewModel.toggleLike()
        XCTAssertEqual(viewModel.failure, .network)
        viewModel.dismissFailure()
        XCTAssertNil(viewModel.failure)

        await viewModel.toggleLike()
        XCTAssertNil(viewModel.failure)
        XCTAssertEqual(viewModel.state.liked, true)
    }

    func testRepeatedLikeThenUnlikeKeepsTheCountConsistent() async {
        let client = SequentialMockAPIClient([
            CommunityReactionLikeResponse(liked: true, likeCount: 3),
            CommunityReactionLikeResponse(liked: false, likeCount: 2)
        ])
        let viewModel = makeViewModel(client)

        await viewModel.toggleLike()
        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, initial)
        XCTAssertEqual(client.endpoints.map { $0.method }, [.put, .delete])
    }
}

// MARK: - 文言テーブル(【仮】)

final class CommunityReactionTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityReactionText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testEveryFailureHasAMessage() {
        let failures: [CommunityReactionFailure] = [
            .notConfigured, .loginRequired, .forbidden, .notFound, .invalid, .rateLimited, .network, .server
        ]
        for failure in failures {
            XCTAssertFalse(CommunityReactionText.message(for: failure).text.isEmpty)
        }
    }
}

// MARK: - 実クライアント(スタブ)経由

/// URLProtocol で応答を返し、`URLSessionAPIClient` → サービス → VM → 状態まで通す(他のテストの URLProtocol とは別の名前)。
private final class ReactionStubURLProtocol: URLProtocol {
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
final class CommunityReactionThroughRealClientTests: XCTestCase {
    private func makeClient() -> URLSessionAPIClient {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityReactionThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReactionStubURLProtocol.self]
        return URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
    }

    func testLikeThenSaveThroughRealClientTakeTheServerCounts() async {
        let likeBody = Data(CommunityCommentFixtures.likeAdded.utf8)
        let saveBody = Data(CommunityCommentFixtures.saveAdded.utf8)
        ReactionStubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            return path.hasSuffix("/like") ? (200, likeBody) : (200, saveBody)
        }
        let viewModel = CommunityReactionViewModel(
            service: CommunityReactionService(apiClient: makeClient()),
            postId: "p1",
            initial: CommunityReactionState(liked: false, likeCount: 0, saved: false, saveCount: 0)
        )

        await viewModel.toggleLike()
        await viewModel.toggleSave()

        XCTAssertEqual(viewModel.state, CommunityReactionState(liked: true, likeCount: 3, saved: true, saveCount: 5))
        XCTAssertNil(viewModel.failure)
    }

    func testLikeOnAMissingPostRollsBackThroughRealClient() async {
        let body = Data(CommunityCommentFixtures.errorNotFound.utf8)
        ReactionStubURLProtocol.handler = { _ in (404, body) }
        let initial = CommunityReactionState(liked: false, likeCount: 1, saved: false, saveCount: 0)
        let viewModel = CommunityReactionViewModel(
            service: CommunityReactionService(apiClient: makeClient()), postId: "p1", initial: initial
        )

        await viewModel.toggleLike()

        XCTAssertEqual(viewModel.state, initial)
        XCTAssertEqual(viewModel.failure, .notFound)
    }
}
