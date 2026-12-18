import Foundation
import PhotosUI
import SwiftUI
import VAECore

/// 画面の状態と、編集の実行(解析 → 計画 → 書き出し)
@MainActor
final class EditorModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case importing
        case working
        case done
        case failed(String)
    }

    @Published var pickerItems: [PhotosPickerItem] = [] {
        didSet { if phase != .working && phase != .importing { phase = .idle } }
    }
    @Published var styleID: String = EditStyle.defaultStyle.id
    /// 会話を字幕にする(端末内の音声認識。初めて使うときに許可を求める)
    @Published var subtitlesOn = true
    /// 冒頭に撮影日を出す
    @Published var titleOn = true
    /// 会話・字幕についての知らせ(音声認識を使えなかった理由など)
    @Published private(set) var notes: [String] = []
    /// サンプル動画で作っている
    @Published private(set) var usingSamples = false
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var status: String = ""
    @Published private(set) var outputURL: URL?
    @Published private(set) var plan: EditPlan?
    @Published private(set) var outputSize = CGSize(width: 16, height: 9)
    @Published private(set) var savedToPhotos = false
    @Published var saveMessage: String?

    private var task: Task<Void, Never>?
    private var workDir: URL?

    var style: EditStyle { EditStyle.named(styleID) }
    var canStart: Bool { !pickerItems.isEmpty && phase != .working && phase != .importing }
    var isBusy: Bool { phase == .working || phase == .importing }

    func start() {
        guard canStart else { return }
        begin(items: pickerItems, samples: false)
    }

    /// 写真に動画が無くても試せるように、コードで描いたサンプル動画で作る
    func startWithSamples() {
        guard !isBusy else { return }
        begin(items: [], samples: true)
    }

    private func begin(items: [PhotosPickerItem], samples: Bool) {
        let style = self.style
        var options = EditPipeline.Options()
        options.subtitles = subtitlesOn
        options.title = titleOn
        usingSamples = samples
        notes = []
        cleanup()
        phase = .importing
        progress = 0
        status = "動画を読み込んでいます"
        outputURL = nil
        plan = nil
        savedToPhotos = false
        task = Task { [weak self] in
            await self?.run(items: items, samples: samples, style: style, options: options)
        }
    }

    func cancel() {
        task?.cancel()
    }

    func reset() {
        cancel()
        cleanup()
        pickerItems = []
        notes = []
        usingSamples = false
        phase = .idle
        progress = 0
        status = ""
        outputURL = nil
        plan = nil
    }

    private func run(items: [PhotosPickerItem], samples: Bool, style: EditStyle, options: EditPipeline.Options) async {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("job-\(UUID().uuidString)", isDirectory: true)
        workDir = work
        var options = options
        do {
            var inputs: [EditPipeline.Input] = []
            let base = Date().timeIntervalSince1970
            if samples {
                status = "サンプル動画を用意しています"
                let made = try await SampleVideoMaker.make(in: work.appendingPathComponent("samples")) { [weak self] p in
                    Task { @MainActor in self?.progress = 0.05 * p }
                }
                for (i, m) in made.enumerated() {
                    inputs.append(EditPipeline.Input(url: m.0, name: m.1, fallbackCreated: base + Double(i)))
                }
            }
            for (i, item) in items.enumerated() {
                try Task.checkCancellation()
                status = "動画を読み込んでいます(\(i + 1)/\(items.count))"
                progress = 0.05 * Double(i) / Double(items.count)
                let name = "動画\(i + 1)"
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw VAEError.loadFailed(name) }
                inputs.append(EditPipeline.Input(url: movie.url, name: name, fallbackCreated: base + Double(i)))
            }
            // 字幕を選んでいれば、ここで初めて音声認識の許可を求める(端末内だけで認識する)
            if options.subtitles && SpeechDetector.onDeviceAvailable && !SpeechDetector.authorized {
                options.subtitles = await SpeechDetector.requestAuthorization()
                if !options.subtitles { notes.append("音声認識が許可されていないため、字幕は付けていません") }
            }
            phase = .working
            let pipeline = EditPipeline()
            pipeline.options = options
            let out = try await pipeline.run(inputs: inputs, style: style, workDir: work) { [weak self] p, s in
                Task { @MainActor in
                    self?.progress = 0.05 + 0.95 * p
                    self?.status = s
                }
            }
            for input in inputs { try? FileManager.default.removeItem(at: input.url) }   // 写した素材は消す(元の写真は残る)
            for n in out.speechNotes where options.subtitles && !notes.contains(n) { notes.append(n) }
            outputURL = out.videoURL
            plan = out.plan
            outputSize = CGSize(width: out.render.width, height: out.render.height)
            progress = 1
            status = out.plan.warning ?? "できあがりました(\(String(format: "%.0f", out.render.duration)) 秒)"
            phase = .done
        } catch is CancellationError {
            phase = .failed(VAEError.cancelled.localizedDescription)
        } catch let e as VAEError {
            phase = .failed(e.localizedDescription)
        } catch {
            phase = .failed("処理中に問題が起きました(\(error.localizedDescription))。もう一度お試しください。")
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
