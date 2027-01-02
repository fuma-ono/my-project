import CoreImage
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// 字幕・タイトルの見た目を画素で確かめる: 明るい場面でも暗い場面でも読める(白い文字の周りを、途切れない暗い縁取りが囲む)、
/// 縁取りの角がとがって飛び出さない、縁取りの外にやわらかい影がある
final class TextStyleTests: XCTestCase {
    /// 画素(乗算済みの RGBA)。y は上から
    struct Pixels {
        var bytes: [UInt8]
        var w: Int
        var h: Int

        init(_ cg: CGImage) throws {
            let p = try XCTUnwrap(MediaIO.rgba(cg))
            bytes = p.bytes
            w = p.width
            h = p.height
        }

        func alpha(_ i: Int) -> Double { Double(bytes[i * 4 + 3]) / 255 }

        /// 乗算を戻した色(0〜1)
        func color(_ i: Int) -> (Double, Double, Double) {
            let a = max(alpha(i), 1e-6)
            return (min(1, Double(bytes[i * 4]) / 255 / a), min(1, Double(bytes[i * 4 + 1]) / 255 / a),
                    min(1, Double(bytes[i * 4 + 2]) / 255 / a))
        }

        /// 白い文字の部分(不透明で明るい)
        func isFill(_ i: Int) -> Bool {
            let (r, g, b) = color(i)
            return alpha(i) > 0.9 && min(r, g, b) > 0.85
        }

        /// 暗い縁取り(不透明で暗い)
        func isDark(_ i: Int) -> Bool {
            let (r, g, b) = color(i)
            return alpha(i) > 0.85 && max(r, g, b) < 0.25
        }

        /// 白い文字からの距離(8 方向、画素)。文字の中は 0、遠い所は Int.max
        func distanceFromFill() -> [Int] {
            var d = [Int](repeating: Int.max, count: w * h)
            var queue: [Int] = []
            for i in 0..<(w * h) where isFill(i) {
                d[i] = 0
                queue.append(i)
            }
            var head = 0
            while head < queue.count {
                let i = queue[head]
                head += 1
                let x = i % w, y = i / w
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                        let j = ny * w + nx
                        if d[j] == Int.max {
                            d[j] = d[i] + 1
                            queue.append(j)
                        }
                    }
                }
            }
            return d
        }
    }

    /// sRGB の値(0〜1)→ 相対輝度
    static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    /// 背景の上に重ねた色(合成と同じ「上に重ねる」: 乗算済みの文字 + 背景 × (1 − 不透明度))
    static func over(_ p: Pixels, _ i: Int, background: (Int, Int) -> (Double, Double, Double)) -> (Double, Double, Double) {
        let a = p.alpha(i)
        let bg = background(i % p.w, i / p.w)
        return (Double(p.bytes[i * 4]) / 255 + bg.0 * (1 - a), Double(p.bytes[i * 4 + 1]) / 255 + bg.1 * (1 - a),
                Double(p.bytes[i * 4 + 2]) / 255 + bg.2 * (1 - a))
    }

    static let backgrounds: [(String, @Sendable (Int, Int) -> (Double, Double, Double))] = [
        ("白", { _, _ in (1, 1, 1) }),
        ("黒", { _, _ in (0, 0, 0) }),
        ("黄色", { _, _ in (1, 0.88, 0) }),
        ("明るい空", { _, _ in (0.67, 0.82, 1) }),
        ("灰色", { _, _ in (0.5, 0.5, 0.5) }),
        ("白黒の細かい模様", { x, y in ((x / 2 + y / 2) % 2 == 0) ? (1, 1, 1) : (0, 0, 0) }),
    ]

    struct Report {
        var fill = 0
        var maxDarkDistance = 0
        var ringDarkRatio = 0.0
        var contrast: [String: Double] = [:]
        var haloLuminanceOnWhite = 1.0
    }

    /// 縁取りの太さ outline、影の大きさ halo の文字の画像を調べる
    func check(_ cg: CGImage, outline: Double, halo: Double, label: String) throws -> Report {
        let p = try Pixels(cg)
        let d = p.distanceFromFill()
        var r = Report()
        let o = Int(outline.rounded())
        var ring = 0, ringDark = 0
        var ringIdx: [Int] = [], fillIdx: [Int] = [], haloIdx: [Int] = []
        for i in 0..<(p.w * p.h) {
            if d[i] == 0 {
                r.fill += 1
                fillIdx.append(i)
            }
            if p.isDark(i), d[i] != Int.max { r.maxDarkDistance = max(r.maxDarkDistance, d[i]) }
            // 文字の端の 1 画素はなめらかにする部分なので、2 画素目から縁取りの太さまでを「縁取りの帯」とする
            if d[i] >= 2 && d[i] <= max(2, o - 1) {
                ring += 1
                if p.isDark(i) { ringDark += 1 }
            }
            if d[i] >= 2 && d[i] <= o { ringIdx.append(i) }
            if d[i] > o + 1 && d[i] <= o + Int(halo) { haloIdx.append(i) }
        }
        r.ringDarkRatio = ring > 0 ? Double(ringDark) / Double(ring) : 0
        for (name, bg) in Self.backgrounds {
            let lf = fillIdx.map { Self.luminance(Self.over(p, $0, background: bg)) }.reduce(0, +) / Double(max(1, fillIdx.count))
            let lr = ringIdx.map { Self.luminance(Self.over(p, $0, background: bg)) }.reduce(0, +) / Double(max(1, ringIdx.count))
            r.contrast[name] = (max(lf, lr) + 0.05) / (min(lf, lr) + 0.05)
        }
        r.haloLuminanceOnWhite = haloIdx.map { Self.luminance(Self.over(p, $0, background: Self.backgrounds[0].1)) }
            .reduce(0, +) / Double(max(1, haloIdx.count))
        let contrastText = r.contrast.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.1f", $0.value))" }
            .joined(separator: "、")
        print("VAE-TEST text style \(label): \(p.w)x\(p.h), outline \(outline), halo \(halo), fill \(r.fill) px, " +
              "dark ring \(String(format: "%.3f", r.ringDarkRatio)), max dark distance \(r.maxDarkDistance), " +
              "halo luminance on white \(String(format: "%.2f", r.haloLuminanceOnWhite)), contrast \(contrastText)")
        return r
    }

    func assertReadable(_ r: Report, outline: Double, label: String) {
        XCTAssertGreaterThan(r.fill, 500, "\(label): 白い文字が少なすぎる")
        XCTAssertGreaterThanOrEqual(r.ringDarkRatio, 0.97, "\(label): 縁取りが途切れている")
        XCTAssertLessThanOrEqual(r.maxDarkDistance, Int(outline.rounded()) + 3, "\(label): 縁取りの角がとがって飛び出している")
        for (name, c) in r.contrast {
            XCTAssertGreaterThanOrEqual(c, 7, "\(label): \(name)の背景で、文字と縁取りのコントラストが足りない(\(c))")
        }
        XCTAssertLessThan(r.haloLuminanceOnWhite, 0.85, "\(label): 縁取りの外にやわらかい影が無い")
    }

    /// 字幕(フル HD の大きさ・縦の SNS の大きさ)。とがった角のある字(A・V・W・ツ・メ)を入れる
    func testSubtitleIsReadableOnBrightAndDarkScenes() throws {
        for fs in [75.0, 70.0, 54.0, 46.0, 36.0] {
            let outline = TextRenderer.subtitleOutline(fs)
            let halo = TextRenderer.halo(outline)
            let cg = try XCTUnwrap(TextRenderer.image(lines: ["AVWツメ字幕の見え方", "明るい空と夜景"], font: TextRenderer.subtitleFont(fs),
                                                      outline: outline, shadow: halo))
            let r = try check(cg, outline: outline, halo: halo, label: "subtitle \(Int(fs))")
            assertReadable(r, outline: outline, label: "字幕 \(Int(fs))")
        }
    }

    /// 冒頭のタイトル(Vlog = 太字の日付と曜日、シネマ = 細い字・字間あり)
    func testTitlesAreReadableOnBrightAndDarkScenes() throws {
        let ctx = CIContext()
        for style in ["vlog", "cinema"] {
            let title = TitlePlanner.Title(style: style, main: style == "vlog" ? "2026.11.01" : "2026 . 11 . 01",
                                           sub: style == "vlog" ? "SUN" : "")
            let o = try XCTUnwrap(TextRenderer.titleOverlay(title, width: 1920, height: 1080, total: 30))
            let cg = try XCTUnwrap(ctx.createCGImage(o.image, from: o.image.extent))
            let look = try XCTUnwrap(TitlePlanner.looks[style])
            let fs = max(24, (1080 * look.size).rounded(.down))
            let outline = max(1, (fs * look.outline).rounded())
            let r = try check(cg, outline: outline, halo: TextRenderer.halo(outline), label: "title \(style)")
            assertReadable(r, outline: outline, label: "タイトル \(style)")
        }
    }

    /// 縁取りを作る距離の計算(厳密なユークリッド距離の 2 乗)を、総当たりと比べる(乱数は固定)
    func testSquaredDistancesMatchBruteForce() {
        var state: UInt64 = 12_345
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        let densities = [0.0, 0.02, 0.1, 0.5]
        for trial in 0..<60 {
            let w = 1 + Int(next() * 30), h = 1 + Int(next() * 30)
            let p = densities[trial % densities.count]
            var seeds = [Bool](repeating: false, count: w * h)
            for i in 0..<(w * h) { seeds[i] = next() < p }
            let g = TextRenderer.squaredDistances(from: seeds, width: w, height: h)
            XCTAssertEqual(g.count, w * h)
            var points: [(Int, Int)] = []
            for i in 0..<(w * h) where seeds[i] { points.append((i % w, i / w)) }
            var mismatches = 0
            for i in 0..<(w * h) {
                let x = i % w, y = i / w
                if points.isEmpty {
                    if g[i] < 1e18 { mismatches += 1 }
                    continue
                }
                var best = Double.infinity
                for (px, py) in points { best = min(best, Double((px - x) * (px - x) + (py - y) * (py - y))) }
                if abs(g[i] - best) > 1e-6 { mismatches += 1 }
            }
            XCTAssertEqual(mismatches, 0, "試行 \(trial)(\(w)x\(h)、種の割合 \(p))で総当たりと違う画素がある")
        }
    }

    /// 字幕の文字の下の位置は前と同じ(下から高さの 8%)。影の余白が増えても、文字は上にずれない
    func testSubtitleBaselineStaysAtEightPercent() throws {
        let ev = SubtitleEvent(s: 0, e: 1, lines: ["字幕"])
        let fs = 54.0
        let o = try XCTUnwrap(TextRenderer.subtitleOverlays([ev], width: 1920, height: 1080, fontSize: fs).first)
        let ctx = CIContext()
        let cg = try XCTUnwrap(ctx.createCGImage(o.image, from: o.image.extent))
        let p = try Pixels(cg)
        // 白い文字の一番下の行(画像の上から)→ 画面の下からの高さ
        var lowest = -1
        for i in 0..<(p.w * p.h) where p.isFill(i) { lowest = max(lowest, i / p.w) }
        XCTAssertGreaterThanOrEqual(lowest, 0)
        let bottomFromScreen = Double(o.image.extent.minY) + Double(p.h - 1 - lowest)
        print("VAE-TEST subtitle baseline: text bottom \(bottomFromScreen) px from the bottom (8% = \(1080 * 0.08))")
        XCTAssertEqual(bottomFromScreen, 1080 * 0.08, accuracy: 18)
    }
}
