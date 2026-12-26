import CryptoKit
import Foundation
import XCTest
@testable import VAECore

/// Q-32: ひらがなの語の内側で改行しない(エンジンの tests/test_linebreak_rules.py と同じ入力・同じ答え)。
/// BudouX の代わりに決まった文節(phraser)を入れて、規則そのものを確かめる。例文はすべて作った文
final class LinebreakRulesTests: XCTestCase {
    /// 幅の制限なし(Python の allowed_breaks と同じく、幅に関係なく候補だけを見る)
    let wide = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 100_000, maxLineChars: nil)

    func cut(_ text: String, _ chunks: [String]? = nil, layout: SubtitleLayout? = nil) -> String {
        var l = layout ?? wide
        if let chunks {
            XCTAssertEqual(chunks.joined(), text)
            l.phraser = { _ in chunks }
        }
        let a = Array(text)
        let b = l.allowedBreaks(text).map { $0.pos }
        return zip([0] + b, b + [a.count]).map { String(a[$0.0..<$0.1]) }.joined(separator: "/")
    }

    func breaksInside(_ text: String, _ word: String, layout: SubtitleLayout) -> Set<Int> {
        let a = Array(text), w = Array(word)
        guard let i = (0...(a.count - w.count)).first(where: { Array(a[$0..<($0 + w.count)]) == w }) else {
            XCTFail("\(word) が \(text) に無い")
            return []
        }
        return Set(layout.allowedBreaks(text).map { $0.pos }).intersection((i + 1)..<(i + w.count))
    }

    /// バンドルの規則ファイルは、エンジンの vae/rules/linebreak_rules.json とバイト単位で同じ(エンジン側が変わったら差し替える)
    func testRuleFileIsBundledAndLoads() throws {
        let url = try XCTUnwrap(LinebreakRules.resourceURL, "linebreak_rules.json がバンドルに無い")
        let data = try Data(contentsOf: url)
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, LinebreakRules.expectedSHA256, "エンジンの規則ファイルと違う。エンジンからそのままコピーし直す")
        let r = LinebreakRules.shared
        XCTAssertEqual(r.version, 2)
        XCTAssertFalse(r.words.isEmpty)
        XCTAssertTrue(r.noLineStart.contains("ゅ"))
        XCTAssertTrue(r.singleKanaAttachPrevious.contains("に"))
        XCTAssertEqual(r.words.count, try LinebreakRules.load(data).words.count)
        // Q-33: 改行の位置の好み(順に 助詞 > て・で > 言い終わり)と重み
        XCTAssertEqual(r.preferredBreakAfter.map { $0.name }, ["particle", "te", "sentence_end"])
        XCTAssertTrue(r.preferredBreakAfter.allSatisfy { !$0.patterns.isEmpty })
        XCTAssertEqual(r.breakPenalty.preferred, [0, 1, 2])
        XCTAssertEqual([r.breakPenalty.boundary, r.breakPenalty.inner, r.breakPenalty.any], [2, 3, 6])
        XCTAssertEqual(r.breakPenalty.unitLikeComma, ["sentence_end"])
    }

    /// 同じリポジトリのエンジンに規則ファイルがあれば、バンドルのコピーとバイト単位で同じ(エンジン側だけ変わったときに気づく)。
    /// このブランチのエンジンはまだ Q-32 の前なので、ファイルが無いときはスキップとして数える
    func testBundledRulesMatchEngineFileWhenPresent() throws {
        let engine = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vae/rules/linebreak_rules.json")
        guard FileManager.default.fileExists(atPath: engine.path) else {
            throw XCTSkip("エンジンの規則ファイルがこのチェックアウトに無い: \(engine.path)")
        }
        let bundled = try Data(contentsOf: try XCTUnwrap(LinebreakRules.resourceURL))
        XCTAssertEqual(try Data(contentsOf: engine), bundled, "エンジンの規則ファイルが変わった。ios/VAECore/Sources/VAECore/Resources にコピーし直し、SHA-256 の定数も変える")
    }

    /// Python の test_hiragana_words_are_not_split と同じ 14 件(Q-33 で Python 側の答えが 1 件変わった:「まってください/いま」)
    func testHiraganaWordsAreNotSplit() {
        let cases: [([String], String)] = [
            (["あしたは", "あ", "そびに", "いきます"], "あしたは/あそびに/いきます"),                // 「あ/そびに」
            (["やったり", "いいな", "おしたり", "すこし"], "やったり/いいなおしたり/すこし"),        // 「いいな/おしたり」
            (["すこしかんが", "えてたり"], "すこし/かんがえてたり"),                                  // 「かんが/えてたり」→ 語の頭へ
            (["こうえんであ", "そんでいる"], "こうえんで/あそんでいる"),
            (["かさを", "もってで", "かけました"], "かさを/もって/でかけました"),
            (["ぼくの", "ほうにと", "びついてきました"], "ぼくの/ほうに/とびついてきました"),
            (["いま", "じ", "ゅんびちゅう"], "いま/じゅんびちゅう"),                                 // 小さい仮名は行の頭に来ない
            (["まってくださいいまじ", "ゅんびです"], "まってください/いま/じゅんびです"),      // 「ください/」は Q-33 の言い終わりの候補
            (["は", "い", "山田です。"], "はい/山田です。"),                                            // 1 文字の文節は次に付ける
            (["公園で", "も", "あそんだ"], "公園でも/あそんだ"),                                       // 1 文字の助詞は前に付ける
            (["でもさい", "ごは", "たのしかった"], "でも/さいごは/たのしかった"),
            (["ください", "ごはんを"], "ください/ごはんを"),                                           // 「さいご」と読まない
            (["ここで", "かけっこを", "した"], "ここで/かけっこを/した"),                             // 「でかけ」と読まない
            (["わたし", "たちは", "いく"], "わたし/たちは/いく"),
        ]
        for (chunks, want) in cases {
            XCTAssertEqual(cut(chunks.joined(), chunks), want, "\(chunks)")
        }
    }

    /// Python の test_shifted_break_that_would_start_the_sentence_is_dropped
    func testShiftedBreakThatWouldStartTheSentenceIsDropped() {
        XCTAssertEqual(cut("あそびにきてくれて", ["あ", "そびに", "きてくれて"]), "あそびに/きてくれて")
        XCTAssertTrue(cut("ちょっとまって", ["ちょ", "っとまって"]).hasPrefix("ちょっと"))        // 「ちょ/っと」にしない
        // Q-33: 「ちょっと/まって」の「と」の後は助詞の後の候補なので、候補が 1 つあり、任意の位置は足さない(Python と同じ)。
        // 1 行 2 文字でも同じ候補だけ(Python と同じ候補で収まらないときの予備は rankedBreaks(fallback: true) だけが足す)
        let narrow = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 100_000, maxLineChars: 2)
        XCTAssertEqual(cut("ちょっとまって", ["ちょ", "っとまって"]), "ちょっと/まって")
        XCTAssertEqual(cut("ちょっとまって", ["ちょ", "っとまって"], layout: narrow), "ちょっと/まって")
        // 予備の任意の位置(Swift だけ): 「まって」の中は分けてはいけない範囲の外(「まっ/て」)を選ぶ。「ちょっと」は範囲の外が無いので内側も使う
        var nl = narrow
        nl.phraser = { _ in ["ちょ", "っとまって"] }
        let fb = nl.allowedBreaks("ちょっとまって", fallback: true).map { $0.pos }
        XCTAssertEqual(fb, [1, 2, 3, 4, 6])
    }

    /// Python の test_polite_endings_are_not_split_even_without_phrase_bounds。文節の境目が無い断片は任意の位置で分けるが、
    /// 「でしょう」「でした」の中は避ける(候補が 1 つも無いときの任意の位置は Python と同じ。予備の任意の位置を足しても同じ答え)
    func testPoliteEndingsAreNotSplitEvenWithoutPhraseBounds() {
        let narrow = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 100_000, maxLineChars: 2)
        let a = cut("どうでしょう", ["どうでしょう"], layout: narrow)
        XCTAssertEqual(a, "ど/う/でしょう")
        for x in ["で/し", "し/ょ", "しょ/う"] { XCTAssertFalse(a.contains(x), a) }
        let b = cut("いちいでした", ["いちいでした"], layout: narrow)
        XCTAssertFalse(b.contains("で/し"), b)
        XCTAssertEqual(b, "い/ち/い/でした")
        var nl = narrow
        nl.phraser = { [$0] }
        XCTAssertEqual(nl.allowedBreaks("どうでしょう", fallback: true).map { $0.pos }, [1, 2])
    }

    /// Python の test_real_budoux_does_not_split_inside_words と同じ文を、端末の文節(文字の種類の切り替わり)で。
    /// 幅の制限なしでは語の内側に区切りの候補が無い(Python と同じ確認)。実際の画面(縦 1080 幅・横 1920 幅)でも、
    /// 画面に出る行で語が分かれないことを確かめる(Python と同じ候補で収まらないときの予備の任意の位置は Swift だけ)
    func testDeviceSegmentationDoesNotSplitInsideWords() {
        let cases: [(String, String)] = [
            ("あしたまでにしゅくだいをおわらせてからあそびにいきます", "あそび"),
            ("いろいろなことばをやったりいいなおしたりすこしかんがえてたりはなしたり", "いいなおしたり"),
            ("いろいろなことばをやったりいいなおしたりすこしかんがえてたりはなしたり", "かんがえ"),
            ("こどもたちがこうえんであそんでいるところをとりました", "あそん"),
            ("ちょっとまってくださいいまじゅんびしています", "じゅんび"),
            ("みんなでおしたりひっぱったりしてたのしくあそびました", "あそび"),
            ("でもさいごはちゃんとすべれるようになってうれしかったです", "さいご"),
            ("きのうはともだちとうみにいってたのしかったです", "たのし"),
        ]
        let layouts = [wide, SubtitleLayout.forCanvas(width: 1080, fontSize: 54), SubtitleLayout.forCanvas(width: 1920, fontSize: 54)]
        for (text, word) in cases {
            XCTAssertTrue(breaksInside(text, word, layout: wide).isEmpty, "\(word): \(cut(text))")
            for l in layouts.dropFirst() {
                let shown = l.splitUnits(text).flatMap { u -> [String] in
                    let t = SubtitleLayout.stripTrailing(u)
                    return l.splitLines(t) ?? [t]
                }
                XCTAssertEqual(shown.joined(), text)
                XCTAssertTrue(shown.contains { $0.contains(word) }, "\(word): \(shown)")
            }
        }
    }

    /// 端末の文節(文字の種類の切り替わり)にも同じ規則を当てる: 1 文字の助詞は前の文節に付ける(ENGINE_PORTING_SPEC.md §9)
    func testScriptChangePhrasesUseTheSameRules() {
        XCTAssertEqual(cut("公園に行く", ["公園", "に", "行く"]), "公園に/行く")
        XCTAssertEqual(cut("公園に行く"), "公園に/行く")
        // 読点の後の 1 文字の助詞は前に付けない(次がひらがなでなければ、そのまま)
        XCTAssertEqual(cut("雨、も降る", ["雨、", "も", "降る"]), "雨、/も/降る")
        // 文字起こしの字幕の文: 語の内側で分けず、全部の文字が残る
        let layout = SubtitleLayout.forCanvas(width: 1080, fontSize: 54)
        let t = "きょうはともだちとこうえんにいってみんなであそびました"
        let ws = Array(t).enumerated().map { TranscriptWord(s: Double($0.offset) * 0.12, e: Double($0.offset + 1) * 0.12, w: String($0.element)) }
        let evs = layout.buildEvents(ws)
        XCTAssertEqual(evs.map { $0.lines.joined() }.joined(), t)
        let shown = evs.flatMap { $0.lines }
        for w in ["ともだち", "あそび", "ました"] {
            XCTAssertTrue(shown.contains { $0.contains(w) }, "「\(w)」が行の間で分かれた: \(shown)")
        }
    }

    func testNoBreakSpansMergeOnlyOverlaps() {
        // 「ちょっと」の語と小さい仮名の範囲は重なるので 1 つ。「まっ」は接するだけなので別
        XCTAssertEqual(SubtitleLayout.noBreakSpans("ちょっとまって"), [0..<4, 4..<6])
        XCTAssertEqual(SubtitleLayout.shiftOutOfWords(2, [0..<4]), nil)
        XCTAssertEqual(SubtitleLayout.shiftOutOfWords(7, [5..<9]), 5)
        XCTAssertEqual(SubtitleLayout.shiftOutOfWords(5, [5..<9]), 5)
        // 「くださいごはん」の「さいご」は後読みで外す
        XCTAssertFalse(SubtitleLayout.noBreakSpans("くださいごはん").contains { $0.lowerBound == 2 && $0.upperBound == 5 })
    }
}
