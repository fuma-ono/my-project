import AVFoundation
import Foundation
import VAECore

/// EditPlan から 1 本の動画を書き出す(Python の render.render に相当)。
/// 映像: AVMutableComposition(2 本の映像トラックに交互に置き、ディゾルブで重ねる)+ VAECompositor。
/// 音: 元の音と BGM を VAECore.AudioMix で混ぜ、-16 LUFS にそろえて CAF に書き、1 本の音声トラックにする。
/// 書き出し: AVAssetExportSession(HighestQuality = H.264 / AAC)で MP4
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
        /// 冒頭のタイトル(出さなければ nil)
        var title: String?
    }

    /// 焼き込む文字の設定
    struct TextOptions {
        var subtitles = true
        /// 動画ごとの文字起こし(元の動画の番号 → 語)
        var words: [Int: [TranscriptWord]] = [:]
        var title: TitlePlanner.Title?
    }

    static func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: timescale) }

    /// 時間の範囲ごとの描き方(instructions)を作る。区間 i は [start, start + dur + tail] に出る
    static func instructions(starts: [CMTime], durs: [CMTime], tails: [CMTime], layers: [LayerSpec], total: CMTime,
                             overlays: OverlaySet = OverlaySet([])) -> [VAEInstruction] {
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
                                      overlays: overlays))
        }
        return out
    }

    func render(spec: RenderPlanner.Spec, plan: EditPlan, clips: [ClipAnalysis], sources: [Int: URL], output: URL, workDir: URL,
                text: TextOptions = TextOptions(),
                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let by = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        let segs = spec.segments
        guard !segs.isEmpty else { throw VAEError.noUsableScenes }
        let comp = AVMutableComposition()
        guard let trackA = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let trackB = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VAEError.renderFailed("映像トラックを作れません")
        }
        var assets: [Int: AVURLAsset] = [:]
        func asset(_ clip: Int) throws -> AVURLAsset {
            if let a = assets[clip] { return a }
            guard let url = sources[clip] else { throw VAEError.renderFailed("元の動画が見つかりません") }
            let a = AVURLAsset(url: url)
            assets[clip] = a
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
        var layers: [LayerSpec] = []
        for (i, s) in segs.enumerated() {
            try Task.checkCancellation()
            let a = try asset(s.clip)
            guard let vt = try await a.loadTracks(withMediaType: .video).first else { throw VAEError.noVideoTrack(s.name) }
            let (transform, range) = try await vt.load(.preferredTransform, .timeRange)
            let dst = i % 2 == 0 ? trackA : trackB
            let srcStart = Self.time(s.start)
            var len = durs[i] + tails[i]
            let avail = range.end - srcStart
            if CMTimeCompare(avail, len) < 0 { len = avail }                  // 元の動画の終わりを越えない
            guard CMTimeCompare(len, .zero) > 0 else { continue }
            do {
                try dst.insertTimeRange(CMTimeRange(start: srcStart, duration: len), of: vt, at: starts[i])
            } catch {
                throw VAEError.renderFailed("区間 \(i + 1) を組み立てられません")
            }
            layers.append(LayerSpec(
                trackID: dst.trackID, index: i, start: starts[i].seconds, dur: durs[i].seconds, tail: tails[i].seconds,
                orientation: VAECompositor.orientation(for: transform), gamma: s.exposureGamma ?? 1, cropX: s.cropX,
                kenBurns: s.kenBurns ?? false, fadeIn: i == 0 ? RenderPlanner.fadeIn : 0,
                fadeOut: i == segs.count - 1 ? RenderPlanner.fadeOut : 0))
        }
        guard layers.count == segs.count else { throw VAEError.renderFailed("区間を組み立てられません") }
        progress(0.05)

        // 音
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
        let music = MusicSynth.generate(seconds: spec.total + 1, mood: plan.mood)
        let (mixed, info) = AudioMix.mix(segments: segAudio, music: music.samples, total: total.seconds, xfade: spec.xfade,
                                         sampleRate: Self.sampleRate)
        let audioURL = workDir.appendingPathComponent("mix.caf")
        try MediaIO.writeCAF(mixed, sampleRate: Self.sampleRate, to: audioURL)
        let audioAsset = AVURLAsset(url: audioURL)
        if let at = try await audioAsset.loadTracks(withMediaType: .audio).first,
           let dst = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let r = try await at.load(.timeRange)
            try dst.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(total, r.duration)), of: at, at: .zero)
        }
        progress(0.15)

        // 字幕(採用した区間の会話だけ。区間ごとに作り、カットをまたがない)と冒頭のタイトル
        var overlays: [TextOverlay] = []
        var subStats = SubtitlePlanner.Stats()
        var subCount = 0
        if text.subtitles && !text.words.isEmpty {
            let fs = max(36, Double(Int(Double(min(spec.width, spec.height)) * 0.05)))
            let layout = SubtitleLayout.forCanvas(width: spec.width, fontSize: fs, measure: TextRenderer.measure(fontSize: fs))
            let (evs, stats) = SubtitlePlanner.events(segments: segs, starts: spec.starts, words: text.words, layout: layout)
            subStats = stats
            subCount = evs.count
            overlays += TextRenderer.subtitleOverlays(evs, width: spec.width, height: spec.height, fontSize: fs)
        }
        if let t = text.title, let o = TextRenderer.titleOverlay(t, width: spec.width, height: spec.height, total: total.seconds) {
            overlays.append(o)
        }

        // 映像の合成の設定
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = VAECompositor.self
        vc.renderSize = CGSize(width: spec.width, height: spec.height)
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = Self.instructions(starts: starts, durs: durs, tails: tails, layers: layers, total: total,
                                           overlays: OverlaySet(overlays))

        // 書き出し
        try? FileManager.default.removeItem(at: output)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw VAEError.exportFailed("書き出しの準備に失敗")
        }
        session.videoComposition = vc
        session.outputURL = output
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(start: .zero, duration: total)
        session.shouldOptimizeForNetworkUse = true
        let watcher = Task {
            while !Task.isCancelled {
                progress(0.15 + 0.85 * Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancelExport()
        }
        watcher.cancel()
        try? FileManager.default.removeItem(at: audioURL)
        switch session.status {
        case .completed:
            progress(1.0)
            return Result(url: output, duration: total.seconds, width: spec.width, height: spec.height, audio: info,
                          subtitleCount: subCount, subtitleStats: subStats, title: text.title.map { ($0.main + " " + $0.sub).trimmingCharacters(in: .whitespaces) })
        case .cancelled:
            throw VAEError.cancelled
        default:
            throw VAEError.exportFailed(session.error?.localizedDescription ?? "不明なエラー")
        }
    }
}
