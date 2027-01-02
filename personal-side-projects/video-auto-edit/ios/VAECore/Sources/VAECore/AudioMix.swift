import Foundation

/// 完成動画の音を作る(Python の render の音の部分の移植): 元の音(会話ははっきり、それ以外は雰囲気として小さく)+ BGM
/// → 全体を -16 LUFS にそろえる → ピークを -3 dBFS に抑える。標本はすべて 48 kHz ステレオ(L, R が交互)
public enum AudioMix {
    public static let targetLUFS = -16.0
    public static let maxGainDB = 12.0
    public static let peakCeilDB = -3.0
    public static let musicRMSDB = -22.0
    public static let speechDB = -20.0
    public static let ambientDB = -34.0
    public static let duckDB = -12.0

    /// 1 区間の元の音。samples は元の動画の [start - pre, start + dur + tail + post] の範囲
    public struct SegmentAudio: Sendable {
        public var samples: [Float]
        /// 完成動画の中で区間が始まる時刻(秒)
        public var timelineStart: Double
        public var pre: Double
        public var dur: Double
        public var tail: Double
        public var post: Double
        public var speech: Bool
        /// 前の区間からディゾルブでつながる
        public var dissolveIn: Bool

        public init(samples: [Float], timelineStart: Double, pre: Double = 0, dur: Double, tail: Double = 0, post: Double = 0,
                    speech: Bool = false, dissolveIn: Bool = false) {
            self.samples = samples
            self.timelineStart = timelineStart
            self.pre = pre
            self.dur = dur
            self.tail = tail
            self.post = post
            self.speech = speech
            self.dissolveIn = dissolveIn
        }
    }

    public struct Info: Codable, Sendable {
        public var lufsBefore: Double?
        public var gainDB: Double
        public var lufsAfter: Double?
        public var peakDB: Double
    }

    /// 端の 20 ミリ秒を滑らかにする(プツッという音を防ぐ)
    static func ramp(_ n: Int, sr: Int, a: Double = 0.02) -> [Float] {
        var g = [Float](repeating: 1, count: n)
        let k = min(n / 2, Int(a * Double(sr)))
        if k > 0 {
            for i in 0..<k {
                let v = Float(i) / Float(max(1, k - 1))
                g[i] = v
                g[n - 1 - i] = v
            }
        }
        return g
    }

    /// 長さ n の 0→1(または 1→0)の直線を env の先頭(末尾)に min で重ねる
    static func minRampHead(_ env: inout [Float], _ n: Int) {
        let n = min(n, env.count)
        guard n > 0 else { return }
        for i in 0..<n { env[i] = min(env[i], Float(i) / Float(max(1, n - 1))) }
    }

    static func minRampTail(_ env: inout [Float], _ n: Int) {
        let n = min(n, env.count)
        guard n > 0 else { return }
        let off = env.count - n
        for i in 0..<n { env[off + i] = min(env[off + i], 1 - Float(i) / Float(max(1, n - 1))) }
    }

    /// 音量を全体で gainDB だけ変える
    public static func applyGain(_ x: [Float], _ gainDB: Double) -> [Float] {
        let g = Float(pow(10.0, gainDB / 20.0))
        return x.map { $0 * g }
    }

    /// 音全体を目標の統合ラウドネスにそろえる(増減は ±12 dB まで)
    public static func normalize(_ mix: [Float], sampleRate: Int = 48000, target: Double = targetLUFS,
                                 maxGain: Double = maxGainDB) -> (samples: [Float], before: Double?, gainDB: Double) {
        guard let l = Loudness.integrated(mix, sampleRate: sampleRate), l.isFinite, l > -69 else { return (mix, nil, 0) }
        let g = min(maxGain, max(-maxGain, target - l))
        return (applyGain(mix, g), (l * 10).rounded() / 10, (g * 10).rounded() / 10)
    }

    /// 元の音と BGM を混ぜて、完成動画の音を作る。ambientLevel は会話の無い区間の元の音の大きさ
    /// (BGM があるときは雰囲気として小さく = ambientDB。音楽なし(元の音だけ)のときは会話と同じ speechDB にする)
    public static func mix(segments: [SegmentAudio], music: [Float]?, total: Double, xfade: Double,
                           sampleRate sr: Int = 48000, ambientLevel: Double = ambientDB) -> (samples: [Float], info: Info) {
        let n = Int((total * Double(sr)).rounded())
        var orig = [Float](repeating: 0, count: n * 2)
        var duck = [Float](repeating: 1, count: n)
        let duckGain = Float(pow(10.0, duckDB / 20.0))
        for s in segments {
            let i0 = Int(((s.timelineStart - s.pre) * Double(sr)).rounded())
            let j0 = Int((s.pre * Double(sr)).rounded())
            let nd = Int((s.dur * Double(sr)).rounded())
            let frames = s.samples.count / 2
            let body = s.samples[min(2 * j0, s.samples.count)..<min(2 * (j0 + nd), s.samples.count)]
            let level = Loudness.rmsDB(body)
            let len = max(0, min(frames, n - i0))
            guard len > 0, i0 >= 0 || i0 + len > 0 else { continue }
            let target = s.speech ? speechDB : ambientLevel               // 会話ははっきり、環境音は小さく残す
            let g: Float = level > -70 ? Float(min(pow(10.0, (target - level) / 20.0), 10.0)) : 0
            var env = ramp(len, sr: sr)
            let kk = min(len, Int(xfade * Double(sr)))
            if s.tail > 0 && kk > 0 { minRampTail(&env, kk) }             // 章の境目では、映像と同じ長さで重ねて入れ替える
            if s.dissolveIn && kk > 0 { minRampHead(&env, kk) }
            if j0 > 0 { minRampHead(&env, 2 * j0) }                       // 環境音どうしのカット(J/L カット)
            let q = Int((s.post * Double(sr)).rounded())
            if q > 0 { minRampTail(&env, 2 * q) }
            for k in 0..<len {
                let o = i0 + k
                guard o >= 0 && o < n else { continue }
                let w = g * env[k]
                orig[2 * o] += s.samples[2 * k] * w
                orig[2 * o + 1] += s.samples[2 * k + 1] * w
            }
            if s.speech {
                for k in 0..<min(len, nd) where i0 + k >= 0 && i0 + k < n { duck[i0 + k] = duckGain }   // 会話の間は BGM を下げる
            }
        }
        // 下げ・戻しを滑らかに(0.3 秒の移動平均)
        let kw = Int(0.3 * Double(sr))
        if kw > 1 && duck.contains(where: { $0 < 1 }) {
            var cum = [Double](repeating: 0, count: n + 1)
            for i in 0..<n { cum[i + 1] = cum[i] + Double(duck[i]) }
            for i in 0..<n {
                let a = max(0, i - kw / 2), b = min(n, i - kw / 2 + kw)
                duck[i] = Float((cum[b] - cum[a] + Double(kw - (b - a))) / Double(kw))   // 端の外は 1 とみなす
            }
        }
        var out = orig
        if let music, !music.isEmpty {
            var m = [Float](repeating: 0, count: n * 2)
            let cnt = min(music.count, n * 2)
            for i in 0..<cnt { m[i] = music[i] }
            let mg = Float(pow(10.0, (musicRMSDB - Loudness.rmsDB(m[0..<cnt])) / 20.0))   // BGM の基準の大きさ
            let fo = Int(min(2.0, total / 4) * Double(sr))
            for i in 0..<n {
                var gi = mg * duck[i]
                if fo > 0 && i >= n - fo { gi *= Float(n - 1 - i) / Float(max(1, fo - 1)) }   // 終わりはフェードアウト
                out[2 * i] += m[2 * i] * gi
                out[2 * i + 1] += m[2 * i + 1] * gi
            }
        }
        let norm = normalize(out, sampleRate: sr)
        let limited = Loudness.limitPeaks(norm.samples, sampleRate: sr, ceilDB: peakCeilDB)
        let after = Loudness.integrated(limited, sampleRate: sr).map { ($0 * 10).rounded() / 10 }
        return (limited, Info(lufsBefore: norm.before, gainDB: norm.gainDB, lufsAfter: after,
                              peakDB: (Loudness.peakDB(limited) * 10).rounded() / 10))
    }
}
