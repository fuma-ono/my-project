import AVFoundation
import CoreImage
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// 速さの測定(段階ごとの時間)。決まった場面(サンプルの景色 3 本 + 縦の動画 1 本、字幕・タイトルあり、短辺 360)で、
/// 前からの合成(`CompositingTweaks.legacy`、BGM・字幕の画像も順番どおり)と速い合成(`.fast` = 既定)を **同じ run の中で** 書き出して比べ、
/// できあがりが同じ(画素の差・長さ・音)であることを確かめる。CI のランナーの速さは run ごとに 2 倍ほど違うので、
/// 比べるのは同じテストの中の比(前の形 / 速い形)。ログの行は「VAE-PERF」で始まる。
/// CI では、ふつうの Debug のテストのほかに、Release(最適化あり)でこのクラスだけを動かす(実機のアプリは Release)
final class PerformanceBenchmarkTests: XCTestCase {
    static var configuration: String {
        #if DEBUG
        return "Debug"
        #else
        return "Release"
        #endif
    }

    /// 決まった場面(解析まで済ませたもの)。テストの間で使い回す(解析を何度もしないため)
    struct Scenario: Sendable {
        var clips: [ClipAnalysis]
        var sources: [Int: URL]
        var plan: EditPlan
        var spec: RenderPlanner.Spec
        var text: VideoRenderer.TextOptions
    }

    actor Store {
        var scenario: Scenario?
        func get() -> Scenario? { scenario }
        func set(_ s: Scenario) { scenario = s }
    }

    static let store = Store()
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("vae-perf-\(UUID().uuidString)", isDirectory: true)

    override class func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    override func tearDown() async throws {
        PerfStats.shared.enabled = false
        PerfStats.shared.reset()
    }

    static func log(_ s: String) {
        for line in s.split(separator: "\n") { print("VAE-PERF [\(configuration)] \(line)") }
    }

    // MARK: - 決まった場面

    func scenario() async throws -> Scenario {
        if let s = await Self.store.get() { return s }
        let dir = Self.root.appendingPathComponent("clips", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let made = try await SampleVideoMaker.make(in: dir.appendingPathComponent("samples"), width: 640, height: 360, seconds: 5)
        let port = dir.appendingPathComponent("portrait.mov")
        try await SyntheticVideo.write(to: port, width: 480, height: 270, seconds: 4, pattern: .scene(seed: 2),
                                       transform: SyntheticVideo.portraitTransform(bufferHeight: 270), toneHz: 440)
        let urls = made.map { $0.0 } + [port]

        let perf = PerfStats.shared
        perf.reset()
        perf.enabled = true
        let analyzer = VideoAnalyzer()
        let det = SpeechDetector()
        det.recognize = true
        analyzer.speechDetector = det
        analyzer.workDir = dir
        var clips: [ClipAnalysis] = []
        var sources: [Int: URL] = [:]
        let t0 = Date()
        var perClip: [String] = []
        for (i, u) in urls.enumerated() {
            let c0 = Date()
            let c = try await analyzer.analyze(url: u, idx: i, name: "clip\(i)", fallbackCreated: 1_700_000_000 + Double(i))
            perClip.append(String(format: "clip%ld %.2f s (%.1f s of video, %ld frames)", i, Date().timeIntervalSince(c0),
                                  c.duration, c.frames.count))
            clips.append(c)
            sources[i] = u
        }
        let analyzeWall = Date().timeIntervalSince(t0)
        // 撮影日は作った時刻(サンプルは今 −1.5 時間〜、縦の動画は書いた時刻)なので、日付をまたぐ時刻に走ると
        // タイトルが「2026.12.31 – 2027.01.01」のように長くなり、legacy と fast の差が 0.51 → 1.66 に変わる(2027-01-01 に落ちた)。
        // 比べたいのは合成のしかたの違いだけなので、撮影日を決めた日にそろえる
        for i in clips.indices { clips[i].captureDate = "2026-12-31" }
        // 字幕(決まった語。CI のシミュレーターでは端末内の日本語の音声認識が使えないため)
        var words: [TranscriptWord] = []
        for (i, ch) in Array("今日は海に来ました。風が気持ちいいです。").enumerated() {
            words.append(TranscriptWord(s: 0.6 + Double(i) * 0.15, e: 0.75 + Double(i) * 0.15, w: String(ch), p: 0.9))
        }
        clips[0].words = words
        clips[0].speech = SpeechIntervals.combine(words: words, voiced: [])
        let planTok = perf.begin("plan")
        var plan = Planner.planWithMusic(clips, style: .vlog)
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: 360)
        perf.end(planTok)
        var text = VideoRenderer.TextOptions()
        text.words = [0: words]
        text.title = TitlePlanner.plan(clips: clips, segments: plan.segments, style: EditStyle.vlog.id)
        Self.log(String(format: "analysis: %.2f s for %ld clips (%@)", analyzeWall, urls.count, perClip.joined(separator: ", ")))
        Self.log(perf.report())
        Self.log(String(format: "plan: %ld segments, %.2f s, %ldx%ld, clips used %@", spec.segments.count, spec.total, spec.width,
                        spec.height, Set(spec.segments.map { $0.clip }).sorted().map(String.init).joined(separator: ",")))
        perf.enabled = false
        let s = Scenario(clips: clips, sources: sources, plan: plan, spec: spec, text: text)
        await Self.store.set(s)
        return s
    }

    // MARK: - 書き出し

    struct ExportRun {
        var name: String
        var url: URL
        var seconds: Double
        var stats: [String: PerfStats.Entry]
        var inflightPeak: Int
        var result: VideoRenderer.Result
    }

    func export(_ sc: Scenario, tweaks: CompositingTweaks, name: String, parallelPrep: Bool = true) async throws -> ExportRun {
        let perf = PerfStats.shared
        perf.reset()
        perf.enabled = true
        defer { perf.enabled = false }
        let r = VideoRenderer()
        r.tweaks = tweaks
        r.parallelPrep = parallelPrep
        let work = Self.root.appendingPathComponent("work-\(name)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let out = work.appendingPathComponent("\(name).mp4")
        let t0 = Date()
        let res = try await r.render(spec: sc.spec, plan: sc.plan, clips: sc.clips, sources: sc.sources, output: out, workDir: work,
                                     text: sc.text)
        let secs = Date().timeIntervalSince(t0)
        return ExportRun(name: name, url: out, seconds: secs, stats: perf.snapshot(), inflightPeak: perf.peak("export.compose.inflight"),
                         result: res)
    }

    /// 書き出しの段階の表(前の形と速い形を並べ、比 = 前 / 速い)
    static func table(_ runs: [ExportRun], frames: Int) -> String {
        let keys = ["render.loadSources", "render.audio.readPCM", "render.audio.musicSynth", "render.audio.musicWait",
                    "render.audio.mixAndLoudness", "render.audio.writeCAF", "render.textImages", "render.textWait",
                    "render.exportSession", "export.compose.frame",
                    "export.compose.render", "export.compose.queueWait"]
        var lines = ["stage | " + runs.map { $0.name }.joined(separator: " | ")]
        for k in keys {
            let cells = runs.map { r -> String in
                guard let e = r.stats[k] else { return "-" }
                return e.count > 1 ? String(format: "%.2f s (%ld, avg %.1f ms)", e.total, e.count, e.total / Double(e.count) * 1000)
                                   : String(format: "%.2f s", e.total)
            }
            lines.append(k + " | " + cells.joined(separator: " | "))
        }
        lines.append("total wall | " + runs.map { String(format: "%.2f s (%.1f ms/frame)", $0.seconds, $0.seconds / Double(max(1, frames)) * 1000) }
            .joined(separator: " | "))
        lines.append("compose in flight (peak) | " + runs.map { "\($0.inflightPeak)" }.joined(separator: " | "))
        lines.append("buffers (source iosurface/plain, output iosurface/plain) | " + runs.map { r in
            ["export.buffer.source.iosurface", "export.buffer.source.plain", "export.buffer.output.iosurface", "export.buffer.output.plain"]
                .map { "\(r.stats[$0]?.count ?? 0)" }.joined(separator: "/")
        }.joined(separator: " | "))
        return lines.joined(separator: "\n")
    }

    /// 2 本の動画の同じ時刻のコマの、画素の差の平均(0〜255)
    static func frameDiff(_ a: URL, _ b: URL, at t: Double) async throws -> Double {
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
        return s / Double(max(1, min(x.count, y.count) * 3 / 4))
    }

    /// 2 本の動画の音の違い(差の RMS の dBFS と、いちばん大きな差)
    static func audioDiff(_ a: URL, _ b: URL) async throws -> (rmsDB: Double, maxAbs: Double, lengths: (Int, Int)) {
        let x = try await MediaIO.readPCM(asset: AVURLAsset(url: a), start: 0, duration: nil, sampleRate: 48000, channels: 2) ?? []
        let y = try await MediaIO.readPCM(asset: AVURLAsset(url: b), start: 0, duration: nil, sampleRate: 48000, channels: 2) ?? []
        let n = min(x.count, y.count)
        var acc = 0.0, mx = 0.0
        for i in 0..<n {
            let d = Double(x[i]) - Double(y[i])
            acc += d * d
            mx = max(mx, abs(d))
        }
        return (10 * log10(acc / Double(max(1, n)) + 1e-20), mx, (x.count, y.count))
    }

    /// できあがりが同じか(長さ・コマの画素・音)を確かめ、差をログに出す。maxDiff はコマの画素の差の平均の上限
    func assertSameOutput(_ a: ExportRun, _ b: ExportRun, maxDiff: Double) async throws -> [Double] {
        XCTAssertEqual(a.result.duration, b.result.duration, accuracy: 1e-6, "設計図の長さが同じ")
        let da = try await AVURLAsset(url: a.url).load(.duration).seconds
        let db = try await AVURLAsset(url: b.url).load(.duration).seconds
        XCTAssertEqual(da, db, accuracy: 1.0 / 30 + 1e-3, "できあがりの長さが同じ")
        var diffs: [Double] = []
        for f in [0.05, 0.25, 0.45, 0.65, 0.85, 0.97] {
            diffs.append(try await Self.frameDiff(a.url, b.url, at: a.result.duration * f))
        }
        let audio = try await Self.audioDiff(a.url, b.url)
        Self.log(String(format: "equivalence %@ vs %@: duration %.3f / %.3f s, frame diff %@, audio diff rms %.1f dBFS max %.5f, samples %ld / %ld",
                        a.name, b.name, da, db, diffs.map { String(format: "%.2f", $0) }.joined(separator: "/"), audio.rmsDB,
                        audio.maxAbs, audio.lengths.0, audio.lengths.1))
        for d in diffs { XCTAssertLessThan(d, maxDiff, "\(b.name) の見た目が \(a.name) と違いすぎる") }
        // 音の作り方は合成の工夫で変わらない(同じ PCM を AAC にしたもの。AAC の符号化のわずかな違いだけを許す)
        XCTAssertLessThan(audio.rmsDB, -40, "音が同じ")
        XCTAssertEqual(Double(audio.lengths.0), Double(audio.lengths.1), accuracy: 4096, "音の長さが同じ")
        return diffs
    }

    /// 解析: コマを取り出してから調べる(前の形)と、次のコマを先に取り出しながら調べる(overlapDecode)で、
    /// 結果がまったく同じことを確かめ、時間を比べる(前 → 新 → 新 → 前 の順)
    func test0_AnalysisOverlapMatchesSequential() async throws {
        executionTimeAllowance = 600
        let sc = try await scenario()
        let urls = sc.sources.keys.sorted().compactMap { sc.sources[$0] }
        func run(_ overlap: Bool) async throws -> (secs: Double, clips: [ClipAnalysis], stats: [String: PerfStats.Entry]) {
            let perf = PerfStats.shared
            perf.reset()
            perf.enabled = true
            defer { perf.enabled = false }
            let analyzer = VideoAnalyzer()
            analyzer.overlapDecode = overlap
            let det = SpeechDetector()
            det.recognize = true
            analyzer.speechDetector = det
            analyzer.workDir = Self.root
            let t0 = Date()
            var out: [ClipAnalysis] = []
            for (i, u) in urls.enumerated() {
                out.append(try await analyzer.analyze(url: u, idx: i, name: "clip\(i)", fallbackCreated: 1_700_000_000 + Double(i)))
            }
            return (Date().timeIntervalSince(t0), out, perf.snapshot())
        }
        let a1 = try await run(false), b1 = try await run(true), b2 = try await run(true), a2 = try await run(false)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        for (x, y) in [(a1, b1), (a1, b2), (a1, a2)] {
            for (cx, cy) in zip(x.clips, y.clips) {
                let same = try enc.encode(cx) == enc.encode(cy)
                if !same {
                    let pixelSame = cx.frames.map { [$0.t, $0.sharp, $0.bright, $0.sat, $0.motion] } == cy.frames.map { [$0.t, $0.sharp, $0.bright, $0.sat, $0.motion] }
                    Self.log("analysis differs for \(cx.name): pixel metrics same \(pixelSame), emb same \(cx.emb == cy.emb), faces same \(cx.frames.map { $0.faces } == cy.frames.map { $0.faces })")
                }
                XCTAssertTrue(same, "解析の結果が同じ(\(cx.name))")
            }
        }
        func stage(_ r: (secs: Double, clips: [ClipAnalysis], stats: [String: PerfStats.Entry]), _ k: String) -> String {
            String(format: "%.2f", r.stats[k]?.total ?? 0)
        }
        var lines = ["analysis stage | sequential (1st) | overlap (1st) | overlap (2nd) | sequential (2nd)"]
        for k in ["analyze.open", "analyze.decodeFrames", "analyze.vision", "analyze.aesthetics", "analyze.metrics", "analyze.loudness",
                  "analyze.speech.exportMono", "analyze.speech.classify", "analyze.speech.recognize", "analyze.shots"] {
            lines.append("\(k) | " + [a1, b1, b2, a2].map { stage($0, k) }.joined(separator: " | "))
        }
        lines.append("total wall | " + [a1, b1, b2, a2].map { String(format: "%.2f s", $0.secs) }.joined(separator: " | "))
        lines.append(String(format: "analysis ratio sequential/overlap %.2f (best of 2: %.2f / %.2f)", (a1.secs + a2.secs) / (b1.secs + b2.secs),
                            min(a1.secs, a2.secs), min(b1.secs, b2.secs)))
        Self.log(lines.joined(separator: "\n"))
    }

    /// 前からの形 → 速い形 の順に書き出す(段階ごとの時間を表にし、できあがりが同じことを確かめる)
    func test1_ExportLegacyThenFast() async throws {
        executionTimeAllowance = 600
        let sc = try await scenario()
        let legacy = try await export(sc, tweaks: .legacy, name: "legacy", parallelPrep: false)
        let fast = try await export(sc, tweaks: .fast, name: "fast")
        let frames = Int((sc.spec.total * 30).rounded())
        Self.log("export order legacy → fast (\(frames) frames, \(sc.spec.width)x\(sc.spec.height), SharedCIContext metal \(SharedCIContext.shared.usesMetal), lanes \(CompositorLanes.count))")
        Self.log(Self.table([legacy, fast], frames: frames))
        Self.log(String(format: "export ratio legacy/fast %.2f", legacy.seconds / fast.seconds))
        _ = try await assertSameOutput(legacy, fast, maxDiff: 1.0)
        XCTAssertGreaterThan(legacy.result.subtitleCount, 0, "決まった場面には字幕がある")
    }

    /// 逆の順(速い形 → 前からの形)。順番の影響(温まり・キャッシュ)を除くため
    func test2_ExportFastThenLegacy() async throws {
        executionTimeAllowance = 600
        let sc = try await scenario()
        let fast = try await export(sc, tweaks: .fast, name: "fast")
        let legacy = try await export(sc, tweaks: .legacy, name: "legacy", parallelPrep: false)
        let frames = Int((sc.spec.total * 30).rounded())
        Self.log("export order fast → legacy (\(frames) frames)")
        Self.log(Self.table([legacy, fast], frames: frames))
        Self.log(String(format: "export ratio legacy/fast %.2f", legacy.seconds / fast.seconds))
        _ = try await assertSameOutput(legacy, fast, maxDiff: 1.0)
    }

    /// 速い形から IOSurface の受け渡し(surfaceBuffers)だけを外したものと比べる(その工夫だけの効き目を測る)
    func test3_ExportSurfaceBuffersEffect() async throws {
        executionTimeAllowance = 600
        let sc = try await scenario()
        let noSurface = try await export(sc, tweaks: CompositingTweaks.fast.subtracting(.surfaceBuffers), name: "fast-surface")
        let fast = try await export(sc, tweaks: .fast, name: "fast")
        let frames = Int((sc.spec.total * 30).rounded())
        Self.log("export order fast-surface → fast (\(frames) frames)")
        Self.log(Self.table([noSurface, fast], frames: frames))
        Self.log(String(format: "export ratio (fast-surface)/fast %.2f", noSurface.seconds / fast.seconds))
        _ = try await assertSameOutput(noSurface, fast, maxDiff: 1.0)
    }

    // MARK: - 合成の 1 コマの手間(1920×1080)

    static func pixelBuffer(width: Int, height: Int, draw: (CGContext, Int, Double) -> Void) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                                    kCVPixelBufferCGImageCompatibilityKey as String: true,
                                    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard let pb else { return nil }
        MovieWriter.render(pb, frame: 30, t: 1.0, draw: draw)
        return pb
    }

    static func layer(start: Double = 0, dur: Double = 4, tail: Double = 0, gamma: Double = 1, kenBurns: Bool = false,
                      cropX: Double? = nil) -> LayerSpec {
        LayerSpec(trackID: 1, index: 0, start: start, dur: dur, tail: tail, orientation: .up, gamma: gamma, cropX: cropX,
                  kenBurns: kenBurns, fadeIn: 0, fadeOut: 0)
    }

    /// 1 コマを n 回描いた 1 回あたりの時間(ミリ秒)。最初の 1 回(温まり)は別に返す
    static func timeRender(_ ctx: CIContext, _ make: () -> CIImage, into out: CVPixelBuffer, n: Int) -> (first: Double, avg: Double) {
        let canvas = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(out), height: CVPixelBufferGetHeight(out))
        let a = Date()
        ctx.render(make(), to: out, bounds: canvas, colorSpace: VAECompositor.colorSpace)
        let first = Date().timeIntervalSince(a) * 1000
        let b = Date()
        for _ in 0..<n { ctx.render(make(), to: out, bounds: canvas, colorSpace: VAECompositor.colorSpace) }
        return (first, Date().timeIntervalSince(b) * 1000 / Double(n))
    }

    static func newLegacyContext() -> CIContext {
        if MTLCreateSystemDefaultDevice() != nil { return CIContext(options: [.cacheIntermediates: false]) }
        return CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    }

    /// 合成の部品ごとの 1 コマの手間(1920×1080 の書き出し)と、書き出しの前の準備(文字の画像・BGM)の手間
    func test4_CompositorOperationCosts() async throws {
        executionTimeAllowance = 600
        let w = 1920, h = 1080
        let land = try XCTUnwrap(Self.pixelBuffer(width: w, height: h) { ctx, _, t in
            SampleVideoMaker.draw(.park, ctx, w: Double(w), h: Double(h), t: t)
        })
        let port = try XCTUnwrap(Self.pixelBuffer(width: 1080, height: 1920) { ctx, _, t in
            SampleVideoMaker.draw(.seaSunset, ctx, w: 1080, h: 1920, t: t)
        })
        let out = try XCTUnwrap(Self.pixelBuffer(width: w, height: h) { _, _, _ in })
        let size = CGSize(width: w, height: h)
        let canvas = CGRect(origin: .zero, size: size)
        let landImg = CIImage(cvPixelBuffer: land), portImg = CIImage(cvPixelBuffer: port)
        let fs = VideoRenderer.subtitleFontSize(width: w, height: h)
        let ev = SubtitleEvent(s: 0, e: 10, lines: ["今日は駅前のカフェに来ました", "とても混んでいます"])
        let sub = try XCTUnwrap(TextRenderer.subtitleOverlays([ev], width: w, height: h, fontSize: fs).first)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let n = 8

        // 1 書き出しごとの CIContext の作り直し(前の形)の手間: 作る + 最初の 1 コマ
        let c0 = Date()
        let fresh = Self.newLegacyContext()
        let created = Date().timeIntervalSince(c0) * 1000
        let warm = Self.timeRender(fresh, { VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size) }, into: out, n: 1)
        let shared = SharedCIContext.shared.context
        _ = Self.timeRender(shared, { landImg }, into: out, n: 1)

        typealias Case = (String, CIContext, () -> CIImage)
        let tweaksCached: CompositingTweaks = [.cachedStatics]
        let cases: [Case] = [
            ("a source only (BGRA 1080p, color convert)", fresh, { landImg }),
            ("b layer: scale + saturation/contrast", fresh, { VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size) }),
            ("c b + gamma 1.25", fresh, { VAECompositor.layerImage(Self.layer(gamma: 1.25), source: landImg, t: 1, canvas: size) }),
            ("d b + Ken Burns zoom", fresh, { VAECompositor.layerImage(Self.layer(kenBurns: true), source: landImg, t: 1, canvas: size) }),
            ("e b over black base (legacy compose)", fresh, {
                VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size).composited(over: black) }),
            ("f portrait in landscape: blur bg + band mask", fresh, {
                VAECompositor.layerImage(Self.layer(), source: portImg, t: 1, canvas: size) }),
            ("g f with cachedStatics (mask cached)", shared, {
                VAECompositor.layerImage(Self.layer(), source: portImg, t: 1, canvas: size, tweaks: tweaksCached) }),
            ("h f with fastBlur (1/4 size blur)", fresh, {
                VAECompositor.layerImage(Self.layer(), source: portImg, t: 1, canvas: size, tweaks: [.fastBlur]) }),
            ("i dissolve: 2 layers (50%)", fresh, {
                let top = VAECompositor.layerImage(Self.layer(dur: 1, tail: 2), source: landImg, t: 2, canvas: size)
                let bottom = VAECompositor.layerImage(Self.layer(start: 1), source: portImg, t: 2, canvas: size)
                return top.composited(over: bottom.composited(over: black)) }),
            ("j b + subtitle (CGImage each frame)", fresh, {
                sub.image.composited(over: VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size)).cropped(to: canvas) }),
            ("k b + subtitle (cached intermediate)", shared, {
                sub.image.insertingIntermediate(cache: true)
                    .composited(over: VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size)).cropped(to: canvas) }),
            ("l b + subtitle fading (alpha 0.5)", fresh, {
                sub.image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5)])
                    .composited(over: VAECompositor.layerImage(Self.layer(), source: landImg, t: 1, canvas: size)).cropped(to: canvas) }),
            ("m SNS crop (landscape → 1080x1920 portrait)", fresh, {
                VAECompositor.layerImage(Self.layer(cropX: 0.5), source: landImg, t: 1, canvas: CGSize(width: 1080, height: 1920)) }),
        ]
        var lines = [String(format: "compositor 1920x1080, metal %@: new CIContext %.1f ms + first frame %.1f ms (later frames below)",
                            MTLCreateSystemDefaultDevice() != nil ? "yes" : "no", created, warm.first)]
        let portOut = try XCTUnwrap(Self.pixelBuffer(width: 1080, height: 1920) { _, _, _ in })
        for (name, ctx, make) in cases {
            let target = name.hasPrefix("m ") ? portOut : out
            let r = Self.timeRender(ctx, make, into: target, n: n)
            lines.append(String(format: "%@: first %.1f ms, then %.1f ms/frame", name, r.first, r.avg))
        }

        // 書き出しの前の準備: 字幕の画像(1 つの表示ごと)・タイトル・BGM(30 秒)・音の混ぜ合わせ
        let events = (0..<6).map { i in SubtitleEvent(s: Double(i) * 2, e: Double(i) * 2 + 1.8, lines: ["今日は駅前のカフェに", "来ました\(i)"]) }
        let t1 = Date()
        let overlays = TextRenderer.subtitleOverlays(events, width: w, height: h, fontSize: fs)
        let textMs = Date().timeIntervalSince(t1) * 1000 / Double(events.count)
        XCTAssertEqual(overlays.count, events.count)
        let t2 = Date()
        let music = MusicSynth.generate(seconds: 31, mood: "bright", seed: 7, end: 30)
        let musicSec = Date().timeIntervalSince(t2)
        XCTAssertFalse(music.samples.isEmpty)
        lines.append(String(format: "text: subtitle image %.1f ms per event (1920x1080, font %.0f px)", textMs, fs))
        lines.append(String(format: "music: MusicSynth.generate 31 s of BGM %.2f s", musicSec))
        Self.log(lines.joined(separator: "\n"))
    }

    /// AVFoundation だけの書き出し(元の動画を読む・縮める・H.264 にする)の 1 コマの手間。合成を入れない下限の目安
    func test5_AVFoundationBaselineExport() async throws {
        executionTimeAllowance = 600
        let sc = try await scenario()
        let url = try XCTUnwrap(sc.sources[0])
        let asset = AVURLAsset(url: url)
        let vc = AVMutableVideoComposition(propertiesOf: asset)
        vc.renderSize = CGSize(width: sc.spec.width, height: sc.spec.height)
        let out = Self.root.appendingPathComponent("baseline-\(UUID().uuidString.prefix(6)).mp4")
        let session = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality))
        session.videoComposition = vc
        session.outputURL = out
        session.outputFileType = .mp4
        let t0 = Date()
        await session.export()
        let secs = Date().timeIntervalSince(t0)
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
        let dur = try await asset.load(.duration).seconds
        let frames = dur * 30
        Self.log(String(format: "AVFoundation-only export (built-in compositor, %.1f s of video at %ldx%ld): %.2f s = %.1f ms/frame",
                        dur, sc.spec.width, sc.spec.height, secs, secs / frames * 1000))
    }
}
