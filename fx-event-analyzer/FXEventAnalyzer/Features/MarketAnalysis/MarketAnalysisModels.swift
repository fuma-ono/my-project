import Foundation

// 『市場分析』(2 か国のファンダメンタルズ・政策金利の比較)のモデル。
// `GET /api/v1/market-analysis/pairs/{symbol}`(1 ペア 1 回)の応答をそのまま Decodable にしたもの。
// 価格由来・確率・AI・推定値は、型にも含めない(応答も含まない。meta の `contains_*` は常に false)。
// 欠損は 0 や空文字で埋めず、`MarketField.missing(理由コード)` で表す。
// 未知のキーは無視し、未知の理由コード・読めない項目は `.unknown` / 欠損として扱う(画面を壊さない)。

/// 比較の対象にする国・地域(米・日・欧・英・豪・加)。
enum MarketRegion: String, CaseIterable, Equatable {
    case us = "US"
    case jp = "JP"
    case eu = "EU"
    case gb = "GB"
    case au = "AU"
    case ca = "CA"

    var currencyCode: String {
        switch self {
        case .us: return "USD"
        case .jp: return "JPY"
        case .eu: return "EUR"
        case .gb: return "GBP"
        case .au: return "AUD"
        case .ca: return "CAD"
        }
    }

    var displayName: String {
        switch self {
        case .us: return "米国"
        case .jp: return "日本"
        case .eu: return "ユーロ圏"
        case .gb: return "英国"
        case .au: return "豪州"
        case .ca: return "カナダ"
        }
    }

    /// 会合の日付を現地の日付で見せるタイムゾーン。
    var timeZoneIdentifier: String {
        switch self {
        case .us: return "America/New_York"
        case .jp: return "Asia/Tokyo"
        case .eu: return "Europe/Frankfurt"
        case .gb: return "Europe/London"
        case .au: return "Australia/Sydney"
        case .ca: return "America/Toronto"
        }
    }

    static func region(forCurrency code: String) -> MarketRegion? {
        allCases.first { $0.currencyCode == code }
    }
}

// MARK: - 欠損の理由

/// 値が無い理由のコード(backend の `MissingReasonCode`)。未知のコードは `.unknown`(将来の追加で壊れない)。
enum MarketMissingCode: Equatable, Hashable {
    case indicatorNotRegistered
    case notIngested
    case noReleaseYet
    case valueNotPublished
    case insufficientHistory
    case ambiguousDirection
    case noScheduledMeeting
    case planLocked
    case temporarilyUnavailable
    case unknown(String)

    static let knownCases: [MarketMissingCode] = [
        .indicatorNotRegistered, .notIngested, .noReleaseYet, .valueNotPublished, .insufficientHistory,
        .ambiguousDirection, .noScheduledMeeting, .planLocked, .temporarilyUnavailable,
    ]

    init(raw: String) {
        switch raw {
        case "INDICATOR_NOT_REGISTERED": self = .indicatorNotRegistered
        case "NOT_INGESTED": self = .notIngested
        case "NO_RELEASE_YET": self = .noReleaseYet
        case "VALUE_NOT_PUBLISHED": self = .valueNotPublished
        case "INSUFFICIENT_HISTORY": self = .insufficientHistory
        case "AMBIGUOUS_DIRECTION": self = .ambiguousDirection
        case "NO_SCHEDULED_MEETING": self = .noScheduledMeeting
        case "PLAN_LOCKED": self = .planLocked
        case "TEMPORARILY_UNAVAILABLE": self = .temporarilyUnavailable
        default: self = .unknown(raw)
        }
    }
}

struct MarketMissingReason: Decodable, Equatable {
    let code: MarketMissingCode
    /// backend の説明文(日本語)。表示は `MarketAnalysisText.missingText` が、コードごとの文言を優先する。
    let message: String

    init(code: MarketMissingCode, message: String = "") {
        self.code = code
        self.message = message
    }

    private enum CodingKeys: String, CodingKey { case code, message }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? container.decode(String.self, forKey: .code)) ?? ""
        self.code = MarketMissingCode(raw: raw)
        self.message = (try? container.decode(String.self, forKey: .message)) ?? ""
    }
}

/// 値があるか、無い(理由つき)か。`{status:'AVAILABLE',data}` / `{status:'MISSING',reason}`。
/// 読めない項目(未知の status・data の形が違う)は、その項目だけ欠損にする(0 で埋めない・全体は壊さない)。
enum MarketField<Value: Decodable & Equatable>: Decodable, Equatable {
    case available(Value)
    case missing(MarketMissingReason)

    var value: Value? {
        if case .available(let value) = self { return value }
        return nil
    }

    var missingReason: MarketMissingReason? {
        if case .missing(let reason) = self { return reason }
        return nil
    }

    var isAvailable: Bool { value != nil }

    private enum CodingKeys: String, CodingKey { case status, data, reason }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = try? container.decode(String.self, forKey: .status)
        if status == "AVAILABLE", let data = try? container.decode(Value.self, forKey: .data) {
            self = .available(data)
        } else if status == "MISSING", let reason = try? container.decode(MarketMissingReason.self, forKey: .reason) {
            self = .missing(reason)
        } else {
            self = .missing(MarketMissingReason(code: .unknown("UNDECODABLE")))
        }
    }
}

// MARK: - 出所

/// 取得元の規約が求める出典・告知(`provenance.attribution`)。ECB など。
struct MarketAttribution: Decodable, Equatable {
    let source: String
    let sourceUrl: String?
    /// 告知文。nil = 告知の義務なし(出典の表示だけ)。
    let notice: String?

    private enum CodingKeys: String, CodingKey { case source, sourceUrl = "source_url", notice }
}

struct MarketProvenance: Decodable, Equatable {
    let sourceName: String
    let sourceUrl: String?
    /// その値が指す日付(政策金利 = 有効日 YYYY-MM-DD、指標 = 発表日時 ISO、会合 = 公表日時 ISO)。
    let asOf: String
    let fetchedAt: String?
    /// 推定値か。backend は常に false。true が来たら画面に「推定」と明示する。
    let isEstimate: Bool
    /// 取り込みが古い(72 時間超)。
    let isStale: Bool
    let attribution: MarketAttribution?

    private enum CodingKeys: String, CodingKey {
        case sourceName = "source_name", sourceUrl = "source_url", asOf = "as_of", fetchedAt = "fetched_at"
        case isEstimate = "is_estimate", isStale = "is_stale", attribution
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceName = try c.decode(String.self, forKey: .sourceName)
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        asOf = try c.decode(String.self, forKey: .asOf)
        fetchedAt = try c.decodeIfPresent(String.self, forKey: .fetchedAt)
        isEstimate = (try? c.decode(Bool.self, forKey: .isEstimate)) ?? false
        isStale = (try? c.decode(Bool.self, forKey: .isStale)) ?? false
        attribution = try? c.decodeIfPresent(MarketAttribution.self, forKey: .attribution)
    }

    init(sourceName: String, sourceUrl: String? = nil, asOf: String, fetchedAt: String? = nil,
         isEstimate: Bool = false, isStale: Bool = false, attribution: MarketAttribution? = nil) {
        self.sourceName = sourceName
        self.sourceUrl = sourceUrl
        self.asOf = asOf
        self.fetchedAt = fetchedAt
        self.isEstimate = isEstimate
        self.isStale = isStale
        self.attribution = attribution
    }
}

// MARK: - 政策金利

/// 政策金利の値。FOMC は誘導目標レンジ(RANGE。下限・上限を 1 つにまとめない)、日銀・ECB は 1 点(POINT)。
enum MarketPolicyValue: Decodable, Equatable {
    case point(percent: Double)
    case range(lower: Double, upper: Double)

    private enum CodingKeys: String, CodingKey { case kind, percent, lowerPercent = "lower_percent", upperPercent = "upper_percent" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "POINT":
            self = .point(percent: try c.decode(Double.self, forKey: .percent))
        case "RANGE":
            self = .range(lower: try c.decode(Double.self, forKey: .lowerPercent), upper: try c.decode(Double.self, forKey: .upperPercent))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown policy value kind: \(other)")
        }
    }
}

struct MarketPolicyPoint: Decodable, Equatable {
    let effectiveOn: String
    let value: MarketPolicyValue
    let provenance: MarketProvenance

    private enum CodingKeys: String, CodingKey { case effectiveOn = "effective_on", value, provenance }
}

enum MarketPolicyDirection: Equatable {
    case hike
    case cut
    case unknown(String)
}

struct MarketPolicyChange: Decodable, Equatable {
    let effectiveOn: String
    let direction: MarketPolicyDirection
    let from: MarketPolicyValue
    let to: MarketPolicyValue
    let provenance: MarketProvenance

    private enum CodingKeys: String, CodingKey { case effectiveOn = "effective_on", direction, from, to, provenance }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        effectiveOn = try c.decode(String.self, forKey: .effectiveOn)
        switch try c.decode(String.self, forKey: .direction) {
        case "HIKE": direction = .hike
        case "CUT": direction = .cut
        case let other: direction = .unknown(other)
        }
        from = try c.decode(MarketPolicyValue.self, forKey: .from)
        to = try c.decode(MarketPolicyValue.self, forKey: .to)
        provenance = try c.decode(MarketProvenance.self, forKey: .provenance)
    }
}

struct MarketPolicyHistory: Decodable, Equatable {
    /// 新しい順。
    let points: [MarketPolicyPoint]
    /// 無料プランの閲覧範囲の外で、値を出していない古い点の数。
    let lockedOlderCount: Int

    private enum CodingKeys: String, CodingKey { case points, lockedOlderCount = "locked_older_count" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decode([MarketPolicyPoint].self, forKey: .points)
        lockedOlderCount = (try? c.decode(Int.self, forKey: .lockedOlderCount)) ?? 0
    }
}

struct MarketMeetingPeriod: Decodable, Equatable {
    let startDate: String
    let endDate: String

    private enum CodingKeys: String, CodingKey { case startDate = "start_date", endDate = "end_date" }
}

struct MarketNextMeeting: Decodable, Equatable {
    /// 決定の公表の予定(ISO)。
    let releaseAt: String
    /// `DATE_ONLY` なら日付だけが公式(時刻は基準値)。
    let releasePrecision: String
    let isProvisional: Bool
    /// 日銀・ECB の会合期間(現地の日付)。FOMC は nil。
    let meeting: MarketMeetingPeriod?
    let daysUntil: Int
    let provenance: MarketProvenance

    private enum CodingKeys: String, CodingKey {
        case releaseAt = "release_at", releasePrecision = "release_precision", isProvisional = "is_provisional"
        case meeting, daysUntil = "days_until", provenance
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        releaseAt = try c.decode(String.self, forKey: .releaseAt)
        releasePrecision = (try? c.decode(String.self, forKey: .releasePrecision)) ?? ""
        isProvisional = (try? c.decode(Bool.self, forKey: .isProvisional)) ?? false
        meeting = try? c.decodeIfPresent(MarketMeetingPeriod.self, forKey: .meeting)
        daysUntil = try c.decode(Int.self, forKey: .daysUntil)
        provenance = try c.decode(MarketProvenance.self, forKey: .provenance)
    }
}

struct MarketPolicySection: Decodable, Equatable {
    /// 表示名(例 `基準貸付利率(日銀)`)。公式名のまま出す(言い換え・推定をしない)。
    let label: String
    let rateType: String
    /// `DECISIONS`(会合ごとの決定。FOMC)/ `CHANGES`(値が変わった日だけ。日銀・ECB)。
    let historyKind: String
    /// 注記(日銀: 無担保コールレートの誘導目標ではない、など)。
    let note: String?
    let current: MarketField<MarketPolicyPoint>
    let lastChange: MarketField<MarketPolicyChange>
    let history: MarketField<MarketPolicyHistory>
    let nextMeeting: MarketField<MarketNextMeeting>

    private enum CodingKeys: String, CodingKey {
        case label, rateType = "rate_type", historyKind = "history_kind", note
        case current, lastChange = "last_change", history, nextMeeting = "next_meeting"
    }
}

// MARK: - 経済指標

enum MarketChangeDirection: Equatable {
    case up
    case flat
    case down
    case unknown(String)
}

struct MarketMacroChange: Decodable, Equatable {
    let absolute: Double
    let direction: MarketChangeDirection

    private enum CodingKeys: String, CodingKey { case absolute, direction }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        absolute = try c.decode(Double.self, forKey: .absolute)
        switch try c.decode(String.self, forKey: .direction) {
        case "UP": direction = .up
        case "DOWN": direction = .down
        case "FLAT": direction = .flat
        case let other: direction = .unknown(other)
        }
    }
}

/// `Field<number>` の中身用(Decodable なプリミティブ)。
struct MarketNumber: Decodable, Equatable {
    let value: Double

    init(_ value: Double) { self.value = value }

    init(from decoder: Decoder) throws {
        value = try decoder.singleValueContainer().decode(Double.self)
    }
}

struct MarketMacroReading: Decodable, Equatable {
    let unit: String?
    let value: Double
    let releasedAt: String
    /// 対象期間(例 `2026-10`)。取得元が持つときだけ。
    let referencePeriod: String?
    let previous: MarketField<MarketNumber>
    let change: MarketField<MarketMacroChange>
    let provenance: MarketProvenance

    private enum CodingKeys: String, CodingKey {
        case unit, value, releasedAt = "released_at", referencePeriod = "reference_period", previous, change, provenance
    }
}

/// 経済指標の次回の発表予定(economic_events の予定の日時だけ。予想値ではない)。
struct MarketNextRelease: Decodable, Equatable {
    /// ISO(UTC)。
    let releaseAt: String
    /// `DATE_ONLY` なら日付だけが公式(時刻は基準値)。
    let releasePrecision: String
    let isProvisional: Bool

    private enum CodingKeys: String, CodingKey {
        case releaseAt = "release_at", releasePrecision = "release_precision", isProvisional = "is_provisional"
    }

    init(releaseAt: String, releasePrecision: String = "EXACT", isProvisional: Bool = false) {
        self.releaseAt = releaseAt
        self.releasePrecision = releasePrecision
        self.isProvisional = isProvisional
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        releaseAt = try c.decode(String.self, forKey: .releaseAt)
        releasePrecision = (try? c.decode(String.self, forKey: .releasePrecision)) ?? ""
        isProvisional = (try? c.decode(Bool.self, forKey: .isProvisional)) ?? false
    }
}

struct MarketMacroRow: Decodable, Equatable {
    let key: String
    let label: String
    let indicatorCode: String?
    let reading: MarketField<MarketMacroReading>
    /// 次回の発表予定。古い応答(キーなし)は「予定なし」として扱う。
    let nextRelease: MarketField<MarketNextRelease>

    private enum CodingKeys: String, CodingKey {
        case key, label, indicatorCode = "indicator_code", reading, nextRelease = "next_release"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decode(String.self, forKey: .label)
        indicatorCode = try c.decodeIfPresent(String.self, forKey: .indicatorCode)
        reading = try c.decode(MarketField<MarketMacroReading>.self, forKey: .reading)
        nextRelease = (try? c.decodeIfPresent(MarketField<MarketNextRelease>.self, forKey: .nextRelease))
            ?? .missing(MarketMissingReason(code: .noScheduledMeeting))
    }

    /// 欠損の理由が「指標が未登録」「取り込み前」のどちらか(まとめて「準備中の指標」に出す対象)。
    var isPreparing: Bool {
        guard let code = reading.missingReason?.code else { return false }
        return code == .indicatorNotRegistered || code == .notIngested
    }
}

// MARK: - 1 か国分・2 か国の比較

struct MarketCountrySection: Decodable, Equatable {
    /// `US` / `JP` / `EU` / `GB` / `AU` / `CA`(将来の追加で未知の値が来ても読める)。
    let region: String
    let currency: String
    let centralBank: String
    let policyRate: MarketPolicySection
    let macro: [MarketMacroRow]

    private enum CodingKeys: String, CodingKey { case region, currency, centralBank = "central_bank", policyRate = "policy_rate", macro }

    var knownRegion: MarketRegion? { MarketRegion(rawValue: region) }
    var displayName: String { knownRegion?.displayName ?? region }
    var timeZone: TimeZone { TimeZone(identifier: knownRegion?.timeZoneIdentifier ?? "") ?? TimeZone(secondsFromGMT: 0) ?? .current }

    /// この国の全出所(重複なし・出現順)。
    var provenances: [MarketProvenance] {
        var all: [MarketProvenance?] = [
            policyRate.current.value?.provenance,
            policyRate.lastChange.value?.provenance,
            policyRate.nextMeeting.value?.provenance,
        ]
        all.append(contentsOf: policyRate.history.value?.points.map { Optional($0.provenance) } ?? [])
        all.append(contentsOf: macro.map { $0.reading.value?.provenance })
        var seen: [String] = []
        var result: [MarketProvenance] = []
        for item in all.compactMap({ $0 }) {
            let key = item.sourceName + "|" + (item.attribution?.notice ?? "")
            if !seen.contains(key) {
                seen.append(key)
                result.append(item)
            }
        }
        return result
    }

    /// 欠損の理由すべて(前回値・変化・履歴・会合も含む)。
    var missingReasons: [MarketMissingReason] {
        var reasons: [MarketMissingReason?] = [
            policyRate.current.missingReason,
            policyRate.lastChange.missingReason,
            policyRate.history.missingReason,
            policyRate.nextMeeting.missingReason,
        ]
        for row in macro {
            reasons.append(row.reading.missingReason)
            if let reading = row.reading.value {
                reasons.append(reading.previous.missingReason)
                reasons.append(reading.change.missingReason)
            }
        }
        return reasons.compactMap { $0 }
    }

    /// 「準備中」の指標(未登録・取り込み前の欠損)。国ごとに 1 行にまとめて出す。
    var preparingMacro: [MarketMacroRow] { macro.filter { $0.isPreparing } }
    /// 準備中以外(値がある・発表待ち・履歴不足・プラン上限など、理由に意味があるもの)。
    var detailedMacro: [MarketMacroRow] { macro.filter { !$0.isPreparing } }

    /// 値がひとつでもあるか(前回値・変化だけでは数えない)。
    var hasAnyData: Bool {
        policyRate.current.isAvailable || policyRate.nextMeeting.isAvailable || macro.contains { $0.reading.isAvailable }
    }
}

struct MarketPairInfo: Decodable, Equatable {
    let symbol: String
    let baseCurrency: String
    let quoteCurrency: String

    private enum CodingKeys: String, CodingKey { case symbol, baseCurrency = "base_currency", quoteCurrency = "quote_currency" }
}

/// 取り込みの鮮度(`meta.data_as_of`。追加フィールド。キーが無い古い応答は nil = 「最終更新」を出さない)。
struct MarketDataAsOf: Decodable, Equatable {
    /// 関連ジョブの最後の成功のうち最も古い時刻(ISO)。nil = 未取得・不明。
    let asOf: String?
    let isStale: Bool
    /// この時間(h)を超えたら「更新が遅れています」。
    let staleAfterHours: Double

    static let defaultStaleAfterHours: Double = 13

    private enum CodingKeys: String, CodingKey { case asOf = "as_of", isStale = "is_stale", staleAfterHours = "stale_after_hours" }

    init(asOf: String?, isStale: Bool = false, staleAfterHours: Double = MarketDataAsOf.defaultStaleAfterHours) {
        self.asOf = asOf
        self.isStale = isStale
        self.staleAfterHours = staleAfterHours
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asOf = try? c.decodeIfPresent(String.self, forKey: .asOf)
        isStale = (try? c.decode(Bool.self, forKey: .isStale)) ?? false
        staleAfterHours = (try? c.decode(Double.self, forKey: .staleAfterHours)) ?? Self.defaultStaleAfterHours
    }
}

struct MarketMeta: Decodable, Equatable {
    let generatedAt: String?
    /// 鮮度。キーなし・読めない形は nil。
    let dataAsOf: MarketDataAsOf?
    let plan: String?
    let containsEstimates: Bool
    let containsProbabilities: Bool
    let containsAIGeneratedText: Bool
    let containsPriceDerivedValues: Bool

    private enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at", plan, dataAsOf = "data_as_of"
        case containsEstimates = "contains_estimates", containsProbabilities = "contains_probabilities"
        case containsAIGeneratedText = "contains_ai_generated_text", containsPriceDerivedValues = "contains_price_derived_values"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try? c.decodeIfPresent(String.self, forKey: .generatedAt)
        plan = try? c.decodeIfPresent(String.self, forKey: .plan)
        dataAsOf = try? c.decodeIfPresent(MarketDataAsOf.self, forKey: .dataAsOf)
        containsEstimates = (try? c.decode(Bool.self, forKey: .containsEstimates)) ?? false
        containsProbabilities = (try? c.decode(Bool.self, forKey: .containsProbabilities)) ?? false
        containsAIGeneratedText = (try? c.decode(Bool.self, forKey: .containsAIGeneratedText)) ?? false
        containsPriceDerivedValues = (try? c.decode(Bool.self, forKey: .containsPriceDerivedValues)) ?? false
    }
}

/// サーバーが示すキャッシュの目安(秒)。クライアントの再取得の間隔の参考。
struct MarketCacheHint: Decodable, Equatable {
    let clientMaxAgeSeconds: Int?
    let serverTtlSeconds: Int?

    private enum CodingKeys: String, CodingKey { case clientMaxAgeSeconds = "client_max_age_seconds", serverTtlSeconds = "server_ttl_seconds" }
}

struct MarketComparison: Decodable, Equatable {
    let pair: MarketPairInfo
    /// `[基軸通貨側, 決済通貨側]` の 2 か国。
    let countries: [MarketCountrySection]
    let meta: MarketMeta
    let cache: MarketCacheHint?

    var sections: [MarketCountrySection] { countries }
    var pairSymbol: String { pair.symbol }
    var hasAnyData: Bool { countries.contains { $0.hasAnyData } }
    /// 欠損が 1 つでもあるか(成功だが一部欠損あり、の判定)。
    var hasMissingData: Bool { countries.contains { !$0.missingReasons.isEmpty } }
    /// 一時的な読み取り失敗による欠損があるか(取り込みが無い欠損とは区別する)。
    var hasTemporaryFailures: Bool {
        countries.contains { $0.missingReasons.contains { $0.code == .temporarilyUnavailable } }
    }
}

/// 応答の外側(`{ "data": ... }`)。
struct MarketAnalysisResponse: Decodable, Equatable {
    let data: MarketComparison
}
