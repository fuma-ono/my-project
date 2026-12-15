import Foundation

/// 『市場分析』の表示用の整形(純ロジック。テストできるよう View から分けている)。
enum MarketAnalysisFormat {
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

    /// 経済指標 1 件のコンパクト表示。値(大きめ)・前回と変化(1 行)・値が出せない項目の理由(別行)。
    struct MacroLine: Equatable {
        let label: String
        let value: String
        /// 例 `(前回 2.9%・↑ +0.1%・対象 2026-10)`。出せる項目だけを並べる。無ければ nil。
        let context: String?
        /// 前回値・変化が無い理由(0 で埋めない)。両方が同じ理由なら 1 つにまとめる。
        let missingNote: String?
    }

    static func macroLine(_ row: MarketMacroRow) -> MacroLine {
        switch row.reading {
        case .missing(let reason):
            return MacroLine(label: row.label, value: MarketAnalysisText.missingText(reason), context: nil, missingNote: nil)
        case .available(let reading):
            var parts: [String] = []
            var notes: [String] = []
            switch reading.previous {
            case .available(let number): parts.append("前回 " + macroValue(number.value, unit: reading.unit))
            case .missing(let reason): notes.append("前回: " + MarketAnalysisText.missingText(reason))
            }
            switch reading.change {
            case .available(let value): parts.append(change(value, unit: reading.unit))
            case .missing(let reason): notes.append("変化: " + MarketAnalysisText.missingText(reason))
            }
            if let period = reading.referencePeriod { parts.append("対象 " + period) }
            var note: String? = nil
            if let previousReason = reading.previous.missingReason, let changeReason = reading.change.missingReason,
               previousReason.code == changeReason.code {
                note = "前回・変化: " + MarketAnalysisText.missingText(previousReason)
            } else if !notes.isEmpty {
                note = notes.joined(separator: "\n")
            }
            return MacroLine(
                label: row.label,
                value: macroValue(reading.value, unit: reading.unit),
                context: parts.isEmpty ? nil : "(" + parts.joined(separator: "・") + ")",
                missingNote: note
            )
        }
    }
}
