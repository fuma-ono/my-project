import Foundation

/// 「AIに再編集を依頼」の「修正したい内容を教えてください（任意）」の文(200 字まで)を、端末の中の決まり(言葉の一覧)で
/// 本当に変えられる設定に読み替える(2026-12-31、オーナーの原画「それも作って」)。
/// 文はどこにも送らない(読み替えは端末の中だけ。AI のモデルも使わない)。読めた所は `applied`、読めなかった文の区切りは
/// `unknown` に入れ、画面に「反映する内容」と「この内容は反映できません」を作る前に出す(何でもわかるふりをしない)。
///
/// 読める言い方(区切り = 「、」「。」「,」「！」「？」・改行・「/」。区切りごとに見る。同じ項目が 2 回出たら後のもの):
/// - 明るさ: 明るく・明るめ・明るい・暗すぎ・暗いので → +1 / 暗く・暗め・暗い雰囲気・明るすぎ・まぶしい・明るさを下げ → −1
/// - 色: 鮮やか・あざやか・色を濃く・色濃く・彩度を上げ・ビビッド・カラフル・派手 → +1 /
///   落ち着いた色・色を薄く・淡い・彩度を下げ・地味・控えめな色 → −1
/// - 字幕(字幕・テロップ・キャプション)+ 付け・つけ・追加・入れ・あり・ほしい・出して・表示 → あり / 消・外・なし・いらな・不要・オフ・非表示 → なし
/// - 日付(日付・撮影日・タイトル・日にち)+ 上と同じ言葉 → あり / なし
/// - 長さ: 短く・短め・コンパクト・長すぎ → 短め(0.65 倍)/ 長く・長め・短すぎ → 長め(1.5 倍)/ 「30秒」「1分」→ その長さ(8〜180 秒)
/// - テンポ: テンポよく・テンポを上げ・テンポアップ・速く・スピーディ・サクサク・リズミカル・カットを短く → 速め /
///   ゆっくり・ゆったり・のんびり・テンポを落と・テンポを下げ・カットを長く → ゆっくり
/// - 音楽(音楽・BGM・曲・ミュージック): なし・いらな・不要・消・外・オフ・止め → なし / 静か・落ち着いた・穏やか・控えめ → 静かな曲 /
///   明るい・元気・にぎやか・アップテンポ・楽しい → 明るい曲 / 付け・入れ・あり・ほしい・流し → あり。「静かに」だけでも静かな曲
/// - 向き: 縦に・縦長・縦向き → SNS用（縦）/ 横に・横長・横向き → (縦のときだけ)Vlog
public struct ReeditRequest: Sendable, Equatable {
    public enum Music: String, Sendable, Equatable {
        case off, on, calm, lively
    }
    public enum Orientation: String, Sendable, Equatable {
        case portrait, landscape
    }

    /// 明るさ(+1 明るく / −1 暗く / 0 そのまま)
    public var brightness = 0
    /// 色の鮮やかさ(+1 / −1 / 0)
    public var vivid = 0
    /// 字幕(nil = そのまま)
    public var subtitles: Bool?
    /// 撮影日のタイトル(nil = そのまま)
    public var title: Bool?
    /// 長さ(+1 長め / −1 短め / 0)。seconds があればそちらを使う
    public var length = 0
    /// 長さの秒数(「30秒」「1分」。8〜180 に収める)
    public var seconds: Double?
    /// 頼んだ秒数(収める前。「5分」なら 300。収めたときに「反映できません」で知らせる)
    public var requestedSeconds: Double?
    /// カットのテンポ(+1 速め / −1 ゆっくり / 0)
    public var tempo = 0
    /// 音楽(nil = そのまま)
    public var music: Music?
    /// 向き(nil = スタイルのまま)
    public var orientation: Orientation?
    /// 読めなかった文の区切り(元の文のまま)
    public var unknown: [String] = []

    public init() {}

    /// 依頼の文の上限(原画の「0 / 200」)
    public static let maxLength = 200
    /// 長さの倍率(短め・長め)
    public static let shorter = 0.65
    public static let longer = 1.5
    /// 秒数で頼んだときの範囲
    public static let secondsRange = 8.0...180.0

    /// 変える所が何も無い(読めた所が無い)
    public var isEmpty: Bool {
        brightness == 0 && vivid == 0 && subtitles == nil && title == nil && length == 0 && seconds == nil && tempo == 0
            && music == nil && orientation == nil
    }

    /// 画面に出す「反映する内容」(「明るさ +」「字幕あり」など。並びは決まった順)
    public var applied: [String] {
        var out: [String] = []
        if brightness > 0 { out.append("明るさ +") }
        if brightness < 0 { out.append("明るさ −") }
        if vivid > 0 { out.append("色 鮮やかに") }
        if vivid < 0 { out.append("色 控えめに") }
        if let s = subtitles { out.append(s ? "字幕あり" : "字幕なし") }
        if let t = title { out.append(t ? "日付あり" : "日付なし") }
        if let s = seconds {
            out.append("長さ 約\(Self.durationText(s))")
        } else if length > 0 {
            out.append("長さ 長め")
        } else if length < 0 {
            out.append("長さ 短め")
        }
        if tempo > 0 { out.append("テンポ 速め") }
        if tempo < 0 { out.append("テンポ ゆっくり") }
        switch music {
        case .off?: out.append("音楽なし")
        case .on?: out.append("音楽あり")
        case .calm?: out.append("音楽 静かな曲")
        case .lively?: out.append("音楽 明るい曲")
        case nil: break
        }
        switch orientation {
        case .portrait?: out.append("縦の動画")
        case .landscape?: out.append("横の動画")
        case nil: break
        }
        return out
    }

    static func durationText(_ s: Double) -> String {
        let n = Int(s.rounded())
        if n >= 60 && n % 60 == 0 { return "\(n / 60)分" }
        if n >= 60 { return "\(n / 60)分\(n % 60)秒" }
        return "\(n)秒"
    }

    // MARK: - 読み替え

    /// 文を読み替える(端末の中の決まりだけ)。
    /// 2027-01-01 QA: 打ち消し(「暗くしないで」「字幕は消さないで」「BGMを止めないで」)を逆に読まない・1 つの区切りに 2 つの項目
    /// (「字幕を入れて日付はいらない」)を取り違えない・「1分半」「1.5分」「三十秒」・絵文字だけの区切り・200 字を数え方どおりに
    public static func parse(_ raw: String) -> ReeditRequest {
        var r = ReeditRequest()
        // 200 字は画面の数え方(打った文字)で切ってから、全角・半角をそろえる(そろえると字の数が変わることがある: 「㌔」→「キロ」)
        let text = String(raw.prefix(maxLength)).precomposedStringWithCompatibilityMapping
        for clause in clauses(text) {
            let orig = clause.lowercased()
            var c = orig
            var hit = false
            // 打ち消した頼み(「暗くしないで」)。変えずに「反映できません」に出す(変えないことを「反映する」とは言わない)
            var refused = false
            // 1) 音楽・字幕・日付(言葉の後ろの頼みを、その言葉の項目として読む。「明るい曲」の明るいは明るさ・色に読まない)
            if readTopics(orig, into: &r, c: &c, refused: &refused) { hit = true }
            // 音楽の言葉が無くても「静かに」は静かな曲
            if !topicWords[0].contains(where: { orig.contains($0) }) {
                switch takeDir(&c, ["静かに", "しずかに", "静かめ"]) {
                case .found: r.music = .calm; hit = true
                case .negated: refused = true
                case .none: break
                }
            }
            // 2) 長さ・テンポ
            if let s = readSeconds(&c) {
                r.seconds = s.clamped
                r.requestedSeconds = s.raw
                r.length = 0
                hit = true
            }
            if let l = firstDir(&c, [(["長すぎ", "長いので"], -1), (["短すぎ", "短いので"], 1),
                                     (["短く", "短め", "みじかく", "コンパクト", "手短", "短い"], -1), (["長く", "長め", "ながく", "長い"], 1)],
                                refused: &refused) {
                r.length = l
                r.seconds = nil
                r.requestedSeconds = nil
                hit = true
            }
            if let t = firstDir(&c, [(["テンポを落と", "テンポを下げ", "テンポダウン", "ゆっくり", "ゆったり", "のんびり", "カットを長", "カット長め"], -1),
                                     (["テンポよく", "テンポ良く", "テンポを上げ", "テンポアップ", "テンポを速", "テンポを早", "スピーディ", "サクサク",
                                       "さくさく", "リズミカル", "速く", "速め", "カットを短", "カット短め", "切り替えを多", "切り替えを速"], 1)],
                                refused: &refused) {
                r.tempo = t
                hit = true
            }
            // 3) 色・明るさ
            if let v = firstDir(&c, [(["落ち着いた色", "落ち着いた雰囲気", "落ち着いた感じ", "色を薄", "色薄", "淡い", "あわい", "彩度を下げ", "彩度を落と",
                                       "地味", "控えめな色", "くすん"], -1),
                                     (["鮮やか", "あざやか", "色を濃", "色濃", "彩度を上げ", "彩度アップ", "ビビッド", "カラフル", "派手", "色を強"], 1)],
                                refused: &refused) {
                r.vivid = v
                hit = true
            }
            if let b = firstDir(&c, [(["明るすぎ", "まぶし", "眩し", "明るさを下げ", "明るさを落と", "明るさを抑え", "暗い雰囲気", "暗い感じ", "暗く", "暗め",
                                       "くらく"], -1),
                                     (["明るさを上げ", "明るさアップ", "明るく", "明るめ", "明るい", "あかるく", "暗すぎ", "暗いので"], 1)],
                                refused: &refused) {
                r.brightness = b
                hit = true
            }
            // 4) 向き
            if let o = firstDir(&c, [(["縦に", "縦長", "縦向き", "縦型", "縦の動画"], 1), (["横に", "横長", "横向き", "横型", "横の動画"], -1)],
                                refused: &refused) {
                r.orientation = o > 0 ? .portrait : .landscape
                hit = true
            }
            // 読めなかった区切り。読めた言葉があっても、残りに別の頼み(「文字を大きく」など)・打ち消した頼みがあれば知らせる
            if refused || (!hit ? !isFiller(c) : leftoverRequest(c)) {
                r.unknown.append(clause.trimmingCharacters(in: .whitespaces))
            }
        }
        return r
    }

    /// 区切りで分ける(空の区切りは捨てる)。「1.5分」の数字の間の点では切らない
    static func clauses(_ text: String) -> [String] {
        let pattern = #"[、。,，!！?？\n/／;；]|(?<![0-9])[.．]|[.．](?![0-9])"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [text] }
        let marked = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\u{1F}")
        return marked.components(separatedBy: "\u{1F}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// 頼みの言い回しだけ(「お願いします」「など」)・絵文字や記号だけで、読めなくても知らせなくてよい区切り
    static func isFiller(_ c: String) -> Bool {
        var s = c
        for w in ["お願いします", "お願い", "おねがい", "ください", "下さい", "よろしく", "など", "例:", "例：", "例", "です", "ます",
                  "もう少し", "もうすこし", "少し", "すこし", "ちょっと", "もっと", "全体的に", "全体", "して", "する", "感じ", "で", "に",
                  "を", "は", "が", "も", "の", "ね", "よ", "な", "と", "笑", " ", "　", "〜", "~", "ー", "…"] {
            s = s.replacingOccurrences(of: w, with: "")
        }
        // 絵文字(🙏😊✨ など)・記号・句読点
        s.unicodeScalars.removeAll { u in
            u.properties.isEmojiPresentation || (u.properties.isEmoji && u.value > 0x7F) || u.value == 0xFE0F || u.value == 0x200D
                || CharacterSet.symbols.contains(u) || CharacterSet.punctuationCharacters.contains(u)
        }
        return s.isEmpty
    }

    /// 読めた言葉を消した残りに、まだ別の頼みの言葉があるか(「明るくして文字を大きく」の「文字を大きく」)
    static func leftoverRequest(_ c: String) -> Bool {
        let topics = ["字幕", "テロップ", "キャプション", "音楽", "bgm", "曲", "日付", "タイトル", "テンポ", "カット", "長さ", "声", "文字",
                      "大きく", "小さく", "スロー", "エフェクト", "フィルター", "効果", "顔"]
        return topics.contains { c.contains($0) }
    }

    /// c の中に words のどれかがあるか。あれば、その言葉を c から消す(後の項目で二重に読まないように)
    static func take(_ c: inout String, _ words: [String]) -> Bool {
        var found = false
        for w in words where c.contains(w) {
            c = c.replacingOccurrences(of: w, with: " ")
            found = true
        }
        return found
    }

    enum Take: Equatable { case none, found, negated }

    /// take と同じ。ただし見つけた言葉のすぐ後ろが打ち消し(「暗く|しないで」「派手|にしないで」)なら negated(言葉は消す)
    static func takeDir(_ c: inout String, _ words: [String]) -> Take {
        let present = words.filter { c.contains($0) }
        guard !present.isEmpty else { return .none }
        let neg = present.contains { negated($0, in: c) }
        _ = take(&c, present)
        return neg ? .negated : .found
    }

    /// 決まった順に見て、最初に(打ち消しでなく)見つかった組の値。打ち消した言葉があれば refused
    static func firstDir(_ c: inout String, _ groups: [([String], Int)], refused: inout Bool) -> Int? {
        for (words, value) in groups {
            switch takeDir(&c, words) {
            case .found: return value
            case .negated: refused = true
            case .none: continue
            }
        }
        return nil
    }

    /// 打ち消しの始まり(「ない」「なく」「ません」「ず」「たくない」)
    static let negationHeads = ["ない", "なく", "なかっ", "ません", "ず", "ぬ", "たくな"]

    /// s の中の w の後ろが打ち消しか(「消さ|ないで」「表示|しないで」「暗く|しすぎないで」「縦|にしないで」「付け|てほしくない」)
    static func negated(_ w: String, in s: String) -> Bool {
        var from = s.startIndex
        while from < s.endIndex, let r = s.range(of: w, range: from..<s.endIndex) {
            var rest = Substring(s[r.upperBound...]).drop { $0 == " " || $0 == "　" }
            for set in [["に"], ["させ", "し", "さ", "せ"], ["すぎ", "過ぎ"], ["てほし", "て欲し", "ほし", "欲し"], ["く"]] {
                if let p = set.first(where: { rest.hasPrefix($0) }) { rest = rest.dropFirst(p.count) }
            }
            if negationHeads.contains(where: { rest.hasPrefix($0) }) { return true }
            from = r.upperBound
        }
        return false
    }

    /// 消す・外す言葉(打ち消すと「残す」= あり)。「非表示」「オフ」もここ(「表示」「オン」より先に見る)
    static let removeWords = ["非表示", "消去", "消し", "消さ", "消す", "外し", "外さ", "外す", "なくし", "なくさ", "無くし", "無くさ", "取り除",
                              "取っ", "とっ", "取ら", "止め", "やめ", "オフ", "消"]
    /// 付ける・入れる言葉(打ち消すと なし)
    static let addWords = ["付け", "つけ", "追加", "足し", "足さ", "入れ", "いれ", "あり", "有り", "ほし", "欲し", "オン", "出し", "出さ", "表示",
                           "流し", "流さ", "加え", "載せ", "のせ"]
    /// 要らない言葉(打ち消すと あり)
    static let noneWords = ["なし", "無し", "ナシ", "いらな", "いりません", "要らな", "要りません", "不要", "なくていい", "なくて良い", "なくてよい",
                            "無くていい", "なくても", "無くても"]

    /// s に、あり・なしの頼みがあれば (あり?, 使った言葉)。打ち消しは逆に読む(「消さないで」= あり、「入れないで」= なし)
    static func direction(_ s: String) -> (on: Bool, used: [String])? {
        for (words, on) in [(removeWords, false), (addWords, true), (noneWords, false)] {
            let present = words.filter { s.contains($0) }
            guard !present.isEmpty else { continue }
            let neg = present.contains { negated($0, in: s) }
            return (neg ? !on : on, present)
        }
        return nil
    }

    /// 音楽の雰囲気の言葉
    static let calmWords = ["静か", "しずか", "落ち着", "おちつ", "穏やか", "おだやか", "控えめ", "ひかえめ", "しっとり", "ゆったり"]
    static let livelyWords = ["明るい", "明るめ", "あかるい", "元気", "にぎやか", "賑やか", "アップテンポ", "楽しい", "たのしい", "ノリ"]

    /// 項目の言葉(0 = 音楽、1 = 字幕、2 = 日付)
    static let topicWords: [[String]] = [["音楽", "bgm", "ミュージック", "曲"], ["字幕", "テロップ", "キャプション"],
                                         ["撮影日", "日付", "日にち", "タイトル"]]

    /// 区切りの中の音楽・字幕・日付を読む。項目の言葉ごとに、その後ろ(次の項目の言葉まで)の頼みを当てる
    /// (「字幕を入れて日付はいらない」= 字幕あり・日付なし)。後ろに頼みが無く「と」「も」だけなら次の項目の頼み
    /// (「字幕と日付はいらない」)、最後の「〜も」は前の項目の頼み(「字幕を付けて日付も」)、最初の項目は前の文も見る(「いらないのは字幕」)。
    /// 音楽の雰囲気は後ろ、無ければ前(「明るい曲」)。読めた所の言葉は c から消す。読めたら true
    static func readTopics(_ orig: String, into r: inout ReeditRequest, c: inout String, refused: inout Bool) -> Bool {
        struct Hit { var group: Int; var start: Int; var end: Int; var word: String }
        let chars = Array(orig)
        var hits: [Hit] = []
        for (g, words) in topicWords.enumerated() {
            for w in words.sorted(by: { $0.count > $1.count }) {
                let wc = Array(w)
                var i = 0
                while i + wc.count <= chars.count {
                    if Array(chars[i..<(i + wc.count)]) == wc && !hits.contains(where: { $0.start < i + wc.count && i < $0.end }) {
                        hits.append(Hit(group: g, start: i, end: i + wc.count, word: w))
                        i += wc.count
                    } else {
                        i += 1
                    }
                }
            }
        }
        guard !hits.isEmpty else { return false }
        hits.sort { $0.start < $1.start }
        func seg(_ a: Int, _ b: Int) -> String { a < b ? String(chars[a..<b]) : "" }
        let n = hits.count
        let posts = (0..<n).map { i in seg(hits[i].end, i + 1 < n ? hits[i + 1].start : chars.count) }
        let pres = (0..<n).map { i in seg(i > 0 ? hits[i - 1].end : 0, hits[i].start) }
        func joinerOnly(_ s: String) -> Bool {
            var t = s
            for w in ["および", "及び", "と", "や", "も", "か", "・", "&", "＆", " ", "　"] { t = t.replacingOccurrences(of: w, with: "") }
            return t.isEmpty
        }
        var dirs: [(on: Bool, used: [String])?] = posts.map(direction)
        for i in stride(from: n - 1, through: 0, by: -1) where dirs[i] == nil && joinerOnly(posts[i]) && i + 1 < n {
            dirs[i] = dirs[i + 1]
        }
        for i in 0..<n where dirs[i] == nil {
            if i == 0 {
                dirs[i] = direction(pres[0])
            } else if posts[i].contains("も") && joinerOnly(posts[i]) {
                dirs[i] = dirs[i - 1]
            }
        }
        var used: [String] = []
        var any = false
        for i in 0..<n {
            let h = hits[i]
            let d = dirs[i]
            switch h.group {
            case 0:
                var music: Music?
                if let d, !d.on {
                    music = .off
                    used += d.used
                } else {
                    // 雰囲気: 後ろ、無ければ前(「明るい曲」)。打ち消した雰囲気(「静かにしないで」)は変えずに知らせる
                    var moodFound = false
                    for s in [posts[i], pres[i]] where !moodFound {
                        for (words, m) in [(calmWords, Music.calm), (livelyWords, Music.lively)] {
                            let present = words.filter { s.contains($0) }
                            guard !present.isEmpty else { continue }
                            used += present
                            moodFound = true
                            if present.contains(where: { negated($0, in: s) }) { refused = true } else { music = m }
                            break
                        }
                    }
                    if music == nil, let d, d.on {
                        music = .on
                        used += d.used
                    }
                }
                if let music {
                    r.music = music
                    used.append(h.word)
                    any = true
                }
            default:
                guard let d else { continue }
                if h.group == 1 { r.subtitles = d.on } else { r.title = d.on }
                used += d.used + [h.word]
                any = true
            }
        }
        if !used.isEmpty { _ = take(&c, Array(Set(used)).sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }) }
        return any
    }

    /// 「30秒」「1分」「1分30秒」「1分半」「1.5分」「90秒くらい」「三十秒」。(丸めた秒数, 頼んだ秒数)
    static func readSeconds(_ c: inout String) -> (clamped: Double, raw: Double)? {
        c = kanjiNumbersToDigits(c)
        let pattern = #"(\d+(?:\.\d+)?)\s*分(?!の)(?:\s*(半)|\s*(\d+)\s*秒)?|(\d+(?:\.\d+)?)\s*秒"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)) else { return nil }
        func group(_ i: Int) -> String? {
            guard let r = Range(m.range(at: i), in: c) else { return nil }
            return String(c[r])
        }
        var total: Double
        if let mins = group(1).flatMap(Double.init) {
            total = mins * 60 + (group(2) != nil ? 30 : (group(3).flatMap(Double.init) ?? 0))
        } else if let s = group(4).flatMap(Double.init) {
            total = s
        } else {
            return nil
        }
        if let r = Range(m.range, in: c) { c.replaceSubrange(r, with: " ") }
        _ = take(&c, ["くらい", "ぐらい", "程度", "ほど", "以内", "まで", "前後", "長さ"])
        let raw = total.rounded()
        total = min(secondsRange.upperBound, max(secondsRange.lowerBound, raw))
        return (total, raw)
    }

    /// 「分」「秒」の前の漢数字を数字に(「三十秒」→「30秒」「一分半」→「1分半」「百二十秒」→「120秒」)
    static func kanjiNumbersToDigits(_ s: String) -> String {
        let digits: [Character: Int] = ["〇": 0, "零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        guard let re = try? NSRegularExpression(pattern: #"[〇零一二三四五六七八九十百]+(?=\s*[分秒])"#) else { return s }
        var out = s
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let r = Range(m.range, in: out), out[r] != "十" else { continue }   // 「十分」は「じゅうぶん」(足りている)
            var total = 0, cur = 0
            for ch in out[r] {
                if let d = digits[ch] {
                    cur = d
                } else if ch == "十" {
                    total += (cur == 0 ? 1 : cur) * 10
                    cur = 0
                } else if ch == "百" {
                    total += (cur == 0 ? 1 : cur) * 100
                    cur = 0
                }
            }
            out.replaceSubrange(r, with: String(total + cur))
        }
        return out
    }
}


/// 依頼をどのスタイル・計画・色で書き出すか(端末の中の計算だけ。テストで効き目を確かめる)
public struct ReeditPlanInputs: Sendable, Equatable {
    /// 場面を選ぶスタイル(テンポを変えたもの)
    public var style: EditStyle
    /// 長さの倍率(1 = スタイルのまま)・長さの秒数
    public var targetScale: Double
    public var targetSeconds: Double?
    /// BGM の雰囲気(nil = 素材から決める)
    public var mood: String?

    public static func == (l: ReeditPlanInputs, r: ReeditPlanInputs) -> Bool {
        l.style.id == r.style.id && l.style.secPerCut == r.style.secPerCut && l.style.maxCut == r.style.maxCut
            && l.targetScale == r.targetScale && l.targetSeconds == r.targetSeconds && l.mood == r.mood
    }
}

extension ReeditRequest {
    /// 選んだスタイル(chosen)に依頼を当てたときの、場面の選び方の入力
    public func planInputs(_ chosen: EditStyle) -> ReeditPlanInputs {
        let st = chosen.withTempo(tempo)
        let scale = seconds != nil ? 1.0 : (length > 0 ? Self.longer : (length < 0 ? Self.shorter : 1.0))
        let mood: String?
        switch music {
        case .calm?: mood = "calm"
        case .lively?: mood = "bright"
        default: mood = nil
        }
        return ReeditPlanInputs(style: st, targetScale: scale, targetSeconds: seconds, mood: mood)
    }

    /// 向きの依頼を当てたスタイル(縦 → SNS用（縦）、横 → 縦のときだけ Vlog)
    public func resolvedStyle(_ chosen: EditStyle) -> EditStyle {
        switch orientation {
        case .portrait?: return .sns
        case .landscape? where chosen.orientation == .portrait: return .vlog
        default: return chosen
        }
    }

    /// 書き出しの色(スタイルの色に、明るさ・鮮やかさを足す)
    public func grade(_ base: ColorGrade) -> ColorGrade {
        base.adjusted(brightness: brightness, vivid: vivid)
    }

    /// この動画では反映できない所(画面の「この内容は反映できません」に、読めなかった文と一緒に出す)。
    /// hasSpeech: 字幕にできる会話(文字起こし・見本の字幕)がある。portrait: 縦の動画(SNS用。日付のタイトルは入れない)
    public func notApplicable(hasSpeech: Bool, portrait: Bool) -> [String] {
        notApplicable(ReeditTarget(hasSpeech: hasSpeech, portrait: portrait))
    }

    /// この動画・選んだスタイルでは反映できない所(「反映する内容」には出さない。applicable と同じ決まり)
    public func notApplicable(_ t: ReeditTarget) -> [String] {
        var out: [String] = []
        if subtitles == true && !t.hasSpeech {
            out.append(t.recognized ? "字幕: 字幕にできる会話が見つかりませんでした"
                                    : "字幕: 字幕をオフにして作った動画なので、字幕にする会話の文字がありません")
        }
        if title == true {
            if t.portrait {
                out.append("日付: SNS用（縦）には日付のタイトルを入れません")
            } else if !t.titleStyle {
                out.append("日付: このスタイルには日付のタイトルを入れません")
            } else if !t.hasDate {
                out.append("日付: 撮影日のわかる動画がありません")
            }
        }
        if let s = seconds, let raw = requestedSeconds, raw != s {
            out.append("長さ: 8秒〜3分の間で作ります（\(Self.durationText(s))にします）")
        }
        return out
    }

    /// この動画・選んだスタイルで本当に変えられる所だけにした依頼(反映できない「字幕あり」「日付あり」を外す)。
    /// 画面の「反映する内容」と、作る動画・できあがりに残す内容(reeditApplied)は、これで作る(できないことを「反映する」と言わない)
    public func applicable(_ t: ReeditTarget) -> ReeditRequest {
        var r = self
        if r.subtitles == true && !t.hasSpeech { r.subtitles = nil }
        if r.title == true && (t.portrait || !t.titleStyle || !t.hasDate) { r.title = nil }
        return r
    }
}

/// 依頼を当てる動画とスタイル(反映できるかを決める)
public struct ReeditTarget: Sendable, Equatable {
    /// 字幕にできる会話(文字起こし・見本の字幕)がある
    public var hasSpeech: Bool
    /// 作るときに会話を文字にした(字幕をオフにして作った動画では false)
    public var recognized: Bool
    /// 縦の動画(SNS用。日付のタイトルは入れない)
    public var portrait: Bool
    /// 日付のタイトルのあるスタイル(Vlog・シネマ。エネルギッシュ・SNS用には無い)
    public var titleStyle: Bool
    /// 撮影日のわかる動画がある
    public var hasDate: Bool

    public init(hasSpeech: Bool, recognized: Bool = true, portrait: Bool, titleStyle: Bool = true, hasDate: Bool = true) {
        self.hasSpeech = hasSpeech
        self.recognized = recognized
        self.portrait = portrait
        self.titleStyle = titleStyle
        self.hasDate = hasDate
    }

    /// 動画の解析とスタイルから
    public init(clips: [ClipAnalysis], style: EditStyle, hasSpeech: Bool, recognized: Bool) {
        self.init(hasSpeech: hasSpeech, recognized: recognized, portrait: style.orientation == .portrait,
                  titleStyle: TitlePlanner.looks[style.id] != nil,
                  hasDate: clips.contains { $0.captureDate.flatMap(TitlePlanner.Day.init(iso:)) != nil })
    }
}

extension Planner {
    /// 再編集の依頼の長さ・BGM の雰囲気で、planWithMusic と同じく 2 回に分けて作る(1 回目で長さと雰囲気、2 回目は BGM の拍に合わせる)。
    /// 依頼が無いとき(倍率 1・秒数なし・雰囲気なし)は planWithMusic と同じ結果
    public static func planForRequest(_ clips: [ClipAnalysis], _ inputs: ReeditPlanInputs) -> EditPlan {
        let first = plan(clips, style: inputs.style, mood: inputs.mood)
        var target = first.targetSec
        if let s = inputs.targetSeconds {
            target = s
        } else if inputs.targetScale != 1 {
            target = min(ReeditRequest.secondsRange.upperBound, max(ReeditRequest.secondsRange.lowerBound, first.targetSec * inputs.targetScale))
        }
        let mood = inputs.mood ?? first.mood
        let bpm = MusicSynth.mood(mood).bpm
        return plan(clips, style: inputs.style, target: target, mood: mood, beat: 60.0 / bpm)
    }
}
