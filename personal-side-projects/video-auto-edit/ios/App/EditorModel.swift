import Foundation
import PhotosUI
import SwiftUI
import UIKit
import VAECore

/// 画面の状態と、編集の実行(解析 → 計画 → 書き出し)
@MainActor
final class EditorModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case importing
        case working
        case done
        /// 利用者が止めた・アプリが裏に回って止めた(エラーではない。灰色で知らせて、やり直せる)
        case stopped(String)
        case failed(String)
    }

    /// 編集する動画の出どころ
    enum Source {
        case picker([PhotosPickerItem])
        /// 端末のファイル(テストで使う。写真から選んだときと同じく、写したものとして扱い、終わったら消す)
        case files([URL])
        case samples
    }

    @Published var pickerItems: [PhotosPickerItem] = [] {
        didSet { if !isBusy { phase = .idle } }
    }
    @Published var styleID: String = EditStyle.defaultStyle.id
    /// 会話を字幕にする(端末内の音声認識。初めて使うときに許可を求める)
    @Published var subtitlesOn = true
    /// 冒頭に撮影日を出す
    @Published var titleOn = true
    /// 会話・字幕・使わなかった動画についての知らせ
    @Published private(set) var notes: [String] = []
    /// サンプル動画で作っている
    @Published private(set) var usingSamples = false
    @Published private(set) var phase: Phase = .idle {
        didSet {
            // 長い処理の間は画面を自動でロックしない(ロックされると裏に回って処理が止まるため)
            UIApplication.shared.isIdleTimerDisabled = isBusy
        }
    }
    @Published private(set) var progress: Double = 0
    @Published private(set) var status: String = ""
    @Published private(set) var outputURL: URL?
    @Published private(set) var plan: EditPlan?
    @Published private(set) var outputSize = CGSize(width: 16, height: 9)
    @Published private(set) var savedToPhotos = false
    @Published var saveMessage: String?
    /// 字幕の直し(書き出したときの字幕に対して、今の動画に入れてある直し)。字幕の無い動画では nil
    @Published private(set) var subtitleEdits: SubtitleEditList?
    /// 字幕を直した書き出しについての知らせ(止めた・失敗したときは前の動画のまま)
    @Published private(set) var subtitleMessage: String?
    /// 最初に書き出した字幕(直すときの元。時刻は完成動画の中の時刻)
    private(set) var subtitleBase: [SubtitleEvent] = []
    /// 解析をやり直さずに書き出し直すための材料(元の動画は作業フォルダに移して残してある)
    private(set) var renderContext: EditPipeline.RenderContext?
    /// 書き出しの短辺(1080 = フル HD)。テストでは小さくして速くする
    var renderShortSide = VAEApp.screenshotMode && !ScreenshotHooks.fullResolution ? 540 : 1080

    private var task: Task<Void, Never>?
    private var workDir: URL?
    /// 今の編集の番号。古い編集の進み具合・結果は画面に出さない(終わった後に遅れて届く知らせを捨てる)
    private var job = 0
    /// 止めた理由(裏に回った / 利用者が中止)
    private enum StopReason { case user, background }
    private var stopReason: StopReason?
    private var lastSource: Source?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var style: EditStyle { EditStyle.named(styleID) }
    var canStart: Bool { !pickerItems.isEmpty && !isBusy }
    /// できあがった動画の字幕を直せる(字幕があり、元の動画を残してある)
    var canEditSubtitles: Bool { phase == .done && renderContext != nil && subtitleEdits != nil && !subtitleBase.isEmpty }
    var isBusy: Bool { phase == .working || phase == .importing }
    /// 止めた・失敗したあとに「もう一度作る」を出す
    var canRetry: Bool {
        guard !isBusy, lastSource != nil else { return false }
        switch phase {
        case .stopped, .failed: return true
        default: return false
        }
    }

    func start() {
        guard canStart else { return }
        begin(.picker(pickerItems))
    }

    /// 写真に動画が無くても試せるように、コードで描いたサンプル動画で作る
    func startWithSamples() {
        guard !isBusy else { return }
        begin(.samples)
    }

    /// 止めた・失敗した編集を、同じ動画・同じ設定でやり直す
    func retry() {
        guard canRetry, let src = lastSource else { return }
        begin(src)
    }

    func begin(_ source: Source) {
        guard !isBusy else { return }
        let style = self.style
        var options = EditPipeline.Options()
        options.subtitles = subtitlesOn
        options.title = titleOn
        if case .samples = source { usingSamples = true } else { usingSamples = false }
        if usingSamples && ScreenshotHooks.demoSubtitles && subtitlesOn {
            // 画面のレビュー用(-VAEScreenshots のときだけ): 見本の字幕をそのまま焼き込む。音声認識はしない
            options.subtitles = false
            options.fixedSubtitles = ScreenshotHooks.demoSubtitleEvents
        }
        lastSource = source
        notes = []
        stopReason = nil
        cleanup()
        Self.clearOldJobs()                                            // アプリが途中で終了したときの作業フォルダの残り
        clearSubtitleEditing()
        if case .files = source {} else { PickedMovie.clearCopies() }     // 前の編集で写した動画が残っていれば消す
        job += 1
        let id = job
        phase = .importing
        progress = 0
        status = "動画を読み込んでいます"
        outputURL = nil
        plan = nil
        savedToPhotos = false
        saveMessage = nil
        let short = renderShortSide
        task = Task { [weak self] in
            await self?.run(source: source, style: style, options: options, short: short, job: id)
        }
    }

    func cancel() {
        guard isBusy else { return }
        stopReason = stopReason ?? .user
        task?.cancel()
    }

    /// アプリが裏に回った(画面のロック・ほかのアプリ)。長い処理は続けられないので、きれいに止めて、やり直せるようにする
    func enteredBackground() {
        guard isBusy else { return }
        stopReason = .background
        if backgroundTask == .invalid {
            // 止める処理(書き出しの取り消し・一時ファイルの片付け)の間だけ、少し時間をもらう
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "vae-stop") { [weak self] in
                Task { @MainActor in self?.endBackgroundTask() }
            }
        }
        task?.cancel()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    func reset() {
        task?.cancel()
        job += 1                                                       // 止めた編集の知らせは捨てる
        cleanup()
        pickerItems = []
        notes = []
        usingSamples = false
        lastSource = nil
        stopReason = nil
        phase = .idle
        progress = 0
        status = ""
        outputURL = nil
        plan = nil
        clearSubtitleEditing()
    }

    private func clearSubtitleEditing() {
        renderContext = nil
        subtitleBase = []
        subtitleEdits = nil
        subtitleMessage = nil
    }

    /// 前の起動で残った作業フォルダ(job-…)を消す。作った動画・写した元の動画はここにしか無い(元の写真は残る)
    static func clearOldJobs() {
        let tmp = FileManager.default.temporaryDirectory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: tmp.path) else { return }
        for n in names where n.hasPrefix("job-") {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(n, isDirectory: true))
        }
    }

    /// 写した動画を、この編集の作業フォルダに移す。字幕を直して書き出し直すときに使い、「最初から」・次の編集・失敗で
    /// 作業フォルダごと消える(元の写真の動画は残る)。移せなかったものは編集の終わりに消し、書き出し直しはできないことにする
    static func moveCopiesIntoWork(_ inputs: inout [EditPipeline.Input], copies: inout [URL], work: URL) -> Bool {
        let dir = work.appendingPathComponent("sources", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return false
        }
        var ok = true
        for i in inputs.indices {
            let src = inputs[i].url
            guard let k = copies.firstIndex(of: src) else { continue }
            let dst = dir.appendingPathComponent("\(i)-\(src.lastPathComponent)")
            do {
                try FileManager.default.moveItem(at: src, to: dst)
                inputs[i].url = dst
                copies.remove(at: k)
            } catch {
                ok = false
            }
        }
        return ok
    }

    private func setProgress(_ p: Double, _ s: String?, job id: Int) {
        guard id == job, isBusy else { return }                       // 終わった後に遅れて届いた知らせは捨てる
        progress = max(progress, min(1, p))
        if let s { status = s }
    }

    private func run(source: Source, style: EditStyle, options: EditPipeline.Options, short: Int, job id: Int) async {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("job-\(UUID().uuidString)", isDirectory: true)
        workDir = work
        var options = options
        var copies: [URL] = []                                         // 写した素材(元の写真は残る)
        defer {
            for u in copies { try? FileManager.default.removeItem(at: u) }
            endBackgroundTask()
        }
        do {
            var inputs: [EditPipeline.Input] = []
            var loadSkipped: [String] = []
            let base = Date().timeIntervalSince1970
            switch source {
            case .samples:
                status = "サンプル動画を用意しています"
                // 画面のレビュー用(-VAEScreenshots のときだけ): 短すぎて使えないサンプルで、本当のエラーの画面を出す
                let seconds = ScreenshotHooks.tooShortSamples ? 0.15 : 7
                let made = try await SampleVideoMaker.make(in: work.appendingPathComponent("samples"),
                                                           seconds: seconds) { [weak self] p in
                    Task { @MainActor in self?.setProgress(0.05 * p, nil, job: id) }
                }
                for (i, m) in made.enumerated() {
                    inputs.append(EditPipeline.Input(url: m.0, name: m.1, fallbackCreated: base + Double(i)))
                }
            case .files(let urls):
                copies = urls
                for (i, u) in urls.enumerated() {
                    inputs.append(EditPipeline.Input(url: u, name: "動画\(i + 1)", fallbackCreated: base + Double(i)))
                }
            case .picker(let items):
                for (i, item) in items.enumerated() {
                    try Task.checkCancellation()
                    status = "動画を読み込んでいます(\(i + 1)/\(items.count))"
                    progress = 0.05 * Double(i) / Double(items.count)
                    let name = "動画\(i + 1)"
                    // 1 本が読めなくても(iCloud から取れない・壊れている)、残りで作る
                    let movie: PickedMovie?
                    do {
                        movie = try await item.loadTransferable(type: PickedMovie.self)
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        movie = nil
                    }
                    guard let movie else {
                        loadSkipped.append(name)
                        continue
                    }
                    copies.append(movie.url)
                    inputs.append(EditPipeline.Input(url: movie.url, name: name, fallbackCreated: base + Double(i)))
                }
                if inputs.isEmpty { throw VAEError.loadFailed(loadSkipped.first ?? "動画1") }
            }
            try Task.checkCancellation()
            let sourcesKept = Self.moveCopiesIntoWork(&inputs, copies: &copies, work: work)
            // 字幕を選んでいれば、ここで初めて音声認識の許可を求める(端末内だけで認識する)
            if options.subtitles && SpeechDetector.onDeviceAvailable && !SpeechDetector.authorized {
                options.subtitles = await SpeechDetector.requestAuthorization()
                if !options.subtitles { notes.append("音声認識が許可されていないため、字幕は付けていません") }
            }
            try Task.checkCancellation()
            phase = .working
            let pipeline = EditPipeline()
            pipeline.options = options
            pipeline.shortSide = short
            let out = try await pipeline.run(inputs: inputs, style: style, workDir: work) { [weak self] p, s in
                Task { @MainActor in self?.setProgress(0.05 + 0.95 * p, s, job: id) }
            }
            guard id == job else { return }
            if !loadSkipped.isEmpty { notes.append(EditPipeline.skippedWarning(loadSkipped)) }
            if let w = out.plan.warning, !notes.contains(w) { notes.insert(w, at: 0) }
            for n in out.speechNotes where options.subtitles && !notes.contains(n) { notes.append(n) }
            present(out, rerenderable: sourcesKept)
            if ScreenshotHooks.exportFrames {
                let (url, sid, hasTitle, subs, dur) = (out.videoURL, style.id, options.title && out.context.text.title != nil,
                                                       out.subtitles, out.render.duration)
                Task.detached {
                    await ScreenshotHooks.exportFrames(of: url, style: sid, hasTitle: hasTitle, subtitles: subs, duration: dur)
                }
            }
        } catch {
            guard id == job else { return }
            let e = VAEError.from(error)
            switch (stopReason, e as? VAEError) {
            case (.background?, _):
                phase = .stopped(VAEError.backgrounded.localizedDescription)
            case (.user?, _), (_, .cancelled?):
                phase = .stopped(VAEError.cancelled.localizedDescription)
            case (_, let v?):
                phase = .failed(v.localizedDescription)
            default:
                phase = .failed("処理中に問題が起きました(\(e.localizedDescription))。もう一度お試しください。")
            }
            cleanup()                                                  // 途中まで作ったものは残さない
        }
    }

    /// 書き出した結果を画面に出す(できあがり)。字幕があれば、後から直せるようにする。
    /// rerenderable = 元の動画を作業フォルダに残してあり、解析をやり直さずに書き出し直せる
    func present(_ out: EditPipeline.Output, rerenderable: Bool = true) {
        workDir = out.context.workDir                                  // 作った動画・残した元の動画は「最初から」で消す
        outputURL = out.videoURL
        plan = out.plan
        outputSize = CGSize(width: out.render.width, height: out.render.height)
        renderContext = rerenderable ? out.context : nil
        subtitleBase = out.subtitles
        subtitleEdits = out.subtitles.isEmpty ? nil : SubtitleEditList(events: out.subtitles)
        subtitleMessage = nil
        savedToPhotos = false
        progress = 1
        status = "できあがりました(\(String(format: "%.0f", out.render.duration)) 秒)"
        phase = .done
    }

    /// 直した字幕で書き出し直す(解析・場面の選び直しはしない)。止めた・失敗したときは前の動画のまま
    func rerenderSubtitles(_ edits: SubtitleEditList) {
        guard canEditSubtitles, let ctx = renderContext, let old = outputURL else { return }
        let events = edits.apply(to: subtitleBase, layout: ctx.subtitleLayout)
        stopReason = nil
        job += 1
        let id = job
        subtitleMessage = nil
        saveMessage = nil
        phase = .working
        progress = 0
        status = "字幕を直して書き出しています"
        task = Task { [weak self] in
            await self?.runRerender(ctx, events: events, edits: edits, old: old, job: id)
        }
    }

    private func runRerender(_ ctx: EditPipeline.RenderContext, events: [SubtitleEvent], edits: SubtitleEditList,
                             old: URL, job id: Int) async {
        defer { endBackgroundTask() }
        do {
            let out = try await EditPipeline.rerender(ctx, subtitles: events) { [weak self] p, s in
                Task { @MainActor in self?.setProgress(p, s, job: id) }
            }
            guard id == job else {
                try? FileManager.default.removeItem(at: out.videoURL)
                return
            }
            if out.videoURL != old { try? FileManager.default.removeItem(at: old) }
            outputURL = out.videoURL
            plan = out.plan
            outputSize = CGSize(width: out.render.width, height: out.render.height)
            subtitleEdits = edits
            savedToPhotos = false
            progress = 1
            let changed = edits.editedCount + edits.removedCount
            status = "字幕を直しました(\(changed) か所、\(String(format: "%.0f", out.render.duration)) 秒)"
            phase = .done
        } catch {
            guard id == job else { return }
            // 前の動画はそのまま残っている。灰色の知らせにして、できあがりの画面に戻す
            switch stopReason {
            case .background?:
                subtitleMessage = "字幕の書き出し直しは、アプリが裏に回ったので止めました。前の動画のままです"
            case .user?:
                subtitleMessage = "字幕の書き出し直しを中止しました。前の動画のままです"
            case nil:
                if error is CancellationError {
                    subtitleMessage = "字幕の書き出し直しを中止しました。前の動画のままです"
                } else {
                    let e = VAEError.from(error)
                    subtitleMessage = "字幕を直した書き出しに失敗しました(\(e.localizedDescription))。前の動画のままです"
                }
            }
            stopReason = nil
            progress = 1
            status = "できあがりました"
            phase = .done
        }
    }

    func saveToPhotos() {
        guard let url = outputURL else { return }
        Task {
            do {
                try await PhotoSaver.save(videoAt: url)
                savedToPhotos = true
                saveMessage = "写真に保存しました"
            } catch {
                saveMessage = (error as? VAEError)?.localizedDescription ?? error.localizedDescription
            }
        }
    }

    private func cleanup() {
        if let w = workDir { try? FileManager.default.removeItem(at: w) }
        workDir = nil
    }
}
