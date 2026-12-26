import XCTest
@testable import VAECore

final class RenderPlannerTests: XCTestCase {
    func frames(bright: Double, motion: Double = 5, n: Int = 6) -> ArraySlice<FrameStats> {
        ArraySlice((0..<n).map { FrameStats(t: Double($0) / 2, sharp: 300, bright: bright, motion: motion) })
    }

    func testExposureGamma() {
        let g = RenderPlanner.exposureGamma(frames(bright: 60))
        XCTAssertGreaterThan(g, 1.0)
        XCTAssertLessThanOrEqual(g, 1.8)
        XCTAssertEqual(RenderPlanner.exposureGamma(frames(bright: 120)), 1.0)
        XCTAssertEqual(RenderPlanner.exposureGamma(frames(bright: 4)), 1.0)       // 真っ黒は持ち上げない
    }

    func testMatchGammasSoftenBigJumpsOnly() {
        let big = RenderPlanner.matchGammas([(80, 80, 80), (180, 180, 180)], [1, 1])
        XCTAssertGreaterThan(big[0], 1.0)          // 暗い側を明るく
        XCTAssertLessThan(big[1], 1.0)             // 明るい側を暗く
        XCTAssertEqual(RenderPlanner.matchGammas([(100, 100, 100), (120, 120, 120)], [1, 1]), [1, 1])
    }

    func testKenBurnsOnlyForStillShots() {
        XCTAssertTrue(RenderPlanner.wantsKenBurns(frames(bright: 120, motion: 0.2), dur: 2))
        XCTAssertFalse(RenderPlanner.wantsKenBurns(frames(bright: 120, motion: 8), dur: 2))
        XCTAssertFalse(RenderPlanner.wantsKenBurns(frames(bright: 120, motion: 0.2), dur: 1))
    }

    func testCropCenter() throws {
        // 横 1080p を縦 1080x1920 に: 1.78 倍なので切り抜く。顔が無ければ中央
        XCTAssertEqual(RenderPlanner.cropCenter(sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920, faces: []), 0.5)
        let right = RenderPlanner.cropCenter(sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920,
                                             faces: [FaceBox(x0: 0.75, x1: 0.85, area: 0.02)])
        XCTAssertGreaterThan(try XCTUnwrap(right), 0.8)
        // 人が左右に離れていて収まらない → 切り抜かない(ぼかした余白)
        XCTAssertNil(RenderPlanner.cropCenter(sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920,
                                              faces: [FaceBox(x0: 0.05, x1: 0.1, area: 0.01), FaceBox(x0: 0.9, x1: 0.95, area: 0.01)]))
        XCTAssertNil(RenderPlanner.cropCenter(sourceWidth: 1080, sourceHeight: 1920, canvasWidth: 1080, canvasHeight: 1920, faces: []))
        // アプリでは 2.7 倍まで(2026-12-23): 720p の横の動画(2.67 倍)も縦いっぱいに切り抜く。540p(3.56 倍)は拡大しすぎ
        XCTAssertEqual(RenderPlanner.cropMaxUpscale, 2.7)
        XCTAssertEqual(RenderPlanner.cropCenter(sourceWidth: 1280, sourceHeight: 720, canvasWidth: 1080, canvasHeight: 1920, faces: []), 0.5)
        XCTAssertNil(RenderPlanner.cropCenter(sourceWidth: 960, sourceHeight: 540, canvasWidth: 1080, canvasHeight: 1920, faces: []))
    }

    func testCanvasFollowsMajorityOrientation() {
        let clips = [TestClips.clip(idx: 0, seconds: 4, width: 1080, height: 1920), TestClips.clip(idx: 1, seconds: 4)]
        func seg(_ c: Int, _ d: Double) -> PlanSegment {
            PlanSegment(clip: c, name: "", start: 0, end: d, score: 0, cat: "", catJa: "", faces: 0, speech: false, created: 0,
                        unusable: 0, sharp: 0, motion: 0, dur: d, beats: nil, chapter: 0, reason: "")
        }
        XCTAssertTrue(RenderPlanner.canvas(clips: clips, segments: [seg(0, 3), seg(1, 2)]) == (1080, 1920))
        XCTAssertTrue(RenderPlanner.canvas(clips: clips, segments: [seg(0, 1), seg(1, 2)]) == (1920, 1080))
        XCTAssertTrue(RenderPlanner.canvas(clips: clips, segments: [seg(1, 2)], short: 360, orientation: .portrait) == (360, 640))
    }

    func testDissolveRules() {
        func seg(_ c: Int, _ ch: Int) -> PlanSegment {
            PlanSegment(clip: c, name: "", start: 0, end: 3, score: 0, cat: "", catJa: "", faces: 0, speech: false, created: 0,
                        unusable: 0, sharp: 0, motion: 0, dur: 3, beats: nil, chapter: ch, reason: "")
        }
        let segs = [seg(0, 0), seg(1, 0), seg(2, 1)]
        XCTAssertEqual(RenderPlanner.dissolveAfter(segs, rule: .chapter, d: 0.5), [false, true, false])
        XCTAssertEqual(RenderPlanner.dissolveAfter(segs, rule: .clip, d: 0.8), [true, true, false])
        XCTAssertEqual(RenderPlanner.dissolveAfter(segs, rule: .none, d: 0), [false, false, false])
    }
}

final class MusicTests: XCTestCase {
    func testGeneratesBeatGridAndPeak() {
        let t = MusicSynth.generate(seconds: 8, mood: "bright")
        XCTAssertGreaterThanOrEqual(t.frameCount, 8 * 48000)
        XCTAssertEqual(t.bpm, 118)
        XCTAssertEqual(t.beats[1] - t.beats[0], 60.0 / 118.0, accuracy: 1e-9)
        let peak = t.samples.map { abs($0) }.max() ?? 0
        XCTAssertEqual(Double(peak), 0.8, accuracy: 0.001)
        XCTAssertNotNil(Loudness.integrated(t.samples))
    }

    func testDeterministicAndMoodsDiffer() {
        let a = MusicSynth.generate(seconds: 3, mood: "calm", seed: 3)
        let b = MusicSynth.generate(seconds: 3, mood: "calm", seed: 3)
        XCTAssertEqual(a.samples, b.samples)
        XCTAssertEqual(MusicSynth.generate(seconds: 3, mood: "emotional").bpm, 84)
        XCTAssertEqual(MusicSynth.mood("unknown").bpm, 118)       // 知らない雰囲気は明るい曲
    }
}

final class LoudnessTests: XCTestCase {
    func sine(_ amp: Double, seconds: Double = 3, freq: Double = 1000) -> [Float] {
        let n = Int(seconds * 48000)
        var out = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            let v = Float(amp * sin(2 * Double.pi * freq * Double(i) / 48000))
            out[2 * i] = v
            out[2 * i + 1] = v
        }
        return out
    }

    func testSineMatchesBS1770Reference() throws {
        // 1 kHz の正弦波を左右に入れると、振幅 0.1(-20 dBFS)で -20 LUFS(規格の基準: 片側 0 dBFS で -3.01 LKFS)
        let l = try XCTUnwrap(Loudness.integrated(sine(0.1)))
        XCTAssertEqual(l, -20.0, accuracy: 0.2)
        let mono = try XCTUnwrap(Loudness.integrated((0..<48000 * 3).map { Float(sin(2 * Double.pi * 1000 * Double($0) / 48000)) }, channels: 1))
        XCTAssertEqual(mono, -3.01, accuracy: 0.2)
    }

    func testSilenceIsNil() {
        XCTAssertNil(Loudness.integrated([Float](repeating: 0, count: 48000 * 2)))
    }

    func testNormalizeAndGainLimit() throws {
        let n = AudioMix.normalize(sine(pow(10, -26.0 / 20)))   // -26 LUFS → +10 dB で -16 LUFS(上げ幅の上限 12 dB 以内)
        XCTAssertEqual(try XCTUnwrap(Loudness.integrated(n.samples)), -16, accuracy: 0.3)
        let quiet = AudioMix.normalize(sine(pow(10, -40.0 / 20)))
        XCTAssertEqual(quiet.gainDB, 12, accuracy: 1e-9)          // ほぼ無音の動画を大きく持ち上げない
    }

    func testLimiterKeepsPeaksUnderCeiling() {
        var x = sine(0.3, seconds: 1)
        for i in stride(from: 1000, to: x.count, by: 9000) { x[i] = 1.0 }
        let y = Loudness.limitPeaks(x, ceilDB: -3)
        XCTAssertLessThanOrEqual(Loudness.peakDB(y), -3.0 + 0.01)
        XCTAssertEqual(y.count, x.count)
    }
}

final class AudioMixTests: XCTestCase {
    func testMusicOnlyMixIsNormalisedAndLimited() throws {
        let music = MusicSynth.generate(seconds: 11, mood: "bright")
        let (out, info) = AudioMix.mix(segments: [], music: music.samples, total: 10, xfade: 0.5)
        XCTAssertEqual(out.count, 10 * 48000 * 2)
        XCTAssertLessThanOrEqual(info.peakDB, -3.0 + 0.05)
        let l = try XCTUnwrap(info.lufsAfter)
        XCTAssertEqual(l, -16, accuracy: 1.5)
        XCTAssertEqual(out[out.count - 2], 0, accuracy: 1e-6)    // 終わりはフェードアウト
    }

    func testAmbientSoundIsKeptQuietUnderMusic() throws {
        // 元の音(大きな雑音)と BGM。元の音は -34 dBFS 前後に下げてから混ぜる
        var noise = [Float](repeating: 0, count: 4 * 48000 * 2)
        var s: UInt32 = 1
        for i in noise.indices {
            s = s &* 1664525 &+ 1013904223
            noise[i] = (Float(s >> 8) / Float(1 << 24) - 0.5) * 0.8
        }
        let seg = AudioMix.SegmentAudio(samples: noise, timelineStart: 0, dur: 4)
        let (withNoise, _) = AudioMix.mix(segments: [seg], music: nil, total: 4, xfade: 0)
        XCTAssertEqual(withNoise.count, 4 * 48000 * 2)
        // 元の音だけでも、全体は目標の大きさ(最大 +12 dB まで)にそろう
        let l = try XCTUnwrap(Loudness.integrated(withNoise))
        XCTAssertLessThan(l, -14)
        XCTAssertGreaterThan(l, -30)
    }

    static func noise(_ seconds: Double, amp: Float = 0.8, seed: UInt32 = 1) -> [Float] {
        var x = [Float](repeating: 0, count: Int(seconds * 48000) * 2)
        var s = seed
        for i in x.indices {
            s = s &* 1664525 &+ 1013904223
            x[i] = (Float(s >> 8) / Float(1 << 24) - 0.5) * amp
        }
        return x
    }

    static func sine(_ seconds: Double, hz: Double = 440, amp: Float = 0.5) -> [Float] {
        let n = Int(seconds * 48000)
        var x = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            let v = amp * Float(sin(2 * Double.pi * hz * Double(i) / 48000))
            x[2 * i] = v
            x[2 * i + 1] = v
        }
        return x
    }

    /// 完成した音の [t0, t1] 秒の大きさ(dBFS)
    static func level(_ x: [Float], _ t0: Double, _ t1: Double) -> Double {
        let a = max(0, Int(t0 * 48000)) * 2, b = min(x.count, Int(t1 * 48000) * 2)
        return Loudness.rmsDB(x[a..<b])
    }

    /// 環境音は -34 dBFS、会話は -20 dBFS(RMS)にしてから混ぜる。全体の正規化(gainDB)を差し引くと、その大きさになる
    func testAmbientAndSpeechLevelsBeforeNormalisation() throws {
        for (speech, want) in [(false, AudioMix.ambientDB), (true, AudioMix.speechDB)] {
            let seg = AudioMix.SegmentAudio(samples: Self.noise(4), timelineStart: 0, dur: 4, speech: speech)
            let (out, info) = AudioMix.mix(segments: [seg], music: nil, total: 4, xfade: 0)
            XCTAssertLessThan(info.peakDB, AudioMix.peakCeilDB, "リミッターが掛かると比べられない")
            let pre = Self.level(out, 0.5, 3.5) - info.gainDB
            XCTAssertEqual(pre, want, accuracy: 0.5, speech ? "会話" : "環境音")
        }
        // BGM は -22 dBFS(RMS)。終わりの 2 秒のフェードアウトの前で測る
        let music = MusicSynth.generate(seconds: 11, mood: "bright")
        let (mo, mi) = AudioMix.mix(segments: [], music: music.samples, total: 10, xfade: 0)
        XCTAssertEqual(Self.level(mo, 0.5, 7.5) - mi.gainDB, AudioMix.musicRMSDB, accuracy: 1.0)
    }

    /// 章の境目のディゾルブ: 前の区間は重なりの 0.5 秒で 1→0、次の区間は 0→1 に直線で入れ替わる
    func testDissolveAudioRamps() {
        let d = 0.5
        let a = AudioMix.SegmentAudio(samples: Self.sine(2.5), timelineStart: 0, dur: 2, tail: d)
        let (ao, _) = AudioMix.mix(segments: [a], music: nil, total: 3, xfade: d)
        let full = Self.level(ao, 1.0, 1.5)
        XCTAssertEqual(Self.level(ao, 2.2, 2.3) - full, 20 * log10(0.5), accuracy: 1.0, "重なりの真ん中で半分")
        XCTAssertLessThan(Self.level(ao, 2.45, 2.5) - full, -18, "重なりの終わりでほぼ 0")
        XCTAssertLessThan(Self.level(ao, 2.55, 3.0), -100, "重なりの後は音が無い")
        let b = AudioMix.SegmentAudio(samples: Self.sine(2.0), timelineStart: 2.0, dur: 2, dissolveIn: true)
        let (bo, _) = AudioMix.mix(segments: [b], music: nil, total: 4, xfade: d)
        let bfull = Self.level(bo, 3.0, 3.5)
        XCTAssertLessThan(Self.level(bo, 2.0, 2.05) - bfull, -18, "入ってくる区間の頭はほぼ 0")
        XCTAssertEqual(Self.level(bo, 2.2, 2.3) - bfull, 20 * log10(0.5), accuracy: 1.0)
        XCTAssertEqual(Self.level(bo, 2.6, 2.9) - bfull, 0, accuracy: 0.5, "重なりの後は元の大きさ")
    }

    /// 環境音どうしのカット(J/L カット): 前後に 0.25 秒ずつはみ出し、カットの時刻でちょうど半分になる
    func testJLCutAudioRamps() {
        let pre = RenderPlanner.ambientOverlapSec, post = RenderPlanner.ambientOverlapSec
        let seg = AudioMix.SegmentAudio(samples: Self.sine(pre + 2 + post), timelineStart: 1.0, pre: pre, dur: 2, post: post)
        let (o, _) = AudioMix.mix(segments: [seg], music: nil, total: 4, xfade: 0)
        let full = Self.level(o, 1.7, 2.3)
        XCTAssertLessThan(Self.level(o, 0.0, 0.7), -100, "はみ出しより前は音が無い")
        XCTAssertEqual(Self.level(o, 0.95, 1.05) - full, 20 * log10(0.5), accuracy: 1.0, "カットの時刻で半分(J カット)")
        XCTAssertLessThan(Self.level(o, 0.75, 0.78) - full, -18, "はみ出しの頭はほぼ 0")
        XCTAssertEqual(Self.level(o, 2.95, 3.05) - full, 20 * log10(0.5), accuracy: 1.0, "次のカットの時刻で半分(L カット)")
        XCTAssertLessThan(Self.level(o, 3.3, 4.0), -100, "はみ出しより後は音が無い")
    }

    func testSilentInputsDoNotCrash() {
        let seg = AudioMix.SegmentAudio(samples: [Float](repeating: 0, count: 48000 * 2), timelineStart: 0, dur: 1)
        let (out, info) = AudioMix.mix(segments: [seg], music: nil, total: 1, xfade: 0)
        XCTAssertEqual(out.count, 48000 * 2)
        XCTAssertNil(info.lufsBefore)
        XCTAssertEqual(info.gainDB, 0)
    }
}
