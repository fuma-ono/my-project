import SwiftUI
import UIKit
import XCTest
import VAECore
@testable import AIVideoEdit

/// デザイン v4 の QA の直し(2026-12-25): 道具のタイルの名前・表紙の行のスタイルの名前・SNS の見本の切り抜き・
/// アプリの印 BrandMark(2026-12-29 からアイコンと同じオーナーの原画の画像。tools/make_icon.py が書き出す)
final class DesignV4QATests: XCTestCase {
    /// 「SNS用（縦）も作る」は 1 つの名前(前は名前「SNS用（縦）」+ 値「も作る」で、値の行に「も作る」だけが残った)
    func testMakeSNSTileTitle() {
        XCTAssertEqual(ResultScreen.makeSNSTitle, "SNS用（縦）も作る")
        XCTAssertEqual(ResultScreen.makeSNSValue, "縦の動画を追加")
        XCTAssertFalse(ResultScreen.makeSNSValue.hasPrefix("も"))
    }

    /// 画面の名前は読み上げと同じ文字で、折り返すのは「SNS用（縦）」の後だけ(「も作る」の中に単語結合子)
    func testMakeSNSTileDisplayTitleBreaksAtPhrase() {
        let shown = ResultScreen.makeSNSDisplayTitle
        XCTAssertEqual(shown.replacingOccurrences(of: "\u{2060}", with: ""), ResultScreen.makeSNSTitle)
        XCTAssertTrue(shown.hasSuffix("も\u{2060}作\u{2060}る"))
        XCTAssertFalse(shown.hasPrefix("S\u{2060}"))   // 前半は折り返せる(とても大きな文字でも幅に収まるように)
    }

    /// 表紙の行のスタイルの名前は、作る前の確認のカードと同じ(SNS は「SNS用（縦）」、短い「SNS」は出さない)
    func testMetaLineUsesCardName() {
        XCTAssertEqual(ResultScreen.metaRest(duration: 13.2, style: .vlog), "13秒・Vlog")
        XCTAssertEqual(ResultScreen.metaRest(duration: 8, style: .sns), "8秒・SNS用（縦）")
        XCTAssertEqual(ResultScreen.metaRest(duration: 40, style: .cinema), "40秒・ゆったり")
        XCTAssertFalse(ResultScreen.metaRest(duration: 8, style: .sns).hasSuffix("・SNS"))
    }

    /// SNS の縦の見本: 絵の focusX の位置を枠の真ん中に。絵の端は枠の中に入れない
    func testStylePreviewCrop() {
        // 16:10 の絵を 36×64 の枠に: 広げた幅 102.4、ずらせるのは左右 33.2 まで
        let w = StylePreview.filledWidth(CGSize(width: 480, height: 300), width: 36, height: 64)
        XCTAssertEqual(w, 102.4, accuracy: 0.01)
        XCTAssertEqual(StylePreview.cropOffset(shownWidth: w, width: 36, focusX: 0.5), 0, accuracy: 0.001)
        // 夕暮れの太陽(0.67)を真ん中に: 左へ 17.4
        XCTAssertEqual(StylePreview.cropOffset(shownWidth: w, width: 36, focusX: SampleFrames.sunsetFocusX), -17.408, accuracy: 0.01)
        // 端に近すぎるときは、絵の端までで止める
        XCTAssertEqual(StylePreview.cropOffset(shownWidth: w, width: 36, focusX: 1), -33.2, accuracy: 0.01)
        XCTAssertEqual(StylePreview.cropOffset(shownWidth: w, width: 36, focusX: 0), 33.2, accuracy: 0.01)
        // 枠より細い絵は広げない
        XCTAssertEqual(StylePreview.cropOffset(shownWidth: 36, width: 36, focusX: 0.9), 0, accuracy: 0.001)
    }

    /// 夕暮れのサンプルの太陽の横の位置(SampleVideoMaker の描き方から): 見本のコマ(480×300、2.5 秒)の上の太陽の真ん中
    func testSunsetFocusMatchesSampleDrawing() {
        XCTAssertEqual(Double(SampleFrames.sunsetFocusX), SampleVideoMaker.sunsetSunX(w: 480, h: 300, t: 2.5), accuracy: 0.01)
        // 動画(16:9)の上でも、ほぼ同じ所にある(SNS の縦の切り抜きの真ん中の目安)
        XCTAssertEqual(SampleVideoMaker.sunsetSunX(w: 1920, h: 1080, t: 0), 0.67, accuracy: 0.015)
    }

    /// 角丸: ホーム 28pt で 7、このアプリについて 64pt で 14(仕様の値)
    func testBrandMarkCornerRadius() {
        XCTAssertEqual(BrandMark.cornerRadius(28), 7, accuracy: 0.01)
        XCTAssertEqual(BrandMark.cornerRadius(64), 14, accuracy: 0.05)
    }

    /// BrandMark はアイコンと同じ画像(オーナーの原画の切り出し)をそのまま置く。1024 で描くと、
    /// アイコンの PNG(App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png)と同じ所に同じ色が出る。
    /// 値は AppIcon-1024.png の画素(原画の平らな所: 柿色の帯・生成りのフィルム・板の地・三角の暗い所)
    @MainActor
    func testBrandMarkMatchesAppIcon() throws {
        let asset = try XCTUnwrap(UIImage(named: BrandMark.assetName, in: Bundle.main, compatibleWith: nil), "BrandMark の画像がアセットに無い")
        XCTAssertEqual(asset.size.width, 64, accuracy: 0.01, "BrandMark は 64pt(1x/2x/3x = 64・128・192px)")
        XCTAssertEqual(asset.size.height, 64, accuracy: 0.01)
        let renderer = ImageRenderer(content: BrandMark(size: 1024))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage?.cgImage)
        XCTAssertEqual(image.width, 1024)
        let expected: [(CGPoint, (Int, Int, Int))] = [
            (CGPoint(x: 792, y: 489), (254, 151, 49)),    // 柿色の帯(明るい所)
            (CGPoint(x: 529, y: 795), (178, 69, 29)),     // 柿色の帯(下)
            (CGPoint(x: 441, y: 182), (226, 200, 175)),   // 生成りのフィルム
            (CGPoint(x: 69, y: 510), (39, 34, 33)),       // 板の地(左)
            (CGPoint(x: 515, y: 50), (57, 47, 44)),       // 板の地(上)
            (CGPoint(x: 485, y: 489), (27, 21, 22)),      // 三角の暗い所
        ]
        for (p, c) in expected {
            let got = try XCTUnwrap(pixel(image, p))
            XCTAssertEqual(Double(got.0), Double(c.0), accuracy: 12, "\(p) の赤")
            XCTAssertEqual(Double(got.1), Double(c.1), accuracy: 12, "\(p) の緑")
            XCTAssertEqual(Double(got.2), Double(c.2), accuracy: 12, "\(p) の青")
        }
        // 角はアプリの角丸で切り抜く(透明)
        let corner = try XCTUnwrap(pixelRGBA(image, CGPoint(x: 2, y: 2)))
        XCTAssertLessThan(corner.3, 10, "角が切り抜かれていない")
    }

    /// 1 画素の色と透明度(sRGB 8 bit・乗算済み)
    private func pixelRGBA(_ image: CGImage, _ p: CGPoint) -> (Int, Int, Int, Int)? {
        var data = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: -p.x, y: -(CGFloat(image.height) - 1 - p.y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(data[0]), Int(data[1]), Int(data[2]), Int(data[3]))
    }

    /// 1 画素の色(sRGB 8 bit)
    private func pixel(_ image: CGImage, _ p: CGPoint) -> (Int, Int, Int)? {
        var data = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 画像の (p.x, p.y)(左上が原点)が 1×1 の描き先に来るように置く(CGContext は左下が原点)
        ctx.draw(image, in: CGRect(x: -p.x, y: -(CGFloat(image.height) - 1 - p.y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }
}

// MARK: - iPad の縦のできあがり(2026-12-26: 動画 900・欄 640 で 13 インチの下の 3 割が空いた)
// 2026-12-31: できあがりはオーナーの原画の並べ方になり、iPad はほかの原画の画面と同じ真ん中の 560pt の欄(動画は欄の幅)。
// 道具のタイル(ToolGrid)はできあがりでは使わなくなったが、部品の大きさの決まりはそのまま確かめる

extension DesignV4QATests {
    /// iPad の縦: 欄は中身が画面に入る幅(13 インチで 663pt。前の 560 のままでは下の 3 割が空いた)、
    /// 動画のカードは欄の幅の 801.4 / 850(625pt)。道具のタイルの大きさの決まり
    func testIPadPortraitResultUsesTheWidth() {
        let col = ResultScreen.columnWidth(CGSize(width: 1032, height: 1376))
        XCTAssertEqual(col, 662.6, accuracy: 0.5, "13 インチの縦の欄")
        XCTAssertEqual(ResultScreen.videoCardSize(aspect: 16.0 / 9, k: col / 850).width, 624.8, accuracy: 0.5)
        XCTAssertEqual(ToolGrid.largeTileHeight(width: 968), 198)       // 13 インチ: タイル 233×198
        XCTAssertEqual(ToolGrid.largeTileHeight(width: 770), 156)       // 11 インチ: タイル 183×156
        XCTAssertEqual(ToolGrid.largeTileHeight(width: 400), 120, "狭いときは 120 より低くしない")
        XCTAssertEqual(ToolGrid.largeTileHeight(width: 2000), 210, "広いときは 210 まで")
        XCTAssertEqual(ToolGrid.rows([1, 2, 3, 4], columns: 4).count, 1, "4 つの道具は 1 行")
    }
}
