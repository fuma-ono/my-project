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
    }

    /// 会話・字幕・タイトルの設定
    struct Options: Sendable {
        /// 会話を見つけて、文の途中で切らない・BGM を下げる(音の分類。許可は不要)
        var speech = true
        /// 会話を端末内の音声認識で文字にして、字幕にする(音声認識の許可が必要)
        var subtitles = true
        /// 冒頭に撮影日のタイトルを出す(Vlog・シネマ)
        var title = true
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

        let t1 = Date()
        let output = workDir.appendingPathComponent("AI編集_\(style.id)_\(Self.stamp()).mp4")
        var text = VideoRenderer.TextOptions()
        text.subtitles = options.subtitles
        for c in clips where !c.words.isEmpty { text.words[c.idx] = c.words }
        text.title = options.title ? TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id) : nil
        let renderer = VideoRenderer()
        renderer.optimizedCompositing = optimizedCompositing
        let result = try await renderer.render(spec: spec, plan: plan, clips: clips, sources: sources, output: output,
                                               workDir: workDir, text: text) { p in
            progress(0.62 + 0.38 * p, p < 0.15 ? "音楽と音を整えています" : "動画を書き出しています")
        }
        if let adjusted = result.plan, adjusted != plan {
            // 元の動画が思ったより短かった区間を、書き出しで縮めた・外した: 計画を書き直す
            plan = adjusted
            try? plan.jsonData().write(to: planURL)
        }
        progress(1.0, "できあがりました")
        return Output(videoURL: result.url, planURL: planURL, plan: plan, render: result, analyzeSeconds: analyzeSeconds,
                      renderSeconds: Date().timeIntervalSince(t1), speechNotes: analyzer.speechNotes,
                      speechRecognizedClips: analyzer.speechRecognizedClips, featuresUsed: analyzer.featuresUsed, skipped: skipped)
    }

    /// 書き出しの合成を速い形にする(文字の無いコマは文字を重ねない・ぼかしは縮小して行う・色の調整は 1 回)。テストで前と比べるときだけ false
    var optimizedCompositing = true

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
