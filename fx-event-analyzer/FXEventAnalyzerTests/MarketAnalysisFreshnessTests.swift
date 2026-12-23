import XCTest
@testable import FXEventAnalyzer

/// 『市場分析』の鮮度表示(meta.data_as_of): 読み取り・整形・遅れの判定・キーなし。
final class MarketAnalysisFreshnessTests: XCTestCase {
    private let jst = TimeZone(identifier: "Asia/Tokyo")!
    private let now = BackendDate.parse("2026-12-22T12:00:00.000Z")!

    private func comparison(dataAsOf: String?) throws -> MarketComparison {
        var json = MarketFixtures.usdjpy
        if let dataAsOf {
            json = json.replacingOccurrences(of: #""plan":"FREE""#, with: #""plan":"FREE","data_as_of":\#(dataAsOf)"#)
        }
        return try MarketFixtures.comparison(json)
    }

    func testMissingFieldShowsNothing() throws {
        let meta = try comparison(dataAsOf: nil).meta
        XCTAssertNil(meta.dataAsOf)
        XCTAssertNil(MarketAnalysisFormat.freshness(meta.dataAsOf, now: now, timeZone: jst))
    }

    func testDecodesServerFieldsAndFormatsInUserTimeZone() throws {
        let meta = try comparison(dataAsOf: #"{"as_of":"2026-12-22T00:30:00.000Z","is_stale":false,"stale_after_hours":13,"jobs":[]}"#).meta
        let freshness = try XCTUnwrap(MarketAnalysisFormat.freshness(meta.dataAsOf, now: now, timeZone: jst))
        XCTAssertEqual(freshness.lastUpdatedText, "最終更新 12/22 09:30")
        XCTAssertFalse(freshness.isStale)
        let ny = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(MarketAnalysisFormat.freshness(meta.dataAsOf, now: now, timeZone: ny)?.lastUpdatedText, "最終更新 12/21 19:30")
    }

    func testStaleWhenServerSaysSo() {
        let f = MarketAnalysisFormat.freshness(MarketDataAsOf(asOf: "2026-12-22T11:00:00.000Z", isStale: true), now: now, timeZone: jst)
        XCTAssertEqual(f?.isStale, true)
    }

    func testStaleByLocalClockBeyondThreshold() {
        let old = MarketDataAsOf(asOf: "2026-12-21T22:00:00.000Z") // 14h before now
        XCTAssertEqual(MarketAnalysisFormat.freshness(old, now: now, timeZone: jst)?.isStale, true)
        let fresh = MarketDataAsOf(asOf: "2026-12-21T23:30:00.000Z") // 12.5h
        XCTAssertEqual(MarketAnalysisFormat.freshness(fresh, now: now, timeZone: jst)?.isStale, false)
    }

    func testNullAsOfWithStaleFlagShowsChipWithoutLine() throws {
        let meta = try comparison(dataAsOf: #"{"as_of":null,"is_stale":true}"#).meta
        let f = MarketAnalysisFormat.freshness(meta.dataAsOf, now: now, timeZone: jst)
        XCTAssertNil(f?.lastUpdatedText)
        XCTAssertEqual(f?.isStale, true)
        XCTAssertEqual(meta.dataAsOf?.staleAfterHours, 13)
    }

    func testMalformedFieldDoesNotBreakDecoding() throws {
        let meta = try comparison(dataAsOf: #""oops""#).meta
        XCTAssertNil(meta.dataAsOf)
        XCTAssertEqual(meta.plan, "FREE")
    }
}

