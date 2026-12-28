import Foundation

// 価格帯分析の実データ経路(`GET /api/v1/price-bands?pair=&timeframe=15m`)。
// サーバーの `PRICE_BAND_REAL_ENABLED`(かつ価格権利の台帳が確認済み)のときだけ使う。`GET /entitlements` の
// `price_band_real_enabled` が false の間は `MockPriceBandDataSource`(見本表示)のままで、この経路は呼ばれない。
// 価格帯は決定論的な統計推定(スイング高安のクラスタリング+発表の前後 2 時間の重み付け)で、AI/LLM は使っていない。

/// 発表の時刻(チャートに出す印)。
struct PriceBandEventMark: Equatable {
    let eventId: String
    let releaseAt: Date
    let importance: String?
    let name: String?
}

/// 発表前後の値動き(発表の 5 時間前から 5 時間後)。欠けた値は nil のまま(0 で埋めない)。
struct PriceBandEventReaction: Decodable, Equatable {
    let eventId: String
    let releaseAt: Date
    let prePrice: Double?
    let postHigh: Double?
    let postLow: Double?
    /// 発表後の高値と安値の差(pips)。
    let rangePips: Double?
    /// 発表前の価格から見た高値・安値(pips、安値は負)。
    let postHighPips: Double?
    let postLowPips: Double?
    let missingReasons: [String]

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case releaseAt = "release_at"
        case prePrice = "pre_price"
        case postHigh = "post_high"
        case postLow = "post_low"
        case rangePips = "range_pips"
        case postHighPips = "post_high_pips"
        case postLowPips = "post_low_pips"
        case missingReasons = "missing_reasons"
    }

    init(
        eventId: String, releaseAt: Date, prePrice: Double?, postHigh: Double?, postLow: Double?,
        rangePips: Double?, postHighPips: Double?, postLowPips: Double?, missingReasons: [String] = []
    ) {
        self.eventId = eventId
        self.releaseAt = releaseAt
        self.prePrice = prePrice
        self.postHigh = postHigh
        self.postLow = postLow
        self.rangePips = rangePips
        self.postHighPips = postHighPips
        self.postLowPips = postLowPips
        self.missingReasons = missingReasons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventId = try c.decode(String.self, forKey: .eventId)
        releaseAt = try c.decode(Date.self, forKey: .releaseAt)
        prePrice = try c.decodeIfPresent(Double.self, forKey: .prePrice)
        postHigh = try c.decodeIfPresent(Double.self, forKey: .postHigh)
        postLow = try c.decodeIfPresent(Double.self, forKey: .postLow)
        rangePips = try c.decodeIfPresent(Double.self, forKey: .rangePips)
        postHighPips = try c.decodeIfPresent(Double.self, forKey: .postHighPips)
        postLowPips = try c.decodeIfPresent(Double.self, forKey: .postLowPips)
        missingReasons = try c.decodeIfPresent([String].self, forKey: .missingReasons) ?? []
    }

    /// 欠けている理由コード → 利用者向けの 1 行。知らないコードは出さない。
    static func message(forMissingReason code: String) -> String? {
        switch code {
        case "NO_PRE_BARS": return "発表前の価格データがありません。"
        case "NO_POST_BARS": return "発表後の価格データがまだありません。"
        case "POST_WINDOW_INCOMPLETE": return "発表後 5 時間がまだ経っていません(途中までの値です)。"
        case "HAS_GAPS": return "この期間の価格データに欠けている区間があります。"
        default: return nil
        }
    }

    var messages: [String] {
        missingReasons.compactMap { Self.message(forMissingReason: $0) }
    }

    /// 発表前後の値動きとして表示できる値が 1 つでもあるか。
    var hasAnyValue: Bool { prePrice != nil || postHigh != nil || postLow != nil }
}

/// 過去の反応履歴 1 件(支持帯付近で反発・抵抗帯付近で反落)。サーバーが `reaction_history` を返したときだけ表示する
/// (2026-12 時点でバックエンドは未対応。additive な任意項目)。
struct PriceBandReactionHistoryItem: Decodable, Equatable {
    enum Kind: String, Equatable {
        case supportBounce = "SUPPORT_BOUNCE"
        case resistanceReject = "RESISTANCE_REJECT"
    }

    let date: Date
    /// 知らない種類は nil(表示しない)。
    let kind: Kind?
    let pips: Double

    enum CodingKeys: String, CodingKey { case date, kind, pips }

    init(date: Date, kind: Kind?, pips: Double) {
        self.date = date
        self.kind = kind
        self.pips = pips
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(Date.self, forKey: .date)
        kind = (try c.decodeIfPresent(String.self, forKey: .kind)).flatMap { Kind(rawValue: $0) }
        pips = try c.decode(Double.self, forKey: .pips)
    }
}

/// 1 回分の取得に付く補足(出どころ・時点・欠けている理由)。価格帯・足の数値は持たない。
struct PriceBandContext: Equatable {
    let asOf: Date?
    let method: String?
    let llmUsed: Bool?
    let missingReasons: [String]
    let events: [PriceBandEventMark]
    let lastBarTime: Date?
    /// 発表前後の値動き(新しい発表が先頭)。
    var eventReactions: [PriceBandEventReaction] = []
    /// 過去の反応履歴(任意。無ければ空で、カードを出さない)。
    var reactionHistory: [PriceBandReactionHistoryItem] = []

    /// 欠けている理由コード → 利用者向けの 1 行。知らないコードは出さない(コードのまま見せない)。
    static func message(forMissingReason code: String) -> String? {
        switch code {
        case "NO_BARS": return "15分足のデータがまだありません。"
        case "TOO_FEW_BARS": return "15分足の本数が足りないため、価格帯を推定できません。"
        case "ATR_UNAVAILABLE": return "値幅を計算できないため、価格帯を推定できません。"
        case "NO_EVENTS_IN_RANGE": return "この期間に対象の経済指標の発表がありません(発表前後の重み付けなし)。"
        case "NO_BARS_IN_EVENT_WINDOWS": return "発表の前後 2 時間の価格データがありません。"
        case "NO_SWING_CLUSTERS": return "繰り返し反応した価格帯が見つかりませんでした。"
        case "SOURCE_ROW_CAP_HIT": return "取得件数が上限に達したため、古い期間が含まれていません。"
        case "HAS_GAPS": return "価格データに欠けている区間があります。"
        case "STALE_DATA": return "価格データが古くなっています(取り込みが止まっている可能性があります)。"
        default: return nil
        }
    }

    var messages: [String] {
        missingReasons.compactMap { PriceBandContext.message(forMissingReason: $0) }
    }
}

/// データ源が取得ごとの補足を持っているときに準拠する(モックは持たない)。
protocol PriceBandContextProviding: AnyObject {
    var latestContext: PriceBandContext? { get }
}

// MARK: - 応答(Decodable)

struct PriceBandsResponse: Decodable, Equatable {
    let data: PriceBandsData
}

struct PriceBandsData: Decodable, Equatable {
    let fxPairId: String?
    let symbol: String?
    let timeframe: String?
    let asOf: Date?
    let candles: [TechnicalCandle]
    let events: [PriceBandsEvent]?
    let eventReactions: [PriceBandEventReaction]?
    let reactionHistory: [PriceBandReactionHistoryItem]?
    let bands: [PriceBandsBand]?
    let meta: PriceBandsMeta?

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case timeframe
        case asOf = "as_of"
        case candles
        case events
        case eventReactions = "event_reactions"
        case reactionHistory = "reaction_history"
        case bands
        case meta
    }
}

struct PriceBandsEvent: Decodable, Equatable {
    let eventId: String
    let releaseAt: Date
    let importance: String?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case releaseAt = "release_at"
        case importance
        case name
    }
}

struct PriceBandsBand: Decodable, Equatable {
    let kind: String
    /// "estimated"(サーバー推定)。ユーザーの帯はサーバーに無い(端末内だけ)。
    let origin: String?
    let lower: Double
    let upper: Double
    let center: Double?
    let touches: Int?
    let highTouches: Int?
    let lowTouches: Int?
    let eventTouches: Int?
    let barTouches: Int?
    let score: Int?
    let firstT: Date?
    let lastT: Date?

    enum CodingKeys: String, CodingKey {
        case kind
        case origin
        case lower
        case upper
        case center
        case touches
        case highTouches = "high_touches"
        case lowTouches = "low_touches"
        case eventTouches = "event_touches"
        case barTouches = "bar_touches"
        case score
        case firstT = "first_t"
        case lastT = "last_t"
    }
}

struct PriceBandsProvenance: Decodable, Equatable {
    let method: String?
    let llmUsed: Bool?
    let dataSource: String?

    enum CodingKeys: String, CodingKey {
        case method
        case llmUsed = "llm_used"
        case dataSource = "data_source"
    }
}

struct PriceBandsMeta: Decodable, Equatable {
    let provenance: PriceBandsProvenance?
    let barCount: Int?
    let sourceRowCapHit: Bool?
    let missingReasons: [String]?
    let lastBarT: Date?

    enum CodingKeys: String, CodingKey {
        case provenance
        case barCount = "bar_count"
        case sourceRowCapHit = "source_row_cap_hit"
        case missingReasons = "missing_reasons"
        case lastBarT = "last_bar_t"
    }
}

extension PriceBandsResponse {
    /// 既存の変換層(`PriceBandMapper`)が読める形にする。価格帯は `key_zones` と同じ形に写す。
    func asTechnicalResponse() -> TechnicalResponse {
        let reasons = data.meta?.missingReasons ?? []
        let zones: [TechnicalKeyZone] = (data.bands ?? []).map { band in
            TechnicalKeyZone(
                kind: band.kind, lower: band.lower, upper: band.upper, center: band.center,
                touches: band.touches, highTouches: band.highTouches, lowTouches: band.lowTouches,
                firstT: band.firstT, lastT: band.lastT
            )
        }
        let meta = TechnicalMeta(
            timeframe: data.timeframe, convention: nil, barCount: data.meta?.barCount ?? data.candles.count,
            requestedLimit: nil, appliedLimit: nil, sourceRowCapHit: data.meta?.sourceRowCapHit,
            sourceBarCount: nil, expectedSourceBars: nil, hasGaps: reasons.contains("HAS_GAPS"),
            partialLast: false, dataSource: data.meta?.provenance?.dataSource, rightsLedger: nil
        )
        return TechnicalResponse(data: TechnicalData(
            fxPairId: data.fxPairId, symbol: data.symbol, timeframe: data.timeframe,
            candles: data.candles, indicators: nil, keyZones: zones, meta: meta
        ))
    }

    var context: PriceBandContext {
        PriceBandContext(
            asOf: data.asOf,
            method: data.meta?.provenance?.method,
            llmUsed: data.meta?.provenance?.llmUsed,
            missingReasons: data.meta?.missingReasons ?? [],
            events: (data.events ?? []).map {
                PriceBandEventMark(eventId: $0.eventId, releaseAt: $0.releaseAt, importance: $0.importance, name: $0.name)
            },
            lastBarTime: data.meta?.lastBarT,
            eventReactions: data.eventReactions ?? [],
            reactionHistory: (data.reactionHistory ?? []).filter { $0.kind != nil }
        )
    }
}

// MARK: - データ源

enum PriceBandRealError: Error, Equatable {
    /// 実データ経路は 15 分足だけ(サーバー側の保存が 15 分足の分析だけのため)。
    case unsupportedTimeframe
}

/// `PriceBandDataSource` の実装(実データ)。権利ゲート・フラグ OFF のエラーは `APIError` のまま上に投げる。
final class RealPriceBandDataSource: PriceBandDataSource, PriceBandContextProviding, @unchecked Sendable {
    static let lookbackDays = 14
    static let candleLimit = 400

    private let apiClient: APIClient
    let symbol: String
    private let lock = NSLock()
    private var context: PriceBandContext?

    init(apiClient: APIClient, symbol: String = StaticFXPairCatalog.seededSymbols[0]) {
        self.apiClient = apiClient
        self.symbol = symbol
    }

    var latestContext: PriceBandContext? {
        lock.lock()
        defer { lock.unlock() }
        return context
    }

    static func endpoint(symbol: String, lookbackDays: Int = lookbackDays, limit: Int = candleLimit) -> Endpoint {
        Endpoint(path: "price-bands", queryItems: [
            URLQueryItem(name: "pair", value: symbol),
            URLQueryItem(name: "timeframe", value: TechnicalTimeframe.m15.rawValue),
            URLQueryItem(name: "lookback_days", value: String(lookbackDays)),
            URLQueryItem(name: "limit", value: String(limit))
        ])
    }

    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse {
        guard timeframe == .m15 else { throw PriceBandRealError.unsupportedTimeframe }
        let response: PriceBandsResponse = try await apiClient.send(Self.endpoint(symbol: symbol))
        lock.lock()
        context = response.context
        lock.unlock()
        return response.asTechnicalResponse()
    }
}
