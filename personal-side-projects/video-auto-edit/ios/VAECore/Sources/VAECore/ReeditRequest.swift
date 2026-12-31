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

    /// 文を読み替える(端末の中の決まりだけ)
    public static func parse(_ raw: String) -> ReeditRequest {
        var r = ReeditRequest()
        let text = String(raw.precomposedStringWithCompatibilityMapping.prefix(maxLength))
        for clause in clauses(text) {
            var c = clause.lowercased()
            var hit = false
            // 1) 音楽(「明るい曲」「落ち着いた音楽」の明るい・落ち着いたを、明るさ・色に読まないように先に見て、消す)
            if let m = readMusic(&c) { r.music = m; hit = true }
            // 2) 字幕・日付
            if let on = readToggle(&c, words: ["字幕", "テロップ", "キャプション"]) { r.subtitles = on; hit = true }
            if let on = readToggle(&c, words: ["撮影日", "日付", "日にち", "タイトル"]) { r.title = on; hit = true }
            // 3) 長さ・テンポ
            if let s = readSeconds(&c) { r.seconds = s; r.length = 0; hit = true }
            if let l = readLength(&c) { r.length = l; r.seconds = nil; hit = true }
            if let t = readTempo(&c) { r.tempo = t; hit = true }
            // 4) 色・明るさ
            if let v = readVivid(&c) { r.vivid = v; hit = true }
            if let b = readBrightness(&c) { r.brightness = b; hit = true }
            // 5) 向き
            if let o = readOrientation(&c) { r.orientation = o; hit = true }
            // 読めなかった区切り。読めた言葉があっても、残りに別の頼み(「文字を大きく」など)があれば知らせる
            if !hit ? !isFiller(c) : leftoverRequest(c) { r.unknown.append(clause.trimmingCharacters(in: .whitespaces)) }
        }
        return r
    }

    /// 区切りで分ける(空の区切りは捨てる)
    static func clauses(_ text: String) -> [String] {
        let seps = CharacterSet(charactersIn: "、。,.，．!！?？\n/／;；")
        return text.components(separatedBy: seps).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// 頼みの言い回しだけ(「お願いします」「など」)で、読めなくても知らせなくてよい区切り
    static func isFiller(_ c: String) -> Bool {
        var s = c
        for w in ["お願いします", "お願い", "おねがい", "ください", "下さい", "よろしく", "など", "例:", "例：", "例", "です", "ます",
                  "もう少し", "もうすこし", "少し", "すこし", "ちょっと", "もっと", "全体的に", "全体", "して", "する", "感じ", "で", "に",
                  "を", "は", "が", "も", "の", "ね", "よ", "な", "と", " ", "　", "〜", "~", "ー", "…"] {
            s = s.replacingOccurrences(of: w, with: "")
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

    static let offWords = ["消し", "消す", "消去", "外し", "外す", "なし", "無し", "ナシ", "いらな", "いりません", "要らな", "不要", "オフ",
                           "非表示", "なくし", "無くし", "取っ", "とっ", "取り除", "出さな", "入れな", "つけな", "付けな", "止め", "やめ", "消"]
    static let onWords = ["付け", "つけ", "追加", "足し", "入れ", "いれ", "あり", "有り", "ほしい", "欲しい", "オン", "出し", "表示",
                          "流し", "加え", "載せ", "のせ"]

    /// 字幕・日付のあり・なし。words が無ければ nil。言葉はあるが、あり・なしの言葉が無ければ(「字幕を大きく」など)読めない(nil)
    static func readToggle(_ c: inout String, words: [String]) -> Bool? {
        guard words.contains(where: { c.contains($0) }) else { return nil }
        var probe = c
        _ = take(&probe, words)
        if offWords.contains(where: { probe.contains($0) }) {
            c = probe
            _ = take(&c, offWords)
            return false
        }
        if onWords.contains(where: { probe.contains($0) }) {
            c = probe
            _ = take(&c, onWords)
            return true
        }
        return nil
    }

    static func readMusic(_ c: inout String) -> Music? {
        let words = ["音楽", "bgm", "ミュージック", "曲"]
        let calm = ["静か", "しずか", "落ち着", "おちつ", "穏やか", "おだやか", "控えめ", "ひかえめ", "しっとり", "ゆったり"]
        let lively = ["明るい", "明るめ", "あかるい", "元気", "にぎやか", "賑やか", "アップテンポ", "楽しい", "たのしい", "ノリ"]
        if words.contains(where: { c.contains($0) }) {
            var probe = c
            _ = take(&probe, words)
            if offWords.contains(where: { probe.contains($0) }) { c = probe; _ = take(&c, offWords); return .off }
            if calm.contains(where: { probe.contains($0) }) { c = probe; _ = take(&c, calm); return .calm }
            if lively.contains(where: { probe.contains($0) }) { c = probe; _ = take(&c, lively); return .lively }
            if onWords.contains(where: { probe.contains($0) }) { c = probe; _ = take(&c, onWords); return .on }
            return nil
        }
        // 「静かに」「音を静かに」だけ(音楽の言葉が無い)でも静かな曲
        if take(&c, ["静かに", "しずかに", "静かめ"]) { return .calm }
        return nil
    }

    static func readSeconds(_ c: inout String) -> Double? {
        // 「30秒」「1分」「1分30秒」「90秒くらい」
        let pattern = #"(\d+)\s*分(?:\s*(\d+)\s*秒)?|(\d+)\s*秒"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)) else { return nil }
        func group(_ i: Int) -> Double? {
            guard let r = Range(m.range(at: i), in: c) else { return nil }
            return Double(c[r])
        }
        var total: Double
        if let mins = group(1) {
            total = mins * 60 + (group(2) ?? 0)
        } else if let s = group(3) {
            total = s
        } else {
            return nil
        }
        if let r = Range(m.range, in: c) { c.replaceSubrange(r, with: " ") }
        _ = take(&c, ["くらい", "ぐらい", "程度", "ほど", "以内", "まで", "前後", "長さ"])
        total = min(secondsRange.upperBound, max(secondsRange.lowerBound, total))
        return total
    }

    static func readLength(_ c: inout String) -> Int? {
        // 「長すぎ」「短いので」(今の動画への不満)を先に見る(「短い」「長い」だけの言い方と取り違えないように)
        if take(&c, ["長すぎ", "長いので"]) { return -1 }
        if take(&c, ["短すぎ", "短いので"]) { return 1 }
        if take(&c, ["短く", "短め", "みじかく", "コンパクト", "手短", "短い"]) { return -1 }
        if take(&c, ["長く", "長め", "ながく", "長い"]) { return 1 }
        return nil
    }

    static func readTempo(_ c: inout String) -> Int? {
        if take(&c, ["テンポを落と", "テンポを下げ", "テンポダウン", "ゆっくり", "ゆったり", "のんびり", "カットを長", "カット長め"]) { return -1 }
        if take(&c, ["テンポよく", "テンポ良く", "テンポを上げ", "テンポアップ", "テンポを速", "テンポを早", "スピーディ", "サクサク", "さくさく",
                     "リズミカル", "速く", "速め", "カットを短", "カット短め", "切り替えを多", "切り替えを速"]) { return 1 }
        return nil
    }

    static func readVivid(_ c: inout String) -> Int? {
        if take(&c, ["落ち着いた色", "落ち着いた雰囲気", "落ち着いた感じ", "色を薄", "色薄", "淡い", "あわい", "彩度を下げ", "彩度を落と",
                     "地味", "控えめな色", "くすん"]) { return -1 }
        if take(&c, ["鮮やか", "あざやか", "色を濃", "色濃", "彩度を上げ", "彩度アップ", "ビビッド", "カラフル", "派手", "色を強"]) { return 1 }
        return nil
    }

    static func readBrightness(_ c: inout String) -> Int? {
        if take(&c, ["明るすぎ", "まぶし", "眩し", "明るさを下げ", "明るさを落と", "明るさを抑え", "暗い雰囲気", "暗い感じ", "暗く", "暗め", "くらく"]) { return -1 }
        if take(&c, ["明るさを上げ", "明るさアップ", "明るく", "明るめ", "明るい", "あかるく", "暗すぎ", "暗いので"]) { return 1 }
        return nil
    }

    static func readOrientation(_ c: inout String) -> Orientation? {
        if take(&c, ["縦に", "縦長", "縦向き", "縦型", "縦の動画"]) { return .portrait }
        if take(&c, ["横に", "横長", "横向き", "横型", "横の動画"]) { return .landscape }
        return nil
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
        var out: [String] = []
        if subtitles == true && !hasSpeech { out.append("字幕: 字幕にできる会話が見つかりませんでした") }
        if title == true && portrait { out.append("日付: SNS用（縦）には日付のタイトルを入れません") }
        return out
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
