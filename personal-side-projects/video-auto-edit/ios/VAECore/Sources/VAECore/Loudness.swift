import Foundation

/// 音の大きさの測定と調整(ITU-R BS.1770 の統合ラウドネス、先読みのピークリミッター)。
/// Python では FFmpeg の ebur128 で測っていた。端末では FFmpeg を使わないので、同じ規格を素直に実装する
public enum Loudness {
    struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    /// K 特性のフィルター(libebur128 と同じ式。任意の標本化周波数で使える)
    static func kWeighting(sampleRate fs: Double) -> (Biquad, Biquad) {
        let g = 3.999843853973347
        var f0 = 1681.974450955533, q = 0.7071752369554196
        var k = tan(Double.pi * f0 / fs)
        let vh = pow(10.0, g / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1.0 + k / q + k * k
        let shelf = Biquad(b0: (vh + vb * k / q + k * k) / a0, b1: 2.0 * (k * k - vh) / a0, b2: (vh - vb * k / q + k * k) / a0,
                           a1: 2.0 * (k * k - 1.0) / a0, a2: (1.0 - k / q + k * k) / a0)
        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / fs)
        a0 = 1.0 + k / q + k * k
        let hp = Biquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: 2.0 * (k * k - 1.0) / a0, a2: (1.0 - k / q + k * k) / a0)
        return (shelf, hp)
    }

    /// 統合ラウドネス(LUFS)。左右が交互に並んだステレオ(channels = 2)か、モノラル。無音(-70 以下)は nil
    public static func integrated(_ samples: [Float], channels: Int = 2, sampleRate: Int = 48000) -> Double? {
        let frames = samples.count / max(1, channels)
        guard frames > 0 else { return nil }
        // 100 ミリ秒ごとの、K 特性をかけた 2 乗の和(チャンネルの和)。400 ミリ秒の区切りはこれを 4 つ足して作る(75% 重ねる)
        let step = Int(0.1 * Double(sampleRate))
        let block = 4 * step
        let nSteps = frames / step
        var steps = [Double](repeating: 0, count: nSteps)
        var total = 0.0
        for ch in 0..<channels {
            var (f1, f2) = kWeighting(sampleRate: Double(sampleRate))
            var acc = 0.0
            samples.withUnsafeBufferPointer { p in
                for i in 0..<frames {
                    let y = f2.process(f1.process(Double(p[i * channels + ch])))
                    acc += y * y
                    if (i + 1) % step == 0 {
                        steps[(i + 1) / step - 1] += acc
                        total += acc
                        acc = 0
                    }
                }
            }
            total += acc
        }
        var z: [Double] = []
        if frames < block {
            z.append(total / Double(frames))
        } else {
            for s in 0...(steps.count - 4) { z.append((steps[s] + steps[s + 1] + steps[s + 2] + steps[s + 3]) / Double(block)) }
        }
        func lufs(_ v: Double) -> Double { -0.691 + 10 * log10(max(v, 1e-12)) }
        let aboveAbs = z.filter { lufs($0) > -70 }
        guard !aboveAbs.isEmpty else { return nil }
        let rel = lufs(aboveAbs.reduce(0, +) / Double(aboveAbs.count)) - 10
        let gated = aboveAbs.filter { lufs($0) > rel }
        guard !gated.isEmpty else { return nil }
        return lufs(gated.reduce(0, +) / Double(gated.count))
    }

    /// 標本のピーク(dBFS)
    public static func peakDB(_ samples: [Float]) -> Double {
        var p: Float = 0
        for v in samples { p = max(p, abs(v)) }
        return 20 * log10(max(Double(p), 1e-9))
    }

    /// RMS(dBFS)。すべての標本の 2 乗平均
    public static func rmsDB<C: Collection>(_ x: C) -> Double where C.Element == Float {
        guard !x.isEmpty else { return -120 }
        var s = 0.0
        for v in x { s += Double(v) * Double(v) }
        return 20 * log10(max(sqrt(s / Double(x.count)), 1e-6))
    }

    public static let blockSec = 0.002
    public static let lookaheadSec = 0.006
    public static let releaseSec = 0.15

    /// 先読みのピークリミッター(Python の render.limit_peaks)。ステレオ(交互)。ピークの手前から下げ、ゆっくり戻す
    public static func limitPeaks(_ mix: [Float], sampleRate sr: Int = 48000, ceilDB: Double = -3.0) -> [Float] {
        let ceil = Float(pow(10.0, ceilDB / 20.0))
        let n = mix.count / 2
        guard n > 0 else { return mix }
        let blk = max(1, Int(blockSec * Double(sr)))
        let nb = (n + blk - 1) / blk
        var pk = [Float](repeating: 0, count: nb)
        for i in 0..<n {
            let v = max(abs(mix[2 * i]), abs(mix[2 * i + 1]))
            if v > pk[i / blk] { pk[i / blk] = v }
        }
        guard (pk.max() ?? 0) > ceil else { return mix }
        let need = pk.map { min(1.0, ceil / max($0, 1e-9)) }
        let la = max(1, Int((lookaheadSec / blockSec).rounded()))
        let padded = need + [Float](repeating: 1, count: la)
        var g = [Float](repeating: 1, count: nb)
        for i in 0..<nb {
            var m: Float = 1
            for j in 0...la { m = min(m, padded[i + j]) }               // 先読み: この先 la ブロックの最小
            g[i] = m
        }
        var g2 = g
        for i in 1..<max(1, nb) { g2[i] = min(g[i], g[i - 1]) }          // 前のブロックからも下げ始める
        let rel = Float(1 - exp(-blockSec / releaseSec))
        var out = [Float](repeating: 1, count: nb)
        var cur: Float = 1
        for i in 0..<nb {
            cur = g2[i] < cur ? g2[i] : cur + (min(1, g2[i]) - cur) * rel
            out[i] = cur
        }
        var res = mix
        for i in 0..<n {
            // ブロックの中心の間を線形補間し、ピークのブロックの下げは緩めない
            let b = i / blk
            let pos = (Double(i) - Double(blk) / 2) / Double(blk)
            var interp: Float
            if pos <= 0 { interp = out[0] } else if Int(pos) >= nb - 1 { interp = out[nb - 1] } else {
                let j = Int(pos)
                let f = Float(pos - Double(j))
                interp = out[j] + (out[j + 1] - out[j]) * f
            }
            let gs = min(interp, out[b])
            res[2 * i] *= gs
            res[2 * i + 1] *= gs
        }
        return res
    }
}
