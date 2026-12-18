import Foundation

/// 字幕の 1 回の表示(時刻は完成動画の秒)
public struct SubtitleEvent: Sendable, Equatable {
    public var s: Double
    public var e: Double
    public var lines: [String]
    /// 声の始まり・終わり(語の時刻)
    public var srcS: Double
    public var srcE: Double
    public var sentenceEnd: Bool
    /// 1 行が幅に収まらなかった
    public var overflow: Bool
    public var short: Bool
    /// この表示が属する出力の区間(1 カット)。字幕はカットをまたがない
    public var segStart: Double
    public var segEnd: Double
    public var voiceStart: Double

    public init(s: Double, e: Double, lines: [String], srcS: Double? = nil, srcE: Double? = nil, sentenceEnd: Bool = true,
                overflow: Bool = false, segStart: Double = 0, segEnd: Double = .infinity, voiceStart: Double? = nil) {
        self.s = s
        self.e = e
        self.lines = lines
        self.srcS = srcS ?? s
        self.srcE = srcE ?? e
        self.sentenceEnd = sentenceEnd
        self.overflow = overflow
        self.short = false
        self.segStart = segStart
        self.segEnd = segEnd
        self.voiceStart = voiceStart ?? s
    }
}

/// 字幕の行分け・表示の分け方(Python の vae/subtitles.py の build_events などの移植)。
/// 改行の候補は、Python では BudouX の文節。端末では BudouX を使わず、文字の種類の切り替わり
/// (ひらがな → 漢字・カタカナ・英数字 =「助詞の後」)と句読点・かっこの前後を文節の境目の代わりにする
public struct SubtitleLayout {
    public static let sentEnd: Set<Character> = ["。", "？", "！", "?", "!"]
    static let commas: Set<Character> = ["、", ",", "，"]
    static let trailing: Set<Character> = ["、", "。", ",", "，"]
    static let breakAfter: Set<Character> = Set("、。,，！？!?…」』）)】")
    static let breakBefore: Set<Character> = Set("「『（(【")
    static let protect = try! NSRegularExpression(pattern:
        #"(?:[0-9０-９]+(?:[.,．][0-9０-９]+)?(?:年|月|日|時|分|秒|%|％|円|歳|個|回|人|倍|件|本|台|割|万|億)?)"#
        + #"(?:[0-9０-９]+(?:[.,．][0-9０-９]+)?(?:年|月|日|時|分|秒|半|%|％|円|歳|個|回|人|倍|件|本|台|割|万|億))*半?"#
        + #"|[A-Za-zＡ-Ｚａ-ｚ][A-Za-zＡ-Ｚａ-ｚ0-9０-９\-'’]*"#)

    /// 文字列の幅(画素)を測る
    public var measure: (String) -> Double
    /// 1 行に使える幅(画面の幅 − 左右の余白)
    public var maxWidth: Double
    /// 1 行の文字数の上限
    public var maxLineChars: Int?
    public var minDur = 0.8
    public var gap = 0.02
    public var hold = 0.3

    public init(measure: @escaping (String) -> Double, maxWidth: Double, maxLineChars: Int? = Captions.lineChars) {
        self.measure = measure
        self.maxWidth = maxWidth
        self.maxLineChars = maxLineChars
    }

    /// 字数から幅を見積もる(フォントで測れないとき。Python の Measurer の代わりと同じ式)
    public static func approxMeasure(fontSize fs: Double, outline: Double = 4) -> (String) -> Double {
        { t in t.reduce(0.0) { $0 + fs * ($1.unicodeScalars.first!.value < 0x2000 ? 0.55 : 1.0) } * 1.04 + 2 * outline }
    }

    /// 画面の幅・字の大きさから(Python の render と同じ: 左右の余白は幅の 6%)
    public static func forCanvas(width: Int, fontSize: Double, measure: ((String) -> Double)? = nil) -> SubtitleLayout {
        SubtitleLayout(measure: measure ?? approxMeasure(fontSize: fontSize), maxWidth: Double(width) - 2 * Double(Int(Double(width) * 0.06)))
    }

    static func stripTrailing(_ t: String) -> String {
        var a = Array(t)
        while let l = a.last, trailing.contains(l) { a.removeLast() }
        return String(a)
    }

    public func fits(_ t: String) -> Bool {
        measure(t) <= maxWidth && (maxLineChars == nil || Self.stripTrailing(t).count <= maxLineChars!)
    }

    func fits2(_ t: String) -> Bool { splitLines(t) != nil }

    static func isHiragana(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x309F).contains(u)
    }

    /// 文節の境目の代わり(BudouX の代わり)
    public static func phraseBoundaries(_ a: [Character]) -> [Int] {
        guard a.count > 1 else { return [] }
        var out: [Int] = []
        for p in 1..<a.count {
            let prev = a[p - 1], cur = a[p]
            if breakAfter.contains(cur) || cur == "ー" { continue }    // 句読点・閉じかっこ・長音の前では区切らない
            if breakAfter.contains(prev) || breakBefore.contains(cur) || (isHiragana(prev) && !isHiragana(cur)) {
                out.append(p)
            }
        }
        return out
    }

    static func isHiraOrLong(_ c: Character) -> Bool { isHiragana(c) || c == "ー" }        // Python の HIRA = [ぁ-ゖー]

    static func isKataKanji(_ c: Character) -> Bool {                                     // Python の KATA_KANJI = [ァ-ヺ一-龯々]
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x30A1...0x30FA).contains(u) || (0x4E00...0x9FAF).contains(u) || u == 0x3005
    }

    /// これ以上の文字数の文節には、中にも区切りの候補を足す(Q-28)
    public static let longPhrase = 6
    static let politeEnd = ["ました", "でした", "ません", "ます", "です"]
    /// 丁寧・過去の言い終わりの後に続いても、まだ同じ文節のひらがな(ですね・ましたけど・ますか・ですので …)
    static let politeCont: Set<Character> = Set("かねよけがしのでとなら")
    /// 「て・で」の後に続いても、まだ同じ文節のひらがな(ている・てる・ておく・てあげる・ても・ては・てほしい・てみる・てた …)
    static let teCont: Set<Character> = Set("いるおあくきもはほみたしすさゃにながかねよやのばんてで")

    /// 長い文節(ひらがなの多い文字起こし:「おいしくてまたきたいと」)の中の区切りの候補(文節の先頭からの位置)。
    /// 分けた両側が 2 文字以上になる位置だけ(Python の subtitles.inner_breaks、Q-28)
    /// 1. です・ます・ました・でした・ません の後  2. ひらがなの「〜て・〜で」の後(補助の言葉が続かない所)
    /// 3. 「〜たり・〜だり」の後  4. 引用の「と」の後に「おも・思」  5. 「を」の後
    public static func innerBreaks(_ ph: [Character]) -> [Int] {
        guard ph.count >= 4 else { return [] }
        var out: [Int] = []
        for p in 2..<(ph.count - 1) {
            let a = String(ph[0..<p]), nxt = ph[p], prev = ph[p - 1]
            let two = TextUtil.sub(ph, p, p + 2)
            var ok = false
            if politeEnd.contains(where: { a.hasSuffix($0) }) && (isKataKanji(nxt) || (isHiraOrLong(nxt) && !politeCont.contains(nxt))) {
                ok = true
            } else if (prev == "て" || prev == "で") && isHiraOrLong(ph[p - 2]) && isHiraOrLong(nxt) && !teCont.contains(nxt)
                        && !["ます", "まし", "ませ"].contains(two) {         // 「おもって/ます」(=ています)は分けない
                ok = true
            } else if (a.hasSuffix("たり") || a.hasSuffix("だり")) && isHiraOrLong(nxt) {
                ok = true
            } else if prev == "と" && (two == "おも" || nxt == "思") {
                ok = true
            } else if prev == "を" {
                ok = true
            }
            if ok { out.append(p) }
        }
        return out
    }

    public static func innerBreaks(_ s: String) -> [Int] { innerBreaks(Array(s)) }

    static func protectedSpans(_ text: String) -> [Range<Int>] {
        TextUtil.matches(protect, in: text).map { $0.range }.filter { $0.count > 1 }
    }

    /// 改行・分割してよい位置(文字の間の位置)と、読点の直後かどうか
    public func allowedBreaks(_ text: String) -> [(pos: Int, comma: Bool)] {
        let a = Array(text)
        let spans = Self.protectedSpans(text)
        func inside(_ p: Int) -> Bool { spans.contains { $0.lowerBound < p && p < $0.upperBound } }
        var out: [(Int, Bool)] = []
        // 文節の境目の代わり + 長い文節の中の候補(Q-28。境目の代わりはひらがなだけの長い並びを区切らないので、各文節に当てる)
        let bounds = Self.phraseBoundaries(a)
        var cands: [Int] = []
        for (x, y) in zip([0] + bounds, bounds + [a.count]) {
            if y - x >= Self.longPhrase { cands += Self.innerBreaks(Array(a[x..<y])).map { x + $0 } }
            if y < a.count { cands.append(y) }
        }
        for p0 in cands {
            var p = p0
            if p > 1, a[p - 1] == "と", ["いう", "いっ", "言う", "言っ"].contains(TextUtil.sub(a, p, p + 2)) {
                p -= 1                                               // 「かどうかと/いう」→「かどうか/という」
            }
            if !inside(p) && !out.contains(where: { $0.0 == p }) { out.append((p, Self.commas.contains(a[p - 1]))) }
        }
        out.sort { $0.0 < $1.0 }
        // 境目の無い長いまとまり(ひらがなだけの長い文など)は、保護範囲の外の任意の位置でも分けられるようにする
        let pts = [0] + out.map { $0.0 } + [a.count]
        var extra: [(Int, Bool)] = []
        for (x, y) in zip(pts, pts.dropFirst()) where y - x > 1 && !fits(TextUtil.sub(a, x, y)) {
            for p in (x + 1)..<y where !inside(p) { extra.append((p, false)) }
        }
        return (out + extra).sorted { $0.0 < $1.0 }.map { (pos: $0.0, comma: $0.1) }
    }

    /// 1 回の表示を最大 2 行に。収まらなければ nil
    public func splitLines(_ text: String) -> [String]? {
        if fits(text) { return [text] }
        let a = Array(text)
        var best: (score: Int, lines: [String])?
        for (p, comma) in allowedBreaks(text) {
            let x = TextUtil.sub(a, 0, p), y = TextUtil.sub(a, p, a.count)
            if fits(x) && fits(y) {
                let score = abs(x.count - y.count) - (comma ? 4 : 0)     // 読点の直後は 4 文字分の優遇
                if best == nil || score < best!.score { best = (score, [x, y]) }
            }
        }
        return best?.lines
    }

    /// 文を、2 行に収まる表示単位に分ける(動的計画法)。優先: 表示回数が少ない > 読点の直後で分ける > 長さが均等
    public func splitUnits(_ text: String) -> [String] {
        if fits2(text) { return [text] }
        let a = Array(text)
        let n = a.count
        var br: [Int: Bool] = [:]
        for (p, c) in allowedBreaks(text) { br[p] = c }
        let sortedBr = br.keys.sorted()
        let pts = sortedBr + [n]
        var best: [Int: (c: Int, nc: Int, mx: Int, parts: [String])] = [n: (0, 0, 0, [])]
        for i in ([0] + sortedBr).reversed() {
            for j in pts where j > i {
                guard let rest = best[j] else { continue }
                let piece = TextUtil.sub(a, i, j)
                guard fits2(piece) else { continue }
                let cand = (c: rest.c + 1, nc: rest.nc + ((j == n || br[j] == true) ? 0 : 1), mx: max(rest.mx, j - i),
                            parts: [piece] + rest.parts)
                if let cur = best[i] {
                    if (cand.c, cand.nc, cand.mx) < (cur.c, cur.nc, cur.mx) { best[i] = cand }
                } else {
                    best[i] = cand
                }
            }
        }
        return best[0]?.parts ?? [text]
    }

    /// 語(drop の語は除く)から、字幕の表示を作る(Python の subtitles.build_events)
    public func buildEvents(_ words: [TranscriptWord]) -> [SubtitleEvent] {
        // 1) 文に分ける。1 つの語の途中に文末記号があれば、文字数の比で時刻を配分して分ける
        var toks: [TranscriptWord] = []
        for w in words where !w.drop {
            let t = String(w.w.filter { !$0.isWhitespace })
            var parts: [String] = []
            var cur = ""
            for ch in t {
                cur.append(ch)
                if Self.sentEnd.contains(ch) {
                    parts.append(cur)
                    cur = ""
                }
            }
            if !cur.isEmpty { parts.append(cur) }
            if parts.count > 1 {
                let n = Double(t.count)
                var acc = 0.0
                for p in parts {
                    let s = w.s + (w.e - w.s) * acc / n
                    acc += Double(p.count)
                    toks.append(TranscriptWord(s: s, e: w.s + (w.e - w.s) * acc / n, w: p, p: w.p))
                }
            } else if !t.isEmpty {
                var x = w
                x.w = t
                toks.append(x)
            }
        }
        var sents: [[TranscriptWord]] = []
        var cur: [TranscriptWord] = []
        for w in toks {
            cur.append(w)
            if let l = w.w.last, Self.sentEnd.contains(l) {
                sents.append(cur)
                cur = []
            }
        }
        if !cur.isEmpty { sents.append(cur) }
        var events: [SubtitleEvent] = []
        for sent in sents {
            let text = sent.map { $0.w }.joined()
            var owner: [Int] = []
            for (i, w) in sent.enumerated() { owner += [Int](repeating: i, count: w.w.count) }
            var pos = 0
            let total = text.count
            for unit in splitUnits(text) {
                let len = unit.count
                guard len > 0, pos + len - 1 < owner.count else { continue }
                let i0 = owner[pos], i1 = owner[pos + len - 1]
                pos += len
                let shown = Self.stripTrailing(unit)
                let lines = splitLines(shown) ?? [shown]
                events.append(SubtitleEvent(s: sent[i0].s, e: sent[i1].e, lines: lines, srcS: sent[i0].s, srcE: sent[i1].e,
                                            sentenceEnd: pos == total, overflow: !lines.allSatisfy(fits)))
            }
        }
        // 2) 短すぎる表示を、同じ文の隣とまとめる(2 行に収まる場合)
        var merged: [SubtitleEvent] = []
        for ev in events {
            if let last = merged.last, (ev.e - ev.s < minDur || last.e - last.s < minDur), !last.sentenceEnd,
               let lines = splitLines(last.lines.joined() + ev.lines.joined()) {
                merged[merged.count - 1].e = ev.e
                merged[merged.count - 1].lines = lines
                merged[merged.count - 1].srcE = ev.srcE
                merged[merged.count - 1].sentenceEnd = ev.sentenceEnd
                continue
            }
            merged.append(ev)
        }
        // 3) 時刻の調整: 重なりを無くし、短い表示は空き時間に延ばし、短い空白は次まで延ばす
        for k in merged.indices {
            let nxt: Double? = k + 1 < merged.count ? merged[k + 1].s : nil
            let prv = k > 0 ? merged[k - 1].e : 0.0
            var ev = merged[k]
            ev.e = max(ev.e + 0.15, ev.s + 0.3)                       // 語の終わりから少し残す
            if let nx = nxt {
                if nx - ev.e < hold { ev.e = nx - gap }
                ev.e = min(ev.e, nx - gap)
            }
            if ev.e - ev.s < minDur {                                  // まだ短い: 後ろ → 前の順で空きを使う
                let roomAfter = (nxt.map { $0 - gap } ?? ev.s + minDur) - ev.e
                ev.e += max(0, min(roomAfter, minDur - (ev.e - ev.s)))
                if ev.e - ev.s < minDur { ev.s = max(prv + gap, ev.e - minDur) }
            }
            ev.short = ev.e - ev.s < minDur - 1e-6
            merged[k] = ev
        }
        // 4) それでも短い表示は、隣の文と同じ表示に 2 行で並べる(合計 2 行以内のとき)
        var out: [SubtitleEvent] = []
        var k = 0
        while k < merged.count {
            let ev = merged[k]
            if ev.short {
                if k + 1 < merged.count, ev.lines.count + merged[k + 1].lines.count <= 2 {
                    var nx = merged[k + 1]
                    nx.s = ev.s
                    nx.lines = ev.lines + nx.lines
                    nx.srcS = ev.srcS
                    nx.short = nx.e - nx.s < minDur - 1e-6
                    merged[k + 1] = nx
                    k += 1
                    continue
                }
                if let last = out.last, last.lines.count + ev.lines.count <= 2 {
                    var o = last
                    o.e = ev.e
                    o.lines = last.lines + ev.lines
                    o.srcE = ev.srcE
                    o.short = o.e - o.s < minDur - 1e-6
                    out[out.count - 1] = o
                    k += 1
                    continue
                }
            }
            out.append(ev)
            k += 1
        }
        return out
    }
}
