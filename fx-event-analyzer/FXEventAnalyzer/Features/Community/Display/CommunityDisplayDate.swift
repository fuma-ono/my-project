import Foundation

/// 『みんなの分析』の日時の表示整形(純粋なロジック。View ではない。見た目・配色・フォントは決めない)。
///
/// 規則の出どころ(stages_v7 のサンプル表記。閾値の数値は設計資料に無く、サンプルから置いた【仮】):
/// - 「たった今」(s1_10)・「2時間前」(s1_01)・「昨日」(s1_03)・「あと 11 分」(s1_29)。
/// - 絶対表記は既存の表示設定(`AppPreferences.datePattern` / `format`)に従う。日付の並び・タイムゾーン・
///   12/24 時間は設定どおり(新しい書式は作らない)。年が今年と違うときだけ年を付ける(【仮】)。
/// 閾値(1 分未満・1 時間未満・24 時間未満)は `now` を引数に取るため、単体テストで固定できる。
enum CommunityDisplayDate {
    /// 「たった今」にする上限(秒。未満)。サーバーと端末の時計のずれで未来になった値も含む。【仮】
    static let justNowSeconds: TimeInterval = 60
    /// 「N 分前」にする上限(秒。未満)。【仮】
    static let minutesAgoLimitSeconds: TimeInterval = 60 * 60
    /// 「N 時間前」にする上限(秒。未満)。これ以上は昨日・日付表記になる。【仮】
    static let hoursAgoLimitSeconds: TimeInterval = 60 * 60 * 24

    /// 一覧・カード・コメントの時刻。直近は相対表記、それより前は「昨日」、さらに前は日付と時刻。
    static func relative(
        _ date: Date,
        now: Date,
        timeZone: TimeZone,
        dateFormat: String = "YYYY/MM/DD",
        timeFormat: String = "24H"
    ) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed < justNowSeconds {
            return "たった今"
        }
        if elapsed < minutesAgoLimitSeconds {
            return "\(Int(elapsed / 60))分前"
        }
        if elapsed < hoursAgoLimitSeconds {
            return "\(Int(elapsed / 3600))時間前"
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨日"
        }
        return absolute(date, now: now, timeZone: timeZone, dateFormat: dateFormat, timeFormat: timeFormat)
    }

    /// 日付と時刻(「12/07 14:20」)。今年と違う年は年つき(「2025/12/07 14:20」)。
    static func absolute(
        _ date: Date,
        now: Date,
        timeZone: TimeZone,
        dateFormat: String = "YYYY/MM/DD",
        timeFormat: String = "24H"
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let datePart = AppPreferences.format(
            date,
            pattern: AppPreferences.datePattern(dateFormat, withYear: !sameYear),
            timeZone: timeZone
        )
        // AppPreferences.timeString(_:) と同じ書式(その関数は MainActor 隔離のため、ここでは同じ文字列を使う)。
        let timePart = AppPreferences.format(
            date,
            pattern: timeFormat == "12H" ? "ah:mm" : "HH:mm",
            timeZone: timeZone
        )
        return "\(datePart) \(timePart)"
    }

    /// 日付だけ(年つき。運営からのお知らせの見出しなど。s1_26 の「2030/01/12」)。
    static func dateOnly(
        _ date: Date,
        timeZone: TimeZone,
        dateFormat: String = "YYYY/MM/DD"
    ) -> String {
        AppPreferences.format(
            date,
            pattern: AppPreferences.datePattern(dateFormat, withYear: true),
            timeZone: timeZone
        )
    }

    /// 編集できる残り時間(s1_29 の「あと 11 分」)。残りは切り上げ(30 秒なら「あと 1 分」)。
    /// 期限(投稿から 15 分。`CommunityComposerLimits.editWindowMinutes`)を過ぎたら nil。
    /// 15 分はクライアントの目安で、最終の判断はサーバー(保存は止めない)。
    static func editRemainingText(postCreatedAt: Date, now: Date) -> String? {
        let deadline = postCreatedAt.addingTimeInterval(TimeInterval(CommunityComposerLimits.editWindowMinutes * 60))
        let remaining = deadline.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        let minutes = Int((remaining / 60).rounded(.up))
        return "あと \(minutes) 分"
    }
}
