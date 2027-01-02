import Foundation

/// 使えない映像の判定と、フレームの採点(Python の planner.frame_unusable / clip_usable_share / frame_scores)
public enum Scoring {
    // Q-03(Owner 承認): 映像として使えない動画は、撮った素材でも完成動画に入れない
    public static let dark = 35.0, blown = 230.0
    public static let blurSharp = 5.0
    public static let shakeMotion = 40.0
    public static let shakeSharp = 150.0
    public static let sharpMotionFactor = 0.2
    public static let clipUsableMin = 0.3
    public static let groundFree = 0.0, groundFull = 0.08, groundPen = 1.5
    public static let textFree = 0.06, textFull = 0.12, textPen = 1.5
    public static let segUnusableMax = 0.5

    /// 真っ暗・白飛び・ぼけ・大きなブレ・ぼやけた床や地面
    public static func frameUnusable(_ f: FrameStats) -> Bool {
        f.bright < dark || f.bright > blown || f.sharp < blurSharp
            || (f.motion > shakeMotion && f.sharp < shakeSharp)
            || (f.ground && f.sharp < shakeSharp)
    }

    public static func clipUsableShare(_ c: ClipAnalysis) -> Double {
        let bad = c.frames.filter(frameUnusable).count
        return 1.0 - Double(bad) / Double(max(1, c.frames.count))
    }

    static func zscores(_ x: [Double]) -> [Double] {
        guard x.count > 1 else { return [Double](repeating: 0, count: x.count) }
        let m = x.reduce(0, +) / Double(x.count)
        let sd = sqrt(x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(x.count))
        return x.map { ($0 - m) / (sd + 1e-6) }
    }

    /// すべての動画のフレームを同じ基準で採点する(全体で標準化)。結果は frames[].score / top に入る
    public static func frameScores(_ clips: inout [ClipAnalysis], boost: [String: Double] = [:], faceBoost: Double = 0) {
        let allf = clips.flatMap { $0.frames }
        let sharp = zscores(allf.map { log1p($0.sharp) })
        let appeal = zscores(allf.map { $0.appeal })
        var k = 0
        for ci in clips.indices {
            let louds = clips[ci].frames.map { $0.loud }.sorted()
            let medLoud = louds.isEmpty ? -60 : median(louds)
            for fi in clips[ci].frames.indices {
                var f = clips[ci].frames[fi]
                var q = 0.6 * sharp[k]
                if f.bright < 35 || f.bright > 230 { q -= 1.5 }               // 暗すぎ・白飛び
                if f.motion > 28 {
                    let pen = min(2.0, (f.motion - 28) / 10)                    // 手ぶれ・激しい振り回し
                    q -= pen * (f.sharp >= shakeSharp ? sharpMotionFactor : 1.0) // 鮮明な速い動きは見せ場(Q-06)
                }
                var interest = 0.9 * appeal[k]
                let top = SceneCategory.top(f.cat)
                interest += 0.6 * (SceneCategory.weight[top] ?? 0.6)
                for key in boost.keys.sorted() { interest += boost[key]! * (f.cat[key] ?? 0) }
                if f.faces > 0 { interest += 0.4 + min(0.6, f.faceArea * 12) + faceBoost }   // 人の表情は思い出の中心
                if f.loud - medLoud > 8 { interest += 0.3 }                                     // 歓声・笑い声などの音の山
                interest -= groundPen * min(1.0, max(0.0, (f.groundMargin - groundFree) / (groundFull - groundFree)))   // Q-17
                interest -= textPen * min(1.0, max(0.0, (f.textMargin - textFree) / (textFull - textFree)))             // Q-18
                f.score = q + interest
                f.top = top
                clips[ci].frames[fi] = f
                k += 1
            }
        }
    }

    static func median(_ sorted: [Double]) -> Double {
        let n = sorted.count
        if n == 0 { return 0 }
        return n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
    }
}

/// 場面の区切り(Python の analyze.shots_from_embeddings。埋め込みは見た目の特徴 signature)
public enum ShotDetector {
    /// 見た目の特徴の変化(1 - cos)がこれを超えたら場面の区切り。CLIP では 0.18。signature 用の初期値(実機の素材で未校正)
    public static let shotThreshold = 0.25
    /// これを超える急な変化は、元動画の切り替わり(ハードカット)とみなす
    public static let cutThreshold = 0.5
    public static let shotMotion = 45.0
    public static let shotBlurSharp = 150.0

    public static func shots(emb: [[Double]], stats: [FrameStats], threshold: Double = shotThreshold) -> [ShotRange] {
        guard !emb.isEmpty else { return [] }
        var cuts = [0]
        for i in 1..<emb.count {
            let d = 1.0 - dot(emb[i], emb[i - 1])
            if d > threshold || (stats[i].motion > shotMotion && stats[i].sharp < shotBlurSharp) {
                if i - cuts.last! >= 2 { cuts.append(i) }                   // 1 秒未満の細切れにしない
            }
        }
        cuts.append(emb.count)
        return zip(cuts, cuts.dropFirst()).compactMap { $1 > $0 ? ShotRange($0, $1) : nil }
    }

    /// 元動画の切り替わりの時刻(秒)。フレーム i-1 と i の間で急に変わったら、その間の時刻
    public static func hardCuts(emb: [[Double]], duration: Double, fps: Double = analysisFPS, threshold: Double = cutThreshold) -> [Double] {
        guard emb.count > 1 else { return [] }
        var out: [Double] = []
        for i in 1..<emb.count where 1.0 - dot(emb[i], emb[i - 1]) > threshold {
            let t = (Double(i) - 0.5) / fps
            if t > 0.2 && t < duration - 0.2 { out.append(r3(t)) }
        }
        return out
    }
}
