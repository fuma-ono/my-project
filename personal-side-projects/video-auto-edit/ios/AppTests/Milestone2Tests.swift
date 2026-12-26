import AVFoundation
import CoreMedia
import VAECore
import XCTest
@testable import AIVideoEdit

/// マイルストーン2: 会話(端末内)・字幕と冒頭のタイトルの焼き込み・Vision の特徴量・サンプル動画・長い動画
final class Milestone2Tests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-m2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 白の無い、落ち着いた色の場面(白い文字を数えるため)。細かい格子で鮮明さ、横に動く帯で動きを出す
    static func plainScene(_ ctx: CGContext, w: Double, h: Double, t: Double, seed: Int = 0) {
        let base: [(Double, Double, Double)] = [(0.20, 0.30, 0.60), (0.30, 0.60, 0.20), (0.60, 0.25, 0.20)]
        let c = base[seed % base.count]
        ctx.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: c.0 * 0.8, green: c.1 * 0.8, blue: c.2 * 0.8, alpha: 1))
        var y = 0.0
        while y < h {
            var x = (Int(y / 6) % 2 == 0) ? 0.0 : 6.0
            while x < w {
                ctx.fill(CGRect(x: x, y: y, width: 6, height: 6))
                x += 12
            }
            y += 6
        }
        ctx.setFillColor(CGColor(srgbRed: 0.55, green: 0.45, blue: 0.3, alpha: 1))
        ctx.fill(CGRect(x: (t * 40).truncatingRemainder(dividingBy: w), y: h * 0.3, width: w * 0.15, height: h * 0.2))
    }

    /// 画像の範囲(左上が原点、割合)の中の、白に近い画素の数
    func whitePixels(_ url: URL, at t: Double, x: ClosedRange<Double>, y: ClosedRange<Double>) async throws -> Int {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        var n = 0
        for yy in Int(Double(px.height) * y.lowerBound)..<Int(Double(px.height) * y.upperBound) {
            for xx in Int(Double(px.width) * x.lowerBound)..<Int(Double(px.width) * x.upperBound) {
                let i = (yy * px.width + xx) * 4
                if px.bytes[i] > 200 && px.bytes[i + 1] > 200 && px.bytes[i + 2] > 200 { n += 1 }
            }
        }
        return n
    }

    func testOverlayFades() {
        let o = TextOverlay(image: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)), start: 1, end: 3,
                            fadeIn: 0.5, fadeOut: 0.5)
        XCTAssertEqual(o.alpha(at: 0.9), 0)
        XCTAssertEqual(o.alpha(at: 1.25), 0.5, accuracy: 1e-6)
        XCTAssertEqual(o.alpha(at: 2), 1)
        XCTAssertEqual(o.alpha(at: 3), 0)
    }

    /// 字幕と冒頭の日付タイトルが、映像に焼き込まれる(音声認識の結果の代わりに、決まった語を渡す)
    func testSubtitlesAndDateTitleAreBurnedIn() async throws {
        let url = dir.appendingPathComponent("talk.mov")
        try await MovieWriter.write(to: url, width: 640, height: 360, seconds: 8, fps: 15, creationDate: "2026-11-01T14:29:29+0900",
                                    audio: { i in Float(0.2 * sin(2 * Double.pi * 220 * Double(i) / 44100)) },
                                    draw: { ctx, _, t in Self.plainScene(ctx, w: 640, h: 360, t: t) })
        let analyzer = VideoAnalyzer()
        var clip = try await analyzer.analyze(url: url, idx: 0, name: "talk", fallbackCreated: 0)
        XCTAssertEqual(clip.captureDate, "2026-11-01", "撮影日はメタデータ(com.apple.quicktime.creationdate)から")
        var words: [TranscriptWord] = []
        for (i, ch) in Array("えっと、今日は駅前のカフェに来ました。").enumerated() {
            words.append(TranscriptWord(s: 1.0 + Double(i) * 0.14, e: 1.14 + Double(i) * 0.14, w: String(ch), p: 0.9))
        }
        clip.words = words
        clip.speech = SpeechIntervals.combine(words: words, voiced: [])
        var plan = Planner.planWithMusic([clip], style: .vlog)
        XCTAssertFalse(plan.segments.isEmpty)
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [clip], short: 360)
        var text = VideoRenderer.TextOptions()
        text.words = [0: words]
        text.title = TitlePlanner.plan(clips: [clip], segments: plan.segments, style: "vlog")
        XCTAssertEqual(text.title?.main, "2026.11.01")
        XCTAssertEqual(text.title?.sub, "SUN")
        let out = dir.appendingPathComponent("talk-out.mp4")
        let r = try await VideoRenderer().render(spec: spec, plan: plan, clips: [clip], sources: [0: url], output: out, workDir: dir, text: text)
        XCTAssertGreaterThan(r.subtitleCount, 0)
        XCTAssertEqual(r.title, "2026.11.01 SUN")
        // 字幕が出ている時刻: 「駅」の声(元の動画の 1.0 + 0.14 × 8 秒)が入っている区間の、完成動画の中の時刻
        let src = 1.0 + 0.14 * 8
        let i = try XCTUnwrap(spec.segments.firstIndex { $0.start <= src && src < $0.start + $0.dur }, "会話の区間が使われていない")
        let tSub = spec.starts[i] + (src - spec.segments[i].start)
        let subWhite = try await whitePixels(out, at: tSub, x: 0.35...0.65, y: 0.80...0.95)
        let (s0, s1) = TitlePlanner.span(style: "vlog", total: r.duration)
        let titleWhite = try await whitePixels(out, at: (s0 + s1) / 2, x: 0.06...0.35, y: 0.62...0.78)
        let lateWhite = try await whitePixels(out, at: max(s1 + 0.3, r.duration - 0.8), x: 0.06...0.35, y: 0.62...0.78)
        print("VAE-TEST burn-in: subtitles \(r.subtitleCount) (\(r.subtitleStats)), white px subtitle \(subWhite) at \(tSub) s, " +
              "title \(titleWhite), after title \(lateWhite), duration \(r.duration)")
        XCTAssertGreaterThan(subWhite, 40, "字幕の白い文字が見つからない")
        XCTAssertGreaterThan(titleWhite, 40, "タイトルの白い文字が見つからない")
        XCTAssertLessThan(lateWhite, titleWhite / 4, "タイトルは冒頭だけ")
    }

    /// 「サンプル動画で試す」: コードで描いた動画 3 本から、撮影日のタイトルつきの動画ができる
    func testSampleVideosMakeAFinishedVideo() async throws {
        // 解析と書き出しを通しで 1 回(遅いランナーでは 4 分を越えたことがある: run 51885700443 の 1 回目)
        executionTimeAllowance = 480
        let made = try await SampleVideoMaker.make(in: dir.appendingPathComponent("samples"), width: 480, height: 270, seconds: 5)
        XCTAssertEqual(made.count, 3)
        let pipeline = EditPipeline()
        // 書き出しは短辺 180(前は 360。サンプルの中身・解析・計画は同じで、確かめるのは 3 本とも使う・タイトル・動画ができること。
        // 書き出しの大きさは確かめないので小さくして速くする)
        pipeline.shortSide = 180
        let t0 = 1_700_000_000.0
        let inputs = made.enumerated().map { EditPipeline.Input(url: $0.element.0, name: $0.element.1, fallbackCreated: t0 + Double($0.offset)) }
        let out = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("job"))
        XCTAssertEqual(Set(out.plan.segments.map { $0.clip }).count, 3, "3 本とも使えるはず: \(out.plan.rejected.map { $0.reason })")
        XCTAssertTrue(out.plan.clipsExcludedUnusable.isEmpty)
        XCTAssertNotNil(out.render.title, "サンプルには撮影日のメタデータを入れてある")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.videoURL.path))
        let tracks = try await AVURLAsset(url: out.videoURL).loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1, "できあがりの動画に映像がある")
        let dur = try await AVURLAsset(url: out.videoURL).load(.duration).seconds
        XCTAssertEqual(dur, out.render.duration, accuracy: 0.2, "できあがりの動画の長さ")
        print("VAE-TEST samples: \(out.plan.segments.count) segments, \(out.render.duration) s, title \(out.render.title ?? "-"), " +
              "speech notes \(out.speechNotes), features \(out.featuresUsed), analyze \(out.analyzeSeconds) s, render \(out.renderSeconds) s")
    }

    /// Vision の特徴量(VNGenerateImageFeaturePrint)で、同じ場面は近く、違う場面は遠い
    func testFeaturePrintSeparatesScenes() async throws {
        let a = dir.appendingPathComponent("fa.mov"), b = dir.appendingPathComponent("fb.mov")
        try await MovieWriter.write(to: a, width: 480, height: 270, seconds: 4, fps: 15) { ctx, _, t in
            SampleVideoMaker.draw(.park, ctx, w: 480, h: 270, t: t)
        }
        print("VAE-TEST featureprint: wrote clip a")
        try await MovieWriter.write(to: b, width: 480, height: 270, seconds: 4, fps: 15) { ctx, _, t in
            SampleVideoMaker.draw(.nightCity, ctx, w: 480, h: 270, t: t)
        }
        print("VAE-TEST featureprint: wrote 2 clips")
        let analyzer = VideoAnalyzer()
        let ca = try await analyzer.analyze(url: a, idx: 0, name: "a", fallbackCreated: 0)
        print("VAE-TEST featureprint: analyzed clip a (\(ca.frames.count) frames)")
        let cb = try await analyzer.analyze(url: b, idx: 1, name: "b", fallbackCreated: 1)
        guard analyzer.featuresUsed, !ca.features.isEmpty, !cb.features.isEmpty else {
            throw XCTSkip("このシミュレーターでは VNGenerateImageFeaturePrintRequest が画像の違いを表さない(featurePrintDistinguishes = \(VideoAnalyzer.featurePrintDistinguishes))。色の特徴で代用する")
        }
        XCTAssertEqual(ca.features.count, ca.frames.count)
        func dot(_ x: [Double], _ y: [Double]) -> Double { zip(x, y).reduce(0) { $0 + $1.0 * $1.1 } }
        for f in ca.features { XCTAssertEqual(dot(f, f), 1, accuracy: 1e-6) }
        let same = dot(ca.features[0], ca.features[ca.features.count - 1])
        let diff = dot(ca.features[0], cb.features[0])
        print("VAE-TEST featureprint: dim \(ca.features[0].count), same scene cos \(same), different scene cos \(diff)")
        XCTAssertGreaterThan(same, diff)
        XCTAssertGreaterThan(same, Planner.featureDupSim, "同じ場面(少し動くだけ)は「ほぼ同じ」とみなされるはず")
    }

    /// 合成音声(端末の読み上げ)を、日本語の会話として見つける。読み上げの声が無いシミュレーターでは確かめられない
    static func synthesizedSpeech(_ text: String) async -> (samples: [Float], rate: Double)? {
        guard let voice = AVSpeechSynthesisVoice(language: "ja-JP") else { return nil }
        let synth = AVSpeechSynthesizer()
        let utt = AVSpeechUtterance(string: text)
        utt.voice = voice
        let box = MovieWriter.Box<([Float], Double)>(([], 0))
        let done = MovieWriter.Box(false)
        let result = await withCheckedContinuation { (c: CheckedContinuation<(samples: [Float], rate: Double)?, Never>) in
            synth.write(utt) { buf in
                guard let pcm = buf as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if !done.value {
                        done.value = true
                        let v = box.value
                        c.resume(returning: v.0.isEmpty ? nil : (samples: v.0, rate: v.1))
                    }
                    return
                }
                var v = box.value
                v.1 = pcm.format.sampleRate
                let n = Int(pcm.frameLength)
                if let f = pcm.floatChannelData {
                    v.0 += (0..<n).map { f[0][$0] }
                } else if let s = pcm.int16ChannelData {
                    v.0 += (0..<n).map { Float(s[0][$0]) / 32768 }
                }
                box.value = v
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                if !done.value {
                    done.value = true
                    c.resume(returning: nil)
                }
            }
        }
        withExtendedLifetime(synth) {}
        return result
    }

    func speechMovie() async throws -> URL? {
        guard let voice = await Self.synthesizedSpeech("今日は駅前の新しいカフェに来ました。とても明るくて、気持ちのいいお店です。") else {
            return nil
        }
        let url = dir.appendingPathComponent("voice.mov")
        let lead = 1.5
        let secs = lead + Double(voice.samples.count) / voice.rate + 1.5
        let samples = voice.samples, rate = voice.rate
        try await MovieWriter.write(to: url, width: 320, height: 180, seconds: secs, fps: 10,
                                    audio: { i in
                                        let t = Double(i) / 44100 - lead
                                        let k = Int(t * rate)
                                        return k >= 0 && k < samples.count ? samples[k] * 0.8 : 0
                                    },
                                    draw: { ctx, _, t in Self.plainScene(ctx, w: 320, h: 180, t: t, seed: 1) })
        return url
    }

    /// 音の分類(SoundAnalysis、許可は不要)で会話の区間を見つける
    func testSoundClassifierFindsSyntheticSpeech() async throws {
        guard let url = try await speechMovie() else {
            throw XCTSkip("このシミュレーターには日本語の読み上げの声が無く、会話の音声を作れない")
        }
        let det = SpeechDetector()
        det.recognize = false
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        let r = await det.analyze(asset: asset, duration: dur, workDir: dir)
        guard r.classified else { throw XCTSkip("このシミュレーターでは SoundAnalysis の分類が使えない") }
        print("VAE-TEST sound classifier speech spans: \(r.speech) (duration \(dur))")
        XCTAssertFalse(r.speech.isEmpty, "合成音声の会話が見つからない")
        if let first = r.speech.first { XCTAssertGreaterThan(first[0], 0.8, "会話の前の無音は会話ではない") }
    }

    /// 端末内の日本語の音声認識(requiresOnDeviceRecognition)。CI のシミュレーターには端末内モデルも許可も無いことが多い
    func testOnDeviceRecognitionTranscribesJapanese() async throws {
        guard SpeechDetector.onDeviceAvailable else { throw XCTSkip("このシミュレーターには日本語の端末内音声認識のモデルが無い") }
        guard SpeechDetector.authorized else { throw XCTSkip("音声認識の許可が無い(シミュレーターのテストでは許可の画面に答えられない)") }
        guard let url = try await speechMovie() else { throw XCTSkip("日本語の読み上げの声が無い") }
        let r = await SpeechDetector().analyze(asset: AVURLAsset(url: url), duration: 10, workDir: dir)
        XCTAssertTrue(r.recognized)
        XCTAssertFalse(r.words.isEmpty)
        print("VAE-TEST on-device ASR: \(r.words.map { $0.w }.joined())")
    }

    func testSpeechRecognitionIsOnDeviceOnly() {
        // 端末内のモデルが無いときは、サーバーで認識せずに「使えない」と知らせる(音声を外に送らない)
        if !SpeechDetector.onDeviceAvailable {
            XCTAssertNotNil(SpeechDetector.unavailableReason())
        }
        print("VAE-TEST speech: onDeviceAvailable=\(SpeechDetector.onDeviceAvailable) authorized=\(SpeechDetector.authorized)")
    }

    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    /// 長い動画(90 秒)を解析しても、フレームの数が正しく、メモリが増えすぎない
    func testLongClipAnalysisStaysBounded() async throws {
        // 90 秒の長い動画の解析そのものを確かめる(短くできない)。CI で 94 秒、遅いランナーで 179 秒かかった
        executionTimeAllowance = 480
        let url = dir.appendingPathComponent("long.mov")
        try await MovieWriter.write(to: url, width: 640, height: 360, seconds: 90, fps: 10,
                                    audio: { i in Float(0.1 * sin(2 * Double.pi * 330 * Double(i) / 44100)) },
                                    draw: { ctx, f, t in Self.plainScene(ctx, w: 640, h: 360, t: t, seed: (f / 150) % 3) })
        let before = Self.residentMB()
        let t0 = Date()
        let analyzer = VideoAnalyzer()
        analyzer.speechDetector = SpeechDetector()
        analyzer.workDir = dir
        let clip = try await analyzer.analyze(url: url, idx: 0, name: "long", fallbackCreated: 0)
        let secs = Date().timeIntervalSince(t0)
        let after = Self.residentMB()
        print("VAE-TEST long clip: \(clip.frames.count) frames in \(secs) s, resident \(before) → \(after) MB, " +
              "shots \(clip.shots.count), features \(clip.features.count)")
        XCTAssertEqual(clip.frames.count, 180)
        XCTAssertEqual(clip.emb.count, 180)
        XCTAssertGreaterThan(clip.shots.count, 1, "色の違う場面に分かれるはず")
        XCTAssertGreaterThan(clip.frames.map { $0.loud }.max() ?? -120, -40)
        if before > 0 && after > 0 { XCTAssertLessThan(after - before, 400, "解析でメモリが増えすぎ") }
    }
}
