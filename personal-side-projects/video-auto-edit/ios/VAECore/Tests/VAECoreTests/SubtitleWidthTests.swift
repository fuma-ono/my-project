import Foundation
import XCTest
@testable import VAECore

/// Q-34: 表示単位の終わりの「。」「、」は消してから表示するので、2 行に収まるかを測るときにも数えない。
/// 表示する「？」「！」と、1 行目の終わりに残る「、」は数える。エンジンの tests/test_subtitles.py の test_q34_* と同じ入力・同じ答え
/// (例文はすべて作った文)。幅は 1 文字 = 10 の決まった測り方で、文字数の上限は無し。文節は端末の方式(文字の種類の切り替わり)
final class SubtitleWidthTests: XCTestCase {
    /// 1 行 n 文字ちょうど(幅 10 × n)
    func layout(_ n: Int) -> SubtitleLayout {
        SubtitleLayout(measure: { Double($0.count) * 10 }, maxWidth: Double(n * 10), maxLineChars: nil)
    }

    func testUnitFitsIgnoresStrippedTrailingPeriod() {
        let six = layout(6)
        XCTAssertTrue(six.unitFits("明日は海に、行こうと思う。"))
        XCTAssertTrue(six.unitFits("明日は海に、行こうと思う、"))
        // 前の測り方(「。」込み)では収まらなかった
        XCTAssertNil(six.splitLines("明日は海に、行こうと思う。"))
    }

    func testUnitFitsCountsDisplayedMarks() {
        XCTAssertFalse(layout(6).unitFits("明日は海に、行こうと思う？"))      // 「？」は表示する
        XCTAssertFalse(layout(6).unitFits("明日は海に、行こうと思う！"))
        XCTAssertFalse(layout(5).unitFits("明日は海に、行こうと思う。"))      // 1 行目の終わりの「、」は表示する
    }

    func testSplitUnitsPeriodDoesNotForceAnExtraDisplay() {
        let six = layout(6)
        XCTAssertEqual(six.splitUnits("明日は海に行って泳ごう、それから山にも登ろう。"), ["明日は海に行って泳ごう、", "それから山にも登ろう。"])
        XCTAssertEqual(six.splitUnits("今日は朝から晴れて暖かい、午後は公園に行く。"), ["今日は朝から晴れて暖かい、", "午後は公園に行く。"])
    }

    func testBuildEventsMeasuresDisplayedText() {
        let six = layout(6)
        func lines(_ t: String) -> [[String]] {
            let evs = six.buildEvents([TranscriptWord(s: 0, e: 3, w: t)])
            XCTAssertFalse(evs.contains { $0.overflow }, "\(evs.map { $0.lines })")
            return evs.map { $0.lines }
        }
        XCTAssertEqual(lines("明日は海に、行こうと思う。"), [["明日は海に、", "行こうと思う"]])
        // 「？」は表示するので 2 行目に入らず、2 回の表示になる(単位の終わりの「、」は消える)
        XCTAssertEqual(lines("明日は海に、行こうと思う？"), [["明日は海に"], ["行こうと", "思う？"]])
        XCTAssertEqual(lines("明日は海に行って泳ごう、それから山にも登ろう。"), [["明日は海に", "行って泳ごう"], ["それから", "山にも登ろう"]])
    }
}
