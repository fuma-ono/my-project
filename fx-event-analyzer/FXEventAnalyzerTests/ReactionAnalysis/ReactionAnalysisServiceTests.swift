import XCTest
@testable import FXEventAnalyzer

/// 失敗の分類(既存の APIError の上)と、Service(既存の APIClient の上の薄い層)。
final class ReactionAnalysisServiceTests: XCTestCase {
    private func server(_ code: APIErrorCode, _ status: Int) -> APIError {
        .server(code: code, message: "m", httpStatus: status)
    }

    // MARK: 失敗の分類

    func testClassifiesEveryDocumentedGateResponse() {
        let cases: [(APIError, ReactionAnalysisFailure)] = [
            (server(.unauthorized, 401), .unauthorized),
            // 403 の 2 種。
            (server(.dataRightsUnconfirmed, 403), .dataRightsUnconfirmed),
            (server(.featureNotEntitled, 403), .notEntitled),
            // 404 の 3 種。
            (server(.notFound, 404), .featureUnavailable),
            (server(.eventNotFound, 404), .eventNotFound),
            (server(.fxPairNotFound, 404), .fxPairNotFound),
            // 422。
            (server(.validationError, 422), .invalidRequest),
            // クライアント側の状態。
            (.notConfigured, .notConfigured),
            (.transport("offline"), .transport),
            (.decoding("bad"), .decoding),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(ReactionAnalysisFailure.classify(error), expected, "\(error)")
        }
    }

    func testTheTwo403sAndThreeFourOhFoursStayDistinct() {
        let all403 = [server(.dataRightsUnconfirmed, 403), server(.featureNotEntitled, 403)]
            .map { ReactionAnalysisFailure.classify($0) }
        XCTAssertEqual(Set(all403.map { "\($0)" }).count, 2)
        let all404 = [server(.notFound, 404), server(.eventNotFound, 404), server(.fxPairNotFound, 404)]
            .map { ReactionAnalysisFailure.classify($0) }
        XCTAssertEqual(Set(all404.map { "\($0)" }).count, 3)
    }

    /// 一般的な 403(FORBIDDEN)やサーバーエラーは推測で分類せず、ステータスだけ持つ。
    func testUnrelatedServerErrorsAreUnexpected() {
        XCTAssertEqual(ReactionAnalysisFailure.classify(server(.forbidden, 403)), .unexpected(httpStatus: 403))
        XCTAssertEqual(ReactionAnalysisFailure.classify(server(.internalError, 500)), .unexpected(httpStatus: 500))
        XCTAssertEqual(ReactionAnalysisFailure.classify(server(.subscriptionRequired, 402)), .unexpected(httpStatus: 402))
        XCTAssertEqual(ReactionAnalysisFailure.classify(APIError.unexpectedStatus(502)), .unexpected(httpStatus: 502))
    }

    /// 本文を読めなかった 401 だけは状態から確実に言える。
    func testUnexpectedStatus401IsUnauthorized() {
        XCTAssertEqual(ReactionAnalysisFailure.classify(APIError.unexpectedStatus(401)), .unauthorized)
    }

    func testNonAPIErrorsAndWrappedErrors() {
        struct Other: Error {}
        XCTAssertEqual(ReactionAnalysisFailure.classify(Other()), .unexpected(httpStatus: nil))
        let wrapped = APIErrorWithReason(underlying: server(.dataRightsUnconfirmed, 403), reason: "x", writeMode: nil)
        XCTAssertEqual(ReactionAnalysisFailure.classify(wrapped), .dataRightsUnconfirmed)
    }

    // MARK: Service

    func testServiceBuildsTheEndpointWithoutPair() {
        let endpoint = ReactionAnalysisService.endpoint(eventId: "e1", fxPairId: nil)
        XCTAssertEqual(endpoint.path, "events/e1/reaction-analysis")
        XCTAssertEqual(endpoint.method, .get)
        XCTAssertTrue(endpoint.queryItems.isEmpty)
        XCTAssertNil(endpoint.body)
    }

    func testServiceBuildsTheEndpointWithPair() {
        let endpoint = ReactionAnalysisService.endpoint(eventId: "e1", fxPairId: "p9")
        XCTAssertEqual(endpoint.queryItems, [URLQueryItem(name: "fx_pair_id", value: "p9")])
    }

    func testServiceReturnsTheDecodedResponse() async throws {
        let response = try ReactionAnalysisFixtures.decode(ReactionAnalysisFixtures.body())
        let client = MockAPIClient()
        client.result = .success(response)
        let got = try await ReactionAnalysisService(apiClient: client).fetch(eventId: "e1", fxPairId: "p1")
        XCTAssertEqual(got, response)
        XCTAssertEqual(client.requestedPaths, ["events/e1/reaction-analysis"])
        XCTAssertEqual(client.lastEndpoint?.queryItems, [URLQueryItem(name: "fx_pair_id", value: "p1")])
    }

    func testServicePropagatesTheAPIError() async {
        let client = MockAPIClient()
        client.result = .failure(server(.dataRightsUnconfirmed, 403))
        do {
            _ = try await ReactionAnalysisService(apiClient: client).fetch(eventId: "e1", fxPairId: nil)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? APIError, server(.dataRightsUnconfirmed, 403))
        }
    }
}
