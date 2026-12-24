import XCTest
@testable import VAECore

/// Q-36(2026-12-24): カットの明るさの段差(matchGammas)を、元の画面全体ではなく、書き出しで見える範囲の明るさで測る。
/// 値は Python の `tests/test_q36_shown_brightness.py` と同じ
final class ShownBrightnessTests: XCTestCase {
    func grid(_ fn: (Int, Int) -> Double) -> [Double] {
        (0..<8).flatMap { r in (0..<8).map { c in fn(r, c) } }
    }

    func frame(_ grid: [Double], _ bright: Double, t: Double = 0) -> FrameStats {
        FrameStats(t: t, sharp: 300, bright: bright, motion: 5, brightGrid: grid)
    }

    func shown(_ f: FrameStats, _ sw: Int, _ sh: Int, _ w: Int, _ h: Int, _ cx: Double?) -> Double {
        RenderPlanner.shownBrightness(f, sourceWidth: sw, sourceHeight: sh, canvasWidth: w, canvasHeight: h, cropX: cx)
    }

    func testBrightGridIs8x8RowMajor() {
        var px = [UInt8](repeating: 0, count: 640 * 360)
        for y in 0..<360 {
            for x in 0..<640 {
                if x >= 320 { px[y * 640 + x] = 200 }              // 右半分が明るい
                if y >= 270 { px[y * 640 + x] = 255 }              // 下の 1/4 が白
            }
        }
        let img = GrayImage(width: 640, height: 360, pixels: px)
        let g = ImageMetrics.brightGrid(img)
        XCTAssertEqual(g.count, 64)
        XCTAssertEqual(g[0], 0)
        XCTAssertEqual(g[7], 200)
        XCTAssertEqual(g[63], 255)
        XCTAssertEqual(g[6 * 8], 255)
        XCTAssertEqual(g.reduce(0, +) / 64, ImageMetrics.mean(img), accuracy: 0.1)   // 等分なので、ます目の平均の平均 = 全体の平均
        // 割り切れない大きさ(幅 9・高さ 10): 境目は k × 長さ / 8(整数の割り算)
        let odd = ImageMetrics.brightGrid(GrayImage(width: 9, height: 10, pixels: (0..<90).map { UInt8($0) }))
        XCTAssertEqual(odd.count, 64)
        XCTAssertEqual(odd[0], 0)
        XCTAssertEqual(odd[7], 7.5)
        XCTAssertEqual(odd[63], 84.0)
        // 8 画素より小さい画像は全体の明るさ
        XCTAssertEqual(ImageMetrics.brightGrid(GrayImage(width: 6, height: 4, pixels: [UInt8](repeating: 50, count: 24))),
                       [Double](repeating: 50, count: 64))
    }

    func testCropWindowMeasuresOnlyTheShownPart() {
        let f = frame(grid { _, c in c < 4 ? 20 : 200 }, 110)        // 左が暗く右が明るい横の画(全体の平均 110)
        XCTAssertEqual(shown(f, 1920, 1080, 1080, 1920, 0.0), 20, accuracy: 1e-9)     // 左端を切り抜く(窓は元の幅の 0.316)
        XCTAssertEqual(shown(f, 1920, 1080, 1080, 1920, 1.0), 200, accuracy: 1e-9)    // 右端
        XCTAssertEqual(shown(f, 1920, 1080, 1080, 1920, 0.5), 110, accuracy: 1e-9)    // 中央は明暗が半分ずつ
    }

    func testBandShotMixesTheBandAndTheVisibleDarkenedBackground() {
        let u = frame([Double](repeating: 100, count: 64), 100)
        // 540p の横の画を縦の画面に縮めて置く: 帯は画面の 0.316、残りは中央を拡大した余白(−0.08 × 255 = −20.4)
        XCTAssertEqual(shown(u, 960, 540, 1080, 1920, nil), 86.0546875, accuracy: 1e-9)
        XCTAssertEqual(shown(u, 1920, 1080, 1920, 1080, nil), 100)                     // 同じ向きの素材は全体が見える
        XCTAssertEqual(shown(FrameStats(t: 0, sharp: 300, bright: 77, motion: 5), 960, 540, 1080, 1920, nil), 77)   // ます目なし
        // 明るい舞台が中央、まわりが暗い(ライブ): 余白の中央は帯に隠れ、見えるのは暗い上下
        let stage = frame(grid { r, c in (2...5).contains(r) && (2...5).contains(c) ? 220 : 30 }, 77.5)
        XCTAssertEqual(shown(stage, 960, 540, 1080, 1920, nil), 65.966796875, accuracy: 1e-9)
        XCTAssertEqual(shown(stage, 1920, 1080, 1080, 1920, 0.5), 125, accuracy: 1e-9)  // 切り抜くと舞台が見える
        // 縦の画を横の画面に置くときは、余白の左右が見える
        let tall = frame(grid { _, c in c < 2 ? 0 : (c < 6 ? 90 : 255) }, 108.75)
        XCTAssertEqual(shown(tall, 1080, 1920, 1920, 1080, nil), 100.7373046875, accuracy: 1e-9)
    }

    func testMatchGammasSeesTheStepBetweenABrightCropAndADarkBand() {
        // 全体の明るさでは 130 → 140 で段差が無いように見えるが、見えるのは 200(切り抜いた明るい左側)→ 126(帯)
        let a = ArraySlice([FrameStats](repeating: frame(grid { _, c in c < 4 ? 200 : 60 }, 130), count: 4))
        let b = ArraySlice([FrameStats](repeating: frame([Double](repeating: 140, count: 64), 140), count: 4))
        XCTAssertEqual(RenderPlanner.matchGammas([RenderPlanner.segmentEdges(a), RenderPlanner.segmentEdges(b)], [1, 1]), [1, 1])
        let ea = RenderPlanner.shownEdges(a, sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920, cropX: 0)
        let eb = RenderPlanner.shownEdges(b, sourceWidth: 960, sourceHeight: 540, canvasWidth: 1080, canvasHeight: 1920, cropX: nil)
        XCTAssertEqual(ea.0, 200, accuracy: 1e-9)
        XCTAssertEqual(eb.1, 126.0546875, accuracy: 1e-9)
        XCTAssertEqual(RenderPlanner.matchGammas([ea, eb], [1, 1]), [0.698, 1.264])   // 明るい方を下げ、暗い方を上げる(±20 まで)
    }

    func testLandscapeOutputOfLandscapeFootageIsUnchanged() {
        let fr = ArraySlice([FrameStats](repeating: frame(grid { _, c in c < 4 ? 20 : 200 }, 110), count: 3))
        let s = RenderPlanner.shownEdges(fr, sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1920, canvasHeight: 1080, cropX: nil)
        let e = RenderPlanner.segmentEdges(fr)
        XCTAssertEqual([s.0, s.1, s.2], [e.0, e.1, e.2])
    }

    func testEdgesAreMeasuredAtTheFramesNearestTheCut() {
        // segmentFrames の最初のフレームは区間の始まりより前(最大 0.5 秒)のことがある。始まり・終わりはカットの時刻に最も近いフレームで
        let frames = [10.0, 20, 30, 40, 50, 60, 70, 80].enumerated().map {
            FrameStats(t: Double($0.offset) / 2, sharp: 300, bright: $0.element, motion: 5)
        }
        let clip = ClipAnalysis(idx: 0, name: "a.mov", duration: 4, width: 1920, height: 1080, hasAudio: false, created: 0,
                                frames: frames, emb: [], shots: [])
        var seg = Planner.plan([TestClips.clip(idx: 0, seconds: 10)]).segments[0]
        seg.start = 1.45
        seg.end = 3.2
        seg.dur = 1.75
        let fr = RenderPlanner.segmentFrames(clip, seg)                       // 1.0 秒〜3.0 秒(1.0 秒は区間の前)
        XCTAssertEqual(fr.map { $0.t }, [1.0, 1.5, 2.0, 2.5, 3.0])
        let old = RenderPlanner.segmentEdges(fr)                              // これまで: 最初・最後のフレーム
        XCTAssertEqual([old.0, old.1, old.2], [50, 30, 70])
        let e = RenderPlanner.segmentEdges(fr, start: seg.start, end: seg.end) // 1.5 秒・3.0 秒
        XCTAssertEqual([e.0, e.1, e.2], [50, 40, 70])
    }

    /// makeSpec の中で、切り抜きを先に決めてから、見える範囲の明るさで段差を寄せる
    func testMakeSpecMatchesTheShownBrightnessOfCropAndBand() throws {
        func withGrid(_ c: ClipAnalysis, _ g: [Double], _ bright: Double) -> ClipAnalysis {
            var c = c
            c.frames = c.frames.map { f in
                var f = f
                f.bright = bright
                f.brightGrid = g
                return f
            }
            return c
        }
        // 720p(縦いっぱいで 2.67 倍 → 切り抜く。顔が無いので中央)の、中央だけ明るい画と、540p(3.56 倍 → 帯)の一様な画
        let a = withGrid(TestClips.clip(idx: 0, seconds: 10, width: 1280, height: 720), grid { _, c in c == 3 || c == 4 ? 220 : 40 }, 85)
        let b = withGrid(TestClips.clip(idx: 1, seconds: 10, created: 1_700_000_030, width: 960, height: 540),
                         [Double](repeating: 120, count: 64), 120)
        var plan = Planner.planWithMusic([a, b], style: .sns)
        var s0 = try XCTUnwrap(plan.segments.first)
        s0.clip = 0
        s0.start = 2
        s0.end = 4
        s0.dur = 2
        var s1 = s0
        s1.clip = 1
        plan.segments = [s0, s1]
        _ = RenderPlanner.makeSpec(plan: &plan, clips: [a, b], short: 1080)
        XCTAssertEqual(plan.segments[0].cropX, 0.5)
        XCTAssertNil(plan.segments[1].cropX)
        // 全体の明るさでは 85 → 120(差 35 は寄せない)。見えるのは 182(切り抜いた中央)→ 106(帯と暗くした余白)
        XCTAssertEqual(RenderPlanner.matchGammas([RenderPlanner.segmentEdges(RenderPlanner.segmentFrames(a, s0)),
                                                  RenderPlanner.segmentEdges(RenderPlanner.segmentFrames(b, s1))], [1, 1]), [1, 1])
        XCTAssertEqual(plan.segments[0].matchGamma, 0.743)
        XCTAssertEqual(plan.segments[1].matchGamma, 1.245)
        XCTAssertEqual(plan.segments[0].exposureGamma, 0.743)
    }
}
