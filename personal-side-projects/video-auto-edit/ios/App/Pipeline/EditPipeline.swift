import Foundation
import VAECore

/// 解析 → 編集計画(EditPlan)→ 書き出し の流れ(Python の pipeline と同じ順番)。すべて端末の中で行う
final class EditPipeline {
    struct Input: Sendable {
        var url: URL
        var name: String
        /// 撮影日時が動画に無いときに使う時刻(選んだ順を保つ)
        var fallbackCreated: Double
    }

    struct Output {
        var videoURL: URL
        var planURL: URL
        var plan: EditPlan
        var render: VideoRenderer.Result
        var analyzeSeconds: Double
        var renderSeconds: Double
        /// 会話の検出・字幕についての知らせ(音声認識を使えなかった理由など)
        var speechNotes: [String] = []
        var speechRecognizedClips = 0
        var featuresUsed = false
        /// 読めなかった・短すぎるなどで使わなかった動画の名前(全体は止めずに、残りの動画で作る)
        var skipped: [String] = []
        /// 解析をやり直さずに書き出し直すための材料(字幕を直すとき)
        var context: RenderContext
        /// 焼き込んだ字幕(完成動画の中の時刻)
        var subtitles: [SubtitleEvent] { render.subtitleEvents }
    }

    /// 書き出し直すのに要るもの(解析の結果・計画・設計図・元の動画の場所)。解析・場面の選び直しはしない
    struct RenderContext: Sendable {
        var style: EditStyle
        /// 書き出しに渡した計画と設計図(元の動画に合わせて縮める前のもの。書き出し直しでも同じように縮まる)
        var plan: EditPlan
        var spec: RenderPlanner.Spec
        var clips: [ClipAnalysis]
        var sources: [Int: URL]
        var workDir: URL
        var text: VideoRenderer.TextOptions
        var tweaks: CompositingTweaks
        var planURL: URL

        /// 字幕の行分けの設定(字幕を直す画面で、2 行に収まるかを確かめる)
        var subtitleLayout: SubtitleLayout { VideoRenderer.subtitleLayout(width: spec.width, height: spec.height) }
    }

    /// 会話・字幕・タイトルの設定
    struct Options: Sendable {
        /// 会話を見つけて、文の途中で切らない・BGM を下げる(音の分類。許可は不要)
        var speech = true
        /// 会話を端末内の音声認識で文字にして、字幕にする(音声認識の許可が必要)
        var subtitles = true
        /// 冒頭に撮影日のタイトルを出す(Vlog・シネマ)
        var title = true
        /// 文字起こしから作らず、この字幕をそのまま焼き込む(時刻は完成動画の中の時刻)。画面のレビュー用の見本の字幕(ScreenshotHooks)
        var fixedSubtitles: [SubtitleEvent]? = nil
    }

    var options = Options()

    /// 書き出しの短辺(1080 = フル HD)。テストでは小さくして速くする
    var shortSide = 1080
    let analyzer = VideoAnalyzer()

    /// progress: (0〜1, 画面に出す日本語の状況)
    func run(inputs: [Input], style: EditStyle, workDir: URL,
             progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> Output {
        guard !inputs.isEmpty else { throw VAEError.noVideosSelected }
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let t0 = Date()
        var clips: [ClipAnalysis] = []
        var sources: [Int: URL] = [:]
        let n = inputs.count
        if options.speech {
            let det = SpeechDetector()
            det.recognize = options.subtitles
            analyzer.speechDetector = det
        } else {
            analyzer.speechDetector = nil
        }
        analyzer.workDir = workDir
        var skipped: [String] = []
        var firstError: Error?
        for (i, input) in inputs.enumerated() {
            try Task.checkCancellation()
            progress(0.6 * Double(i) / Double(n), "動画を解析しています(\(i + 1)/\(n))")
            do {
                // 番号は使える動画だけで 0, 1, 2 … と詰める(計画の clip と sources の鍵をそろえる)
                let c = try await analyzer.analyze(url: input.url, idx: clips.count, name: input.name,
                                                   fallbackCreated: input.fallbackCreated) { p in
                    progress(0.6 * (Double(i) + p) / Double(n), "動画を解析しています(\(i + 1)/\(n))")
                }
                sources[clips.count] = input.url
                clips.append(c)
            } catch {
                // 1 本が読めなくても全体は止めない(取り消し・中断・裏に回ったときは止める)
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if VAEError.isInterruption(error) { throw VAEError.interrupted }
                firstError = firstError ?? error
                skipped.append(input.name)
            }
        }
        if clips.isEmpty {
            // どの動画も使えない: 最初の動画の理由を、わかる言葉で知らせる
            if let e = firstError.map(VAEError.from) as? VAEError { throw e }
            throw skipped.first.map { VAEError.unreadableVideo($0) } ?? VAEError.noUsableScenes
        }
        let analyzeSeconds = Date().timeIntervalSince(t0)
        progress(0.6, "良い場面を選んでいます")
        var plan = Planner.planWithMusic(clips, style: style)
        guard !plan.segments.isEmpty else { throw VAEError.noUsableScenes }
        if !skipped.isEmpty { plan.warning = Self.joinWarning(plan.warning, Self.skippedWarning(skipped)) }
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: shortSide)
        let planURL = workDir.appendingPathComponent("edit_plan.json")
        try plan.jsonData().write(to: planURL)
        try Task.checkCancellation()

        var text = VideoRenderer.TextOptions()
        text.subtitles = options.subtitles
        for c in clips where !c.words.isEmpty { text.words[c.idx] = c.words }
        text.title = options.title ? TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id) : nil
        if let fixed = options.fixedSubtitles { text.fixedSubtitles = fixed }
        let context = RenderContext(style: style, plan: plan, spec: spec, clips: clips, sources: sources, workDir: workDir,
                                    text: text, tweaks: tweaks, planURL: planURL)
        var out = try await Self.render(context, analyzeSeconds: analyzeSeconds) { p in
            progress(0.62 + 0.38 * p, p < 0.15 ? "音楽と音を整えています" : "動画を書き出しています")
        }
        out.speechNotes = analyzer.speechNotes
        out.speechRecognizedClips = analyzer.speechRecognizedClips
        out.featuresUsed = analyzer.featuresUsed
        out.skipped = skipped
        progress(1.0, "できあがりました")
        return out
    }

    /// 字幕を直して書き出し直す(解析・場面の選び直しはしない。字幕は渡したものをそのまま焼き込む)
    static func rerender(_ context: RenderContext, subtitles: [SubtitleEvent],
                         progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> Output {
        var ctx = context
        ctx.text.fixedSubtitles = subtitles
        let out = try await render(ctx, analyzeSeconds: 0) { p in
            progress(p, p < 0.15 ? "音を整えています" : "字幕を直して書き出しています")
        }
        progress(1.0, "できあがりました")
        return out
    }

    /// 計画と設計図から 1 本書き出す(最初の書き出しと、字幕を直したときの書き出し直しで共通)
    static func render(_ ctx: RenderContext, analyzeSeconds: Double,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> Output {
        try Task.checkCancellation()
        let t1 = Date()
        // 書き出し直しでも前の動画と名前が重ならないように、短い乱数を付ける
        let tag = UUID().uuidString.prefix(4)
        let output = ctx.workDir.appendingPathComponent("AI編集_\(ctx.style.id)_\(Self.stamp())_\(tag).mp4")
        let renderer = VideoRenderer()
        renderer.tweaks = ctx.tweaks
        let result = try await renderer.render(spec: ctx.spec, plan: ctx.plan, clips: ctx.clips, sources: ctx.sources,
                                               output: output, workDir: ctx.workDir, text: ctx.text, progress: progress)
        var plan = ctx.plan
        if let adjusted = result.plan, adjusted != plan {
            // 元の動画が思ったより短かった区間を、書き出しで縮めた・外した: 計画を書き直す
            plan = adjusted
            try? plan.jsonData().write(to: ctx.planURL)
        }
        return Output(videoURL: result.url, planURL: ctx.planURL, plan: plan, render: result, analyzeSeconds: analyzeSeconds,
                      renderSeconds: Date().timeIntervalSince(t1), context: ctx)
    }

    /// 書き出しの合成の速さの工夫(VideoRenderer.tweaks)
    var tweaks: CompositingTweaks = .standard

    static func skippedWarning(_ names: [String]) -> String {
        "読み込めなかった・短すぎる動画(\(names.joined(separator: "、")))は使っていません"
    }

    static func joinWarning(_ a: String?, _ b: String) -> String {
        guard let a, !a.isEmpty else { return b }
        return a + "。" + b
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: Date())
    }
}
