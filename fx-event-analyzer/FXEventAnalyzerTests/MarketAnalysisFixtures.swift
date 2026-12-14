import Foundation
@testable import FXEventAnalyzer

/// 『市場分析』のテスト用の固定 JSON(`GET /market-analysis/pairs/{symbol}` の応答の形。値はすべて架空)。
enum MarketFixtures {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try decoder().decode(T.self, from: Data(json.utf8))
    }

    static func missing(_ code: String, _ message: String = "msg") -> String {
        #"{"status":"MISSING","reason":{"code":"\#(code)","message":"\#(message)"}}"#
    }

    static func available(_ data: String) -> String {
        #"{"status":"AVAILABLE","data":\#(data)}"#
    }

    static func provenance(
        source: String = "出所A", asOf: String, stale: Bool = false, attribution: String = "null"
    ) -> String {
        #"{"source_name":"\#(source)","source_url":"https://example.invalid/s","as_of":"\#(asOf)","fetched_at":"2026-12-13T00:00:00.000Z","is_estimate":false,"is_stale":\#(stale),"attribution":\#(attribution)}"#
    }

    static let range375_400 = #"{"kind":"RANGE","lower_percent":3.75,"upper_percent":4}"#
    static let range400_425 = #"{"kind":"RANGE","lower_percent":4,"upper_percent":4.25}"#
    static let point050 = #"{"kind":"POINT","percent":0.5}"#
    static let point030 = #"{"kind":"POINT","percent":0.3}"#

    static func policyPoint(_ value: String, effective: String, stale: Bool = false, attribution: String = "null") -> String {
        #"{"effective_on":"\#(effective)","value":\#(value),"provenance":\#(provenance(asOf: effective, stale: stale, attribution: attribution))}"#
    }

    static func macroRow(key: String, label: String, code: String?, reading: String) -> String {
        let codeText = code.map { "\"\($0)\"" } ?? "null"
        return #"{"key":"\#(key)","label":"\#(label)","indicator_code":\#(codeText),"reading":\#(reading)}"#
    }

    static func macroReading(value: Double, previous: String, change: String, period: String? = "2026-10") -> String {
        let periodText = period.map { "\"\($0)\"" } ?? "null"
        return #"{"unit":"%","value":\#(value),"released_at":"2026-11-13T13:30:00.000Z","reference_period":\#(periodText),"previous":\#(previous),"change":\#(change),"provenance":\#(provenance(asOf: "2026-11-13T13:30:00.000Z"))}"#
    }

    static let changeUp = available(#"{"absolute":0.1,"direction":"UP","is_derived":true}"#)

    static let ecbAttribution =
        #"{"source":"欧州中央銀行(ECB)","source_url":"https://www.ecb.europa.eu","notice":"この情報は ECB のウェブサイトで無料で入手できます。"}"#

    /// 米国: FOMC のレンジ(DECISIONS)。履歴 2 点 + 閲覧範囲外 3 件。経済指標は AVAILABLE と各欠損コード。
    static var usSection: String {
        let current = policyPoint(range375_400, effective: "2026-10-30")
        let older = policyPoint(range400_425, effective: "2026-09-18")
        let change = #"{"effective_on":"2026-10-30","direction":"CUT","from":\#(range400_425),"to":\#(range375_400),"is_derived":true,"provenance":\#(provenance(asOf: "2026-10-30"))}"#
        let meeting = #"{"release_at":"2026-12-10T19:00:00.000Z","release_precision":"EXACT","is_provisional":false,"meeting":null,"days_until":3,"provenance":\#(provenance(asOf: "2026-12-10T19:00:00.000Z"))}"#
        let macro = [
            macroRow(key: "CPI", label: "CPI", code: "US_CPI",
                     reading: available(macroReading(value: 3.0, previous: available("2.9"), change: changeUp))),
            macroRow(key: "CORE_CPI", label: "コアCPI", code: "US_CORE_CPI",
                     reading: available(macroReading(value: 3.2, previous: missing("INSUFFICIENT_HISTORY"),
                                                      change: missing("INSUFFICIENT_HISTORY"), period: nil))),
            macroRow(key: "PCE", label: "PCE", code: nil, reading: missing("INDICATOR_NOT_REGISTERED")),
            macroRow(key: "UNEMPLOYMENT", label: "失業率", code: "US_UNEMPLOYMENT_RATE", reading: missing("NO_RELEASE_YET")),
            macroRow(key: "EMPLOYMENT", label: "非農業部門雇用者数", code: "US_NFP", reading: missing("VALUE_NOT_PUBLISHED")),
            macroRow(key: "GDP", label: "GDP", code: nil, reading: missing("PLAN_LOCKED")),
        ].joined(separator: ",")
        return #"{"region":"US","currency":"USD","central_bank":"米連邦準備制度理事会(FRB)","policy_rate":{"label":"FF金利誘導目標レンジ(FOMC)","rate_type":"TARGET_RANGE","history_kind":"DECISIONS","note":null,"current":\#(available(current)),"last_change":\#(available(change)),"history":\#(available(#"{"points":[\#(current),\#(older)],"locked_older_count":3}"#)),"next_meeting":\#(available(meeting))},"macro":[\#(macro)]}"#
    }

    /// 日本: 基準貸付利率(POINT・CHANGES・note つき)。取り込みが古い(is_stale)。次回会合は期間つき。
    static var jpSection: String {
        let current = policyPoint(point050, effective: "2025-01-24", stale: true)
        let meeting = #"{"release_at":"2026-12-19T03:00:00.000Z","release_precision":"DATE_ONLY","is_provisional":true,"meeting":{"start_date":"2026-12-18","end_date":"2026-12-19"},"days_until":12,"provenance":\#(provenance(source: "日本銀行", asOf: "2026-12-19T03:00:00.000Z"))}"#
        let change = #"{"effective_on":"2025-01-24","direction":"HIKE","from":\#(point030),"to":\#(point050),"is_derived":true,"provenance":\#(provenance(asOf: "2025-01-24", stale: true))}"#
        let macro = [
            macroRow(key: "CPI", label: "CPI", code: "JP_CPI", reading: missing("NOT_INGESTED")),
            macroRow(key: "PCE", label: "PCE", code: nil, reading: missing("INDICATOR_NOT_REGISTERED")),
            macroRow(key: "UNEMPLOYMENT", label: "失業率", code: nil, reading: missing("INDICATOR_NOT_REGISTERED")),
            macroRow(key: "GDP", label: "GDP", code: nil, reading: missing("INDICATOR_NOT_REGISTERED")),
        ].joined(separator: ",")
        return #"{"region":"JP","currency":"JPY","central_bank":"日本銀行(BOJ)","policy_rate":{"label":"基準貸付利率(日銀)","rate_type":"BASIC_LOAN_RATE","history_kind":"CHANGES","note":"日銀の政策金利(無担保コールレート)ではありません。","current":\#(available(current)),"last_change":\#(available(change)),"history":\#(available(#"{"points":[\#(current)],"locked_older_count":0}"#)),"next_meeting":\#(available(meeting))},"macro":[\#(macro)]}"#
    }

    /// ユーロ圏: ECB の預金ファシリティ金利。ECB の出典・告知つき。会合は予定なし。履歴は読み取り失敗。
    static var euSection: String {
        let current = policyPoint(point030, effective: "2026-06-11", attribution: ecbAttribution)
        let macro = [
            macroRow(key: "CPI", label: "HICP", code: "EU_HICP", reading: missing("TEMPORARILY_UNAVAILABLE")),
        ].joined(separator: ",")
        return #"{"region":"EU","currency":"EUR","central_bank":"欧州中央銀行(ECB)","policy_rate":{"label":"ECB預金ファシリティ金利","rate_type":"DFR","history_kind":"CHANGES","note":null,"current":\#(available(current)),"last_change":\#(missing("AMBIGUOUS_DIRECTION")),"history":\#(missing("TEMPORARILY_UNAVAILABLE")),"next_meeting":\#(missing("NO_SCHEDULED_MEETING"))},"macro":[\#(macro)]}"#
    }

    static func response(symbol: String, base: String, quote: String, countries: [String], extraKey: String = #","future_key":{"x":1}"#) -> String {
        #"{"data":{"pair":{"symbol":"\#(symbol)","base_currency":"\#(base)","quote_currency":"\#(quote)"},"countries":[\#(countries.joined(separator: ","))],"meta":{"generated_at":"2026-12-07T00:00:00.000Z","contains_estimates":false,"contains_probabilities":false,"contains_ai_generated_text":false,"contains_price_derived_values":false,"plan":"FREE"},"cache":{"client_max_age_seconds":300,"server_ttl_seconds":60}\#(extraKey)}}"#
    }

    static var usdjpy: String { response(symbol: "USDJPY", base: "USD", quote: "JPY", countries: [usSection, jpSection]) }
    static var eurjpy: String { response(symbol: "EURJPY", base: "EUR", quote: "JPY", countries: [euSection, jpSection]) }

    static func comparison(_ json: String) throws -> MarketComparison {
        try decode(MarketAnalysisResponse.self, json).data
    }
}
