import AVFoundation
import QuartzCore
import SwiftUI
import UIKit
import XCTest
import VAECore
@testable import AIVideoEdit

/// オーナーの原画のホーム・作る前の確認・処理中(2026-12-29): 原画から切り出した絵があること、自分の動画のコマを札に重ねる射影、
/// 画面の文の形、詳細設定の BGM・画質(本当に書き出しに効く)
final class OwnerScreensTests: XCTestCase {
    /// 原画から切り出した背景の板とサンプルの絵がアプリに入っている(大きさは原画のまま)
    @MainActor
    func testOwnerArtAssetsExist() throws {
        for (name, w, h) in [("OwnerHomePlate", 852, 1847), ("OwnerPreparePlate", 852, 1846), ("OwnerWorkingPlate", 852, 1846),
                             ("OwnerSampleThumb", 145, 113), ("OwnerStyleVlog", 208, 129), ("OwnerStyleSNS", 134, 129),
                             ("OwnerStyleYuttari", 206, 131)] {
            let img = try XCTUnwrap(UIImage(named: name), "\(name) が無い")
            XCTAssertEqual(img.size.width * img.scale, CGFloat(w), "\(name) の幅")
            XCTAssertEqual(img.size.height * img.scale, CGFloat(h), "\(name) の高さ")
        }
    }

    /// 札の射影: 四角の 4 つの角が、板の上の札の 4 つの角にちょうど写る(前の札は少し遠近のある形)
    func testQuadProjectionMapsCorners() throws {
        let q = [CGPoint(x: 200, y: 534.5), CGPoint(x: 616.7, y: 476.3), CGPoint(x: 659.1, y: 728.9), CGPoint(x: 233.3, y: 777.3)]
        let w: CGFloat = 420, h: CGFloat = 245
        let t = try XCTUnwrap(CardQuad.projection(width: w, height: h, to: q))
        let mapped = [CardQuad.apply(t, 0, 0), CardQuad.apply(t, w, 0), CardQuad.apply(t, w, h), CardQuad.apply(t, 0, h)]
        for (a, b) in zip(mapped, q) {
            XCTAssertEqual(a.x, b.x, accuracy: 0.01)
            XCTAssertEqual(a.y, b.y, accuracy: 0.01)
        }
        // 真ん中は四角の中(遠近で少しずれるが、4 つの角の平均の近く)
        let c = CardQuad.apply(t, w / 2, h / 2)
        XCTAssertEqual(c.x, q.map(\.x).reduce(0, +) / 4, accuracy: 6)
        XCTAssertEqual(c.y, q.map(\.y).reduce(0, +) / 4, accuracy: 6)
        // 3 点が一直線の形には写せない
        XCTAssertNil(CardQuad.projection(width: w, height: h, to: [.zero, CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 2), CGPoint(x: 3, y: 3)]))
    }

    /// 処理中の段階の文: 原画どおり番号だけ「 (1/3)」に。ほかの全角かっこ(SNS用（縦）)は変えない。番号の読み取りは前と同じ
    func testWorkingStatusDisplay() {
        XCTAssertEqual(WorkingView.displayStatus("動画を見ています（1/3）"), "動画を見ています (1/3)")
        XCTAssertEqual(WorkingView.displayStatus("動画を見ています（12/30）"), "動画を見ています (12/30)")
        XCTAssertEqual(WorkingView.displayStatus("いい場面を選んでいます"), "いい場面を選んでいます")
        XCTAssertEqual(WorkingView.displayStatus("SNS用（縦）を作っています"), "SNS用（縦）を作っています")
        XCTAssertEqual(WorkingView.currentIndex(status: "動画を見ています（2/3）"), 2)
    }

    /// 「選択した動画」のカードの 2 行(原画「12月27日・3本を1本に」「約 0:21 の動画」)
    func testSelectedCardLines() {
        XCTAssertEqual(PrepareView.cardTitle(days: "12月27日", count: 3), "12月27日・3本を1本に")
        XCTAssertEqual(PrepareView.cardTitle(days: nil, count: 2), "2本を1本に")
        XCTAssertEqual(PrepareView.cardTitle(days: "12月20日〜23日", count: 5), "12月20日〜23日・5本を1本に")
        XCTAssertEqual(PrepareView.lengthLine(total: 21), "約 0:21 の動画")
        XCTAssertEqual(PrepareView.lengthLine(total: 125.4), "約 2:05 の動画")
        XCTAssertNil(PrepareView.lengthLine(total: 0.4))
        XCTAssertEqual(HomeHero.bandText(Date(timeIntervalSince1970: 1_798_070_400)).hasSuffix("・3本を1本に"), true)
    }

    /// スタイルのカード: 説明は原画どおり 2 行、写真の所はカードの中(SNS は細い縦)
    func testStyleCardLayout() {
        for s in EditStyle.all {
            let lines = PrepareView.cardLines(s.id)
            XCTAssertEqual(lines.replacingOccurrences(of: "\n", with: ""), s.summary, "説明は前の文と同じ")
            XCTAssertEqual(lines.split(separator: "\n").count, 2)
            let r = PrepareView.photoRect(s.id)
            XCTAssertLessThanOrEqual(r.maxX, 248 - 15, "写真はカードの中")
        }
        XCTAssertLessThan(PrepareView.photoRect(EditStyle.sns.id).width, PrepareView.photoRect(EditStyle.vlog.id).width * 0.7)
    }

    /// 詳細設定: 閉じた行は原画の「字幕・BGM・画質」(中にある設定の名前)。読み上げの値は今の設定
    func testDetailsRow() {
        XCTAssertEqual(PrepareView.detailsCategories, "字幕・BGM・画質")
        XCTAssertEqual(PrepareView.detailsSpoken(subtitles: true, title: true, styleID: "vlog", bgm: true, quality: .standard),
                       "字幕あり、撮影日あり、BGM おまかせ、画質 標準（1080p）")
        XCTAssertEqual(PrepareView.detailsSpoken(subtitles: false, title: true, styleID: "sns", bgm: false, quality: .light),
                       "字幕なし、BGM なし、画質 軽め（720p）")
    }

    /// 画質: 標準は短辺 1080 のまま、軽めは 720。元が小さいとき(テスト・画面の確認用の 540)はそれより大きくしない
    func testQualityShortSide() {
        XCTAssertEqual(RenderQuality.standard.shortSide, 1080)
        XCTAssertEqual(RenderQuality.light.shortSide, 720)
        XCTAssertEqual(EditorModel.shortSide(base: 1080, quality: .standard), 1080)
        XCTAssertEqual(EditorModel.shortSide(base: 1080, quality: .light), 720)
        XCTAssertEqual(EditorModel.shortSide(base: 540, quality: .light), 540)
        XCTAssertEqual(EditorModel.shortSide(base: 180, quality: .standard), 180)
    }

    /// 作る前の確認の設定の既定: BGM おまかせ・画質 標準(前と同じ動画ができる)
    @MainActor
    func testSettingsDefaults() {
        let m = EditorModel()
        XCTAssertTrue(m.bgmOn)
        XCTAssertEqual(m.quality, .standard)
        XCTAssertTrue(EditPipeline.Options().music)
    }

    /// BGM「なし」で作ると、書き出しの設定も音楽なしになる(できあがりの「音楽」は「なし」から始まる)
    func testBGMOffReachesRender() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("owner-bgm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.mov"), b = dir.appendingPathComponent("b.mov")
        try await SyntheticVideo.write(to: a, width: 320, height: 180, seconds: 4, pattern: .scene(seed: 1))
        try await SyntheticVideo.write(to: b, width: 320, height: 180, seconds: 4, pattern: .scene(seed: 2))
        let pipeline = EditPipeline()
        pipeline.shortSide = 180
        pipeline.options.music = false
        pipeline.options.subtitles = false
        let out = try await pipeline.run(inputs: [EditPipeline.Input(url: a, name: "a", fallbackCreated: 0),
                                                  EditPipeline.Input(url: b, name: "b", fallbackCreated: 1)],
                                         style: .vlog, workDir: dir.appendingPathComponent("job"))
        XCTAssertFalse(out.context.music, "BGM なしが書き出しに届いていない")
        XCTAssertEqual(min(out.render.width, out.render.height), 180)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.videoURL.path))
    }
}
