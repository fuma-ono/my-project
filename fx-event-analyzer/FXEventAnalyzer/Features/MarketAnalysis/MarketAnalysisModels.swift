import Foundation

// 『市場分析』第 1 版(2 か国のファンダメンタルズ・政策金利の比較)のドメインモデル。
// 価格由来(強弱・ボラティリティ・相関・チャート・pips)・確率・AI は、型にも含めない
// (オーナー決定。根拠と利用権が確認できるまで実装・表示しない)。
// 欠損は 0 や空文字で埋めず、`Availability.noData(理由)` で表す。

/// 比較の対象にする国・地域。文書で決まっている範囲(米・日・欧の 3 つ)だけ。
/// GB・AU・CA は未決(オーナー判断 M3)なので、ここには含めない。
enum MarketRegion: String, CaseIterable, Equatable {
    case us = "US"
    case jp = "JP"
    case eu = "EU"

    /// `economic_indicators.country_code`(`GET /indicators?country_code=`)。
    var countryCode: String { rawValue }

    var currencyCode: String {
        switch self {
        case .us: return "USD"
        case .jp: return "JPY"
        case .eu: return "EUR"
        }
    }

    var displayName: String {
        switch self {
        case .us: return "米国"
        case .jp: return "日本"
        case .eu: return "ユーロ圏"
        }
    }

    static func region(forCurrency code: String) -> MarketRegion? {
        allCases.first { $0.currencyCode == code }
    }
}

/// 値が無いときの理由。0 や空欄で埋めずに、理由つきで「データなし」にする。
enum NoDataReason: String, Equatable {
    /// この国・地域に対応する指標が、backend に未登録(例: PCE、米国以外の GDP)。
    case notRegistered
    /// 取得元の API が無い(日銀・ECB の政策金利の決定値・履歴など)。値があるように見せない。
    case apiNotProvided
    /// 指標はあるが、結果の値がまだ無い。
    case noValue
    /// 比較に必要な点数に足りない(前回値なし、履歴 1 点だけ、など)。
    case insufficientHistory
    /// 履歴の点は揃ったが、機械判定で一方向に決められない(レンジの上限・下限が逆向きに動いた等)。
    case ambiguous
    /// 無料プランの過去の発表の上限で隠されている。
    case locked
    /// 取得に失敗した(通信・サーバーの一時的な失敗)。
    case fetchFailed
}

/// 値があるか、無い(理由つき)か。欠損を 0 で埋めないための型。
enum Availability<Value: Equatable>: Equatable {
    case available(Value)
    case noData(NoDataReason)

    var value: Value? {
        if case .available(let value) = self { return value }
        return nil
    }

    var noDataReason: NoDataReason? {
        if case .noData(let reason) = self { return reason }
        return nil
    }

    var isAvailable: Bool { value != nil }
}

/// カレンダー上の日付(時刻なし)。会合日は現地の日付で持つ。
struct CalendarDay: Equatable, Comparable, Hashable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// `YYYY-MM-DD`。存在しない日付(2026-02-31 など)・形が違うものは nil。
    init?(ymd: String) {
        guard ymd.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let parts = ymd.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let candidate = CalendarDay(year: year, month: month, day: day)
        guard let date = candidate.utcDate() else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        self = candidate
    }

    /// ある時刻を、指定のタイムゾーンの日付にしたもの。
    init(date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private func utcDate() -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// `other` までの日数(同じ日は 0、過去は負)。日付として組み立てられなければ nil。
    func days(until other: CalendarDay) -> Int? {
        guard let from = utcDate(), let to = other.utcDate() else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar.dateComponents([.day], from: from, to: to).day
    }

    /// `YYYY-MM-DD`。
    var ymdText: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

/// 出典の表示用。API の `attribution`・会合の `source_name`/`source_url`・指標の `source`/`source_url` を、そのまま(加工せず)運ぶ。
struct MarketSourceInfo: Equatable, Hashable {
    let name: String
    let url: String?
    /// 取得元の規約が求める告知文(`attribution.notice`)。nil = 告知の義務なし。
    let notice: String?

    init(name: String, url: String?, notice: String? = nil) {
        self.name = name
        self.url = url
        self.notice = notice
    }

    init(attribution: Attribution) {
        self.init(name: attribution.source, url: attribution.sourceUrl, notice: attribution.notice)
    }
}

/// データの鮮度。取得した時刻と、観測した最新の発表・決定の時刻。
struct DataFreshness: Equatable {
    let fetchedAt: Date
    /// 値のある発表・決定のうち一番新しい時刻。値がひとつも無ければ nil。
    let lastObservedAt: Date?

    /// 最新の発表・決定から何日経っているか(切り捨て)。値が無ければ nil。
    func daysSinceLastObservation(now: Date) -> Int? {
        guard let last = lastObservedAt else { return nil }
        return Int(now.timeIntervalSince(last) / 86_400)
    }
}

// MARK: - 政策金利

/// 政策金利の 1 回分の決定。FOMC は誘導目標レンジの下限・上限(1 つにまとめない)。
struct PolicyRatePoint: Equatable {
    let eventId: String
    let lowerPercent: Double
    let upperPercent: Double
    /// 新しい金利が有効になった日(`YYYY-MM-DD`)。
    let effectiveDate: String
    let announcedAt: Date
}

/// 政策金利の方向(履歴が 2 点以上のときの機械判定)。AI・推測は使わない。
enum PolicyRateDirection: Equatable {
    case rising
    case hold
    case falling
}

struct PolicyRateSection: Equatable {
    /// 直近の決定。
    let current: Availability<PolicyRatePoint>
    /// 取得できた決定(新しい順)。
    let history: [PolicyRatePoint]
    /// 直近 2 回の比較による方向。履歴が 1 点以下なら判定しない(`.noData`)。
    let direction: Availability<PolicyRateDirection>
    /// 無料プランの上限で隠されていた決定の数。
    let lockedCount: Int

    static func unavailable(_ reason: NoDataReason) -> PolicyRateSection {
        PolicyRateSection(current: .noData(reason), history: [], direction: .noData(reason), lockedCount: 0)
    }
}

// MARK: - 会合日程

/// 会合の日付の根拠。
enum MeetingDateBasis: Equatable {
    /// `event.meeting`(会合の開始日・終了日。現地の日付)。
    case meetingObject
    /// 予定の `release_datetime` を会合国のタイムゾーンの日付にしたもの(開始日は不明)。日付の精度は未確認。
    case releaseDatetime
}

struct MeetingSchedule: Equatable {
    /// 会合の開始日。分からなければ nil。
    let startDay: CalendarDay?
    /// 決定の公表日(会合の最終日)。
    let decisionDay: CalendarDay
    let basis: MeetingDateBasis
    let officialUrl: String?

    /// 開始日までの日数。開始日が分からなければ nil。過去は負。
    func daysUntilStart(today: CalendarDay) -> Int? {
        guard let start = startDay else { return nil }
        return today.days(until: start)
    }

    /// 決定の公表日までの日数。過去は負。
    func daysUntilDecision(today: CalendarDay) -> Int? {
        today.days(until: decisionDay)
    }
}

// MARK: - 経済指標

enum MacroKind: String, Equatable {
    case cpi
    case pce
    case employment
    case gdp
}

/// 前回値からの変化の向き。
enum ChangeDirection: Equatable {
    case up
    case flat
    case down
}

struct MacroValue: Equatable {
    let latest: Double
    let previous: Availability<Double>
    let change: Availability<ChangeDirection>
    let releasedAt: Date
    let unit: String?
    /// 値を表示する小数の桁数(`value_decimals`)。nil = 指定なし。
    let valueDecimals: Int?
}

struct MacroReading: Equatable {
    let kind: MacroKind
    /// 対応する指標のコード。nil = 対応する指標が backend に無い。
    let indicatorCode: String?
    let name: String
    let value: Availability<MacroValue>

    static func unavailable(slot: MacroSlot, name: String? = nil, reason: NoDataReason) -> MacroReading {
        MacroReading(kind: slot.kind, indicatorCode: slot.indicatorCode, name: name ?? slot.label, value: .noData(reason))
    }
}

// MARK: - 1 か国分・2 か国の比較

struct CountrySection: Equatable {
    let region: MarketRegion
    let policyRate: PolicyRateSection
    let nextMeeting: Availability<MeetingSchedule>
    let macro: [MacroReading]
    let sources: [MarketSourceInfo]
    let freshness: DataFreshness

    /// 欠損の理由すべて(派生の前回値・変化・方向も含む)。
    var noDataReasons: [NoDataReason] {
        var reasons: [NoDataReason?] = [
            policyRate.current.noDataReason,
            policyRate.direction.noDataReason,
            nextMeeting.noDataReason,
        ]
        for reading in macro {
            reasons.append(reading.value.noDataReason)
            if let value = reading.value.value {
                reasons.append(value.previous.noDataReason)
                reasons.append(value.change.noDataReason)
            }
        }
        return reasons.compactMap { $0 }
    }

    /// 値がひとつでもあるか(方向などの派生値だけでは数えない)。
    var hasAnyData: Bool {
        policyRate.current.isAvailable || nextMeeting.isAvailable || macro.contains { $0.value.isAvailable }
    }
}

struct MarketComparison: Equatable {
    let pairSymbol: String
    let base: CountrySection
    let quote: CountrySection
    let fetchedAt: Date

    var sections: [CountrySection] { [base, quote] }
    var hasAnyData: Bool { base.hasAnyData || quote.hasAnyData }
    /// 欠損が 1 つでもあるか(成功だが一部欠損あり、の判定)。
    var hasMissingData: Bool { sections.contains { !$0.noDataReasons.isEmpty } }
    /// 取得の失敗による欠損があるか(取り込みが無い欠損とは区別する)。
    var hasFetchFailures: Bool { sections.contains { $0.noDataReasons.contains(.fetchFailed) } }
}
