import XCTest
@testable import FXEventAnalyzer

/// 指標一覧・指標詳細・発表の一覧・要人発言一覧の鮮度表示(`data_as_of`、api-design v1.51):
/// キーあり・キーなし(古いBackend)のデコードと、ViewModelが応答の値を保持すること。
@MainActor
final class ScreenDataFreshnessTests: XCTestCase {
    private let jst = TimeZone(identifier: "Asia/Tokyo")!
    private let now = BackendDate.parse("2026-12-22T12:00:00.000Z")!

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    private static let meta = #""meta":{"page":1,"limit":100,"total":0,"has_next":false}"#
    private static let fresh = #","data_as_of":{"as_of":"2026-12-22T00:30:00.000Z","is_stale":false,"stale_after_hours":13,"jobs":[]}"#
    private static let nullStale = #","data_as_of":{"as_of":null,"is_stale":true,"stale_after_hours":13,"jobs":[]}"#

    private func indicatorDetailJSON(_ extra: String) -> Data {
        Data(#"""
        {"indicator":{"id":"10000000-0000-0000-0000-000000000001","code":"US_CPI","name":"US CPI","country_code":"US",
        "currency_code":"USD","importance":"HIGH","description":null,"frequency":"MONTHLY","unit":"%","source":null,
        "source_url":null,"favorable_direction":"HIGHER_IS_POSITIVE"},"related_fx_pairs":[]\#(extra)}
        """#.utf8)
    }

    func testIndicatorsListDecodesDataAsOf() throws {
        let response = try decoder().decode(IndicatorsListResponse.self, from: Data(#"{"data":[],\#(Self.meta)\#(Self.fresh)}"#.utf8))
        XCTAssertEqual(response.dataAsOf?.asOf, "2026-12-22T00:30:00.000Z")
        XCTAssertEqual(MarketAnalysisFormat.freshness(response.dataAsOf, now: now, timeZone: jst)?.lastUpdatedText, "最終更新 12/22 09:30")
    }

    func testIndicatorsListMissingKeyIsNil() throws {
        let response = try decoder().decode(IndicatorsListResponse.self, from: Data(#"{"data":[],\#(Self.meta)}"#.utf8))
        XCTAssertNil(response.dataAsOf)
        XCTAssertNil(MarketAnalysisFormat.freshness(response.dataAsOf, now: now, timeZone: jst))
    }

    func testIndicatorDetailDecodesWithAndWithoutDataAsOf() throws {
        XCTAssertEqual(try decoder().decode(IndicatorDetailResponse.self, from: indicatorDetailJSON(Self.fresh)).dataAsOf?.isStale, false)
        XCTAssertNil(try decoder().decode(IndicatorDetailResponse.self, from: indicatorDetailJSON("")).dataAsOf)
    }

    func testIndicatorEventsListDecodesWithAndWithoutDataAsOf() throws {
        let with = try decoder().decode(IndicatorEventsListResponse.self, from: Data(#"{"data":[],\#(Self.meta)\#(Self.nullStale)}"#.utf8))
        let freshness = MarketAnalysisFormat.freshness(with.dataAsOf, now: now, timeZone: jst)
        XCTAssertNil(freshness?.lastUpdatedText)
        XCTAssertEqual(freshness?.isStale, true)
        XCTAssertNil(try decoder().decode(IndicatorEventsListResponse.self, from: Data(#"{"data":[],\#(Self.meta)}"#.utf8)).dataAsOf)
    }

    func testSpeechListDecodesWithAndWithoutDataAsOf() throws {
        XCTAssertEqual(try decoder().decode(SpeechListResponse.self, from: Data(#"{"data":[]\#(Self.fresh)}"#.utf8)).dataAsOf?.asOf,
                       "2026-12-22T00:30:00.000Z")
        XCTAssertNil(try decoder().decode(SpeechListResponse.self, from: Data(#"{"data":[]}"#.utf8)).dataAsOf)
    }

    func testIndicatorsViewModelKeepsDataAsOf() async throws {
        let apiClient = MockAPIClient()
        let response = try decoder().decode(IndicatorsListResponse.self, from: Data(#"{"data":[],\#(Self.meta)\#(Self.fresh)}"#.utf8))
        apiClient.result = .success(response)
        let viewModel = IndicatorsViewModel(apiClient: apiClient)
        XCTAssertNil(viewModel.dataAsOf)
        viewModel.load()
        for _ in 0..<50 where viewModel.dataAsOf == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(viewModel.dataAsOf?.asOf, "2026-12-22T00:30:00.000Z")
    }
}
