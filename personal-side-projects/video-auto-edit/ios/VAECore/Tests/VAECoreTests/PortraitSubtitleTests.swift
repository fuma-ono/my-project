import XCTest
@testable import VAECore

/// 縦(SNS)の字幕の大きさを上げた(短辺の 7% = 1080×1920 で 75 画素、2026-12-24)ときの行分け。
/// 字が大きくなっても、1 行は幅に収まり 16 字まで、1 回の表示は 2 行まで、文字は欠けない
final class PortraitSubtitleTests: XCTestCase {
    let tall = SubtitleLayout.forCanvas(width: 1080, fontSize: 75)

    func testLinesFitTheNarrowCanvas() {
        let texts = [
            "ここのケーキがすごくおいしいので、また来たいです",
            "きょうはともだちとこうえんにいってみんなであそびました",
            "このあと駅のほうも歩いてみようか",
            "12月23日の14時10分に集合ね",
        ]
        for t in texts {
            let ws = Array(t).enumerated().map { TranscriptWord(s: Double($0.offset) * 0.12, e: Double($0.offset + 1) * 0.12, w: String($0.element)) }
            let evs = tall.buildEvents(ws)
            XCTAssertFalse(evs.isEmpty, t)
            XCTAssertEqual(evs.map { $0.lines.joined() }.joined().filter { !"、。".contains($0) }, t.filter { !"、。".contains($0) },
                           "文字が欠けた: \(t)")
            for e in evs {
                XCTAssertLessThanOrEqual(e.lines.count, 2, "\(t): \(e.lines)")
                for l in e.lines {
                    XCTAssertLessThanOrEqual(l.count, Captions.lineChars, "\(t): \(l)")
                    XCTAssertLessThanOrEqual(tall.measure(l), tall.maxWidth + 0.5, "\(t): 「\(l)」が幅に収まらない")
                }
            }
            print("VAE-TEST portrait 75px: \(evs.map { $0.lines })")
        }
    }

    /// 縦の 1 行は横より短い(同じ文で、縦の方が行が多いか同じ)
    func testPortraitWrapsEarlierThanLandscape() {
        let wide = SubtitleLayout.forCanvas(width: 1920, fontSize: 70)   // 横の字幕(Q-37 で 54 → 70)
        let t = "ここのケーキがすごくおいしいので、また来たいです"
        let words = Array(t).enumerated().map { TranscriptWord(s: Double($0.offset) * 0.12, e: Double($0.offset + 1) * 0.12, w: String($0.element)) }
        let nTall = tall.buildEvents(words).flatMap { $0.lines }.count
        let nWide = wide.buildEvents(words).flatMap { $0.lines }.count
        XCTAssertGreaterThanOrEqual(nTall, nWide)
        XCTAssertLessThan(tall.maxWidth, Double(1080))
    }
}
