import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1: 実クライアント(URLSessionAPIClient)を URLProtocol のスタブで通し、
// サービス → ViewModel → 状態まで確かめる。他のテストファイルの URLProtocol とは別の名前にしてある。
// 未実行(コンパイラ無し。CI で初めて実行される)。

private final class CommunityFeedStubURLProtocol: URLProtocol {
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
final class CommunityFeedThroughRealClientTests: XCTestCase {
    private func makeClient() -> URLSessionAPIClient {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityFeedThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommunityFeedStubURLProtocol.self]
        return URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
    }

    override func tearDown() async throws {
        CommunityFeedStubURLProtocol.handler = nil
    }

    /// 実応答の形の一覧(枠つき)を、実クライアントのデコーダー(小数秒なしの Z 付きの日付)で読んでフィードの状態にする。
    func testFeedLoadsARealShapedPageThroughTheRealClient() async {
        let body = CommunityFeedFixtures.data(CommunityFeedFixtures.pageWithFrames)
        CommunityFeedStubURLProtocol.handler = { _ in (200, body) }
        let viewModel = CommunityFeedViewModel(service: CommunityPostService(apiClient: makeClient()))

        await viewModel.load()

        guard case .loaded(let items) = viewModel.state else {
            return XCTFail("expected loaded, got \(viewModel.state)")
        }
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].kind, .prediction)
        XCTAssertEqual(items[1].state, .moderated)
        XCTAssertTrue(viewModel.hasMore)
    }

    /// 429 COOLDOWN(reason つき)が、実クライアント → APIErrorWithReason → mapper → 作成の状態まで届く。
    func testCooldownReasonReachesTheComposerThroughTheRealClient() async {
        let body = Data(#"{"error":{"code":"RATE_LIMITED","message":"m","reason":"COOLDOWN"}}"#.utf8)
        CommunityFeedStubURLProtocol.handler = { _ in (429, body) }
        let viewModel = CommunityComposerViewModel(service: CommunityPostService(apiClient: makeClient()))
        viewModel.draftTitle = "タイトル"
        viewModel.draftBody = "本文"

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .failed(.cooldown))
        XCTAssertNotNil(viewModel.cooldownEndsAt)
    }

    /// 202 の保留(state HELD)と、204 の削除(本文なし)が実クライアントを通る。
    func testHeldCreateAndEmptyDeleteThroughTheRealClient() async {
        let held = CommunityFeedFixtures.data(CommunityFeedFixtures.heldOwnPost)
        CommunityFeedStubURLProtocol.handler = { _ in (202, held) }
        let composer = CommunityComposerViewModel(service: CommunityPostService(apiClient: makeClient()))
        composer.draftTitle = "確認中のタイトル"
        composer.draftBody = "確認中の本文"
        await composer.submit()
        guard case .held(let post) = composer.state else {
            return XCTFail("expected held, got \(composer.state)")
        }
        XCTAssertEqual(post.id, "bbbbbbbb-0000-4000-8000-0000000000aa")

        CommunityFeedStubURLProtocol.handler = { _ in (204, Data()) }
        let deleter = CommunityPostDeleteViewModel(service: CommunityPostService(apiClient: makeClient()), postId: post.id)
        let ok = await deleter.delete()
        XCTAssertTrue(ok)
        XCTAssertEqual(deleter.state, .deleted)
    }
}
