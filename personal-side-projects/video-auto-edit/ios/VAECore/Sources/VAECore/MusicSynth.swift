import Foundation

/// BGM をコードで作る(Python の vae/highlight/music.py の移植)。録音した音源を使わないので、権利の問題が無い。
/// 拍の位置が分かっているので、カットを拍に合わせられる。
/// 注意: 品質は「検証用」。耳での確認はしていない(聴感は未確認)
public enum MusicSynth {
    public static let sampleRate = 48000

    public struct Mood: Sendable {
        public let bpm: Double
        public let root: Int
        public let drive: Double
    }

    /// (度数, 長三和音か)
    static let progressions: [String: [(Int, Bool)]] = [
        "bright": [(0, true), (7, true), (9, false), (5, true)],       // I - V - vi - IV
        "calm": [(0, true), (9, false), (5, true), (7, true)],         // I - vi - IV - V
        "emotional": [(9, false), (5, true), (0, true), (7, true)],    // vi - IV - I - V
    ]
    static let moods: [String: Mood] = [
        "bright": Mood(bpm: 118, root: 60, drive: 1.0),
        "calm": Mood(bpm: 92, root: 57, drive: 0.55),
        "emotional": Mood(bpm: 84, root: 55, drive: 0.7),
    ]

    public static func mood(_ name: String) -> Mood { moods[name] ?? moods["bright"]! }

    public struct Track: Sendable {
        /// 左右が交互に並んだ標本(L, R, L, R, …)
        public var samples: [Float]
        public var sampleRate: Int
        public var beats: [Double]
        public var bpm: Double
        public var frameCount: Int { samples.count / 2 }
    }

    static func midi(_ n: Int) -> Double { 440.0 * pow(2.0, Double(n - 69) / 12.0) }

    // 1 周期分の波形の表(線形補間で引く)
    static let tableSize = 4096
    static let sineTable: [Float] = (0...tableSize).map { Float(sin(2 * Double.pi * Double($0) / Double(tableSize))) }
    /// 帯域を制限したのこぎり波(8 倍音まで。耳に痛くない)
    static let sawTable: [Float] = (0...tableSize).map { i in
        let x = 2 * Double.pi * Double(i) / Double(tableSize)
        var v = 0.0
        for k in 1...8 { v += sin(x * Double(k)) / Double(k) }
        return Float(v * 0.6)
    }

    static func tone(_ freq: Double, _ n: Int, saw: Bool, sr: Int) -> [Float] {
        let table = saw ? sawTable : sineTable
        var out = [Float](repeating: 0, count: n)
        let inc = freq * Double(tableSize) / Double(sr)
        var ph = 0.0
        table.withUnsafeBufferPointer { t in
            for i in 0..<n {
                let j = Int(ph)
                let f = Float(ph - Double(j))
                out[i] = t[j] + (t[j + 1] - t[j]) * f
                ph += inc
                if ph >= Double(tableSize) { ph -= Double(tableSize) }
            }
        }
        return out
    }

    /// 立ち上がり a 秒・減衰 d 秒の包絡線(min(1, t/a) × exp(-t/d))
    static func env(_ n: Int, _ a: Double, _ d: Double, sr: Int) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        let k = exp(-1.0 / (max(d, 1e-4) * Double(sr)))
        var e = 1.0
        let aN = max(a, 1e-4) * Double(sr)
        for i in 0..<n {
            out[i] = Float(min(1.0, Double(i) / aN) * e)
            e *= k
        }
        return out
    }

    /// 再現できる乱数(xorshift64*)
    struct RNG {
        var s: UInt64
        init(seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
        mutating func next() -> UInt64 {
            s ^= s >> 12
            s ^= s << 25
            s ^= s >> 27
            return s &* 2685821657736338717
        }
        mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func normal() -> Double {
            let u1 = max(uniform(), 1e-12), u2 = uniform()
            return sqrt(-2 * log(u1)) * cos(2 * Double.pi * u2)
        }
    }

    /// seconds 秒以上の BGM を作る。戻り値の標本のピークは 0.8
    public static func generate(seconds: Double, mood moodName: String = "bright", seed: UInt64 = 1,
                                sampleRate sr: Int = sampleRate) -> Track {
        var rng = RNG(seed: seed)
        let m = mood(moodName)
        let prog = progressions[moodName] ?? progressions["bright"]!
        let beat = 60.0 / m.bpm
        let bars = Int(ceil(max(seconds, 0.1) / (4 * beat))) + 1
        let n = Int((Double(bars) * 4 * beat + 2) * Double(sr))
        var left = [Float](repeating: 0, count: n), right = [Float](repeating: 0, count: n)

        func add(_ sig: [Float], _ t: Double, _ gain: Double, _ pan: Double = 0) {
            let i = Int(t * Double(sr))
            let j = min(n, i + sig.count)
            guard j > i else { return }
            let gl = Float(gain * (1 - pan)), gr = Float(gain * (1 + pan))
            for k in i..<j {
                left[k] += sig[k - i] * gl
                right[k] += sig[k - i] * gr
            }
        }

        let kickN = Int(0.18 * Double(sr))
        var kick = [Float](repeating: 0, count: kickN)
        var ph = 0.0
        let kenv = env(kickN, 0.002, 0.09, sr: sr)
        for i in 0..<kickN {
            let f = 110.0 + (45.0 - 110.0) * Double(i) / Double(max(1, kickN - 1))
            ph += 2 * Double.pi * f / Double(sr)
            kick[i] = Float(sin(ph)) * kenv[i]
        }
        let snareN = Int(0.16 * Double(sr))
        let senv = env(snareN, 0.001, 0.05, sr: sr)
        let snare = (0..<snareN).map { Float(rng.normal()) * senv[$0] }
        let hatN = Int(0.05 * Double(sr))
        let henv = env(hatN, 0.0005, 0.012, sr: sr)
        let hatRaw = (0..<hatN).map { Float(rng.normal()) * henv[$0] }
        let hat = (0..<hatN).map { $0 == 0 ? hatRaw[0] : hatRaw[$0] - hatRaw[$0 - 1] }   // 高域だけ残す

        let padN = Int(4 * beat * Double(sr))
        let padEnv = env(padN, 0.25, 6.0, sr: sr)
        let eighth = Int(beat / 2 * Double(sr))
        let bassEnv = env(eighth, 0.005, 0.18, sr: sr)
        let arpEnv = env(eighth, 0.003, 0.25, sr: sr)

        for b in 0..<bars {
            let (deg, major) = prog[b % prog.count]
            let chord = [m.root + deg, m.root + deg + (major ? 4 : 3), m.root + deg + 7]
            let t0 = Double(b) * 4 * beat
            let intro = b < 2 || b >= bars - 2                    // 最初と最後の 2 小節は静かに
            var pad = [Float](repeating: 0, count: padN)
            for x in chord {
                let tn = tone(midi(x), padN, saw: true, sr: sr)
                for i in 0..<padN { pad[i] += tn[i] / 3 * padEnv[i] }
            }
            add(pad, t0, 0.10, -0.2)
            add(pad, t0, 0.10, 0.2)
            for k in 0..<8 {                                       // ベース: 8 分音符
                if intro && k % 2 == 1 { continue }
                var bass = tone(midi(m.root + deg - 24), eighth, saw: false, sr: sr)
                for i in 0..<eighth { bass[i] *= bassEnv[i] }
                add(bass, t0 + Double(k) * beat / 2, 0.35 * m.drive)
            }
            for k in 0..<8 {                                       // アルペジオ
                let note = chord[k % 3] + 12 + (k % 4 == 3 ? 12 : 0)
                var arp = tone(midi(note), eighth, saw: false, sr: sr)
                for i in 0..<eighth { arp[i] *= arpEnv[i] }
                add(arp, t0 + Double(k) * beat / 2, 0.09, k % 2 == 1 ? 0.4 : -0.4)
            }
            if intro { continue }
            for k in 0..<4 {
                add(kick, t0 + Double(k) * beat, 0.9 * m.drive)
                if k == 1 || k == 3 { add(snare, t0 + Double(k) * beat, 0.25 * m.drive) }
                add(hat, t0 + Double(k) * beat + beat / 2, 0.12 * m.drive, 0.3)
            }
        }
        // やわらかく飽和させ、ピークを 0.8 にそろえる
        let t12 = Float(tanh(1.2))
        var peak: Float = 1e-6
        for i in 0..<n {
            left[i] = tanhf(left[i] * 1.2) / t12
            right[i] = tanhf(right[i] * 1.2) / t12
            peak = max(peak, abs(left[i]), abs(right[i]))
        }
        let g = 0.8 / peak
        var inter = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            inter[2 * i] = left[i] * g
            inter[2 * i + 1] = right[i] * g
        }
        return Track(samples: inter, sampleRate: sr, beats: (0..<(bars * 4)).map { Double($0) * beat }, bpm: m.bpm)
    }
}
