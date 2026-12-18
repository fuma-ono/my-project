import Foundation
@testable import VAECore

/// テスト用の合成の解析結果(動画ファイルを使わない)
enum TestClips {
    /// 決まった乱数で、長さ 1 の向きを作る
    static func unitVector(seed: Int, dim: Int = 32) -> [Double] {
        var s = UInt64(truncatingIfNeeded: seed &* 7919 &+ 17)
        var v: [Double] = []
        for _ in 0..<dim {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            v.append(Double(Int64(bitPattern: s >> 1) % 2000) / 1000.0 - 1.0)
        }
        let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
        return v.map { $0 / n }
    }

    /// seconds 秒の動画の解析結果。sceneSec 秒ごとに見た目の違う場面になる
    static func clip(idx: Int, seconds: Double, bright: Double = 120, sharp: Double = 400, motion: Double = 5,
                     faces: Int = 0, sceneSec: Double = 4, sceneSeed: Int? = nil, created: Double = 1_700_000_000,
                     width: Int = 1920, height: Int = 1080, cat: String = "scenery", hasAudio: Bool = true) -> ClipAnalysis {
        let n = Int(seconds * analysisFPS)
        var frames: [FrameStats] = []
        var emb: [[Double]] = []
        for i in 0..<n {
            let t = Double(i) / analysisFPS
            let scene = Int(t / sceneSec)
            let base = unitVector(seed: (sceneSeed ?? idx * 100) + scene)
            let jitter = unitVector(seed: 10_000 + idx * 1000 + i)
            let e = zip(base, jitter).map { $0 + 0.05 * $1 }
            let norm = sqrt(e.reduce(0) { $0 + $1 * $1 })
            emb.append(e.map { $0 / norm })
            // 場面の中ほどが少しよく撮れている
            let wave = 1.0 + 0.2 * sin(Double(i) / 3.0)
            let fb = faces > 0 ? [FaceBox(x0: 0.4, x1: 0.5, area: 0.02)] : []
            frames.append(FrameStats(t: t, sharp: sharp * wave, bright: bright, motion: i == 0 ? 0 : motion, faces: faces,
                                     faceArea: faces > 0 ? 0.02 : 0, faceBoxes: fb, loud: -30, cat: [cat: 0.8, "indoor": 0.2]))
        }
        let shots = ShotDetector.shots(emb: emb, stats: frames)
        return ClipAnalysis(idx: idx, name: "clip\(idx).mov", duration: seconds, width: width, height: height, hasAudio: hasAudio,
                            created: created, frames: frames, emb: emb, shots: shots,
                            cuts: ShotDetector.hardCuts(emb: emb, duration: seconds))
    }
}
