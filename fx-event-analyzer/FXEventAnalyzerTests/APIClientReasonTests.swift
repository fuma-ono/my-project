import XCTest
@testable import FXEventAnalyzer

/// 『みんなの分析』: community/ の経路でだけ、`error.reason` を `APIErrorWithReason` で運ぶ。
/// 非 community のパス、reason が無い・null・空・文字列以外・本文が不正・code が未知のときは
/// 従来どおり `APIError`(`.server` / `.unexpectedStatus`)のまま。
/// 実際の `URLSession` の経路を URLProtocol のスタブで通す(`NetworkMetricsTests` と同じ作り)。
@MainActor
final class APIClientReasonTests: XCTestCase {
    private var client: URLSessionAPIClient!

    override func setUp() async throws {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "APIClientReasonTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReasonStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        client = URLSessionAPIClient(
            session: session,
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store },
            retryPolicy: .none
        )
        ReasonStubURLProtocol.handler = nil
        ReasonStubURLProtocol.failure = nil
    }

    // MARK: - helpers

    private func errorBody(code: String, reason: String?, extra: String = "") -> Data {
        var fields = #""code":"\#(code)","message":"m""#
        if let reason {
            fields += #","reason":"\#(reason)""#
        }
        fields += extra
        return Data(#"{"error":{\#(fields)}}"#.utf8)
    }

    /// 送って、投げられたエラーを返す(投げられなければ失敗にして nil)。
    private func thrownError(path: String, method: Endpoint.Method = .get) async -> Error? {
        do {
            let _: ReasonPong = try await client.send(Endpoint(path: path, method: method))
            XCTFail("expected an error")
            return nil
        } catch {
            return error
        }
    }

    private func expectServer(_ error: Error?, code: APIErrorCode, status: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(error as? APIErrorWithReason, "must not be wrapped", file: file, line: line)
        XCTAssertEqual(error as? APIError, .server(code: code, message: "m", httpStatus: status), file: file, line: line)
    }

    // MARK: - W1 / W2

    func testCommunityErrorsCarryReasonTable() async throws {
        let rows: [(status: Int, code: String, reason: String)] = [
            (403, "FORBIDDEN", "NOT_INVITED"),
            (403, "FORBIDDEN", "ACCOUNT_RESTRICTED"),
            (403, "FORBIDDEN", "TERMS_NOT_ACCEPTED"),
            (403, "FORBIDDEN", "EDIT_WINDOW_EXPIRED"),
            (503, "SERVICE_UNAVAILABLE", "WRITES_PAUSED"),
            (503, "SERVICE_UNAVAILABLE", "WRITE_MODE_UNAVAILABLE"),
            (503, "SERVICE_UNAVAILABLE", "FILTER_UNAVAILABLE"),
            (422, "VALIDATION_ERROR", "FILTER_CONTACT"),
            (422, "VALIDATION_ERROR", "FILTER_NG_WORD"),
            (422, "VALIDATION_ERROR", "TERMS_VERSION_MISMATCH"),
            (422, "VALIDATION_ERROR", "PREDICTION_DEADLINE_PASSED"),
            (422, "VALIDATION_ERROR", "PREDICTION_EVENT_NOT_EXACT"),
            (422, "VALIDATION_ERROR", "CANNOT_REPORT_OWN"),
            (422, "VALIDATION_ERROR", "CANNOT_BLOCK_SELF"),
            (409, "CONFLICT", "ALREADY_REPORTED"),
            (409, "CONFLICT", "POLL_CLOSED"),
            (409, "CONFLICT", "PREDICTION_ALREADY_EXISTS"),
            (429, "RATE_LIMITED", "DAILY_LIMIT"),
            (429, "RATE_LIMITED", "COOLDOWN"),
            (429, "RATE_LIMITED", "PREDICTION_DAILY_LIMIT"),
        ]
        for row in rows {
            let body = errorBody(code: row.code, reason: row.reason)
            ReasonStubURLProtocol.handler = { _ in (row.status, body) }
            let error = await thrownError(path: "community/posts", method: .post)
            let wrapped = try XCTUnwrap(error as? APIErrorWithReason, "\(row.reason) must be wrapped")
            let code = try XCTUnwrap(APIErrorCode(rawValue: row.code))
            XCTAssertEqual(
                wrapped,
                APIErrorWithReason(
                    underlying: .server(code: code, message: "m", httpStatus: row.status),
                    reason: row.reason,
                    writeMode: nil
                ),
                row.reason
            )
        }
    }

    func testWritesPausedCarriesWriteMode() async throws {
        let body = errorBody(code: "SERVICE_UNAVAILABLE", reason: "WRITES_PAUSED", extra: #","write_mode":"paused_posts""#)
        ReasonStubURLProtocol.handler = { _ in (503, body) }
        let error = await thrownError(path: "community/posts", method: .post)
        let wrapped = try XCTUnwrap(error as? APIErrorWithReason)
        XCTAssertEqual(wrapped.reason, "WRITES_PAUSED")
        XCTAssertEqual(wrapped.writeMode, "paused_posts")
        XCTAssertEqual(wrapped.underlying, .server(code: .serviceUnavailable, message: "m", httpStatus: 503))
    }

    // MARK: - W3 - W7: reason があってもラッパーにならないケース

    func testCommunityErrorWithoutReasonStaysAPIError() async {
        let body = errorBody(code: "CONFLICT", reason: nil)
        ReasonStubURLProtocol.handler = { _ in (409, body) }
        let error = await thrownError(path: "community/me/saves")
        expectServer(error, code: .conflict, status: 409)
    }

    func testNullOrEmptyReasonStaysAPIError() async {
        let bodies = [
            Data(#"{"error":{"code":"FORBIDDEN","message":"m","reason":null}}"#.utf8),
            Data(#"{"error":{"code":"FORBIDDEN","message":"m","reason":""}}"#.utf8),
        ]
        for body in bodies {
            ReasonStubURLProtocol.handler = { _ in (403, body) }
            let error = await thrownError(path: "community/posts")
            expectServer(error, code: .forbidden, status: 403)
        }
    }

    func testNonStringReasonStaysAPIError() async {
        let bodies = [
            Data(#"{"error":{"code":"FORBIDDEN","message":"m","reason":123}}"#.utf8),
            Data(#"{"error":{"code":"FORBIDDEN","message":"m","reason":{"a":1}}}"#.utf8),
            Data(#"{"error":{"code":"FORBIDDEN","message":"m","reason":["x"]}}"#.utf8),
        ]
        for body in bodies {
            ReasonStubURLProtocol.handler = { _ in (403, body) }
            let error = await thrownError(path: "community/posts")
            expectServer(error, code: .forbidden, status: 403)
        }
    }

    func testInvalidBodyIsUnexpectedStatus() async {
        ReasonStubURLProtocol.handler = { _ in (502, Data("not json".utf8)) }
        let error = await thrownError(path: "community/me")
        XCTAssertEqual(error as? APIError, .unexpectedStatus(502))
    }

    func testUnknownCodeWithReasonIsUnexpectedStatus() async {
        let body = errorBody(code: "NEW_CODE", reason: "NOT_INVITED")
        ReasonStubURLProtocol.handler = { _ in (403, body) }
        let error = await thrownError(path: "community/posts")
        XCTAssertEqual(error as? APIError, .unexpectedStatus(403))
    }

    // MARK: - W8: 非 community は回帰しない

    func testNonCommunityPathNeverWraps() async {
        let body = errorBody(code: "FORBIDDEN", reason: "NOT_INVITED")
        for path in ["events/1/strategy-analysis", "settings"] {
            ReasonStubURLProtocol.handler = { _ in (403, body) }
            let error = await thrownError(path: path)
            expectServer(error, code: .forbidden, status: 403)
        }
    }

    // MARK: - W9

    func testIsCommunityPath() {
        XCTAssertTrue(URLSessionAPIClient.isCommunityPath("community/me/saves"))
        XCTAssertTrue(URLSessionAPIClient.isCommunityPath("/community/blocks/x"))
        XCTAssertTrue(URLSessionAPIClient.isCommunityPath("community"))
        XCTAssertTrue(URLSessionAPIClient.isCommunityPath("community/"))
        XCTAssertFalse(URLSessionAPIClient.isCommunityPath("communityfoo/x"))
        XCTAssertFalse(URLSessionAPIClient.isCommunityPath("events/community/x"))
        XCTAssertFalse(URLSessionAPIClient.isCommunityPath("home"))
        XCTAssertFalse(URLSessionAPIClient.isCommunityPath(""))
    }

    // MARK: - W10 - W12: 成功・401・通信失敗は無変更

    func testCommunitySuccessIsDecodedAsBefore() async throws {
        ReasonStubURLProtocol.handler = { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let result: ReasonPong = try await client.send(Endpoint(path: "community/me"))
        XCTAssertEqual(result, ReasonPong(ok: true))
    }

    func testUnauthorizedOnCommunityStaysAPIError() async {
        let body = errorBody(code: "UNAUTHORIZED", reason: nil)
        ReasonStubURLProtocol.handler = { _ in (401, body) }
        let error = await thrownError(path: "community/me")
        expectServer(error, code: .unauthorized, status: 401)
    }

    func testTransportFailureOnCommunityIsUnchanged() async {
        ReasonStubURLProtocol.failure = URLError(.notConnectedToInternet)
        let error = await thrownError(path: "community/me")
        XCTAssertNil(error as? APIErrorWithReason)
        guard case .transport? = error as? APIError else {
            XCTFail("expected APIError.transport, got \(String(describing: error))")
            return
        }
    }

    // MARK: - W13

    func testReasonBodyIgnoresUnknownFieldsAndWrapperIsEquatable() async throws {
        let body = errorBody(
            code: "FORBIDDEN",
            reason: "TERMS_NOT_ACCEPTED",
            extra: #","required_version":2,"unknown":{"x":[1,2]}"#
        )
        let decoded = try JSONDecoder().decode(APIErrorReasonBody.self, from: body)
        XCTAssertEqual(decoded.error.reason, "TERMS_NOT_ACCEPTED")
        XCTAssertNil(decoded.error.writeMode)

        ReasonStubURLProtocol.handler = { _ in (403, body) }
        let error = await thrownError(path: "community/posts", method: .post)
        let wrapped = try XCTUnwrap(error as? APIErrorWithReason)
        XCTAssertEqual(wrapped.reason, "TERMS_NOT_ACCEPTED")

        let server = APIError.server(code: .forbidden, message: "m", httpStatus: 403)
        XCTAssertEqual(
            APIErrorWithReason(underlying: server, reason: "A", writeMode: nil),
            APIErrorWithReason(underlying: server, reason: "A", writeMode: nil)
        )
        XCTAssertNotEqual(
            APIErrorWithReason(underlying: server, reason: "A", writeMode: nil),
            APIErrorWithReason(underlying: server, reason: "B", writeMode: nil)
        )
    }
}

/// URLProtocol で応答(または通信失敗)を返し、実際の `URLSession.data(for:delegate:)` の経路を通す。
/// `NetworkMetricsTests` の `StubURLProtocol` は private で別ファイルのため、名前を変えて別に持つ。
private final class ReasonStubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    /// 設定されていれば、応答の代わりにこのエラーで失敗させる(通信失敗の枝)。
    static var failure: Error?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let failure = Self.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let (status, body) = Self.handler?(request) ?? (200, Data("{}".utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private struct ReasonPong: Decodable, Equatable { let ok: Bool }
