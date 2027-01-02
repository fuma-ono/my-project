import AVFoundation
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import VAECore

/// 画面の行き先(ホーム → 作る前の確認 → できあがり)
enum Route: Hashable {
    case prepare
    case result(UUID)
}

/// 選んだ動画(作る前の確認の画面に並べる)。写真から選んだ動画・サンプル動画は、アプリの一時フォルダに写してある
struct StagedClip: Identifiable {
    let id = UUID()
    var name: String
    /// 写した動画(読み込み中・読み込めなかったときは nil)
    var url: URL?
    var thumbnail: UIImage?
    var duration: Double?
    var day: TitlePlanner.Day?
    var loading = true
    var failed = false
    /// 読み込めなかった理由が分かっているとき(空き容量の不足・対応していない形式)。画面のエラーのカードに出す
    var failure: VAEError?
}

/// 1 本の動画の読み込みの結果(写した場所。読めなければ nil と、その理由)
struct ClipLoad: Sendable {
    var url: URL?
    var error: Error?
}

/// できあがった 1 本(同じ素材から SNS 用(縦)も作れるので、複数持つ)
struct EditResult: Identifiable {
    let id = UUID()
    var outputURL: URL
    var plan: EditPlan
    var outputSize: CGSize
    var duration: Double
    var styleID: String
    /// 解析をやり直さずに書き出し直すための材料(元の動画を作業フォルダに残せなかったときは nil)
    var context: EditPipeline.RenderContext?
    /// 最初に書き出した字幕(直すときの元。時刻は完成動画の中の時刻)
    var subtitleBase: [SubtitleEvent]
    /// 今の動画に入れてある字幕の直し。字幕の無い動画では nil
    var subtitleEdits: SubtitleEditList?
    /// 今の動画に焼き込んである字幕
    var subtitleEvents: [SubtitleEvent]
    /// 使わなかった動画・字幕についての知らせ
    var baseNotes: [String]
    var savedToPhotos = false
    /// 今のコマを写真として保存した時刻(できあがりの動画の中の秒。書き出し直すと消す)
    var stillSavedAt: Double?
    var fromSample = false
    /// この動画から作った(SNS 用)ときの、元のできあがり
    var parentID: UUID?
    var thumbnail: UIImage?
    /// 写真に保存した動画の目印(PHAsset の localIdentifier。「Instagramにシェア」で使う)。書き出し直すと消す
    var photosLocalID: String?
    /// 「AIに再編集を依頼」で作ったときのスタイルの名前(カードの名前「ゆったり」「ナチュラル」「エネルギッシュ」)と、反映した内容
    var reeditName: String?
    var reeditApplied: [String] = []

    var style: EditStyle { EditStyle.named(styleID) }
    var musicOn: Bool { context?.music ?? true }
    var canEditSubtitles: Bool { context != nil && subtitleEdits != nil && !subtitleBase.isEmpty }
    /// 知らせ(素材が少なくて SNS が短くなったときの知らせを足す)
    var notes: [String] { baseNotes + EditResult.lengthNotes(styleID: styleID, duration: duration) }
    /// 撮影日(使った場面の動画のいちばん早い日)
    var day: TitlePlanner.Day? {
        guard let clips = context?.clips else { return nil }
        let used = Set(plan.segments.map { $0.clip })
        return clips.filter { used.contains($0.idx) }.compactMap { $0.captureDate.flatMap(TitlePlanner.Day.init(iso:)) }.min()
    }

    /// SNS 用が 15 秒より短くなったときの知らせ
    static func lengthNotes(styleID: String, duration: Double) -> [String] {
        guard styleID == EditStyle.sns.id, duration > 0, duration < 15 else { return [] }
        return ["素材が少ないため\(Format.wholeSeconds(duration))秒になりました。動画を増やすと長くなります"]
    }
}

/// 画面の状態と、編集の実行(読み込み → 解析 → 計画 → 書き出し)と、できあがりの直し(字幕・音楽・場面・SNS 用)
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
        /// 作る前の確認の画面に並べた動画(写真から選んだもの・サンプル)
        case staged
        /// 端末のファイル(テストで使う。写したものとして扱い、終わったら作業フォルダに移すか消す)
        case files([URL])
    }

    /// できあがりの直し(解析・場面の選び直しはしない)
    enum Change {
        case subtitles(SubtitleEditList)
        case music(Bool)
        /// 外す場面(できあがりの計画の区間の番号)
        case removeScenes([Int])
        /// 「動画を編集する」の画面の直しをまとめて(切り取り・外す場面・字幕・音楽・撮影日のタイトル・画質。EditTrim.application)
        case edits(EditApplication)
    }

    @Published var path: [Route] = []
    /// 写真から選んだ動画(PhotosPicker の選択)。変わったら RootView が usePicked を呼ぶ
    @Published var pickerItems: [PhotosPickerItem] = []
    @Published private(set) var clips: [StagedClip] = []
    /// 並べている動画がサンプル
    @Published private(set) var stagedSamples = false
    @Published private(set) var isLoadingClips = false
    @Published var styleID: String = EditStyle.defaultStyle.id
    /// 会話を字幕にする(端末内の音声認識。初めて使うときに許可を求める)
    @Published var subtitlesOn = true
    /// 冒頭に撮影日を出す(SNS では出さない)
    @Published var titleOn = true
    /// BGM(作る前の確認の「詳細設定」。おまかせ = true / なし = false)。できあがりの「音楽」で後から変えられる
    @Published var bgmOn = true
    /// 画質(作る前の確認の「詳細設定」。標準 1080p / 軽め 720p)
    @Published var quality: RenderQuality = .standard
    @Published private(set) var phase: Phase = .idle {
        didSet {
            // 長い処理の間は画面を自動でロックしない(ロックされると裏に回って処理が止まるため)
            UIApplication.shared.isIdleTimerDisabled = isBusy
        }
    }
    /// 失敗が一時的なもの(「もう一度作る」を出す)
    @Published private(set) var failureIsTransient = true
    @Published private(set) var progress: Double = 0
    @Published private(set) var status: String = ""
    /// 処理中の画面の見出し
    @Published private(set) var workTitle = "1本にまとめています"
    /// 書き出し直し(字幕・音楽・場面・SNS 用)の処理中の画面に出す、できあがりの絵。最初の作成では nil(使う動画の絵を重ねる)
    @Published private(set) var workingPreview: UIImage?
    @Published private(set) var results: [EditResult] = []
    /// できあがりの画面の知らせ(書き出し直しを止めた・失敗した・保存の失敗など。前の動画のまま)
    @Published var resultMessage: String?
    /// できあがった回数(完成の振動の合図)
    @Published private(set) var completions = 0

    /// 書き出しの短辺(1080 = フル HD)。テストでは小さくして速くする
    var renderShortSide: Int = {
        #if DEBUG
        if ScreenshotHooks.enabled && !ScreenshotHooks.fullResolution { return 540 }
        #endif
        return 1080
    }()

    private var task: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var workDir: URL?
    /// 今の処理の番号。古い処理の進み具合・結果は画面に出さない(終わった後に遅れて届く知らせを捨てる)
    private var job = 0
    /// 止めた理由(裏に回った / 利用者が中止)
    private enum StopReason { case user, background }
    private var stopReason: StopReason?
    private var lastSource: Source?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var style: EditStyle { EditStyle.named(styleID) }
    var isBusy: Bool { phase == .working || phase == .importing }
    var usableClips: [StagedClip] { clips.filter { !$0.failed } }
    var canCreate: Bool { Self.createEnabled(phase: phase, usableClips: usableClips.count) }
    /// 失敗のカードを出している(「1本にまとめる」は押せない。選び直すか、一時的な失敗なら「もう一度作る」)
    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// 書き出しの短辺: 画質「軽め」は 720(元が小さいとき・テスト・画面の確認用の 540 ではそれ以下のまま)。「標準」は base のまま
    nonisolated static func shortSide(base: Int, quality: RenderQuality) -> Int {
        quality == .light ? min(base, RenderQuality.light.shortSide) : base
    }

    /// 「1本にまとめる」を押せるか。処理中・失敗のカードを出している間は押せない(押しても同じエラーになるため)。
    /// 動画を選び直す・サンプルにすると、状態が idle に戻って押せるようになる
    static func createEnabled(phase: Phase, usableClips: Int) -> Bool {
        switch phase {
        case .working, .importing, .failed: return false
        case .idle, .done, .stopped: return usableClips > 0
        }
    }
    /// 止めた・失敗したあとに「もう一度作る」を出す
    var canRetry: Bool {
        guard !isBusy, lastSource != nil else { return false }
        switch phase {
        case .stopped: return true
        case .failed: return failureIsTransient
        default: return false
        }
    }

    // MARK: - 今のできあがり(画面で見ているもの。テストからも使う)

    /// 今見ているできあがり(画面の行き先の最後。無ければ最後に作ったもの)
    var current: EditResult? {
        if case .result(let id)? = path.last, let r = result(id) { return r }
        return results.last
    }
    var outputURL: URL? { current?.outputURL }
    var plan: EditPlan? { current?.plan }
    var outputSize: CGSize { current?.outputSize ?? CGSize(width: 16, height: 9) }
    var subtitleEdits: SubtitleEditList? { current?.subtitleEdits }
    var subtitleBase: [SubtitleEvent] { current?.subtitleBase ?? [] }
    var renderContext: EditPipeline.RenderContext? { current?.context }
    var notes: [String] { current?.notes ?? [] }
    var savedToPhotos: Bool { current?.savedToPhotos ?? false }
    /// できあがった動画の字幕を直せる(字幕があり、元の動画を残してある)
    var canEditSubtitles: Bool { phase == .done && (current?.canEditSubtitles ?? false) }

    func result(_ id: UUID) -> EditResult? { results.first { $0.id == id } }
    private func index(_ id: UUID) -> Int? { results.firstIndex { $0.id == id } }

    /// まだ写真に保存していない、自分の動画のできあがりがある(「完了」で確かめる)
    var hasUnsavedResults: Bool { results.contains { !$0.savedToPhotos && !$0.fromSample } }

    // MARK: - 動画を選ぶ・サンプル

    /// 写真から動画を選んだ: 一時フォルダに写し、サムネイル・長さ・撮影日を読んで、作る前の確認の画面に並べる
    func usePicked(_ items: [PhotosPickerItem]) {
        guard !isBusy, !items.isEmpty else { return }
        stage(names: items.indices.map { "動画\($0 + 1)" }) { i in
            await Self.loadPicked(items[i])
        }
    }

    /// 写真から 1 本を受け取る(アプリの一時フォルダに写す)
    static func loadPicked(_ item: PhotosPickerItem) async -> ClipLoad {
        do {
            let url = try await item.loadTransferable(type: PickedMovie.self)?.url
            return ClipLoad(url: url, error: nil)
        } catch {
            return ClipLoad(url: nil, error: error)
        }
    }

    /// 動画を作る前の確認の画面に並べる。load(i) で i 本目を読み込む(写真から選んだ動画。テストでは差し替える)。
    /// 1 本ずつ順に読み、1 本が読めなくても(iCloud から取れない・壊れている)残りを読む
    func stage(names: [String], load: @escaping @MainActor @Sendable (Int) async -> ClipLoad) {
        guard !isBusy, !names.isEmpty else { return }
        discardResults()
        phase = .idle
        stagedSamples = false
        let gen = restartStaging(names: names)
        let count = names.count
        loadTask = Task { [weak self] in
            for i in 0..<count {
                if Task.isCancelled { return }
                let r = await load(i)
                let info = await StagedClip.load(r.url)
                self?.finishLoading(i, url: r.url, name: nil, info: info, failure: Self.importFailure(r), gen: gen)
            }
            self?.doneLoading(gen)
        }
        if path != [.prepare] { path = [.prepare] }
    }

    /// 受け取れなかった理由(空き容量の不足だけを見分ける。ほかは「読み込めませんでした」)
    static func importFailure(_ r: ClipLoad, space: DiskSpace = .shared) -> VAEError? {
        guard r.url == nil else { return nil }
        if let e = r.error, VAEError.isDiskFull(e) { return .diskFull }
        // 写真の側でのコピーの失敗は、空き容量の不足でも別のエラーで届くことがあるので、空きも見る
        if space.isLow { return .diskFull }
        return nil
    }

    /// どの動画も読み込めなかったときの理由(エラーのカードに出す)
    static func noClipsError(_ clips: [StagedClip], samples: Bool, space: DiskSpace = .shared) -> VAEError {
        if clips.contains(where: { $0.failure == .diskFull }) || space.isLow { return .diskFull }
        if samples { return .sampleFailed }
        if clips.count == 1, let c = clips.first { return c.failure ?? .loadFailed(c.name) }
        return .noneLoaded
    }

    /// 写真に動画が無くても試せるように、コードで描いたサンプル動画(3 本、1920×1080)を並べる。
    /// サンプルから作った動画は、自動では写真に保存しない
    func startWithSamples() {
        guard !isBusy else { return }
        discardResults()
        phase = .idle
        pickerItems = []
        stagedSamples = true
        let gen = restartStaging(names: SampleVideoMaker.Scene.allCases.map { $0.name })
        var seconds = 7.0
        #if DEBUG
        // 画面のレビュー用(-VAEScreenshots のときだけ): 短すぎて使えないサンプルで、本当のエラーの画面を出す
        if ScreenshotHooks.tooShortSamples { seconds = 0.15 }
        // 画面のレビュー用: サンプル動画を「写真から選んだ動画」として並べる(自分の動画のときの画面 = 見出し・札のコマを撮るため)
        if ScreenshotHooks.samplesAsPicked { stagedSamples = false }
        #endif
        let dir = PickedMovie.copiesDir.appendingPathComponent("samples", isDirectory: true)
        let length = seconds
        loadTask = Task { [weak self] in
            let made = (try? await SampleVideoMaker.make(in: dir, width: 1920, height: 1080, seconds: length)) ?? []
            for (i, m) in made.enumerated() {
                if Task.isCancelled { return }
                let info = await StagedClip.load(m.0)
                self?.finishLoading(i, url: m.0, name: m.1, info: info, failure: nil, gen: gen)
            }
            self?.doneLoading(gen)
        }
        if path != [.prepare] { path = [.prepare] }
    }

    /// 前の読み込みを止め、写した動画を消して、名前だけの行を並べる
    private func restartStaging(names: [String]) -> Int {
        loadTask?.cancel()
        loadGeneration += 1
        PickedMovie.clearCopies()
        clips = names.map { StagedClip(name: $0) }
        isLoadingClips = true
        return loadGeneration
    }

    private func finishLoading(_ i: Int, url: URL?, name: String?, info: StagedClip.Info, failure: VAEError?, gen: Int) {
        guard gen == loadGeneration, clips.indices.contains(i) else { return }
        var c = clips[i]
        if let name { c.name = name }
        c.url = url
        c.loading = false
        c.failed = url == nil || !info.readable
        c.failure = url == nil ? failure : (info.readable ? nil : .unreadableVideo(c.name))
        c.thumbnail = info.thumbnail
        c.duration = info.duration
        c.day = info.day
        clips[i] = c
    }

    private func doneLoading(_ gen: Int) {
        guard gen == loadGeneration else { return }
        for i in clips.indices where clips[i].loading {
            clips[i].loading = false
            clips[i].failed = true
        }
        isLoadingClips = false
        // どれも読み込めなかった: 押せない「1本にまとめる」だけが残って行き止まりにならないように、理由と「動画を選び直す」を出す
        // (同じ動画でやり直しても同じなので「もう一度作る」は出さない)。「1本にまとめる」を押して待っている間なら、その処理が知らせる
        if !clips.isEmpty && usableClips.isEmpty && !isBusy {
            failureIsTransient = false
            phase = .failed(Self.noClipsError(clips, samples: stagedSamples).localizedDescription)
        }
    }

    /// 並べた動画のまとめ(「3本・計0:21・12月23日」)
    var clipSummary: String {
        var parts = ["\(usableClips.count)本"]
        let total = usableClips.compactMap { $0.duration }.reduce(0, +)
        if total >= 1 { parts.append("計" + Format.duration(total)) }
        if let days = Format.dayRange(usableClips.compactMap { $0.day }) { parts.append(days) }
        return parts.joined(separator: "・")
    }

    // MARK: - 作る

    /// 作る前の確認の画面の「1本にまとめる」
    func create() {
        guard canCreate else { return }
        begin(.staged)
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
        options.title = titleOn && style.id != EditStyle.sns.id
        options.music = bgmOn
        #if DEBUG
        if stagedSamples && ScreenshotHooks.demoSubtitles && subtitlesOn {
            // 画面のレビュー用(-VAEScreenshots のときだけ): 見本の字幕をそのまま焼き込む。音声認識はしない
            options.subtitles = false
            options.fixedSubtitles = ScreenshotHooks.demoSubtitleEvents
        }
        #endif
        lastSource = source
        stopReason = nil
        discardResults()
        Self.clearOldJobs()                                            // アプリが途中で終了したときの作業フォルダの残り
        job += 1
        let id = job
        failureIsTransient = true
        resultMessage = nil
        workTitle = "1本にまとめています"
        workingPreview = nil
        phase = .importing
        progress = 0
        status = "動画を読み込んでいます"
        let short = Self.shortSide(base: renderShortSide, quality: quality)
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

    /// 最初からにする(作った動画・写した動画を消す。元の写真の動画は残る)
    func reset() {
        task?.cancel()
        loadTask?.cancel()
        loadTask = nil
        loadGeneration += 1
        job += 1                                                       // 止めた処理の知らせは捨てる
        discardResults()
        PickedMovie.clearCopies()
        clips = []
        isLoadingClips = false
        pickerItems = []
        stagedSamples = false
        lastSource = nil
        stopReason = nil
        resultMessage = nil
        phase = .idle
        progress = 0
        status = ""
    }

    /// 「完了」: 最初の画面に戻る
    func finish() {
        reset()
        path = []
    }

    /// 「保存して終わる」
    func saveAndFinish() {
        saveUnsaved { [weak self] in self?.finish() }
    }

    private func discardResults() {
        if let w = workDir { try? FileManager.default.removeItem(at: w) }
        workDir = nil
        results = []
        resultMessage = nil
    }

    /// 起動したときに、前の起動の残り(写した動画 picked/・作業フォルダ job-…)を消す。アプリが途中で終了すると、
    /// 次に動画を選ぶまで大きな写しが一時フォルダに残っていた(30 本の 4K なら数 GB)。起動の直後は何も並べていないので消してよい
    nonisolated static func clearLeftovers() {
        PickedMovie.clearCopies()
        clearOldJobs()
    }

    /// 前の起動で残った作業フォルダ(job-…)を消す。作った動画・写した元の動画はここにしか無い(元の写真は残る)
    nonisolated static func clearOldJobs() {
        let tmp = FileManager.default.temporaryDirectory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: tmp.path) else { return }
        for n in names where n.hasPrefix("job-") {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(n, isDirectory: true))
        }
    }

    /// 写した動画を、この編集の作業フォルダに移す。書き出し直すときに使い、「完了」・次の編集・失敗で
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

    /// 並べた動画を作業フォルダに置く(ハードリンク。できなければ写す)。並べた動画は「選び直す」「完了」まで残し、やり直しに使う
    static func linkIntoWork(_ clips: [StagedClip], work: URL, base: Double) throws -> (inputs: [EditPipeline.Input], skipped: [String]) {
        let dir = work.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var inputs: [EditPipeline.Input] = []
        var skipped: [String] = []
        for (i, c) in clips.enumerated() {
            guard let src = c.url, !c.failed else {
                skipped.append(c.name)
                continue
            }
            let dst = dir.appendingPathComponent("\(i)-\(src.lastPathComponent)")
            do {
                try FileManager.default.linkItem(at: src, to: dst)
            } catch {
                do {
                    try FileManager.default.copyItem(at: src, to: dst)
                } catch {
                    skipped.append(c.name)
                    continue
                }
            }
            inputs.append(EditPipeline.Input(url: dst, name: c.name, fallbackCreated: base + Double(i)))
        }
        return (inputs, skipped)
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
        var noClips = false                                            // 使える動画が 1 本も無い(同じ動画でやり直しても同じ)
        defer {
            for u in copies { try? FileManager.default.removeItem(at: u) }
            endBackgroundTask()
        }
        do {
            var inputs: [EditPipeline.Input] = []
            var loadSkipped: [String] = []
            var sourcesKept = true
            let base = Date().timeIntervalSince1970
            switch source {
            case .staged:
                if isLoadingClips {
                    status = "動画を読み込んでいます"
                    // 読み込みの終わりを待つ。中止・裏に回ったら、待つのをやめてすぐ止める(前は読み込みが全部終わるまで止まらなかった。
                    // 読み込みは続け、並べた動画は「1本にまとめる」のやり直しに使う)
                    while isLoadingClips { try await Task.sleep(for: .milliseconds(100)) }
                }
                try Task.checkCancellation()
                let linked = try Self.linkIntoWork(clips, work: work, base: base)
                inputs = linked.inputs
                loadSkipped = linked.skipped
                if inputs.isEmpty {
                    noClips = true
                    throw Self.noClipsError(clips, samples: stagedSamples)
                }
            case .files(let urls):
                copies = urls
                for (i, u) in urls.enumerated() {
                    inputs.append(EditPipeline.Input(url: u, name: "動画\(i + 1)", fallbackCreated: base + Double(i)))
                }
                sourcesKept = Self.moveCopiesIntoWork(&inputs, copies: &copies, work: work)
            }
            try Task.checkCancellation()
            var notes: [String] = []
            // 字幕を選んでいれば、ここで初めて音声認識の許可を求める(端末内だけで認識する)
            if options.subtitles && SpeechDetector.onDeviceAvailable && !SpeechDetector.authorized {
                options.subtitles = await SpeechDetector.requestAuthorization()
                if !options.subtitles {
                    // 断った・制限されている: 設定アプリで変えられるかどうかも伝える
                    notes.append(SpeechDetector.unavailableReason() ?? "音声認識が許可されていないため、字幕は付けていません")
                }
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
            present(out, rerenderable: sourcesKept, notes: notes)
        } catch {
            guard id == job else { return }
            let e = VAEError.from(error)
            switch (stopReason, e as? VAEError) {
            case (.background?, _):
                phase = .stopped(VAEError.backgrounded.localizedDescription)
            case (.user?, _), (_, .cancelled?):
                phase = .stopped(VAEError.cancelled.localizedDescription)
            case (_, let v?):
                failureIsTransient = v.isTransient && !noClips
                phase = .failed(v.localizedDescription)
            default:
                failureIsTransient = true
                phase = .failed("途中で問題が起きました（\(e.localizedDescription)）。")
            }
            discardResults()                                           // 途中まで作ったものは残さない
        }
    }

    /// 書き出した結果を、できあがりの画面に出す。字幕があれば、後から直せるようにする。
    /// rerenderable = 元の動画を作業フォルダに残してあり、解析をやり直さずに書き出し直せる
    @discardableResult
    func present(_ out: EditPipeline.Output, rerenderable: Bool = true, notes: [String] = [], parent: UUID? = nil) -> UUID {
        workDir = out.context.workDir                                  // 作った動画・残した元の動画は「完了」で消す
        let subs = out.subtitles
        let r = EditResult(outputURL: out.videoURL, plan: out.plan,
                           outputSize: CGSize(width: out.render.width, height: out.render.height),
                           duration: out.render.duration, styleID: out.context.style.id,
                           context: rerenderable ? out.context : nil, subtitleBase: subs,
                           subtitleEdits: subs.isEmpty ? nil : SubtitleEditList(events: subs), subtitleEvents: subs,
                           baseNotes: notes, fromSample: stagedSamples, parentID: parent)
        results.append(r)
        resultMessage = nil
        progress = 1
        status = "できあがりました"
        phase = .done
        completions += 1
        path.append(.result(r.id))
        loadThumbnail(r.id)
        exportFramesIfNeeded(out)
        return r.id
    }

    private func loadThumbnail(_ id: UUID) {
        guard let r = result(id) else { return }
        let url = r.outputURL
        let t = min(max(0.5, r.duration / 2), max(0, r.duration - 0.1))
        Task { [weak self] in
            let img = await Thumbnailer.image(url, at: t, maxSide: 600)
            guard let self, let i = self.index(id), self.results[i].outputURL == url else { return }
            self.results[i].thumbnail = img
        }
    }

    private func exportFramesIfNeeded(_ out: EditPipeline.Output) {
        #if DEBUG
        if ScreenshotHooks.exportFrames {
            let (url, sid, hasTitle, subs, dur) = (out.videoURL, out.context.style.id, out.context.text.title != nil,
                                                   out.subtitles, out.render.duration)
            Task.detached {
                await ScreenshotHooks.exportFrames(of: url, style: sid, hasTitle: hasTitle, subtitles: subs, duration: dur)
            }
        }
        #endif
    }

    // MARK: - できあがりの直し(解析・場面の選び直しはしない)

    /// 直した字幕で書き出し直す(今見ているできあがり)
    func rerenderSubtitles(_ edits: SubtitleEditList) {
        guard canEditSubtitles, let id = current?.id else { return }
        rerender(id, .subtitles(edits))
    }

    /// 字幕・音楽・場面を外す の書き出し直し。止めた・失敗したときは前の動画のまま
    func rerender(_ id: UUID, _ change: Change) {
        guard !isBusy, let i = index(id), let base = results[i].context else { return }
        let r = results[i]
        var ctx = base                                                 // 書き出しに使う
        var stored = base                                              // できあがりに残す(字幕の直しは入れない)
        let stage: String
        switch change {
        case .subtitles(let edits):
            ctx.text.fixedSubtitles = edits.apply(to: r.subtitleBase, layout: base.subtitleLayout)
            stage = "字幕を直しています"
        case .music(let on):
            guard on != base.music else { return }
            ctx.music = on
            stored.music = on
            if r.subtitleEdits != nil { ctx.text.fixedSubtitles = r.subtitleEvents }   // 字幕は今のまま
            stage = on ? "音楽を入れています" : "音楽を外しています"
        case .removeScenes(let idxs):
            let drop = Set(idxs.filter { r.plan.segments.indices.contains($0) }.map { Self.sceneKey(r.plan.segments[$0]) })
            var plan = base.plan
            plan.segments.removeAll { drop.contains(Self.sceneKey($0)) }
            guard !drop.isEmpty, !plan.segments.isEmpty, plan.segments.count < base.plan.segments.count else { return }
            plan.totalSec = (plan.segments.reduce(0) { $0 + $1.dur } * 100).rounded() / 100
            var spec = RenderPlanner.makeSpec(plan: &plan, clips: base.clips, short: min(base.spec.width, base.spec.height))
            spec.grade = base.spec.grade                               // 再編集の依頼の色(明るさ・鮮やかさ)はそのまま
            ctx.plan = plan
            ctx.spec = spec
            if base.text.title != nil {
                ctx.text.title = TitlePlanner.plan(clips: base.clips, segments: plan.segments, style: base.style.id)
            }
            stored.plan = ctx.plan
            stored.spec = ctx.spec
            stored.text.title = ctx.text.title
            stage = "場面を外してまとめ直しています"
        case .edits(let app):
            ctx = app.render
            stored = app.stored
            stage = app.stage
        }
        stopReason = nil
        job += 1
        let jid = job
        resultMessage = nil
        workTitle = stage
        workingPreview = r.thumbnail
        phase = .working
        progress = 0
        status = stage
        task = Task { [weak self] in
            await self?.runRerender(id, ctx: ctx, stored: stored, change: change, stage: stage, job: jid)
        }
    }

    /// 場面を見分ける鍵(元の動画と、その中の始まりの時刻)
    static func sceneKey(_ s: PlanSegment) -> String { "\(s.clip)-\(Int((s.start * 1000).rounded()))" }

    private func runRerender(_ id: UUID, ctx: EditPipeline.RenderContext, stored: EditPipeline.RenderContext, change: Change,
                             stage: String, job jid: Int) async {
        defer { endBackgroundTask() }
        do {
            let out = try await EditPipeline.rerender(ctx, stage: stage) { [weak self] p, s in
                Task { @MainActor in self?.setProgress(p, s, job: jid) }
            }
            guard jid == job, let i = index(id) else {
                EditPipeline.removeOutput(out.videoURL)
                return
            }
            var r = results[i]
            // 前の動画のファイルを消す。写真に保存している途中なら、保存が終わってから消す(save の後片付け。前は保存の途中で消していた)
            if out.videoURL != r.outputURL && !isSaving(id) { EditPipeline.removeOutput(r.outputURL) }
            r.outputURL = out.videoURL
            r.plan = out.plan
            r.outputSize = CGSize(width: out.render.width, height: out.render.height)
            r.duration = out.render.duration
            r.context = stored
            r.savedToPhotos = false
            r.photosLocalID = nil
            r.stillSavedAt = nil
            r.thumbnail = nil
            r.subtitleEvents = out.subtitles
            switch change {
            case .subtitles(let edits):
                r.subtitleEdits = edits
            case .music:
                break
            case .removeScenes:
                // 場面が変わると字幕の時刻も変わるので、字幕は作り直す(直しは元に戻る)
                if r.subtitleEdits?.hasChanges == true { resultMessage = "場面を外したので、字幕の直しは元に戻りました" }
                r.subtitleBase = out.subtitles
                r.subtitleEdits = out.subtitles.isEmpty ? nil : SubtitleEditList(events: out.subtitles)
            case .edits(let app):
                // 字幕は新しい時刻にずらしたもの(直しも引き継ぐ)
                r.subtitleBase = app.subtitleBase
                r.subtitleEdits = app.subtitleEdits
            }
            results[i] = r
            progress = 1
            status = "できあがりました"
            phase = .done
            completions += 1
            loadThumbnail(id)
            exportFramesIfNeeded(out)
        } catch {
            guard jid == job else { return }
            resultMessage = Self.rerenderStopMessage(stopReason, error)
            stopReason = nil
            progress = 1
            status = "できあがりました"
            phase = .done
        }
    }

    /// 書き出し直しを止めた・失敗したときの知らせ(前の動画はそのまま残っている)
    private static func rerenderStopMessage(_ reason: StopReason?, _ error: Error) -> String {
        switch reason {
        case .background?:
            return "アプリを離れたので止めました。前の動画のままです"
        case .user?:
            return "中止しました。前の動画のままです"
        case nil:
            if error is CancellationError { return "中止しました。前の動画のままです" }
            return "うまく作り直せませんでした（\(VAEError.from(error).localizedDescription)）。前の動画のままです"
        }
    }

    /// 同じ解析から SNS 用(縦)を作る(解析はやり直さない)。作ったら、そのできあがりを出す。作ってあれば、それを出す
    func makeSNSVersion(of id: UUID) {
        makeStyleVersion(of: id, style: .sns)
    }

    /// 同じ解析から、別のスタイル(Vlog・SNS用（縦）・ゆったり)で場面を選び直して書き出す(解析はやり直さない。できあがりの
    /// 「AIに再編集を依頼 / 別のスタイルで再作成できます」、2026-12-31)。最初のできあがりを親にした、別のできあがりとして出す。
    /// 同じ組(親と、親から作ったもの)にそのスタイルがもうあれば、作り直さずにそれを出す
    func makeStyleVersion(of id: UUID, style: EditStyle) {
        makeReeditVersion(of: id, style: style, request: ReeditRequest())
    }

    /// 「AIに再編集を依頼」(2026-12-31): 選んだスタイル(ゆったり = cinema・ナチュラル = vlog・エネルギッシュ = energetic)と、
    /// 文の依頼を読み替えた設定(ReeditRequest)で、同じ解析から別の動画を作る(元のできあがりは残す)。
    /// 依頼が空で、そのスタイルの動画がもうあれば、作り直さずにそれを出す。name: 画面に出すスタイルの名前(できあがりの帯)
    func makeReeditVersion(of id: UUID, style chosen: EditStyle, request asked: ReeditRequest, name: String? = nil) {
        guard !isBusy, let r = result(id), let base = r.context else { return }
        // この動画で反映できない所(会話の無い動画の「字幕あり」・縦やエネルギッシュの「日付あり」)は外す。
        // できあがりに残す「反映した内容」も、これで作る(画面の「反映する内容」と同じ。できないことを反映したと言わない)
        let request = reeditApplicable(asked, for: id, style: chosen)
        let style = request.resolvedStyle(chosen)
        let rootID = r.parentID ?? id
        if request.isEmpty, let made = plainVersion(of: rootID, style: style.id) {
            show(made, root: rootID)
            return
        }
        stopReason = nil
        job += 1
        let jid = job
        resultMessage = nil
        // 向きの依頼で別のスタイルになったら(縦に → SNS用)、選んだカードの名前は使わない
        let label = style.id == chosen.id ? name : nil
        let shown = label ?? style.cardName
        workTitle = style.id == EditStyle.sns.id ? "SNS用（縦）を作っています" : "\(shown)で作り直しています"
        workingPreview = r.thumbnail
        phase = .working
        progress = 0
        status = style.id == EditStyle.sns.id ? "縦に合う場面を選んでいます" : "\(shown)に合う場面を選んでいます"
        let title = request.title ?? titleOn
        task = Task { [weak self] in
            await self?.runStyle(style, parent: rootID, base: base, title: title, request: request, name: label, job: jid)
        }
    }

    /// 依頼の文の中で、この動画では反映できない所(字幕にできる会話が無い・縦に日付)。画面の「この内容は反映できません」に出す
    func reeditNotApplicable(_ request: ReeditRequest, for id: UUID, style chosen: EditStyle) -> [String] {
        guard let t = reeditTarget(request, for: id, style: chosen) else { return [] }
        return request.notApplicable(t)
    }

    /// 依頼のうち、この動画・選んだスタイルで反映できる所だけ(画面の「反映する内容」と、作る動画に使う)
    func reeditApplicable(_ request: ReeditRequest, for id: UUID, style chosen: EditStyle) -> ReeditRequest {
        guard let t = reeditTarget(request, for: id, style: chosen) else { return request }
        return request.applicable(t)
    }

    /// 依頼を当てる動画とスタイル(会話があるか・字幕を付けて作ったか・縦か・日付のタイトルのあるスタイルか・撮影日のわかる動画か)
    private func reeditTarget(_ request: ReeditRequest, for id: UUID, style chosen: EditStyle) -> ReeditTarget? {
        guard let r = result(id), let ctx = r.context else { return nil }
        let hasSpeech = ctx.text.fixedSubtitles?.isEmpty == false || !ctx.text.words.isEmpty || !r.subtitleBase.isEmpty
        return ReeditTarget(clips: ctx.clips, style: request.resolvedStyle(chosen), hasSpeech: hasSpeech,
                            recognized: ctx.text.subtitles || ctx.text.fixedSubtitles != nil)
    }

    /// 組(最初のできあがり rootID と、そこから作ったもの)の中で、そのスタイルのできあがり
    func version(of rootID: UUID, style: String) -> UUID? {
        if let root = result(rootID), root.styleID == style { return rootID }
        return results.first(where: { $0.parentID == rootID && $0.styleID == style })?.id
    }

    /// 組の中で、そのスタイルの依頼の無いできあがり(最初のできあがりか、文の依頼なしで作ったもの)。
    /// 前は version(of:) の最初のものだけを見ていたので、同じスタイルを依頼つきで先に作ってあると、依頼なしで選ぶたびに作り直して増えた
    func plainVersion(of rootID: UUID, style: String) -> UUID? {
        if let root = result(rootID), root.styleID == style { return rootID }
        return results.first(where: { $0.parentID == rootID && $0.styleID == style && $0.reeditApplied.isEmpty })?.id
    }

    /// 組の中のできあがりを出す(画面の行き先: 最初のできあがりの上に、多くて 1 つ)
    private func show(_ target: UUID, root rootID: UUID) {
        while case .result(let last)? = path.last, last != rootID { path.removeLast() }
        if target != rootID { path.append(.result(target)) }
    }

    private func runStyle(_ style: EditStyle, parent: UUID, base: EditPipeline.RenderContext, title: Bool,
                          request: ReeditRequest = ReeditRequest(), name: String? = nil, job jid: Int) async {
        defer { endBackgroundTask() }
        let isSNS = style.id == EditStyle.sns.id
        do {
            let clips = base.clips
            var inputs = request.planInputs(style)
            // 「動画を編集する」の音楽で選んだ雰囲気(おだやか など)は、依頼に音楽の雰囲気が無ければ引き継ぐ
            // (前は作り直すと AI の雰囲気に戻った。「音楽なし」は前から引き継いでいた)。拍もその雰囲気の曲に合わせて選ぶ
            if inputs.mood == nil, let m = base.moodOverride { inputs.mood = m }
            var plan = await Task.detached { Planner.planForRequest(clips, inputs) }.value
            try Task.checkCancellation()
            guard !plan.segments.isEmpty else { throw VAEError.noUsableScenes }
            var spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: min(base.spec.width, base.spec.height))
            spec.grade = request.grade(style.grade)                    // 依頼の明るさ・鮮やかさ
            let planURL = base.workDir.appendingPathComponent("edit_plan_\(style.id)_\(jid).json")
            try? plan.jsonData().write(to: planURL)
            var text = base.text
            // 撮影日のタイトルは、作る前の確認の設定どおり(依頼の「日付」があればそれ。SNS では出さない。最初の作成と同じ)
            text.title = (title && !isSNS) ? TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id) : nil
            // 依頼の「字幕なし」「字幕あり」(字幕は文字起こしか見本の字幕から。直した字幕は場面が変わるので使わない = 前から同じ)
            if let on = request.subtitles {
                text.subtitles = on
                if !on { text.fixedSubtitles = nil }
            }
            // 依頼の「音楽なし」「音楽あり」(静かな曲・明るい曲も BGM を入れる)
            var music = base.music
            if let m = request.music { music = m != .off }
            let ctx = EditPipeline.RenderContext(style: style, plan: plan, spec: spec, clips: clips, sources: base.sources,
                                                 workDir: base.workDir, text: text, tweaks: base.tweaks, planURL: planURL,
                                                 music: music)
            let out = try await EditPipeline.rerender(ctx, stage: isSNS ? "縦の1本にまとめています" : "1本にまとめています") { [weak self] p, s in
                Task { @MainActor in self?.setProgress(p, s, job: jid) }
            }
            guard jid == job, result(parent) != nil else {
                EditPipeline.removeOutput(out.videoURL)
                return
            }
            var notes: [String] = []
            if let w = out.plan.warning { notes.append(w) }
            if let n = Self.requestedLengthNote(request, duration: out.render.duration) { notes.append(n) }
            // 組の中から作ったときも、画面の行き先は最初のできあがりの上に 1 つ(戻るで最初のできあがりへ)
            show(parent, root: parent)
            let made = present(out, rerenderable: true, notes: notes, parent: parent)
            if let i = index(made) {
                results[i].reeditName = name
                results[i].reeditApplied = request.applied
            }
        } catch {
            guard jid == job else { return }
            let what = isSNS ? "SNS用" : (name ?? style.cardName)
            switch stopReason {
            case .background?:
                resultMessage = "アプリを離れたので、\(what)を作るのを止めました"
            case .user?:
                resultMessage = "\(what)を作るのを中止しました"
            case nil:
                resultMessage = error is CancellationError ? "\(what)を作るのを中止しました"
                    : "\(what)を作れませんでした（\(VAEError.from(error).localizedDescription)）"
            }
            stopReason = nil
            progress = 1
            status = "できあがりました"
            phase = .done
        }
    }

    /// 依頼した長さ(「1分」)より、使える場面が足りずに短くなったときの知らせ(依頼どおりに見せかけない)
    nonisolated static func requestedLengthNote(_ request: ReeditRequest, duration: Double) -> String? {
        guard let s = request.seconds, duration > 0, duration < s - max(2, s * 0.15) else { return nil }
        return "依頼の長さ（約\(Format.seconds(s))）にするには使える場面が足りず、\(Format.seconds(duration))になりました"
    }

    // MARK: - できあがりから戻る

    /// できあがりの「‹」: 作る前の確認に戻る(同じ動画のまま、スタイル・設定を変えて作り直すため)。
    /// 作った動画は消す(「完了」と同じ。戻った画面で作ると、どのみち作り直す)。選んだ動画はそのまま
    func backToPrepare() {
        guard !isBusy else { return }
        discardResults()
        phase = .idle
        progress = 0
        status = ""
        path = [.prepare]
    }

    /// まだ保存していない自分の動画をすべて写真に保存してから then(「保存して終わる」「保存して戻る」)。
    /// 保存できなければ知らせを出して、できあがりの画面に残る
    func saveUnsaved(then action: @escaping @MainActor () -> Void) {
        let ids = results.filter { !$0.savedToPhotos && !$0.fromSample }.map { $0.id }
        Task {
            for id in ids {
                if isSaving(id) {                                       // 「写真に保存」で保存の途中なら、終わるのを待つ
                    while isSaving(id) { try? await Task.sleep(for: .milliseconds(200)) }
                    if result(id)?.savedToPhotos == true { continue }
                    return                                              // 保存できなかった(知らせは出ている)
                }
                guard await save(id) else { return }
            }
            action()
        }
    }

    // MARK: - 今のコマを写真として保存(できあがりの「この動画は、写真としても保存できます」、2026-12-31)

    @Published private(set) var stillSavingIDs: Set<UUID> = []
    func isSavingStill(_ id: UUID) -> Bool { stillSavingIDs.contains(id) }

    /// できあがりの動画の t 秒のコマを、写真(JPEG)として写真に足す(追加のみの許可。動画の保存と同じ許可)。
    /// できたら、そのできあがりの stillSavedAt に時刻を残す(画面のカードに「保存しました」と出す)。できなければ知らせを出す
    func saveStill(_ id: UUID, at t: Double) {
        guard !stillSavingIDs.contains(id), let r = result(id) else { return }
        let url = r.outputURL
        let time = min(max(0, t), max(0, r.duration - 0.05))
        stillSavingIDs.insert(id)
        Task {
            defer { stillSavingIDs.remove(id) }
            do {
                guard let data = await StillFrame.jpegData(url, at: time) else {
                    throw VAEError.saveFailed("コマを取り出せませんでした")
                }
                _ = try await photoLibrary.authorize()
                try await photoLibrary.add(imageData: data)
                if let i = index(id), results[i].outputURL == url {
                    results[i].stillSavedAt = time
                }
            } catch {
                resultMessage = (error as? VAEError)?.localizedDescription ?? VAEError.saveFailed(error.localizedDescription).localizedDescription
            }
        }
    }

    // MARK: - 保存

    /// 写真に保存している最中のできあがり。画面の @State ではなくここに持つ(画面が作り直されても「保存しています」のまま。
    /// 前は画面の @State だったので、保存の途中で画面が作り直されると、ボタンが「写真に保存」に戻り、何も起きていないように見えた)
    @Published private(set) var savingIDs: Set<UUID> = []
    func isSaving(_ id: UUID) -> Bool { savingIDs.contains(id) }
    /// 保存がこの時間より長くかかったら、待っていることを知らせる(写真の処理が遅い・止まっているときに、黙って待たせない)
    var slowSaveNotice: Duration = .seconds(20)
    static let slowSaveMessage = "写真への保存に時間がかかっています。終わるまでアプリを開いたままにしてください"
    static let savedOlderVersionMessage = "直す前の動画を写真に保存しました。直した動画は、まだ保存していません"
    /// 写真への保存の口(テストでは差し替える)
    var photoLibrary: any PhotoLibrarySaving = SystemPhotoLibrary()

    #if DEBUG
    /// 画面の確認用: 保存の段階の記録(「写真に保存」ボタンの読み上げの値に出し、UI テストが失敗したときにログに出す)
    @Published private(set) var saveTrace = "idle"
    private var saveTraceStart = Date()
    private func traceSave(_ step: String, reset: Bool = false) {
        if reset { saveTraceStart = Date(); saveTrace = "" }
        let t = String(format: "%.2f", Date().timeIntervalSince(saveTraceStart))
        saveTrace += (saveTrace.isEmpty ? "" : ">") + "\(step)@\(t)"
    }
    /// 「写真に保存」のボタンが画面に出た回数(押す前の記録「idle appear=1」に出す。2 以上 = ボタンが作り直された)
    private(set) var saveButtonAppears = 0
    func noteSaveButtonAppeared() {
        saveButtonAppears += 1
        if saveTrace.hasPrefix("idle") { saveTrace = "idle appear=\(saveButtonAppears)" }
    }
    #else
    private func traceSave(_ step: String, reset: Bool = false) {}
    #endif

    /// 写真に保存する。できなければ知らせを出して false(どの失敗でも知らせを出す。黙って終わらない)
    @discardableResult
    func save(_ id: UUID) async -> Bool {
        guard !savingIDs.contains(id) else { return false }         // 保存の途中(二度押し)
        guard let r = result(id) else {
            traceSave("no-result")
            resultMessage = VAEError.saveFailed("動画が見つかりません").localizedDescription
            return false
        }
        // 書き出したファイルが無い(消えた)ときは、許可を求める前に知らせる
        guard FileManager.default.fileExists(atPath: r.outputURL.path) else {
            traceSave("no-file")
            resultMessage = VAEError.saveFailed("動画のファイルが見つかりません").localizedDescription
            return false
        }
        let url = r.outputURL
        savingIDs.insert(id)
        defer {
            savingIDs.remove(id)
            // 保存している間に書き出し直した(音楽・字幕・場面を外す): 保存に使った前の動画のファイルは、ここで消す
            if let i = index(id), results[i].outputURL != url { EditPipeline.removeOutput(url) }
        }
        traceSave("start")
        let notice = slowSaveNotice
        let slow = Task { [weak self] in
            try? await Task.sleep(for: notice)
            guard !Task.isCancelled, let self, self.savingIDs.contains(id) else { return }
            self.traceSave("slow")
            self.resultMessage = Self.slowSaveMessage
        }
        defer { slow.cancel() }
        do {
            let status = try await photoLibrary.authorize()
            traceSave("auth=\(status.rawValue)")
            let localID = try await photoLibrary.addVideoReturningIdentifier(at: url)
            traceSave("done")
            guard let i = index(id) else { return true }              // 保存は済んだ(できあがりはもう閉じた)
            guard results[i].outputURL == url else {
                // 保存している間に書き出し直した: 保存したのは前の動画。新しい動画は「保存していない」のまま(「完了」で確かめる)
                resultMessage = Self.savedOlderVersionMessage
                return false
            }
            results[i].savedToPhotos = true
            results[i].photosLocalID = localID
            resultMessage = nil
            return true
        } catch {
            let message = (error as? VAEError)?.localizedDescription ?? VAEError.saveFailed(error.localizedDescription).localizedDescription
            traceSave("failed:\(message)")
            resultMessage = message
            return false
        }
    }

    /// できあがりを写真に保存する(「写真に保存」のボタン)。保存の途中なら何もしない
    func saveToPhotos(_ id: UUID) {
        guard !savingIDs.contains(id) else { traceSave("tap-while-saving"); return }
        traceSave("tap", reset: true)
        Task { await save(id) }
    }

    /// 今見ているできあがりを写真に保存する
    func saveToPhotos() {
        guard let id = current?.id else { return }
        saveToPhotos(id)
    }
}

extension StagedClip {
    /// 並べるために読むもの(サムネイル・長さ・撮影日)。作った後は変えない(UIImage は変更しない)ので、別の処理に渡してよい
    struct Info: @unchecked Sendable {
        var readable = false
        var thumbnail: UIImage?
        var duration: Double?
        var day: TitlePlanner.Day?
    }

    static func load(_ url: URL?) async -> Info {
        guard let url else { return Info() }
        let asset = AVURLAsset(url: url)
        var info = Info()
        guard let d = try? await asset.load(.duration).seconds, d.isFinite, d > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return info }
        info.readable = true
        info.duration = d
        var utc: Date?
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) { utc = date }
        info.day = TitlePlanner.captureDay(quickTime: await VideoAnalyzer.quickTimeCreationDate(asset), utc: utc)
        info.thumbnail = await Thumbnailer.image(url, at: min(1.0, d / 2), maxSide: 600)   // iPad の大きな絵でもぼけない大きさ
        return info
    }
}

/// できあがりの動画の 1 コマを、元の大きさのまま写真(JPEG)にする(「この動画は、写真としても保存できます」)
enum StillFrame {
    /// t 秒のコマ(前後のずれなし。動画の大きさのまま)
    static func image(_ url: URL, at t: Double) async -> CGImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return try? await gen.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image
    }

    /// t 秒のコマの JPEG(品質 0.92)。取り出せなければ nil
    static func jpegData(_ url: URL, at t: Double) async -> Data? {
        guard let cg = await image(url, at: t) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.92)
    }
}

/// 動画の 1 コマを小さな画像にする(画面のサムネイル・共有のプレビュー)
enum Thumbnailer {
    static func image(_ url: URL, at t: Double, maxSide: CGFloat) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxSide, height: maxSide)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let cg = try? await gen.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 画面の文字の形(数字・英字と日本語の間に空白を入れない)
enum Format {
    /// 秒を画面に出す整数の秒にする、アプリでただ 1 つの決まり(L11、2027-01-01): 0.5 秒からは上へ(四捨五入)。
    /// 長さの札・再生の行の時刻・「14秒」・知らせの秒は、みなこれを通す(前は再生の行だけ切り捨てで、8.5 秒が 0:09 と 00:08 に分かれた)。
    /// 足し算の誤差(8.4999999)で分かれないよう、先に 1/1000 秒に丸める
    static func wholeSeconds(_ s: Double) -> Int {
        guard s.isFinite, s > 0 else { return 0 }
        let ms = Int((s * 1000).rounded())
        return (ms + 500) / 1000
    }

    /// 21 → "0:21"
    static func duration(_ s: Double) -> String {
        let n = wholeSeconds(s)
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    /// 完成動画の長さ(「14秒」「1分5秒」)
    static func seconds(_ s: Double) -> String {
        let n = wholeSeconds(s)
        if n < 60 { return "\(n)秒" }
        return n % 60 == 0 ? "\(n / 60)分" : "\(n / 60)分\(n % 60)秒"
    }

    static func day(_ d: TitlePlanner.Day) -> String { "\(d.month)月\(d.day)日" }

    /// 「・」でつないだまとめ(「3本・計0:21・12月23日」)を、「・」(と「〜」の後)の所だけで折り返す形にする。
    /// 日本語の文字は 1 字ごとに折り返せるので、とても大きな文字では「12月」と「23日」の間で分かれていた。
    /// 1 つの項目の字の間に WORD JOINER(U+2060、幅も音も無い)を入れて、項目の中では折り返さない
    static let wordJoiner: Character = "\u{2060}"
    static func keepTokensTogether(_ text: String, separator: Character = "・") -> String {
        text.split(separator: separator, omittingEmptySubsequences: false).map { token -> String in
            var out = ""
            let chars = Array(token)
            for (i, c) in chars.enumerated() {
                out.append(c)
                if i + 1 < chars.count && c != "〜" { out.append(wordJoiner) }
            }
            return out
        }.joined(separator: String(separator))
    }

    /// 撮影日の範囲(「12月23日」「12月20日〜23日」「12月30日〜1月2日」)
    static func dayRange(_ days: [TitlePlanner.Day]) -> String? {
        guard let a = days.min(), let b = days.max() else { return nil }
        if a == b { return day(a) }
        if a.year == b.year && a.month == b.month { return "\(day(a))〜\(b.day)日" }
        return "\(day(a))〜\(day(b))"
    }
}

/// 書き出しの画質(作る前の確認の「詳細設定」)。短辺の画素数で決める(縦横・長さは変わらない)
enum RenderQuality: String, CaseIterable, Identifiable, Sendable {
    /// 標準: 短辺 1080(フル HD)
    case standard
    /// 軽め: 短辺 720(ファイルが小さく、書き出しが速い)
    case light

    var id: String { rawValue }
    var shortSide: Int { self == .standard ? 1080 : 720 }
    /// 画面の名前
    var label: String { self == .standard ? "標準（1080p）" : "軽め（720p）" }
    /// 短い名前(選ぶ部品)
    var shortLabel: String { self == .standard ? "標準" : "軽め" }
}
