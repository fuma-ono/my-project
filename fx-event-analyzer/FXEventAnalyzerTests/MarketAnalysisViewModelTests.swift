import XCTest
@testable import FXEventAnalyzer

private struct StubProvider: MarketAnalysisProviding {
    let outcome: Result<MarketComparison, Error>

    func loadComparison(pairSymbol: String) async throws -> MarketComparison {
        try outcome.get()
    }
}

@MainActor
final class MarketAnalysisViewModelTests: XCTestCase {
    private func usdjpy() throws -> MarketComparison { try MarketFixtures.comparison(MarketFixtures.usdjpy) }

    /// 値がひとつも無い比較(すべて同じ理由コードで欠損)。
    private func empty(code: String) throws -> MarketComparison {
        let missing = MarketFixtures.missing(code)
        let section = { (region: String) in
            #"{"region":"\#(region)","currency":"X","central_bank":"b","policy_rate":{"label":"l","rate_type":"t","history_kind":"CHANGES","note":null,"current":\#(missing),"last_change":\#(missing),"history":\#(missing),"next_meeting":\#(missing)},"macro":[]}"#
        }
        return try MarketFixtures.comparison(MarketFixtures.response(symbol: "USDJPY", base: "USD", quote: "JPY", countries: [section("US"), section("JP")]))
    }

    func testStartsLoading() {
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(APIError.notConfigured)))
        XCTAssertEqual(viewModel.state, .loading)
    }

    func testLoadedWithPartialData() async throws {
        let result = try usdjpy()
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded(result))
        XCTAssertTrue(result.hasMissingData)
    }

    func testNoValuesAtAllIsPreparing() async throws {
        let result = try empty(code: "NOT_INGESTED")
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .preparing(.noData))
    }

    func testNoValuesBecauseOfTemporaryFailuresIsAnError() async throws {
        let result = try empty(code: "TEMPORARILY_UNAVAILABLE")
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.allFetchesFailed))
    }

    func testUnsupportedPairIsPreparingWithoutCallingTheService() async {
        let viewModel = MarketAnalysisViewModel(pairSymbol: "GBPUSD", service: StubProvider(outcome: .failure(APIError.notConfigured)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .preparing(.unsupportedPair))
    }

    func testClosedGateWinsAndDoesNotCallTheService() async {
        let viewModel = MarketAnalysisViewModel(
            pairSymbol: "USDJPY",
            service: StubProvider(outcome: .failure(APIError.transport("must not be called"))),
            gate: { .rolloutClosed }
        )
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .gated(.rolloutClosed))
    }

    func testEntitlementErrorBecomesGate() async {
        let error = APIError.server(code: .featureNotEntitled, message: "", httpStatus: 403)
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(error)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .gated(.notEntitled))
    }

    func testRightsErrorBecomesGate() async {
        let error = APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403)
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(error)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .gated(.dataRightsUnconfirmed))
    }

    func testOtherErrorsAreClassified() async {
        let cases: [(Error, MarketAnalysisFailure)] = [
            (APIError.notConfigured, .notConfigured),
            (APIError.transport("x"), .transport),
            (APIError.server(code: .rateLimited, message: "", httpStatus: 429), .rateLimited),
            (APIError.server(code: .unauthorized, message: "", httpStatus: 401), .unauthorized),
            (APIError.decoding("x"), .decoding),
        ]
        for (error, expected) in cases {
            let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(error)))
            await viewModel.load()
            XCTAssertEqual(viewModel.state, .error(expected))
        }
    }

    func testPairNotFoundFromServerIsPreparing() async {
        let error = APIError.server(code: .fxPairNotFound, message: "", httpStatus: 404)
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(error)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .preparing(.unsupportedPair))
    }

    func testReloadAfterErrorRecovers() async throws {
        let result = try usdjpy()
        let failing = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(APIError.transport("x"))))
        await failing.load()
        XCTAssertEqual(failing.state, .error(.transport))
        let working = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await working.load()
        XCTAssertEqual(working.state, .loaded(result))
    }
}
