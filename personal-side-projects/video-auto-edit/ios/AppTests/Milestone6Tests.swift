import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// 画面のレビューの 3 回目(2026-12-24): エラーのカードの間は「1本にまとめる」を押せない・
/// まとめの文字を項目の中で折り返さない・縦(SNS)の字幕を大きく
final class Milestone6Tests: XCTestCase {
    /// 失敗のカードの間は押せず、選び直す(idle に戻る)と押せる。処理中も押せない。止めた後・できあがりの後は押せる
    @MainActor
    func testCreateIsDisabledWhileErrorCardIsShown() {
        XCTAssertFalse(EditorModel.createEnabled(phase: .failed("短すぎる動画（1秒未満）は使えません"), usableClips: 3))
        XCTAssertFalse(EditorModel.createEnabled(phase: .working, usableClips: 3))
        XCTAssertFalse(EditorModel.createEnabled(phase: .importing, usableClips: 3))
        XCTAssertFalse(EditorModel.createEnabled(phase: .idle, usableClips: 0))
        XCTAssertTrue(EditorModel.createEnabled(phase: .idle, usableClips: 3))
        XCTAssertTrue(EditorModel.createEnabled(phase: .stopped("作るのを中止しました。"), usableClips: 1))
        XCTAssertTrue(EditorModel.createEnabled(phase: .done, usableClips: 1))
        // 新しいモデル(何も選んでいない)は押せない
        let m = EditorModel()
        XCTAssertFalse(m.canCreate)
        XCTAssertFalse(m.isFailed)
    }

    /// 「3本・計0:21・12月23日」は「・」の所だけで折り返す(項目の中に WORD JOINER を入れる)。見える文字は同じ
    func testSummaryTokensStayTogether() {
        let s = "3本・計0:21・12月23日"
        let k = Format.keepTokensTogether(s)
        XCTAssertEqual(k.filter { $0 != Format.wordJoiner }, s)
        XCTAssertTrue(k.contains("月\u{2060}2"), "「12月」と「23日」の間で折り返せてしまう")
        // 「・」の前後には入れない(そこで折り返せる)
        XCTAssertFalse(k.contains("\u{2060}・") || k.contains("・\u{2060}"))
        // 日付の範囲は「〜」の後で折り返せる
        let r = Format.keepTokensTogether("12月20日〜23日")
        XCTAssertTrue(r.contains("〜2"))
        XCTAssertEqual(r.filter { $0 != Format.wordJoiner }, "12月20日〜23日")
    }

    /// 本当の文字の組み方(TextKit)で、狭い幅でも「12月」と「23日」の間では折り返さず、「・」の後で折り返す
    func testSummaryWrapsOnlyAtSeparatorsInTextKit() {
        func lines(_ text: String, width: CGFloat, font: UIFont) -> [String] {
            let storage = NSTextStorage(string: text, attributes: [.font: font])
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: width, height: 10_000))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            var out: [String] = []
            let ns = text as NSString
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, glyphs, _ in
                let chars = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                out.append(String(ns.substring(with: chars).filter { $0 != Format.wordJoiner }))
            }
            return out
        }
        let font = UIFont.systemFont(ofSize: 30, weight: .semibold)
        let plain = "3本・計0:21・12月23日"
        let joined = Format.keepTokensTogether(plain)
        // 「3本・計0:21・12月」までは入り、「23日」は入らない幅
        let head = NSAttributedString(string: "3本・計0:21・12月2", attributes: [.font: font]).size().width
        let width = floor(head) - 1
        print("VAE-TEST wrap plain: \(lines(plain, width: width, font: font)) joined: \(lines(joined, width: width, font: font))")
        XCTAssertEqual(lines(joined, width: width, font: font), ["3本・計0:21・", "12月23日"])
    }

    /// 縦の字幕は短辺の 7%、横は 5% のまま。縦の字幕の下端は 23% のまま
    func testPortraitSubtitlesAreLarger() {
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1080, height: 1920), 75)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1920, height: 1080), 54)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1280, height: 720), 36)
        XCTAssertEqual(TextRenderer.subtitleBottom(width: 1080, height: 1920), 0.23)
        let tall = VideoRenderer.subtitleLayout(width: 1080, height: 1920)
        // 12 字の行は縦の幅に収まる(見本の字幕の長さ)。16 字の行は収まらないので分ける
        XCTAssertTrue(tall.fits("このあと駅のほうも"))
        XCTAssertFalse(tall.fits("ここのケーキがすごくおいしいので"))
    }
}
