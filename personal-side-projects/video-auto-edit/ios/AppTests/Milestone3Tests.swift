import AVFoundation
import CoreMedia
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// マイルストーン3: 品質の確認で見つかった問題の修正(長い処理の中断・1 本の不良で全体が止まる・HDR・取り消し・
/// 切り抜き・ディゾルブ・鏡像・書き出しの速さ)
final class Milestone3Tests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-m3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - 道具

    struct RGB: CustomStringConvertible {
        var r: Double, g: Double, b: Double
        var description: String { String(format: "(%.0f, %.0f, %.0f)", r, g, b) }
    }

    /// 完成動画の時刻 t のコマの、範囲(左上が原点、割合)の平均の色
    func meanColor(_ url: URL, at t: Double, x: ClosedRange<Double>, y: ClosedRange<Double>) async throws -> RGB {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for yy in Int(Double(px.height) * y.lowerBound)..<max(Int(Double(px.height) * y.lowerBound) + 1, Int(Double(px.height) * y.upperBound)) {
            for xx in Int(Double(px.width) * x.lowerBound)..<max(Int(Double(px.width) * x.lowerBound) + 1, Int(Double(px.width) * x.upperBound)) {
                let i = (yy * px.width + xx) * 4
                r += Double(px.bytes[i]); g += Double(px.bytes[i + 1]); b += Double(px.bytes[i + 2]); n += 1
            }
        }
        return RGB(r: r / n, g: g / n, b: b / n)
    }

    /// 2 本の動画の同じ時刻のコマの、画素の差の平均(0〜255)
    func frameDiff(_ a: URL, _ b: URL, at t: Double) async throws -> Double {
        func px(_ u: URL) async throws -> [UInt8] {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            return try XCTUnwrap(MediaIO.rgba(cg)).bytes
        }
        let x = try await px(a), y = try await px(b)
        XCTAssertEqual(x.count, y.count)
        var s = 0.0
        for i in 0..<min(x.count, y.count) where i % 4 != 3 { s += abs(Double(x[i]) - Double(y[i])) }
        return s / Double(min(x.count, y.count) * 3 / 4)
    }

    /// 単色の場面(細かい格子で鮮明さを出す)
    static func solid(_ ctx: CGContext, w: Double, h: Double, _ c: (Double, Double, Double)) {
        ctx.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: c.0 * 0.85, green: c.1 * 0.85, blue: c.2 * 0.85, alpha: 1))
        var x = 0.0
        while x < w {
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: h))
            x += 4
        }
    }

    func colorTags(_ url: URL) async throws -> (primaries: String?, transfer: String?, matrix: String?) {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let vt = try XCTUnwrap(tracks.first)
        let descs = try await vt.load(.formatDescriptions)
        let desc = try XCTUnwrap(descs.first)
        func ext(_ k: CFString) -> String? { CMFormatDescriptionGetExtension(desc, extensionKey: k) as? String }
        return (ext(kCMFormatDescriptionExtension_ColorPrimaries), ext(kCMFormatDescriptionExtension_TransferFunction),
                ext(kCMFormatDescriptionExtension_YCbCrMatrix))
    }

    func twoClips(audio: Bool = true, seconds: Double = 5) async throws -> [EditPipeline.Input] {
        try await Self.makeTwoClips(in: dir, audio: audio, seconds: seconds)
    }

    /// 画面のモデルのテスト(@MainActor)からも self を渡さずに呼べるように static
    static func makeTwoClips(in dir: URL, audio: Bool = true, seconds: Double = 5) async throws -> [EditPipeline.Input] {
        let a = dir.appendingPathComponent("a.mov"), b = dir.appendingPathComponent("b.mov")
        try await SyntheticVideo.write(to: a, width: 320, height: 180, seconds: seconds, pattern: .scene(seed: 0), toneHz: audio ? 440 : nil)
        try await SyntheticVideo.write(to: b, width: 320, height: 180, seconds: seconds, pattern: .scene(seed: 1), toneHz: audio ? 330 : nil)
        let t0 = 1_700_000_000.0
        return [EditPipeline.Input(url: a, name: "a", fallbackCreated: t0), EditPipeline.Input(url: b, name: "b", fallbackCreated: t0 + 1)]
    }

    // MARK: - T1 シネマのディゾルブ

    /// シネマ: 動画の境目でディゾルブ(dissolveOut)し、境目の途中のコマは前後の映像が半分ずつ混ざる
    func testCinemaDissolveBlendsPixelsAtCut() async throws {
        let red = (0.95, 0.30, 0.25), blue = (0.25, 0.45, 0.95)
        let a = dir.appendingPathComponent("red.mov"), b = dir.appendingPathComponent("blue.mov")
        try await MovieWriter.write(to: a, width: 320, height: 180, seconds: 8, fps: 15) { ctx, _, _ in Milestone3Tests.solid(ctx, w: 320, h: 180, red) }
        try await MovieWriter.write(to: b, width: 320, height: 180, seconds: 8, fps: 15) { ctx, _, _ in Milestone3Tests.solid(ctx, w: 320, h: 180, blue) }
        let analyzer = VideoAnalyzer()
        let ca = try await analyzer.analyze(url: a, idx: 0, name: "red", fallbackCreated: 0)
        let cb = try await analyzer.analyze(url: b, idx: 1, name: "blue", fallbackCreated: 1)
        var plan = Planner.planWithMusic([ca, cb], style: .cinema)
        XCTAssertEqual(plan.style, "cinema")
        let tpl = try XCTUnwrap(plan.segments.first, "計画に区間が無い")
        // 決まった 2 区間(どちらも元の動画の 1〜4 秒)にして、境目のコマを確かめる
        var s0 = tpl, s1 = tpl
        (s0.clip, s0.name, s0.start, s0.dur, s0.end, s0.chapter, s0.speech) = (0, "red", 1, 3, 4, 0, false)
        (s1.clip, s1.name, s1.start, s1.dur, s1.end, s1.chapter, s1.speech) = (1, "blue", 1, 3, 4, 1, false)
        plan.segments = [s0, s1]
        plan.totalSec = 6
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [ca, cb], short: 180)
        XCTAssertEqual(plan.segments[0].dissolveOut, true, "シネマは動画の境目でディゾルブする")
        XCTAssertEqual(plan.segments[1].dissolveOut, false)
        XCTAssertEqual(spec.tails[0], EditStyle.cinema.xfade, accuracy: 1e-6)
        let out = dir.appendingPathComponent("cinema.mp4")
        let r = try await VideoRenderer().render(spec: spec, plan: plan, clips: [ca, cb], sources: [0: a, 1: b], output: out, workDir: dir)
        XCTAssertNil(r.plan, "区間は直さない")
        let cut = spec.starts[1], d = spec.tails[0]
        let region = (x: 0.3...0.7, y: 0.3...0.7)
        let before = try await meanColor(out, at: cut - 0.7, x: region.x, y: region.y)
        let mid = try await meanColor(out, at: cut + d / 2, x: region.x, y: region.y)
        let after = try await meanColor(out, at: cut + d + 0.6, x: region.x, y: region.y)
        print("VAE-TEST cinema dissolve: cut \(cut) s, tail \(d) s, before \(before), mid \(mid), after \(after)")
        XCTAssertGreaterThan(before.r, before.b + 80, "境目の前は赤")
        XCTAssertGreaterThan(after.b, after.r + 80, "境目の後は青")
        XCTAssertLessThan(mid.r, before.r - 30, "境目の途中は混ざる(赤が弱まる)")
        XCTAssertGreaterThan(mid.r, after.r + 30)
        XCTAssertGreaterThan(mid.b, before.b + 30, "境目の途中は混ざる(青が出てくる)")
        XCTAssertLessThan(mid.b, after.b - 30)
    }

    /// Q-38: ディゾルブの重ねに元の動画の続きが足りない(前の区間が動画の終わりまで使う)ときも、ディゾルブする。
    /// Python と同じく前の動画の最後のコマを伸ばして重ねる(前は切り替えにしていた)。完成の長さは計画のまま、重ねの途中は混ざり、
    /// 黒いコマは無く、音は伸ばさない(元の音の終わりの後は無音)・音の長さも計画のまま
    func testDissolvePastClipEndHoldsLastFrame() async throws {
        let red = (0.95, 0.30, 0.25), blue = (0.25, 0.45, 0.95)
        let a = dir.appendingPathComponent("red-short.mov"), b = dir.appendingPathComponent("blue.mov")
        try await MovieWriter.write(to: a, width: 320, height: 180, seconds: 4, fps: 15,
                                    audio: { n in Float(0.3 * sin(2 * Double.pi * 440 * Double(n) / 44100)) }) { ctx, _, _ in
            Milestone3Tests.solid(ctx, w: 320, h: 180, red)
        }
        try await MovieWriter.write(to: b, width: 320, height: 180, seconds: 8, fps: 15) { ctx, _, _ in Milestone3Tests.solid(ctx, w: 320, h: 180, blue) }
        let analyzer = VideoAnalyzer()
        let ca = try await analyzer.analyze(url: a, idx: 0, name: "red", fallbackCreated: 0)
        let cb = try await analyzer.analyze(url: b, idx: 1, name: "blue", fallbackCreated: 1)
        var plan = Planner.planWithMusic([ca, cb], style: .cinema)
        let tpl = try XCTUnwrap(plan.segments.first, "計画に区間が無い")
        // 赤は元の動画の 1 秒から終わり(4 秒)まで: 重ねの 0.8 秒は、まるごと元の動画の外
        var s0 = tpl, s1 = tpl
        (s0.clip, s0.name, s0.start, s0.dur, s0.end, s0.chapter, s0.speech) = (0, "red", 1, 3, 4, 0, false)
        (s1.clip, s1.name, s1.start, s1.dur, s1.end, s1.chapter, s1.speech) = (1, "blue", 1, 3, 4, 1, false)
        plan.segments = [s0, s1]
        plan.totalSec = 6
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [ca, cb], short: 180)
        XCTAssertGreaterThan(s0.start + s0.dur + EditStyle.cinema.xfade, ca.duration + 0.5, "重ねが元の動画の外に出る場面のはず: \(ca.duration)")
        XCTAssertEqual(plan.segments[0].dissolveOut, true, "続きが足りなくてもディゾルブする")
        XCTAssertEqual(spec.tails[0], EditStyle.cinema.xfade, accuracy: 1e-6)
        let out = dir.appendingPathComponent("hold.mp4")
        let r = try await VideoRenderer().render(spec: spec, plan: plan, clips: [ca, cb], sources: [0: a, 1: b], output: out,
                                                 workDir: dir, music: false)
        XCTAssertNil(r.plan, "区間もディゾルブも直さない")
        // 長さ: 計画のまま(映像・音とも)
        XCTAssertEqual(r.duration, spec.total, accuracy: 1e-3)
        let asset = AVURLAsset(url: out)
        let vTracks = try await asset.loadTracks(withMediaType: .video)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        let vTrack = try XCTUnwrap(vTracks.first), aTrack = try XCTUnwrap(aTracks.first)
        let vDur = try await vTrack.load(.timeRange).duration.seconds
        let aDur = try await aTrack.load(.timeRange).duration.seconds
        XCTAssertEqual(vDur, spec.total, accuracy: 0.05, "映像の長さ")
        XCTAssertEqual(aDur, spec.total, accuracy: 0.05, "音の長さ")
        let pcmRead = try await MediaIO.readPCM(asset: asset, start: 0, duration: nil, sampleRate: 48000, channels: 2)
        let pcm = try XCTUnwrap(pcmRead)
        let pcmSec = Double(pcm.count / 2) / 48000
        XCTAssertEqual(pcmSec, spec.total, accuracy: 0.05, "音の標本の長さ")
        // 重ねの途中は、伸ばした赤の最後のコマと青が混ざる
        let cut = spec.starts[1], d = spec.tails[0]
        let region = (x: 0.3...0.7, y: 0.3...0.7)
        let before = try await meanColor(out, at: cut - 0.7, x: region.x, y: region.y)
        let mid = try await meanColor(out, at: cut + d / 2, x: region.x, y: region.y)
        let after = try await meanColor(out, at: cut + d + 0.6, x: region.x, y: region.y)
        print("VAE-TEST dissolve past clip end: source \(ca.duration) s, cut \(cut) s, tail \(d) s, before \(before), mid \(mid), after \(after)")
        XCTAssertGreaterThan(before.r, before.b + 80, "境目の前は赤")
        XCTAssertGreaterThan(after.b, after.r + 80, "境目の後は青")
        XCTAssertLessThan(mid.r, before.r - 30, "重ねの途中は混ざる(赤が弱まる)")
        XCTAssertGreaterThan(mid.r, after.r + 30, "重ねの途中に赤(伸ばした最後のコマ)が残る")
        XCTAssertGreaterThan(mid.b, before.b + 30, "重ねの途中は混ざる(青が出てくる)")
        XCTAssertLessThan(mid.b, after.b - 30)
        // 黒いコマが無い(最後のフェードアウトの前まで、0.1 秒ごと)
        var t = 0.05
        var darkest = 255.0
        while t < spec.total - RenderPlanner.fadeOut - 0.1 {
            let c = try await meanColor(out, at: t, x: region.x, y: region.y)
            darkest = min(darkest, max(c.r, c.g, c.b))
            XCTAssertGreaterThan(max(c.r, c.g, c.b), 100, "黒いコマ: \(String(format: "%.2f", t)) 秒 \(c)")
            t += 0.1
        }
        // 音は伸ばさない: 赤の元の音は元の動画の終わり(完成の 3 秒)で終わり、重ねの後半は無音に近い。前は音がある
        func rms(_ s0: Double, _ s1: Double) -> Double {
            let i0 = Int(s0 * 48000) * 2, i1 = min(pcm.count, Int(s1 * 48000) * 2)
            guard i1 > i0 else { return 0 }
            var acc = 0.0
            for k in i0..<i1 { acc += Double(pcm[k]) * Double(pcm[k]) }
            return (acc / Double(i1 - i0)).squareRoot()
        }
        let body = rms(1.0, 2.5), holdTail = rms(cut + 0.3, cut + d)
        print("VAE-TEST dissolve past clip end: darkest \(darkest), audio rms body \(body), hold \(holdTail), video \(vDur) s, audio \(aDur) s, pcm \(pcmSec) s")
        XCTAssertGreaterThan(body, 0.01, "赤の区間には音がある")
        XCTAssertLessThan(holdTail, body * 0.1, "元の動画の終わりの後の音は伸ばさない(無音)")
    }

    // MARK: - T2 SNS の切り抜き

    /// SNS: 640×360 の横の動画を、縦 9:16 いっぱいに切り抜く(余白のぼかしではない)
    func testSNSCropsLandscapeSourceToFillPortrait() async throws {
        let a = dir.appendingPathComponent("band-a.mov"), b = dir.appendingPathComponent("band-b.mov")
        try await SyntheticVideo.write(to: a, width: 640, height: 360, seconds: 5, pattern: .centerBand, toneHz: 440)
        try await SyntheticVideo.write(to: b, width: 640, height: 360, seconds: 4, pattern: .centerBand)
        let pipeline = EditPipeline()
        pipeline.shortSide = 360
        let out = try await pipeline.run(inputs: [EditPipeline.Input(url: a, name: "a", fallbackCreated: 0),
                                                  EditPipeline.Input(url: b, name: "b", fallbackCreated: 1)],
                                         style: .sns, workDir: dir.appendingPathComponent("sns"))
        XCTAssertFalse(out.plan.segments.isEmpty)
        for s in out.plan.segments { XCTAssertNotNil(s.cropX, "SNS は切り抜いて全面にする: \(s.name) \(s.start)") }
        XCTAssertEqual(out.render.width, 360)
        XCTAssertEqual(out.render.height, 640)
        let t = min(1.0, out.render.duration / 2)
        let left = try await meanColor(out.videoURL, at: t, x: 0.02...0.12, y: 0.45...0.55)
        let top = try await meanColor(out.videoURL, at: t, x: 0.40...0.60, y: 0.02...0.08)
        let center = try await meanColor(out.videoURL, at: t, x: 0.40...0.60, y: 0.45...0.55)
        print("VAE-TEST sns crop: cropX \(out.plan.segments.map { $0.cropX ?? -1 }), left \(left), top \(top), center \(center)")
        // 真ん中(緑)を縦いっぱいに切り抜くので、左端・上端も緑(ぼかしの余白なら、左は赤紫・上はぼけた色になる)
        for c in [left, top, center] {
            XCTAssertGreaterThan(c.g, c.r + 60, "切り抜いた真ん中の緑のはず: \(c)")
            XCTAssertGreaterThan(c.g, c.b + 60, "切り抜いた真ん中の緑のはず: \(c)")
        }
    }

    // MARK: - T3 取り消し・不良の動画・音の無い動画・画面のモデル

    /// 書き出しの途中で取り消すと、すぐに止まり、作りかけのファイルを残さない
    func testCancellationDuringExportStopsQuicklyAndLeavesNoOutput() async throws {
        let inputs = try await twoClips(seconds: 6)
        let pipeline = EditPipeline()
        pipeline.shortSide = 360
        let work = dir.appendingPathComponent("cancel")
        let holder = Locked<Task<EditPipeline.Output, Error>?>(nil)
        let cancelledAt = Locked<Date?>(nil)
        let task = Task {
            try await pipeline.run(inputs: inputs, style: .vlog, workDir: work) { p, _ in
                if p > 0.72, cancelledAt.value == nil {                  // 書き出しが始まってから取り消す
                    cancelledAt.value = Date()
                    holder.value?.cancel()
                }
            }
        }
        holder.value = task
        do {
            _ = try await task.value
            XCTFail("取り消したのに最後まで書き出した")
        } catch {
            XCTAssertTrue(error is CancellationError || (error as? VAEError) == .cancelled, "取り消しのエラーのはず: \(error)")
        }
        let at = try XCTUnwrap(cancelledAt.value, "書き出しの前に終わった")
        let stopSec = Date().timeIntervalSince(at)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
        print("VAE-TEST cancel: stopped \(stopSec) s after cancel, files left \(left)")
        XCTAssertLessThan(stopSec, 20, "取り消してから止まるまでが長すぎる")
        XCTAssertFalse(left.contains { $0.hasSuffix(".mp4") }, "作りかけの動画が残っている: \(left)")
    }

    /// 読めない動画・とても短い動画が混ざっていても、残りの動画で作り、使わなかった動画を知らせる
    func testBrokenAndVeryShortClipsAreSkippedWithWarning() async throws {
        var inputs = try await twoClips()
        let broken = dir.appendingPathComponent("broken.mov")
        try Data((0..<8192).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: broken)
        let short = dir.appendingPathComponent("short.mov")
        try await SyntheticVideo.write(to: short, width: 320, height: 180, seconds: 0.15, pattern: .scene(seed: 2))
        inputs.insert(EditPipeline.Input(url: broken, name: "broken", fallbackCreated: 1_700_000_000.5), at: 1)
        inputs.append(EditPipeline.Input(url: short, name: "short", fallbackCreated: 1_700_000_003))
        let pipeline = EditPipeline()
        pipeline.shortSide = 180                                       // 飛ばした動画と計画を確かめる(書き出しの大きさによらない)
        let out = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("bad"))
        print("VAE-TEST bad clips: skipped \(out.skipped), warning \(out.plan.warning ?? "-"), segments \(out.plan.segments.map { $0.name })")
        XCTAssertEqual(out.skipped, ["broken", "short"])
        let w = try XCTUnwrap(out.plan.warning)
        XCTAssertTrue(w.contains("broken") && w.contains("short"), w)
        XCTAssertEqual(Set(out.plan.segments.map { $0.name }), ["a", "b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.videoURL.path))
        // 番号は使える動画だけで詰める(計画の clip と元の動画がずれない)
        XCTAssertEqual(Set(out.plan.segments.map { $0.clip }), [0, 1])
    }

    /// すべての動画が読めないときだけ失敗し、わかる言葉で知らせる
    func testOnlyBrokenClipsFailWithClearError() async throws {
        let broken = dir.appendingPathComponent("broken2.mov")
        try Data(repeating: 7, count: 4096).write(to: broken)
        let pipeline = EditPipeline()
        do {
            _ = try await pipeline.run(inputs: [EditPipeline.Input(url: broken, name: "broken", fallbackCreated: 0)], style: .vlog,
                                       workDir: dir.appendingPathComponent("allbad"))
            XCTFail("読めない動画だけなのに成功した")
        } catch let e as VAEError {
            XCTAssertTrue([VAEError.noVideoTrack("broken"), .loadFailed("broken"), .unreadableVideo("broken")].contains(e), "\(e)")
            XCTAssertFalse(e.isTransient, "動画が原因の失敗では「もう一度作る」を出さない")
        }
    }

    /// 音の入っていない動画だけでも、BGM の入った動画ができる
    func testClipsWithoutAudioStillGetMusic() async throws {
        let inputs = try await twoClips(audio: false)
        let pipeline = EditPipeline()
        pipeline.shortSide = 180                                       // 音だけを確かめる(書き出しの大きさによらない)
        let out = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("noaudio"))
        let tracks = try await AVURLAsset(url: out.videoURL).loadTracks(withMediaType: .audio)
        print("VAE-TEST no-audio clips: audio \(out.render.audio)")
        XCTAssertFalse(tracks.isEmpty, "BGM の音声トラックがある")
        XCTAssertEqual(try XCTUnwrap(out.render.audio.lufsAfter), AudioMix.targetLUFS, accuracy: 1.5)
        XCTAssertLessThanOrEqual(out.render.audio.peakDB, AudioMix.peakCeilDB + 0.05)
    }

    /// 元の動画が無い区間は外し、元の動画より長い区間は縮める(書き出し全体は止めない)
    func testRendererSkipsMissingSourceAndTrimsOverlongSegment() async throws {
        let inputs = try await twoClips()
        let analyzer = VideoAnalyzer()
        let ca = try await analyzer.analyze(url: inputs[0].url, idx: 0, name: "a", fallbackCreated: 0)
        let cb = try await analyzer.analyze(url: inputs[1].url, idx: 1, name: "b", fallbackCreated: 1)
        XCTAssertEqual(ca.duration, 5, accuracy: 0.1, "長さは映像の終わりまで")
        var plan = Planner.planWithMusic([ca, cb], style: .vlog)
        let tpl = try XCTUnwrap(plan.segments.first)
        var s0 = tpl, s1 = tpl, s2 = tpl
        (s0.clip, s0.name, s0.start, s0.dur, s0.end) = (0, "a", 0.5, 1.5, 2.0)
        (s1.clip, s1.name, s1.start, s1.dur, s1.end) = (1, "b", 0.5, 1.5, 2.0)      // 元の動画を渡さない
        (s2.clip, s2.name, s2.start, s2.dur, s2.end) = (0, "a", 3.5, 3.0, 6.5)      // 元の動画(5 秒)より長い
        plan.segments = [s0, s1, s2]
        plan.totalSec = 6
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [ca, cb], short: 180)
        let out = dir.appendingPathComponent("fit.mp4")
        let r = try await VideoRenderer().render(spec: spec, plan: plan, clips: [ca, cb], sources: [0: inputs[0].url], output: out, workDir: dir)
        let fixed = try XCTUnwrap(r.plan, "直した計画が返る")
        print("VAE-TEST fit to sources: dropped \(r.droppedSegments), segments \(fixed.segments.map { "\($0.name) \($0.start)+\($0.dur)" }), duration \(r.duration)")
        XCTAssertEqual(r.droppedSegments, 1)
        XCTAssertEqual(fixed.segments.map { $0.name }, ["a", "a"])
        XCTAssertLessThanOrEqual(fixed.segments[1].start + fixed.segments[1].dur, 5.0 + 1e-6)
        XCTAssertGreaterThan(fixed.segments[1].dur, 1.0)
        XCTAssertEqual(r.duration, fixed.segments.reduce(0) { $0 + $1.dur }, accuracy: 0.05)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
    }

    /// 写真から選んだときと同じ道(写した動画 → 編集 → 写したものを消す)。処理中は画面を自動でロックしない
    @MainActor
    func testEditorModelRunsCopiedFilesAndCleansUp() async throws {
        let inputs = try await Milestone3Tests.makeTwoClips(in: dir)
        PickedMovie.clearCopies()
        let copies = try inputs.map { try PickedMovie.copyIn($0.url).url }
        XCTAssertTrue(copies.allSatisfy { $0.path.hasPrefix(PickedMovie.copiesDir.path) && FileManager.default.fileExists(atPath: $0.path) })
        let model = EditorModel()
        model.renderShortSide = 180                                    // 写した動画の扱いを確かめる(書き出しの大きさによらない)
        model.subtitlesOn = false
        model.begin(.files(copies))
        XCTAssertTrue(model.isBusy)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "処理中は自動ロックしない")
        try await waitUntilIdle(model, timeout: 220)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let url = try XCTUnwrap(model.outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "終わったら元に戻す")
        for c in copies { XCTAssertFalse(FileManager.default.fileExists(atPath: c.path), "写した動画が残っている: \(c.lastPathComponent)") }
        XCTAssertEqual(model.progress, 1)
        // 写した動画は作業フォルダに移してある(字幕を直して書き出し直すため)。「最初から」で作業フォルダごと消す
        let kept = try XCTUnwrap(model.renderContext).sources.values.map { $0 }
        XCTAssertEqual(kept.count, copies.count)
        XCTAssertTrue(kept.allSatisfy { FileManager.default.fileExists(atPath: $0.path) && !$0.path.hasPrefix(PickedMovie.copiesDir.path) })
        model.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "最初からにすると、作った動画の一時ファイルも消す")
        for k in kept { XCTAssertFalse(FileManager.default.fileExists(atPath: k.path), "残した元の動画が「最初から」で消えていない") }
    }

    /// 利用者の中止・裏に回ったときは赤いエラーではなく「止めた」として知らせ、やり直せる。止めた後の進み具合の知らせは捨てる
    @MainActor
    func testEditorModelCancelAndBackgroundAreStopsNotErrors() async throws {
        let inputs = try await Milestone3Tests.makeTwoClips(in: dir, seconds: 6)
        func copies() throws -> [URL] { try inputs.map { try PickedMovie.copyIn($0.url).url } }
        let model = EditorModel()
        model.renderShortSide = 360
        model.subtitlesOn = false

        model.begin(.files(try copies()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        model.cancel()
        try await waitUntilIdle(model, timeout: 60)
        XCTAssertEqual(model.phase, .stopped(VAEError.cancelled.localizedDescription))
        XCTAssertTrue(model.canRetry)
        XCTAssertNil(model.outputURL)
        let p = model.progress
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(model.progress, p, "止めた後に進み具合が変わった")

        model.begin(.files(try copies()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        model.enteredBackground()
        try await waitUntilIdle(model, timeout: 60)
        XCTAssertEqual(model.phase, .stopped(VAEError.backgrounded.localizedDescription))
        XCTAssertEqual(VAEError.backgrounded.localizedDescription, "アプリを離れたので止めました。もう一度作りますか？")
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        print("VAE-TEST editor stops: \(model.phase)")
    }

    @MainActor
    func waitUntilIdle(_ model: EditorModel, timeout: Double) async throws {
        let t0 = Date()
        while model.isBusy {
            if Date().timeIntervalSince(t0) > timeout {
                XCTFail("時間内に終わらなかった(\(model.status))")
                return
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    func testInterruptionAndDiskFullErrorsAreMapped() {
        let interrupted = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.operationInterrupted.rawValue)
        XCTAssertEqual(VAEError.from(interrupted) as? VAEError, .interrupted)
        let nested = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.unknown.rawValue,
                             userInfo: [NSUnderlyingErrorKey: NSError(domain: AVFoundationErrorDomain, code: AVError.Code.mediaServicesWereReset.rawValue)])
        XCTAssertEqual(VAEError.from(nested) as? VAEError, .interrupted)
        XCTAssertEqual(VAEError.from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) as? VAEError, .diskFull)
        XCTAssertEqual(VAEError.from(CancellationError()) as? VAEError, .cancelled)
        XCTAssertNil(VAEError.from(NSError(domain: "x", code: 1)) as? VAEError)
    }

    /// Vision の判定は 1 回の失敗では止めず、続けて 3 回失敗したら止める
    func testVisionFlagsAllowAFewFailures() {
        let f = VideoAnalyzer.Flags()
        f.fail("classify"); f.fail("classify")
        XCTAssertTrue(f.isOn("classify"))
        f.markUsed("classify")                                          // 成功したら数え直す
        f.fail("classify"); f.fail("classify")
        XCTAssertTrue(f.isOn("classify"))
        f.fail("classify")
        XCTAssertFalse(f.isOn("classify"))
        f.disable("featurePrint")
        XCTAssertFalse(f.isOn("featurePrint"))
    }

    /// PickedMovie は動画を一時フォルダに写す。clearCopies で消える(元のファイルは残る)
    func testPickedMovieCopiesIntoTempAndClears() throws {
        let src = dir.appendingPathComponent("orig.mov")
        try Data([1, 2, 3]).write(to: src)
        let m = try PickedMovie.copyIn(src)
        XCTAssertEqual(m.url.pathExtension, "mov")
        XCTAssertTrue(FileManager.default.fileExists(atPath: m.url.path))
        PickedMovie.clearCopies()
        XCTAssertFalse(FileManager.default.fileExists(atPath: m.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "元のファイルは消さない")
    }

    /// 「このアプリについて」: プライバシーの要点があり、プライバシーポリシーの URL はまだ無い(公開の前にオーナーが決める)か https だけ
    func testAboutInfoListsPrivacyPointsAndOnlyAnHTTPSPolicyLink() {
        XCTAssertFalse(AppInfo.privacyPoints.isEmpty)
        XCTAssertTrue(AppInfo.privacyPoints.contains { $0.contains("外部に送りません") })
        if let url = AppInfo.privacyPolicyURL { XCTAssertEqual(url.scheme, "https") }
        XCTAssertFalse(AppInfo.version.isEmpty)
    }

    // MARK: - M3 HDR(HLG)

    /// 10 bit の HLG(HDR)の HEVC 動画から、BT.709(SDR)の H.264 を書き出す。色の向き(赤・青)が保たれる
    func testHLGHEVCSourceIsExportedAsRec709() async throws {
        let url = dir.appendingPathComponent("hlg.mov")
        let ok: Bool
        do {
            ok = try await HLGVideo.write(to: url, width: 640, height: 360, seconds: 4)
        } catch {
            throw XCTSkip("このシミュレーターでは 10 bit の HEVC(HLG)を書けない(\(error))。実機で確かめる")
        }
        guard ok else { throw XCTSkip("このシミュレーターでは 10 bit の HEVC(HLG)を書けない。実機で確かめる") }
        let src = try await colorTags(url)
        print("VAE-TEST hlg source tags: \(src)")
        guard src.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) else {
            throw XCTSkip("書いた動画に HLG の印が付かなかった(\(src))。実機で確かめる")
        }
        let pipeline = EditPipeline()
        pipeline.shortSide = 360
        let out = try await pipeline.run(inputs: [EditPipeline.Input(url: url, name: "hlg", fallbackCreated: 0)], style: .vlog,
                                         workDir: dir.appendingPathComponent("hlg-job"))
        let tags = try await colorTags(out.videoURL)
        let t = min(1.5, out.render.duration / 2)
        let left = try await meanColor(out.videoURL, at: t, x: 0.1...0.3, y: 0.6...0.9)
        let right = try await meanColor(out.videoURL, at: t, x: 0.7...0.9, y: 0.6...0.9)
        print("VAE-TEST hlg export: tags \(tags), left \(left), right \(right), duration \(out.render.duration)")
        XCTAssertEqual(tags.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(tags.transfer, kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
        XCTAssertEqual(tags.matrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String)
        XCTAssertGreaterThan(left.r, left.b + 40, "左は赤のはず: \(left)")
        XCTAssertGreaterThan(right.b, right.r + 40, "右は青のはず: \(right)")
        for c in [left, right] { XCTAssertLessThan(max(c.r, c.g, c.b), 252, "白く飛んでいる: \(c)") }
    }

    /// SDR の書き出しにも BT.709 の印が付く
    func testSDRExportIsTaggedRec709() async throws {
        let inputs = try await twoClips(seconds: 4)
        let pipeline = EditPipeline()
        pipeline.shortSide = 180
        let out = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("sdr"))
        let tags = try await colorTags(out.videoURL)
        print("VAE-TEST sdr export tags: \(tags)")
        XCTAssertEqual(tags.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(tags.transfer, kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
    }

    // MARK: - m5 鏡像

    /// 左右を反転する回転の情報(前面カメラの鏡像など)を、正しく反映する
    func testMirroredTransformIsApplied() async throws {
        let url = dir.appendingPathComponent("mirror.mov")
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 320, ty: 0)
        do {
            try await SyntheticVideo.write(to: url, width: 320, height: 180, seconds: 4, pattern: .leftRedRightBlue, transform: mirror)
        } catch {
            throw XCTSkip("反転の回転の情報つきの動画を書けない(\(error))")
        }
        let mtracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let t = try await XCTUnwrap(mtracks.first).load(.preferredTransform)
        XCTAssertEqual(VAECompositor.orientation(for: t), .upMirrored)
        let pipeline = EditPipeline()
        pipeline.shortSide = 180
        let out = try await pipeline.run(inputs: [EditPipeline.Input(url: url, name: "m", fallbackCreated: 0)], style: .vlog,
                                         workDir: dir.appendingPathComponent("mirror-job"))
        let time = min(1.0, out.render.duration / 2)
        let left = try await meanColor(out.videoURL, at: time, x: 0.1...0.3, y: 0.3...0.7)
        let right = try await meanColor(out.videoURL, at: time, x: 0.7...0.9, y: 0.3...0.7)
        print("VAE-TEST mirror: left \(left), right \(right)")
        XCTAssertGreaterThan(left.b, left.r + 40, "反転して左が青: \(left)")
        XCTAssertGreaterThan(right.r, right.b + 40, "反転して右が赤: \(right)")
    }

    // MARK: - 書き出しの速さ

    /// 合成の速さの工夫(文字の無い範囲を飛ばす・色の調整は 1 回・ぼかしは縮小して)は、見た目がほぼ同じで、速さを CI のログに出す。
    /// 工夫なし → 既定 → すべての工夫 の順に 1 回ずつ書き出す。順番の影響を避けるため、逆の順は次のテストで書き出す
    /// (前は 1 つのテストで交互に 2 回ずつ = 6 回書き出し、CI で 413 秒・遅いランナーで 554 秒と 600 秒の上限に近かったので分けた。
    /// 2 つのテストの短い方の時間が、前の「best of 2」にあたる。見た目の比べ方は同じで、両方のテストで確かめる)
    func testOptimizedCompositingMatchesLegacyAndReportsSpeed() async throws {
        executionTimeAllowance = 600                                   // 決まった大きさ(640×360)で 3 回書き出して速さを測る
        try await compositingRound(order: ["none", "standard", "all"], label: "A")
    }

    /// 上と同じ比べ方を、逆の順(すべての工夫 → 既定 → 工夫なし)で書き出す
    func testOptimizedCompositingMatchesLegacyAndReportsSpeedReversed() async throws {
        executionTimeAllowance = 600
        try await compositingRound(order: ["all", "standard", "none"], label: "B")
    }

    /// 工夫なし・既定・すべての工夫 を order の順に 1 回ずつ書き出して時間を測り、工夫なしとの見た目の違いを確かめる
    func compositingRound(order: [String], label: String) async throws {
        // 横の動画と縦の動画(向きが違う方は、余白をぼかした同じ映像で埋める = ぼかしの処理が入る)
        let land = dir.appendingPathComponent("land.mov"), port = dir.appendingPathComponent("port.mov")
        try await MovieWriter.write(to: land, width: 640, height: 360, seconds: 6, fps: 15,
                                    audio: { i in Float(0.2 * sin(2 * Double.pi * 220 * Double(i) / 44100)) },
                                    draw: { ctx, _, t in Milestone2Tests.plainScene(ctx, w: 640, h: 360, t: t) })
        try await SyntheticVideo.write(to: port, width: 320, height: 180, seconds: 5, pattern: .leftRedRightBlue,
                                       transform: SyntheticVideo.portraitTransform(bufferHeight: 180))
        let analyzer = VideoAnalyzer()
        var ca = try await analyzer.analyze(url: land, idx: 0, name: "land", fallbackCreated: 0)
        let cb = try await analyzer.analyze(url: port, idx: 1, name: "port", fallbackCreated: 1)
        var words: [TranscriptWord] = []
        for (i, ch) in Array("今日は駅前のカフェに来ました。").enumerated() {
            words.append(TranscriptWord(s: 1.0 + Double(i) * 0.14, e: 1.14 + Double(i) * 0.14, w: String(ch), p: 0.9))
        }
        ca.words = words
        ca.speech = SpeechIntervals.combine(words: words, voiced: [])
        var plan = Planner.planWithMusic([ca, cb], style: .vlog)
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [ca, cb], short: 360)
        var text = VideoRenderer.TextOptions()
        text.words = [0: words]
        let sources = [0: land, 1: port]
        let all: [String: CompositingTweaks] = ["none": [], "standard": .standard,
                                                "all": [.skipIdleText, .singleColorPass, .fastBlur]]
        var secs: [String: Double] = [:]
        var outs: [String: URL] = [:]
        for name in order {
            let r = VideoRenderer()
            r.tweaks = try XCTUnwrap(all[name])
            let out = dir.appendingPathComponent("\(name).mp4")
            let t0 = Date()
            let res = try await r.render(spec: spec, plan: plan, clips: [ca, cb], sources: sources, output: out, workDir: dir, text: text)
            secs[name] = Date().timeIntervalSince(t0)
            outs[name] = out
            XCTAssertGreaterThan(res.duration, 1)
        }
        let total = spec.total
        var diffs: [Double] = []
        for name in ["standard", "all"] {
            for f in [0.2, 0.5, 0.8] {
                diffs.append(try await frameDiff(try XCTUnwrap(outs["none"]), try XCTUnwrap(outs[name]), at: total * f))
            }
        }
        let report = ["none", "standard", "all"].map { String(format: "%@ %.1f s", $0, secs[$0] ?? -1) }.joined(separator: ", ")
        print(String(format: "VAE-TEST export speed (order %@: %@): %@; %.1f s of video, %ldx%ld, segments %ld, frame diff vs none %@",
                     label, order.joined(separator: " → "), report, total, spec.width, spec.height, spec.segments.count,
                     diffs.map { String(format: "%.2f", $0) }.joined(separator: "/")))
        for d in diffs { XCTAssertLessThan(d, 8, "速い形の見た目が前と違いすぎる") }
    }
}
