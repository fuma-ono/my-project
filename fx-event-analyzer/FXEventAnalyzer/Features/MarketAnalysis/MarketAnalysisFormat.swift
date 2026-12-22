import Foundation

/// 『市場分析』の表示用の整形(純ロジック。テストできるよう View から分けている)。
enum MarketAnalysisFormat {
    /// 画面下の「最終更新」行と「更新が遅れています」チップの表示内容。
    struct Freshness: Equatable {
        /// 例 `最終更新 12/22 09:30`。時刻が分からないときは nil(行を出さない)。
        let lastUpdatedText: String?
        let isStale: Bool
    }

    /// `meta.data_as_of` から表示内容を作る。nil(キーなし)なら nil = 何も出さない。
    /// 遅れの判定は、サーバーの `is_stale` か、手元の時計で基準時間超(キャッシュされた古い応答も拾う)のどちらか。
    static func freshness(_ dataAsOf: MarketDataAsOf?, now: Date, timeZone: TimeZone) -> Freshness? {
        guard let dataAsOf else { return nil }
        let date = dataAsOf.asOf.flatMap { BackendDate.parse($0) }
        let localStale = date.map { now.timeIntervalSince($0) > dataAsOf.staleAfterHours * 3600 } ?? false
        let text = date.map { "最終更新 " + AppPreferences.format($0, pattern: "MM/dd HH:mm", timeZone: timeZone) }
        return Freshness(lastUpdatedText: text, isStale: dataAsOf.isStale || localStale)
    }

    /// 政策金利の値。POINT は `3.75%`、RANGE は `3.75〜4.00%`(下限・上限を 1 つにまとめない)。
    static func policyValue(_ value: MarketPolicyValue) -> String {
        switch value {
        case .point(let percent):
            return String(format: "%.2f%%", percent)
        case .range(let lower, let upper):
            return String(format: "%.2f〜%.2f%%", lower, upper)
        }
    }

    /// 経済指標の数値。小数は最大 3 桁(末尾の 0 は落とす)、桁区切りなし。
    static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 3
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func macroValue(_ value: Double, unit: String?) -> String {
        number(value) + (unit ?? "")
    }

    static func changeArrow(_ direction: MarketChangeDirection) -> String {
        switch direction {
        case .up: return "↑"
        case .down: return "↓"
        case .flat: return "→"
        case .unknown: return ""
        }
    }

    /// 前回値からの変化(絶対値。符号つき)。例 `↑ +0.1`。
    static func change(_ change: MarketMacroChange, unit: String?) -> String {
        let sign = change.absolute > 0 ? "+" : ""
        let arrow = changeArrow(change.direction)
        return (arrow.isEmpty ? "" : arrow + " ") + sign + number(change.absolute) + (unit ?? "")
    }

    static func policyDirection(_ direction: MarketPolicyDirection) -> String {
        switch direction {
        case .hike: return "引き上げ"
        case .cut: return "引き下げ"
        case .unknown: return "変更"
        }
    }

    /// `YYYY-MM-DD` はそのまま、ISO 日時は指定のタイムゾーンの日付にする。読めなければ元の文字列の先頭 10 文字。
    static func day(_ raw: String, timeZone: TimeZone) -> String {
        if raw.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return raw }
        guard let date = BackendDate.parse(raw) else { return String(raw.prefix(10)) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 次回会合の日付の文言。会合期間があれば `開始〜終了`、なければ公表予定の日付。あと何日かを添える。
    static func meeting(_ meeting: MarketNextMeeting, timeZone: TimeZone) -> String {
        let dates: String
        if let period = meeting.meeting {
            dates = period.startDate == period.endDate ? period.endDate : "\(period.startDate)〜\(period.endDate)"
        } else {
            dates = day(meeting.releaseAt, timeZone: timeZone)
        }
        let remaining = meeting.daysUntil == 0 ? "本日" : "あと \(meeting.daysUntil) 日"
        return "\(dates)(\(remaining))" + (meeting.isProvisional ? MarketAnalysisText.provisionalMeeting : "")
    }

    /// 次回の発表予定の表示。日本時間で `12/23 22:30`(DATE_ONLY は日付だけ)。暫定なら印を添える。読めなければ nil。
    static func nextRelease(_ release: MarketNextRelease) -> String? {
        guard let date = BackendDate.parse(release.releaseAt) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? TimeZone(secondsFromGMT: 9 * 3600) ?? .current
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        var text = "\(parts.month ?? 0)/\(parts.day ?? 0)"
        if release.releasePrecision != "DATE_ONLY" {
            text += String(format: " %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        return MarketAnalysisText.nextReleaseLabel + " " + text + (release.isProvisional ? MarketAnalysisText.provisionalReleaseMark : "")
    }

    /// 経済指標 1 件の 1 行表示。ラベル・値・変化・次回の発表予定をそれぞれ 1 行に収める(折り返さない)。
    struct MacroLine: Equatable {
        let label: String
        /// 値。出せない項目は短い理由(0 で埋めない)。
        let value: String
        /// 値が出せない項目か(表示の色を変える)。
        let isMissing: Bool
        /// 前回値からの変化(例 `↑ +0.1%`)。出せないときは短い理由。値が無い項目は nil。
        let change: String?
        /// 前回値・対象期間(画面では出さず、読み上げ用)。
        let detail: String?
        /// 次回の発表予定(例 `次回 12/23 22:30`)。予定が無ければ nil。
        let nextRelease: String?
    }

    static func macroLine(_ row: MarketMacroRow) -> MacroLine {
        let next: String? = row.nextRelease.value.flatMap { nextRelease($0) }
        switch row.reading {
        case .missing(let reason):
            return MacroLine(label: row.label, value: MarketAnalysisText.shortMissingText(reason), isMissing: true,
                             change: nil, detail: MarketAnalysisText.missingText(reason), nextRelease: next)
        case .available(let reading):
            var details: [String] = []
            if let previous = reading.previous.value { details.append("前回 " + macroValue(previous.value, unit: reading.unit)) }
            if let period = reading.referencePeriod { details.append("対象 " + period) }
            let changeText: String
            switch reading.change {
            case .available(let value): changeText = change(value, unit: reading.unit)
            case .missing(let reason): changeText = MarketAnalysisText.shortMissingText(reason)
            }
            return MacroLine(label: row.label, value: macroValue(reading.value, unit: reading.unit), isMissing: false,
                             change: changeText, detail: details.isEmpty ? nil : details.joined(separator: "・"), nextRelease: next)
        }
    }
}
