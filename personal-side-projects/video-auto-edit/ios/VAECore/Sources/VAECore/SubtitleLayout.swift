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
    /// 文節の分け方(BudouX の代わり)。nil なら文字の種類の切り替わり(`phrases(_:)`)。テストで決まった文節を入れるため
    public var phraser: ((String) -> [String])? = nil
    /// 分けてはいけない位置の規則(Q-32、バンドルの linebreak_rules.json)
    public var rules: LinebreakRules = .shared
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

    /// 表示単位 t が 2 行に収まるか(Python の subtitles.unit_fits、Q-34)。単位の終わりの「、。,，」は消してから表示するので、
    /// 消した後の文字で測る。「？」「！」と、1 行目の終わり・行の途中に残る「、」は表示するので幅に数える
    public func unitFits(_ t: String) -> Bool { splitLines(Self.stripTrailing(t)) != nil }

    func unitFits(_ t: String, fallback: Bool) -> Bool { splitLines(Self.stripTrailing(t), fallback: fallback) != nil }

    func fits2(_ t: String) -> Bool { unitFits(t) }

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

    /// 文節の境目の代わりで分けた文節
    public static func phrases(_ text: String) -> [String] {
        let a = Array(text)
        let b = phraseBoundaries(a)
        return zip([0] + b, b + [a.count]).map { String(a[$0.0..<$0.1]) }
    }

    static func isHiraOrLong(_ c: Character) -> Bool {                                    // Python の HIRA = [ぁ-ゖー]
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x3096).contains(u) || c == "ー"
    }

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

    /// 分けてはいけない範囲(Q-32、Python の subtitles.no_break_spans)。重なる範囲はまとめる(接するだけはまとめない)
    /// 1. `words` のひらがなの語・語幹(「あそび」「おしたり」「かんがえ」)の範囲(2 文字以上)
    /// 2. `no_line_start` の文字(小さい仮名・ー・ん)の位置 i ごとの [i−1, i+1)(行の頭に来ない:「じ/ゅんび」)
    public static func noBreakSpans(_ text: String, rules: LinebreakRules = .shared) -> [Range<Int>] {
        let a = Array(text)
        var spans: [(Int, Int)] = []
        for rx in rules.words {
            spans += TextUtil.matches(rx, in: text).map { $0.range }.filter { $0.count > 1 }.map { ($0.lowerBound, $0.upperBound) }
        }
        if a.count > 1 {
            for i in 1..<a.count where rules.noLineStart.contains(a[i]) { spans.append((i - 1, i + 1)) }
        }
        spans.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        var merged: [(Int, Int)] = []
        for (x, y) in spans {
            if let last = merged.last, x < last.1 {
                merged[merged.count - 1] = (last.0, max(last.1, y))
            } else {
                merged.append((x, y))
            }
        }
        return merged.map { $0.0..<$0.1 }
    }

    /// 区切り p が分けてはいけない範囲の内側なら範囲の頭へ寄せる。頭が文の先頭なら nil(区切りを捨てる)(Python の shift_out_of_words)
    public static func shiftOutOfWords(_ p: Int, _ spans: [Range<Int>]) -> Int? {
        for r in spans where r.lowerBound < p && p < r.upperBound {
            return r.lowerBound > 0 ? r.lowerBound : nil
        }
        return p
    }

    static let sentencePunct: Set<Character> = Set("、。,，?？!！")

    /// 文節の境目を、ひらがなの規則で直したもの(Q-32、Python の subtitles.phrase_bounds)
    /// 1. ひらがな 1 文字だけの文節: 助詞(`single_kana_attach_previous`)で前の文節の最後が句読点でなければ前に付ける
    ///    (「公園/に/行く」→「公園に/行く」)。そうでなく次の文節がひらがなで始まるなら次に付ける(「あ/そびに」→「あそびに」)。
    ///    判定は元の文節で 1 回だけ  2. 分けてはいけない範囲の内側の境目は範囲の頭へ寄せる(同じ位置は 1 つに)
    public static func phraseBounds(_ phrases: [String], spans: [Range<Int>], rules: LinebreakRules = .shared) -> [Int] {
        let phs = phrases.map { Array($0) }
        var bounds: [Int] = []
        var pos = 0
        for ph in phs.dropLast() {
            pos += ph.count
            bounds.append(pos)
        }
        var drop = Set<Int>()
        for (k, ph) in phs.enumerated() {
            guard ph.count == 1, isHiraOrLong(ph[0]) else { continue }
            let prevOK = k > 0 && !(phs[k - 1].last.map { sentencePunct.contains($0) } ?? true)
            if rules.singleKanaAttachPrevious.contains(ph[0]) && prevOK {
                drop.insert(k - 1)                                   // 前の文節との境目を消す
            } else if k < phs.count - 1, let f = phs[k + 1].first, isHiraOrLong(f) {
                drop.insert(k)                                       // 次の文節との境目を消す
            }
        }
        var out: [Int] = []
        for (k, p0) in bounds.enumerated() where !drop.contains(k) {
            if let p = shiftOutOfWords(p0, spans), !out.contains(p) { out.append(p) }
        }
        return out.sorted()
    }

    /// 改行の位置の好み(Q-33)を 1 つの文で何度も調べるための入れ物。正規表現は文全体の NSString に範囲を指定して当てる
    /// (既定の「範囲の端を ^・$ の端にする」「範囲の外を見ない」で、Python の text[:p] / text[p:] に当てるのと同じ)
    struct Ranker {
        /// 文全体(NSString のまま持ち、正規表現に毎回同じものを渡す)
        let s: String
        /// 文字 k の前までの UTF-16 の長さ
        let off: [Int]
        let groups: [LinebreakRules.BreakPreference]

        init(_ a: [Character], rules: LinebreakRules) {
            s = NSString(string: String(a)) as String
            var o = [0]
            for c in a { o.append(o.last! + c.utf16.count) }
            off = o
            groups = rules.preferredBreakAfter
        }

        func rank(_ p: Int) -> Int? {
            guard p > 0, p < off.count - 1 else { return nil }
            let before = NSRange(location: 0, length: off[p]), after = NSRange(location: off[p], length: off[off.count - 1] - off[p])
            for (r, g) in groups.enumerated()
            where g.patterns.contains(where: { $0.before.firstMatch(in: s, range: before) != nil && $0.after.firstMatch(in: s, range: after) != nil }) {
                return r
            }
            return nil
        }
    }

    /// 位置 p が `preferred_break_after` の何番目の組に当たるか(当たらなければ nil)。Python の subtitles.preferred_rank(Q-33)
    public static func preferredRank(_ text: String, _ p: Int, rules: LinebreakRules = .shared) -> Int? {
        Ranker(Array(text), rules: rules).rank(p)
    }

    /// 改行・分割してよい位置と、読点の直後かどうかと、位置の重み(小さいほど良い。`break_penalty`)と、位置の種類
    /// (`preferred_break_after` の組の名前、または boundary / inner / any)。Python の subtitles.ranked_breaks(Q-33)
    /// 候補: 1. 文節の境目(`phraseBounds`) 2. 6 文字以上の文節の中の Q-28 の候補(`innerBreaks`)
    /// 3. 6 文字以上の文節の中で `preferred_break_after` に当たる位置(分けた両側が 2 文字以上、分けてはいけない範囲の内側は除く)
    /// 候補が 1 つも無く 1 行に収まらないときは、保護範囲・分けてはいけない範囲の外の任意の位置(それも無ければ保護範囲の外の任意の位置。重みは any、好みは見ない)。
    /// `fallback` が true のとき(Swift だけ): 上の候補で 1 行・2 行に収まる分け方が無いときの予備として、候補と候補の間が
    /// 1 行に収まらない所にも任意の位置を足す(分けてはいけない範囲の外を選び、外が無い所だけ内側も使う)
    public func rankedBreaks(_ text: String, fallback: Bool = false) -> [(pos: Int, comma: Bool, penalty: Int, kind: String)] {
        let a = Array(text)
        let spans = Self.protectedSpans(text)
        func inside(_ p: Int) -> Bool { spans.contains { $0.lowerBound < p && p < $0.upperBound } }
        // 文節(BudouX の代わり)の境目を Q-32 の規則で直す
        let nb = Self.noBreakSpans(text, rules: rules)
        let bounds = Self.phraseBounds(phraser?(text) ?? Self.phrases(text), spans: nb, rules: rules)
        let ranker = Ranker(a, rules: rules)
        var memo: [Int: Int?] = [:]
        func rank(_ p: Int) -> Int? {
            if let r = memo[p] { return r }
            let r = ranker.rank(p)
            memo[p] = .some(r)
            return r
        }
        var kind: [Int: String] = [:]                                  // 位置 -> "boundary" / "inner"
        // 直した境目 + 長い文節の中の候補(Q-28・Q-33。境目の代わりはひらがなだけの長い並びを区切らないので、各文節に当てる)
        let starts = [0] + bounds, ends = bounds + [a.count]
        for k in starts.indices {
            let x = starts[k], y = ends[k]
            var cands: [(Int, String)] = []
            if y - x >= Self.longPhrase {
                cands += Self.innerBreaks(Array(a[x..<y])).map { (x + $0, "inner") }
                if x + 2 < y - 1 {
                    for p in (x + 2)..<(y - 1) where rank(p) != nil && Self.shiftOutOfWords(p, nb) == p { cands.append((p, "inner")) }
                }
            }
            if k < ends.count - 1 { cands.append((y, "boundary")) }
            for (p0, kd) in cands {
                guard var p = Self.shiftOutOfWords(p0, nb) else { continue }
                if p > 1, a[p - 1] == "と", ["いう", "いっ", "言う", "言っ"].contains(TextUtil.sub(a, p, p + 2)) {
                    p -= 1                                           // 「かどうかと/いう」→「かどうか/という」
                }
                if !inside(p) && (kind[p] == nil || kd == "boundary") { kind[p] = kd }
            }
        }
        let pen = rules.breakPenalty
        var out: [(pos: Int, comma: Bool, penalty: Int, kind: String)] = kind.keys.sorted().map { p -> (pos: Int, comma: Bool, penalty: Int, kind: String) in
            let kd = kind[p]!
            if let r = rank(p) {
                return (p, Self.commas.contains(a[p - 1]), r < pen.preferred.count ? pen.preferred[r] : 0, rules.preferredBreakAfter[r].name)
            }
            return (p, Self.commas.contains(a[p - 1]), kd == "boundary" ? pen.boundary : pen.inner, kd)
        }
        func anyBreaks(_ ps: [Int]) -> [(pos: Int, comma: Bool, penalty: Int, kind: String)] {
            ps.map { (pos: $0, comma: Self.commas.contains(a[$0 - 1]), penalty: pen.any, kind: "any") }
        }
        if out.isEmpty && !fallback {
            // 文節の境目が無い長い語などは、保護範囲の外の任意の位置(分けてはいけない範囲の内側も避ける)。Python と同じ。
            // ただし 1 行に収まる文には足さない(前からの Swift の決まり。分ける必要が無いので結果の行は同じ)
            if fits(text) { return [] }
            let free = a.count > 1 ? (1..<a.count).filter { !inside($0) } : []
            let good = free.filter { Self.shiftOutOfWords($0, nb) == $0 }
            return anyBreaks(good.isEmpty ? free : good)
        }
        guard fallback else { return out }
        // 予備(Swift だけ): 候補の無い長いまとまりで 1 行に収まらない所は、保護範囲の外の任意の位置でも分けられるようにする。
        // 分けてはいけない範囲(Q-32)の外を選び、それが 1 つも無い所だけ範囲の内側も使う。任意の位置の重みは any(好みは見ない)
        let pts = [0] + out.map { $0.pos } + [a.count]
        for (x, y) in zip(pts, pts.dropFirst()) where y - x > 1 && !fits(TextUtil.sub(a, x, y)) {
            let free = ((x + 1)..<y).filter { !inside($0) }
            let good = free.filter { Self.shiftOutOfWords($0, nb) == $0 }
            out += anyBreaks(good.isEmpty ? free : good)
        }
        return out.sorted { $0.pos < $1.pos }
    }

    /// 改行・分割してよい位置(文字の間の位置)と、読点の直後かどうか(Python の subtitles.allowed_breaks)
    public func allowedBreaks(_ text: String, fallback: Bool = false) -> [(pos: Int, comma: Bool)] {
        rankedBreaks(text, fallback: fallback).map { (pos: $0.pos, comma: $0.comma) }
    }

    /// 1 回の表示を最大 2 行に。収まらなければ nil。
    /// 選び方: 両方の行が収まる候補のうち、文字数の差 +(読点の直後なら −4、それ以外は位置の重み)が最小(同点は前の位置)。Q-33。
    /// Python と同じ候補で収まらないときだけ、予備の任意の位置(`rankedBreaks(fallback: true)`)でも探す(Swift だけ)
    public func splitLines(_ text: String) -> [String]? {
        splitLines(text, fallback: false) ?? splitLines(text, fallback: true)
    }

    /// Python の split_lines と同じ候補だけ(fallback = false)、または予備の任意の位置も含めて(true)
    public func splitLines(_ text: String, fallback: Bool) -> [String]? {
        if fits(text) { return [text] }
        let a = Array(text)
        var best: (score: Int, lines: [String])?
        for b in rankedBreaks(text, fallback: fallback) {
            let x = TextUtil.sub(a, 0, b.pos), y = TextUtil.sub(a, b.pos, a.count)
            if fits(x) && fits(y) {
                let score = abs(x.count - y.count) + (b.comma ? -4 : b.penalty)   // 読点の直後は 4 文字分の優遇。それ以外は位置の重み
                if best == nil || score < best!.score { best = (score, [x, y]) }
            }
        }
        return best?.lines
    }

    /// 文を、2 行に収まる表示単位に分ける(動的計画法、後ろから)。
    /// 優先: 表示回数が少ない > 読点の直後以外で分ける回数が少ない > 最も長い単位の文字数 + 分けた位置の重みの和 が小さい(Q-33)。
    /// `unit_like_comma` の組(句読点の無い言い終わり「〜ました/」)の位置は読点の直後と同じに数える(回数に数えず重みも 0)。
    /// 「2 行に収まるか」は終わりの「、。」を消した後の、表示する文字で見る(`unitFits`、Q-34)。
    /// まず Python と同じ候補・同じ「2 行に収まるか」で分け、分け方が無いときだけ予備の任意の位置も使う(Swift だけ。Python はそのまま 1 つの表示で、はみ出しとして記録)
    public func splitUnits(_ text: String) -> [String] {
        splitUnits(text, fallback: false) ?? splitUnits(text, fallback: true) ?? [text]
    }

    func splitUnits(_ text: String, fallback: Bool) -> [String]? {
        // 2 行に収まるかは、表示する文字(終わりの「、。」を消した後)で見る(Q-34)
        if unitFits(text, fallback: fallback) { return [text] }
        let a = Array(text)
        let n = a.count
        let likeComma = rules.breakPenalty.unitLikeComma
        var br: [Int: (comma: Bool, pen: Int)] = [:]
        for b in rankedBreaks(text, fallback: fallback) { br[b.pos] = (b.comma || likeComma.contains(b.kind), b.penalty) }
        let sortedBr = br.keys.sorted()
        let pts = sortedBr + [n]
        var best: [Int: (c: Int, nc: Int, mx: Int, pw: Int, parts: [String])] = [n: (0, 0, 0, 0, [])]
        for i in ([0] + sortedBr).reversed() {
            for j in pts where j > i {
                guard let rest = best[j] else { continue }
                let piece = TextUtil.sub(a, i, j)
                guard unitFits(piece, fallback: fallback) else { continue }
                let (comma, pen) = br[j] ?? (true, 0)
                let free = j == n || comma
                let cand = (c: rest.c + 1, nc: rest.nc + (free ? 0 : 1), mx: max(rest.mx, j - i), pw: rest.pw + (free ? 0 : pen),
                            parts: [piece] + rest.parts)
                if let cur = best[i] {
                    if (cand.c, cand.nc, cand.mx + cand.pw) < (cur.c, cur.nc, cur.mx + cur.pw) { best[i] = cand }
                } else {
                    best[i] = cand
                }
            }
        }
        return best[0]?.parts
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
               let lines = splitLines(last.lines.joined() + ev.lines.joined(), fallback: false) {   // Python と同じ候補で 2 行に収まるときだけ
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
