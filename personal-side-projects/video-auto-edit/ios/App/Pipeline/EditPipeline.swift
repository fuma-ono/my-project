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
        for (i, input) in inputs.enumerated() {
            try Task.checkCancellation()
            progress(0.6 * Double(i) / Double(n), "動画を解析しています(\(i + 1)/\(n))")
            let c = try await analyzer.analyze(url: input.url, idx: i, name: input.name, fallbackCreated: input.fallbackCreated) { p in
                progress(0.6 * (Double(i) + p) / Double(n), "動画を解析しています(\(i + 1)/\(n))")
            }
            clips.append(c)
            sources[i] = input.url
        }
        let analyzeSeconds = Date().timeIntervalSince(t0)
        progress(0.6, "良い場面を選んでいます")
        var plan = Planner.planWithMusic(clips, style: style)
        guard !plan.segments.isEmpty else { throw VAEError.noUsableScenes }
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: shortSide)
        let planURL = workDir.appendingPathComponent("edit_plan.json")
        try plan.jsonData().write(to: planURL)

        let t1 = Date()
        let output = workDir.appendingPathComponent("AI編集_\(style.id)_\(Self.stamp()).mp4")
        var text = VideoRenderer.TextOptions()
        text.subtitles = options.subtitles
        for c in clips where !c.words.isEmpty { text.words[c.idx] = c.words }
        text.title = options.title ? TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id) : nil
        let result = try await VideoRenderer().render(spec: spec, plan: plan, clips: clips, sources: sources, output: output,
                                                      workDir: workDir, text: text) { p in
            progress(0.62 + 0.38 * p, p < 0.15 ? "音楽と音を整えています" : "動画を書き出しています")
        }
        progress(1.0, "できあがりました")
        return Output(videoURL: result.url, planURL: planURL, plan: plan, render: result, analyzeSeconds: analyzeSeconds,
                      renderSeconds: Date().timeIntervalSince(t1), speechNotes: analyzer.speechNotes,
                      speechRecognizedClips: analyzer.speechRecognizedClips, featuresUsed: analyzer.featuresUsed)
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: Date())
    }
}
