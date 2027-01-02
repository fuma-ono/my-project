import Foundation

/// BGM をコードで作る。録音した音源を使わないので、権利の問題が無い。拍の位置が分かっているので、カットを拍に合わせられる。
/// 元は Python の vae/highlight/music.py の移植。2026-12-27 に測定で見つかった欠点を直した(IOS_APP.md の「BGM の測定と直し」):
/// - 音の終わりを 0 まで滑らかに下げる(前は鳴っている途中で切れてプツッと鳴った: 12 kHz 以上の成分が -29 dB → -84 dB)
/// - 低音に偏らない(60〜120 Hz が全体の 83% → 44%)。ベースに倍音を足し、スマホのスピーカーでも聞こえるように
/// - 4 小節の繰り返しだけにしない: 8 小節ごとに A / B の部分(和音の進行・アルペジオ・ベース・ハイハット)、区切りのフィルとシンバル、
///   打つ強さの揺らぎ、雑音の音色を 4 通り。seed で並びが変わる(動画ごとに違う曲になる)
/// - 終わり: 動画の終わりの 1 秒以上前の 1 拍目か 3 拍目で太鼓を止め、主和音(I)を鳴らして終える
/// - 直流を除く、和音は前の和音に近い転回形でつなぐ、パッドは左右で少しだけ音程をずらして広がりを出す
/// 数値はすべて測定(Python の同じ計算と、VAECore のテスト)。耳での確認はしていない(聴感は未確認)
public enum MusicSynth {
    public static let sampleRate = 48000

    public struct Mood: Sendable {
        public let bpm: Double
        public let root: Int
        public let drive: Double
    }

    static let moods: [String: Mood] = [
        "bright": Mood(bpm: 118, root: 60, drive: 1.0),
        "calm": Mood(bpm: 92, root: 57, drive: 0.55),
        "emotional": Mood(bpm: 84, root: 55, drive: 0.7),
    ]

    /// (度数, 長三和音か)。A は前からの進行、B は 2 つ目の部分の進行(seed でどちらかを選ぶ)
    static let progressionsA: [String: [(Int, Bool)]] = [
        "bright": [(0, true), (7, true), (9, false), (5, true)],       // I - V - vi - IV
        "calm": [(0, true), (9, false), (5, true), (7, true)],         // I - vi - IV - V
        "emotional": [(9, false), (5, true), (0, true), (7, true)],    // vi - IV - I - V
    ]
    static let progressionsB: [String: [[(Int, Bool)]]] = [
        "bright": [[(5, true), (7, true), (4, false), (9, false)], [(9, false), (5, true), (0, true), (7, true)]],
        "calm": [[(5, true), (0, true), (2, false), (7, true)], [(2, false), (7, true), (4, false), (9, false)]],
        "emotional": [[(5, true), (7, true), (4, false), (9, false)], [(2, false), (9, false), (5, true), (7, true)]],
    ]
    /// アルペジオ: 和音の 3 音とその 1 オクターブ上(0〜5)の並び。-1 は休み
    static let arpPatterns: [[Int]] = [[0, 1, 2, 3, 4, 3, 2, 1], [0, 2, 1, 3, 2, 4, 3, 5], [3, 2, 1, 2, 0, 2, 1, 4],
                                       [0, -1, 2, -1, 3, -1, 1, 4]]
    /// ベース: 和音の根音からの半音の数(8 分音符ごと)。-1 は休み(前の音を伸ばす)
    static let bassPatterns: [String: [[Int]]] = [
        "bright": [[0, 0, 0, 0, 0, 0, 0, 0], [0, 0, 12, 0, 0, 7, 0, 12], [0, -1, 0, 7, 0, -1, 0, 12]],
        "calm": [[0, -1, -1, 0, 7, -1, -1, -1], [0, -1, 0, -1, 7, -1, 12, -1], [0, -1, -1, 7, -1, -1, 0, -1]],
        "emotional": [[0, -1, -1, 0, 0, -1, -1, -1], [0, -1, 7, -1, 0, -1, 12, -1], [0, -1, -1, -1, 7, -1, 0, -1]],
    ]
    static let introBass = [0, -1, -1, -1, 0, -1, -1, -1]

    // 楽器の大きさ(測定で決めた。IOS_APP.md の表)
    static let padGain = 0.11, bassGain = 0.24, arpGain = 0.065
    static let kickGain = 0.5, snareGain = 0.24, hatGain = 0.11, crashGain = 0.06
    /// 最後に軽く丸める強さ(tanh)。ピークの近くだけが最大 3.2 dB 下がる
    static let saturation = 1.2

    public static func mood(_ name: String) -> Mood { moods[name] ?? moods["bright"]! }

    public struct Track: Sendable {
        /// 左右が交互に並んだ標本(L, R, L, R, …)
        public var samples: [Float]
        public var sampleRate: Int
        public var beats: [Double]
        public var bpm: Double
        public var frameCount: Int { samples.count / 2 }
    }

    /// 楽器ごとに鳴らすかどうか(テストで 1 つずつ測るため)
    struct Parts: OptionSet, Sendable {
        let rawValue: Int
        static let pad = Parts(rawValue: 1), bass = Parts(rawValue: 2), arp = Parts(rawValue: 4), kick = Parts(rawValue: 8)
        static let snare = Parts(rawValue: 16), hat = Parts(rawValue: 32), crash = Parts(rawValue: 64)
        static let all: Parts = [.pad, .bass, .arp, .kick, .snare, .hat, .crash]
        static let tonal: Parts = [.pad, .bass, .arp, .kick]
    }

    static func midi(_ n: Int) -> Double { 440.0 * pow(2.0, Double(n - 69) / 12.0) }

    // 1 周期分の波形の表(線形補間で引く)。どれも倍音を少なくしてあるので折り返し(エイリアス)が起きない
    // (いちばん高いパッドの音でも 10 倍音が約 6 kHz)
    static let tableSize = 4096
    static func table(_ f: (Double) -> Double) -> [Float] {
        let v = (0...tableSize).map { f(2 * Double.pi * Double($0) / Double(tableSize)) }
        let m = v.map { abs($0) }.max() ?? 1
        return v.map { Float($0 / m) }
    }
    static let sineTable: [Float] = table { sin($0) }
    /// パッド: 10 倍音まで、倍音を 1/k^1.5 で弱める(のこぎり波の 1/k より柔らかい)
    static let padTable: [Float] = table { x in (1...10).reduce(0.0) { $0 + sin(x * Double($1)) / pow(Double($1), 1.5) } }
    /// ベース: 基音に 2 倍音・3 倍音を足す(スマホのスピーカーは 100 Hz 前後が出ないので、倍音で聞こえるようにする)
    static let bassTable: [Float] = table { x in sin(x) + 0.5 * sin(2 * x) + 0.25 * sin(3 * x) }
    /// アルペジオ: 正弦波に少しだけ 2 倍音
    static let arpTable: [Float] = table { x in sin(x) + 0.12 * sin(2 * x) }

    static func tone(_ table: [Float], _ freq: Double, _ n: Int, sr: Int) -> [Float] {
        var out = [Float](repeating: 0, count: max(0, n))
        guard n > 0 else { return out }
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

    /// 包絡線: 立ち上がり a 秒(なめらかな cos)× 減衰 exp(-t/d) × 最後の rel 秒で 0 まで下げる(cos)。
    /// 最後の標本はほぼ 0 になるので、音の終わりで段差(プツッという音)ができない
    static func env(_ n: Int, _ a: Double, _ d: Double, _ rel: Double, sr: Int) -> [Float] {
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        let aN = max(a * Double(sr), 1)
        let k = exp(-1.0 / (max(d, 1e-4) * Double(sr)))
        let rN = min(max(rel * Double(sr), 1), Double(n))
        let r0 = Double(n) - rN
        var e = 1.0
        for i in 0..<n {
            let x = Double(i)
            let att = x < aN ? 0.5 - 0.5 * cos(Double.pi * x / aN) : 1
            let q = x - r0
            let r = q > 0 ? 0.5 + 0.5 * cos(Double.pi * min(q, rN) / rN) : 1
            out[i] = Float(att * e * r)
            e *= k
        }
        return out
    }

    static func onePoleLowPass(_ x: [Double], _ fc: Double, sr: Int) -> [Double] {
        let a = exp(-2 * Double.pi * fc / Double(sr))
        var y = [Double](repeating: 0, count: x.count)
        var prev = 0.0
        for i in x.indices {
            prev = (1 - a) * x[i] + a * prev
            y[i] = prev
        }
        return y
    }

    static func onePoleHighPass(_ x: [Double], _ fc: Double, sr: Int) -> [Double] {
        let a = exp(-2 * Double.pi * fc / Double(sr))
        let g = (1 + a) / 2
        var y = [Double](repeating: 0, count: x.count)
        var px = 0.0, py = 0.0
        for i in x.indices {
            py = g * (x[i] - px) + a * py
            px = x[i]
            y[i] = py
        }
        return y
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
        mutating func uniform() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func noise(_ n: Int) -> [Double] {
            var out = [Double](repeating: 0, count: n)
            for i in 0..<n { out[i] = uniform() * 2 - 1 }
            return out
        }
    }

    /// (seed, a, b, c) から [0, 1) の数(splitmix64)。打つ強さの揺らぎに使う(呼ぶ順番に依らない)
    static func hash01(_ seed: UInt64, _ a: Int, _ b: Int, _ c: Int) -> Double {
        var z = seed ^ (UInt64(a) &* 0x9E3779B97F4A7C15) ^ (UInt64(b) &* 0xC2B2AE3D27D4EB4F) ^ (UInt64(c) &* 0x165667B19E3779F9)
        z = z &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }

    /// 三和音の転回形のうち、前の和音にいちばん近いもの(音域 52〜76 の中)。前が無ければ真ん中(64)に近いもの
    static func voicing(_ chord: [Int], previous: [Int]?) -> [Int] {
        var bestCost = Int.max
        var best = chord
        for inv in 0..<3 {
            let v = (Array(chord[inv...]) + chord[..<inv].map { $0 + 12 }).sorted()
            for oct in [-24, -12, 0, 12] {
                let w = v.map { $0 + oct }
                if w[0] < 52 || w[2] > 76 { continue }
                var cost = abs(w[1] - 64)
                if let p = previous { cost = abs(w[0] - p[0]) + abs(w[1] - p[1]) + abs(w[2] - p[2]) }
                if cost < bestCost {
                    bestCost = cost
                    best = w
                }
            }
        }
        return best
    }

    /// 動画の素材から BGM の seed を決める(撮影日時と長さだけから。場面を外して書き出し直しても同じ曲のまま)
    public static func seed(for clips: [ClipAnalysis]) -> UInt64 {
        var h: UInt64 = 0xCBF29CE484222325                              // FNV-1a
        func mix(_ x: Double) {
            let v = x.isFinite ? UInt64(bitPattern: Int64(max(-9e15, min(9e15, (x * 1000).rounded())))) : 0
            for k in 0..<8 {
                h ^= (v >> (UInt64(k) * 8)) & 0xFF
                h = h &* 0x100000001B3
            }
        }
        for c in clips.sorted(by: { ($0.created, $0.duration) < ($1.created, $1.duration) }) {
            mix(c.created)
            mix(c.duration)
        }
        return h == 0 ? 1 : h
    }

    /// 前奏(太鼓なし)の小節の数。短い動画(30 秒未満)は 1 小節で、すぐ拍が始まる
    static func introBars(end: Double) -> Int { end < 30 ? 1 : 2 }

    /// 終わりの一打の時刻: 動画の終わり(end)の 1 秒以上前で、いちばん遅い 1 拍目か 3 拍目。
    /// 曲が短すぎて前奏の次の小節より前になるなら nil(そのときは終わりのフェードアウトだけ)
    static func finalHit(end: Double, bpm: Double, introBars: Int) -> Double? {
        let beat = 60.0 / bpm, half = 2 * beat
        let d = floor((end - 1.0) / half) * half
        return d >= Double(introBars + 1) * 4 * beat ? d : nil
    }

    /// seconds 秒以上の BGM を作る。end は動画の終わり(秒。終わりの一打をここに合わせる)。省くと seconds。
    /// 戻り値の標本のピークは 0.8
    public static func generate(seconds: Double, mood moodName: String = "bright", seed: UInt64 = 1, end: Double? = nil,
                                sampleRate sr: Int = sampleRate) -> Track {
        render(seconds: seconds, mood: moodName, seed: seed, end: end, sr: sr, parts: .all)
    }

    static func render(seconds secondsIn: Double, mood moodIn: String, seed: UInt64, end: Double?, sr: Int, parts: Parts) -> Track {
        let name = moods[moodIn] != nil ? moodIn : "bright"
        let m = moods[name]!
        let bright = name == "bright"
        let progA = progressionsA[name]!
        var rng = RNG(seed: seed)
        let progB = progressionsB[name]![rng.below(2)]
        let arpA = rng.below(4)
        var arpB = rng.below(4)
        var arpA2 = rng.below(4)
        if arpB == arpA { arpB = (arpA + 1) % 4 }
        if arpA2 == arpA { arpA2 = (arpA + 2) % 4 }
        let bassA = rng.below(3)
        var bassB = rng.below(3)
        if bassB == bassA { bassB = (bassA + 1) % 3 }
        let bassP = bassPatterns[name]!

        let beat = 60.0 / m.bpm, bar = 4 * beat, eighth = beat / 2
        let fsr = Double(sr)
        let seconds = max(secondsIn, 0.1)
        let endT = end.map { min($0, seconds) } ?? seconds
        let nIntro = introBars(end: endT)
        let bars = Int(ceil(seconds / bar)) + 1
        let n = Int((Double(bars) * bar + 2) * fsr)
        var left = [Float](repeating: 0, count: n), right = [Float](repeating: 0, count: n)

        func add(_ sig: [Float], _ t: Double, _ gain: Double, _ pan: Double, _ part: Parts) {
            guard parts.contains(part) else { return }
            let i = Int(t * fsr)
            let j = min(n, i + sig.count)
            guard i >= 0, j > i else { return }
            let gl = Float(gain * (1 - pan)), gr = Float(gain * (1 + pan))
            sig.withUnsafeBufferPointer { s in
                for k in i..<j {
                    left[k] += s[k - i] * gl
                    right[k] += s[k - i] * gr
                }
            }
        }
        func times(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 * $1 } }

        // 太鼓の音。雑音は 4 通り作り、打つたびに選ぶ(同じ音の繰り返しにしない)
        let kickN = Int(0.25 * fsr)
        let kenv = env(kickN, 0.001, 0.08, 0.03, sr: sr), cenv = env(kickN, 0.0005, 1.0, 0.03, sr: sr)
        var kick = [Float](repeating: 0, count: kickN)
        var ph = 0.0
        for i in 0..<kickN {
            let x = Double(i)
            let f = 55.0 + (150.0 - 55.0) * exp(-x / (0.03 * fsr))
            if i > 0 { ph += 2 * Double.pi * f / fsr }
            // 低い「ドン」に、短い「コツ」(1.8 kHz)を足す: スマホのスピーカーでも拍が聞こえる
            let click = sin(2 * Double.pi * 1800 * x / fsr) * exp(-x / (0.004 * fsr))
            kick[i] = Float(sin(ph)) * kenv[i] + Float(0.18 * click) * cenv[i]
        }
        let snareN = Int(0.2 * fsr), hatN = Int(0.06 * fsr), crashN = Int(1.6 * fsr)
        let senv = env(snareN, 0.0008, 0.055, 0.03, sr: sr)
        var snares: [[Float]] = []
        for _ in 0..<4 {
            let nz = onePoleHighPass(onePoleLowPass(rng.noise(snareN), 7000, sr: sr), 900, sr: sr)
            var s = [Float](repeating: 0, count: snareN)
            for i in 0..<snareN {
                let x = Double(i)
                let body = sin(2 * Double.pi * 190 * x / fsr) * exp(-x / (0.035 * fsr))
                s[i] = Float(0.55 * body + nz[i] * 0.9) * senv[i]
            }
            snares.append(s)
        }
        let henv = env(hatN, 0.0005, 0.014, 0.01, sr: sr)
        var hats: [[Float]] = []
        for _ in 0..<4 {
            let nz = onePoleLowPass(onePoleHighPass(rng.noise(hatN), 6000, sr: sr), 11000, sr: sr)
            var h = [Float](repeating: 0, count: hatN)
            for i in 0..<hatN { h[i] = Float(nz[i] * 2.2) * henv[i] }
            hats.append(h)
        }
        let crashEnv = env(crashN, 0.002, 0.45, 0.3, sr: sr)
        let crashNz = onePoleLowPass(onePoleHighPass(rng.noise(crashN), 4000, sr: sr), 10000, sr: sr)
        var crash = [Float](repeating: 0, count: crashN)
        for i in 0..<crashN { crash[i] = Float(crashNz[i] * 2.0) * crashEnv[i] }
        func vel(_ b: Int, _ k: Int, _ inst: Int) -> Double { 0.88 + 0.12 * hash01(seed, b, k, inst) }

        let half = 2 * beat
        let finalAt = finalHit(end: endT, bpm: m.bpm, introBars: nIntro)
        let stopD = finalAt ?? .infinity
        let padN = Int((bar + 0.3) * fsr)                             // 次の小節に 0.3 秒重ねて、なめらかに入れ替える
        let padEnv = env(padN, 0.12, 5.0, 0.3, sr: sr)
        let kickSlots: Set<Int> = bright ? [0, 2, 4, 6] : [0, 4]       // 8 分音符の位置
        var prevV: [Int]?

        func padChord(_ v: [Int], _ len: Int, _ e: [Float], _ t: Double, _ gain: Double) {
            for (cents, pan) in [(-4.0, -1.0), (4.0, 1.0)] {         // 左右で 4 セントずらす(広がり)
                var pad = [Float](repeating: 0, count: len)
                for x in v {
                    let tn = tone(padTable, midi(x) * pow(2.0, cents / 1200), len, sr: sr)
                    for i in 0..<len { pad[i] += tn[i] / 3 * e[i] }
                }
                add(pad, t, gain, pan * 0.45, .pad)
            }
        }

        for b in 0..<bars {
            let t0 = Double(b) * bar
            if t0 >= stopD { break }
            let intro = b < nIntro
            let rel = b - nIntro
            let sec = rel >= 0 ? rel / 8 : 0
            let isB = rel >= 0 && sec % 2 == 1
            let isA2 = rel >= 0 && sec % 4 == 2
            let ci = ((rel % 4) + 4) % 4
            let (deg, major) = (isB ? progB : progA)[ci]
            let chordRoot = m.root + deg
            let v = voicing([chordRoot, chordRoot + (major ? 4 : 3), chordRoot + 7], previous: prevV)
            prevV = v
            let ext = v + v.map { $0 + 12 }
            let last = t0 + bar > stopD                                 // 終わりの一打がこの小節の途中
            let stopAt = last ? stopD : t0 + bar

            // パッド(和音)
            if last {
                let pn = Int((stopD - t0 + 0.15) * fsr)
                padChord(v, pn, env(pn, 0.12, 5.0, 0.15, sr: sr), t0, padGain)
            } else {
                padChord(v, padN, padEnv, t0, padGain)
            }
            // ベース: 次の音まで伸ばし、終わりは 12 ミリ秒で 0 に
            let bp = intro ? introBass : bassP[isB ? bassB : bassA]
            let slots = (0..<8).filter { bp[$0] >= 0 && t0 + Double($0) * eighth < stopAt }
            for (idx, k) in slots.enumerated() {
                let nxt = idx + 1 < slots.count ? slots[idx + 1] : 8
                let st = t0 + Double(k) * eighth
                let bn = Int((min(t0 + Double(nxt) * eighth, stopAt) - st) * fsr)
                let sig = times(tone(bassTable, midi(chordRoot - 24 + bp[k]), bn, sr: sr), env(bn, 0.004, 0.22, 0.012, sr: sr))
                add(sig, st, bassGain * (0.7 + 0.3 * m.drive) * vel(b, k, 1), 0, .bass)
            }
            // アルペジオ: 8 分音符 2 つ分鳴らす(重なってもすべて和音の音)
            let ap = arpPatterns[isB ? arpB : (isA2 ? arpA2 : arpA)]
            for k in 0..<8 {
                let st = t0 + Double(k) * eighth
                if ap[k] < 0 || st >= stopAt { continue }
                let an = Int(min(2 * eighth, stopAt + 0.05 - st) * fsr)
                let sig = times(tone(arpTable, midi(ext[ap[k]] + 12), an, sr: sr), env(an, 0.003, 0.3, 0.03, sr: sr))
                add(sig, st, arpGain * vel(b, k, 2), k % 2 == 1 ? 0.35 : -0.35, .arp)
            }
            if intro { continue }
            // 太鼓: 8 小節ごとの頭にシンバル、8 小節目と終わりの一打の前にフィル
            if rel % 8 == 0 { add(crash, t0, crashGain * m.drive, -0.2, .crash) }
            let beforeFinal = finalAt != nil && t0 + bar + half > stopD && t0 + bar <= stopD + 1e-9
            let fill = rel % 8 == 7 || beforeFinal || last
            for k in 0..<8 {
                let st = t0 + Double(k) * eighth
                if st >= stopAt - 1e-9 { break }
                if kickSlots.contains(k) || (isB && !bright && k == 5) {
                    add(kick, st, kickGain * m.drive * vel(b, k, 3), 0, .kick)
                }
                var sn = k == 2 || k == 6
                if fill && bright && k >= 5 { sn = true }
                if fill && !bright && (k == 5 || k == 7) { sn = true }
                if sn {
                    let g = (k == 2 || k == 6) ? snareGain : snareGain * (0.55 + 0.08 * Double(k - 5))
                    add(snares[Int(hash01(seed, b, k, 4) * 4)], st, g * m.drive * vel(b, k, 4), 0, .snare)
                }
                if k % 2 == 1 || (isB && bright) {
                    let g = k % 2 == 1 ? hatGain : 0.06
                    add(hats[Int(hash01(seed, b, k, 5) * 4)], st, g * m.drive * vel(b, k, 5), 0.3, .hat)
                }
            }
        }
        // 終わりの一打: 主和音(I)を鳴らして、動画の終わりまで響かせる
        if let d = finalAt {
            let v = voicing([m.root, m.root + 4, m.root + 7], previous: prevV)
            let ext = v + v.map { $0 + 12 }
            let fn = Int((endT + 0.6 - d) * fsr)
            padChord(v, fn, env(fn, 0.02, 2.2, 0.4, sr: sr), d, 0.085)
            add(times(tone(bassTable, midi(m.root - 24), fn, sr: sr), env(fn, 0.004, 0.9, 0.4, sr: sr)), d,
                1.1 * bassGain * (0.7 + 0.3 * m.drive), 0, .bass)
            for q in 0..<4 {                                            // 下から順に 0.07 秒ずつずらして鳴らす
                let an = Int((endT + 0.6 - d - Double(q) * 0.07) * fsr)
                add(times(tone(arpTable, midi(ext[q] + 12), an, sr: sr), env(an, 0.003, 1.1, 0.4, sr: sr)),
                    d + Double(q) * 0.07, 0.06, -0.3 + 0.2 * Double(q), .arp)
            }
            add(kick, d, 0.8 * kickGain * m.drive, 0, .kick)
            add(crash, d, crashGain * m.drive, -0.2, .crash)
        }
        // 直流を除き(20 Hz の高域通過)、ピークの近くだけを軽く丸めて、ピークを 0.8 にそろえる
        let dcA = 1 - 2 * Double.pi * 20 / fsr
        var peak = 1e-9
        var dl = [Double](repeating: 0, count: n), dr = [Double](repeating: 0, count: n)
        var xl = 0.0, xr = 0.0, yl = 0.0, yr = 0.0
        for i in 0..<n {
            yl = Double(left[i]) - xl + dcA * yl
            xl = Double(left[i])
            yr = Double(right[i]) - xr + dcA * yr
            xr = Double(right[i])
            dl[i] = yl
            dr[i] = yr
            peak = max(peak, abs(yl), abs(yr))
        }
        let ts = tanh(saturation)
        var inter = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            inter[2 * i] = Float(0.8 * tanh(dl[i] / peak * saturation) / ts)
            inter[2 * i + 1] = Float(0.8 * tanh(dr[i] / peak * saturation) / ts)
        }
        return Track(samples: inter, sampleRate: sr, beats: (0..<(bars * 4)).map { Double($0) * beat }, bpm: m.bpm)
    }
}
