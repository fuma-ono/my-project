import AVFoundation
import CoreMedia
import VAECore
import XCTest
@testable import AIVideoEdit

/// マイルストーン4: 字幕を後から直して、解析をやり直さずに書き出し直す
final class Milestone4Tests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-m4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 1 文字ずつの語(0.14 秒ずつ)
    static func words(_ text: String, from t0: Double) -> [TranscriptWord] {
        Array(text).enumerated().map { i, ch in
            TranscriptWord(s: t0 + Double(i) * 0.14, e: t0 + 0.14 + Double(i) * 0.14, w: String(ch), p: 0.9)
        }
    }

    /// 白に近い画素の数(範囲は左上が原点の割合)
    static func whitePixels(_ url: URL, at t: Double, x: ClosedRange<Double>, y: ClosedRange<Double>) async throws -> Int {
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

    /// 会話の入った 1 本の動画から、字幕つきで書き出す(音声認識の代わりに、決まった語を渡す)
    static func makeTalkOutput(in dir: URL) async throws -> EditPipeline.Output {
        let url = dir.appendingPathComponent("talk.mov")
        try await MovieWriter.write(to: url, width: 640, height: 360, seconds: 9, fps: 15, creationDate: "2026-11-01T14:29:29+0900",
                                    audio: { i in Float(0.2 * sin(2 * Double.pi * 220 * Double(i) / 44100)) },
                                    draw: { ctx, _, t in Milestone2Tests.plainScene(ctx, w: 640, h: 360, t: t) })
        let analyzer = VideoAnalyzer()
        var clip = try await analyzer.analyze(url: url, idx: 0, name: "talk", fallbackCreated: 0)
        // 2 つの文の間は 0.3 秒(1 つの会話の区間になり、プランナーは途中で切らない = 両方の字幕が出る)
        let words = Self.words("今日は駅前のカフェに来ました。", from: 0.8) + Self.words("ケーキがとてもおいしいです。", from: 3.2)
        clip.words = words
        clip.speech = SpeechIntervals.combine(words: words, voiced: [])
        var plan = Planner.planWithMusic([clip], style: .vlog)
        XCTAssertFalse(plan.segments.isEmpty)
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [clip], short: 360)
        var text = VideoRenderer.TextOptions()
        text.words = [0: words]
        let work = dir.appendingPathComponent("job", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let ctx = EditPipeline.RenderContext(style: .vlog, plan: plan, spec: spec, clips: [clip], sources: [0: url], workDir: work,
                                             text: text, tweaks: .standard, planURL: work.appendingPathComponent("edit_plan.json"))
        return try await EditPipeline.render(ctx, analyzeSeconds: 0) { _ in }
    }

    /// 字幕の位置(下の中央)
    let subX = 0.2...0.8, subY = 0.78...0.96

    /// 字幕を直して書き出し直す: 1 つは文字を短く、1 つは消す。前の動画は消え、新しい動画で字幕が変わっている。
    /// 場面・長さは変わらない(解析・場面の選び直しをしない)
    @MainActor
    func testEditedSubtitlesAreRerenderedWithoutReanalysis() async throws {
        // 字幕の白い画素を数えるので短辺 360 のまま書き出し 2 回(CI で 100 秒、遅いランナーで 152 秒)
        executionTimeAllowance = 480
        let first = try await Self.makeTalkOutput(in: dir)
        let subs = first.subtitles
        XCTAssertGreaterThanOrEqual(subs.count, 2, "字幕が 2 つ以上できるはず: \(subs.map { $0.lines })")
        let model = EditorModel()
        model.present(first)
        XCTAssertEqual(model.phase, .done)
        XCTAssertTrue(model.canEditSubtitles)
        var edits = try XCTUnwrap(model.subtitleEdits)
        XCTAssertEqual(edits.items.count, subs.count)
        let old = try XCTUnwrap(model.outputURL)

        // 最初の字幕は 1 文字に、最後の字幕は消す
        let a = subs[0], b = subs[subs.count - 1]
        let ta = (a.s + a.e) / 2, tb = (b.s + b.e) / 2
        let whiteA0 = try await Self.whitePixels(old, at: ta, x: subX, y: subY)
        let whiteB0 = try await Self.whitePixels(old, at: tb, x: subX, y: subY)
        edits.setText("あ", for: 0)
        edits.remove(subs.count - 1)
        model.rerenderSubtitles(edits)
        XCTAssertTrue(model.isBusy)
        try await waitUntilIdle(model, timeout: 300)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let new = try XCTUnwrap(model.outputURL)
        XCTAssertNotEqual(new, old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "前の動画の一時ファイルは消す")
        XCTAssertEqual(model.subtitleEdits, edits, "直した内容を覚えている(もう一度開くと、直した状態)")
        XCTAssertEqual(model.plan?.segments, first.plan.segments, "場面は選び直さない")
        let dur = try await AVURLAsset(url: new).load(.duration).seconds
        XCTAssertEqual(dur, first.render.duration, accuracy: 0.1)

        let whiteA1 = try await Self.whitePixels(new, at: ta, x: subX, y: subY)
        let whiteB1 = try await Self.whitePixels(new, at: tb, x: subX, y: subY)
        print("VAE-TEST subtitle edit: \(subs.count) subtitles \(subs.map { $0.lines.joined() }), " +
              "first \(whiteA0) -> \(whiteA1) px at \(ta) s, last \(whiteB0) -> \(whiteB1) px at \(tb) s")
        XCTAssertGreaterThan(whiteA0, 100, "元の字幕が見つからない")
        XCTAssertGreaterThan(whiteB0, 100, "元の字幕が見つからない")
        XCTAssertGreaterThan(whiteA1, 5, "直した字幕(1 文字)が出ていない")
        XCTAssertLessThan(whiteA1, whiteA0 / 3, "直した字幕が短くなっていない")
        XCTAssertLessThan(whiteB1, 5, "消した字幕が残っている")

        // 「最初から」で作業フォルダ(作った動画・元の動画)ごと消す
        model.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
        XCTAssertFalse(model.canEditSubtitles)
    }

    /// 字幕の書き出し直しを止めても、前の動画はそのまま残る(赤いエラーにしない)
    @MainActor
    func testCancellingSubtitleRerenderKeepsPreviousVideo() async throws {
        let first = try await Self.makeTalkOutput(in: dir)
        let model = EditorModel()
        model.present(first)
        var edits = try XCTUnwrap(model.subtitleEdits)
        let old = try XCTUnwrap(model.outputURL)
        edits.setText("こんにちは", for: 0)
        model.rerenderSubtitles(edits)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        model.cancel()
        try await waitUntilIdle(model, timeout: 60)
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.outputURL, old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(model.resultMessage, "中止しました。前の動画のままです")
        XCTAssertNotEqual(model.subtitleEdits, edits, "書き出していない直しは、今の動画のものにしない")
        XCTAssertTrue(model.canEditSubtitles, "もう一度直せる")
        let mp4s = Self.mp4s(in: first.context.workDir)
        XCTAssertEqual(mp4s, [Self.tail(old)], "途中まで書いた動画を残さない")
        model.reset()
    }

    /// アプリの名前は「Clipwrap」、App Store の名前は「Clipwrap - 撮った動画をAIで1本に」、バンドル ID はそのまま
    /// (オーナー承認 2026-12-23「ClipwrapでOK」)。前の名前と、有料版を思わせる言葉・映画の言葉を画面に出さない
    func testAppNameIsClipwrapAndNothingImpliesPurchases() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Clipwrap")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, "Clipwrap")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "jp.fuma.vae.aivideoedit")
        XCTAssertEqual(AppInfo.displayName, "Clipwrap")
        XCTAssertEqual(AppInfo.storeName, "Clipwrap - 撮った動画をAIで1本に")
        XCTAssertLessThanOrEqual(AppInfo.storeName.count, 30, "App Store の名前は 30 文字まで")
        XCTAssertEqual(AppInfo.subtitle, "選ぶだけ。日常の動画がいい感じの1本に")
        XCTAssertLessThanOrEqual(AppInfo.subtitle.count, 30, "サブタイトルは 30 文字まで")
        XCTAssertTrue(AppInfo.pricing.contains("無料"))
        let styleTexts = EditStyle.all.flatMap { [$0.label, $0.summary] }
        let shown = AppInfo.privacyPoints + styleTexts
            + [AppInfo.pricing, AppInfo.summary, AppInfo.displayName, AppInfo.storeName, AppInfo.subtitle,
               VAEError.photoAccessDenied.errorDescription ?? ""]
        for word in ["ツムギ", "AI動画自動編集", "AI動画まとめ", "トキマド", "シネマル", "ヒビマト",
                     "Pro", "プロ版", "有料", "購入", "プレミアム", "サブスク", "シネマ", "映画", "思い出"] {
            XCTAssertFalse(shown.contains { $0.contains(word) }, "「\(word)」を画面に出さない")
        }
        XCTAssertTrue(VAEError.photoAccessDenied.errorDescription?.contains("「Clipwrap」") ?? false, "設定アプリでの名前と同じ")
        XCTAssertEqual(EditStyle.cinema.label, "ゆったり", "中の名前は cinema のまま、画面では「ゆったり」")
    }

    /// 直した字幕の行分けは、書き出しと同じ画面の幅・字の大きさで決まる(縦の SNS では 1 行が短い)
    func testSubtitleLayoutMatchesCanvas() {
        let wide = VideoRenderer.subtitleLayout(width: 1920, height: 1080)
        let tall = VideoRenderer.subtitleLayout(width: 1080, height: 1920)
        let text = "ここのケーキがすごくおいしいので、また来たいです"
        XCTAssertNil(SubtitleEditList.problem(text, layout: wide))
        XCTAssertEqual(SubtitleEditList.lines(for: text, layout: wide).count, 2)
        // 横は短辺の 6.5%・最小 46(2026-12-26、Q-37 で 5%・最小 36 から上げた)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 640, height: 360), 46)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1920, height: 1080), 70)
        // 縦(SNS)は短辺の 7%(2026-12-24 に 5% から上げた)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 1080, height: 1920), 75)
        XCTAssertEqual(VideoRenderer.subtitleFontSize(width: 540, height: 960), 50)
        let tallLines = SubtitleEditList.lines(for: text, layout: tall)
        print("VAE-TEST layout: tall lines \(tallLines)")
        for l in tallLines {
            XCTAssertLessThanOrEqual(l.count, 16)
            XCTAssertTrue(tall.fits(l), "縦の画面で「\(l)」が幅に収まらない")
        }
        XCTAssertGreaterThan(tallLines.count, 1, "縦は字が大きいので、この文は 1 行に収まらない")
        // 16 字の文は、縦でも 2 行で収まる(直した字幕の確認で止められない)
        let short = "このあと駅のほうも歩いてみようか"
        let shortLines = SubtitleEditList.lines(for: short, layout: tall)
        print("VAE-TEST layout: tall short lines \(shortLines)")
        XCTAssertEqual(shortLines.count, 2)
        XCTAssertNil(SubtitleEditList.problem(short, layout: tall))
    }

    /// ファイルの名前と、それを入れたフォルダの名前(書き出しごとのフォルダ out-…/Clipwrap_….mp4)
    static func tail(_ u: URL) -> String { u.deletingLastPathComponent().lastPathComponent + "/" + u.lastPathComponent }

    /// フォルダの中(下のフォルダも)の mp4
    static func mp4s(in dir: URL) -> [String] {
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        var out: [String] = []
        while let u = e?.nextObject() as? URL {
            if u.pathExtension == "mp4" { out.append(tail(u)) }
        }
        return out.sorted()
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
}
