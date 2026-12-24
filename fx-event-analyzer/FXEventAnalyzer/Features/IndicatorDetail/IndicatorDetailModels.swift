import Foundation

/// `GET /api/v1/indicators/{id}` (api-design.md §13.2).
struct IndicatorDetailResponse: Decodable {
    let indicator: IndicatorSummary
    let relatedFxPairs: [RelatedFxPairSummary]
    /// 出典と告知(api-design v1.43)。`indicator`の項目ではなく応答の直下
    /// (`EventDetailEvent.attribution`と違い、イベントではなく指標そのものの
    /// 出典のため)。Eurostatの指標だけ付く。古いBackendではnil。
    var attribution: Attribution? = nil
    /// 取り込みの鮮度(`data_as_of`、api-design v1.51。追加フィールド)。キーなし・古いBackendはnil(= 「最終更新」を出さない)。
    var dataAsOf: MarketDataAsOf? = nil

    enum CodingKeys: String, CodingKey {
        case indicator
        case relatedFxPairs = "related_fx_pairs"
        case attribution
        case dataAsOf = "data_as_of"
    }
}

/// `GET /api/v1/indicators/{id}/events` row (api-design.md §13.3) — used
/// here filtered to `status=RELEASED` for SCR-006's "最近の発表結果" list,
/// each row tappable to SCR-007 イベント詳細(旧「過去イベント詳細」は
/// HQ指示2026-10-03で削除、過去の発表回もイベント詳細に遷移する)。
struct IndicatorEventSummary: Decodable, Identifiable, Equatable {
    let id: String
    let releaseDatetime: Date
    let status: EventStatus
    let dataStatus: DataQualityStatus
    let forecast: Double?
    let actual: Double?
    let previous: Double?
    let surprise: Double?
    let surpriseDirection: SurpriseDirection?
    /// 無料プランで隠された過去の発表(api-design v1.33 §13.3)。古いBackendではnil(=隠していない)。
    var locked: Bool? = nil
    /// ロックを外すのに必要なプラン(`"PRO"`)。ロックしていなければnil。
    var requiredPlan: String? = nil

    /// ロックされた発表か。`true`のとき予想・結果・前回・サプライズはBackendが`null`で返す。
    var isLocked: Bool { locked ?? false }
    /// 「前回」だけを隠した発表(api-design v1.33 §28.2): ひとつ前の発表が無料プランでロック
    /// されているため、その結果にあたる`previous`をBackendが`null`で返す。古いBackendではnil。
    var previousLocked: Bool? = nil
    /// 値を表示する小数の桁数(api-design v1.46、BLSの%の指標は1)。BLS以外の指標・古いBackendではnil(今までの表示)。
    var valueDecimals: Int? = nil
    /// 発表時刻の精度(`release_datetime_precision`、任意)。文字列のまま持ち、知らない値・無い(古いBackend)はnil。
    var releaseDatetimePrecisionRaw: String? = nil

    /// 発表時刻の精度。読めなければnil。
    var precision: ReleaseDatetimePrecision? { releaseDatetimePrecisionRaw.flatMap { ReleaseDatetimePrecision(rawValue: $0) } }
    /// 時刻を出してよいか。日付だけ・不明は出さない。精度が分からない(nil)ときは今までどおり出す。
    var showsTime: Bool { precision?.showsTime ?? true }

    /// 「前回」を隠した発表か。`true`のとき前回は「--」ではなく鍵の印で出す。
    var isPreviousLocked: Bool { previousLocked ?? false }

    enum CodingKeys: String, CodingKey {
        case locked
        case previousLocked = "previous_locked"
        case requiredPlan = "required_plan"
        case valueDecimals = "value_decimals"
        case releaseDatetimePrecisionRaw = "release_datetime_precision"
        case id = "event_id"
        case releaseDatetime = "release_datetime"
        case status
        case dataStatus = "data_status"
        case forecast
        case actual
        case previous
        case surprise
        case surpriseDirection = "surprise_direction"
    }
}

struct IndicatorEventsListResponse: Decodable {
    let data: [IndicatorEventSummary]
    let meta: PaginationMeta
    /// 無料プランの過去の発表の上限(api-design v1.33 §13.3)。古いBackendではnil。
    var pastReleaseLimit: PastReleaseLimit? = nil
    /// 取り込みの鮮度(`data_as_of`、api-design v1.51。追加フィールド)。キーなし・古いBackendはnil(= 「最終更新」を出さない)。
    var dataAsOf: MarketDataAsOf? = nil

    enum CodingKeys: String, CodingKey {
        case data
        case meta
        case pastReleaseLimit = "past_release_limit"
        case dataAsOf = "data_as_of"
    }
}

/// `GET /indicators/{id}/events`・`GET /home`の`past_release_limit`(api-design v1.33 §13.3)。
struct PastReleaseLimit: Decodable, Equatable {
    /// このプランで古い発表を隠しているとき`true`(FREE)。
    let applied: Bool
    /// このプランで値を見られる回数。nilは上限なし。
    let maxForPlan: Int?
    /// PROの回数。nilは上限なし。
    let proMax: Int?

    enum CodingKeys: String, CodingKey {
        case applied
        case maxForPlan = "max_for_plan"
        case proMax = "pro_max"
    }
}
