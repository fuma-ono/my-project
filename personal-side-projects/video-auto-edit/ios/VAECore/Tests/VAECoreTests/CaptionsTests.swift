import XCTest
@testable import VAECore

/// Python の tests/test_captions.py・test_title.py と同じ確認(Q-25・Q-26・Q-27)
final class CaptionsTests: XCTestCase {
    func w(_ parts: String..., t0: Double = 0, d: Double = 0.1) -> [TranscriptWord] { w(parts, t0: t0, d: d) }

    func w(_ parts: [String], t0: Double = 0, d: Double = 0.1) -> [TranscriptWord] {
        var out: [TranscriptWord] = []
        var t = t0
        for p in parts {
            out.append(TranscriptWord(s: t, e: t + d, w: p, p: 0.9))
            t += d
        }
        return out
    }

    func text(_ ws: [TranscriptWord]?) -> String? { ws.map { $0.filter { !$0.drop }.map { $0.w }.joined() } }

    func testFillerOnlyUtterancesAreSkipped() {
        XCTAssertNil(Captions.cleanWords(w("え", "っ", "と、")).words)
        XCTAssertEqual(Captions.cleanWords(w("え", "っ", "と、")).reason, "言い淀みだけ")
        XCTAssertNil(Captions.cleanWords(w("うん、", "うん。")).words)
        XCTAssertNil(Captions.cleanWords(w("は", "い。")).words)                       // 合図・相づちだけ
    }

    func testMemoLikeUtterancesAreSkipped() {
        XCTAssertEqual(Captions.cleanWords(w("撮", "れ", "て", "る", "？")).reason, "撮影の確認(メモ的な発言)")
        XCTAssertNil(Captions.cleanWords(w("テ", "ス", "ト、", "テ", "ス", "ト")).words)
        XCTAssertEqual(text(Captions.cleanWords(w("テ", "ス", "ト", "の", "結", "果", "で", "す")).words), "テストの結果です")
    }

    func testFillersAndLeadingCueAreRemovedButContentWordsStay() {
        XCTAssertEqual(text(Captions.cleanWords(w("あ", "の、", "今", "日")).words), "今日")
        XCTAssertEqual(text(Captions.cleanWords(w("あ", "の", "動", "画")).words), "あの動画")
        XCTAssertEqual(text(Captions.cleanWords(w("は", "い、", "二", "千", "年、")).words), "二千年、")
        XCTAssertEqual(text(Captions.cleanWords(w("は", "い", "堂", "川", "で", "す。")).words), "堂川です。")   // 区切りが無くても、漢字が続けば合図(Q-30)
        XCTAssertEqual(text(Captions.cleanWords(w("う", "ー", "ん、", "そ", "う", "だ", "ね。")).words), "そうだね。")
        XCTAssertEqual(text(Captions.cleanWords(w("う", "ま", "く", "い", "っ", "た")).words), "うまくいった")
    }

    /// Q-30: 音声認識は頭の「はい」に読点を付けないことが多い(「はいきょうは」「はい堂川さんです」)。Python の
    /// test_bare_leading_hai_is_removed_only_before_a_new_phrase と同じ確認
    func testBareLeadingHaiIsRemovedOnlyBeforeANewPhrase() {
        func chars(_ t: String) -> [TranscriptWord] { w(Array(t).map(String.init)) }
        XCTAssertEqual(text(Captions.cleanWords(chars("はいきょうは友達と")).words), "きょうは友達と")
        XCTAssertEqual(text(Captions.cleanWords(chars("はい今日は")).words), "今日は")
        XCTAssertEqual(text(Captions.cleanWords(chars("はいってきました")).words), "はいってきました")    // 動詞の「はいる」は残す
        XCTAssertEqual(text(Captions.cleanWords(chars("はいたつです")).words), "はいたつです")
        XCTAssertEqual(text(Captions.cleanWords(w("はい今日", "は")).words), "はい今日は")           // 語の境目が合わなければ外さない
        XCTAssertEqual(text(Captions.cleanWords(chars("じゃあこれで")).words), "これで")
        XCTAssertNil(Captions.cleanWords(chars("はい。")).words)
    }

    func testLeadingEtoWithoutPunctuationIsRemoved() {
        let ws = [TranscriptWord(s: 12.596, e: 12.696, w: "え", p: 1), TranscriptWord(s: 12.696, e: 12.776, w: "っ", p: 1),
                  TranscriptWord(s: 12.776, e: 13.216, w: "と", p: 1)] + w("十", "四", "時", "で", "す", t0: 13.216, d: 0.2)
        XCTAssertEqual(text(Captions.cleanWords(ws).words), "十四時です")
    }

    func ev(_ s: Double, _ e: Double, _ t: String, seg: (Double, Double) = (0, 20), voice: Double? = nil) -> SubtitleEvent {
        SubtitleEvent(s: s, e: e, lines: [t], segStart: seg.0, segEnd: seg.1, voiceStart: voice ?? s)
    }

    func testFastSubtitleIsExtendedIntoFreeTime() {
        var evs = [ev(1, 2, String(repeating: "あ", count: 12)), ev(5, 6, String(repeating: "い", count: 4))]
        XCTAssertEqual(Captions.fitReadingSpeed(&evs), 0)
        XCTAssertEqual(evs[0].e, 2.5, accuracy: 1e-6)
        XCTAssertEqual(evs[0].s, 1.0)
    }

    func testFastSubtitleDoesNotCrossTheCut() {
        var evs = [ev(1, 2, String(repeating: "あ", count: 12), seg: (0, 2.1))]
        Captions.fitReadingSpeed(&evs)
        XCTAssertLessThanOrEqual(evs[0].e, 2.1 + 1e-6)
        XCTAssertEqual(evs[0].s, 0.7, accuracy: 1e-6)                                   // 足りない分は声の 0.3 秒前から
        var fast = [ev(1, 2, String(repeating: "あ", count: 20), seg: (1, 2))]
        XCTAssertEqual(Captions.fitReadingSpeed(&fast), 1)                              // 間が無ければ速いまま(言葉は削らない)
    }

    func testFastSubtitleBorrowsFromASlowNeighbour() {
        var evs = [ev(0.5, 2.48, String(repeating: "あ", count: 20), seg: (0, 6)), ev(2.5, 6, String(repeating: "い", count: 8), seg: (0, 6))]
        XCTAssertEqual(Captions.fitReadingSpeed(&evs), 0)
        XCTAssertEqual(evs[0].e - evs[0].s, 2.5, accuracy: 1e-3)
        XCTAssertEqual(evs[0].s, 0.2, accuracy: 1e-6)
        XCTAssertGreaterThan(evs[1].s - 2.5, 0)
        XCTAssertLessThanOrEqual(evs[1].s - 2.5, Captions.lagSec + 1e-6)
        XCTAssertEqual(evs[1].e, 6.0)
        XCTAssertLessThan(evs[0].e, evs[1].s)
    }

    func testLongSentenceIsSplitIntoShortDisplays() {
        let t = "はいきょうは友達と一緒に駅前の新しいカフェにいってきましたてん内はとても明るくて"
        let ws = Array(t).enumerated().map { TranscriptWord(s: Double($0.offset) * 0.11, e: Double($0.offset + 1) * 0.11, w: String($0.element)) }
        let layout = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 1920 - 230)
        let evs = layout.buildEvents(ws)
        XCTAssertGreaterThanOrEqual(evs.count, 2)
        XCTAssertTrue(evs.allSatisfy { $0.lines.allSatisfy { $0.count <= Captions.lineChars } }, "\(evs.map { $0.lines })")
        XCTAssertTrue(evs.allSatisfy { $0.lines.count <= 2 })
        XCTAssertEqual(evs.map { $0.lines.joined() }.joined(), t)
        var wide = layout
        wide.maxLineChars = nil
        XCTAssertGreaterThan(wide.buildEvents(ws).flatMap { $0.lines }.map { $0.count }.max() ?? 0, Captions.lineChars)   // 幅だけだと 1 行が長い
    }

    func testLineBreakDoesNotSplitToiuOrNumbers() {
        let layout = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 1690)
        let t = "編集ができるかどうかと言うものを試しております"
        let pos = layout.allowedBreaks(t).map { $0.pos }
        let i = Array(t).firstIndex(of: "と")!
        XCTAssertTrue(pos.contains(i), "\(pos)")                                      // 「かどうか/と言う」
        XCTAssertFalse(pos.contains(i + 1))
        let d = "今日は2026年11月1日です"
        let dpos = layout.allowedBreaks(d).map { $0.pos }
        let a = Array(d)
        let s0 = a.firstIndex(of: "2")!, s1 = a.firstIndex(of: "で")!
        XCTAssertFalse(dpos.contains { $0 > s0 && $0 < s1 }, "\(dpos)")                 // 日付の中では区切らない
    }

    /// Q-28: ひらがなの多い文字起こしの長い文節の中にも、区切りの候補を足す(Python の test_inner_breaks_in_long_hiragana_phrases と同じ確認)
    func testInnerBreaksInLongHiraganaPhrases() {
        let layout = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 100_000, maxLineChars: nil)
        func hasBreakAfter(_ t: String, _ heads: String...) -> Bool {
            let pos = Set(layout.allowedBreaks(t).map { $0.pos })
            let a = Array(t)
            return heads.allSatisfy { h in
                let hc = Array(h)
                guard let i = (0...(a.count - hc.count)).first(where: { Array(a[$0..<($0 + hc.count)]) == hc }) else { return false }
                return pos.contains(i + hc.count)
            }
        }
        XCTAssertTrue(hasBreakAfter("ほんとにおいしくてまたきたいと思いました", "おいしくて"))                     // 「〜て」の後
        XCTAssertTrue(hasBreakAfter("駅前の新しいカフェにいってきましたてん内はとても明るくてまどからの景色もすばらしかったですケーキも",
                                    "いってきました", "すばらしかったです", "明るくて"))                        // 言い終わり・「〜て」の後
        XCTAssertTrue(hasBreakAfter("えっとこれからみんなでごはんをたべにいこうとおもってます", "ごはんを", "いこうと"))
        XCTAssertEqual(SubtitleLayout.innerBreaks("おいしくてまたきたいと"), [5])
        XCTAssertEqual(SubtitleLayout.innerBreaks("いこうとおもってます"), [4])                         // 「おもって/ます」は分けない
        XCTAssertEqual(SubtitleLayout.innerBreaks("いいなおしたりすこし"), [7])                          // 「〜たり」の後
        // 補助の言葉は分けない(〜ている・〜てた・〜てて・〜でした・〜ですね)
        for t in ["おもっていました", "まってていいですか", "たのしかったですねまた", "そこでしたけど"] {
            let a = Array(t), br = SubtitleLayout.innerBreaks(t)
            let cut = zip([0] + br, br + [a.count]).map { String(a[$0.0..<$0.1]) }.joined(separator: "/")
            for x in ["て/い", "て/て", "で/し", "す/ね", "た/け"] { XCTAssertFalse(cut.contains(x), cut) }
        }
        // 短い文節(6 文字未満)には足さない: 幅に収まる短い文では、境目の代わりの位置だけ
        XCTAssertEqual(layout.allowedBreaks("たべてみた").map { $0.pos }, [])
    }

    /// Q-28: 文字起こしの最後の語の終わり(11.776)が動画の長さ(11.76)を越えても、動画の終わりまで使う区間なら字幕に入れる
    func testLastWordPastClipEndIsKept() {
        let ws = Array("思いまし").enumerated().map { TranscriptWord(s: 10.0 + 0.3 * Double($0.offset), e: 10.3 + 0.3 * Double($0.offset),
                                                                   w: String($0.element), p: 0.9) }
            + [TranscriptWord(s: 11.726, e: 11.776, w: "た。", p: 0.9)]
        let g = SubtitlePlanner.confidentGroups(ws, start: 10.0, end: 11.76, clipDuration: 11.76).groups
        XCTAssertEqual(g.flatMap { $0 }.map { $0.w }.joined(), "思いました。")
        // 動画の途中で終わる区間では、大きく越える語は入れない(声が途中で切れるため)
        let g2 = SubtitlePlanner.confidentGroups(ws, start: 10.0, end: 11.5, clipDuration: 20.0).groups
        XCTAssertEqual(g2.flatMap { $0 }.map { $0.w }.joined(), "思いまし")
        // 0.06 秒以内の越えは入れる
        let g3 = SubtitlePlanner.confidentGroups(ws, start: 10.0, end: 11.73, clipDuration: 20.0).groups
        XCTAssertEqual(g3.flatMap { $0 }.map { $0.w }.joined(), "思いました。")
    }

    func testSplitLinesPrefersAfterComma() {
        let layout = SubtitleLayout(measure: SubtitleLayout.approxMeasure(fontSize: 54), maxWidth: 10_000)
        let lines = layout.splitLines("今日はとても楽しかったので、また来たいと思います")
        XCTAssertEqual(lines?.count, 2)
        XCTAssertEqual(lines?.first?.last, "、")
    }

    func conv(_ t: String) -> String {
        Captions.arabicNumerals(Array(t).enumerated().map { TranscriptWord(s: Double($0.offset), e: Double($0.offset + 1), w: String($0.element)) })
            .map { $0.w }.joined()
    }

    func testDatesAndTimesBecomeArabicNumerals() {
        XCTAssertEqual(conv("二千二十六年十一月一日日曜日の十四時半ごろです。"), "2026年11月1日日曜日の14時半ごろです。")
        XCTAssertEqual(conv("十四時十分に二十四時間"), "14時10分に24時間")
        XCTAssertEqual(conv("一万円と三千五百円、二〇二六年"), "1万円と3500円、2026年")
    }

    func testWordsThatOnlyLookLikeNumbersStay() {
        for t in ["一緒に", "一人で", "十分です", "万一の時", "七五三の日", "一日中", "五人で", "一時的に", "一時停止", "三日月",
                  "五分五分", "二分する", "一月に"] {
            XCTAssertEqual(conv(t), t)
        }
    }

    // MARK: - Q-31: 独立 QA の指摘の回帰テスト(Python の tests/test_captions.py と同じ確認)

    func chars(_ t: String, t0: Double = 0) -> [TranscriptWord] { w(Array(t).map(String.init), t0: t0) }

    /// E1: 発話の頭の「えと」で始まる語(「えとうさん」)を欠けさせない
    func testLeadingEtoThatStartsARealWordStays() {
        for t in ["えとうさんが来た", "エトセトラだね", "エトワール", "えとは何"] {
            XCTAssertEqual(text(Captions.cleanWords(chars(t)).words), t)
        }
        XCTAssertEqual(text(Captions.cleanWords(chars("それはえとうさんが")).words), "それはえとうさんが")   // 語の途中の「えと」+「う」も残す
    }

    func testLeadingEtoFillerIsStillRemoved() {
        XCTAssertEqual(text(Captions.cleanWords(chars("えと、今日は")).words), "今日は")                     // 句読点
        XCTAssertEqual(text(Captions.cleanWords(chars("えっと今日は")).words), "今日は")                     // 書き方
        XCTAssertEqual(text(Captions.cleanWords(chars("ええとそうだね")).words), "そうだね")
        XCTAssertEqual(text(Captions.cleanWords(chars("えーとそうだね")).words), "そうだね")
        XCTAssertEqual(text(Captions.cleanWords(chars("えと今日は")).words), "今日は")                       // すぐ後ろが漢字
        XCTAssertEqual(text(Captions.cleanWords(w("え", "と") + chars("そうだね", t0: 0.35)).words), "そうだね")   // 0.15 秒の間
        let stretched = [TranscriptWord(s: 0, e: 0.1, w: "え", p: 0.9), TranscriptWord(s: 0.1, e: 0.5, w: "と", p: 0.9)]
            + chars("そうだね", t0: 0.5)                                                                     // 「と」を伸ばす
        XCTAssertEqual(text(Captions.cleanWords(stretched).words), "そうだね")
    }

    /// E2: 1 つの語に数が複数あっても、すべて直す
    func testEveryNumeralInOneWordTokenIsConverted() {
        let a = Captions.arabicNumerals([TranscriptWord(s: 0, e: 2, w: "二千二十六年十一月一日")])
        XCTAssertEqual(a.map { $0.w }, ["2026年11月1日"])
        let b = Captions.arabicNumerals([TranscriptWord(s: 0, e: 1, w: "十四時"), TranscriptWord(s: 1, e: 2, w: "十分から十五時三十分")])
        XCTAssertEqual(b.map { $0.w }.joined(), "14時10分から15時30分")
    }

    /// E3: 「十二分に」「十八番」「二十分の一」は数にしない
    func testIdiomsAndFractionsAreNotNumbers() {
        XCTAssertEqual(conv("十二分に楽しんだ"), "十二分に楽しんだ")
        XCTAssertEqual(conv("私の十八番です"), "私の十八番です")
        XCTAssertEqual(conv("二十分の一"), "二十分の一")
        XCTAssertEqual(conv("三分の二"), "三分の二")
        XCTAssertEqual(conv("二十分の休憩"), "20分の休憩")                                    // 分数でなければ時間
        XCTAssertEqual(conv("十時十二分に集合"), "10時12分に集合")                            // 時刻の続きなら数
        XCTAssertEqual(conv("十八番線のホーム"), "18番線のホーム")
    }

    /// E4: 日付・時刻の書き方を揃える(1 文字の数だけ漢字で残さない)
    func testDatesAndTimesUseOneStyle() {
        XCTAssertEqual(conv("三月三日と十二月二十五日"), "3月3日と12月25日")
        XCTAssertEqual(conv("三月十五日"), "3月15日")
        XCTAssertEqual(conv("九時から十時まで"), "9時から10時まで")
        XCTAssertEqual(conv("十一時から十二時まで"), "11時から12時まで")
        XCTAssertEqual(conv("一月一日の午後一時半"), "1月1日の午後1時半")
        XCTAssertEqual(conv("一時間から二時間"), "1時間から2時間")                            // 「〜時間」は 1 でも揃える
        XCTAssertEqual(conv("三分後に十分くらい"), "3分後に10分くらい")                      // 時間の長さを表す言葉が続く「分」
        XCTAssertEqual(conv("十分です"), "十分です")
        XCTAssertEqual(conv("一時的に"), "一時的に")
    }

    /// E5: 「はい、チーズ！」「あれ、取って。」の頭は外さない
    func testLeadingWordsWithMeaningStay() {
        XCTAssertEqual(text(Captions.cleanWords(w("は", "い、", "チ", "ー", "ズ", "！")).words), "はい、チーズ！")
        XCTAssertEqual(text(Captions.cleanWords(w("あ", "れ、", "取", "っ", "て。")).words), "あれ、取って。")
        XCTAssertEqual(text(Captions.cleanWords(w("は", "い、", "今", "日", "は")).words), "今日は")      // ほかの「はい、」は外す
    }

    func testNumeralAcrossWordTokensKeepsTiming() {
        let ws = Captions.arabicNumerals([TranscriptWord(s: 0, e: 0.5, w: "十"), TranscriptWord(s: 0.5, e: 1.0, w: "四"),
                                          TranscriptWord(s: 1.0, e: 1.4, w: "時半")])
        XCTAssertEqual(ws.map { $0.w }, ["14", "", "時半"])
        XCTAssertEqual(ws[0].s, 0)
        XCTAssertEqual(ws[0].e, 1.0)
        // 1 語に 2 つの数(端末の音声認識は語が長いことがある)。Python 版はここで前の変換を上書きしていた
        XCTAssertEqual(Captions.arabicNumerals([TranscriptWord(s: 0, e: 1, w: "十四時十分")]).map { $0.w }, ["14時10分"])
    }

    func testDedupeRepeats() {
        let ws = [TranscriptWord(s: 0, e: 0.5, w: "これは、"), TranscriptWord(s: 0.5, e: 1, w: "これは"), TranscriptWord(s: 1, e: 2, w: "何でしょう")]
        XCTAssertEqual(Captions.dedupeRepeats(ws).map { $0.w }.joined(), "これは何でしょう")
    }

    func testSubtitlePlannerStaysInsideEachCutAndSkipsFillers() {
        // 元の動画の 2〜6 秒を、完成動画の 10〜14 秒に置く
        var words: [TranscriptWord] = []
        for (i, ch) in Array("えっと、今日は駅前のカフェに来ました。").enumerated() {
            words.append(TranscriptWord(s: 2.2 + Double(i) * 0.15, e: 2.35 + Double(i) * 0.15, w: String(ch), p: 0.9))
        }
        var seg = PlanSegment(clip: 0, name: "a", start: 2, end: 6, score: 1, cat: "city", catJa: "街", faces: 0, speech: true,
                              created: 0, unusable: 0, sharp: 100, motion: 1, dur: 4, beats: nil, chapter: 0, reason: "")
        seg.dur = 4
        let layout = SubtitleLayout.forCanvas(width: 1920, fontSize: 54)
        let (evs, stats) = SubtitlePlanner.events(segments: [seg], starts: [10], words: [0: words], layout: layout)
        XCTAssertFalse(evs.isEmpty)
        let shown = evs.map { $0.lines.joined() }.joined()
        XCTAssertFalse(shown.contains("えっと"), shown)
        XCTAssertTrue(shown.contains("今日は"), shown)
        XCTAssertTrue(evs.allSatisfy { $0.s >= 10 - 1e-6 && $0.e <= 14 + 1e-6 })
        XCTAssertTrue(evs.allSatisfy { $0.lines.count <= 2 && $0.lines.allSatisfy { $0.count <= Captions.lineChars } })
        XCTAssertEqual(stats.tooFast, 0)
        // 確信度の低い文は出さない
        let low = words.map { w -> TranscriptWord in var x = w; x.p = 0.1; return x }
        XCTAssertTrue(SubtitlePlanner.events(segments: [seg], starts: [10], words: [0: low], layout: layout).events.isEmpty)
    }

    func testSpeechIntervalsCombineWordsAndVoicedSpans() {
        let ws = w("今", "日", "は", t0: 1.0, d: 0.2) + w("晴", "れ", t0: 3.0, d: 0.2)
        let sp = SpeechIntervals.combine(words: ws, voiced: [[1.5, 2.0], [8.0, 8.1]])
        XCTAssertEqual(sp, [[1.0, 2.0], [3.0, 3.4]])                          // 0.3 秒未満の区間は除く
        let sents = SpeechIntervals.sentences(w("今", "日", "は。", t0: 0, d: 0.3) + w("晴", "れ", t0: 2, d: 0.1))
        XCTAssertEqual(sents, [[0, 0.9]])                                     // 短い文(0.2 秒)は使わない
    }
}

final class TitleTests: XCTestCase {
    func testCaptureDateFromMetadataOnly() {
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: "2026-11-01T14:29:29+0900", utc: nil), TitlePlanner.Day(2026, 11, 1))
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let utc = ISO8601DateFormatter().date(from: "2026-10-31T20:00:00Z")!
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: nil, utc: utc, timeZone: tokyo), TitlePlanner.Day(2026, 11, 1))
        XCTAssertNil(TitlePlanner.captureDay(quickTime: nil, utc: nil))
        XCTAssertNil(TitlePlanner.captureDay(quickTime: nil, utc: Date(timeIntervalSince1970: 0)))   // 時計が初期値の機器
        // Q-31: UTC の creation_time は端末の時間帯の日付に(日本の 0〜9 時の撮影を前の日にしない)
        let early = ISO8601DateFormatter().date(from: "2026-10-31T16:30:00Z")!                   // 日本時間 11/1 01:30
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: nil, utc: early, timeZone: tokyo), TitlePlanner.Day(2026, 11, 1))
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: nil, utc: early, timeZone: TimeZone(identifier: "UTC")!), TitlePlanner.Day(2026, 10, 31))
        let late = ISO8601DateFormatter().date(from: "2026-11-01T14:59:00Z")!                    // 日本時間 23:59
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: nil, utc: late, timeZone: tokyo), TitlePlanner.Day(2026, 11, 1))
        // iPhone の creationdate(撮った場所の時刻と時差)を優先: ロサンゼルスの 10/31 夜(東京なら 11/1 16:30)
        let la = ISO8601DateFormatter().date(from: "2026-11-01T07:30:00Z")!
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: "2026-10-31T23:30:00-0800", utc: la, timeZone: tokyo), TitlePlanner.Day(2026, 10, 31))
        // 時計が初期値のままの creationdate は使わず、creation_time にする
        XCTAssertEqual(TitlePlanner.captureDay(quickTime: "1970-01-01T00:00:00+0000", utc: late, timeZone: tokyo), TitlePlanner.Day(2026, 11, 1))
    }

    func testTitleTextPerStyle() {
        let d = TitlePlanner.Day(2026, 11, 1)
        XCTAssertTrue(TitlePlanner.textFor([d], fmt: "vlog") == ("2026.11.01", "SUN"))
        XCTAssertTrue(TitlePlanner.textFor([d, TitlePlanner.Day(2026, 11, 3)], fmt: "vlog") == ("2026.11.01 – 11.03", ""))
        XCTAssertTrue(TitlePlanner.textFor([d], fmt: "cinema") == ("2026 . 11 . 01", ""))
    }

    func testPlanTitleUsesOnlyUsedClipsAndSkipsSNS() {
        func clip(_ i: Int, _ date: String?) -> ClipAnalysis {
            ClipAnalysis(idx: i, name: "c\(i)", duration: 5, width: 1920, height: 1080, hasAudio: false, created: 0, frames: [], emb: [],
                         shots: [], captureDate: date)
        }
        func seg(_ c: Int) -> PlanSegment {
            PlanSegment(clip: c, name: "", start: 0, end: 2, score: 0, cat: "", catJa: "", faces: 0, speech: false, created: 0,
                        unusable: 0, sharp: 0, motion: 0, dur: 2, beats: nil, chapter: 0, reason: "")
        }
        let clips = [clip(0, "2026-10-04"), clip(1, "2025-01-01"), clip(2, nil)]
        XCTAssertEqual(TitlePlanner.plan(clips: clips, segments: [seg(0), seg(2)], style: "vlog"),
                       TitlePlanner.Title(style: "vlog", main: "2026.10.04", sub: "SUN"))
        XCTAssertNil(TitlePlanner.plan(clips: clips, segments: [seg(0), seg(2)], style: "sns"))
        XCTAssertNil(TitlePlanner.plan(clips: clips, segments: [seg(2)], style: "vlog"))
    }

    func testTitleStaysInTheOpening() {
        let (s0, s1) = TitlePlanner.span(style: "vlog", total: 20)
        XCTAssertTrue(0 < s0 && s0 < s1 && s1 <= 3.5)
        XCTAssertLessThanOrEqual(TitlePlanner.span(style: "cinema", total: 4).1, 4 * 0.6 + 1e-6)
    }
}

/// Vision の画像の特徴量(VNGenerateImageFeaturePrint)を場面の近さに使う
final class FeatureSimilarityTests: XCTestCase {
    func testFeaturesAreUsedForNearDuplicatesWhenEveryClipHasThem() {
        var a = TestClips.clip(idx: 0, seconds: 8, sceneSec: 8)
        var b = TestClips.clip(idx: 1, seconds: 8, sceneSec: 8, created: 1_700_000_060)
        // 色の特徴では別の場面、Vision の特徴量では同じ場面(同じ景色を少し違う露出で撮った、など)
        let same = TestClips.unitVector(seed: 4242, dim: 64)
        a.features = Array(repeating: same, count: a.frames.count)
        b.features = Array(repeating: same, count: b.frames.count)
        XCTAssertTrue(Planner.usesFeatures([a, b]))
        let plan = Planner.plan([a, b], style: .vlog)
        XCTAssertTrue(plan.rejected.contains { $0.reason.contains("ほぼ同じ場面") }, "\(plan.rejected.map { $0.reason })")
        // 片方に特徴量が無ければ、全体で色の特徴にそろえる(別の場面として両方使う)
        b.features = []
        XCTAssertFalse(Planner.usesFeatures([a, b]))
        let plan2 = Planner.plan([a, b], style: .vlog)
        XCTAssertFalse(plan2.rejected.contains { $0.reason.contains("ほぼ同じ場面") })
        XCTAssertEqual(Set(plan2.segments.map { $0.clip }), [0, 1])
    }
}
