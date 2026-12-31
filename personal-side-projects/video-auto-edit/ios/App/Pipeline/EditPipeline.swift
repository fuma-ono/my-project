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
        /// BGM を入れる(「音楽」の おまかせ)。false = 音楽なし(元の音だけ)
        var music = true
        /// BGM の雰囲気を選んだとき(「動画を編集する」の音楽の 明るい・おだやか・エモーショナル = MusicSynth の bright・calm・emotional)。
        /// nil = おまかせ(計画の mood = AI が動画に合わせて選んだもの)。計画の mood は変えない(おまかせに戻すときの元)
        var moodOverride: String? = nil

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
        /// BGM を入れる(作る前の確認の「詳細設定」の BGM。false = 音楽なし、元の音だけ)。できあがりの「音楽」で後から変えられる
        var music = true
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
            progress(0.6 * Double(i) / Double(n), "動画を見ています（\(i + 1)/\(n)）")
            do {
                // 番号は使える動画だけで 0, 1, 2 … と詰める(計画の clip と sources の鍵をそろえる)
                let c = try await analyzer.analyze(url: input.url, idx: clips.count, name: input.name,
                                                   fallbackCreated: input.fallbackCreated) { p in
                    progress(0.6 * (Double(i) + p) / Double(n), "動画を見ています（\(i + 1)/\(n)）")
                }
                sources[clips.count] = input.url
                clips.append(c)
            } catch {
                // 1 本が読めなくても全体は止めない(取り消し・中断・裏に回った・空き容量の不足のときは止める)
                if let stop = Self.stopsAll(error, cancelled: Task.isCancelled) { throw stop }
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
        progress(0.6, "いい場面を選んでいます")
        let planTok = PerfStats.shared.begin("plan")
        var plan = Planner.planWithMusic(clips, style: style)
        guard !plan.segments.isEmpty else { throw VAEError.noUsableScenes }
        if !skipped.isEmpty { plan.warning = Self.joinWarning(plan.warning, Self.skippedWarning(skipped)) }
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: shortSide)
        PerfStats.shared.end(planTok)
        let planURL = workDir.appendingPathComponent("edit_plan.json")
        try plan.jsonData().write(to: planURL)
        try Task.checkCancellation()

        var text = VideoRenderer.TextOptions()
        text.subtitles = options.subtitles
        for c in clips where !c.words.isEmpty { text.words[c.idx] = c.words }
        text.title = options.title ? TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id) : nil
        if let fixed = options.fixedSubtitles { text.fixedSubtitles = fixed }
        let context = RenderContext(style: style, plan: plan, spec: spec, clips: clips, sources: sources, workDir: workDir,
                                    text: text, tweaks: tweaks, planURL: planURL, music: options.music)
        var out = try await Self.render(context, analyzeSeconds: analyzeSeconds) { p in
            progress(0.62 + 0.38 * p, p < 0.15 ? "音楽と音を整えています" : "1本にまとめています")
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
        return try await rerender(ctx, stage: "字幕を直して書き出しています", progress: progress)
    }

    /// 解析をやり直さずに、渡した計画・設計図・設定で書き出し直す(字幕・音楽・場面を外す・SNS 用)
    static func rerender(_ ctx: RenderContext, stage: String,
                         progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> Output {
        let out = try await render(ctx, analyzeSeconds: 0) { p in
            progress(p, p < 0.15 ? "音を整えています" : stage)
        }
        progress(1.0, "できあがりました")
        return out
    }

    /// 計画と設計図から 1 本書き出す(最初の書き出しと、字幕を直したときの書き出し直しで共通)
    static func render(_ ctx: RenderContext, analyzeSeconds: Double,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> Output {
        try Task.checkCancellation()
        let t1 = Date()
        // 共有・保存のファイル名は「Clipwrap_YYYYMMDD_HHmm.mp4」。書き出し直しでも前の動画と重ならないように、
        // 書き出しごとのフォルダ(out-…)に置く
        let folder = ctx.workDir.appendingPathComponent("out-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent(Self.outputFileName())
        let renderer = VideoRenderer()
        renderer.tweaks = ctx.tweaks
        let result: VideoRenderer.Result
        // BGM の雰囲気を選んだときは、書き出しに渡す計画の mood だけを変える(区間・拍はそのまま)
        var renderPlan = ctx.plan
        if let mood = ctx.moodOverride { renderPlan.mood = mood }
        do {
            result = try await renderer.render(spec: ctx.spec, plan: renderPlan, clips: ctx.clips, sources: ctx.sources,
                                               output: output, workDir: ctx.workDir, text: ctx.text, music: ctx.music,
                                               progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        var plan = ctx.plan
        if var adjusted = result.plan, adjusted != renderPlan {
            // 元の動画が思ったより短かった区間を、書き出しで縮めた・外した: 計画を書き直す(mood は AI が選んだまま)
            adjusted.mood = ctx.plan.mood
            plan = adjusted
            try? plan.jsonData().write(to: ctx.planURL)
        }
        return Output(videoURL: result.url, planURL: ctx.planURL, plan: plan, render: result, analyzeSeconds: analyzeSeconds,
                      renderSeconds: Date().timeIntervalSince(t1), context: ctx)
    }

    /// 1 本の解析の失敗のうち、ほかの動画でも同じになるので全体を止めるもの: 取り消し・中断・空き容量の不足。
    /// 空き容量の不足は、前は「読み込めなかった動画」として外して続け、最後の書き出しで失敗するまで待たせていた
    static func stopsAll(_ error: Error, cancelled: Bool) -> Error? {
        if error is CancellationError || cancelled { return CancellationError() }
        if VAEError.isInterruption(error) { return VAEError.interrupted }
        if VAEError.isDiskFull(error) { return VAEError.diskFull }
        return nil
    }

    /// 書き出しの合成の速さの工夫(VideoRenderer.tweaks)
    var tweaks: CompositingTweaks = .standard

    static func skippedWarning(_ names: [String]) -> String {
        "読み込めなかった動画・1秒未満の短い動画（\(names.joined(separator: "、"))）は使っていません"
    }

    /// 書き出した動画のファイル名(共有・保存で相手に見える名前)
    static func outputFileName(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmm"
        return "Clipwrap_\(f.string(from: date)).mp4"
    }

    /// 書き出した動画を消す(書き出しごとのフォルダ out-… ごと)
    static func removeOutput(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        if folder.lastPathComponent.hasPrefix("out-") {
            try? FileManager.default.removeItem(at: folder)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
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
