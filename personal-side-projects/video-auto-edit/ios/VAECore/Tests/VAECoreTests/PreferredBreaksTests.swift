import Foundation
import XCTest
@testable import VAECore

/// Q-33: 文節の境目が少ないとき(ひらがなだけの長い文)の改行の位置の好み。エンジンの tests/test_linebreak_rules.py の
/// Q-33 の部分と同じ入力・同じ答え(例文はすべて作った文)。BudouX の代わりに決まった文節(phraser)を入れるか、
/// 端末の文節(文字の種類の切り替わり)で確かめる。どれも 1 行 16 文字、幅は見ない(Python の _show と同じ)
final class PreferredBreaksTests: XCTestCase {
    /// 1 行 16 文字(末尾の句読点は数えない)、幅は見ない
    let sixteen = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 100_000, maxLineChars: 16)

    /// Python の _Chunks: 文全体の文節を固定し、その一部(表示単位)には同じ境目を切り出して返す。
    /// chunks が nil なら句読点(、。)の後だけを境目にする(端末の文字の種類の切り替わりで、ひらがなだけの文に境目が無い場合)
    static func chunker(_ full: String, _ chunks: [String]? = nil) -> (String) -> [String] {
        var cs = chunks ?? []
        if chunks == nil {
            var cur = ""
            for ch in full {
                cur.append(ch)
                if ch == "、" || ch == "。" {
                    cs.append(cur)
                    cur = ""
                }
            }
            if !cur.isEmpty { cs.append(cur) }
        }
        precondition(cs.joined() == full)
        var bounds: [Int] = []
        var pos = 0
        for c in cs.dropLast() {
            pos += c.count
            bounds.append(pos)
        }
        let fa = Array(full)
        return { text in
            let ta = Array(text)
            guard let i = ta.count <= fa.count ? (0...(fa.count - ta.count)).first(where: { Array(fa[$0..<($0 + ta.count)]) == ta }) : nil
            else { return [text] }
            let b = bounds.filter { i < $0 && $0 < i + ta.count }.map { $0 - i }
            return zip([0] + b, b + [ta.count]).map { String(ta[$0.0..<$0.1]) }
        }
    }

    /// 表示単位を " | "、行を " / " でつないだもの(Python の _show)
    func show(_ text: String, phraser: ((String) -> [String])?) -> String {
        var l = sixteen
        l.phraser = phraser
        return l.splitUnits(text).map { u in (l.splitLines(u) ?? [u]).joined(separator: " / ") }.joined(separator: " | ")
    }

    /// Python の test_preferred_break_rules_are_plain_data_both_sides_can_read: 順に並んだ組。before は $ で終わり、after は ^ で始まる。
    /// NSRegularExpression でそのまま使える書き方だけ(\d 等・名前付き・後読み・繰り返しは使わない)
    func testPreferredBreakRulesArePlainData() throws {
        let data = try Data(contentsOf: try XCTUnwrap(LinebreakRules.resourceURL))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["version"] as? Int, 2)
        let groups = try XCTUnwrap(obj["preferred_break_after"] as? [[String: Any]])
        XCTAssertEqual(groups.compactMap { $0["name"] as? String }, ["particle", "te", "sentence_end"])
        let banned = try NSRegularExpression(pattern: #"\(\?P|\\[dwsbB]|[*+{]|\(\?<"#)
        for g in groups {
            for q in try XCTUnwrap(g["patterns"] as? [[String: String]]) {
                let before = try XCTUnwrap(q["before"]), after = try XCTUnwrap(q["after"])
                XCTAssertTrue(before.hasSuffix("$") && after.hasPrefix("^"), "\(q)")
                for rx in [before, after] {
                    XCTAssertNoThrow(try NSRegularExpression(pattern: rx))
                    XCTAssertTrue(TextUtil.matches(banned, in: rx).isEmpty, rx)
                }
            }
        }
        let pen = try XCTUnwrap(obj["break_penalty"] as? [String: Any])
        let preferred = try XCTUnwrap(pen["preferred"] as? [Int])
        XCTAssertEqual(preferred.count, groups.count)
        XCTAssertEqual(preferred, preferred.sorted())
        let boundary = try XCTUnwrap(pen["boundary"] as? Int), inner = try XCTUnwrap(pen["inner"] as? Int), any = try XCTUnwrap(pen["any"] as? Int)
        XCTAssertTrue(preferred.last! <= boundary && boundary < inner && inner < any)
    }

    /// Python の test_preferred_rank と同じ 24 件(| が位置)
    func testPreferredRank() {
        let cases: [(String, Int?)] = [
            ("いぬが|はしって", 0), ("こうえんで|あそんで", 0), ("うみに|いって", 0), ("きょうは|あめ", 0),
            ("ここには|ねこが", 0), ("つめたかったけど|みんなで", 0), ("あとに|アイスを", 0),
            ("はしってきて|ぼくの", 1), ("つめたくて|びっくり", 1), ("いいなおしたり|すこし", 1),
            ("おいしかったです|また", 2), ("ください|いま", 2),
            // 分けない: 助詞でない「は」・続く助詞・同じ語の続き
            ("いぬがは|しって", nil), ("ここに|はねこ", nil), ("あそんで|いる", nil), ("おもって|ます", nil),
            ("いって|から", nil), ("おべんと|うを", nil), ("いちに|ち", nil), ("そとにで|て", nil),
            ("おふろには|いって", nil), ("へたです|が", nil), ("はなしたり|する", nil), ("おいしかった|ので", nil),
        ]
        for (marked, rank) in cases {
            let a = Array(marked)
            let p = a.firstIndex(of: "|")!
            XCTAssertEqual(SubtitleLayout.preferredRank(marked.replacingOccurrences(of: "|", with: ""), p), rank, marked)
        }
        // 文の頭・終わりの位置は当たらない
        XCTAssertNil(SubtitleLayout.preferredRank("いぬがはしって", 0))
        XCTAssertNil(SubtitleLayout.preferredRank("いぬがはしって", 7))
    }

    /// Python の test_long_hiragana_sentence_breaks_at_preferred_positions と同じ 18 件。句読点の後だけを境目にした文節で確かめ、
    /// 端末の文節(文字の種類の切り替わり。ひらがなだけの文では境目が無い)でも同じ答えになることを確かめる
    func testLongHiraganaSentenceBreaksAtPreferredPositions() {
        let cases: [(String, String)] = [
            // Q-33 の前は、候補が無く任意の位置で分けていた(「うみ/にいって」「こうえん/であそんで」「あ/りがとう」「き/れい」)
            ("きのうはともだちとうみにいってたのしかったです", "きのうはともだちとうみに / いってたのしかったです"),
            ("こどもたちがこうえんであそんでいるところをとりました", "こどもたちがこうえんで / あそんでいるところをとりました"),
            ("いぬがはしってきてぼくのほうにとびついてきました", "いぬがはしってきて / ぼくのほうにとびついてきました"),
            ("しゃしんをとってみたらとてもきれいにうつっていました", "しゃしんをとってみたらとても / きれいにうつっていました"),
            ("おみせのひとがとてもやさしくておしえてくれました", "おみせのひとがとても / やさしくておしえてくれました"),
            ("あそびにきてくれてありがとうございました", "あそびに / きてくれてありがとうございました"),
            ("まいにちすこしずつれんしゅうしてやっとひけるようになりました", "まいにちすこしずつれんしゅうして / やっとひけるようになりました"),
            ("わたしはまだまだへたですがこれからもがんばります", "わたしはまだまだへたですが / これからもがんばります"),
            ("ゆきがふってきたのでいそいでかえることにしました", "ゆきがふってきたので / いそいでかえることにしました"),
            ("おばあちゃんのいえでみんなでおもちをつきました", "おばあちゃんのいえで / みんなでおもちをつきました"),
            ("いっしょにあそんでくれてほんとうにありがとう", "いっしょにあそんでくれて / ほんとうにありがとう"),
            ("ちょっとまってくださいいまじゅんびしています", "ちょっとまってください / いまじゅんびしています"),
            // エンジンの規則を直すきっかけになった誤り(「よんでも/らう」「おふろには/いって」「そとにで/て」「いちに/ち」「おべんと/う」「うたいなが/ら」)
            ("ねるまえにえほんをよんでもらうのがだいすきです", "ねるまえにえほんを / よんでもらうのがだいすきです"),
            ("いまからおふろにはいってそれからねます", "いまからおふろにはいって / それからねます"),
            ("あめがやんだのでそとにでてみずたまりであそびました", "あめがやんだのでそとにでて / みずたまりであそびました"),
            ("きょうもいちにちおつかれさまでした", "きょうも / いちにちおつかれさまでした"),
            ("おひるはおかあさんがつくったおべんとうをこうえんでたべました", "おひるはおかあさんが | つくったおべんとうを / こうえんでたべました"),
            ("くるまのなかでうたをうたいながらやまのほうまでいきました", "くるまのなかでうたを | うたいながらやまの / ほうまでいきました"),
        ]
        for (text, want) in cases {
            XCTAssertEqual(show(text, phraser: Self.chunker(text)), want, "決まった文節: \(text)")
            XCTAssertEqual(show(text, phraser: nil), want, "端末の文節: \(text)")
        }
    }

    /// Python の test_preferred_positions_beat_odd_phrase_bounds と同じ 3 件: 文節の境目があっても、助詞の後の候補を選ぶ
    /// (「のれ/る」「せんたく/もの」「あさがは/やい」にしない)。端末の文節(ひらがなだけなので境目なし)でも同じ答え
    func testPreferredPositionsBeatOddPhraseBounds() {
        let cases: [([String], String)] = [
            (["むすめが", "はじめて", "じてんしゃに", "のれ", "るように", "なりました"], "むすめがはじめてじてんしゃに / のれるようになりました"),
            (["てんきが", "よかったので", "せんたく", "ものを", "そとに", "ほしました"], "てんきがよかったので / せんたくものをそとにほしました"),
            (["あしたは", "あさがは", "やいので", "きょうは", "はやく", "ねます"], "あしたはあさがはやいので / きょうははやくねます"),
        ]
        for (chunks, want) in cases {
            let text = chunks.joined()
            XCTAssertEqual(show(text, phraser: Self.chunker(text, chunks)), want, "\(chunks)")
            XCTAssertEqual(show(text, phraser: nil), want, "端末の文節: \(text)")
        }
    }

    /// Python の test_short_or_punctuated_text_keeps_old_behaviour: 読点の直後は従来どおり優先し、1 行に収まる文は分けない
    func testShortOrPunctuatedTextKeepsOldBehaviour() {
        for t in ["あしたはやすみなので、こうえんであそびます"] {
            XCTAssertEqual(show(t, phraser: Self.chunker(t)), "あしたはやすみなので、 / こうえんであそびます")
            XCTAssertEqual(show(t, phraser: nil), "あしたはやすみなので、 / こうえんであそびます")
        }
        XCTAssertEqual(show("こうえんであそんだ", phraser: Self.chunker("こうえんであそんだ")), "こうえんであそんだ")
        XCTAssertEqual(show("こうえんであそんだ", phraser: nil), "こうえんであそんだ")
    }

    /// Python の test_real_budoux_lines_avoid_odd_breaks と同じ文を端末の文節で: 出る行の境目に、変な区切りが無い
    func testDeviceLinesAvoidOddBreaks() {
        let cases: [(String, String)] = [
            ("むすめがはじめてじてんしゃにのれるようになりました", "のれ/る"),
            ("きのうのよるはともだちとおそくまではなしこんでしまいました", "おそくま/で"),
            ("あしたはあさがはやいのできょうははやくねます", "あさがは/やい"),
        ]
        for (text, bad) in cases {
            let lines = sixteen.splitUnits(text).flatMap { sixteen.splitLines($0) ?? [$0] }
            let joined = lines.joined(separator: "/")
            XCTAssertEqual(lines.joined(), text)
            XCTAssertFalse(joined.contains(bad), joined)
            XCTAssertTrue(lines.allSatisfy { $0.count <= 16 }, joined)
        }
    }

    /// 位置の重みと種類(ENGINE_PORTING_SPEC.md §9 の ranked_breaks): 好みに当たれば その組の重み、当たらない文節の境目は boundary、
    /// 長い文節の中の Q-28 の候補だけなら inner。言い終わり(sentence_end)の位置は表示の分け方で読点の直後と同じに数える
    func testRankedBreaksCarryPenaltiesAndKinds() {
        var l = sixteen
        l.phraser = { _ in ["きのうはともだちとうみにいってたのしかったです"] }
        let rb = l.rankedBreaks("きのうはともだちとうみにいってたのしかったです")
        let byPos = Dictionary(uniqueKeysWithValues: rb.map { ($0.pos, $0) })
        XCTAssertEqual(byPos[4]?.kind, "particle")                 // きのうは/
        XCTAssertEqual(byPos[4]?.penalty, 0)
        XCTAssertEqual(byPos[12]?.kind, "particle")                // うみに/
        XCTAssertEqual(byPos[15]?.kind, "te")                      // いって/
        XCTAssertEqual(byPos[15]?.penalty, 1)
        XCTAssertTrue(rb.allSatisfy { !$0.comma })
        // 文節の境目で好みに当たらない位置は boundary の重み(2)
        var b = sixteen
        b.phraser = { _ in ["山田", "太郎"] }
        let r2 = b.rankedBreaks("山田太郎")
        XCTAssertEqual(r2.map { $0.pos }, [2])
        XCTAssertEqual(r2.first?.kind, "boundary")
        XCTAssertEqual(r2.first?.penalty, 2)
        // 句読点の無い言い終わりの後(「おいしかったです/また」)は、表示を分けるとき読点の直後と同じに選ばれる
        let t = "きょうのごはんはとてもおいしかったですまたいきたいとおもいました"
        let units = sixteen.splitUnits(t)
        XCTAssertEqual(units.joined(), t)
        XCTAssertTrue(units.first?.hasSuffix("です") ?? false, "\(units)")
    }

    /// 規則ファイルに Q-33 のキーが無ければ(版 1)、重みはすべて 0 で、Q-32 までの選び方と同じ
    func testRulesWithoutPreferencesLoadWithZeroPenalties() throws {
        let v1 = #"{"version": 1, "no_line_start": "ゃ", "single_kana_attach_previous": "は", "words": ["ほんと"]}"#
        let r = try LinebreakRules.load(Data(v1.utf8))
        XCTAssertTrue(r.preferredBreakAfter.isEmpty)
        XCTAssertEqual(r.breakPenalty.preferred, [])
        XCTAssertEqual([r.breakPenalty.boundary, r.breakPenalty.inner, r.breakPenalty.any], [0, 0, 0])
        XCTAssertNil(SubtitleLayout.preferredRank("いぬがはしって", 3, rules: r))
        // 重みの数が組の数より少ない規則ファイルは読まない
        let broken = #"{"version": 2, "no_line_start": "", "single_kana_attach_previous": "", "words": [],"#
            + #""preferred_break_after": [{"name": "a", "patterns": [{"before": "が$", "after": "^."}]}],"#
            + #""break_penalty": {"preferred": [], "boundary": 2, "inner": 3, "any": 6}}"#
        XCTAssertThrowsError(try LinebreakRules.load(Data(broken.utf8)))
    }
}
