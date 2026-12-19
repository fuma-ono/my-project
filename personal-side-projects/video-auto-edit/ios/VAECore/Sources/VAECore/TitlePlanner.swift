import Foundation

/// 冒頭のタイトル(撮影日のテロップ。Python の vae/highlight/title.py の移植、Q-26)。
/// 使うのは撮影日だけ(場所・人の名前・ファイル名は使わない)。撮影日がわからなければ出さない。
/// 見た目はスタイルごと: Vlog = 左下に日付と曜日、シネマ = 下寄りの中央に字間を空けた日付、SNS = 出さない
public enum TitlePlanner {
    public static let weekday = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]

    /// 撮影日(その場所の暦の日付)
    public struct Day: Comparable, Hashable, Sendable {
        public var year: Int
        public var month: Int
        public var day: Int
        public init(_ y: Int, _ m: Int, _ d: Int) {
            year = y
            month = m
            day = d
        }
        public static func < (l: Day, r: Day) -> Bool { (l.year, l.month, l.day) < (r.year, r.month, r.day) }
        /// "2026-11-01"
        public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
        /// 月曜 = 0 … 日曜 = 6(Python の weekday と同じ)
        public var weekdayIndex: Int {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "UTC")!
            let d = cal.date(from: DateComponents(year: year, month: month, day: day))!
            return (cal.component(.weekday, from: d) + 5) % 7
        }
        /// "2026-11-01..." の先頭 10 文字から
        public init?(iso s: String) {
            let a = Array(s)
            guard a.count >= 10, a[4] == "-", a[7] == "-", let y = Int(String(a[0..<4])), let m = Int(String(a[5..<7])),
                  let d = Int(String(a[8..<10])), (1...12).contains(m), (1...31).contains(d) else { return nil }
            self.init(y, m, d)
        }
    }

    /// 動画のメタデータから撮影日。quickTime は iPhone の com.apple.quicktime.creationdate(時差つきの文字列)、
    /// utc は creation_time。前者を優先し、日付の部分をそのまま使う(撮った場所の日付)。後者は端末の時刻の日付にする
    public static func captureDay(quickTime: String?, utc: Date?, timeZone: TimeZone = .current) -> Day? {
        if let q = quickTime, let d = Day(iso: q), d.year >= 2000 { return d }                 // 時計が初期値のままの機器は使わない
        guard let u = utc else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: u)
        guard let y = c.year, y >= 2000, let m = c.month, let d = c.day else { return nil }   // 時計が初期値のままの機器(1970 年など)
        return Day(y, m, d)
    }

    public enum Align: String, Sendable { case lowerLeft, lowerCenter }

    /// 見た目(大きさは短辺に対する割合、表示は秒)
    public struct Look: Sendable {
        public var align: Align
        public var size: Double
        public var subSize: Double
        public var start: Double
        public var dur: Double
        public var fadeIn: Double
        public var fadeOut: Double
        public var bold: Bool
        /// 字間(字の大きさに対する割合)
        public var spacing: Double
        public var marginL: Double
        public var marginV: Double
        public var outline: Double
    }

    public static let looks: [String: Look] = [
        "vlog": Look(align: .lowerLeft, size: 0.075, subSize: 0.5, start: 0.3, dur: 3.0, fadeIn: 0.3, fadeOut: 0.4, bold: true,
                     spacing: 0.0, marginL: 0.06, marginV: 0.20, outline: 0.05),
        // シネマ: 中央の横の線(地平線)に重なると読めなかったため、下寄りの中央・縁取りを太く。字幕(下から 8%・2 行)より上
        "cinema": Look(align: .lowerCenter, size: 0.055, subSize: 0.0, start: 0.5, dur: 3.5, fadeIn: 0.8, fadeOut: 0.8, bold: false,
                       spacing: 0.35, marginL: 0.0, marginV: 0.30, outline: 0.08),
    ]

    public struct Title: Equatable, Sendable {
        public var style: String
        public var main: String
        public var sub: String
        public init(style: String, main: String, sub: String) {
            self.style = style
            self.main = main
            self.sub = sub
        }
    }

    static func two(_ x: Int) -> String { String(format: "%02d", x) }

    /// 日付の並び → (主の文字列, 添えの文字列)
    public static func textFor(_ days: [Day], fmt: String) -> (String, String) {
        let a = days.min()!, b = days.max()!
        if fmt == "cinema" {
            var main = "\(a.year) . \(two(a.month)) . \(two(a.day))"
            if b != a {
                main += b.year == a.year ? "  —  \(two(b.month)) . \(two(b.day))" : "  —  \(b.year) . \(two(b.month)) . \(two(b.day))"
            }
            return (main, "")
        }
        let main = "\(a.year).\(two(a.month)).\(two(a.day))"
        if b == a { return (main, weekday[a.weekdayIndex]) }
        return (main + (b.year == a.year ? " – \(two(b.month)).\(two(b.day))" : " – \(b.year).\(two(b.month)).\(two(b.day))"), "")
    }

    /// 採用した区間の動画の撮影日からタイトルを決める。出さないときは nil
    public static func plan(clips: [ClipAnalysis], segments: [PlanSegment], style: String?) -> Title? {
        let st = style ?? "vlog"
        guard looks[st] != nil else { return nil }
        let by = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<Int>()
        var days: [Day] = []
        for s in segments where !seen.contains(s.clip) {
            seen.insert(s.clip)
            if let iso = by[s.clip]?.captureDate, let d = Day(iso: iso) { days.append(d) }
        }
        guard !days.isEmpty else { return nil }
        let (main, sub) = textFor(days, fmt: st)
        return Title(style: st, main: main, sub: sub)
    }

    /// 表示する時間(短い動画では早めに消す)
    public static func span(style: String, total: Double) -> (Double, Double) {
        let look = looks[style] ?? looks["vlog"]!
        let s0 = min(look.start, total * 0.1)
        let s1 = min(s0 + look.dur, total * 0.6)
        return ((s0 * 100).rounded() / 100, (s1 * 100).rounded() / 100)
    }
}
