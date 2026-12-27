import XCTest
@testable import VAECore

/// BGM の測れる性質(2026-12-27 の測定と直し。IOS_APP.md の「BGM の測定と直し」)。
/// 耳で確かめる代わりではない: 音の終わりのプツッという音・直流・低音の偏り・スマホのスピーカーで聞こえる量・繰り返しの単調さ・終わり方を数値で確かめる。
/// しきい値は、直す前の合成(f5f6e8e)では通らず、直した後は余裕をもって通る値(直す前 → 後は各テストの説明に書いた。同じ計算の Python で測った)
final class MusicQualityTests: XCTestCase {
    static let moods = ["bright", "calm", "emotional"]

    /// 2 次の区間の縦続(scipy の butter(..., output="sos") と同じ係数、48 kHz)
    static func sosFilter(_ x: [Double], _ sos: [[Double]]) -> [Double] {
        var y = x
        for s in sos {
            let (b0, b1, b2, a1, a2) = (s[0], s[1], s[2], s[4], s[5])
            var z1 = 0.0, z2 = 0.0
            for i in y.indices {
                let v = y[i]
                let out = b0 * v + z1
                z1 = b1 * v - a1 * out + z2
                z2 = b2 * v - a2 * out
                y[i] = out
            }
        }
        return y
    }

    /// 8 次の高域通過 12 kHz: 和音・ベース・アルペジオ・キックの音はどれも約 6 kHz までなので、ここを通るのは段差(プツッ)だけ
    static let hp12k: [[Double]] = [
        [0.00926728558408878, -0.01853457116817756, 0.00926728558408878, 1.0, -1.3877787807814457e-16, 0.009700556535263622],
        [1.0, -2.0, 1.0, 1.0, -1.9428902930940244e-16, 0.0920192104555731],
        [1.0, -2.0, 1.0, 1.0, -1.6653345369377353e-16, 0.2857021544554057],
        [1.0, -2.0, 1.0, 1.0, -2.220446049250313e-16, 0.6735136777159917],
    ]
    /// 4 次の高域通過 250 Hz: スマホのスピーカーの代わり(200 Hz 前後より下はほとんど出ない)
    static let hp250: [[Double]] = [
        [0.9581418831114203, -1.9162837662228407, 0.9581418831114203, 1.0, -1.9402775137055313, 0.9413169190963587],
        [1.0, -2.0, 1.0, 1.0, -1.9742099911308102, 0.975267574127527],
    ]
    /// 4 次の低域通過 120 Hz
    static let lp120: [[Double]] = [
        [3.728051643262425e-09, 7.45610328652485e-09, 3.728051643262425e-09, 1.0, -1.971148608851042, 0.9713918145668796],
        [1.0, 2.0, 1.0, 1.0, -1.9878047097960423, 0.9880499705872483],
    ]

    static func channel(_ x: [Float], _ c: Int) -> [Double] {
        var out = [Double](repeating: 0, count: x.count / 2)
        for i in out.indices { out[i] = Double(x[2 * i + c]) }
        return out
    }

    static func interleave(_ l: [Double], _ r: [Double]) -> [Float] {
        var out = [Float](repeating: 0, count: l.count * 2)
        for i in l.indices {
            out[2 * i] = Float(l[i])
            out[2 * i + 1] = Float(r[i])
        }
        return out
    }

    static func db(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }

    func testEnvelopeEndsAtZeroAndStartsAtZero() {
        for (n, a, d, rel) in [(12_000, 0.003, 0.3, 0.03), (600, 0.004, 0.22, 0.012), (10, 0.12, 5.0, 0.3), (130_000, 0.12, 5.0, 0.3)] {
            let e = MusicSynth.env(n, a, d, rel, sr: 48000)
            XCTAssertEqual(e.count, n)
            XCTAssertEqual(e[0], 0, accuracy: 1e-6, "立ち上がりは 0 から")
            let peak = e.max() ?? 0
            XCTAssertLessThanOrEqual(Double(e[n - 1]), max(1e-3 * Double(peak), 1e-6), "最後は 0 まで下がる(n = \(n))")
        }
        XCTAssertTrue(MusicSynth.env(0, 0.01, 0.1, 0.01, sr: 48000).isEmpty)
    }

    /// 直す前: 音が鳴っている途中で切れていた(パッドは 71%、アルペジオは 36%、ベースは 24% の大きさのまま)。
    /// 12 kHz 以上の成分のピーク(ピーク比): 直す前 -27〜-32 dB → 後 -84〜-85 dB(なめらかな音だけなら -90 dB 前後)
    func testNoClicksAtNoteBoundaries() {
        for mood in Self.moods {
            let t = MusicSynth.render(seconds: 21, mood: mood, seed: 1, end: 20, sr: 48000, parts: .tonal)
            var worst = -200.0
            for c in 0..<2 {
                let x = Self.channel(t.samples, c)
                let h = Self.sosFilter(x, Self.hp12k)
                let pk = x.map { abs($0) }.max() ?? 1
                worst = max(worst, Self.db((h.map { abs($0) }.max() ?? 0) / pk))
            }
            print("VAE-BGM clicks \(mood): HF peak \(String(format: "%.1f", worst)) dB")
            XCTAssertLessThan(worst, -60, "音の境目にプツッという段差がある(\(mood))")
        }
    }

    /// 直す前: 60〜120 Hz が全体の 83%(明るい曲)、120 Hz 以下が 63〜74%。スマホのスピーカーの代わり(250 Hz の高域通過)で
    /// ラウドネスが 3.9〜6.9 dB 下がった。直流は -58〜-64 dBFS。後: 120 Hz 以下 28〜46%、下がるのは 1.6〜4.2 dB、直流 -79 dBFS 以下
    func testBalanceDCAndLoudnessThroughMix() throws {
        for mood in Self.moods {
            let t = MusicSynth.generate(seconds: 46, mood: mood, end: 45)
            XCTAssertEqual(Double(t.samples.map { abs($0) }.max() ?? 0), 0.8, accuracy: 0.001)
            let l = Self.channel(t.samples, 0), r = Self.channel(t.samples, 1)
            let dc = max(Self.db(abs(l.reduce(0, +) / Double(l.count))), Self.db(abs(r.reduce(0, +) / Double(r.count))))
            XCTAssertLessThan(dc, -70, "直流が残っている(\(mood))")

            let (out, info) = AudioMix.mix(segments: [], music: t.samples, total: 45, xfade: 0)
            XCTAssertEqual(try XCTUnwrap(info.lufsAfter), AudioMix.targetLUFS, accuracy: 0.5)
            XCTAssertLessThanOrEqual(info.peakDB, AudioMix.peakCeilDB + 0.01)
            let ol = Self.channel(out, 0), or = Self.channel(out, 1)
            let full = try XCTUnwrap(Loudness.integrated(out))
            let phone = try XCTUnwrap(Loudness.integrated(Self.interleave(Self.sosFilter(ol, Self.hp250), Self.sosFilter(or, Self.hp250))))
            let lowL = Self.sosFilter(ol, Self.lp120), lowR = Self.sosFilter(or, Self.lp120)
            let eLow = lowL.reduce(0) { $0 + $1 * $1 } + lowR.reduce(0) { $0 + $1 * $1 }
            let eAll = ol.reduce(0) { $0 + $1 * $1 } + or.reduce(0) { $0 + $1 * $1 }
            let lowShare = 10 * log10(eLow / eAll)
            print("VAE-BGM balance \(mood): dc \(String(format: "%.1f", dc)) dBFS, phone drop \(String(format: "%.1f", full - phone)) dB, " +
                  "below 120 Hz \(String(format: "%.1f", lowShare)) dB, mix \(info.lufsAfter ?? 0) LUFS peak \(info.peakDB) dBFS")
            XCTAssertLessThan(full - phone, 5.0, "スマホのスピーカーで BGM が大きく痩せる(\(mood))")
            XCTAssertLessThan(lowShare, -3.0, "120 Hz 以下に偏っている(全体の半分以上)(\(mood))")
        }
    }

    /// 直す前: 4 小節(8〜11 秒)ごとにまったく同じ音の繰り返しで、60 秒の中で違う小節は 4 つだけ。後: 10〜12 個
    func testVariesOverTime() {
        for mood in Self.moods {
            let t = MusicSynth.generate(seconds: 61, mood: mood, end: 60)
            let bar = 4 * 60.0 / t.bpm * 48000
            let frames = 60 * 48000
            var mono = [Double](repeating: 0, count: frames)
            for i in 0..<frames { mono[i] = (Double(t.samples[2 * i]) + Double(t.samples[2 * i + 1])) / 2 }
            let bl = Int(bar) - 2
            let nb = Int(Double(frames) / bar) - 1
            let bars: [[Double]] = (0..<nb).map { i in Array(mono[Int(Double(i) * bar)..<Int(Double(i) * bar) + bl]) }
            func sim(_ a: [Double], _ b: [Double]) -> Double {
                var d = 0.0, ea = 0.0, eb = 0.0
                for i in a.indices {
                    d += a[i] * b[i]
                    ea += a[i] * a[i]
                    eb += b[i] * b[i]
                }
                return d / (sqrt(ea * eb) + 1e-12)
            }
            var distinct: [Int] = []
            for i in 2..<(nb - 3) where !distinct.contains(where: { sim(bars[i], bars[$0]) > 0.95 }) { distinct.append(i) }
            print("VAE-BGM variation \(mood): \(distinct.count) distinct bars of \(nb - 5) in 60 s")
            XCTAssertGreaterThanOrEqual(distinct.count, 8, "同じ小節の繰り返しが多い(\(mood))")
        }
    }

    /// seed で曲の並びが変わる(テンポ・拍は同じ)。直す前は seed で雑音しか変わらず、相関 0.98。後 0.79〜0.84
    func testSeedChangesArrangementButNotTempo() {
        for mood in Self.moods {
            let a = MusicSynth.generate(seconds: 20, mood: mood, seed: 1, end: 19)
            let b = MusicSynth.generate(seconds: 20, mood: mood, seed: 2, end: 19)
            XCTAssertEqual(a.bpm, b.bpm)
            XCTAssertEqual(a.beats, b.beats)
            XCTAssertEqual(a.samples, MusicSynth.generate(seconds: 20, mood: mood, seed: 1, end: 19).samples, "同じ seed なら同じ曲")
            let x = Self.channel(a.samples, 0), y = Self.channel(b.samples, 0)
            let n = Double(x.count)
            let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
            var sxy = 0.0, sxx = 0.0, syy = 0.0
            for i in x.indices {
                sxy += (x[i] - mx) * (y[i] - my)
                sxx += (x[i] - mx) * (x[i] - mx)
                syy += (y[i] - my) * (y[i] - my)
            }
            let corr = sxy / sqrt(sxx * syy)
            print("VAE-BGM seeds \(mood): correlation \(String(format: "%.3f", corr))")
            XCTAssertLessThan(corr, 0.9, "seed を変えても、ほとんど同じ曲(\(mood))")
        }
    }

    func testSeedFromClipsIsStableAndOrderIndependent() {
        func clip(_ idx: Int, _ created: Double, _ dur: Double) -> ClipAnalysis {
            var c = TestClips.clip(idx: idx, seconds: 2, created: created)
            c.duration = dur
            return c
        }
        let a = [clip(0, 1_700_000_000, 12.5), clip(1, 1_700_000_100, 8)]
        let b = [clip(5, 1_700_000_100, 8), clip(3, 1_700_000_000, 12.5)]
        XCTAssertEqual(MusicSynth.seed(for: a), MusicSynth.seed(for: b), "並び順・番号に依らない")
        XCTAssertNotEqual(MusicSynth.seed(for: a), MusicSynth.seed(for: [clip(0, 1_700_000_000, 12.5)]))
        XCTAssertNotEqual(MusicSynth.seed(for: []), 0)
    }

    /// 直す前: 太鼓は動画の最後まで鳴り続け、2 秒のフェードアウトの途中で切れた(動画の終わりは小節の中のでたらめな位置)。
    /// 後: 終わりの 1 秒以上前の 1 拍目か 3 拍目で太鼓が止まり、主和音が響いて終わる
    func testEndingStopsDrumsOnBeatAndRingsChord() throws {
        for mood in Self.moods {
            for end in [20.0, 33.0] {
                let bpm = MusicSynth.mood(mood).bpm, beat = 60 / bpm
                let intro = MusicSynth.introBars(end: end)
                XCTAssertEqual(intro, end < 30 ? 1 : 2)
                let d = try XCTUnwrap(MusicSynth.finalHit(end: end, bpm: bpm, introBars: intro))
                XCTAssertLessThanOrEqual(d, end - 1.0 + 1e-9)
                XCTAssertGreaterThan(d, end - 1.0 - 2 * beat - 1e-9)
                XCTAssertEqual((d / (2 * beat)).rounded(), d / (2 * beat), accuracy: 1e-6, "1 拍目か 3 拍目")
                let drums = MusicSynth.render(seconds: end + 1, mood: mood, seed: 1, end: end, sr: 48000, parts: [.kick, .snare, .hat])
                let after = drums.samples[(Int((d + 0.3) * 48000) * 2)..<(Int(end * 48000) * 2)].map { abs($0) }.max() ?? 0
                XCTAssertLessThan(after, 1e-3, "終わりの一打の後も太鼓が鳴っている(\(mood), \(end) 秒)")
                let pad = MusicSynth.render(seconds: end + 1, mood: mood, seed: 1, end: end, sr: 48000, parts: [.pad])
                let ring = Loudness.rmsDB(pad.samples[(Int((d + 0.2) * 48000) * 2)..<(Int((end - 0.5) * 48000) * 2)])
                let body = Loudness.rmsDB(pad.samples[0..<(Int(d * 48000) * 2)])
                print("VAE-BGM ending \(mood) \(end) s: final hit at \(String(format: "%.3f", d)) s, chord \(String(format: "%.1f", ring - body)) dB")
                XCTAssertGreaterThan(ring - body, -10, "終わりの和音が響いていない(\(mood))")
            }
        }
        XCTAssertNil(MusicSynth.finalHit(end: 4, bpm: 118, introBars: 1), "短すぎる曲は終わりの一打なし(フェードアウトだけ)")
    }

    /// 和音は調の音だけで、前の和音の近くに置く。直す前は基本形のまま動き、3 音の動きの和が最大 21〜26 半音。後は 9 以下
    func testVoicingInKeyAndSmooth() {
        for mood in Self.moods {
            let root = MusicSynth.mood(mood).root
            let scale = Set([0, 2, 4, 5, 7, 9, 11].map { (root + $0) % 12 })
            for prog in [MusicSynth.progressionsA[mood]!] + MusicSynth.progressionsB[mood]! {
                var prev: [Int]?
                for _ in 0..<3 {
                    for (deg, major) in prog {
                        let c = [root + deg, root + deg + (major ? 4 : 3), root + deg + 7]
                        let v = MusicSynth.voicing(c, previous: prev)
                        XCTAssertEqual(Set(v.map { $0 % 12 }), Set(c.map { $0 % 12 }), "和音の音が変わった")
                        XCTAssertTrue(v.allSatisfy { scale.contains($0 % 12) }, "調に無い音(\(mood))")
                        XCTAssertGreaterThanOrEqual(v[0], 52)
                        XCTAssertLessThanOrEqual(v[2], 76)
                        if let p = prev { XCTAssertLessThanOrEqual(zip(v, p).reduce(0) { $0 + abs($1.0 - $1.1) }, 9) }
                        prev = v
                    }
                }
            }
        }
    }
}
