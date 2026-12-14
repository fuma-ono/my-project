import Foundation
@testable import FXEventAnalyzer

/// 『市場分析』のテスト用の固定 JSON と、パス+クエリで応答を切り替えるスタブ。値はすべて架空(実データではない)。
enum MarketFixtures {
    static let meta = #"{"page":1,"limit":100,"total":1,"has_next":false}"#

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func date(_ iso: String) -> Date {
        BackendDate.parse(iso) ?? Date(timeIntervalSince1970: 0)
    }

    static func indicatorRow(
        id: String,
        code: String,
        country: String,
        currency: String,
        name: String = "指標",
        unit: String? = "%",
        source: String? = "出所A",
        nextEventId: String? = nil,
        nextRelease: String? = nil
    ) -> String {
        var fields = [
            #""id":"\#(id)""#, #""code":"\#(code)""#, #""name":"\#(name)""#,
            #""country_code":"\#(country)""#, #""currency_code":"\#(currency)""#,
            #""importance":"HIGH""#, #""frequency":"MONTHLY""#, #""favorable_direction":"NEUTRAL""#,
        ]
        if let unit { fields.append(#""unit":"\#(unit)""#) }
        if let source { fields.append(#""source":"\#(source)","source_url":"https://example.invalid/\#(code)""#) }
        if let nextEventId { fields.append(#""next_event_id":"\#(nextEventId)""#) }
        if let nextRelease { fields.append(#""next_release_datetime":"\#(nextRelease)""#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    static func indicatorsList(_ rows: [String]) -> String {
        #"{"data":["# + rows.joined(separator: ",") + #"],"meta":"# + meta + "}"
    }

    static func eventRow(
        id: String,
        release: String,
        actual: Double?,
        previous: Double?,
        locked: Bool = false,
        previousLocked: Bool = false,
        decimals: Int? = nil
    ) -> String {
        func number(_ value: Double?) -> String { value.map { String($0) } ?? "null" }
        var text = #"{"event_id":"\#(id)","release_datetime":"\#(release)","status":"RELEASED","data_status":"READY","forecast":null,"actual":\#(number(actual)),"previous":\#(number(previous)),"surprise":null,"surprise_direction":null"#
        if locked { text += #","locked":true,"required_plan":"PRO""# }
        if previousLocked { text += #","previous_locked":true"# }
        if let decimals { text += #","value_decimals":\#(decimals)"# }
        return text + "}"
    }

    static func eventsList(_ rows: [String]) -> String {
        #"{"data":["# + rows.joined(separator: ",") + #"],"meta":"# + meta + "}"
    }

    /// `extra` は `event` オブジェクトに足す項目(`,"policy_rate":{...}` のように先頭にカンマ)。
    static func eventDetail(id: String, release: String, extra: String = "") -> String {
        #"{"event":{"id":"\#(id)","indicator_id":"i","indicator_name":"x","country_code":"US","currency_code":"USD","release_datetime":"\#(release)","release_datetime_precision":"EXACT","importance":"HIGH","status":"RELEASED","data_status":"READY","revision_status":"NONE"\#(extra)},"snapshot":null,"analysis":{"surprise":null,"surprise_direction":null},"explanation":null,"related_fx_pairs":[],"available_timeframes":[]}"#
    }

    static func policyRateExtra(lower: Double, upper: Double, effective: String) -> String {
        #","policy_rate":{"target_range_lower":\#(lower),"target_range_upper":\#(upper),"effective_date":"\#(effective)"},"attribution":{"source":"FRB","source_url":"https://www.federalreserve.gov","notice":null}"#
    }

    static func meetingExtra(start: String, end: String) -> String {
        #","meeting":{"start_date":"\#(start)","end_date":"\#(end)","source_url":"https://example.invalid/meeting","source_name":"日本銀行"}"#
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try decoder().decode(T.self, from: Data(json.utf8))
    }

    static func point(_ id: String, _ lower: Double, _ upper: Double, effective: String) -> PolicyRatePoint {
        PolicyRatePoint(eventId: id, lowerPercent: lower, upperPercent: upper, effectiveDate: effective, announcedAt: date("2026-01-01T00:00:00Z"))
    }
}

/// パス(+クエリ)で応答を返すスタブ。`MockAPIClient` はパスだけで引くため、同じ `indicators` を国別に呼ぶ本機能では使えない。
final class StubMarketAPIClient: APIClient {
    enum Reply {
        case json(String)
        case failure(Error)
    }

    /// キーは `path` または `path?k=v&k=v`(クエリは名前順)。完全一致を先に、無ければパスだけで引く。
    var replies: [String: Reply] = [:]
    private(set) var requested: [String] = []
    private let lock = NSLock()

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let query = endpoint.queryItems.sorted { $0.name < $1.name }.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        let full = query.isEmpty ? endpoint.path : "\(endpoint.path)?\(query)"
        lock.lock()
        requested.append(full)
        let reply = replies[full] ?? replies[endpoint.path]
        lock.unlock()
        switch reply {
        case .json(let text)?:
            do {
                return try MarketFixtures.decoder().decode(T.self, from: Data(text.utf8))
            } catch {
                throw APIError.decoding("\(error)")
            }
        case .failure(let error)?:
            throw error
        case nil:
            throw APIError.server(code: .notFound, message: "stub: no reply for \(full)", httpStatus: 404)
        }
    }
}
