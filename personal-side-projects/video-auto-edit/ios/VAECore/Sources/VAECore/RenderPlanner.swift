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
    // Python 版(render.py の CROP_MAX_UPSCALE)も Q-35 で 2.7 にそろえた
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

    /// 区間の (平均, 始まりの明るさ, 終わりの明るさ)。
    /// shown: フレームごとに、書き出しで見える範囲の明るさを返す関数(Q-36。nil は元の画面全体の明るさ)。
    /// start・end(Q-36): 始まり・終わりの明るさを、カットの時刻に最も近いフレームで測る(segmentFrames の最初のフレームは
    /// 区間の始まりより最大 0.5 秒前で、書き出しには映らないことがある)。Python の `render.segment_edges` と同じ
    public static func segmentEdges(_ frames: ArraySlice<FrameStats>, shown: ((FrameStats) -> Double)? = nil,
                                    start: Double? = nil, end: Double? = nil) -> (Double, Double, Double) {
        let b = frames.isEmpty ? [0.0] : frames.map { shown?($0) ?? $0.bright }
        let ts = frames.map { $0.t }
        func nearest(_ t: Double) -> Int {                       // 同じ近さなら前のフレーム(Python の min と同じ)
            var best = 0
            for k in ts.indices where abs(ts[k] - t) < abs(ts[best] - t) { best = k }
            return best
        }
        let i0 = (!ts.isEmpty && start != nil) ? nearest(start!) : 0
        let i1 = (!ts.isEmpty && end != nil) ? nearest(end!) : b.count - 1
        return (b.reduce(0, +) / Double(b.count), b[i0], b[i1])
    }

    // Q-36(2026-12-24): カットの明るさの段差は、元の画面全体ではなく、書き出しで実際に見える範囲の明るさで測る。
    // SNS で切り抜いた窓は元の画面の 3 割ほどの幅で、窓の外の明るさは見えない。切り抜けずに帯になる区間は、縮めた全体(帯)と、
    // 中央を拡大してぼかし −0.08 暗くした余白のうち、帯に隠れない上下(または左右)とを合わせた明るさになる
    /// ぼかした余白の明るさの下げ(VAECompositor の CIColorControls brightness −0.08。Python の eq=brightness=-0.08)
    public static let bandBgDarken = 0.08 * 255.0

    /// ます目の明るさ grid(縦横 n 等分、上の行から・各行は左から)の、四角 (x0, y0)〜(x1, y1)(0〜1)の
    /// 明るさ × 面積の合計と面積(ます目と重なる面積で重み付け。ます目の中は一様とみなす)
    static func gridSum(_ grid: [Double], _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> (Double, Double) {
        let n = Int(Double(grid.count).squareRoot().rounded())
        var tot = 0.0, area = 0.0
        for r in 0..<n {
            let oy = min(y1, Double(r + 1) / Double(n)) - max(y0, Double(r) / Double(n))
            if oy <= 0 { continue }
            for c in 0..<n {
                let ox = min(x1, Double(c + 1) / Double(n)) - max(x0, Double(c) / Double(n))
                if ox > 0 {
                    tot += ox * oy * grid[r * n + c]
                    area += ox * oy
                }
            }
        }
        return (tot, area)
    }

    /// 1 コマの、書き出し(w×h)で見える範囲の明るさ(0〜255、露出補正の前)。ます目の明るさが無ければ画面全体の明るさ。
    /// cropX: 切り抜いて全面にするときの位置(cropCenter の値)。nil は全体を縮めて置き、余白をぼかす。Python の `render.shown_brightness` と同じ
    public static func shownBrightness(_ f: FrameStats, sourceWidth sw: Int, sourceHeight sh: Int,
                                       canvasWidth w: Int, canvasHeight h: Int, cropX: Double?) -> Double {
        let full = f.bright
        let grid = f.brightGrid
        let n = Int(Double(grid.count).squareRoot().rounded())
        guard !grid.isEmpty, n * n == grid.count, sw > 0, sh > 0, w > 0, h > 0 else { return full }
        let swd = Double(sw), shd = Double(sh), wd = Double(w), hd = Double(h)
        if let cx = cropX {                                            // 縦いっぱいに拡大して、横の窓だけを見せる
            let win = (shd * wd / hd) / swd
            if win >= 1.0 { return full }
            let left = cx * (1.0 - win)
            let (t, a) = gridSum(grid, left, 0, left + win, 1)
            return a > 0 ? t / a : full
        }
        let fit = min(wd / swd, hd / shd), fill = max(wd / swd, hd / shd)
        let fw = swd * fit / wd, fh = shd * fit / hd                    // 縮めた全体(帯)の幅・高さ(画面に対する割合)
        let fa = fw * fh
        if fa >= 0.999 { return full }
        let wx = wd / (swd * fill), wy = hd / (shd * fill)              // 余白: 全面に拡大して中央を切り抜いた範囲(元の画面に対する割合)
        let bx0 = (1 - wx) / 2, by0 = (1 - wy) / 2
        let (t, a) = gridSum(grid, bx0, by0, bx0 + wx, by0 + wy)
        let hx0 = bx0 + wx * (1 - fw) / 2, hy0 = by0 + wy * (1 - fh) / 2   // 余白のうち、帯に隠れる中央
        let (th, ah) = gridSum(grid, hx0, hy0, hx0 + wx * fw, hy0 + wy * fh)
        let bg = a - ah > 1e-9 ? (t - th) / (a - ah) : full
        return fa * full + (1.0 - fa) * max(0.0, bg - bandBgDarken)
    }

    /// 区間の (平均, 始まり, 終わり) の、書き出しで見える範囲の明るさ(matchGammas に渡す)。start・end は区間の元の時刻
    public static func shownEdges(_ frames: ArraySlice<FrameStats>, sourceWidth sw: Int, sourceHeight sh: Int,
                                  canvasWidth w: Int, canvasHeight h: Int, cropX: Double?,
                                  start: Double? = nil, end: Double? = nil) -> (Double, Double, Double) {
        segmentEdges(frames, shown: { shownBrightness($0, sourceWidth: sw, sourceHeight: sh, canvasWidth: w, canvasHeight: h, cropX: cropX) },
                     start: start, end: end)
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

    /// 顔を探すコマの数(Python の render.CROP_SAMPLES)
    public static let cropSamples = 5

    /// 切り抜きの中心を決める顔(Python の render.crop_center は区間から等間隔に 5 コマを取り出して顔を探す)。
    /// 端末では、その時刻(区間の始まり + 長さ × (k + 0.5) / 5)に最も近い解析のフレームの顔の位置を使う(同じ近さなら前のフレーム)
    public static func cropFaces(_ clip: ClipAnalysis, _ s: PlanSegment, n: Int = cropSamples) -> [FaceBox] {
        let fr = clip.frames
        guard !fr.isEmpty, n > 0 else { return [] }
        var out: [FaceBox] = []
        for k in 0..<n {
            let t = s.start + s.dur * (Double(k) + 0.5) / Double(n)
            var best = 0
            for j in fr.indices where abs(fr[j].t - t) < abs(fr[best].t - t) { best = j }
            out += fr[best].faceBoxes
        }
        return out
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
        /// ディゾルブのために区間の後ろに足す秒数(元の動画が足りなければ、書き出しで最後のコマを伸ばす)
        public var tails: [Double]
        public var pre: [Double]
        public var post: [Double]
        public var total: Double
        /// 色の仕上げ(スタイルの値。再編集の依頼の「明るく」「鮮やかに」はこれに足す)
        public var grade: ColorGrade = .standard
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
        let crops: [Double?] = segs.indices.map { i -> Double? in
            guard st.fill == .crop, let c = by[segs[i].clip] else { return nil }
            let faces = cropFaces(c, segs[i])                                   // Q-38: Python と同じ 5 コマ(前は区間のすべてのフレーム)
            return cropCenter(sourceWidth: c.width, sourceHeight: c.height, canvasWidth: w, canvasHeight: h, faces: faces)
        }
        // Q-36: カットの明るさの段差は、書き出しで見える範囲(切り抜いた窓・帯と余白)の明るさで、カットの時刻に近いフレームで測る
        let match = matchGammas(segs.indices.map { i -> (Double, Double, Double) in
            guard let c = by[segs[i].clip] else { return segmentEdges(fr[i]) }
            return shownEdges(fr[i], sourceWidth: c.width, sourceHeight: c.height, canvasWidth: w, canvasHeight: h,
                              cropX: crops[i], start: segs[i].start, end: segs[i].end)
        }, expo)
        let xf = dissolveAfter(segs, rule: st.dissolve, d: xd)
        // ディゾルブは前の区間の続きを次の区間の頭に重ねる。元の動画に続きが足りなくても、ディゾルブはやめない:
        // 書き出し(App の VideoRenderer)が足りない分だけ最後のコマを伸ばして重ねる(Python の tpad=stop_mode=clone と同じ。
        // Q-38 の突き合わせで、前の「続きが足りなければ切り替え」は cinema = ゆったりを中心に 28 か所で Python と違った)
        let tails = xf.map { $0 ? xd : 0.0 }
        var starts: [Double] = []
        var t = 0.0
        for i in segs.indices {
            var s = segs[i]
            s.exposureGamma = r3(expo[i] * match[i])
            s.matchGamma = match[i]
            s.kenBurns = wantsKenBurns(fr[i], dur: s.dur)
            s.dissolveOut = xf[i]
            s.cropX = crops[i]
            segs[i] = s
            starts.append(t)
            t += s.dur
        }
        plan.segments = segs
        let (pre, post) = ambientOverlaps(segs, xf, by)
        var spec = Spec(width: w, height: h, xfade: xd, segments: segs, starts: starts, tails: tails, pre: pre, post: post, total: t)
        spec.grade = st.grade
        return spec
    }
}
