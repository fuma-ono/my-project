import AVFoundation
import CoreImage
import CoreMedia
import VAECore
import XCTest
@testable import AIVideoEdit

/// 画面の作り直し(2026-12-23、画面のレビューの指摘): できあがりの直し(場面を外す・音楽なし・SNS 用を同じ解析から)と、
/// 書き出しの直し(最初のコマが黒くない・SNS の字幕の高さ・ファイル名)
final class Milestone5Tests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-m5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 2 本の合成の動画から Vlog を作る(既定は短辺 360・6 秒の動画 2 本)。
    /// 書き出しの大きさ・長さを確かめないテストは short 180・短い動画で呼ぶ(CI の 1 回の書き出しが半分ほどになる。
    /// 書き出しの処理は同じ。`shortSide` はテストのための既存の設定)
    static func makeVlog(in dir: URL, audio: Bool = true, short: Int = 360, seconds: Double = 6) async throws -> EditPipeline.Output {
        let inputs = try await Milestone3Tests.makeTwoClips(in: dir, audio: audio, seconds: seconds)
        let pipeline = EditPipeline()
        pipeline.shortSide = short
        pipeline.options.subtitles = false
        return try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("job", isDirectory: true))
    }

    /// コマの明るさの平均(0〜255)
    static func meanLuma(_ url: URL, at t: Double) async throws -> Double {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        var sum = 0.0
        let n = px.width * px.height
        for i in 0..<n {
            sum += 0.2126 * Double(px.bytes[i * 4]) + 0.7152 * Double(px.bytes[i * 4 + 1]) + 0.0722 * Double(px.bytes[i * 4 + 2])
        }
        return sum / Double(max(1, n))
    }

    /// 完成動画の音のピーク(dBFS)
    static func audioPeakDB(_ url: URL) async throws -> Double {
        let pcm = try await MediaIO.readPCM(asset: AVURLAsset(url: url), start: 0, duration: nil, sampleRate: 48000, channels: 2)
        let x = try XCTUnwrap(pcm, "音声トラックが無い")
        return Loudness.peakDB(x)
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

    // MARK: - 書き出し

    /// 最初のコマは黒くない(黒からのフェードインをしない。サムネイル・共有のプレビューが黒くならない)。最後はフェードアウトする
    func testFirstFrameIsPictureNotBlack() async throws {
        let out = try await Self.makeVlog(in: dir, short: 180)          // 明るさの平均だけを見る(大きさによらない)
        let first = try await Self.meanLuma(out.videoURL, at: 0)
        let later = try await Self.meanLuma(out.videoURL, at: 1.0)
        let last = try await Self.meanLuma(out.videoURL, at: max(0, out.render.duration - 0.05))
        print("VAE-TEST first frame: luma first \(first), at 1 s \(later), last \(last)")
        XCTAssertGreaterThan(first, 20, "最初のコマが黒い")
        XCTAssertGreaterThan(first, later * 0.8, "最初のコマが暗い(フェードインしている)")
        XCTAssertLessThan(last, later * 0.5, "最後はフェードアウトする")
    }

    /// SNS(縦)の字幕は下から 23%(SNS のアプリの説明・ボタンに隠れない高さ)。横は 8% のまま
    func testSNSSubtitlesSitHigherInPortrait() throws {
        XCTAssertEqual(TextRenderer.subtitleBottom(width: 1080, height: 1920), 0.23)
        XCTAssertEqual(TextRenderer.subtitleBottom(width: 1920, height: 1080), 0.08)
        let ev = SubtitleEvent(s: 0, e: 1, lines: ["字幕"])
        let fs = VideoRenderer.subtitleFontSize(width: 1080, height: 1920)
        XCTAssertEqual(fs, 75, "縦の字幕は短辺の 7%")
        let o = try XCTUnwrap(TextRenderer.subtitleOverlays([ev], width: 1080, height: 1920, fontSize: fs).first)
        let cg = try XCTUnwrap(CIContext().createCGImage(o.image, from: o.image.extent))
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        // 白い文字の一番下の行(画像の上から)→ 画面の下からの高さ
        var lowest = -1
        for y in 0..<px.height {
            for x in 0..<px.width {
                let i = (y * px.width + x) * 4
                if px.bytes[i] > 230 && px.bytes[i + 1] > 230 && px.bytes[i + 2] > 230 && px.bytes[i + 3] > 230 { lowest = max(lowest, y) }
            }
        }
        XCTAssertGreaterThanOrEqual(lowest, 0)
        let bottom = Double(o.image.extent.minY) + Double(px.height - 1 - lowest)
        print("VAE-TEST sns subtitle: text bottom \(bottom) px from the bottom (23% = \(1920 * 0.23))")
        XCTAssertEqual(bottom, 1920 * 0.23, accuracy: 20)
    }

    /// 共有・保存のファイル名は「Clipwrap_YYYYMMDD_HHmm.mp4」
    func testOutputFileName() async throws {
        let c = DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 5)
        let date = try XCTUnwrap(Calendar.current.date(from: c))
        XCTAssertEqual(EditPipeline.outputFileName(date), "Clipwrap_20261223_0905.mp4")
        let out = try await Self.makeVlog(in: dir, short: 180, seconds: 4)   // ファイル名だけを見る
        XCTAssertTrue(out.videoURL.lastPathComponent.hasPrefix("Clipwrap_"), out.videoURL.lastPathComponent)
        XCTAssertEqual(out.videoURL.pathExtension, "mp4")
    }

    // MARK: - できあがりの直し(解析をやり直さない)

    /// 場面を外して作り直す: 外した場面が無くなり、短くなり、前の動画は消える。解析の結果はそのまま使う
    @MainActor
    func testRemovingASceneRerendersWithoutReanalysis() async throws {
        executionTimeAllowance = 480                                   // 書き出し 2 回(遅いランナーでは 1 回 2 分を越えることがある)
        let first = try await Self.makeVlog(in: dir, short: 180)        // 場面の数・長さ・ファイルを見る(大きさによらない)
        XCTAssertGreaterThanOrEqual(first.plan.segments.count, 2, "場面が 2 つ以上あるはず")
        let model = EditorModel()
        let id = model.present(first)
        let old = try XCTUnwrap(model.outputURL)
        let removed = first.plan.segments[0]
        model.rerender(id, .removeScenes([0]))
        XCTAssertTrue(model.isBusy)
        try await waitUntilIdle(model, timeout: 300)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let r = try XCTUnwrap(model.result(id))
        print("VAE-TEST remove scene: \(first.plan.segments.count) -> \(r.plan.segments.count) segments, " +
              "\(first.render.duration) -> \(r.duration) s")
        XCTAssertEqual(r.plan.segments.count, first.plan.segments.count - 1)
        XCTAssertFalse(r.plan.segments.contains { EditorModel.sceneKey($0) == EditorModel.sceneKey(removed) }, "外した場面が残っている")
        XCTAssertEqual(r.duration, first.render.duration - removed.dur, accuracy: 0.6)
        XCTAssertNotEqual(r.outputURL, old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: r.outputURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "前の動画の一時ファイルは消す")
        // 解析はやり直さない(同じ解析の結果を持ち続ける)
        XCTAssertEqual(r.context?.clips.map { $0.frames.count }, first.context.clips.map { $0.frames.count })
        XCTAssertEqual(r.context?.clips.map { $0.created }, first.context.clips.map { $0.created })
        // 1 つは残す(すべては外せない)
        let all = Array(r.plan.segments.indices)
        model.rerender(id, .removeScenes(all))
        XCTAssertFalse(model.isBusy, "すべての場面を外すことはできない")
        model.reset()
    }

    /// 音楽なし(元の音だけ): 音の無い動画では、書き出し直した動画は無音。場面は変わらず、できあがりは「音楽なし」の状態になる。
    /// (おまかせに戻すのは次の testMusicBackOnRerenderHasMusic。前は 1 つのテストで 3 回書き出し、CI で 167〜221 秒かかって
    /// 4 分の上限を越えることがあったので分けた。確かめることは同じ)
    @MainActor
    func testMusicOffRerenderHasNoMusic() async throws {
        executionTimeAllowance = 480                                   // 書き出し 2 回(遅いランナーでは 1 回 2 分を越えることがある)
        let first = try await Self.makeVlog(in: dir, audio: false, short: 180, seconds: 4)   // 音だけを見る(映像の大きさ・長さによらない)
        let withMusic = try await Self.audioPeakDB(first.videoURL)
        let model = EditorModel()
        let id = model.present(first)
        XCTAssertTrue(try XCTUnwrap(model.result(id)).musicOn, "最初はおまかせ(BGM あり)")
        model.rerender(id, .music(false))
        try await waitUntilIdle(model, timeout: 300)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let off = try XCTUnwrap(model.result(id))
        XCTAssertFalse(off.musicOn)
        XCTAssertEqual(off.context?.music, false, "できあがりに「音楽なし」を残す(おまかせに戻すときの元)")
        let silent = try await Self.audioPeakDB(off.outputURL)
        XCTAssertEqual(off.plan.segments, first.plan.segments, "場面は変わらない")
        print("VAE-TEST music off: peak with music \(withMusic) dB, off \(silent) dB, duration \(first.render.duration) s, " +
              "render \(first.renderSeconds) s")
        XCTAssertGreaterThan(withMusic, -12, "最初は BGM が入っている")
        XCTAssertLessThan(silent, -50, "音楽なしで、元の音も無いので無音のはず")
        model.reset()
    }

    /// 音楽なしのできあがりを、おまかせに戻すと BGM が入る(場面は変わらない)。
    /// 「音楽なし」の状態は、音楽なしで書き出し直した後と同じ(できあがりの `context.music` が false。前のテストで確かめる)ものを
    /// 置いてから始める(音楽なしの書き出しを、このテストでもう一度しないため)
    @MainActor
    func testMusicBackOnRerenderHasMusic() async throws {
        executionTimeAllowance = 480                                   // 書き出し 2 回(遅いランナーでは 1 回 2 分を越えることがある)
        let first = try await Self.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        var offOutput = first
        offOutput.context.music = false                                // 音楽なしで書き出し直した後のできあがりと同じ設定
        let model = EditorModel()
        let id = model.present(offOutput)
        XCTAssertFalse(try XCTUnwrap(model.result(id)).musicOn)
        model.rerender(id, .music(true))
        XCTAssertTrue(model.isBusy, "おまかせに戻すと書き出し直す")
        try await waitUntilIdle(model, timeout: 300)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let on = try XCTUnwrap(model.result(id))
        XCTAssertTrue(on.musicOn)
        XCTAssertNotEqual(on.outputURL, first.videoURL)
        XCTAssertEqual(on.plan.segments, first.plan.segments, "場面は変わらない")
        let back = try await Self.audioPeakDB(on.outputURL)
        print("VAE-TEST music back on: peak \(back) dB")
        XCTAssertGreaterThan(back, -12, "おまかせに戻すと BGM が入る")
        model.reset()
    }

    /// SNS 用(縦)を、同じ解析から作る(解析はやり直さない)。別のできあがりとして出し、2 回目は作り直さずにそれを出す
    @MainActor
    func testSNSVersionUsesExistingAnalysis() async throws {
        executionTimeAllowance = 480                                   // 書き出し 2 回(遅いランナーでは 1 回 2 分を越えることがある)
        let first = try await Self.makeVlog(in: dir, short: 180)        // 縦 9:16 を短辺 180 で確かめる(180×320)
        let model = EditorModel()
        let id = model.present(first)
        model.makeSNSVersion(of: id)
        XCTAssertTrue(model.isBusy)
        try await waitUntilIdle(model, timeout: 300)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        XCTAssertEqual(model.results.count, 2)
        let sns = try XCTUnwrap(model.results.last)
        print("VAE-TEST sns from analysis: \(sns.plan.segments.count) segments, \(sns.duration) s, " +
              "\(Int(sns.outputSize.width))x\(Int(sns.outputSize.height)), crop \(sns.plan.segments.map { $0.cropX ?? -1 })")
        XCTAssertEqual(sns.styleID, "sns")
        XCTAssertEqual(sns.plan.style, "sns")
        XCTAssertEqual(sns.parentID, id)
        XCTAssertEqual(sns.outputSize, CGSize(width: 180, height: 320), "縦 9:16(短辺は元のできあがりと同じ)")
        XCTAssertEqual(sns.context?.clips.map { $0.frames.count }, first.context.clips.map { $0.frames.count }, "解析の結果は同じ")
        XCTAssertEqual(model.path.last, .result(sns.id), "SNS 用のできあがりを出す")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sns.outputURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.videoURL.path), "元のできあがりは残る")
        // 2 回目: 作り直さずに、作ったものを出す
        model.path = [.result(id)]
        model.makeSNSVersion(of: id)
        XCTAssertFalse(model.isBusy)
        XCTAssertEqual(model.results.count, 2)
        XCTAssertEqual(model.path.last, .result(sns.id))
        model.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: sns.outputURL.path), "完了で作った動画を消す")
    }

    /// 1 秒未満の動画は「短すぎる動画（1秒未満）は使えません」。動画が原因の失敗なので「もう一度作る」は出さない
    func testTooShortClipError() async throws {
        let short = dir.appendingPathComponent("short.mov")
        try await SyntheticVideo.write(to: short, width: 320, height: 180, seconds: 0.5, pattern: .scene(seed: 3))
        let pipeline = EditPipeline()
        do {
            _ = try await pipeline.run(inputs: [EditPipeline.Input(url: short, name: "short", fallbackCreated: 0)], style: .vlog,
                                       workDir: dir.appendingPathComponent("short-job"))
            XCTFail("短すぎる動画だけなのに成功した")
        } catch let e as VAEError {
            XCTAssertEqual(e, .tooShort("short"))
            XCTAssertEqual(e.localizedDescription, "短すぎる動画（1秒未満）は使えません。")
            XCTAssertFalse(e.isTransient)
        }
        XCTAssertTrue(VAEError.interrupted.isTransient)
    }

    /// 場面の理由はわかる言葉(プランナーの開発用の言葉を出さない)。SNS の長さの知らせ
    func testPlainSceneReasonsAndShortSNSNote() throws {
        let json = """
        {"clip": 0, "name": "海の夕暮れ", "start": 1, "end": 7, "score": 1, "cat": "water", "cat_ja": "海・水辺", "faces": 0,
         "speech": false, "created": 0, "unusable": 0, "sharp": 1, "motion": 1, "dur": 6, "chapter": 0,
         "reason": "採用: この動画で最も評価の高い場面(海・水辺)。冒頭の掴みとして最初に配置"}
        """
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        var s = try dec.decode(PlanSegment.self, from: Data(json.utf8))
        XCTAssertEqual(SceneReason.plain(s), "最初に見せる場面・この動画でいちばん良い場面（海・水辺）")
        s.reason = "採用: 完成が短すぎるため、評価は低いが足した(海・水辺)"
        s.speech = true
        XCTAssertEqual(SceneReason.plain(s), "長さを整えるために入れた場面（海・水辺）。会話が入っています")
        // 撮った順に並べるスタイル(掴み・締めの印が無い)でも、最初と最後の場面はそう伝える(3 つとも同じ理由に見えないように)
        s.reason = "採用: この動画で最も評価の高い場面(海・水辺)"
        s.speech = false
        XCTAssertEqual(SceneReason.plain(s, position: .first), "最初に見せる場面・この動画でいちばん良い場面（海・水辺）")
        XCTAssertEqual(SceneReason.plain(s, position: .middle), "この動画でいちばん良い場面（海・水辺）")
        XCTAssertEqual(SceneReason.plain(s, position: .last), "最後を締める場面・この動画でいちばん良い場面（海・水辺）")
        XCTAssertEqual(SceneReason.plain(s, position: .only), "この動画でいちばん良い場面（海・水辺）")
        XCTAssertEqual(SceneReason.Position(index: 0, count: 3), .first)
        XCTAssertEqual(SceneReason.Position(index: 2, count: 3), .last)
        XCTAssertEqual(SceneReason.Position(index: 0, count: 1), .only)
        for text in [SceneReason.plain(s)] {
            XCTAssertFalse(text.contains("評価"), text)
            XCTAssertFalse(text.contains("採用"), text)
        }
        XCTAssertEqual(EditResult.lengthNotes(styleID: "sns", duration: 9.6), ["素材が少ないため10秒になりました。動画を増やすと長くなります"])
        XCTAssertEqual(EditResult.lengthNotes(styleID: "sns", duration: 16), [])
        XCTAssertEqual(EditResult.lengthNotes(styleID: "vlog", duration: 9), [])
        XCTAssertEqual(Format.duration(21), "0:21")
        XCTAssertEqual(Format.seconds(65), "1分5秒")
        XCTAssertEqual(Format.dayRange([TitlePlanner.Day(2026, 12, 23)]), "12月23日")
        XCTAssertEqual(Format.dayRange([TitlePlanner.Day(2026, 12, 23), TitlePlanner.Day(2026, 12, 20)]), "12月20日〜23日")
    }

    /// 画面の文言の決まり: 数字・英字と日本語の間に半角スペースを入れない(エラー・スタイルの説明・このアプリについて)
    func testCopyHasNoHalfWidthSpacesAroundJapanese() {
        let texts = [VAEError.noVideosSelected, .loadFailed("動画1"), .noVideoTrack("動画1"), .unreadableVideo("動画1"),
                     .tooShort("動画1"), .noUsableScenes, .renderFailed("x"), .exportFailed("x"), .cancelled,
                     .photoAccessDenied, .saveFailed("x"), .backgrounded, .interrupted, .diskFull].map { $0.localizedDescription }
            + EditStyle.all.map { $0.summary } + AppInfo.privacyPoints + [AppInfo.summary, AppInfo.pricing,
                                                                           EditPipeline.skippedWarning(["a", "b"])]
        let japanese = "\\p{Hiragana}\\p{Katakana}\\p{Han}ー（）「」、。"
        let pattern = "[\(japanese)] [0-9A-Za-z]|[0-9A-Za-z] [\(japanese)]"
        let re = try? NSRegularExpression(pattern: pattern)
        for t in texts {
            let hit = re?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
            XCTAssertFalse(hit, "半角スペースがある: \(t)")
            XCTAssertFalse(t.contains("思い出"), t)
        }
    }
}
