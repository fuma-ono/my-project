import AVFoundation
import CoreMedia
import VAECore
import XCTest
@testable import AIVideoEdit

/// シミュレーターの中で、合成の動画から 解析 → 計画 → 書き出し を通しで確かめる
final class PipelineTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func makeInputs() async throws -> [EditPipeline.Input] {
        let a = dir.appendingPathComponent("a.mov"), b = dir.appendingPathComponent("b.mov"), c = dir.appendingPathComponent("c.mov")
        try await SyntheticVideo.write(to: a, width: 320, height: 180, seconds: 5, pattern: .scene(seed: 0), toneHz: 440)
        try await SyntheticVideo.write(to: b, width: 320, height: 180, seconds: 4, pattern: .scene(seed: 1))
        try await SyntheticVideo.write(to: c, width: 320, height: 180, seconds: 3, pattern: .black)
        let t0 = 1_700_000_000.0
        return [EditPipeline.Input(url: a, name: "a", fallbackCreated: t0),
                EditPipeline.Input(url: b, name: "b", fallbackCreated: t0 + 1),
                EditPipeline.Input(url: c, name: "c", fallbackCreated: t0 + 2)]
    }

    func videoInfo(_ url: URL) async throws -> (duration: Double, size: CGSize, codec: FourCharCode, hasAudio: Bool) {
        let asset = AVURLAsset(url: url)
        let d = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let vt = try XCTUnwrap(tracks.first)
        let (size, descs) = try await vt.load(.naturalSize, .formatDescriptions)
        let codec = descs.first.map { CMFormatDescriptionGetMediaSubType($0) } ?? 0
        let audio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        return (d, size, codec, audio)
    }

    func testAnalyzerMeasuresFramesAndSkipsBlackVideo() async throws {
        let inputs = try await makeInputs()
        let analyzer = VideoAnalyzer()
        let good = try await analyzer.analyze(url: inputs[0].url, idx: 0, name: "a", fallbackCreated: 0)
        XCTAssertEqual(good.width, 320)
        XCTAssertEqual(good.height, 180)
        XCTAssertTrue(good.hasAudio)
        XCTAssertEqual(good.frames.count, 10)                      // 5 秒 × 2 fps
        XCTAssertEqual(good.emb.count, good.frames.count)
        XCTAssertFalse(good.shots.isEmpty)
        XCTAssertGreaterThan(Scoring.clipUsableShare(good), 0.9)
        XCTAssertGreaterThan(good.frames[3].motion, 0.5)           // 動く四角
        XCTAssertGreaterThan(good.frames.map { $0.loud }.max() ?? -120, -30)   // 440 Hz の音
        let black = try await analyzer.analyze(url: inputs[2].url, idx: 2, name: "c", fallbackCreated: 0)
        XCTAssertFalse(black.hasAudio)
        XCTAssertLessThan(Scoring.clipUsableShare(black), 0.3)
    }

    func testWholePipelineVlogMakesH264MP4WithAudio() async throws {
        let inputs = try await makeInputs()
        let pipeline = EditPipeline()
        pipeline.shortSide = 360
        let out = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("job"))
        XCTAssertEqual(out.plan.clipsExcludedUnusable, [2])          // 真っ黒の動画は使わない(Q-03)
        XCTAssertEqual(Set(out.plan.segments.map { $0.clip }), [0, 1])
        XCTAssertNotNil(out.plan.beat)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.videoURL.path))
        let saved = try EditPlan.from(json: Data(contentsOf: out.planURL))
        XCTAssertEqual(saved.segments.count, out.plan.segments.count)
        let info = try await videoInfo(out.videoURL)
        XCTAssertEqual(info.duration, out.plan.totalSec, accuracy: 0.2)
        XCTAssertEqual(info.size, CGSize(width: 640, height: 360))
        XCTAssertEqual(info.codec, kCMVideoCodecType_H264)
        XCTAssertTrue(info.hasAudio)
        XCTAssertLessThanOrEqual(out.render.audio.peakDB, -3.0 + 0.05)
        print("VAE-TEST vlog: \(out.plan.segments.count) segments, \(info.duration) s, audio \(out.render.audio), " +
              "analyze \(out.analyzeSeconds) s, render \(out.renderSeconds) s")
    }

    func testSNSIsPortrait() async throws {
        let inputs = try await makeInputs()
        let pipeline = EditPipeline()
        pipeline.shortSide = 180                                       // 縦 9:16 を短辺 180 で確かめる(前は 360 で 85 秒)
        let out = try await pipeline.run(inputs: Array(inputs.prefix(2)), style: .sns, workDir: dir.appendingPathComponent("sns"))
        let info = try await videoInfo(out.videoURL)
        XCTAssertEqual(info.size, CGSize(width: 180, height: 320))
        XCTAssertLessThanOrEqual(info.duration, 30.5)
        XCTAssertEqual(out.plan.style, "sns")
    }

    /// 縦持ちで撮った動画(回転の情報つき)が、正しい向きで解析・書き出しされる
    func testPortraitRotationIsApplied() async throws {
        let url = dir.appendingPathComponent("portrait.mov")
        try await SyntheticVideo.write(to: url, width: 320, height: 180, seconds: 4, pattern: .leftRedRightBlue,
                                       transform: SyntheticVideo.portraitTransform(bufferHeight: 180))
        let clip = try await VideoAnalyzer().analyze(url: url, idx: 0, name: "p", fallbackCreated: 0)
        XCTAssertEqual(clip.width, 180)
        XCTAssertEqual(clip.height, 320)
        let pipeline = EditPipeline()
        pipeline.shortSide = 360
        let out = try await pipeline.run(inputs: [EditPipeline.Input(url: url, name: "p", fallbackCreated: 0)], style: .vlog,
                                         workDir: dir.appendingPathComponent("portrait-job"))
        let info = try await videoInfo(out.videoURL)
        XCTAssertEqual(info.size, CGSize(width: 360, height: 640))
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out.videoURL))
        gen.appliesPreferredTrackTransform = true
        let cg = try await gen.image(at: CMTime(seconds: min(1.0, info.duration / 2), preferredTimescale: 600)).image
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        func color(atRowFraction f: Double) -> (r: Int, b: Int) {
            let y = Int(Double(px.height) * f), x = px.width / 2 + 3
            let i = (y * px.width + x) * 4
            return (Int(px.bytes[i]), Int(px.bytes[i + 2]))
        }
        let top = color(atRowFraction: 0.2), bottom = color(atRowFraction: 0.8)
        XCTAssertGreaterThan(top.r, top.b + 40, "上は赤のはず: \(top)")
        XCTAssertGreaterThan(bottom.b, bottom.r + 40, "下は青のはず: \(bottom)")
    }

    func testOrientationMapping() {
        XCTAssertEqual(VAECompositor.orientation(for: .identity), .up)
        XCTAssertEqual(VAECompositor.orientation(for: SyntheticVideo.portraitTransform(bufferHeight: 180)), .right)
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)), .down)
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)), .left)
        // 反転(m5): 左右・上下・斜めの軸
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 320, ty: 0)), .upMirrored)
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 180)), .downMirrored)
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)), .leftMirrored)
        XCTAssertEqual(VAECompositor.orientation(for: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: 180, ty: 320)), .rightMirrored)
    }

    func testCategoryMapping() {
        let cat = VideoAnalyzer.categories(from: [("beach", 0.6), ("sky", 0.3), ("dog", 0.05)])
        XCTAssertEqual(cat["water"] ?? 0, 2.0 / 3.0, accuracy: 1e-6)
        XCTAssertEqual(cat["scenery"] ?? 0, 1.0 / 3.0, accuracy: 1e-6)
        XCTAssertNil(cat["animal"])                                 // 確信度が低いものは使わない
        XCTAssertTrue(VideoAnalyzer.categories(from: []).isEmpty)
    }
}
