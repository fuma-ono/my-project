import XCTest
@testable import FXEventAnalyzer

/// 既存 API の応答(固定 JSON、値は架空)から、USDJPY の 2 か国比較が組み立たること。
final class MarketAnalysisServiceTests: XCTestCase {
    private let now = MarketFixtures.date("2026-12-07T00:00:00Z")
    private let today = CalendarDay(year: 2026, month: 12, day: 7)

    /// 米(FOMC・CPI)・日(日銀・CPI)の応答を並べたスタブ。
    private func makeStub() -> StubMarketAPIClient {
        let stub = StubMarketAPIClient()
        stub.replies["indicators?country_code=US&limit=100"] = .json(MarketFixtures.indicatorsList([
            MarketFixtures.indicatorRow(id: "i-fomc", code: "US_FOMC", country: "US", currency: "USD", name: "FOMC", nextRelease: "2026-12-10T19:00:00Z"),
            MarketFixtures.indicatorRow(id: "i-cpi", code: "US_CPI", country: "US", currency: "USD", name: "米CPI"),
        ]))
        stub.replies["indicators?country_code=JP&limit=100"] = .json(MarketFixtures.indicatorsList([
            MarketFixtures.indicatorRow(id: "i-boj", code: "BOJ_RATE", country: "JP", currency: "JPY", name: "日銀", unit: nil, source: nil, nextEventId: "e-boj-next", nextRelease: "2026-12-18T03:00:00Z"),
            MarketFixtures.indicatorRow(id: "i-jpcpi", code: "JP_CPI", country: "JP", currency: "JPY", name: "日本CPI", source: "総務省"),
        ]))
        stub.replies["indicators/i-fomc/events"] = .json(MarketFixtures.eventsList([
            MarketFixtures.eventRow(id: "f2", release: "2026-10-29T18:00:00Z", actual: nil, previous: nil),
            MarketFixtures.eventRow(id: "f1", release: "2026-09-17T18:00:00Z", actual: nil, previous: nil),
        ]))
        stub.replies["events/f2"] = .json(MarketFixtures.eventDetail(id: "f2", release: "2026-10-29T18:00:00Z",
            extra: MarketFixtures.policyRateExtra(lower: 3.75, upper: 4.0, effective: "2026-10-30")))
        stub.replies["events/f1"] = .json(MarketFixtures.eventDetail(id: "f1", release: "2026-09-17T18:00:00Z",
            extra: MarketFixtures.policyRateExtra(lower: 4.0, upper: 4.25, effective: "2026-09-18")))
        stub.replies["indicators/i-cpi/events"] = .json(MarketFixtures.eventsList([
            MarketFixtures.eventRow(id: "c2", release: "2026-11-13T13:30:00Z", actual: 3.0, previous: 2.9),
        ]))
        stub.replies["indicators/i-cpi"] = .json(#"{"indicator":"# + MarketFixtures.indicatorRow(id: "i-cpi", code: "US_CPI", country: "US", currency: "USD") + #","related_fx_pairs":[]}"#)
        stub.replies["indicators/i-jpcpi/events"] = .json(MarketFixtures.eventsList([
            MarketFixtures.eventRow(id: "j1", release: "2026-11-21T23:30:00Z", actual: 2.5, previous: nil),
        ]))
        stub.replies["indicators/i-jpcpi"] = .json(#"{"indicator":"# + MarketFixtures.indicatorRow(id: "i-jpcpi", code: "JP_CPI", country: "JP", currency: "JPY") + #","related_fx_pairs":[]}"#)
        stub.replies["events/e-boj-next"] = .json(MarketFixtures.eventDetail(id: "e-boj-next", release: "2026-12-18T03:00:00Z",
            extra: MarketFixtures.meetingExtra(start: "2026-12-18", end: "2026-12-19")))
        return stub
    }

    func testBuildsUSDJPYComparison() async throws {
        let stub = makeStub()
        let result = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)

        XCTAssertEqual(result.pairSymbol, "USDJPY")
        XCTAssertEqual(result.base.region, .us)
        XCTAssertEqual(result.quote.region, .jp)

        // 米: 政策金利(2 点 → 低下)・次回 FOMC(米東部の 12/10 → 3 日後)
        XCTAssertEqual(result.base.policyRate.current.value?.eventId, "f2")
        XCTAssertEqual(result.base.policyRate.history.count, 2)
        XCTAssertEqual(result.base.policyRate.direction, .available(.falling))
        XCTAssertEqual(result.base.nextMeeting.value?.daysUntilDecision(today: today), 3)

        // 米の経済指標: CPI は取れ、PCE・GDP は未登録で「データなし」
        let cpi = try XCTUnwrap(result.base.macro.first { $0.indicatorCode == "US_CPI" })
        XCTAssertEqual(cpi.value.value?.latest, 3.0)
        XCTAssertEqual(cpi.value.value?.change, .available(.up))
        let pce = try XCTUnwrap(result.base.macro.first { $0.kind == .pce })
        XCTAssertEqual(pce.value, .noData(.notRegistered))
        XCTAssertNil(pce.indicatorCode)
        let coreCpi = try XCTUnwrap(result.base.macro.first { $0.indicatorCode == "US_CORE_CPI" })
        XCTAssertEqual(coreCpi.value, .noData(.notRegistered))

        // 日: 政策金利は決定値・履歴の API が無い → 偽って埋めない。会合日程だけ(12/18〜19)
        XCTAssertEqual(result.quote.policyRate.current, .noData(.apiNotProvided))
        XCTAssertEqual(result.quote.policyRate.direction, .noData(.apiNotProvided))
        XCTAssertTrue(result.quote.policyRate.history.isEmpty)
        let meeting = try XCTUnwrap(result.quote.nextMeeting.value)
        XCTAssertEqual(meeting.basis, .meetingObject)
        XCTAssertEqual(meeting.daysUntilStart(today: today), 11)
        XCTAssertEqual(meeting.daysUntilDecision(today: today), 12)
        let jpCpi = try XCTUnwrap(result.quote.macro.first { $0.indicatorCode == "JP_CPI" })
        XCTAssertEqual(jpCpi.value.value?.latest, 2.5)
        XCTAssertEqual(jpCpi.value.value?.previous, .noData(.insufficientHistory))

        XCTAssertTrue(result.hasAnyData)
        XCTAssertTrue(result.hasMissingData)
        XCTAssertFalse(result.hasFetchFailures)
    }

    func testSourcesAndFreshness() async throws {
        let result = try await MarketAnalysisService(apiClient: makeStub()).loadComparison(pairSymbol: "USDJPY", now: now)
        XCTAssertTrue(result.base.sources.contains { $0.name == "FRB" })
        XCTAssertTrue(result.quote.sources.contains { $0.name == "日本銀行" })
        XCTAssertTrue(result.quote.sources.contains { $0.name == "総務省" })
        XCTAssertEqual(result.base.freshness.fetchedAt, now)
        XCTAssertEqual(result.base.freshness.lastObservedAt, MarketFixtures.date("2026-11-13T13:30:00Z"))
    }

    func testOnlyExistingNonPriceEndpointsAreUsed() async throws {
        let stub = makeStub()
        _ = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
        for path in stub.requested {
            XCTAssertFalse(path.contains("technical"), path)
            XCTAssertFalse(path.contains("fx-pairs"), path)
            XCTAssertFalse(path.contains("reaction"), path)
            XCTAssertFalse(path.contains("strategy-analysis"), path)
        }
        XCTAssertTrue(stub.requested.contains("indicators?country_code=US&limit=100"))
        XCTAssertTrue(stub.requested.contains("indicators?country_code=JP&limit=100"))
    }

    func testOneIndicatorFailingBecomesFetchFailedNotAnError() async throws {
        let stub = makeStub()
        stub.replies["indicators/i-cpi/events"] = .failure(APIError.transport("down"))
        let result = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
        let cpi = try XCTUnwrap(result.base.macro.first { $0.indicatorCode == "US_CPI" })
        XCTAssertEqual(cpi.value, .noData(.fetchFailed))
        XCTAssertTrue(result.hasFetchFailures)
        XCTAssertEqual(result.base.policyRate.direction, .available(.falling))
    }

    func testFatalErrorFailsTheWholeLoad() async {
        let stub = makeStub()
        stub.replies["indicators/i-cpi/events"] = .failure(APIError.server(code: .unauthorized, message: "", httpStatus: 401))
        do {
            _ = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(MarketAnalysisFailure.classify(error), .unauthorized)
        }
    }

    func testListFailureFailsTheLoad() async {
        let stub = makeStub()
        stub.replies["indicators?country_code=JP&limit=100"] = .failure(APIError.transport("down"))
        do {
            _ = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(MarketAnalysisFailure.classify(error), .transport)
        }
    }

    func testUnsupportedPairThrowsWithoutRequests() async {
        let stub = makeStub()
        do {
            _ = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "GBPUSD", now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MarketAnalysisServiceError, .unsupportedPair("GBPUSD"))
        }
        XCTAssertTrue(stub.requested.isEmpty)
    }

    func testMissingPolicyIndicatorIsNotRegistered() async throws {
        let stub = makeStub()
        stub.replies["indicators?country_code=US&limit=100"] = .json(MarketFixtures.indicatorsList([]))
        let result = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
        XCTAssertEqual(result.base.policyRate.current, .noData(.notRegistered))
        XCTAssertEqual(result.base.nextMeeting, .noData(.notRegistered))
        XCTAssertFalse(result.base.hasAnyData)
    }

    func testBojMeetingFallsBackToReleaseDatetimeWhenDetailFails() async throws {
        let stub = makeStub()
        stub.replies["events/e-boj-next"] = .failure(APIError.transport("down"))
        let result = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
        let meeting = try XCTUnwrap(result.quote.nextMeeting.value)
        XCTAssertEqual(meeting.basis, .releaseDatetime)
        XCTAssertNil(meeting.startDay)
        XCTAssertEqual(meeting.decisionDay, CalendarDay(year: 2026, month: 12, day: 18))
    }

    func testFomcHistoryWithFreePlanLockKeepsLockedCount() async throws {
        let stub = makeStub()
        stub.replies["events/f1"] = .json(MarketFixtures.eventDetail(id: "f1", release: "2026-09-17T18:00:00Z", extra: #","locked":true,"required_plan":"PRO""#))
        let result = try await MarketAnalysisService(apiClient: stub).loadComparison(pairSymbol: "USDJPY", now: now)
        XCTAssertEqual(result.base.policyRate.lockedCount, 1)
        XCTAssertEqual(result.base.policyRate.history.count, 1)
        XCTAssertEqual(result.base.policyRate.direction, .noData(.insufficientHistory))
    }
}
