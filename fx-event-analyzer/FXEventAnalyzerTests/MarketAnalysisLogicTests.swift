import XCTest
@testable import FXEventAnalyzer

/// 『市場分析』の純ロジック(方向判定・日付・対応表・組み立て・失敗の分類・文言)。
final class MarketAnalysisLogicTests: XCTestCase {
    // MARK: 政策金利の方向

    func testDirectionRisingHoldFalling() {
        let old = MarketFixtures.point("a", 3.75, 4.00, effective: "2026-09-18")
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("b", 4.00, 4.25, effective: "2026-10-29"), old]), .available(.rising))
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("b", 3.75, 4.00, effective: "2026-10-29"), old]), .available(.hold))
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("b", 3.50, 3.75, effective: "2026-10-29"), old]), .available(.falling))
    }

    func testDirectionDoesNotJudgeWithOneOrZeroPoints() {
        XCTAssertEqual(PolicyRateDirectionJudge.judge([]), .noData(.insufficientHistory))
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("a", 3.75, 4.00, effective: "2026-09-18")]), .noData(.insufficientHistory))
    }

    func testDirectionSortsByEffectiveDateNotInputOrder() {
        let newer = MarketFixtures.point("new", 3.50, 3.75, effective: "2026-10-29")
        let older = MarketFixtures.point("old", 3.75, 4.00, effective: "2026-09-18")
        XCTAssertEqual(PolicyRateDirectionJudge.judge([older, newer]), .available(.falling))
    }

    func testDirectionUsesOnlyTheLatestTwoPoints() {
        let points = [
            MarketFixtures.point("c", 3.75, 4.00, effective: "2026-10-29"),
            MarketFixtures.point("b", 3.75, 4.00, effective: "2026-09-18"),
            MarketFixtures.point("a", 5.00, 5.25, effective: "2026-07-30"),
        ]
        XCTAssertEqual(PolicyRateDirectionJudge.judge(points), .available(.hold))
    }

    func testDirectionIsAmbiguousWhenBoundsMoveOppositely() {
        let old = MarketFixtures.point("a", 3.75, 4.00, effective: "2026-09-18")
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("b", 4.00, 3.90, effective: "2026-10-29"), old]), .noData(.ambiguous))
    }

    func testDirectionRisesWhenOnlyOneBoundRises() {
        let old = MarketFixtures.point("a", 3.75, 4.00, effective: "2026-09-18")
        XCTAssertEqual(PolicyRateDirectionJudge.judge([MarketFixtures.point("b", 3.75, 4.25, effective: "2026-10-29"), old]), .available(.rising))
    }

    // MARK: 日付

    func testCalendarDayParsesOnlyRealDates() {
        XCTAssertEqual(CalendarDay(ymd: "2026-12-18"), CalendarDay(year: 2026, month: 12, day: 18))
        XCTAssertNil(CalendarDay(ymd: "2026-02-31"))
        XCTAssertNil(CalendarDay(ymd: "2026-13-01"))
        XCTAssertNil(CalendarDay(ymd: "2026/12/18"))
        XCTAssertNil(CalendarDay(ymd: ""))
        XCTAssertEqual(CalendarDay(year: 2026, month: 1, day: 5).ymdText, "2026-01-05")
    }

    func testDaysUntilAcrossMonthAndYear() {
        let today = CalendarDay(year: 2026, month: 12, day: 28)
        XCTAssertEqual(today.days(until: CalendarDay(year: 2027, month: 1, day: 2)), 5)
        XCTAssertEqual(today.days(until: today), 0)
        XCTAssertEqual(today.days(until: CalendarDay(year: 2026, month: 12, day: 25)), -3)
    }

    func testMeetingDaysUntil() {
        let schedule = MeetingSchedule(
            startDay: CalendarDay(year: 2026, month: 12, day: 18),
            decisionDay: CalendarDay(year: 2026, month: 12, day: 19),
            basis: .meetingObject,
            officialUrl: nil
        )
        let today = CalendarDay(year: 2026, month: 12, day: 7)
        XCTAssertEqual(schedule.daysUntilStart(today: today), 11)
        XCTAssertEqual(schedule.daysUntilDecision(today: today), 12)
        let noStart = MeetingSchedule(startDay: nil, decisionDay: schedule.decisionDay, basis: .releaseDatetime, officialUrl: nil)
        XCTAssertNil(noStart.daysUntilStart(today: today))
    }

    func testReleaseDatetimeBecomesLocalDayInMeetingTimeZone() throws {
        // 2026-12-10 01:00 UTC は、東京では 12/10 10:00、ニューヨークでは 12/9 20:00。
        let moment = MarketFixtures.date("2026-12-10T01:00:00Z")
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let newYork = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(MarketAnalysisAssembler.meetingSchedule(releaseDatetime: moment, timeZone: tokyo).decisionDay, CalendarDay(year: 2026, month: 12, day: 10))
        XCTAssertEqual(MarketAnalysisAssembler.meetingSchedule(releaseDatetime: moment, timeZone: newYork).decisionDay, CalendarDay(year: 2026, month: 12, day: 9))
    }

    func testFreshnessDays() {
        let freshness = DataFreshness(fetchedAt: MarketFixtures.date("2026-12-07T00:00:00Z"), lastObservedAt: MarketFixtures.date("2026-12-01T12:00:00Z"))
        XCTAssertEqual(freshness.daysSinceLastObservation(now: MarketFixtures.date("2026-12-07T00:00:00Z")), 5)
        XCTAssertNil(DataFreshness(fetchedAt: Date(), lastObservedAt: nil).daysSinceLastObservation(now: Date()))
    }

    // MARK: ペアの対応表

    func testPairMapping() throws {
        let usdjpy = try XCTUnwrap(MarketPair(symbol: "USDJPY"))
        XCTAssertEqual(usdjpy.base, .us)
        XCTAssertEqual(usdjpy.quote, .jp)
        let eurusd = try XCTUnwrap(MarketPair(symbol: "eurusd"))
        XCTAssertEqual(eurusd.symbol, "EURUSD")
        XCTAssertEqual(eurusd.base, .eu)
        XCTAssertEqual(eurusd.quote, .us)
        let eurjpy = try XCTUnwrap(MarketPair(symbol: "EURJPY"))
        XCTAssertEqual([eurjpy.base, eurjpy.quote], [.eu, .jp])
    }

    func testPairMappingRejectsUndecidedAndMalformed() {
        XCTAssertNil(MarketPair(symbol: "GBPUSD"))
        XCTAssertNil(MarketPair(symbol: "AUDJPY"))
        XCTAssertNil(MarketPair(symbol: "USDCAD"))
        XCTAssertNil(MarketPair(symbol: "USDUSD"))
        XCTAssertNil(MarketPair(symbol: "USD/JPY"))
        XCTAssertNil(MarketPair(symbol: ""))
    }

    func testProfilesUseOnlyExistingIndicatorCodesAndFlagMissingOnes() {
        let us = MarketCountryProfile.profile(for: .us)
        XCTAssertTrue(us.hasPolicyDecisionAPI)
        XCTAssertEqual(us.slots.filter { $0.kind == .pce }.compactMap(\.indicatorCode), [])
        XCTAssertEqual(us.slots.filter { $0.kind == .gdp }.compactMap(\.indicatorCode), [])
        for region in [MarketRegion.jp, .eu] {
            let profile = MarketCountryProfile.profile(for: region)
            XCTAssertFalse(profile.hasPolicyDecisionAPI)
            XCTAssertEqual(Set(profile.slots.map(\.kind)), [.cpi, .pce, .employment, .gdp])
        }
    }

    // MARK: 経済指標の組み立て

    private var cpiSummary: IndicatorSummary {
        // 固定の JSON(失敗するならテストの前提が壊れている)。
        // swiftlint:disable:next force_try
        try! MarketFixtures.decode(IndicatorSummary.self, MarketFixtures.indicatorRow(id: "i1", code: "US_CPI", country: "US", currency: "USD", name: "米CPI"))
    }

    private func events(_ rows: [String]) throws -> [IndicatorEventSummary] {
        try MarketFixtures.decode(IndicatorEventsListResponse.self, MarketFixtures.eventsList(rows)).data
    }

    private let cpiSlot = MacroSlot(kind: .cpi, indicatorCode: "US_CPI", label: "CPI")

    func testMacroLatestPreviousAndChange() throws {
        let rows = try events([
            MarketFixtures.eventRow(id: "old", release: "2026-10-10T12:30:00Z", actual: 2.9, previous: 2.8),
            MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: 3.0, previous: 2.9),
        ])
        let reading = MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: rows)
        let value = try XCTUnwrap(reading.value.value)
        XCTAssertEqual(value.latest, 3.0)
        XCTAssertEqual(value.previous, .available(2.9))
        XCTAssertEqual(value.change, .available(.up))
        XCTAssertEqual(reading.name, "米CPI")
        XCTAssertEqual(value.unit, "%")
    }

    func testMacroFallsBackToOlderActualWhenPreviousMissing() throws {
        let rows = try events([
            MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: 2.8, previous: nil),
            MarketFixtures.eventRow(id: "old", release: "2026-10-10T12:30:00Z", actual: 2.9, previous: nil),
        ])
        let value = try XCTUnwrap(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: rows).value.value)
        XCTAssertEqual(value.previous, .available(2.9))
        XCTAssertEqual(value.change, .available(.down))
    }

    func testMacroWithoutPreviousIsNoDataNotZero() throws {
        let rows = try events([MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: 2.5, previous: nil)])
        let value = try XCTUnwrap(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: rows).value.value)
        XCTAssertEqual(value.latest, 2.5)
        XCTAssertEqual(value.previous, .noData(.insufficientHistory))
        XCTAssertEqual(value.change, .noData(.insufficientHistory))
    }

    func testMacroNoActualIsNoValue() throws {
        let rows = try events([MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: nil, previous: 2.9)])
        XCTAssertEqual(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: rows).value, .noData(.noValue))
        XCTAssertEqual(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: []).value, .noData(.noValue))
    }

    func testMacroLockedLatestIsLockedNotZero() throws {
        let rows = try events([MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: nil, previous: nil, locked: true)])
        XCTAssertEqual(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: rows).value, .noData(.locked))
    }

    func testMacroPreviousLockedUsesOlderActualOrReportsLocked() throws {
        let only = try events([MarketFixtures.eventRow(id: "new", release: "2026-11-13T13:30:00Z", actual: 3.0, previous: nil, previousLocked: true)])
        let lockedValue = try XCTUnwrap(MarketAnalysisAssembler.macroReading(slot: cpiSlot, summary: cpiSummary, events: only).value.value)
        XCTAssertEqual(lockedValue.previous, .noData(.locked))
    }

    func testChangeDirectionRoundsToDisplayedDecimals() {
        XCTAssertEqual(MarketAnalysisAssembler.changeDirection(latest: 3.04, previous: 3.01, decimals: 1), .flat)
        XCTAssertEqual(MarketAnalysisAssembler.changeDirection(latest: 3.04, previous: 3.01, decimals: nil), .up)
        XCTAssertEqual(MarketAnalysisAssembler.changeDirection(latest: 2.9, previous: 3.0, decimals: 1), .down)
    }

    // MARK: 政策金利の組み立て

    func testPolicySectionBuildsHistoryAndDirection() throws {
        let newer = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(
            id: "f2", release: "2026-10-29T18:00:00Z", extra: MarketFixtures.policyRateExtra(lower: 3.75, upper: 4.0, effective: "2026-10-30")))
        let older = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(
            id: "f1", release: "2026-09-17T18:00:00Z", extra: MarketFixtures.policyRateExtra(lower: 4.0, upper: 4.25, effective: "2026-09-18")))
        let result = MarketAnalysisAssembler.policyRateSection(details: [older, nil, newer])
        XCTAssertEqual(result.section.history.map(\.eventId), ["f2", "f1"])
        XCTAssertEqual(result.section.current.value?.eventId, "f2")
        XCTAssertEqual(result.section.direction, .available(.falling))
        XCTAssertEqual(result.source?.name, "FRB")
    }

    func testPolicySectionWithOneDecisionHasNoDirection() throws {
        let only = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(
            id: "f1", release: "2026-10-29T18:00:00Z", extra: MarketFixtures.policyRateExtra(lower: 3.75, upper: 4.0, effective: "2026-10-30")))
        let section = MarketAnalysisAssembler.policyRateSection(details: [only]).section
        XCTAssertEqual(section.current.value?.lowerPercent, 3.75)
        XCTAssertEqual(section.direction, .noData(.insufficientHistory))
    }

    func testPolicySectionCountsLockedAndSkipsUnrecorded() throws {
        let locked = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(
            id: "f0", release: "2026-07-30T18:00:00Z", extra: #","locked":true,"required_plan":"PRO""#))
        let unrecorded = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(id: "f9", release: "2026-12-10T19:00:00Z"))
        let section = MarketAnalysisAssembler.policyRateSection(details: [locked, unrecorded]).section
        XCTAssertEqual(section.lockedCount, 1)
        XCTAssertEqual(section.current, .noData(.locked))
        XCTAssertEqual(MarketAnalysisAssembler.policyRateSection(details: [unrecorded]).section.current, .noData(.noValue))
    }

    // MARK: 会合

    func testMeetingFromMeetingObjectAndInvalidDates() throws {
        let detail = try MarketFixtures.decode(EventDetailResponse.self, MarketFixtures.eventDetail(
            id: "b1", release: "2026-12-18T03:00:00Z", extra: MarketFixtures.meetingExtra(start: "2026-12-18", end: "2026-12-19")))
        let meeting = try XCTUnwrap(detail.event.meeting)
        let assembled = try XCTUnwrap(MarketAnalysisAssembler.meetingSchedule(meeting: meeting))
        XCTAssertEqual(assembled.schedule.startDay, CalendarDay(year: 2026, month: 12, day: 18))
        XCTAssertEqual(assembled.schedule.decisionDay, CalendarDay(year: 2026, month: 12, day: 19))
        XCTAssertEqual(assembled.schedule.basis, .meetingObject)
        XCTAssertEqual(assembled.source.name, "日本銀行")
        let broken = EventMeeting(startDate: "2026-02-31", endDate: "2026-12-19", sourceUrl: "https://example.invalid", sourceName: "x")
        XCTAssertNil(MarketAnalysisAssembler.meetingSchedule(meeting: broken))
    }

    func testUniqueSourcesKeepsFirstOrder() {
        let a = MarketSourceInfo(name: "A", url: "https://a")
        let b = MarketSourceInfo(name: "B", url: nil)
        XCTAssertEqual(MarketAnalysisAssembler.uniqueSources([a, b, a, b]), [a, b])
    }

    // MARK: 失敗の分類

    func testFailureClassification() {
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.transport("x")), .transport)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.decoding("x")), .decoding)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.unexpectedStatus(418)), .unexpectedStatus(418))
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .unauthorized, message: "", httpStatus: 401)), .unauthorized)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .featureNotEntitled, message: "", httpStatus: 403)), .notEntitled)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403)), .dataRightsUnconfirmed)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .indicatorNotFound, message: "", httpStatus: 404)), .notFound)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .rateLimited, message: "", httpStatus: 429)), .rateLimited)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .validationError, message: "", httpStatus: 422)), .validation)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .serviceUnavailable, message: "", httpStatus: 503)), .serverUnavailable)
        XCTAssertEqual(MarketAnalysisFailure.classify(NSError(domain: "x", code: 1)), .unknown)
    }

    func testFailureClassificationUnwrapsReasonWrapper() {
        let wrapped = APIErrorWithReason(underlying: .server(code: .rateLimited, message: "", httpStatus: 429), reason: "r", writeMode: nil)
        XCTAssertEqual(MarketAnalysisFailure.classify(wrapped), .rateLimited)
    }

    func testFatalAndRetryable() {
        XCTAssertTrue(MarketAnalysisFailure.unauthorized.isFatalForPartialResult)
        XCTAssertTrue(MarketAnalysisFailure.notConfigured.isFatalForPartialResult)
        XCTAssertFalse(MarketAnalysisFailure.transport.isFatalForPartialResult)
        XCTAssertFalse(MarketAnalysisFailure.notFound.isFatalForPartialResult)
        XCTAssertTrue(MarketAnalysisFailure.transport.isRetryable)
        XCTAssertFalse(MarketAnalysisFailure.notEntitled.isRetryable)
    }

    // MARK: 文言

    func testProvisionalTextsAreMarkedAndMentionIndependentCalculation() {
        for text in MarketAnalysisText.provisionalTexts {
            XCTAssertTrue(text.hasPrefix(MarketAnalysisText.provisionalMark), text)
        }
        XCTAssertTrue(MarketAnalysisText.independentCalculationNote.contains("独立した計算結果"))
    }

    func testEveryReasonAndFailureHasText() {
        let reasons: [NoDataReason] = [.notRegistered, .apiNotProvided, .noValue, .insufficientHistory, .ambiguous, .locked, .fetchFailed]
        for reason in reasons {
            XCTAssertFalse(MarketAnalysisText.noDataText(reason).isEmpty)
        }
        let failures: [MarketAnalysisFailure] = [.notConfigured, .unauthorized, .forbidden, .notEntitled, .dataRightsUnconfirmed, .notFound,
                                                 .rateLimited, .validation, .serverUnavailable, .transport, .decoding, .unexpectedStatus(500), .allFetchesFailed, .unknown]
        for failure in failures {
            XCTAssertFalse(MarketAnalysisText.failureText(failure).isEmpty)
        }
        XCTAssertEqual(MarketAnalysisText.noData, "データなし")
    }
}
