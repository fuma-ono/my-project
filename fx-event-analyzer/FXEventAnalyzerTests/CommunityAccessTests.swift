import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I3 アクセス判定(GET /community/me/access)の単体テスト。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。

// MARK: - DTO

final class CommunityAccessModelsTests: XCTestCase {
    private func decode(_ json: String) throws -> CommunityAccessResponse {
        try CommunityPollFixtures.decoder().decode(CommunityAccessResponse.self, from: CommunityPollFixtures.data(json))
    }

    func testOpenModeAllowsEverything() throws {
        let access = try decode(CommunityPollFixtures.accessOpenAllowed)

        XCTAssertEqual(access.mode, .open)
        XCTAssertTrue(access.canPost)
        XCTAssertTrue(access.canComment)
        XCTAssertNil(access.reason)
        XCTAssertEqual(access.writeMode, .open)
    }

    func testNotInvitedInInviteOnlyMode() throws {
        let access = try decode(CommunityPollFixtures.accessNotInvited)

        XCTAssertEqual(access.mode, .inviteOnly)
        XCTAssertFalse(access.canPost)
        XCTAssertFalse(access.canComment)
        XCTAssertEqual(access.reason, .notInvited)
    }

    func testPausedPostsStopsPostingButNotCommenting() throws {
        let access = try decode(CommunityPollFixtures.accessWritesPausedPostsOnly)

        XCTAssertFalse(access.canPost)
        XCTAssertTrue(access.canComment)
        XCTAssertEqual(access.reason, .writesPaused)
        XCTAssertEqual(access.writeMode, .pausedPosts)
    }

    func testWriteModeUnavailableHasANullWriteMode() throws {
        let access = try decode(CommunityPollFixtures.accessWriteModeUnavailable)

        XCTAssertEqual(access.reason, .writeModeUnavailable)
        XCTAssertNil(access.writeMode)
        XCTAssertFalse(access.canPost)
        XCTAssertFalse(access.canComment)
    }

    func testAccountReasonsDecode() throws {
        XCTAssertEqual(try decode(CommunityPollFixtures.accessTermsNotAccepted).reason, .termsNotAccepted)
        XCTAssertEqual(try decode(CommunityPollFixtures.accessAccountRestricted).reason, .accountRestricted)
    }

    func testUnknownValuesAndExtraFieldsAreTolerated() throws {
        let access = try decode(CommunityPollFixtures.accessUnknownValues)

        XCTAssertEqual(access.mode, .unknown)
        XCTAssertEqual(access.reason, .unknown)
        XCTAssertEqual(access.writeMode, .unknown)
        XCTAssertFalse(access.canPost)
        XCTAssertFalse(access.canComment)
    }

    func testEveryWriteModeAndReasonRawValueIsTheApiValue() {
        let writeModes: [(String, CommunityAccessWriteMode)] = [
            ("open", .open), ("paused_posts", .pausedPosts), ("paused_comments", .pausedComments), ("paused_all", .pausedAll)
        ]
        for (raw, expected) in writeModes {
            XCTAssertEqual(CommunityAccessWriteMode(rawValue: raw), expected)
        }
        let reasons: [(String, CommunityAccessReason)] = [
            ("WRITES_PAUSED", .writesPaused), ("WRITE_MODE_UNAVAILABLE", .writeModeUnavailable),
            ("TERMS_NOT_ACCEPTED", .termsNotAccepted), ("ACCOUNT_RESTRICTED", .accountRestricted),
            ("NOT_INVITED", .notInvited)
        ]
        for (raw, expected) in reasons {
            XCTAssertEqual(CommunityAccessReason(rawValue: raw), expected)
        }
        XCTAssertEqual(CommunityAccessMode(rawValue: "invite_only"), .inviteOnly)
        XCTAssertEqual(CommunityAccessMode(rawValue: "open"), .open)
    }

    func testMissingCanPostFailsToDecode() {
        XCTAssertThrowsError(try decode("{ \"mode\": \"open\", \"can_comment\": true }"))
    }
}

// MARK: - サービス

final class CommunityAccessServiceTests: XCTestCase {
    func testFetchAccessGetsTheMyAccessPath() async throws {
        let apiClient = MockAPIClient()
        let access = CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil)
        apiClient.result = .success(access)

        let result = try await CommunityAccessService(apiClient: apiClient).fetchAccess()

        XCTAssertEqual(result, access)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/access")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
    }

    func testServiceRethrowsApiErrors() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .internalError, message: "x", httpStatus: 500))

        do {
            _ = try await CommunityAccessService(apiClient: apiClient).fetchAccess()
            XCTFail("expected a throw")
        } catch let error as APIError {
            XCTAssertEqual(error, .server(code: .internalError, message: "x", httpStatus: 500))
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}

// MARK: - 文言テーブル(【仮】)

final class CommunityAccessTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityAccessText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testEveryGuidanceHasADistinctMessage() {
        let guidances: [CommunityAccessGuidance] = [
            .notInvited, .writesPaused, .writeModeUnavailable, .termsNotAccepted, .accountRestricted, .unavailable,
            .loadFailed(.network)
        ]
        let texts = guidances.map { CommunityAccessText.message(for: $0).text }
        XCTAssertEqual(Set(texts).count, guidances.count)
        XCTAssertEqual(CommunityAccessText.message(for: .loadFailed(.server)), CommunityAccessText.loadFailed)
    }
}

// MARK: - ViewModel(全 reason)

@MainActor
final class CommunityAccessViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityAccessViewModel {
        CommunityAccessViewModel(service: CommunityAccessService(apiClient: apiClient))
    }

    private func loaded(_ access: CommunityAccessResponse) async -> CommunityAccessViewModel {
        let apiClient = MockAPIClient()
        apiClient.result = .success(access)
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        return viewModel
    }

    func testInitialStateIsLoadingAndWritesAreOff() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.state, .loading)
        XCTAssertFalse(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
        XCTAssertNil(viewModel.guidance)
    }

    func testOpenModeAllowsPostingAndCommentingWithNoGuidance() async {
        let access = CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil)
        let viewModel = await loaded(access)

        XCTAssertEqual(viewModel.state, .loaded(access))
        XCTAssertTrue(viewModel.canPost)
        XCTAssertTrue(viewModel.canComment)
        XCTAssertNil(viewModel.guidance)
    }

    func testEveryReasonMapsToItsGuidance() async {
        let rows: [(CommunityAccessReason, CommunityAccessGuidance)] = [
            (.notInvited, .notInvited),
            (.writesPaused, .writesPaused),
            (.writeModeUnavailable, .writeModeUnavailable),
            (.termsNotAccepted, .termsNotAccepted),
            (.accountRestricted, .accountRestricted),
            (.unknown, .unavailable)
        ]
        for (reason, expected) in rows {
            let viewModel = await loaded(CommunityPollFixtures.access(canPost: false, canComment: false, reason: reason))
            XCTAssertFalse(viewModel.canPost, "\(reason)")
            XCTAssertFalse(viewModel.canComment, "\(reason)")
            XCTAssertEqual(viewModel.guidance, expected, "\(reason)")
        }
    }

    func testBlockedWithoutAReasonIsAGenericGuidance() async {
        let viewModel = await loaded(CommunityPollFixtures.access(canPost: false, canComment: false, reason: nil))

        XCTAssertEqual(viewModel.guidance, .unavailable)
    }

    func testPausedPostsStillAllowsCommentsAndKeepsTheGuidance() async {
        let access = CommunityPollFixtures.access(
            canPost: false, canComment: true, reason: .writesPaused, writeMode: .pausedPosts
        )
        let viewModel = await loaded(access)

        XCTAssertFalse(viewModel.canPost)
        XCTAssertTrue(viewModel.canComment)
        XCTAssertEqual(viewModel.guidance, .writesPaused)
    }

    func testPausedCommentsStillAllowsPosting() async {
        let access = CommunityPollFixtures.access(
            canPost: true, canComment: false, reason: .writesPaused, writeMode: .pausedComments
        )
        let viewModel = await loaded(access)

        XCTAssertTrue(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
        XCTAssertEqual(viewModel.guidance, .writesPaused)
    }

    func testLoadFailureTurnsWritesOffAndCanBeRetried() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .failed(.network))
        XCTAssertFalse(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
        XCTAssertEqual(viewModel.guidance, .loadFailed(.network))

        apiClient.result = .success(CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil))
        await viewModel.load()
        XCTAssertTrue(viewModel.canPost)
        XCTAssertNil(viewModel.guidance)
    }

    func testServerErrorIsAFailureNotAnAllow() async {
        // backend は許可リストを読めないとき 500 を返す(「許可」とは返さない)。端末も書き込み不可にする。
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .internalError, message: "x", httpStatus: 500))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .failed(.server))
        XCTAssertFalse(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
    }

    func testAReloadFailureAfterASuccessTurnsWritesOff() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil))
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        XCTAssertTrue(viewModel.canPost)

        apiClient.result = .failure(CommunityPollFixtures.wrapped(.forbidden, 403, reason: "ACCOUNT_RESTRICTED"))
        await viewModel.load()

        XCTAssertEqual(viewModel.state, .failed(.accountRestricted))
        XCTAssertFalse(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
    }

    func testGuidanceMappingCoversAnAbsentReason() {
        XCTAssertEqual(CommunityAccessViewModel.guidance(forReason: nil), .unavailable)
        XCTAssertEqual(CommunityAccessViewModel.guidance(forReason: .notInvited), .notInvited)
    }
}

// MARK: - 実クライアント(スタブ)経由

private final class AccessStubURLProtocol: URLProtocol {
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
final class CommunityAccessThroughRealClientTests: XCTestCase {
    private func makeViewModel() -> CommunityAccessViewModel {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityAccessThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccessStubURLProtocol.self]
        let client = URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
        return CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
    }

    func testNotInvitedResponseThroughTheRealClient() async {
        let body = Data(CommunityPollFixtures.accessNotInvited.utf8)
        AccessStubURLProtocol.handler = { _ in (200, body) }
        let viewModel = makeViewModel()

        await viewModel.load()

        XCTAssertFalse(viewModel.canPost)
        XCTAssertFalse(viewModel.canComment)
        XCTAssertEqual(viewModel.guidance, .notInvited)
    }

    func testInternalErrorThroughTheRealClientDoesNotAllowWrites() async {
        let body = Data(#"{"error":{"code":"INTERNAL_ERROR","message":"Internal server error."}}"#.utf8)
        AccessStubURLProtocol.handler = { _ in (500, body) }
        let viewModel = makeViewModel()

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .failed(.server))
        XCTAssertFalse(viewModel.canPost)
    }
}
