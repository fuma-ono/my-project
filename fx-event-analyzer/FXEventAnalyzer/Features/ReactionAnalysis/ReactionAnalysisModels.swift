import Foundation

// イベント戦略 Y1: `GET /events/{event_id}/reaction-analysis` の応答の型(画面なし・先行実装)。
//
// 形の正本: backend の `src/routes/reactionAnalysis.ts`・`src/domain/reactionClassification/response.ts` と、
// `reaction_analysis_api_schema_for_designers.txt`。Y1 の追加項目(`windows[].end_value_pips`・
// `meta.measure_bases`)は y1_api_design_v5_2 の設計で、backend は未実装(2026-12-07 時点)。
// そのため両方とも「無い」ことがありうる Optional とし、無いことを 0 や既定値で埋めない(DQ-10)。
//
// 権利ゲートの下では、この型で読めるどの値も返らない(403 DATA_RIGHTS_UNCONFIRMED。値の項目は無い)。
// この型は「ゲートが開いた後」の形。画面向けのモデル(ReactionAnalysisPresentation)は、
// 派生 pips を既定で公開しない(ReactionAnalysisDisplayPolicy)。
//
// 日付は `BackendDate`(URLSessionAPIClient と同じ `.custom(BackendDate.decode)`)で読まれる前提。

// MARK: - 将来の追加に耐える列挙(未知の値は .unknown に退避。落とさない・推測しない)

/// 文字列 1 つで表される列挙。未知の値は `.unknown(raw)`(「将来、列挙値や理由コードが追加されうる」)。
protocol ReactionWireEnum: Decodable {
    init(wire: String)
}

extension ReactionWireEnum {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(wire: try container.decode(String.self))
    }
}

/// `windows[].label` / `history.windows[].dominant_label` / `samples[].label`。null(REFERENCE_ONLY・PENDING)は呼び出し側の Optional。
enum ReactionClassLabel: ReactionWireEnum, Equatable {
    case continuation
    case pullback
    case fullRetrace
    case reversal
    case undetermined
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "CONTINUATION": self = .continuation
        case "PULLBACK": self = .pullback
        case "FULL_RETRACE": self = .fullRetrace
        case "REVERSAL": self = .reversal
        case "UNDETERMINED": self = .undetermined
        default: self = .unknown(wire)
        }
    }
}

enum ReactionClassificationStatus: ReactionWireEnum, Equatable {
    case classified
    case undetermined
    case referenceOnly
    case pending
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "CLASSIFIED": self = .classified
        case "UNDETERMINED": self = .undetermined
        case "REFERENCE_ONLY": self = .referenceOnly
        case "PENDING": self = .pending
        default: self = .unknown(wire)
        }
    }
}

enum ReactionDataStatus: ReactionWireEnum, Equatable {
    case available
    case unavailable
    case dataPending
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "AVAILABLE": self = .available
        case "UNAVAILABLE": self = .unavailable
        case "DATA_PENDING": self = .dataPending
        default: self = .unknown(wire)
        }
    }
}

/// `windows[].reason`(UNDETERMINED / REFERENCE_ONLY の理由)と `samples[].reason`。
enum ReactionReason: ReactionWireEnum, Equatable {
    case releaseTimeNotExact
    case noPriceData
    case missingBars
    case baselineUnavailable
    case windowTooShort
    case noInitialMove
    case smallInitial
    case windowExcludedByParams
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "RELEASE_TIME_NOT_EXACT": self = .releaseTimeNotExact
        case "NO_PRICE_DATA": self = .noPriceData
        case "MISSING_BARS": self = .missingBars
        case "BASELINE_UNAVAILABLE": self = .baselineUnavailable
        case "WINDOW_TOO_SHORT": self = .windowTooShort
        case "NO_INITIAL_MOVE": self = .noInitialMove
        case "SMALL_INITIAL": self = .smallInitial
        case "WINDOW_EXCLUDED_BY_PARAMS": self = .windowExcludedByParams
        default: self = .unknown(wire)
        }
    }
}

/// `initial.direction`。
enum ReactionDirection: ReactionWireEnum, Equatable {
    case up
    case down
    case flat
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "UP": self = .up
        case "DOWN": self = .down
        case "FLAT": self = .flat
        default: self = .unknown(wire)
        }
    }
}

enum ReactionReleasePrecision: ReactionWireEnum, Equatable {
    case exact
    case approximate
    case dateOnly
    case unknownPrecision
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "EXACT": self = .exact
        case "APPROXIMATE": self = .approximate
        case "DATE_ONLY": self = .dateOnly
        case "UNKNOWN": self = .unknownPrecision
        default: self = .unknown(wire)
        }
    }
}

enum ReactionHistoryStatus: ReactionWireEnum, Equatable {
    case ok
    case insufficientSample
    case noHistory
    case unknown(String)

    init(wire: String) {
        switch wire {
        case "OK": self = .ok
        case "INSUFFICIENT_SAMPLE": self = .insufficientSample
        case "NO_HISTORY": self = .noHistory
        default: self = .unknown(wire)
        }
    }
}

// MARK: - トップレベル

struct ReactionAnalysisResponse: Decodable, Equatable {
    let eventId: String
    /// false = VIEW_ADVANCED_STATS が無い(権利ではなくプランの話)。他の項目は null / 空(`required_entitlement` 以外)。
    let available: Bool
    let requiredEntitlement: String?
    let event: ReactionAnalysisEvent?
    /// nil = 使えるペアが無い(available が true のとき)。または available が false。
    let fxPair: ReactionAnalysisFxPair?
    let selectablePairs: [ReactionAnalysisSelectablePair]
    let marketEvent: ReactionAnalysisMarketEvent?
    let meta: ReactionAnalysisMeta?
    let dstMismatchCaution: ReactionAnalysisDstCaution?
    let reference: ReactionAnalysisReference?
    let baseline: ReactionAnalysisBaseline?
    let initial: ReactionAnalysisInitial?
    /// 通常は minutes = 1, 5, 15, 30, 60 の 5 要素。available が false / 使えるペアなしのときは空。
    let windows: [ReactionAnalysisWindow]
    let history: ReactionAnalysisHistory?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case available
        case requiredEntitlement = "required_entitlement"
        case event
        case fxPair = "fx_pair"
        case selectablePairs = "selectable_pairs"
        case marketEvent = "market_event"
        case meta
        case dstMismatchCaution = "dst_mismatch_caution"
        case reference
        case baseline
        case initial
        case windows
        case history
    }
}

extension ReactionAnalysisResponse {
    /// 配列はキー無し・null でも空として読む(落とさない)。値の欠損は 0 で埋めない(Optional のまま)。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            eventId: try c.decode(String.self, forKey: .eventId),
            available: try c.decode(Bool.self, forKey: .available),
            requiredEntitlement: try c.decodeIfPresent(String.self, forKey: .requiredEntitlement),
            event: try c.decodeIfPresent(ReactionAnalysisEvent.self, forKey: .event),
            fxPair: try c.decodeIfPresent(ReactionAnalysisFxPair.self, forKey: .fxPair),
            selectablePairs: try c.decodeIfPresent([ReactionAnalysisSelectablePair].self, forKey: .selectablePairs) ?? [],
            marketEvent: try c.decodeIfPresent(ReactionAnalysisMarketEvent.self, forKey: .marketEvent),
            meta: try c.decodeIfPresent(ReactionAnalysisMeta.self, forKey: .meta),
            dstMismatchCaution: try c.decodeIfPresent(ReactionAnalysisDstCaution.self, forKey: .dstMismatchCaution),
            reference: try c.decodeIfPresent(ReactionAnalysisReference.self, forKey: .reference),
            baseline: try c.decodeIfPresent(ReactionAnalysisBaseline.self, forKey: .baseline),
            initial: try c.decodeIfPresent(ReactionAnalysisInitial.self, forKey: .initial),
            windows: try c.decodeIfPresent([ReactionAnalysisWindow].self, forKey: .windows) ?? [],
            history: try c.decodeIfPresent(ReactionAnalysisHistory.self, forKey: .history)
        )
    }
}

// MARK: - 引き継ぎ情報(派生でないデータ。権利ゲートの対象外の項目)

struct ReactionAnalysisEvent: Decodable, Equatable {
    let indicatorId: String
    let indicatorCode: String
    let name: String
    let countryCode: String
    let currencyCode: String?
    let releaseDatetime: Date
    let releaseDatetimePrecision: ReactionReleasePrecision

    enum CodingKeys: String, CodingKey {
        case indicatorId = "indicator_id"
        case indicatorCode = "indicator_code"
        case name
        case countryCode = "country_code"
        case currencyCode = "currency_code"
        case releaseDatetime = "release_datetime"
        case releaseDatetimePrecision = "release_datetime_precision"
    }
}

struct ReactionAnalysisFxPair: Decodable, Equatable {
    let fxPairId: String
    let symbol: String
    let pipSize: Double

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case pipSize = "pip_size"
    }
}

struct ReactionAnalysisSelectablePair: Decodable, Equatable {
    let fxPairId: String
    let symbol: String
    let isDefault: Bool

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case isDefault = "is_default"
    }
}

struct ReactionAnalysisCoReleasedIndicator: Decodable, Equatable {
    let indicatorId: String
    let indicatorCode: String

    enum CodingKeys: String, CodingKey {
        case indicatorId = "indicator_id"
        case indicatorCode = "indicator_code"
    }
}

struct ReactionAnalysisMarketEvent: Decodable, Equatable {
    let groupKey: String?
    let independentMarketEvents: Int?
    let indicatorCount: Int?
    let coReleasedIndicators: [ReactionAnalysisCoReleasedIndicator]?
    let labelShared: Bool?

    enum CodingKeys: String, CodingKey {
        case groupKey = "group_key"
        case independentMarketEvents = "independent_market_events"
        case indicatorCount = "indicator_count"
        case coReleasedIndicators = "co_released_indicators"
        case labelShared = "label_shared"
    }
}

// MARK: - meta

/// `meta.measure_bases`(y1_api_design_v5_2。backend 未実装)。値の基準の識別子。
/// 既知の値: pips = "LAST_CLOSE_MINUS_P0"、end_value_pips = "MEDIAN_OF_LAST_3_CLOSES_MINUS_P0"。
/// 知らない基準名・キー無しは「確認できない」(ReactionAnalysisMeasureBasis で判定。推測しない)。
struct ReactionAnalysisMeasureBases: Decodable, Equatable {
    let pips: String?
    let endValuePips: String?

    enum CodingKeys: String, CodingKey {
        case pips
        case endValuePips = "end_value_pips"
    }
}

struct ReactionAnalysisMeta: Decodable, Equatable {
    let paramSetId: String?
    let paramSetStatus: String?
    let paramsHash: String?
    let classifierVersion: String?
    let dataSource: String?
    let barsAsOf: Date?
    let computedAt: Date?
    /// true のときだけ close_price / pre_release_price のキーが応答に入る(別ゲート externalDisplay)。
    let pricePointsIncluded: Bool?
    /// 無い(キー無し)・形が違うときは nil = 基準を確認できない。
    let measureBases: ReactionAnalysisMeasureBases?

    enum CodingKeys: String, CodingKey {
        case paramSetId = "param_set_id"
        case paramSetStatus = "param_set_status"
        case paramsHash = "params_hash"
        case classifierVersion = "classifier_version"
        case dataSource = "data_source"
        case barsAsOf = "bars_as_of"
        case computedAt = "computed_at"
        case pricePointsIncluded = "price_points_included"
        case measureBases = "measure_bases"
    }
}

extension ReactionAnalysisMeta {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            paramSetId: try c.decodeIfPresent(String.self, forKey: .paramSetId),
            paramSetStatus: try c.decodeIfPresent(String.self, forKey: .paramSetStatus),
            paramsHash: try c.decodeIfPresent(String.self, forKey: .paramsHash),
            classifierVersion: try c.decodeIfPresent(String.self, forKey: .classifierVersion),
            dataSource: try c.decodeIfPresent(String.self, forKey: .dataSource),
            barsAsOf: try c.decodeIfPresent(Date.self, forKey: .barsAsOf),
            computedAt: try c.decodeIfPresent(Date.self, forKey: .computedAt),
            pricePointsIncluded: try c.decodeIfPresent(Bool.self, forKey: .pricePointsIncluded),
            // 形が想定外(文字列など)でも応答全体を落とさず、「基準を確認できない」として扱う。
            measureBases: try? c.decodeIfPresent(ReactionAnalysisMeasureBases.self, forKey: .measureBases)
        )
    }
}

struct ReactionAnalysisDstCaution: Decodable, Equatable {
    let active: Bool
    let reason: String?
    /// YYYY-MM-DD(含む)。
    let fromDate: String?
    /// YYYY-MM-DD(含まない)。
    let toDate: String?

    enum CodingKeys: String, CodingKey {
        case active
        case reason
        case fromDate = "from_date"
        case toDate = "to_date"
    }
}

// MARK: - reference / baseline / initial

struct ReactionAnalysisReference: Decodable, Equatable {
    /// externalDisplay 未確認のときはキーごと無い(nil)。null(P0 の足なし)とは区別しないが、どちらも「値なし」。
    let preReleasePrice: Double?
    let preReleaseBarClosedAt: Date?

    enum CodingKeys: String, CodingKey {
        case preReleasePrice = "pre_release_price"
        case preReleaseBarClosedAt = "pre_release_bar_closed_at"
    }
}

struct ReactionAnalysisBaseline: Decodable, Equatable {
    let kind: String?
    let source: String?
    let sigmaPips: Double?
    let sigmaOwnPips: Double?
    let sigmaTypicalPips: Double?
    let typicalSessionCount: Int?
    let clockMismatchSessions: Int?
    let preWindowOverlaps: [ReactionAnalysisOverlapItem]?

    enum CodingKeys: String, CodingKey {
        case kind
        case source
        case sigmaPips = "sigma_pips"
        case sigmaOwnPips = "sigma_own_pips"
        case sigmaTypicalPips = "sigma_typical_pips"
        case typicalSessionCount = "typical_session_count"
        case clockMismatchSessions = "clock_mismatch_sessions"
        case preWindowOverlaps = "pre_window_overlaps"
    }
}

struct ReactionAnalysisInitial: Decodable, Equatable {
    let windowMinutes: Int?
    let signedPips: Double?
    let direction: ReactionDirection?
    let z0: Double?

    enum CodingKeys: String, CodingKey {
        case windowMinutes = "window_minutes"
        case signedPips = "signed_pips"
        case direction
        case z0
    }
}

// MARK: - windows[]

struct ReactionAnalysisOverlapItem: Decodable, Equatable {
    /// "EVENT" / "SPEECH"(将来の追加に備えて文字列のまま)。
    let kind: String
    let id: String
    let name: String?
    let datetime: Date
    let currency: String
    /// "MEDIUM" / "HIGH"。
    let importance: String
    let offsetMinutes: Int
    let timeUncertain: Bool

    enum CodingKeys: String, CodingKey {
        case kind
        case id
        case name
        case datetime
        case currency
        case importance
        case offsetMinutes = "offset_minutes"
        case timeUncertain = "time_uncertain"
    }
}

struct ReactionAnalysisOverlap: Decodable, Equatable {
    let hasOverlap: Bool
    let items: [ReactionAnalysisOverlapItem]

    enum CodingKeys: String, CodingKey {
        case hasOverlap = "has_overlap"
        case items
    }
}

/// CLASSIFIED のときだけ値あり。時刻は含まれない(頂点・谷の時刻は応答に無い)。
struct ReactionAnalysisEvidence: Decodable, Equatable {
    let initialZ: Double?
    let peakOffsetPips: Double?
    let worstPullbackPips: Double?
    let worstPullbackRatio: Double?
    let finalOffsetPips: Double?
    let finalRetracementRatio: Double?
    let finalOffsetInNoiseUnits: Double?
    let borderline: Bool?

    enum CodingKeys: String, CodingKey {
        case initialZ = "initial_z"
        case peakOffsetPips = "peak_offset_pips"
        case worstPullbackPips = "worst_pullback_pips"
        case worstPullbackRatio = "worst_pullback_ratio"
        case finalOffsetPips = "final_offset_pips"
        case finalRetracementRatio = "final_retracement_ratio"
        case finalOffsetInNoiseUnits = "final_offset_in_noise_units"
        case borderline
    }
}

struct ReactionAnalysisWindow: Decodable, Equatable {
    let minutes: Int
    let dataStatus: ReactionDataStatus
    /// 帯の値(DP-1。最後の終値 − P0)。欠けたら nil(0 で埋めない)。JSON の -0 は 0 として届く(符号は失われる)。
    let pips: Double?
    /// externalDisplay 未確認のときはキーごと無い。
    let closePrice: Double?
    let highPips: Double?
    let lowPips: Double?
    let rangePips: Double?
    /// 展開部の値『発表直前との差(直近3分の中央値)』(DP-2。Y1 の追加。backend 未実装)。
    /// CLASSIFIED の窓だけ値あり。1・5 分窓・分類なしの窓はキー無し(または null)。
    let endValuePips: Double?
    let classificationStatus: ReactionClassificationStatus
    let label: ReactionClassLabel?
    let reason: ReactionReason?
    let evidence: ReactionAnalysisEvidence?
    let overlap: ReactionAnalysisOverlap?

    enum CodingKeys: String, CodingKey {
        case minutes
        case dataStatus = "data_status"
        case pips
        case closePrice = "close_price"
        case highPips = "high_pips"
        case lowPips = "low_pips"
        case rangePips = "range_pips"
        case endValuePips = "end_value_pips"
        case classificationStatus = "classification_status"
        case label
        case reason
        case evidence
        case overlap
    }
}

// MARK: - history

struct ReactionAnalysisHistorySample: Decodable, Equatable {
    let eventId: String
    let releaseDatetime: Date
    /// 4 分類 または UNDETERMINED。
    let label: ReactionClassLabel
    let reason: ReactionReason?
    let hasOverlap: Bool

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case releaseDatetime = "release_datetime"
        case label
        case reason
        case hasOverlap = "has_overlap"
    }
}

struct ReactionAnalysisHistoryWindow: Decodable, Equatable {
    let minutes: Int
    let status: ReactionHistoryStatus
    let sampleCount: Int
    let minRequired: Int
    let maxSamples: Int
    let determinedCount: Int
    let undeterminedCount: Int
    /// キーは理由コード(未知の理由・"UNKNOWN" がありうるため文字列のまま)。
    let undeterminedByReason: [String: Int]
    let overlapCount: Int
    /// キーは CONTINUATION / PULLBACK / FULL_RETRACE / REVERSAL。
    let classCounts: [String: Int]
    /// status が OK のときだけ値あり(それ以外は null)。
    let shares: [String: Double]?
    let dominantLabel: ReactionClassLabel?
    let samples: [ReactionAnalysisHistorySample]

    enum CodingKeys: String, CodingKey {
        case minutes
        case status
        case sampleCount = "sample_count"
        case minRequired = "min_required"
        case maxSamples = "max_samples"
        case determinedCount = "determined_count"
        case undeterminedCount = "undetermined_count"
        case undeterminedByReason = "undetermined_by_reason"
        case overlapCount = "overlap_count"
        case classCounts = "class_counts"
        case shares
        case dominantLabel = "dominant_label"
        case samples
    }
}

struct ReactionAnalysisHistory: Decodable, Equatable {
    let windows: [ReactionAnalysisHistoryWindow]
}
