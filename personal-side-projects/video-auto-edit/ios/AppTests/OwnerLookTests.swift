import SwiftUI
import UIKit
import XCTest
@testable import AIVideoEdit

/// できあがり・シート・このアプリについてを、オーナーの原画の 3 画面と同じ見た目にした(2026-12-30): 色の組み合わせの
/// コントラスト(文字 4.5:1 以上)と、角の光に使う板の所に絵(写真の札・フィルム)が無いこと
final class OwnerLookTests: XCTestCase {
    private func rgba(_ c: Color) -> (Double, Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    /// 半透明の色を下の色に重ねた色
    private func over(_ top: Color, _ bottom: (Double, Double, Double)) -> (Double, Double, Double) {
        let t = rgba(top)
        return (t.0 * t.3 + bottom.0 * (1 - t.3), t.1 * t.3 + bottom.1 * (1 - t.3), t.2 * t.3 + bottom.2 * (1 - t.3))
    }

    private func solid(_ c: Color) -> (Double, Double, Double) {
        let t = rgba(c)
        return (t.0, t.1, t.2)
    }

    /// 文字と面の組み合わせ(地の黒・シートの地・ガラスのカードの上と下)で 4.5:1 以上
    func testOwnerTextContrast() {
        let grounds: [(String, (Double, Double, Double))] = [
            ("地の黒", solid(OwnerArt.ink)), ("シートの地", solid(OwnerArt.sheet)),
            ("カードの上", solid(OwnerArt.cardTop)), ("カードの下", solid(OwnerArt.cardBottom)),
            ("ガラスのボタン", (0.17, 0.17, 0.17)),
        ]
        for (name, bg) in grounds {
            for (fgName, fg) in [("白", solid(OwnerArt.text)), ("補足の白", over(OwnerArt.textSoft, bg)),
                                 ("薄い白", over(OwnerArt.textDim, bg)), ("柿色", solid(OwnerArt.orange))] {
                let c = DesignV4Tests.contrast(fg, bg)
                XCTAssertGreaterThanOrEqual(c, 4.5, "\(fgName) on \(name) が \(String(format: "%.2f", c))")
            }
        }
        // 柿色の薄い面(「直した」「戻す」・アイコンの丸)の上の柿色の文字
        for bg in [solid(OwnerArt.cardTop), solid(OwnerArt.cardBottom), solid(OwnerArt.sheet)] {
            let soft = over(OwnerArt.orangeSoft, bg)
            XCTAssertGreaterThanOrEqual(DesignV4Tests.contrast(solid(OwnerArt.orange), soft), 4.5)
        }
    }

    /// 「コントラストを上げる」の主ボタンの面の上の白い文字は 4.5:1 以上(ふつうの設定は原画の色のまま)
    func testHighContrastPrimaryButton() {
        for c in [OwnerArt.buttonTopHigh, OwnerArt.buttonBottomHigh] {
            XCTAssertGreaterThanOrEqual(DesignV4Tests.contrast((1, 1, 1), solid(c)), 4.5)
        }
    }

    /// 角の光に使う板の所(作る前の確認の板の左上・右下)は、なめらかな光だけ(写真の札・フィルムの細かい模様が無い)。
    /// 隣の画素との差の平均が小さいことで確かめる
    @MainActor
    func testCornerGlowRegionsAreSmooth() throws {
        let img = try XCTUnwrap(UIImage(named: OwnerPlate.prepare.name)?.cgImage)
        let w = img.width, h = img.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        func roughness(_ r: CGRect) -> Double {
            var sum = 0.0, n = 0
            for y in Int(r.minY)..<Int(r.maxY) - 1 {
                for x in Int(r.minX)..<Int(r.maxX) - 1 {
                    let i = (y * w + x) * 4, j = i + 4, k = i + w * 4
                    for c in 0..<3 {
                        sum += abs(Double(data[i + c]) - Double(data[j + c])) + abs(Double(data[i + c]) - Double(data[k + c]))
                    }
                    n += 6
                }
            }
            return sum / Double(max(1, n))
        }
        XCTAssertLessThan(roughness(CGRect(x: 0, y: 0, width: 300, height: 360)), 2.0, "左上")
        XCTAssertLessThan(roughness(CGRect(x: w - 340, y: h - 560, width: 340, height: 560)), 2.0, "右下")
    }
}
