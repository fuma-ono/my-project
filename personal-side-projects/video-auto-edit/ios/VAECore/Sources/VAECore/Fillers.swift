import Foundation

/// 言い淀みの検出(Python の vae/fillers.py の移植)。
/// 文字列が一致しただけでは削除しない。表記ゆれを正規化し(カタカナ→ひらがな、小書き・長音・促音・伸ばした母音を除く)、
/// 常に言い淀みになりやすい語(えー・えっと・うーん など)は単独で使われているときだけ、
/// 文脈で意味が変わる語(あの・その・なんか・うん)は後ろに句読点・間・伸ばし・別の言い淀みがあるときだけ削除する
public enum Fillers {
    public static let contextWords: Set<String> = ["あの", "その", "なんか", "うん"]
    static let punct: Set<Character> = Set("、。,.!?！？…")
    static let alwaysKeys: Set<String> = ["え", "えと", "あ", "ん", "ま", "う"]
    static let small: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("ぁぃぅぇぉっゃゅょゎ", "あいうえおつやゆよわ"))
    static let vowel: [Character: Character] = {
        var v: [Character: Character] = [:]
        for row in ["あかさたなはまやらわがざだばぱ", "いきしちにひみりぎじぢびぴ", "うくすつぬふむゆるぐずづぶぷ",
                    "えけせてねへめれげぜでべぺ", "おこそとのほもよろをごぞどぼぽ"] {
            for ch in row { v[ch] = row.first! }
        }
        return v
    }()
    static let longMarks: Set<Character> = ["ー", "〜", "～"]

    public enum Kind: String, Sendable { case always, context }

    public struct Candidate: Sendable {
        public var i0: Int
        public var i1: Int
        public var text: String
        public var key: String
        public var kind: Kind
        public var drop: Bool
        public var reason: String
    }

    /// カタカナ → ひらがな
    static func toHira(_ t: String) -> String {
        String(String.UnicodeScalarView(t.unicodeScalars.map { u in
            (0x30A1...0x30F6).contains(u.value) ? Unicode.Scalar(u.value - 0x60)! : u
        }))
    }

    /// 表記ゆれを吸収したキーと、伸ばしているか(長音記号など)
    public static func canon(_ text: String) -> (key: String, long: Bool) {
        let t0 = toHira(String(text.filter { !punct.contains($0) && !$0.isWhitespace }))
        let chars = Array(t0)
        let rawLong = chars.contains { longMarks.contains($0) }
            || (chars.count >= 3 && (String(chars[0..<2]) == "うう" || String(chars[0..<2]) == "んん"))
        var out: [Character] = []
        for c0 in chars where c0 != "っ" && !longMarks.contains(c0) {
            let c = small[c0] ?? c0
            if let last = out.last, "あいうえお".contains(c), vowel[last] == c { continue }   // まあ→ま、ええと→えと
            out.append(c)
        }
        return (String(out), rawLong)
    }

    public static func classify(_ key: String, _ long: Bool) -> Kind? {
        if key == "うん" && long { return .always }                  // うーん(考え中)
        if contextWords.contains(key) { return .context }
        if alwaysKeys.contains(key) { return .always }
        return nil
    }

    /// 戻り値: (削除する語の番号, 候補)。Python の fillers.detect と同じ判定
    public static func detect(_ words: [TranscriptWord], pauseAfter: Double = 0.25, longDur: Double = 0.35, maxTokens: Int = 3,
                              minConfContext: Double = 0.4) -> (drop: Set<Int>, candidates: [Candidate]) {
        var drop = Set<Int>(), cands: [Candidate] = []
        var i = 0
        let n = words.count
        while i < n {
            var hit: (j: Int, text: String, key: String, kind: Kind, long: Bool)?
            var j = min(n, i + maxTokens) - 1
            while j >= i {                                            // 長い一致を優先
                let text = words[i...j].map { $0.w }.joined()
                let (key, long) = canon(text)
                if let kind = classify(key, long), !key.isEmpty {
                    hit = (j, text, key, kind, long)
                    break
                }
                j -= 1
            }
            guard let h = hit else {
                i += 1
                continue
            }
            let nxt: TranscriptWord? = h.j + 1 < n ? words[h.j + 1] : nil
            let gap: Double? = nxt.map { $0.s - words[h.j].e }
            let dur = words[h.j].e - words[i].s
            let punctAfter = h.text.trimmingCharacters(in: .whitespacesAndNewlines).last.map { punct.contains($0) } ?? false
            var nxtFiller = false
            if let nx = nxt {
                let (k2, l2) = canon(nx.w)
                nxtFiller = classify(k2, l2) != nil && !contextWords.contains(k2)
            }
            var reasons: [String] = []
            if punctAfter { reasons.append("後ろに句読点") }
            if let g = gap {
                if g >= pauseAfter { reasons.append(String(format: "後ろに%.2f秒の間", g)) }
            } else {
                reasons.append("文の終わり")
            }
            if h.long || dur >= longDur { reasons.append(String(format: "伸ばし(%.2f秒)", dur)) }
            if nxtFiller { reasons.append("次も言い淀み") }
            let gapOK = gap == nil || (gap ?? 0) >= 0.1
            var ok: Bool
            if h.kind == .always && h.key.count == 1 {
                // 1 文字(え・あ・う・ま・ん)は語の一部のこともある(「う」「ま」「く」= うまく)
                ok = punctAfter || gapOK || h.long || dur >= longDur
                if nxtFiller && !ok { reasons.removeAll { $0 == "次も言い淀み" } }   // 1 文字では「次も言い淀み」を理由に使わない
            } else if h.kind == .always {
                ok = punctAfter || gapOK || nxtFiller || h.long
            } else {
                ok = !reasons.isEmpty
            }
            let confs = words[i...h.j].compactMap { $0.p }
            if ok && h.kind == .context, !confs.isEmpty, confs.reduce(0, +) / Double(confs.count) < minConfContext {
                ok = false                                            // 確信度が低い指示語は、誤削除を避けて残す
                reasons.append("確信度が低いため残す")
            }
            cands.append(Candidate(i0: i, i1: h.j, text: h.text, key: h.key, kind: h.kind, drop: ok,
                                   reason: reasons.isEmpty ? "単独ではない" : reasons.joined(separator: "、")))
            if ok { drop.formUnion(i...h.j) }
            i = h.j + 1
        }
        return (drop, cands)
    }
}
