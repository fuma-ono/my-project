import Foundation

/// `GET /api/v1/events/{event_id}` (api-design.md §14) — SCR-007's single
/// API call. Field order in this file mirrors the Response JSON, not the
/// display order (ui-screens.md §5 H-1 fixes the display order in the View).
struct EventDetailResponse: Decodable, Equatable {
    let event: EventDetailEvent
    let snapshot: EventSnapshotDetail?
    let analysis: EventAnalysis
    let explanation: EventExplanationDetail?
    let relatedFxPairs: [EventRelatedFxPair]
    let availableTimeframes: [String]
    /// 主要通貨ペアの1分・5分・15分の値動き(api-design v1.17、SCR-007の表)。古いBackendではnil。
    var majorFxReactions: [EventMajorFxReaction]? = nil
    /// 取り込みの鮮度(`data_as_of`、api-design v1.51。追加フィールド)。キーなし・古いBackendはnil(= 「最終更新」を出さない)。
    var dataAsOf: MarketDataAsOf? = nil

    enum CodingKeys: String, CodingKey {
        case dataAsOf = "data_as_of"
        case majorFxReactions = "major_fx_reactions"
        case event
        case snapshot
        case analysis
        case explanation
        case relatedFxPairs = "related_fx_pairs"
        case availableTimeframes = "available_timeframes"
    }
}

struct EventDetailEvent: Decodable, Equatable {
    let id: String
    let indicatorId: String
    let indicatorName: String
    let countryCode: String
    let currencyCode: String
    let releaseDatetime: Date
    let releaseDatetimePrecision: ReleaseDatetimePrecision
    let importance: Importance
    let status: EventStatus
    let dataStatus: DataQualityStatus
    /// 無料プランで隠された発表(api-design v1.33 §14.1)では、古いアプリが読めるよう固定値`NONE`
    /// (以前は`null`)。実際の改定の有無ではないので、`isLocked`のときは使わない。
    let revisionStatus: RevisionStatus?
    /// 指標の一覧表示名(api-design v1.22)。古いBackendではnil。
    var displayName: String? = nil
    /// 出典と告知(api-design v1.43)。Eurostatの指標だけ付く。古いBackendではnil。
    var attribution: Attribution? = nil
    /// 値を表示する小数の桁数(api-design v1.46、BLSの%の指標は1)。BLS以外の指標・古いBackendではnil(今までの表示)。
    var valueDecimals: Int? = nil
    /// FOMCの会合の政策決定(api-design v1.47、HQ承認 2026-11-05)。誘導目標レンジの下限・上限と適用日。
    /// 記録された会合だけ付く。ほかの指標・まだ記録が無い会合・古いBackendではnil(今までの表示)。
    var policyRate: PolicyRate? = nil
    /// 日銀・ECBの金融政策会合の日程(api-design v1.54、HQ指示 2026-11-26)。会合の期間・出所・公式ページだけ(時刻・値は無い)。
    /// 対象の予定だけ付く。ほかの指標・古いBackendではnil(今までの表示)。
    /// 読めない形(型違いなど)のときはこの項目だけ捨て、詳細全体の読み込みは失敗させない(`LenientEventMeeting`)。
    var meetingBox: LenientEventMeeting? = nil
    var meeting: EventMeeting? { meetingBox?.value }
    /// 無料プランで隠された過去の発表(api-design v1.33 §14.1)。古いBackendではnil(=隠していない)。
    var locked: Bool? = nil
    /// ロックを外すのに必要なプラン(`"PRO"`)。ロックしていなければnil。
    var requiredPlan: String? = nil

    /// ロックされた発表か。`true`のとき値・解説・値動きはBackendが`null`で返し、
    /// 子のAPI(`/revisions`・`/history`・`/reaction`・`/reaction/chart`)は403になる。
    var isLocked: Bool { locked ?? false }
    /// 「前回」だけを隠した発表(api-design v1.33 §28.2): ひとつ前の発表が無料プランでロック
    /// されているため、その結果にあたる`previous`をBackendが`null`で返す。古いBackendではnil。
    var previousLocked: Bool? = nil

    /// 「前回」を隠した発表か。`true`のとき前回は「--」ではなく鍵の印で出す。
    var isPreviousLocked: Bool { previousLocked ?? false }

    enum CodingKeys: String, CodingKey {
        case locked
        case previousLocked = "previous_locked"
        case requiredPlan = "required_plan"
        case displayName = "display_name"
        case attribution
        case valueDecimals = "value_decimals"
        case policyRate = "policy_rate"
        case meetingBox = "meeting"
        case id
        case indicatorId = "indicator_id"
        case indicatorName = "indicator_name"
        case countryCode = "country_code"
        case currencyCode = "currency_code"
        case releaseDatetime = "release_datetime"
        case releaseDatetimePrecision = "release_datetime_precision"
        case importance
        case status
        case dataStatus = "data_status"
        case revisionStatus = "revision_status"
    }
}

/// FOMCの政策決定(api-design v1.47の`event.policy_rate`)。値はNY連銀のデータの下限・上限をそのまま
/// (1つの金利にまとめない)。出典と告知は`event.attribution`(NY連銀)に入る。
struct PolicyRate: Decodable, Equatable {
    /// 誘導目標レンジの下限(%)。
    let targetRangeLower: Double
    /// 誘導目標レンジの上限(%)。
    let targetRangeUpper: Double
    /// 新しいレンジが有効になった日(`YYYY-MM-DD`、ニューヨークの日付)。
    let effectiveDate: String

    enum CodingKeys: String, CodingKey {
        case targetRangeLower = "target_range_lower"
        case targetRangeUpper = "target_range_upper"
        case effectiveDate = "effective_date"
    }

    /// 「3.75%〜4.00%」(小数2桁。NY連銀の公表は0.25刻み)。
    var rangeText: String {
        "\(ValueFormat.number(targetRangeLower, fractionDigits: 2, minimumFractionDigits: 2))%〜\(ValueFormat.number(targetRangeUpper, fractionDigits: 2, minimumFractionDigits: 2))%"
    }

    /// 「2026/09/17」。日付として読めなければそのまま。
    var effectiveDateText: String {
        effectiveDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
            ? effectiveDate.replacingOccurrences(of: "-", with: "/")
            : effectiveDate
    }
}

/// `event.meeting`を読めなかったとき(型違い・欠けた項目など)にnilにする入れ物。会合の表示だけが消え、イベント詳細は開ける。
struct LenientEventMeeting: Decodable, Equatable {
    let value: EventMeeting?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try? container.decode(EventMeeting.self)
    }
}

/// 日銀・ECBの金融政策会合の日程(api-design v1.54の`event.meeting`)。日付は現地の日付(`YYYY-MM-DD`)で、
/// 決定の公表時刻は未確認のため持たない。出所の名前と公式ページ(https)は公表元のまま表示する(加工しない)。
struct EventMeeting: Decodable, Equatable {
    let startDate: String
    let endDate: String
    let sourceUrl: String
    let sourceName: String

    enum CodingKeys: String, CodingKey {
        case startDate = "start_date"
        case endDate = "end_date"
        case sourceUrl = "source_url"
        case sourceName = "source_name"
    }

    /// 「12月17日」。日付として読めなければnil。
    static func monthDayText(_ value: String) -> String? {
        let parts = value.split(separator: "-")
        guard parts.count == 3 else { return nil }
        guard let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return "\(month)月\(day)日"
    }

    /// 「12月17日〜12月18日」(1日だけの会合は「12月17日」)。日付として読めなければnil(会合の行を出さない)。
    var periodText: String? {
        guard let start = Self.monthDayText(startDate), let end = Self.monthDayText(endDate) else { return nil }
        return start == end ? start : "\(start)〜\(end)"
    }

    /// 公式ページ。https以外・読めないURLはnil(リンクを出さない)。
    var officialURL: URL? {
        guard sourceUrl.hasPrefix("https://") else { return nil }
        return URL(string: sourceUrl)
    }
}

/// The immutable RELEASE `EventSnapshot` (api-design.md §15) — null while
/// the event hasn't released yet.
struct EventSnapshotDetail: Decodable, Equatable {
    let forecast: Double?
    let actual: Double?
    let previous: Double?
    let unit: String?
    let source: String?
    let sourceUrl: String?
    /// 副指標(api-design v1.35、HQ指示2026-10-25「結果/予想/前回も前年と前月が
    /// 必要」)。この指標の本来の値(例: 米国CPIはYoY%)に加えて見せる別の変換
    /// (例: MoM%)。副指標が設定されていない指標・古いBackendではnil。
    var secondaryValueKind: String? = nil
    var secondaryForecast: Double? = nil
    var secondaryActual: Double? = nil
    var secondaryPrevious: Double? = nil

    enum CodingKeys: String, CodingKey {
        case forecast
        case actual
        case previous
        case unit
        case source
        case sourceUrl = "source_url"
        case secondaryValueKind = "secondary_value_kind"
        case secondaryForecast = "secondary_forecast"
        case secondaryActual = "secondary_actual"
        case secondaryPrevious = "secondary_previous"
    }
}

/// api-design.md §9 — Backend-computed, never recomputed client-side.
struct EventAnalysis: Decodable, Equatable {
    let surprise: Double?
    let surpriseDirection: SurpriseDirection?

    enum CodingKeys: String, CodingKey {
        case surprise
        case surpriseDirection = "surprise_direction"
    }
}

/// api-design.md §17 — latest `EventExplanation` version. MVP: fact-based
/// summary + source, never AI-generated free text.
struct EventExplanationDetail: Decodable, Equatable {
    let summary: String?
    let source: String?
    let sourceUrl: String?

    enum CodingKeys: String, CodingKey {
        case summary
        case source
        case sourceUrl = "source_url"
    }
}

/// api-design.md §14.2 — lightweight 5m Market Reaction Summary per related
/// FX pair.
struct EventReactionSummary: Decodable, Equatable {
    let timeframe: String
    let pips: Double?
    let changePercent: Double?
    /// 無料プランで隠された発表(api-design v1.33 §14.1)では固定値`NOT_ANALYZABLE`(以前は`null`)。
    /// 画面は`EventDetailEvent.isLocked`を先に見て、隠された発表ではこの値を表示に使わない。
    let analysisStatus: DataQualityStatus?
    /// api-design v1.44。古いBackend・知らない値ではnil。
    var reactionState: ReactionState? = nil

    enum CodingKeys: String, CodingKey {
        case timeframe
        case pips
        case changePercent = "change_percent"
        case analysisStatus = "analysis_status"
        case reactionState = "reaction_state"
    }
}

extension EventReactionSummary {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timeframe = try container.decode(String.self, forKey: .timeframe)
        pips = try container.decodeIfPresent(Double.self, forKey: .pips)
        changePercent = try container.decodeIfPresent(Double.self, forKey: .changePercent)
        analysisStatus = try container.decodeIfPresent(DataQualityStatus.self, forKey: .analysisStatus)
        reactionState = ReactionState.decode(from: container, forKey: .reactionState)
    }
}

struct EventRelatedFxPair: Decodable, Identifiable, Equatable {
    let fxPairId: String
    let symbol: String
    let priority: Int
    /// 価格フラグがfalseのときBackendはこのキー自体を返さない(2026-11-24)ので、Optional。
    let reaction: EventReactionSummary?

    var id: String { fxPairId }

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case priority
        case reaction
    }
}

/// `major_fx_reactions`の1行(通貨ペア1つ × 時間軸ごとの値動き)。
struct EventMajorFxReaction: Decodable, Identifiable, Equatable {
    let fxPairId: String
    let symbol: String
    let reactions: [EventReactionSummary]

    var id: String { fxPairId }

    func reaction(for timeframe: String) -> EventReactionSummary? {
        reactions.first { $0.timeframe == timeframe }
    }

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case reactions
    }
}
