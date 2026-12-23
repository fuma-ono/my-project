import Foundation

/// 書き出しの判断(Python の vae/highlight/render.py の、FFmpeg に依存しない部分の移植)。
/// 露出の補正・カットの明るさの段差・ディゾルブ・ゆっくり寄る(Ken Burns)・切り抜きの中心・画面の向き
public enum RenderPlanner {
    // Q-05 暗い場面の露出補正
    public static let expoDark = 80.0
    public static let expoTarget = 105.0
    public static let expoMaxGamma = 1.8
    // Q-11 カットでの明るさの段差を和らげる
    public static let matchThr = 35.0
    public static let matchShare = 0.3
    public static let matchMax = 20.0
    public static let matchRange = (40.0, 225.0)
    // Q-21 章の境目のディゾルブ
    public static let xfadeSec = 0.5
    // Q-20 止まった画はゆっくり寄る
    public static let kbMotion = 1.0
    public static let kbStillShare = 0.4
    public static let kbMinSec = 1.5
    public static let kbZoom = 0.06
    // Q-23 縦の書き出しに横の素材を切り抜いて全面にする。
    // アプリでは 2.7(2026-12-23、画面のレビュー): 720p の横の動画(縦 1920 にすると 2.67 倍)も縦いっぱいにする。
    // Python 版(render.py の CROP_MAX_UPSCALE)は 2.0 のまま
    public static let cropMaxUpscale = 2.7
    // Q-24 環境音どうしのカットで音を重ねる
    public static let ambientOverlapSec = 0.25
    /// 最初のフェードイン・最後のフェードアウト(秒)
    public static let fadeIn = 0.6, fadeOut = 1.2

    /// 書き出しの向き: 採用した区間の長さで多い向き(スタイルが縦を指定したら縦)。短辺 short
    public static func canvas(clips: [ClipAnalysis], segments: [PlanSegment], short: Int = 1080,
                              orientation: EditStyle.Orientation = .auto) -> (width: Int, height: Int) {
        let long = (short * 16 / 9) / 2 * 2
        if orientation == .portrait { return (short, long) }
        let by = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        var port = 0.0, all = 0.0
        for s in segments {
            all += s.dur
            if let c = by[s.clip], c.height > c.width { port += s.dur }
        }
        return port >= all - port ? (short, long) : (long, short)
    }

    public static func segmentFrames(_ clip: ClipAnalysis, _ s: PlanSegment) -> ArraySlice<FrameStats> {
        let n = clip.frames.count
        guard n > 0 else { return [] }
        let ia = min(max(0, Int(s.start * analysisFPS)), n - 1)
        let ib = min(n, max(ia + 1, Int(ceil(s.end * analysisFPS))))
        return clip.frames[ia..<ib]
    }

    /// 区間の明るさから露出補正のガンマ(FFmpeg の eq=gamma と同じ意味: 出力 = 入力^(1/gamma))。補正しないときは 1
    public static func exposureGamma(_ frames: ArraySlice<FrameStats>) -> Double {
        guard !frames.isEmpty else { return 1.0 }
        let m = frames.map { $0.bright }.reduce(0, +) / Double(frames.count)
        if m >= expoDark || m < 8.0 { return 1.0 }                 // 十分に明るい / 真っ黒
        let g = log(m / 255.0) / log(expoTarget / 255.0)
        return r3(min(expoMaxGamma, max(1.0, g)))
    }

    static func lifted(_ m: Double, _ g: Double) -> Double { 255.0 * pow(max(m, 1e-3) / 255.0, 1.0 / g) }

    /// 区間の (平均, 始まりの明るさ, 終わりの明るさ)
    public static func segmentEdges(_ frames: ArraySlice<FrameStats>) -> (Double, Double, Double) {
        let b = frames.isEmpty ? [0.0] : frames.map { $0.bright }
        return (b.reduce(0, +) / Double(b.count), b.first!, b.last!)
    }

    /// カットの前後の明るさの差が大きいとき、両側をガンマで少しずつ寄せる。戻り値: 露出補正に掛け合わせるガンマ
    public static func matchGammas(_ edges: [(Double, Double, Double)], _ gammas: [Double]) -> [Double] {
        let n = edges.count
        let lift = (0..<n).map { i in [edges[i].0, edges[i].1, edges[i].2].map { lifted($0, gammas[i]) } }
        var shift = [Double](repeating: 0, count: n)
        if n > 1 {
            for i in 0..<(n - 1) {
                let d = lift[i + 1][1] - lift[i][2]
                if abs(d) > matchThr {
                    shift[i] += matchShare * d
                    shift[i + 1] -= matchShare * d
                }
            }
        }
        return (0..<n).map { i in
            let m = lift[i][0]
            let sh = min(matchMax, max(-matchMax, shift[i]))
            if abs(sh) < 1.0 || !(matchRange.0 <= m && m <= matchRange.1) { return 1.0 }
            return r3(log(m / 255.0) / log((m + sh) / 255.0))
        }
    }

    /// 区間 i の後にディゾルブを入れるか
    public static func dissolveAfter(_ segs: [PlanSegment], rule: EditStyle.Dissolve, d: Double) -> [Bool] {
        guard !segs.isEmpty else { return [] }
        var out: [Bool] = []
        for (a, b) in zip(segs, segs.dropFirst()) {
            let edge: Bool
            switch rule {
            case .chapter: edge = a.chapter != b.chapter
            case .clip: edge = a.clip != b.clip
            case .none: edge = false
            }
            out.append(edge && d > 0 && min(a.dur, b.dur) >= 2 * d)
        }
        return out + [false]
    }

    /// 止まった画(写真・三脚の映像)は、ゆっくり寄って画に動きを付ける(Q-08・Q-13・Q-20)
    public static func wantsKenBurns(_ frames: ArraySlice<FrameStats>, dur: Double) -> Bool {
        if dur < kbMinSec || frames.isEmpty { return false }
        return Double(frames.filter { $0.motion < kbMotion }.count) / Double(frames.count) >= kbStillShare
    }

    /// 切り抜いて全面にするときの横の位置(0 = 左端、1 = 右端)。切り抜かないときは nil。
    /// 人の顔が写っていれば顔(面積で重み付け)を中心にする。顔が切り抜きの幅に収まらなければ切り抜かない
    public static func cropCenter(sourceWidth sw: Int, sourceHeight sh: Int, canvasWidth w: Int, canvasHeight h: Int,
                                  faces: [FaceBox]) -> Double? {
        if Double(sw * h) <= Double(sh * w) * 1.05 { return nil }      // 素材の方が縦長か同じ向き: 切り抜く必要がない
        if Double(h) / Double(sh) > cropMaxUpscale { return nil }       // 縦いっぱいにすると拡大しすぎる
        let win = (Double(sh) * Double(w) / Double(h)) / Double(sw)    // 切り抜く幅(元の幅に対する割合)
        guard !faces.isEmpty else { return 0.5 }
        let lo = faces.map { $0.x0 }.min()!, hi = faces.map { $0.x1 }.max()!
        if hi - lo > win { return nil }                                // 人が左右に離れていて、切り抜くと誰かが切れる
        let tot = faces.reduce(0) { $0 + $1.area }
        let cx = tot > 0 ? faces.reduce(0) { $0 + ($1.x0 + $1.x1) / 2 * $1.area } / tot : (lo + hi) / 2
        var left = min(max(cx - win / 2, hi - win), lo)
        left = min(max(left, 0.0), 1.0 - win)
        return win < 1.0 ? (left / (1.0 - win) * 10000).rounded() / 10000 : 0.5
    }

    /// 環境音どうしのカットで、前後に少し重ねる秒数(J/L カット、Q-24)
    public static func ambientOverlaps(_ segs: [PlanSegment], _ xf: [Bool], _ by: [Int: ClipAnalysis],
                                       d: Double = ambientOverlapSec) -> (pre: [Double], post: [Double]) {
        var pre = [Double](repeating: 0, count: segs.count), post = pre
        guard segs.count > 1 else { return (pre, post) }
        for k in 0..<(segs.count - 1) {
            let a = segs[k], b = segs[k + 1]
            if a.speech || b.speech || xf[k] { continue }
            guard let ca = by[a.clip], let cb = by[b.clip], ca.hasAudio, cb.hasAudio else { continue }
            if a.start + a.dur + d <= ca.duration && b.start - d >= 0 {
                post[k] = d
                pre[k + 1] = d
            }
        }
        return (pre, post)
    }

    /// 書き出しの設計図: 画面の大きさと、区間ごとの判断・時刻
    public struct Spec: Sendable {
        public var width: Int
        public var height: Int
        public var xfade: Double
        public var segments: [PlanSegment]
        /// 完成動画の中で区間が始まる時刻
        public var starts: [Double]
        /// ディゾルブのために区間の後ろに足す秒数(元の動画が足りる分だけ)
        public var tails: [Double]
        public var pre: [Double]
        public var post: [Double]
        public var total: Double
    }

    /// EditPlan に書き出しの判断を書き足し、書き出しの設計図を作る
    public static func makeSpec(plan: inout EditPlan, clips: [ClipAnalysis], short: Int = 1080) -> Spec {
        let st = EditStyle.named(plan.style)
        let xd = st.xfade > 0 ? st.xfade : xfadeSec
        let by = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        var segs = plan.segments
        let (w, h) = canvas(clips: clips, segments: segs, short: short, orientation: st.orientation)
        let fr = segs.map { s in by[s.clip].map { segmentFrames($0, s) } ?? [] }
        let expo = fr.map(exposureGamma)
        let match = matchGammas(fr.map(segmentEdges), expo)
        var xf = dissolveAfter(segs, rule: st.dissolve, d: xd)
        var tails = [Double](repeating: 0, count: segs.count)
        for i in segs.indices where xf[i] {
            // ディゾルブは前の区間の続きを次の区間の頭に重ねる。元の動画に続きが足りなければ、ディゾルブしない
            if let c = by[segs[i].clip], segs[i].start + segs[i].dur + xd <= c.duration + 1e-3 {
                tails[i] = xd
            } else {
                xf[i] = false
            }
        }
        var starts: [Double] = []
        var t = 0.0
        for i in segs.indices {
            var s = segs[i]
            s.exposureGamma = r3(expo[i] * match[i])
            s.matchGamma = match[i]
            s.kenBurns = wantsKenBurns(fr[i], dur: s.dur)
            s.dissolveOut = xf[i]
            if st.fill == .crop, let c = by[s.clip] {
                let faces = fr[i].flatMap { $0.faceBoxes }
                s.cropX = cropCenter(sourceWidth: c.width, sourceHeight: c.height, canvasWidth: w, canvasHeight: h, faces: faces)
            } else {
                s.cropX = nil
            }
            segs[i] = s
            starts.append(t)
            t += s.dur
        }
        plan.segments = segs
        let (pre, post) = ambientOverlaps(segs, xf, by)
        return Spec(width: w, height: h, xfade: xd, segments: segs, starts: starts, tails: tails, pre: pre, post: post, total: t)
    }
}
