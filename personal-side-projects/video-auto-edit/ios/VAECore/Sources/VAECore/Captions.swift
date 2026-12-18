import Foundation

/// 正規表現の一致の範囲を、文字(Character)の位置で返す
enum TextUtil {
    static func matches(_ re: NSRegularExpression, in s: String) -> [(range: Range<Int>, groups: [Range<Int>?])] {
        let ns = NSRange(s.startIndex..<s.endIndex, in: s)
        func toInt(_ r: NSRange) -> Range<Int>? {
            guard r.location != NSNotFound, let rr = Range(r, in: s) else { return nil }
            let a = s.distance(from: s.startIndex, to: rr.lowerBound)
            return a..<(a + s[rr].count)
        }
        return re.matches(in: s, range: ns).compactMap { m in
            guard let r = toInt(m.range) else { return nil }
            return (r, (0..<m.numberOfRanges).map { toInt(m.range(at: $0)) })
        }
    }

    static func fullMatch(_ re: NSRegularExpression, _ s: String) -> Bool {
        let ns = NSRange(s.startIndex..<s.endIndex, in: s)
        guard let m = re.firstMatch(in: s, range: ns) else { return false }
        return m.range.location == 0 && m.range.length == ns.length
    }

    /// a[from..<to](範囲の外は切り詰める)
    static func sub(_ a: [Character], _ from: Int, _ to: Int) -> String {
        let lo = min(max(0, from), a.count), hi = min(max(lo, to), a.count)
        return String(a[lo..<hi])
    }
}

/// ハイライトの字幕の仕上げ(Python の vae/highlight/captions.py の移植、Q-25・Q-27)。
/// 言い淀み・合図・撮影の確認を出さない、1 行 16 文字まで、読む速さ 8 字/秒まで、日付・時刻・数量の漢数字を算用数字に
public enum Captions {
    public static let maxCPS = 8.0
    public static let lineChars = 16
    public static let leadSec = 0.3
    public static let lagSec = 0.3
    public static let minDur = 0.8
    public static let gap = 0.02
    static let punct: Set<Character> = Set("、。,，.!?！？…")
    static let interjections: Set<String> = Set(["はい", "じゃあ", "じゃ", "では", "よし", "さて", "おっけー", "オッケー", "ok", "うん",
                                                 "ええ", "おお", "わあ", "へえ", "ほう", "ほら", "あれ", "おー", "わー"].map { Fillers.canon($0).key })
    static let memo = try! NSRegularExpression(pattern:
        "^(?:これ|今)?(?:撮れて(?:る|ます|いる)|回って(?:る|ます)|録画(?:開始|中|して(?:る|ます))?|録れて(?:る|ます)|"
        + "テスト|てすと|マイクテスト)(?:か|かな|よね|よな|ね|な)?$")

    static func plain(_ text: String) -> String {
        String(text.filter { !punct.contains($0) && !$0.isWhitespace })
    }

    /// 読む文字数(空白・行の区切りを除く)
    public static func chars(_ lines: [String]) -> Int {
        lines.joined().filter { !$0.isWhitespace }.count
    }

    /// 句読点で終わる語までを 1 つの句にする
    static func phrases(_ words: [TranscriptWord]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var i0 = 0
        for (i, w) in words.enumerated() {
            let last = w.w.trimmingCharacters(in: .whitespacesAndNewlines).last
            if (last.map { punct.contains($0) } ?? false) || i == words.count - 1 {
                out.append(i0...i)
                i0 = i + 1
            }
        }
        return out
    }

    static func isFiller(_ text: String) -> Bool {
        let (key, long) = Fillers.canon(text)
        return !key.isEmpty && Fillers.classify(key, long) != nil
    }

    static func isInterjection(_ text: String) -> Bool {
        let (key, _) = Fillers.canon(text)
        return !key.isEmpty && (interjections.contains(key) || isFiller(text))
    }

    /// 撮影の確認など、見る人に向けていない発言か
    public static func isMemo(_ text: String) -> Bool {
        let t = plain(text)
        let stripped = text.filter { !"。.!?！？…".contains($0) && !$0.isWhitespace }
        var parts: [String] = []
        var cur = ""
        for ch in stripped {
            cur.append(ch)
            if "、,，".contains(ch) {
                parts.append(cur)
                cur = ""
            }
        }
        if !cur.isEmpty { parts.append(cur) }
        parts = parts.filter { !plain($0).isEmpty }
        return !t.isEmpty && (TextUtil.fullMatch(memo, t) || (parts.count > 1 && parts.allSatisfy { TextUtil.fullMatch(memo, plain($0)) }))
    }

    /// 発話の語から、字幕に出さない語に drop を付ける。発話ごと出さないときは (nil, 理由)
    public static func cleanWords(_ words: [TranscriptWord]) -> (words: [TranscriptWord]?, reason: String?) {
        var ws = words
        let (_, cands) = Fillers.detect(ws)
        for cd in cands where cd.key.count >= 2 && (cd.drop || (cd.kind == .always && cd.i0 == 0)) {
            for k in cd.i0...cd.i1 { ws[k].drop = true }              // 句読点の無い言い淀み(2 文字以上)。発話の頭の「えっと」も外す
        }
        let ph = phrases(ws)
        var leading = true
        for r in ph {
            let text = ws[r].map { $0.w }.joined()
            if isFiller(text) || (leading && isInterjection(text) && r.upperBound < ws.count - 1) {
                for k in r { ws[k].drop = true }
                continue
            }
            leading = false
        }
        let rest = ws.filter { !$0.drop }.map { $0.w }.joined()
        if plain(rest).isEmpty { return (nil, "言い淀みだけ") }
        let live = ph.filter { r in ws[r].contains { !$0.drop } }
        if live.allSatisfy({ r in isInterjection(ws[r].map { $0.w }.joined()) }) { return (nil, "合図・相づちだけ") }
        if isMemo(rest) { return (nil, "撮影の確認(メモ的な発言)") }
        return (ws, nil)
    }

    /// 読む速さを 8 字/秒までにする(その場で s・e を直す)。区間(1 カット)の外には延ばさない。戻り値: 直した後も速すぎる表示の数
    @discardableResult
    public static func fitReadingSpeed(_ evs: inout [SubtitleEvent], maxCPS: Double = maxCPS, lead: Double = leadSec,
                                       lag: Double = lagSec, minDur: Double = minDur, gap: Double = gap) -> Int {
        func need(_ ev: SubtitleEvent) -> Double { max(minDur, Double(chars(ev.lines)) / maxCPS) }
        for _ in 0..<2 {                                              // 譲った側が速くならないよう、2 回まわす
            for k in evs.indices {
                var short = need(evs[k]) - (evs[k].e - evs[k].s)
                if short <= 1e-6 { continue }
                let a = evs[k].segStart, b = evs[k].segEnd
                let hasN = k + 1 < evs.count, hasP = k > 0
                let sameN = hasN && evs[k + 1].segStart == a && evs[k + 1].segEnd == b
                let sameP = hasP && evs[k - 1].segStart == a && evs[k - 1].segEnd == b
                // ① 後ろの空き時間
                var lim = hasN ? min(b, evs[k + 1].s - gap) : b
                var d = min(short, max(0, lim - evs[k].e))
                evs[k].e += d
                short -= d
                // ② 声の少し前から出す
                lim = max(a, hasP ? evs[k - 1].e + gap : a, evs[k].voiceStart - lead)
                d = min(short, max(0, evs[k].s - lim))
                evs[k].s -= d
                short -= d
                // ③ 次の表示に譲ってもらう
                if short > 1e-6 && sameN {
                    let nx = evs[k + 1]
                    let room = min(nx.voiceStart + lag - nx.s, (nx.e - nx.s) - need(nx))
                    d = min(short, max(0, room))
                    if d > 0 && evs[k].e >= nx.s - gap - 1e-3 {
                        evs[k + 1].s += d
                        evs[k].e += d
                        short -= d
                    }
                }
                // ④ 前の表示に譲ってもらう
                if short > 1e-6 && sameP && evs[k].s <= evs[k - 1].e + gap + 1e-3 {
                    let pv = evs[k - 1]
                    let room = (pv.e - pv.s) - need(pv)
                    d = min(short, max(0, room), max(0, evs[k].s - (evs[k].voiceStart - lead)))
                    if d > 0 {
                        evs[k - 1].e -= d
                        evs[k].s -= d
                        short -= d
                    }
                }
            }
        }
        return evs.filter { Double(chars($0.lines)) / max(1e-3, $0.e - $0.s) > maxCPS + 0.05 }.count
    }

    // MARK: - 漢数字 → 算用数字(日付・時刻・数量)

    static let kdig: [Character: Int] = ["〇": 0, "零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    static let kunit: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
    static let counters = ["年", "月", "日", "時", "分", "秒", "歳", "才", "円", "回", "個", "本", "枚", "人", "件", "度", "階", "番", "号", "点",
                           "週", "ヶ月", "か月", "カ月", "キロ", "メートル", "センチ", "パーセント"]
    static let chain: Set<String> = ["年", "月", "時"]

    /// 漢数字の値。数として読めなければ nil(「万一」「七五三」など)
    public static func kanjiNumber(_ s: String) -> Int? {
        let a = Array(s)
        guard let first = a.first, first != "万", a.filter({ $0 == "万" }).count <= 1 else { return nil }
        if a.allSatisfy({ kdig[$0] != nil }) {                    // 位取りの無い並び: 「二〇二六」(年)だけ
            if a.count == 4 { return Int(a.map { String(kdig[$0]!) }.joined()) }
            return a.count == 1 ? kdig[a[0]] : nil
        }
        var total = 0, sec = 0
        var digit: Int? = nil
        var lastUnit = 1_000_000_000
        for c in a {
            if let d = kdig[c] {
                if digit != nil { return nil }
                digit = d
            } else if let u = kunit[c] {
                if u >= lastUnit { return nil }
                sec += (digit ?? 1) * u
                digit = nil
                lastUnit = u
            } else {                                               // 万
                sec += digit ?? 0
                if sec == 0 { return nil }
                total = sec * 10000
                sec = 0
                digit = nil
                lastUnit = 1_000_000_000
            }
        }
        return total + sec + (digit ?? 0)
    }

    static func fmt(_ v: Int) -> String { v >= 10000 && v % 10000 == 0 ? "\(v / 10000)万" : String(v) }

    /// 変換する範囲: [(始まり, 終わり, 算用数字)](文字の位置)。2 文字以上の数と、年・月・時に続く 1 文字の数だけ
    public static func numeralsIn(_ text: String) -> [(Int, Int, String)] {
        let a = Array(text)
        let numChars: Set<Character> = Set("〇零一二三四五六七八九十百千万")
        var out: [(Int, Int, String)] = []
        var chainedUntil = -1
        var i = 0
        while i < a.count {
            guard numChars.contains(a[i]) else {
                i += 1
                continue
            }
            var j = i
            while j < a.count && numChars.contains(a[j]) { j += 1 }
            let rest = String(a[j...])
            if let counter = counters.first(where: { rest.hasPrefix($0) }) {   // 数の後に単位が続くときだけ
                let n = String(a[i..<j])
                if let v = kanjiNumber(n), !(n.count == 1 && i != chainedUntil) {
                    out.append((i, j, fmt(v)))
                    if chain.contains(counter) { chainedUntil = j + counter.count }
                }
            }
            i = j
        }
        return out
    }

    /// 語の並びの漢数字(日付・時刻・数量)を算用数字にする。数が語をまたぐときは、最初の語に数を入れ、残りの語から数の部分を除く
    public static func arabicNumerals(_ words: [TranscriptWord]) -> [TranscriptWord] {
        var ws = words
        var starts: [Int] = []
        var text = ""
        for w in words {
            starts.append(text.count)
            text += w.w
        }
        for (a, b, rep) in numeralsIn(text).reversed() {
            let idx = words.indices.filter { starts[$0] < b && starts[$0] + words[$0].w.count > a }
            guard let i0 = idx.first, let i1 = idx.last else { continue }
            for i in idx {
                // 後ろから直すので、今の語の文字列の a より前・b より後ろ(元の位置)はそのまま使える(1 語に 2 つの数があっても壊れない)
                let cur = Array(ws[i].w), o = starts[i]
                let keepL = i == i0 ? TextUtil.sub(cur, 0, a - o) : ""
                let keepR = i == i1 ? TextUtil.sub(cur, b - o, cur.count) : ""
                ws[i].w = keepL + (i == i0 ? rep : "") + keepR
            }
            if i1 != i0 && ws[i1].w.isEmpty { ws[i0].e = words[i1].e }
        }
        return ws
    }

    /// 直後に同じ言い回しが繰り返されるとき(「これは、これは何でしょう」)、前の繰り返しを取り除く(Python の render.dedupe_repeats)
    public static func dedupeRepeats(_ words: [TranscriptWord], minChars: Int = 3) -> [TranscriptWord] {
        var out = words
        let skip: Set<Character> = Set("、,，。 　")
        guard let re = try? NSRegularExpression(pattern: "(.{\(minChars),12}?)\\1") else { return out }
        for _ in 0..<4 {
            let text = Array(out.map { $0.w }.joined())
            var starts: [Int] = []
            var pos = 0
            for w in out {
                starts.append(pos)
                pos += w.w.count
            }
            let plainIdx = text.indices.filter { !skip.contains(text[$0]) }
            let s = String(plainIdx.map { text[$0] })
            guard let m = TextUtil.matches(re, in: s).first, let g = m.groups.count > 1 ? m.groups[1] : nil else { break }
            let a = plainIdx[m.range.lowerBound], b = plainIdx[m.range.lowerBound + g.count - 1] + 1
            let drop = out.indices.filter { starts[$0] >= a && starts[$0] + out[$0].w.count <= b + 1 }
            let covered = drop.reduce(0) { $0 + out[$1].w.count }
            if drop.isEmpty || covered < (b - a) - 3 { break }       // 語の境目が合わない
            let ds = Set(drop)
            out = out.indices.filter { !ds.contains($0) }.map { out[$0] }
        }
        return out
    }
}
