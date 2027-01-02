import AVFoundation
import Photos
import Speech
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// 実機の前の QA(2026-12-28): 実機で初めて出そうな不具合を、シミュレーターで再現してから直した
/// (IOS_APP.md「実機の前の QA(壊れにくさ)」)。空き容量はテストの中で DiskSpace.setForTesting で決める
final class RobustnessTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-rb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        DiskSpace.shared.setForTesting(50_000_000_000)                 // 空きは十分(テストの端末の空きによらない)
    }

    override func tearDown() async throws {
        DiskSpace.shared.setForTesting(nil)
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - 道具

    @MainActor
    func waitFor(timeout: Double = 30, _ what: String = "", _ cond: @escaping () -> Bool) async throws {
        let t0 = Date()
        while !cond() {
            if Date().timeIntervalSince(t0) > timeout {
                XCTFail("時間内にならなかった: \(what)")
                return
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @MainActor
    func waitUntilIdle(_ m: EditorModel, timeout: Double) async throws {
        try await waitFor(timeout: timeout, "処理が終わる(\(m.status))") { !m.isBusy }
    }

    @MainActor
    func waitForLoading(_ m: EditorModel) async throws {
        try await waitFor(timeout: 30, "読み込みが終わる") { !m.isLoadingClips }
    }

    /// 写真への保存を途中で止めておける写真ライブラリ。保存するときに、ファイルがまだあることも確かめる(本物と同じ)
    final class GatedPhotoLibrary: PhotoLibrarySaving, @unchecked Sendable {
        let open = Locked(false)
        let saved = Locked<[URL]>([])
        func authorize() async throws -> PHAuthorizationStatus { .authorized }
        func add(videoAt url: URL) async throws {
            while !open.value { try await Task.sleep(nanoseconds: 50_000_000) }
            guard FileManager.default.fileExists(atPath: url.path) else { throw VAEError.saveFailed("動画のファイルが見つかりません") }
            saved.value = saved.value + [url]
        }
    }

    final class FakeRecognition: SpeechRecognitionCancelling {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    // MARK: - 消音のスイッチ

    /// 起動したときに、再生の音の種類を playback にしている。既定の soloAmbient では、消音のスイッチ(マナーモード)を
    /// 入れていると、できあがりの動画が無音で再生され、音楽・会話の大きさを確かめられなかった
    func testPlaybackAudioIgnoresSilentSwitch() {
        let session = AVAudioSession.sharedInstance()
        print("VAE-TEST audio session at launch: \(session.category.rawValue) \(session.mode.rawValue)")
        XCTAssertEqual(session.category, .playback, "起動したときに設定していない(消音のスイッチで無音になる)")
        XCTAssertEqual(session.mode, .moviePlayback)
        PlaybackAudio.configure(session)
        XCTAssertEqual(session.category, .playback)
        XCTAssertFalse(session.categoryOptions.contains(.mixWithOthers))
    }

    // MARK: - 写真からの受け取り

    /// どの動画も受け取れなかったとき: 前は押せない「1本にまとめる」と灰色の印だけが残り、理由も次にすることも出なかった。
    /// 理由と「動画を選び直す」のカードを出す。空き容量の不足は「iCloudにある動画は…」ではなく空き容量の知らせにする
    @MainActor
    func testAllImportsFailingShowsAReasonInsteadOfADeadEnd() async throws {
        let m = EditorModel()
        m.stage(names: ["動画1", "動画2"]) { _ in ClipLoad(url: nil, error: nil) }
        try await waitForLoading(m)
        XCTAssertEqual(m.phase, .failed(VAEError.noneLoaded.localizedDescription))
        XCTAssertTrue(m.isFailed, "エラーのカード(「動画を選び直す」)が出ない")
        XCTAssertFalse(m.canCreate)
        XCTAssertFalse(m.canRetry, "同じ動画でやり直しても同じなので「もう一度作る」は出さない")

        m.stage(names: ["動画1"]) { _ in ClipLoad(url: nil, error: nil) }
        try await waitForLoading(m)
        XCTAssertEqual(m.phase, .failed(VAEError.loadFailed("動画1").localizedDescription))

        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        m.stage(names: ["動画1", "動画2"]) { _ in ClipLoad(url: nil, error: full) }
        try await waitForLoading(m)
        XCTAssertEqual(m.phase, .failed(VAEError.diskFull.localizedDescription))
        XCTAssertTrue(m.clips.allSatisfy { $0.failure == .diskFull })

        // 1 本でも読めれば、ふつうに並べる(エラーのカードは出さない)
        let ok = dir.appendingPathComponent("ok.mov")
        try await SyntheticVideo.write(to: ok, width: 160, height: 90, seconds: 2, pattern: .scene(seed: 1))
        m.stage(names: ["動画1", "動画2"]) { i in ClipLoad(url: i == 0 ? nil : ok, error: nil) }
        try await waitForLoading(m)
        XCTAssertEqual(m.phase, .idle)
        XCTAssertEqual(m.usableClips.count, 1)
        XCTAssertTrue(m.canCreate)
        m.reset()
    }

    /// 受け取れなかった理由の見分け方: 包まれて届いた空き容量の不足・空きが少ないとき・サンプル
    @MainActor
    func testImportFailureReasons() {
        let wrapped = NSError(domain: "CoreTransferable", code: 1, userInfo: [NSUnderlyingErrorKey: VAEError.diskFull as NSError])
        XCTAssertEqual(EditorModel.importFailure(ClipLoad(url: nil, error: wrapped)), .diskFull, "包まれた空き容量の不足を見分けない")
        XCTAssertNil(EditorModel.importFailure(ClipLoad(url: nil, error: NSError(domain: "x", code: 1))))
        XCTAssertNil(EditorModel.importFailure(ClipLoad(url: URL(fileURLWithPath: "/tmp/a.mov"), error: nil)))
        XCTAssertEqual(EditorModel.noClipsError([StagedClip(name: "夕暮れの海")], samples: true), .sampleFailed)
        DiskSpace.shared.setForTesting(DiskSpace.lowThreshold - 1)
        XCTAssertEqual(EditorModel.importFailure(ClipLoad(url: nil, error: NSError(domain: "x", code: 1))), .diskFull,
                       "空きが少ないときは、ほかのエラーで届いても空き容量の不足とみなす")
        XCTAssertEqual(EditorModel.noClipsError([StagedClip(name: "夕暮れの海")], samples: true), .diskFull)
    }

    /// 写真から受け取るときは、写す前に空きを確かめる(写しかけの大きなファイルを残さない)
    func testCopyInChecksFreeSpaceFirst() throws {
        let src = dir.appendingPathComponent("big.mov")
        try Data(count: 1_000_000).write(to: src)
        PickedMovie.clearCopies()
        DiskSpace.shared.setForTesting(DiskSpace.importMargin + 500_000)   // 1 MB の動画を写す空きが無い
        XCTAssertThrowsError(try PickedMovie.copyIn(src)) { XCTAssertEqual($0 as? VAEError, .diskFull) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: PickedMovie.copiesDir.path)) ?? []
        XCTAssertTrue(left.isEmpty, "写しかけのファイルが残っている: \(left)")
        DiskSpace.shared.setForTesting(DiskSpace.importMargin + 5_000_000)
        let copied = try PickedMovie.copyIn(src)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.url.path))
        PickedMovie.clearCopies()
    }

    /// 読み込みの途中で「1本にまとめる」を押してから中止・裏に回ったとき: 前は読み込みが全部終わるまで
    /// (iCloud の動画 30 本なら何分も)「動画を読み込んでいます」のまま止まらなかった。すぐ止める
    @MainActor
    func testCancelWhileWaitingForImportStopsAtOnce() async throws {
        let m = EditorModel()
        m.subtitlesOn = false
        m.stage(names: ["動画1"]) { _ in
            try? await Task.sleep(nanoseconds: 60_000_000_000)        // iCloud から受け取るのが遅い動画(1 分)
            return ClipLoad(url: nil, error: nil)
        }
        XCTAssertTrue(m.canCreate, "読み込み中でも「1本にまとめる」は押せる(読み込みを待ってから作る)")
        m.create()
        XCTAssertEqual(m.phase, .importing)
        try await Task.sleep(nanoseconds: 500_000_000)
        var t0 = Date()
        m.cancel()
        try await waitUntilIdle(m, timeout: 15)
        print("VAE-TEST cancel while importing: stopped after \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3, "読み込みが終わるまで止まらない")
        XCTAssertEqual(m.phase, .stopped(VAEError.cancelled.localizedDescription))
        XCTAssertTrue(m.isLoadingClips, "読み込みは続けている(並べた動画はやり直しに使う)")

        m.create()
        try await Task.sleep(nanoseconds: 300_000_000)
        t0 = Date()
        m.enteredBackground()
        try await waitUntilIdle(m, timeout: 15)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
        XCTAssertEqual(m.phase, .stopped(VAEError.backgrounded.localizedDescription))
        m.reset()
        XCTAssertFalse(m.isLoadingClips)
    }

    /// 起動したときに、前の起動で残った写し(picked/)と作業フォルダ(job-…)を消す
    func testLaunchClearsLeftoverCopiesAndJobs() throws {
        let picked = PickedMovie.copiesDir
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try Data(count: 10).write(to: picked.appendingPathComponent("left.mov"))
        let job = FileManager.default.temporaryDirectory.appendingPathComponent("job-leftover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        try Data(count: 10).write(to: job.appendingPathComponent("x.mp4"))
        EditorModel.clearLeftovers()
        XCTAssertFalse(FileManager.default.fileExists(atPath: picked.path), "写した動画が残っている")
        XCTAssertFalse(FileManager.default.fileExists(atPath: job.path), "作業フォルダが残っている")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path), "ほかの一時ファイルは消さない")
    }

    // MARK: - 写真への保存と書き出し直し

    /// 写真に保存している途中で書き出し直した(音楽なし): 前は、保存の途中で前の動画のファイルを消し(保存に失敗)、
    /// 保存が終わると新しい動画を「保存した」にしていた(「完了」で確かめず、直した動画が消える)
    @MainActor
    func testRerenderWhileSavingKeepsTheFileAndDoesNotMarkTheNewVideoSaved() async throws {
        executionTimeAllowance = 480                                   // 書き出し 2 回
        let first = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let lib = GatedPhotoLibrary()
        let m = EditorModel()
        m.photoLibrary = lib
        m.slowSaveNotice = .seconds(600)
        let id = m.present(first)
        let old = try XCTUnwrap(m.outputURL)
        m.saveToPhotos(id)
        try await waitFor(timeout: 10, "保存が始まる") { m.isSaving(id) }
        m.rerender(id, .music(false))                                  // 保存の途中で「音楽なし」に
        XCTAssertTrue(m.isBusy)
        try await waitUntilIdle(m, timeout: 300)
        XCTAssertEqual(m.phase, .done, "\(m.phase)")
        let new = try XCTUnwrap(m.result(id)?.outputURL)
        XCTAssertNotEqual(new, old)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "保存の途中で前の動画のファイルを消した")
        lib.open.value = true
        try await waitFor(timeout: 10, "保存が終わる") { !m.isSaving(id) }
        XCTAssertEqual(lib.saved.value, [old], "前の動画を保存できなかった")
        XCTAssertFalse(m.result(id)?.savedToPhotos ?? true, "保存していない新しい動画を「保存した」にした")
        XCTAssertTrue(m.hasUnsavedResults, "「完了」で保存を確かめない")
        XCTAssertEqual(m.resultMessage, EditorModel.savedOlderVersionMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "保存が終わった後に前の動画のファイルを消していない")
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
        m.reset()
    }

    // MARK: - 空き容量

    /// 書き出す分の空きが無ければ、音を作って書き出し始める前に止める(前は書き出しの最後で失敗するまで待たせた)。
    /// 解析の途中の空き容量の不足は、その動画を外して続けず、全体を止める
    func testExportStopsEarlyWhenThereIsNoRoom() async throws {
        executionTimeAllowance = 480
        let first = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        func outFolders() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: first.context.workDir.path)) ?? []).filter { $0.hasPrefix("out-") }.count
        }
        let before = outFolders()
        DiskSpace.shared.setForTesting(DiskSpace.neededForExport(seconds: 0) - 1)
        let t0 = Date()
        do {
            _ = try await EditPipeline.rerender(first.context, stage: "書き出し直し")
            XCTFail("空きが無いのに書き出した")
        } catch {
            XCTAssertEqual(error as? VAEError, .diskFull, "\(error)")
        }
        print("VAE-TEST no room: stopped after \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10, "書き出しを始めてから失敗している")
        XCTAssertEqual(outFolders(), before, "書き出しのフォルダが残っている")
        XCTAssertGreaterThan(DiskSpace.neededForExport(seconds: 60), DiskSpace.neededForExport(seconds: 10))

        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertEqual(EditPipeline.stopsAll(full, cancelled: false) as? VAEError, .diskFull)
        XCTAssertEqual(EditPipeline.stopsAll(VAEError.diskFull, cancelled: false) as? VAEError, .diskFull)
        XCTAssertNil(EditPipeline.stopsAll(VAEError.unreadableVideo("a"), cancelled: false))
        XCTAssertTrue(EditPipeline.stopsAll(VAEError.unreadableVideo("a"), cancelled: true) is CancellationError)
    }

    // MARK: - 解析

    /// 映像が少し遅れて始まる動画(最初のコマの時刻が 0 より後。ほかのアプリで書き出した動画など):
    /// 前は最初のコマが取り出せないと、動画ごと「読み取れませんでした」にしていた。黒いコマとして扱い、残りを使う
    func testVideoWhosePictureStartsLateIsStillUsed() async throws {
        let url = dir.appendingPathComponent("late.mov")
        try await SyntheticVideo.write(to: url, width: 320, height: 180, seconds: 4, pattern: .scene(seed: 2), startOffset: 0.4)
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        let firstFails = (try? await gen.image(at: .zero)) == nil
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let vt = try XCTUnwrap(tracks.first)
        let range = try await vt.load(.timeRange)
        print("VAE-TEST late start: track \(range.start.seconds)-\(range.end.seconds) s, frame at 0 fails = \(firstFails)")
        let a = VideoAnalyzer()
        a.useSemantics = false
        let c = try await a.analyze(url: url, idx: 0, name: "late", fallbackCreated: 0)
        XCTAssertGreaterThan(c.frames.count, 6)
        XCTAssertEqual(c.frames.count, c.emb.count)
        if firstFails { XCTAssertLessThan(c.frames[0].bright, 8, "取り出せない最初のコマは黒として扱う") }
        XCTAssertGreaterThan(c.frames.last?.bright ?? 0, 40)
    }

    // MARK: - 音声認識

    /// 認識の処理を渡す前に止めても、渡したときに止める。止めたら、認識の知らせを待たずにすぐ返す
    /// (前は、その間に止めると、時間切れ(動画の長さの 3 倍・最低 60 秒)まで「中止しています」のまま待った)
    func testSpeechCancelBeforeTheTaskStartsStillStopsIt() async {
        let p = SpeechDetector.Pending()
        p.cancel()
        let t = FakeRecognition()
        p.set(t)
        XCTAssertTrue(t.cancelled, "止めた後に渡した認識の処理が止まらない")

        let q = SpeechDetector.Pending()
        let t0 = Date()
        do {
            _ = try await withCheckedThrowingContinuation { (c: CheckedContinuation<[TranscriptWord], Error>) in
                q.attach(c)
                q.set(FakeRecognition())                               // 止めても知らせを返さない認識
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { q.cancel() }
            }
            XCTFail("止めたのに結果が返った")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 2)
        XCTAssertFalse(q.claim(), "結果を 2 度返せてしまう")
    }

    /// 長い会話は、会話の切れ目で 55 秒までに分けて認識する(1 つの区間が失敗しても、ほかの区間の字幕は残す)
    func testLongSpeechIsSplitAtPausesForOnDeviceRecognition() {
        func c(_ d: Double, _ v: [[Double]]) -> [[Double]] { SpeechDetector.chunks(duration: d, voiced: v).map { [$0.start, $0.end] } }
        XCTAssertEqual(c(50, []), [[0, 50]], "短い音声は分けない(前と同じく 1 度に認識)")
        XCTAssertEqual(c(130, []), [[0, 55], [55, 110], [110, 130]])
        XCTAssertEqual(c(130, [[50, 60]]), [[0, 50], [50, 105], [105, 130]], "会話の途中で切らず、会話の前で切る")
        XCTAssertEqual(c(130, [[30, 60]]), [[0, 55], [55, 110], [110, 130]], "切れ目が遠すぎるときは上限で切る")
        XCTAssertEqual(c(80, [[44, 52], [50, 58]]), [[0, 44], [44, 80]], "重なる会話はたどる")
        XCTAssertEqual(c(0, []), [])
        // どんな会話でも: 区間はつながっていて、全体を覆い、どれも 55 秒まで
        var seed: UInt64 = 7
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        for _ in 0..<50 {
            let d = 30 + rnd() * 600
            var v: [[Double]] = []
            var t = rnd() * 3
            while t < d { let len = 0.5 + rnd() * 30; v.append([t, min(d, t + len)]); t += len + rnd() * 2 }
            let parts = SpeechDetector.chunks(duration: d, voiced: v)
            XCTAssertEqual(parts.first?.start, 0)
            XCTAssertEqual(parts.last?.end ?? 0, d, accuracy: 1e-9)
            for (a, b) in zip(parts, parts.dropFirst()) { XCTAssertEqual(a.end, b.start) }
            XCTAssertTrue(parts.allSatisfy { $0.end - $0.start <= SpeechDetector.chunkMax + 1e-9 && $0.end > $0.start }, "\(parts)")
        }
        let w = SpeechDetector.offset([TranscriptWord(s: 1, e: 1.5, w: "はい")], by: 55)
        XCTAssertEqual(w.first?.s ?? 0, 56, accuracy: 1e-9)
        XCTAssertEqual(w.first?.e ?? 0, 56.5, accuracy: 1e-9)
    }

    /// 分けた区間の音声を、元の音声の正しい場所から写す
    func testSpeechChunkExtractionKeepsTheRightPart() throws {
        let url = dir.appendingPathComponent("mono.caf")
        let sr = 16000.0
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false))
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            // 1 秒ごとに大きさの違う音(その秒の番号 × 0.005)
            let n = Int(sr) * 70
            let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)))
            let ch = try XCTUnwrap(buf.floatChannelData)
            for i in 0..<n { ch[0][i] = Float(i / Int(sr)) * 0.005 }
            buf.frameLength = AVAudioFrameCount(n)
            try file.write(from: buf)
        }
        let part = dir.appendingPathComponent("part.caf")
        try SpeechDetector.extract(from: url, start: 55, end: 70, to: part)
        let f = try AVAudioFile(forReading: part)
        XCTAssertEqual(Double(f.length) / sr, 15, accuracy: 0.01)
        let rb = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)))
        try f.read(into: rb)
        let ch = try XCTUnwrap(rb.floatChannelData)
        XCTAssertEqual(Double(ch[0][100]), 55 * 0.005, accuracy: 0.001, "区間の始まりの音ではない")
        XCTAssertEqual(Double(ch[0][Int(rb.frameLength) - 100]), 69 * 0.005, accuracy: 0.001, "区間の終わりの音ではない")
    }

    /// 音声認識を断った・制限されているときの知らせ: 設定アプリで変えられるかどうかも伝える
    /// (前は、許可の画面で断ると「設定アプリで許可できます」が出なかった。制限は設定アプリの許可では変えられない)
    func testSpeechReasonsTellWhetherSettingsCanFixIt() {
        XCTAssertNil(SpeechDetector.reason(onDevice: true, status: .authorized))
        XCTAssertEqual(SpeechDetector.reason(onDevice: true, status: .denied),
                       "音声認識が許可されていないため、字幕は付けていません（設定アプリで許可できます）")
        XCTAssertEqual(SpeechDetector.reason(onDevice: true, status: .restricted),
                       "この端末では音声認識が制限されているため、字幕は付けていません")
        XCTAssertEqual(SpeechDetector.reason(onDevice: false, status: .authorized),
                       "この端末では日本語の音声認識（端末内）が使えないため、字幕は付けていません")
    }

    /// 足した文言も、数字・英字と日本語の間に半角スペースを入れない
    @MainActor
    func testNewMessagesFollowTheCopyRules() {
        let texts = [VAEError.noneLoaded.localizedDescription, VAEError.sampleFailed.localizedDescription,
                     EditorModel.savedOlderVersionMessage, SpeechDetector.partialFailureNote,
                     SpeechDetector.reason(onDevice: true, status: .restricted) ?? ""]
        for t in texts {
            XCTAssertFalse(t.isEmpty)
            XCTAssertFalse(t.contains(" "), t)
        }
    }
}
