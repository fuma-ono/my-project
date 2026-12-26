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

    /// 縦の字幕は短辺の 7%、横は 6.5%(Q-37 で 5% から)。縦の字幕の下端は 23% のまま
    func testPortraitSubtitlesAreLarger() {
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1080, height: 1920), 75)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1920, height: 1080), 70)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1280, height: 720), 46)
        XCTAssertEqual(TextRenderer.subtitleBottom(width: 1080, height: 1920), 0.23)
        let tall = VideoRenderer.subtitleLayout(width: 1080, height: 1920)
        // 12 字の行は縦の幅に収まる(見本の字幕の長さ)。16 字の行は収まらないので分ける
        XCTAssertTrue(tall.fits("このあと駅のほうも"))
        XCTAssertFalse(tall.fits("ここのケーキがすごくおいしいので"))
    }

    /// 横の字幕は 6.5%(Q-37): 6.9 型を縦に持って横の動画を幅いっぱいに見ると約 16pt(前の 5% は約 12pt)。
    /// 書き出しの字(TextRenderer.measure)でも 16 字の行は横の幅に収まり、字幕を直す画面の決まり(1 行 16 字・2 行・32 字)はそのまま
    func testLandscapeSubtitlesAreLargerButKeepTheLineRules() {
        let fs = VideoRenderer.subtitleFontSize(width: 1920, height: 1080)
        XCTAssertEqual(fs, 70)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1080, height: 1080), 70, "正方形は横と同じ")
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 3840, height: 2160), 140)
        XCTAssertEqual(TextRenderer.subtitleBottom(width: 1920, height: 1080), 0.08, "下端は同じ")
        let onPhone = fs / 1080 * (440 * 9 / 16)
        XCTAssertTrue((15.5...17.0).contains(onPhone), "\(onPhone)pt")
        XCTAssertLessThan(fs, VideoRenderer.subtitleFontSize(width: 1080, height: 1920), "縦の方が大きいまま")
        let wide = VideoRenderer.subtitleLayout(width: 1920, height: 1080)
        XCTAssertTrue(wide.fits("ここのケーキがすごくおいしいので"), "16 字の行が横の幅に収まらない")
        XCTAssertTrue(wide.fits(String(repeating: "漢", count: 16)))
        let text = "今日は朝から天気が良かったので海まで足をのばしてみました"
        XCTAssertNil(SubtitleEditList.problem(text, layout: wide))
        let ls = SubtitleEditList.lines(for: text, layout: wide)
        print("VAE-TEST landscape 70 edit lines: \(ls)")
        XCTAssertEqual(ls.count, 2)
        XCTAssertTrue(ls.allSatisfy { $0.count <= 16 && wide.fits($0) }, "\(ls)")
        XCTAssertEqual(SubtitleEditList.problem(String(repeating: "あ", count: 33), layout: wide), "32文字までにしてください（今は33文字）")
    }

    // MARK: - 写真への保存は黙って終わらない(2026-12-24、スクリーンショットの CI で「保存しました」が出なかった件)

    /// 無いできあがりを保存しようとしたら、知らせを出す(前は何も出さずに終わっていた)
    @MainActor
    func testSavingAMissingResultShowsAMessage() async {
        let m = EditorModel()
        let ok = await m.save(UUID())
        XCTAssertFalse(ok)
        XCTAssertEqual(m.resultMessage, VAEError.saveFailed("動画が見つかりません").localizedDescription)
        XCTAssertTrue(m.savingIDs.isEmpty)
    }

    /// 書き出したファイルが消えていたら、写真の許可を求める前に知らせを出し、「保存しています」のままにしない
    @MainActor
    func testSavingWhenTheFileIsGoneShowsAMessage() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-m6-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)   // できあがりがあればよい(すぐ消す)
        let m = EditorModel()
        let id = m.present(out)
        try FileManager.default.removeItem(at: out.videoURL)
        let ok = await m.save(id)
        XCTAssertFalse(ok)
        XCTAssertEqual(m.resultMessage, VAEError.saveFailed("動画のファイルが見つかりません").localizedDescription)
        XCTAssertFalse(m.isSaving(id))
        XCTAssertFalse(m.result(id)?.savedToPhotos ?? true)
        XCTAssertTrue(m.resultMessage?.hasPrefix("写真に保存できませんでした") ?? false)
        m.reset()
    }

    /// 保存の文言(長くかかるときの知らせ)も、数字・英字と日本語の間に半角スペースを入れない
    @MainActor
    func testSlowSaveMessageCopy() {
        XCTAssertFalse(EditorModel.slowSaveMessage.contains(" "))
        XCTAssertTrue(EditorModel.slowSaveMessage.contains("時間がかかっています"))
    }
}
