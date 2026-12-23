import XCTest
@testable import FXEventAnalyzer

/// カレンダー・ホームの鮮度表示(`data_as_of`、api-design v1.50): 読み取り・キーなし・読めない形・キャッシュの保存、
/// 表示の整形(市場分析と同じ `MarketAnalysisFormat.freshness`)。
@MainActor
final class EventDataFreshnessTests: XCTestCase {
    private let jst = TimeZone(identifier: "Asia/Tokyo")!
    private let now = BackendDate.parse("2026-12-22T12:00:00.000Z")!

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    private func decodeCalendar(_ extra: String) throws -> CalendarResponse {
        let json = #"{"from":"2026-12-01T00:00:00Z","to":"2027-01-01T00:00:00Z","items":[]\#(extra)}"#
        return try decoder().decode(CalendarResponse.self, from: Data(json.utf8))
    }

    private func decodeHome(_ extra: String) throws -> HomeResponse {
        let json = #"{"date":"2026-12-22","timezone":"Asia/Tokyo","events":[],"major_fx":[]\#(extra)}"#
        return try decoder().decode(HomeResponse.self, from: Data(json.utf8))
    }

    private static let fresh = #","data_as_of":{"as_of":"2026-12-22T00:30:00.000Z","is_stale":false,"stale_after_hours":13,"jobs":[]}"#
    private static let nullStale = #","data_as_of":{"as_of":null,"is_stale":true,"stale_after_hours":13,"jobs":[]}"#

    // MARK: - Calendar

    func testCalendarDecodesDataAsOf() throws {
        let response = try decodeCalendar(Self.fresh)
        XCTAssertEqual(response.dataAsOf?.asOf, "2026-12-22T00:30:00.000Z")
        XCTAssertEqual(response.dataAsOf?.isStale, false)
        let f = MarketAnalysisFormat.freshness(response.dataAsOf, now: now, timeZone: jst)
        XCTAssertEqual(f?.lastUpdatedText, "最終更新 12/22 09:30")
        XCTAssertEqual(f?.isStale, false)
    }

    func testCalendarMissingKeyShowsNothing() throws {
        let response = try decodeCalendar("")
        XCTAssertNil(response.dataAsOf)
        XCTAssertNil(MarketAnalysisFormat.freshness(response.dataAsOf, now: now, timeZone: jst))
    }

    func testCalendarMalformedKeyDoesNotBreakDecoding() throws {
        let response = try decodeCalendar(#","data_as_of":"oops""#)
        XCTAssertNil(response.dataAsOf)
        XCTAssertEqual(response.items, [])
    }

    func testCalendarNullAsOfWithStaleFlagShowsChipWithoutFakeTime() throws {
        let response = try decodeCalendar(Self.nullStale)
        let f = MarketAnalysisFormat.freshness(response.dataAsOf, now: now, timeZone: jst)
        XCTAssertNil(f?.lastUpdatedText)
        XCTAssertEqual(f?.isStale, true)
    }

    func testCalendarViewModelKeepsDataAsOfFromTheLoadedResponse() async {
        var calendar = CalendarViewModel.makeCalendar()
        calendar.timeZone = jst
        let plan = PlanStore()
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22))!
        plan.set(plan: .pro, limits: .pro(now: today, calendar: calendar))
        let apiClient = MockAPIClient()
        let asOf = MarketDataAsOf(asOf: "2026-12-22T00:30:00.000Z")
        apiClient.result = .success(CalendarResponse(items: [], dataAsOf: asOf))
        let viewModel = CalendarViewModel(apiClient: apiClient, today: today, calendar: calendar, plan: plan)
        XCTAssertNil(viewModel.dataAsOf)
        await viewModel.load()
        XCTAssertEqual(viewModel.dataAsOf, asOf)
    }

    // MARK: - Home

    func testHomeDecodesDataAsOfAndStaleByLocalClock() throws {
        let response = try decodeHome(Self.fresh)
        XCTAssertEqual(response.dataAsOf?.asOf, "2026-12-22T00:30:00.000Z")
        // 端末の時計: 13時間を超えたキャッシュは、サーバーが「遅れていない」と言っていた時点の値でも遅れ扱い。
        let later = BackendDate.parse("2026-12-22T14:00:00.000Z")!
        XCTAssertEqual(MarketAnalysisFormat.freshness(response.dataAsOf, now: later, timeZone: jst)?.isStale, true)
    }

    func testHomeMissingAndMalformedKeysAreNil() throws {
        XCTAssertNil(try decodeHome("").dataAsOf)
        let malformed = try decodeHome(#","data_as_of":123"#)
        XCTAssertNil(malformed.dataAsOf)
        XCTAssertEqual(malformed.date, "2026-12-22")
    }

    func testHomeStillDecodesOtherOptionalFields() throws {
        let response = try decodeHome(#","speeches":[],"speeches_status":{"window_days":7,"last_success_at":null,"stale":true}"#)
        XCTAssertEqual(response.speeches, [])
        XCTAssertEqual(response.speechesStatus?.stale, true)
        XCTAssertNil(response.pastReleaseLimit)
        XCTAssertNil(response.dataAsOf)
    }

    func testHomeCacheSnapshotRoundTripKeepsDataAsOfAndReadsOldSnapshots() throws {
        let userID = UUID()
        let asOf = MarketDataAsOf(asOf: "2026-12-22T00:30:00.000Z", isStale: false, staleAfterHours: 13)
        let snapshot = HomeCacheSnapshot(
            formatVersion: HomeCacheSnapshot.currentFormatVersion, userID: userID, date: "2026-12-22", timezone: "Asia/Tokyo",
            plan: "PRO", savedAt: now, events: [], majorFx: [], speeches: [], speechesStatus: nil, favorites: [], dataAsOf: asOf
        )
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(HomeCacheSnapshot.self, from: data).dataAsOf, asOf)

        // 鮮度が入る前の保存(キーなし)も読める。
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "dataAsOf")
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(HomeCacheSnapshot.self, from: old).dataAsOf)
    }
}
