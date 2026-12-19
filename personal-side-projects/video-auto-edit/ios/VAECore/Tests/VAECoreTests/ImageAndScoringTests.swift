import XCTest
@testable import VAECore

final class ImageMetricsTests: XCTestCase {
    func testFlatImageHasNoSharpness() {
        let img = GrayImage(width: 20, height: 10, pixels: [UInt8](repeating: 100, count: 200))
        XCTAssertEqual(ImageMetrics.laplacianVariance(img), 0, accuracy: 1e-9)
        XCTAssertEqual(ImageMetrics.mean(img), 100, accuracy: 1e-9)
    }

    func testCheckerboardIsSharp() {
        var px = [UInt8](repeating: 0, count: 64 * 64)
        for y in 0..<64 { for x in 0..<64 where (x / 2 + y / 2) % 2 == 0 { px[y * 64 + x] = 255 } }
        let img = GrayImage(width: 64, height: 64, pixels: px)
        XCTAssertGreaterThan(ImageMetrics.laplacianVariance(img), 1000)
    }

    func testMotionIsMeanAbsoluteDifference() {
        let a = GrayImage(width: 4, height: 4, pixels: [UInt8](repeating: 10, count: 16))
        let b = GrayImage(width: 4, height: 4, pixels: [UInt8](repeating: 30, count: 16))
        XCTAssertEqual(ImageMetrics.motion(a, b), 20, accuracy: 1e-9)
    }

    func testGrayFromRGBAUsesOpenCVWeights() {
        let red: [UInt8] = [255, 0, 0, 255]
        let (g, sat) = GrayImage.fromRGBA(red, width: 1, height: 1)
        XCTAssertEqual(g.pixels[0], 76)
        XCTAssertEqual(sat, 255, accuracy: 1e-9)
    }

    func testSignatureSeparatesDifferentPictures() {
        func image(_ f: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
            var out: [UInt8] = []
            for y in 0..<48 { for x in 0..<64 { let (r, g, b) = f(x, y); out += [r, g, b, 255] } }
            return out
        }
        let sky = image { _, y in (90, 140, UInt8(200 - y)) }
        let sky2 = image { _, y in (92, 141, UInt8(201 - y)) }
        let grass = image { x, _ in (40, UInt8(150 + x / 4), 40) }
        let s1 = ImageMetrics.signature(rgba: sky, width: 64, height: 48)
        let s2 = ImageMetrics.signature(rgba: sky2, width: 64, height: 48)
        let s3 = ImageMetrics.signature(rgba: grass, width: 64, height: 48)
        XCTAssertEqual(dot(s1, s1), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(dot(s1, s2), 0.99)
        XCTAssertLessThan(dot(s1, s3), 0.7)
    }
}

final class ScoringTests: XCTestCase {
    func testUnusableFrames() {
        XCTAssertTrue(Scoring.frameUnusable(FrameStats(t: 0, sharp: 400, bright: 10, motion: 1)))      // 真っ暗
        XCTAssertTrue(Scoring.frameUnusable(FrameStats(t: 0, sharp: 400, bright: 250, motion: 1)))     // 白飛び
        XCTAssertTrue(Scoring.frameUnusable(FrameStats(t: 0, sharp: 2, bright: 120, motion: 1)))       // ぼけ
        XCTAssertTrue(Scoring.frameUnusable(FrameStats(t: 0, sharp: 100, bright: 120, motion: 60)))    // ぶれた振り回し
        XCTAssertFalse(Scoring.frameUnusable(FrameStats(t: 0, sharp: 400, bright: 120, motion: 60)))   // 鮮明な速い動き(スポーツ)
        XCTAssertFalse(Scoring.frameUnusable(FrameStats(t: 0, sharp: 400, bright: 120, motion: 1)))
    }

    func testScoresPreferSharpFacesAndPenaliseDark() {
        var clips = [ClipAnalysis(idx: 0, name: "a", duration: 2, width: 100, height: 100, hasAudio: false, created: 0, frames: [
            FrameStats(t: 0, sharp: 50, bright: 120, motion: 1, cat: ["scenery": 1]),
            FrameStats(t: 0.5, sharp: 800, bright: 120, motion: 1, cat: ["scenery": 1]),
            FrameStats(t: 1, sharp: 800, bright: 120, motion: 1, faces: 1, faceArea: 0.05, cat: ["scenery": 1]),
            FrameStats(t: 1.5, sharp: 800, bright: 20, motion: 1, cat: ["scenery": 1]),
        ], emb: [], shots: [])]
        Scoring.frameScores(&clips)
        let s = clips[0].frames.map { $0.score }
        XCTAssertGreaterThan(s[1], s[0])
        XCTAssertGreaterThan(s[2], s[1])
        XCTAssertLessThan(s[3], s[1])
        XCTAssertEqual(clips[0].frames[0].top, "scenery")
    }

    func testShotsSplitOnSceneChange() {
        let c = TestClips.clip(idx: 0, seconds: 12, sceneSec: 4)
        XCTAssertEqual(c.shots.count, 3)
        XCTAssertEqual(c.shots.first?.start, 0)
        XCTAssertEqual(c.shots.last?.end, 24)
    }
}
