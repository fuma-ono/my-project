import XCTest
@testable import FXEventAnalyzer

private struct StubProvider: MarketAnalysisProviding {
    let outcome: Result<MarketComparison, Error>

    func loadComparison(pairSymbol: String, now: Date) async throws -> MarketComparison {
        try outcome.get()
    }
}

@MainActor
final class MarketAnalysisViewModelTests: XCTestCase {
    private let now = MarketFixtures.date("2026-12-07T00:00:00Z")

    private func section(_ region: MarketRegion, data: Bool, failed: Bool = false) -> CountrySection {
        let reason: NoDataReason = failed ? .fetchFailed : .notRegistered
        let policy = data
            ? PolicyRateSection(
                current: .available(MarketFixtures.point("p", 3.75, 4.0, effective: "2026-10-30")),
                history: [], direction: .noData(.insufficientHistory), lockedCount: 0)
            : PolicyRateSection.unavailable(reason)
        return CountrySection(
            region: region,
            policyRate: policy,
            nextMeeting: .noData(reason),
            macro: [],
            sources: [],
            freshness: DataFreshness(fetchedAt: now, lastObservedAt: nil)
        )
    }

    private func comparison(base: CountrySection, quote: CountrySection) -> MarketComparison {
        MarketComparison(pairSymbol: "USDJPY", base: base, quote: quote, fetchedAt: now)
    }

    func testStartsLoading() {
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(APIError.notConfigured)))
        XCTAssertEqual(viewModel.state, .loading)
    }

    func testLoadedWithPartialData() async {
        let result = comparison(base: section(.us, data: true), quote: section(.jp, data: false))
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)), now: { self.now })
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded(result))
        XCTAssertTrue(result.hasMissingData)
    }

    func testNoValuesAtAllIsPreparing() async {
        let result = comparison(base: section(.us, data: false), quote: section(.jp, data: false))
        let viewModel = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .preparing(.noData))
    }

    func testNoValuesBecauseOfFetchFailuresIsAnError() async {
        let result = comparison(base: section(.us, data: false, failed: true), quote: section(.jp, data: false, failed: true))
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

    func testReloadAfterErrorRecovers() async {
        let result = comparison(base: section(.us, data: true), quote: section(.jp, data: true))
        let failing = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .failure(APIError.transport("x"))))
        await failing.load()
        XCTAssertEqual(failing.state, .error(.transport))
        let working = MarketAnalysisViewModel(pairSymbol: "USDJPY", service: StubProvider(outcome: .success(result)))
        await working.load()
        XCTAssertEqual(working.state, .loaded(result))
    }
}
