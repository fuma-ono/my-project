import XCTest
@testable import VAECore

/// 横の動画の字幕を短辺の 5%(1920×1080 で 54 画素)から 6.5%(70 画素)に上げた(Q-37、2026-12-26)ときの行分け。
/// 1 行 16 字・2 行まで・左右の余白 6% は同じ。横は 16 字の上限が幅より先に効くので、行の分け方は 54 画素のときと同じ。
/// 文は Python の tests/test_q37_landscape_subtitles.py と同じ
final class LandscapeSubtitleTests: XCTestCase {
    let wide = SubtitleLayout.forCanvas(width: 1920, fontSize: 70)
    let texts = [
        "ここのケーキがすごくおいしいので、また来たいです",
        "きょうはともだちとこうえんにいってみんなであそびました",
        "このあと駅のほうも歩いてみようか",
        "12月23日の14時10分に集合ね",
        "今日は朝から天気が良かったので海まで足をのばしてみました",
    ]

    func words(_ t: String) -> [TranscriptWord] {
        Array(t).enumerated().map { TranscriptWord(s: Double($0.offset) * 0.12, e: Double($0.offset + 1) * 0.12, w: String($0.element)) }
    }

    func testSixteenCharsStillFitTheWidth() {
        XCTAssertTrue(wide.fits(String(repeating: "あ", count: 16)))
        XCTAssertTrue(wide.fits("ここのケーキがすごくおいしいので"))
    }

    func testLinesFitAndAtMostTwoLinesAndNothingIsLost() {
        for t in texts {
            let evs = wide.buildEvents(words(t))
            XCTAssertFalse(evs.isEmpty, t)
            XCTAssertEqual(evs.map { $0.lines.joined() }.joined().filter { !"、。".contains($0) }, t.filter { !"、。".contains($0) },
                           "文字が欠けた: \(t)")
            for e in evs {
                XCTAssertLessThanOrEqual(e.lines.count, 2, "\(t): \(e.lines)")
                for l in e.lines {
                    // 16 字の上限は、行の終わりの「、」「。」を数えない(SubtitleLayout.fits と同じ。Python の len(line.rstrip(UNIT_STRIP)))
                    XCTAssertLessThanOrEqual(SubtitleLayout.stripTrailing(l).count, Captions.lineChars, "\(t): \(l)")
                    XCTAssertLessThanOrEqual(wide.measure(l), wide.maxWidth + 0.5, "\(t): 「\(l)」が幅に収まらない")
                }
            }
            print("VAE-TEST landscape 70px: \(evs.map { $0.lines })")
        }
    }

    /// 横は字を大きくしても行の分け方は同じ(16 字の上限で決まる)
    func testLineBreaksAreTheSameAsAt54px() {
        let old = SubtitleLayout.forCanvas(width: 1920, fontSize: 54)
        for t in texts {
            XCTAssertEqual(wide.buildEvents(words(t)).map { $0.lines }, old.buildEvents(words(t)).map { $0.lines }, t)
        }
    }
}
