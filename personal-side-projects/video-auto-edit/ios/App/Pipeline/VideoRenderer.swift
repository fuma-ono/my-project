import AVFoundation
import Foundation
import VAECore

/// EditPlan から 1 本の動画を書き出す(Python の render.render に相当)。
/// 映像: AVMutableComposition(2 本の映像トラックに交互に置き、ディゾルブで重ねる)+ VAECompositor。
/// 音: 元の音と BGM を VAECore.AudioMix で混ぜ、-16 LUFS にそろえて CAF に書き、1 本の音声トラックにする。
/// 書き出し: AVAssetExportSession(HighestQuality = H.264 / AAC)で MP4
/// 書き出しの進み具合を読む・取り消すために、AVAssetExportSession(Sendable ではない)を別のタスクに渡す入れ物。
/// 安全な理由: ほかのタスクからは progress の読み取りと cancelExport だけを行う(どちらもどのスレッドから呼んでもよいと
/// AVFoundation が定めている)。設定の変更は export を始める前に、このタスクの中だけで行う
struct ExportSessionRef: @unchecked Sendable {
    let session: AVAssetExportSession
}

final class VideoRenderer {
    static let timescale: CMTimeScale = 600
    static let sampleRate = 48000

    struct Result {
        var url: URL
        var duration: Double
        var width: Int
        var height: Int
        var audio: AudioMix.Info
        /// 焼き込んだ字幕の数と、出さなかった発話の理由
        var subtitleCount = 0
        var subtitleStats = SubtitlePlanner.Stats()
        /// 焼き込んだ字幕(字幕を後から直す画面で使う。時刻は完成動画の中の時刻)
        var subtitleEvents: [SubtitleEvent] = []
        /// 冒頭のタイトル(出さなければ nil)
        var title: String?
        /// 元の動画が短かった区間を縮めた・外したときの、直した計画(直していなければ nil)
        var plan: EditPlan?
        /// 外した区間の数
        var droppedSegments = 0
    }

    /// 合成の速さの工夫(VAEInstruction.tweaks)
    var tweaks: CompositingTweaks = .standard
    /// BGM・字幕の画像を、元の音を読む間に別のタスクで並べて作る(結果は同じ。false = 前の形の順番どおり。速さのテストで比べる)
    var parallelPrep = true

    /// 字幕・タイトルの画像を作る仕事(別のタスクに渡せるように、要るものだけを持つ)
    struct OverlayJob: Sendable {
        var events: [SubtitleEvent]
        var title: TitlePlanner.Title?
        var width: Int
        var height: Int
        var fontSize: Double
        var total: Double

        func run() -> [TextOverlay] {
            let tok = PerfStats.shared.begin("render.textImages")
            defer { PerfStats.shared.end(tok) }
            var out: [TextOverlay] = []
            if !events.isEmpty {
                out += TextRenderer.subtitleOverlays(events, width: width, height: height, fontSize: fontSize)
            }
            if let title, let o = TextRenderer.titleOverlay(title, width: width, height: height, total: total) {
                out.append(o)
            }
            return out
        }
    }

    /// BGM を作る仕事
    struct MusicJob: Sendable {
        var seconds: Double
        var mood: String
        var seed: UInt64
        var end: Double

        func run() -> [Float] {
            let tok = PerfStats.shared.begin("render.audio.musicSynth")
            defer { PerfStats.shared.end(tok) }
            return MusicSynth.generate(seconds: seconds, mood: mood, seed: seed, end: end).samples
        }
    }
    /// これより短くしか使えない区間は外す
    static let minSegmentSec = 0.3

    /// 焼き込む文字の設定
    struct TextOptions: Sendable {
        var subtitles = true
        /// 動画ごとの文字起こし(元の動画の番号 → 語)
        var words: [Int: [TranscriptWord]] = [:]
        var title: TitlePlanner.Title?
        /// 字幕を後から直したとき: 文字起こしから作らず、この字幕をそのまま焼き込む(時刻は完成動画の中の時刻)
        var fixedSubtitles: [SubtitleEvent]?
    }

    /// 字幕の字の大きさ。横(と正方形)は短辺の 6.5%(1920×1080 で 70 画素、最小 46)。縦(SNS)は短辺の 7%(1080×1920 で 75 画素、最小 50):
    /// 縦の動画は手に持った画面いっぱいに見るので、5%(54 画素)では小さく見えた(2026-12-24、画面のレビュー)。
    /// 横も 5% から 6.5% に上げた(Q-37、2026-12-26): 横の動画はスマホを縦に持ったまま写真のアプリで見ることが多く、上下に黒帯が付いて
    /// 小さく映る(6.9 型で 5% は約 12pt、6.5% は約 16pt)。全画面・テレビでは日本の放送の字幕(高さの約 1/15)と同じくらいで大きすぎない。
    /// 1 行に入る字は幅で決まり(縦は約 12 字、横は 16 字の上限が先に効く)、1 行 16 字・2 行までの決まりはそのまま
    static func subtitleFontSize(width: Int, height: Int) -> Double {
        let short = Double(min(width, height))
        if height > width { return max(50, Double(Int(short * portraitSubtitleRatio))) }
        return max(landscapeSubtitleMin, Double(Int(short * landscapeSubtitleRatio)))
    }
    /// 横の動画の字幕の大きさ(短辺に対する割合)と最小(画素)。Python の render.SUB_FONT_RATIO・SUB_FONT_MIN と同じ
    static let landscapeSubtitleRatio = 0.065
    static let landscapeSubtitleMin = 46.0
    /// 縦の動画の字幕の大きさ(短辺に対する割合)
    static let portraitSubtitleRatio = 0.07

    /// 字幕の行分けの設定(画面の幅と字の大きさから。字幕を直す画面の確認にも使う)
    static func subtitleLayout(width: Int, height: Int) -> SubtitleLayout {
        let fs = subtitleFontSize(width: width, height: height)
        return SubtitleLayout.forCanvas(width: width, fontSize: fs, measure: TextRenderer.measure(fontSize: fs))
    }

    static func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: timescale) }

    /// 時間の範囲ごとの描き方(instructions)を作る。区間 i は [start, start + dur + tail] に出る
    static func instructions(starts: [CMTime], durs: [CMTime], tails: [CMTime], layers: [LayerSpec], total: CMTime,
                             overlays: OverlaySet = OverlaySet([]), tweaks: CompositingTweaks = .standard,
                             grade: ColorGrade = .standard) -> [VAEInstruction] {
        var bounds: [CMTime] = [.zero, total]
        for i in starts.indices {
            bounds.append(starts[i])
            bounds.append(CMTimeMinimum(total, starts[i] + durs[i] + tails[i]))
        }
        let sorted = bounds.sorted { CMTimeCompare($0, $1) < 0 }
        var uniq: [CMTime] = []
        for b in sorted where uniq.last.map({ CMTimeCompare($0, b) != 0 }) ?? true { uniq.append(b) }
        var out: [VAEInstruction] = []
        for (a, b) in zip(uniq, uniq.dropFirst()) where CMTimeCompare(a, b) < 0 && CMTimeCompare(b, total) <= 0 {
            // この範囲に出ている区間。後の区間(入ってくる方)を下に、前の区間(出ていく方)を上に描く
            let active = starts.indices.filter { i in
                CMTimeCompare(starts[i], a) <= 0 && CMTimeCompare(starts[i] + durs[i] + tails[i], b) >= 0
            }
            out.append(VAEInstruction(timeRange: CMTimeRange(start: a, end: b), layers: active.sorted(by: >).map { layers[$0] },
                                      overlays: overlays, tweaks: tweaks, grade: grade))
        }
        return out
    }

    /// 区間の元の動画(読めなければ nil)
    struct Source {
        var asset: AVURLAsset
        var track: AVAssetTrack
        var transform: CGAffineTransform
        var range: CMTimeRange
        /// 最後のコマを伸ばすときに使う、最後のコマの中に収まる長さ(1 コマ。わからなければ 1/30 秒)
        var lastFrame: CMTime = CMTime(value: 1, timescale: 30)
    }

    /// 元の動画の最後のコマの範囲(続きが足りないディゾルブで伸ばす。1/30 秒より長くはしない = 速い動画でも最後のコマの中)
    static func lastFrameRange(of src: Source) -> CMTimeRange {
        var fd = src.lastFrame
        let cap = CMTime(value: 1, timescale: 30)
        if !fd.isValid || !fd.isNumeric || CMTimeCompare(fd, .zero) <= 0 || CMTimeCompare(fd, cap) > 0 { fd = cap }
        if CMTimeCompare(fd, src.range.duration) > 0 { fd = src.range.duration }
        return CMTimeRange(start: src.range.end - fd, duration: fd)
    }

    static func loadSource(_ url: URL?) async -> Source? {
        guard let url else { return nil }
        let a = AVURLAsset(url: url)
        guard let vt = try? await a.loadTracks(withMediaType: .video).first,
              let tr = try? await vt.load(.preferredTransform, .timeRange) else { return nil }
        var src = Source(asset: a, track: vt, transform: tr.0, range: tr.1)
        if let fd = try? await vt.load(.minFrameDuration), fd.isValid, CMTimeCompare(fd, .zero) > 0 { src.lastFrame = fd }
        return src
    }

    /// 元の動画が見つからない・読めない区間は外し、元の動画が思ったより短い区間は縮める(書き出し全体は止めない)。
    /// 何か直したら、直した計画で設計図を作り直す。ディゾルブの重なりに元の動画の続きが足りない境目は、ディゾルブのまま
    /// (書き出しで最後のコマを伸ばす。Python の tpad=stop_mode=clone と同じ。Q-38)
    static func fitToSources(spec: RenderPlanner.Spec, plan: EditPlan, clips: [ClipAnalysis],
                             sources: [Int: Source]) -> (spec: RenderPlanner.Spec, plan: EditPlan, dropped: Int, changed: Bool) {
        var keep: [PlanSegment] = []
        var dropped = 0, changed = false
        for s in spec.segments {
            guard let src = sources[s.clip] else {
                dropped += 1
                changed = true
                continue
            }
            let avail = src.range.end.seconds - s.start
            guard avail.isFinite, avail >= minSegmentSec else {
                dropped += 1
                changed = true
                continue
            }
            var x = s
            if avail + 1e-3 < s.dur {
                x.dur = ((avail - 0.01) * 1000).rounded(.down) / 1000
                x.end = x.start + x.dur
                changed = true
            }
            keep.append(x)
        }
        var spec = spec, plan = plan
        if changed && !keep.isEmpty {
            plan.segments = keep
            plan.totalSec = ((keep.reduce(0) { $0 + $1.dur }) * 100).rounded() / 100
            spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: min(spec.width, spec.height))
        } else if keep.isEmpty {
            spec.segments = []
        }
        return (spec, plan, dropped, changed)
    }

    func render(spec spec0: RenderPlanner.Spec, plan plan0: EditPlan, clips: [ClipAnalysis], sources: [Int: URL], output: URL, workDir: URL,
                text: TextOptions = TextOptions(), music musicOn: Bool = true,
                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let perf = PerfStats.shared
        let by = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        let loadTok = perf.begin("render.loadSources")
        var loaded: [Int: Source] = [:]
        for clip in Set(spec0.segments.map { $0.clip }) {
            try Task.checkCancellation()
            if let src = await Self.loadSource(sources[clip]) { loaded[clip] = src }
        }
        perf.end(loadTok)
        let fitted = Self.fitToSources(spec: spec0, plan: plan0, clips: clips, sources: loaded)
        let spec = fitted.spec, plan = fitted.plan
        let segs = spec.segments
        guard !segs.isEmpty else { throw VAEError.noUsableScenes }
        let comp = AVMutableComposition()
        guard let trackA = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let trackB = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VAEError.renderFailed("映像トラックを作れません")
        }
        func asset(_ clip: Int) throws -> AVURLAsset {
            guard let a = loaded[clip]?.asset else { throw VAEError.renderFailed("元の動画が見つかりません") }
            return a
        }

        // 完成動画の中の時刻は、区間の長さを足し合わせて作る(丸めの誤差で隙間ができないように)
        var starts: [CMTime] = [], durs: [CMTime] = [], tails: [CMTime] = []
        var cursor = CMTime.zero
        for (i, s) in segs.enumerated() {
            starts.append(cursor)
            durs.append(Self.time(s.dur))
            tails.append(Self.time(spec.tails[i]))
            cursor = cursor + durs[i]
        }
        let total = cursor
        // 書き出す分の空きが無ければ、音を作って書き出し始める前に知らせる(前は書き出しの最後で失敗するまで待たせていた)
        guard DiskSpace.shared.hasRoom(for: DiskSpace.neededForExport(seconds: total.seconds)) else { throw VAEError.diskFull }
        var layers: [LayerSpec] = []
        for (i, s) in segs.enumerated() {
            try Task.checkCancellation()
            guard let src = loaded[s.clip] else { throw VAEError.renderFailed("元の動画が見つかりません") }
            let vt = src.track, transform = src.transform, range = src.range
            let dst = i % 2 == 0 ? trackA : trackB
            let srcStart = Self.time(s.start)
            let want = durs[i] + tails[i]
            var len = want
            let avail = range.end - srcStart
            if CMTimeCompare(avail, len) < 0 { len = avail }                  // 元の動画の終わりを越えない(fitToSources で縮めてある)
            guard CMTimeCompare(len, .zero) > 0 else { throw VAEError.renderFailed("区間 \(i + 1) の元の動画が足りません") }
            do {
                try dst.insertTimeRange(CMTimeRange(start: srcStart, duration: len), of: vt, at: starts[i])
                // ディゾルブの重ねに元の動画の続きが足りない: 足りない分だけ最後のコマを伸ばす(Python の tpad=stop_mode=clone と同じ。
                // Q-38。前はディゾルブをやめて切り替えにしていた)。音は伸ばさない(元の音の終わりの後は無音で、重ねの間に消えていく。Python と同じ)
                let hold = want - len
                if CMTimeCompare(hold, CMTime(value: 1, timescale: 1000)) > 0 {
                    let last = Self.lastFrameRange(of: src)
                    let at = starts[i] + len
                    try dst.insertTimeRange(last, of: vt, at: at)
                    dst.scaleTimeRange(CMTimeRange(start: at, duration: last.duration), toDuration: hold)
                }
            } catch {
                throw VAEError.renderFailed("区間 \(i + 1) を組み立てられません")
            }
            layers.append(LayerSpec(
                trackID: dst.trackID, index: i, start: starts[i].seconds, dur: durs[i].seconds, tail: tails[i].seconds,
                orientation: VAECompositor.orientation(for: transform), gamma: s.exposureGamma ?? 1, cropX: s.cropX,
                // 最初は黒からのフェードインをせず、絵から始める(サムネイル・共有のプレビューが黒くならないように。
                // 2026-12-23 画面のレビュー)。最後のフェードアウトは残す
                kenBurns: s.kenBurns ?? false, fadeIn: 0,
                fadeOut: i == segs.count - 1 ? RenderPlanner.fadeOut : 0))
        }
        guard layers.count == segs.count else { throw VAEError.renderFailed("区間を組み立てられません") }
        progress(0.05)

        // 字幕(採用した区間の会話だけ。区間ごとに作り、カットをまたがない)と冒頭のタイトル。
        // どの表示を出すかはここで決め、画像にするのは BGM と同じく別のタスクで、元の音を読む間に並べて行う(parallelPrep)
        var subStats = SubtitlePlanner.Stats()
        var subEvents: [SubtitleEvent] = []
        let fs = Self.subtitleFontSize(width: spec.width, height: spec.height)
        if let fixed = text.fixedSubtitles {
            // 字幕を直して書き出し直す: 文字起こしからは作らない
            subEvents = fixed.filter { $0.e > $0.s && $0.s < total.seconds && Captions.chars($0.lines) > 0 }
            // 別の大きさの画面で行分けした字幕(横で直した字幕を縦に使うときなど)は、幅に収まらない行だけ分け直す
            let layout = Self.subtitleLayout(width: spec.width, height: spec.height)
            subEvents = subEvents.map { e in
                guard !e.lines.allSatisfy(layout.fits) else { return e }
                var f = e
                f.lines = SubtitleEditList.lines(for: e.lines.joined(), layout: layout)
                return f
            }
        } else if text.subtitles && !text.words.isEmpty {
            let layout = Self.subtitleLayout(width: spec.width, height: spec.height)
            let durations = Dictionary(clips.map { ($0.idx, $0.duration) }, uniquingKeysWith: { a, _ in a })
            let (evs, stats) = SubtitlePlanner.events(segments: segs, starts: spec.starts, words: text.words, layout: layout,
                                                      durations: durations)
            subStats = stats
            subEvents = evs
        }
        let overlayJob = OverlayJob(events: subEvents, title: text.title, width: spec.width, height: spec.height, fontSize: fs,
                                    total: total.seconds)
        // BGM は素材ごとに違う並びにし(seed。場面を外して書き出し直しても同じ曲)、動画の終わりに合わせて主和音で終える(end)
        let musicJob = MusicJob(seconds: spec.total + 1, mood: plan.mood, seed: MusicSynth.seed(for: clips), end: spec.total)
        let textTask: Task<[TextOverlay], Never>? = parallelPrep ? Task.detached(priority: .userInitiated) { overlayJob.run() } : nil
        let musicTask: Task<[Float], Never>? = parallelPrep && musicOn
            ? Task.detached(priority: .userInitiated) { musicJob.run() } : nil
        defer {
            textTask?.cancel()
            musicTask?.cancel()
        }

        // 音
        let pcmTok = perf.begin("render.audio.readPCM")
        var segAudio: [AudioMix.SegmentAudio] = []
        for (i, s) in segs.enumerated() {
            try Task.checkCancellation()
            let pre = spec.pre[i], post = spec.post[i], tail = spec.tails[i]
            let want = pre + s.dur + tail + post
            var x: [Float] = []
            if by[s.clip]?.hasAudio == true {
                x = (try? await MediaIO.readPCM(asset: try asset(s.clip), start: s.start - pre, duration: want,
                                               sampleRate: Self.sampleRate, channels: 2)) ?? []
            }
            let need = Int((want * Double(Self.sampleRate)).rounded()) * 2
            if x.count < need { x += [Float](repeating: 0, count: need - x.count) }
            segAudio.append(AudioMix.SegmentAudio(samples: x, timelineStart: spec.starts[i], pre: pre, dur: s.dur, tail: tail,
                                                  post: post, speech: s.speech, dissolveIn: i > 0 && spec.tails[i - 1] > 0))
        }
        perf.end(pcmTok)
        // 音楽なし(元の音だけ)のときは BGM を作らず、会話の無い区間の元の音も会話と同じ大きさにする
        let musicWait = perf.begin("render.audio.musicWait")
        var music: [Float]?
        if let musicTask {
            music = await musicTask.value
        } else if musicOn {
            music = musicJob.run()
        }
        perf.end(musicWait)
        let mixTok = perf.begin("render.audio.mixAndLoudness")
        let (mixed, info) = AudioMix.mix(segments: segAudio, music: music, total: total.seconds, xfade: spec.xfade,
                                         sampleRate: Self.sampleRate,
                                         ambientLevel: musicOn ? AudioMix.ambientDB : AudioMix.speechDB)
        perf.end(mixTok)
        let cafTok = perf.begin("render.audio.writeCAF")
        let audioURL = workDir.appendingPathComponent("mix.caf")
        try MediaIO.writeCAF(mixed, sampleRate: Self.sampleRate, to: audioURL)
        let audioAsset = AVURLAsset(url: audioURL)
        if let at = try await audioAsset.loadTracks(withMediaType: .audio).first,
           let dst = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let r = try await at.load(.timeRange)
            try dst.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(total, r.duration)), of: at, at: .zero)
        }
        perf.end(cafTok)
        progress(0.15)

        // 字幕・タイトルの画像(並べて作っていれば、できあがりを待つ)
        let textWait = perf.begin("render.textWait")
        let overlays: [TextOverlay]
        if let textTask {
            overlays = await textTask.value
        } else {
            overlays = overlayJob.run()
        }
        perf.end(textWait)
        let subCount = subEvents.count

        // 映像の合成の設定
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = tweaks.contains(.surfaceBuffers) ? VAECompositorSurface.self : VAECompositor.self
        vc.renderSize = CGSize(width: spec.width, height: spec.height)
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        // 書き出しは SDR の BT.709(HDR・広色域の素材も 709 に変換して合成する。VAECompositor.supportsHDRSourceFrames = false)
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        vc.instructions = Self.instructions(starts: starts, durs: durs, tails: tails, layers: layers, total: total,
                                           overlays: OverlaySet(overlays), tweaks: tweaks, grade: spec.grade)

        // 書き出し
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: output)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw VAEError.exportFailed("書き出しの準備に失敗")
        }
        session.videoComposition = vc
        session.outputURL = output
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(start: .zero, duration: total)
        session.shouldOptimizeForNetworkUse = true
        let ref = ExportSessionRef(session: session)
        let watcher = Task {
            while !Task.isCancelled {
                progress(0.15 + 0.85 * Double(ref.session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        let exportTok = perf.begin("render.exportSession")
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            ref.session.cancelExport()
        }
        perf.end(exportTok)
        watcher.cancel()
        try? FileManager.default.removeItem(at: audioURL)
        switch session.status {
        case .completed:
            progress(1.0)
            return Result(url: output, duration: total.seconds, width: spec.width, height: spec.height, audio: info,
                          subtitleCount: subCount, subtitleStats: subStats, subtitleEvents: subEvents,
                          title: text.title.map { ($0.main + " " + $0.sub).trimmingCharacters(in: .whitespaces) },
                          plan: fitted.changed ? plan : nil, droppedSegments: fitted.dropped)
        case .cancelled:
            try? FileManager.default.removeItem(at: output)
            if Task.isCancelled { throw CancellationError() }
            throw VAEError.cancelled
        default:
            try? FileManager.default.removeItem(at: output)
            if let e = session.error {
                let mapped = VAEError.from(e)
                if mapped is VAEError { throw mapped }                     // 中断・空き容量はわかる言葉で
                throw VAEError.exportFailed(e.localizedDescription)
            }
            throw VAEError.exportFailed("不明なエラー")
        }
    }
}
