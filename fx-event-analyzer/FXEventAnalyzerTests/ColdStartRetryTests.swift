import XCTest
@testable import FXEventAnalyzer

/// コールドスタート時の自動再試行(GETだけ・一時的な失敗だけ)と、サーバー起動待ちの表示状態。
@MainActor
final class ColdStartRetryTests: XCTestCase {
    private var client: URLSessionAPIClient!
    private var sleeps: [TimeInterval] = []
    private var wakingDuringSleep: [Bool] = []

    override func setUp() async throws {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "ColdStartRetryTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ColdStubURLProtocol.self]
        client = URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            diagnosticsStore: { store },
            retryPolicy: .standard,
            retrySleep: { [unowned self] seconds in
                self.sleeps.append(seconds)
                self.wakingDuringSleep.append(ServerWakeStatus.shared.isWaking)
            }
        )
        ColdStubURLProtocol.reset()
    }

    private func call(_ method: Endpoint.Method = .get) async -> Result<Pong, Error> {
        do { return .success(try await client.send(Endpoint(path: "home", method: method))) } catch { return .failure(error) }
    }

    func testPolicyClassification() {
        XCTAssertTrue(ColdStartRetryPolicy.isTransient(urlError: .timedOut))
        XCTAssertTrue(ColdStartRetryPolicy.isTransient(urlError: .networkConnectionLost))
        XCTAssertTrue(ColdStartRetryPolicy.isTransient(urlError: .cannotConnectToHost))
        XCTAssertFalse(ColdStartRetryPolicy.isTransient(urlError: .cancelled))
        XCTAssertTrue(ColdStartRetryPolicy.isTransient(.unexpectedStatus(502)))
        XCTAssertTrue(ColdStartRetryPolicy.isTransient(.unexpectedStatus(429)))
        XCTAssertFalse(ColdStartRetryPolicy.isTransient(.unexpectedStatus(404)))
        XCTAssertFalse(ColdStartRetryPolicy.isTransient(.server(code: .unauthorized, message: "", httpStatus: 401)))
        XCTAssertFalse(ColdStartRetryPolicy.isTransient(.server(code: .rateLimited, message: "", httpStatus: 429)))
        XCTAssertEqual(ColdStartRetryPolicy.standard.delays.reduce(0, +), 45)
    }

    func testRecoversAfterWakeUpAndShowsWakingWhileRetrying() async throws {
        ColdStubURLProtocol.responses = [(503, Data("<html>waking</html>".utf8)), (502, Data("<html/>".utf8)), (200, Data(#"{"ok":true}"#.utf8))]
        let result = await call()
        XCTAssertEqual(try result.get(), Pong(ok: true))
        XCTAssertEqual(sleeps, [5, 15])
        XCTAssertEqual(wakingDuringSleep, [true, true])
        XCTAssertFalse(ServerWakeStatus.shared.isWaking)
        XCTAssertEqual(ServerWakeStatus.shared.caption("読み込み中..."), "読み込み中...")
    }

    func testRetriesTimeoutsThenGivesUpWithOriginalError() async {
        ColdStubURLProtocol.failure = URLError(.timedOut)
        let result = await call()
        guard case .failure(let error) = result, case .transport? = error as? APIError else {
            return XCTFail("expected transport error, got \(result)")
        }
        XCTAssertEqual(sleeps, [5, 15, 25])
        XCTAssertEqual(ColdStubURLProtocol.requestCount, 4)
        XCTAssertFalse(ServerWakeStatus.shared.isWaking)
    }

    func testNeverRetriesNonGET() async {
        ColdStubURLProtocol.responses = [(503, Data("x".utf8))]
        let result = await call(.post)
        guard case .failure = result else { return XCTFail("expected failure") }
        XCTAssertTrue(sleeps.isEmpty)
        XCTAssertEqual(ColdStubURLProtocol.requestCount, 1)
    }

    func testNeverRetriesAuthOrJSONClientErrors() async {
        let unauthorized = Data(#"{"error":{"code":"UNAUTHORIZED","message":"m"}}"#.utf8)
        for (status, body) in [(401, unauthorized), (403, unauthorized), (429, Data(#"{"error":{"code":"RATE_LIMITED","message":"m"}}"#.utf8)), (404, Data("nf".utf8))] {
            ColdStubURLProtocol.reset()
            sleeps = []
            ColdStubURLProtocol.responses = [(status, body)]
            _ = await call()
            XCTAssertTrue(sleeps.isEmpty, "status \(status)")
            XCTAssertEqual(ColdStubURLProtocol.requestCount, 1, "status \(status)")
        }
    }

    func testWarmUpRetriesUntilHealthy() async {
        var pings = 0
        var slept: [TimeInterval] = []
        let ok = await ServerWarmUp.warmUp(url: URL(string: "https://x.invalid/health")!, ping: { _ in pings += 1; return pings == 3 }, sleep: { slept.append($0) })
        XCTAssertTrue(ok)
        XCTAssertEqual(slept, [5, 10])
    }

    func testWarmUpStopsAtCap() async {
        var slept: [TimeInterval] = []
        let ok = await ServerWarmUp.warmUp(url: URL(string: "https://x.invalid/health")!, maxSeconds: 90, ping: { _ in false }, sleep: { slept.append($0) })
        XCTAssertFalse(ok)
        XCTAssertLessThanOrEqual(slept.reduce(0, +), 90)
        XCTAssertGreaterThan(slept.count, 3)
    }
}

private struct Pong: Decodable, Equatable { let ok: Bool }

private final class ColdStubURLProtocol: URLProtocol {
    static var responses: [(Int, Data)] = []
    static var failure: Error?
    static var requestCount = 0

    static func reset() { responses = []; failure = nil; requestCount = 0 }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requestCount += 1
        if let failure = Self.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let (status, body) = Self.responses.count > 1 ? Self.responses.removeFirst() : (Self.responses.first ?? (200, Data("{}".utf8)))
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
