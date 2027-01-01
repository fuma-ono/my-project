import SwiftUI
import UIKit
import XCTest
import VAECore
@testable import AIVideoEdit

/// デザイン v4(2026-12-25、vae-eval/design-v4/DESIGN_SPEC.md): 色の名前・文字のコントラスト・スタイルのカードの名前・
/// 細かい設定の要約・処理中の番号・保存と共有の 2:1 の並べ方・道具のタイルの行・ホームの帯の文
final class DesignV4Tests: XCTestCase {
    static let colorNames = ["AccentColor", "OnAccent", "AppBackground", "LaunchBackground", "Surface", "NeutralFill", "Hairline",
                             "TextPrimary", "TextSecondary", "TextTertiary", "AccentSoft", "AccentSoftText", "WarnFill", "WarnIcon",
                             "StageBackground", "DestructiveText"]

    @MainActor
    private func traits(_ style: UIUserInterfaceStyle, high: Bool = false) -> UITraitCollection {
        UITraitCollection { t in
            t.userInterfaceStyle = style
            t.accessibilityContrast = high ? .high : .normal
        }
    }

    @MainActor
    private func rgb(_ name: String, _ style: UIUserInterfaceStyle, high: Bool = false,
                     file: StaticString = #filePath, line: UInt = #line) -> (Double, Double, Double) {
        guard let c = UIColor(named: name, in: Bundle.main, compatibleWith: nil) else {
            XCTFail("色 \(name) が無い", file: file, line: line)
            return (0, 0, 0)
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.resolvedColor(with: traits(style, high: high)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    private func rgb(hex: UInt32) -> (Double, Double, Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    /// WCAG の相対輝度とコントラスト比
    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func lum(_ c: (Double, Double, Double)) -> Double { 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2) }
        let (l1, l2) = (lum(a), lum(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    @MainActor
    func testPaletteColorsExistAndMatchSpec() {
        for n in Self.colorNames {
            XCTAssertNotNil(UIColor(named: n, in: Bundle.main, compatibleWith: nil), "色 \(n) が無い")
        }
        // 仕様 3.1 の値(柿色・生成り・舞台)
        func close(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Bool {
            abs(a.0 - b.0) < 0.004 && abs(a.1 - b.1) < 0.004 && abs(a.2 - b.2) < 0.004
        }
        XCTAssertTrue(close(rgb("AccentColor", .light), rgb(hex: 0xC8402A)))
        XCTAssertTrue(close(rgb("AccentColor", .dark), rgb(hex: 0xFF8A66)))
        XCTAssertTrue(close(rgb("AppBackground", .light), rgb(hex: 0xFAF7F2)))
        XCTAssertTrue(close(rgb("AppBackground", .dark), rgb(hex: 0x121110)))
        XCTAssertTrue(close(rgb("StageBackground", .light), rgb(hex: 0x0B0B0C)), "舞台はライトでも暗い")
        XCTAssertTrue(close(rgb("StageBackground", .dark), rgb(hex: 0x0B0B0C)))
        XCTAssertTrue(close(rgb("LaunchBackground", .light), rgb("AppBackground", .light)), "起動の画面はホームの地と同じ色")
    }

    /// 文字は 4.5:1 以上(仕様 3.2)。主ボタン・文字のボタン・補足の文字・薄い柿色の上の文字・舞台の上の文字・消すの文字
    @MainActor
    func testTextContrastIsAtLeast4_5() {
        let pairs: [(String, String, UIUserInterfaceStyle)] = [
            ("OnAccent", "AccentColor", .light), ("OnAccent", "AccentColor", .dark),
            ("AccentColor", "AppBackground", .light), ("AccentColor", "Surface", .light), ("AccentColor", "Surface", .dark),
            ("AccentColor", "StageBackground", .dark),
            ("TextPrimary", "AppBackground", .light), ("TextPrimary", "AppBackground", .dark),
            ("TextPrimary", "NeutralFill", .light), ("TextPrimary", "NeutralFill", .dark),
            ("TextSecondary", "AppBackground", .light), ("TextSecondary", "Surface", .light), ("TextSecondary", "NeutralFill", .light),
            ("TextSecondary", "AppBackground", .dark), ("TextSecondary", "Surface", .dark), ("TextSecondary", "NeutralFill", .dark),
            ("TextSecondary", "StageBackground", .dark), ("TextSecondary", "WarnFill", .light), ("TextSecondary", "WarnFill", .dark),
            ("AccentSoftText", "AccentSoft", .light), ("AccentSoftText", "AccentSoft", .dark),
            ("DestructiveText", "AppBackground", .light), ("DestructiveText", "Surface", .light),
            ("DestructiveText", "AppBackground", .dark), ("DestructiveText", "Surface", .dark),
        ]
        for (fg, bg, style) in pairs {
            let c = Self.contrast(rgb(fg, style), rgb(bg, style))
            XCTAssertGreaterThanOrEqual(c, 4.5, "\(fg) on \(bg)(\(style == .dark ? "ダーク" : "ライト"))が \(String(format: "%.2f", c))")
        }
        // 白い文字・白い棒は柿色の主ボタンの上で読める(ライト)
        XCTAssertGreaterThanOrEqual(Self.contrast((1, 1, 1), rgb("AccentColor", .light)), 4.5)
    }

    /// 「コントラストを上げる」では、補足の文字を本文と同じ色にする(仕様 3.2)
    @MainActor
    func testIncreasedContrastMakesSecondaryTextPrimary() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let s = rgb("TextSecondary", style, high: true)
            let p = rgb("TextPrimary", style)
            XCTAssertEqual(s.0, p.0, accuracy: 0.004)
            XCTAssertEqual(s.1, p.1, accuracy: 0.004)
            XCTAssertEqual(s.2, p.2, accuracy: 0.004)
        }
    }

    /// スタイルのカードは「SNS用（縦）」(できあがりの表紙の行・共有の題名も同じ名前。2026-12-25 から)。短い displayName は「SNS」のまま
    func testStyleNames() {
        XCTAssertEqual(EditStyle.sns.cardName, "SNS用（縦）")
        XCTAssertEqual(EditStyle.vlog.cardName, "Vlog")
        XCTAssertEqual(EditStyle.cinema.cardName, "ゆったり")
        XCTAssertEqual(EditStyle.sns.displayName, "SNS")
        XCTAssertFalse(EditStyle.all.map(\.cardName).contains("シネマ"))
    }

    /// L12(2027-01-01): 作る前の確認の欄の幅。iPhone の縦は画面の幅のまま。iPad の横では原画の高さ(1851 画素)が画面に入る幅まで縮める
    /// (前は 560pt のままで、スタイルのカードの下半分が「1本にまとめる」の後ろに隠れた)。375pt より狭くしない。とても大きな文字では縮めない
    func testPrepareColumnFitsTheScreenHeight() {
        // iPhone の縦(6.9 インチ・SE)は画面の幅
        XCTAssertEqual(PrepareView.columnWidth(CGSize(width: 440, height: 956), largeText: false), 440)
        XCTAssertEqual(PrepareView.columnWidth(CGSize(width: 375, height: 667), largeText: false), 375)
        // iPad 13 インチの縦は前と同じ 560
        XCTAssertEqual(PrepareView.columnWidth(CGSize(width: 1032, height: 1376), largeText: false), 560)
        // iPad 13 インチ・11 インチの横: 原画の全体が画面の高さに入る
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 1194, height: 834)] {
            let col = PrepareView.columnWidth(size, largeText: false)
            XCTAssertLessThan(col, 560, "\(size)")
            XCTAssertLessThanOrEqual(col * PrepareLayout.screenHeight / OwnerArt.mockWidth, size.height, "\(size)")
            XCTAssertGreaterThan(col * PrepareLayout.screenHeight / OwnerArt.mockWidth, size.height - 2, "\(size)")
        }
        // 低すぎる画面(iPhone の横)は 375 まで(その先はスクロール)。とても大きな文字では縮めない
        XCTAssertEqual(PrepareView.columnWidth(CGSize(width: 956, height: 440), largeText: false), 375)
        XCTAssertEqual(PrepareView.columnWidth(CGSize(width: 1376, height: 1032), largeText: true), 560)
    }

    /// 細かい設定の要約(SNS のときは撮影日を入れない。どちらも切なら「なし」)
    func testDetailsSummary() {
        XCTAssertEqual(PrepareView.detailsSummary(subtitles: true, title: true, styleID: "vlog"), "字幕・撮影日")
        XCTAssertEqual(PrepareView.detailsSummary(subtitles: true, title: true, styleID: "sns"), "字幕")
        XCTAssertEqual(PrepareView.detailsSummary(subtitles: false, title: true, styleID: "cinema"), "撮影日")
        XCTAssertEqual(PrepareView.detailsSummary(subtitles: false, title: false, styleID: "vlog"), "なし")
        XCTAssertEqual(PrepareView.detailsSummary(subtitles: false, title: true, styleID: "sns"), "なし")
    }

    /// 処理中のコマの重なりで前に出す動画の番号(状態の文の「（1/3）」)
    func testWorkingIndexFromStatus() {
        XCTAssertEqual(WorkingView.currentIndex(status: "動画を見ています（1/3）"), 1)
        XCTAssertEqual(WorkingView.currentIndex(status: "動画を見ています（12/30）"), 12)
        XCTAssertNil(WorkingView.currentIndex(status: "いい場面を選んでいます"))
        XCTAssertNil(WorkingView.currentIndex(status: ""))
    }

    /// 道具のタイルの行(2 列。奇数なら最後の行は 1 つ = 2 列分の幅)
    func testToolGridRows() {
        XCTAssertEqual(ToolGrid.rows([1, 2, 3, 4], columns: 2), [[1, 2], [3, 4]])
        XCTAssertEqual(ToolGrid.rows([1, 2, 3], columns: 2), [[1, 2], [3]])
        XCTAssertEqual(ToolGrid.rows([1, 2, 3], columns: 4), [[1, 2, 3]])
        XCTAssertEqual(ToolGrid.rows([1, 2], columns: 1), [[1], [2]])
        XCTAssertEqual(ToolGrid.rows([Int](), columns: 2), [])
    }

    /// ホームの帯の文(今日の日付)。数字と日本語の間に空白を入れない
    func testHomeBandText() {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 24; c.hour = 12
        let date = Calendar.current.date(from: c)!
        XCTAssertEqual(HomeHero.bandText(date), "12月24日・3本を1本に")
    }

    /// ホーム・見本に使うサンプルのコマは、アプリが描く(素材を使わない)
    @MainActor
    func testSampleFramesAreDrawn() {
        for img in [SampleFrames.sunset, SampleFrames.park, SampleFrames.night] {
            XCTAssertEqual(img.size, CGSize(width: 480, height: 300))
            XCTAssertNotNil(img.cgImage)
        }
    }

    /// 保存と共有の幅の比 2:1: 子がそれぞれの幅に入れば横に 1 行、入らなければ縦に積む
    @MainActor
    private func weightedSize(width: CGFloat, first: CGFloat, second: CGFloat) -> CGSize {
        let view = SideBySideOrStacked(weights: [2, 1]) {
            Color.red.frame(idealWidth: first, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
            Color.blue.frame(idealWidth: second, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
        }
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    @MainActor
    func testWeightedSideBySide() {
        // 幅 400: 横の幅は (400 − 12) × 2/3 = 258.7 と 129.3
        XCTAssertEqual(weightedSize(width: 400, first: 220, second: 110).height, 40, accuracy: 0.5)
        XCTAssertEqual(weightedSize(width: 400, first: 220, second: 140).height, 90, accuracy: 0.5)   // 2 つ目が入らない → 縦
        XCTAssertEqual(weightedSize(width: 400, first: 270, second: 100).height, 90, accuracy: 0.5)   // 1 つ目が入らない → 縦
        let layout = SideBySideOrStacked(weights: [2, 1])
        let s = layout.shares(400, count: 2)
        XCTAssertEqual(s[0], 388 * 2 / 3, accuracy: 0.01)
        XCTAssertEqual(s[1], 388 / 3, accuracy: 0.01)
        // 比を渡さない(前と同じ)なら同じ幅
        XCTAssertEqual(SideBySideOrStacked().shares(400, count: 2), [194, 194])
    }
}
