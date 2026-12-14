import XCTest
@testable import FXEventAnalyzer

/// 1 回の呼び出し(`GET /market-analysis/pairs/{symbol}`)だけで比較が組み立つこと。
final class MarketAnalysisServiceTests: XCTestCase {
    func testSingleCallToNewEndpoint() async throws {
        let client = MockAPIClient()
        client.result = .success(try MarketFixtures.decode(MarketAnalysisResponse.self, MarketFixtures.usdjpy))
        let result = try await MarketAnalysisService(apiClient: client).loadComparison(pairSymbol: "usdjpy")
        XCTAssertEqual(client.requestedPaths, ["market-analysis/pairs/USDJPY"])
        XCTAssertEqual(client.requestedEndpoints.first?.method, .get)
        XCTAssertEqual(result.pairSymbol, "USDJPY")
        XCTAssertEqual(result.countries.count, 2)
    }

    func testUnsupportedPairThrowsWithoutRequests() async {
        let client = MockAPIClient()
        do {
            _ = try await MarketAnalysisService(apiClient: client).loadComparison(pairSymbol: "GBPUSD")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MarketAnalysisServiceError, .unsupportedPair("GBPUSD"))
        }
        XCTAssertTrue(client.requestedPaths.isEmpty)
    }

    func testServerErrorsPropagate() async {
        let client = MockAPIClient()
        client.result = .failure(APIError.server(code: .unauthorized, message: "", httpStatus: 401))
        do {
            _ = try await MarketAnalysisService(apiClient: client).loadComparison(pairSymbol: "USDJPY")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(MarketAnalysisFailure.classify(error), .unauthorized)
        }
    }
}
