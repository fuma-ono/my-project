import Foundation

/// `GET /api/v1/indicators` row (api-design.md §13.1) — the list only ever
/// contains active indicators (Backend filters `is_active = true`), so no
/// separate active-state field is modeled.
struct IndicatorSummary: Decodable, Identifiable, Equatable {
    let id: String
    let code: String
    let name: String
    let countryCode: String
    let currencyCode: String
    let importance: Importance
    let description: String?
    let frequency: String
    let unit: String?
    let source: String?
    let sourceUrl: String?
    let favorableDirection: FavorableDirection
    /// 英語名(api-design v1.16、SCR-006の名前の下)。古いBackendではnil。
    var nameEn: String? = nil
    /// 注目される理由(SCR-006の箇条書き)。古いBackendではnil。
    var keyPoints: [String]? = nil
    /// 一般的な見方(api-design v1.18、SCR-008の分析)。結果が予想を上回った/下回ったときに
    /// 一般にどう動きやすいとされるか。人が書いた文で、今回の原因と断定するものではない。
    var marketViewAbove: String? = nil
    var marketViewBelow: String? = nil
    /// 次回発表(api-design v1.20、SCR-005の並びと日時)。古いBackendではnil。
    var nextReleaseDatetime: Date? = nil
    var nextEventId: String? = nil
    /// 前回の発表日時(次回が無いときに薄く出す)。
    var latestReleaseDatetime: Date? = nil
    /// 一覧画面の表示名(api-design v1.21、HQの表示名ルール
    /// docs/projects/fx-event-analyzer/indicator-display-names.md)。未登録はnil。
    var displayName: String? = nil
    /// 次回・前回の発表時刻の精度(任意。文字列のまま持ち、知らない値・古いBackendはnil)。日付だけなら時刻を出さない。
    var nextReleasePrecisionRaw: String? = nil
    var latestReleasePrecisionRaw: String? = nil
    /// `NONE` = 結果の値が出ない指標(日銀・ECBの会合など)。文字列のまま持ち、無い・知らない値はnil(今までの表示)。
    var resultTypeRaw: String? = nil

    /// 日程だけの指標(日銀・ECBの会合)か。精度・`result_type`が無い古いBackend・古い保存でも、時刻を出さないための固定の判定。
    var isScheduleOnly: Bool { ScheduleOnlyIndicators.codes.contains(code) }

    /// 次回の発表時刻を出してよいか。日程だけの指標は常にfalse。精度が分からない(nil)ときは今までどおり出す。
    var nextReleaseShowsTime: Bool {
        if isScheduleOnly { return false }
        guard let raw = nextReleasePrecisionRaw, let precision = ReleaseDatetimePrecision(rawValue: raw) else { return true }
        return precision.showsTime
    }

    /// 結果の値(結果・予想・前回)が出る指標か。`result_type`が`NONE`のときだけfalse。
    var hasResultValues: Bool { resultTypeRaw != "NONE" && !isScheduleOnly }

    enum CodingKeys: String, CodingKey {
        case marketViewAbove = "market_view_above"
        case marketViewBelow = "market_view_below"
        case nextReleaseDatetime = "next_release_datetime"
        case nextEventId = "next_event_id"
        case latestReleaseDatetime = "latest_release_datetime"
        case displayName = "display_name"
        case nextReleasePrecisionRaw = "next_release_precision"
        case latestReleasePrecisionRaw = "latest_release_precision"
        case resultTypeRaw = "result_type"
        case nameEn = "name_en"
        case keyPoints = "key_points"
        case id
        case code
        case name
        case countryCode = "country_code"
        case currencyCode = "currency_code"
        case importance
        case description
        case frequency
        case unit
        case source
        case sourceUrl = "source_url"
        case favorableDirection = "favorable_direction"
    }
}

struct IndicatorsListResponse: Decodable {
    let data: [IndicatorSummary]
    let meta: PaginationMeta
    /// 取り込みの鮮度(`data_as_of`、api-design v1.51。追加フィールド)。キーなし・古いBackendはnil(= 「最終更新」を出さない)。
    var dataAsOf: MarketDataAsOf? = nil

    enum CodingKeys: String, CodingKey {
        case data
        case meta
        case dataAsOf = "data_as_of"
    }
}
