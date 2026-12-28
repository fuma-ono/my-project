import Foundation

/// 区間の候補(Python の candidates の dict)。採用・不採用の理由(reason)と一緒に、参照で受け渡す
final class Candidate {
    let clip: Int
    let name: String
    var start: Double
    var end: Double
    var score: Double
    let cat: String
    let catJa: String
    var faces: Int
    var speech: Bool
    let created: Double
    let emb: [Double]
    let unusable: Double
    let sharp: Double
    let motion: Double
    var dur: Double?
    var beats: Int?
    var chapter = 0
    var reason: String?

    init(clip: Int, name: String, start: Double, end: Double, score: Double, cat: String, faces: Int, speech: Bool,
         created: Double, emb: [Double], unusable: Double, sharp: Double, motion: Double) {
        self.clip = clip
        self.name = name
        self.start = start
        self.end = end
        self.score = score
        self.cat = cat
        self.catJa = SceneCategory.ja(cat)
        self.faces = faces
        self.speech = speech
        self.created = created
        self.emb = emb
        self.unusable = unusable
        self.sharp = sharp
        self.motion = motion
    }

    var length: Double { end - start }

    func segment() -> PlanSegment {
        PlanSegment(clip: clip, name: name, start: start, end: end, score: r3(score), cat: cat, catJa: catJa, faces: faces,
                    speech: speech, created: created, unusable: r3(unusable), sharp: r2(sharp), motion: r2(motion),
                    dur: dur ?? r3(end - start), beats: beats, chapter: chapter, reason: reason ?? "")
    }
}

/// 構成の決定(Python の vae/highlight/planner.py の移植)。
/// 区間の評価 → 重複の整理 → 選択 → 順番と章 → 長さ → 拍への合わせ込み。
/// 文の区切り(`ClipAnalysis.tsegments`。端末では音声認識の語から `SpeechIntervals.sentences`)で、文の途中で切らない(Q-04、Q-38 で移植)
public enum Planner {
    static let fps = analysisFPS
    public static let minCutSec = 2.0
    public static let cutMargin = 0.12
    public static let minSecPerCut = 3.0
    public static let minOutputSec = 8.0
    public static let fillNear = 0.85
    public static let fillOver = 1.15
    public static let fillMinScore = 0.0
    public static let stillMotion = 0.5
    public static let stillEdgeSec = 1.0
    public static let shrinkOver = 1.1
    public static let weakRep = 0.3
    public static let weakRepSec = 3.0
    public static let roomGain = 0.1
    public static let stillMaxSec = 2.0
    public static let speechMergeGap = 1.0
    public static let edgeSnap = 1.5
    public static let leadIn = 0.5, tailSec = 0.4
    public static let lenBonus = 0.15
    // Q-04: 文の途中でカットしない(Python の SENT_MIN・SENT_MARGIN・SENT_PAD・SENT_MAX_LEN)
    public static let sentMin = 0.5
    public static let sentMargin = 0.2
    public static let sentPad = 0.15
    public static let sentMaxLen = 12.0
    /// ほぼ同じ場面とみなす見た目の近さ。CLIP では 0.93。signature 用の初期値(実機の素材で未校正)
    public static let dupSim = 0.95
    /// Vision の画像の特徴量(VNGenerateImageFeaturePrint)を使うときの「ほぼ同じ場面」の近さ(cos)。
    /// 特徴量の距離 0.55 ほど(cos = 1 − d²/2)。実機の素材で未校正
    public static let featureDupSim = 0.85

    /// すべての動画に Vision の特徴量があれば、場面の近さにそれを使う(無い動画があれば、全体で色の特徴にそろえる)
    public static func usesFeatures(_ clips: [ClipAnalysis]) -> Bool {
        !clips.isEmpty && clips.allSatisfy { !$0.features.isEmpty && $0.features.count == $0.frames.count }
    }
    /// 撮影時刻がこれ以上離れたら章を分ける(秒)
    public static let chapterGap = 1200.0

    // MARK: - 小さな部品

    static func frameRange(_ c: ClipAnalysis, _ s: Double, _ e: Double) -> Range<Int> {
        let n = c.frames.count
        let ia = min(max(0, Int(s * fps)), max(0, n - 1))
        let ib = min(n, max(ia + 1, Int(e * fps)))
        return ia..<ib
    }

    /// 長さ n の移動平均が最大になる位置(同じ値なら先の位置)と、その平均
    static func bestWindow(_ sc: [Double], _ n: Int) -> (index: Int, mean: Double) {
        guard n >= 1, sc.count >= n else { return (0, sc.isEmpty ? 0 : sc.reduce(0, +) / Double(sc.count)) }
        var sum = sc[0..<n].reduce(0, +)
        var best = sum, bi = 0
        if sc.count > n {
            for i in 1...(sc.count - n) {
                sum += sc[i + n - 1] - sc[i - 1]
                if sum > best + 1e-12 {
                    best = sum
                    bi = i
                }
            }
        }
        return (bi, best / Double(n))
    }

    /// 区間を長さ nd に縮める。区間の中で最も評価の高い部分を残す
    static func trimToBest(_ c: Candidate, _ nd: Double, _ byIdx: [Int: ClipAnalysis]) {
        guard let cl = byIdx[c.clip] else { return }
        let fr = cl.frames
        let ia = min(max(0, Int(c.start * fps)), fr.count)
        let ib = min(max(ia, Int(c.end * fps)), fr.count)
        let n = max(1, Int((nd * fps).rounded(.toNearestOrEven)))          // Python の round(偶数への丸め)
        let sc = fr[ia..<ib].map { $0.score }
        let i = sc.count >= n ? bestWindow(sc, n).index : 0
        c.start = r3(c.start + Double(i) / fps)
        c.end = r3(min(c.end, c.start + nd))
    }

    /// 区間が元動画の切り替わりをまたぐとき、いちばん長い側だけにする
    static func trimToShot(_ start: Double, _ end: Double, _ cuts: [Double], margin: Double = cutMargin) -> (Double, Double) {
        let inside = cuts.filter { start + 0.2 < $0 && $0 < end - 0.2 }
        var s = start, e = end
        if !inside.isEmpty {
            let pts = [start] + inside + [end]
            var best = 0
            for i in 0..<(pts.count - 1) where pts[i + 1] - pts[i] > pts[best + 1] - pts[best] { best = i }
            s = pts[best] + (best > 0 ? margin : 0)
            e = pts[best + 1] - (best + 1 < pts.count - 1 ? margin : 0)
        }
        for t in cuts {                                        // 端のすぐそばの切り替わりも、またがない
            if s - 1e-9 <= t && t <= s + 0.2 + 1e-9 { s = t + margin }
            if e - 0.2 - 1e-9 <= t && t <= e + 1e-9 { e = t - margin }
        }
        return (r3(s), r3(e))
    }

    /// 時刻 t を含む、切り替わりに挟まれた範囲
    static func shotBounds(_ t: Double, _ cuts: [Double], _ duration: Double, margin: Double = cutMargin) -> (Double, Double) {
        let lo = ([0.0] + cuts.map { $0 + margin }.filter { $0 <= t }).max()!
        let hi = ([duration] + cuts.map { $0 - margin }.filter { $0 > t }).min()!
        return (lo, hi)
    }

    /// 区間の始まりと終わりを、場面の自然な切れ目に寄せる
    static func naturalEdges(_ start: Double, _ end: Double, _ cuts: [Double], _ duration: Double, speech: Bool) -> (Double, Double) {
        let (lo, hi) = shotBounds((start + end) / 2, cuts, duration)
        var s = start, e = end
        if s - lo <= edgeSnap { s = lo }
        if hi - e <= edgeSnap { e = hi }
        if speech {
            s = max(lo, s - leadIn)
            e = min(hi, e + tailSec)
        }
        return (r3(s), r3(e))
    }

    /// 場面(shots)を、元動画の切り替わり(cuts)でも区切る
    static func shotPieces(_ c: ClipAnalysis) -> [(Int, Int)] {
        let cutF = Set(c.cuts.map { Int(($0 * fps).rounded(.toNearestOrEven)) }).sorted()   // Python の round(4.25 秒 → 8)
        var out: [(Int, Int)] = []
        for sh in c.shots {
            let pts = [sh.start] + cutF.filter { sh.start < $0 && $0 < sh.end } + [sh.end]
            for (x, y) in zip(pts, pts.dropFirst()) where y > x { out.append((x, y)) }
        }
        return out
    }

    static func overlapsSpeech(_ c: ClipAnalysis, _ s: Double, _ e: Double) -> Bool {
        c.speech.contains { $0.count == 2 && $0[0] < e && $0[1] > s }
    }

    // MARK: - 文(Q-04)

    /// 文字起こしの文の区切り [(始まり, 終わり)](Python の planner.sentences)。0.5 秒未満の文は使わない
    static func sentences(_ c: ClipAnalysis) -> [(Double, Double)] {
        c.tsegments.compactMap { $0.count == 2 && $0[1] - $0[0] >= sentMin ? ($0[0], $0[1]) : nil }
    }

    static func overlapsSentence(_ c: ClipAnalysis, _ s: Double, _ e: Double) -> Bool {
        sentences(c).contains { $0.0 < e && $0.1 > s }
    }

    /// 話を含むか: 発話(VAD・音声認識)か、文が掛かる(Python の candidates の speech)
    static func hasTalk(_ c: ClipAnalysis, _ s: Double, _ e: Double) -> Bool {
        overlapsSpeech(c, s, e) || overlapsSentence(c, s, e)
    }

    /// 区間の始まり・終わりのうち、文の途中に落ちている数(Python の planner.cuts_sentence)
    static func cutsSentence(_ start: Double, _ end: Double, _ c: ClipAnalysis) -> Int {
        var n = 0
        for (a, b) in sentences(c) where a < end && b > start {
            for edge in [start, end] where a + sentMargin < edge && edge < b - sentMargin { n += 1 }
        }
        return n
    }

    /// 区間の端が文の途中に落ちていたら、文の端に寄せる(Python の planner.sentence_edges)。外へ広げて文を丸ごと含めるのを優先し、
    /// 場面の範囲(lo〜hi)や長さの上限で広げられないときは、内側へ縮めてその文を外す(縮めると minLen に満たないときはそのまま)
    static func sentenceEdges(_ start: Double, _ end: Double, _ c: ClipAnalysis, lo: Double = 0, hi: Double? = nil,
                              minLen: Double = minCutSec, maxLen: Double = sentMaxLen) -> (Double, Double) {
        let hi = hi ?? c.duration
        let sents = sentences(c)
        var s = start, e = end
        for _ in 0..<4 {                                       // 広げた先が別の文に掛かることがあるので、落ち着くまで繰り返す
            var changed = false
            for (a, b) in sents {
                if a + sentMargin < s && s < b - sentMargin {   // 始まりが文の途中
                    let ns = max(lo, a - sentPad)
                    if ns <= a + sentMargin && e - ns <= max(maxLen, e - s) {
                        s = ns
                        changed = true
                    } else if e - (b + sentPad) >= minLen - 1e-6 {
                        s = min(hi, b + sentPad)
                        changed = true
                    }
                }
                if a + sentMargin < e && e < b - sentMargin {   // 終わりが文の途中
                    let ne = min(hi, b + sentPad)
                    if ne >= b - sentMargin && ne - s <= max(maxLen, e - s) {
                        e = ne
                        changed = true
                    } else if (a - sentPad) - s >= minLen - 1e-6 {
                        e = max(lo, a - sentPad)
                        changed = true
                    }
                }
            }
            if !changed { break }
        }
        return (r3(s), r3(e))
    }

    /// 話を含む区間 s0〜e0 を、場面 lo〜hi の内側で、拍の倍数の長さにする。話(発話・文)は切らない。できなければ nil
    /// (Python の planner.fit_speech_to_beats)
    static func fitSpeechToBeats(_ s0: Double, _ e0: Double, lo: Double, hi: Double, _ cl: ClipAnalysis, beat: Double) -> (Double, Double)? {
        let talk = cl.speech.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil } + sentences(cl)
        let over = talk.filter { $0.0 < e0 && $0.1 > s0 }
        let tLo = (over.map { $0.0 } + [e0]).min()!
        let tHi = (over.map { $0.1 } + [s0]).max()!
        let n = Int((min(hi, e0) - max(lo, s0)) / beat + 1e-6)
        if n < 2 { return nil }
        let L = Double(n) * beat
        let aMin = max(lo, tHi - L), aMax = min(tLo, hi - L)
        if aMin > aMax + 1e-6 { return nil }
        let a = min(max(e0 - L, aMin), aMax)                   // 終わりの位置をなるべく保つ
        return (r3(a), r3(a + L))
    }

    static func fmt1(_ x: Double) -> String { String(format: "%.1f", x) }

    // MARK: - 候補

    /// ショットごとに、最も良い連続区間を候補にする(Python の candidates)
    static func candidates(_ clips: [ClipAnalysis], minLen: Double = 2.0, maxLen: Double = 5.0, speechMax: Double = 9.0) -> [Candidate] {
        let useFeatures = usesFeatures(clips)
        var out: [Candidate] = []
        let nMin = max(1, Int(minLen * fps))
        let nMax = max(nMin, Int(maxLen * fps))
        for c in clips {
            let fr = c.frames
            guard !fr.isEmpty else { continue }
            var todo = shotPieces(c)
            while !todo.isEmpty {
                let (a, b0) = todo.removeFirst()
                let b = min(b0, fr.count)
                guard b > a else { continue }
                let sc = fr[a..<b].map { $0.score }
                var best = -1e9, bestI = 0, bestN = min(sc.count, nMax)
                for n in min(nMin, sc.count)...min(nMax, sc.count) {
                    let (i, m) = bestWindow(sc, n)
                    let val = m + lenBonus * Double(n) / fps             // 少し長い区間を好む(落ち着いて見られる)
                    if val > best {
                        best = val
                        bestI = i
                        bestN = n
                    }
                }
                // 長い場面は、残りの部分からも候補を作る(Q-09)
                for (x, y) in [(a, a + bestI), (a + bestI + bestN, b)] where y - x >= nMax { todo.append((x, y)) }
                var s = Double(a + bestI) / fps
                var e = min(c.duration, Double(a + bestI + bestN) / fps)
                for sp in c.speech where sp.count == 2 && sp[0] < e && sp[1] > s && (max(e, sp[1]) - min(s, sp[0])) <= speechMax {
                    s = min(s, sp[0])
                    e = max(e, sp[1])
                }
                (s, e) = trimToShot(s, e, c.cuts)
                (s, e) = naturalEdges(s, e, c.cuts, c.duration, speech: overlapsSpeech(c, s, e))
                let (slo, shi) = shotBounds((s + e) / 2, c.cuts, c.duration)
                (s, e) = sentenceEdges(s, e, c, lo: slo, hi: shi, minLen: minLen)   // 文の途中で始めない・終えない(Q-04)
                if e - s < minLen - 1e-3 {                                // 動画の終端に掛かって短くなった: 場面の内側で手前に伸ばす
                    let (lo, hi) = shotBounds((s + e) / 2, c.cuts, c.duration)
                    if hi - lo >= minLen - 1e-3 {
                        e = min(hi, max(e, s + minLen))
                        s = max(lo, e - minLen)
                    }
                }
                if e - s < min(minLen, c.duration) - 1e-3 { continue }
                var rng = frameRange(c, s, e)
                let hasSpeech = hasTalk(c, s, e)
                let meanMotion = fr[rng].map { $0.motion }.reduce(0, +) / Double(rng.count)
                if e - s > stillMaxSec + 1e-6 && meanMotion < stillMotion && !hasSpeech {
                    // 話の無い、止まった画は短く(Q-08)
                    let mid = (s + e) / 2
                    s = r3(mid - stillMaxSec / 2)
                    e = r3(mid + stillMaxSec / 2)
                    rng = frameRange(c, s, e)
                } else if !hasSpeech {
                    // 動いている映像の端で、画が止まっている部分は使わない(Q-13)
                    let mo = fr[rng].map { $0.motion }
                    let head = mo.firstIndex { $0 >= stillMotion } ?? mo.count
                    let tail = mo.lastIndex { $0 >= stillMotion }.map { mo.count - 1 - $0 } ?? mo.count
                    if head < mo.count && Double(max(head, tail)) / fps > stillEdgeSec {
                        var ns = s + max(0, Double(head) / fps - stillEdgeSec)
                        var ne = e - max(0, Double(tail) / fps - stillEdgeSec)
                        if ne - ns < minLen {
                            ne = min(e, ns + minLen)
                            ns = max(s, ne - minLen)
                        }
                        s = r3(ns)
                        e = r3(ne)
                        rng = frameRange(c, s, e)
                    }
                }
                let look = useFeatures ? c.features : c.emb
                let emb = meanNormalized(look[rng.clamped(to: 0..<look.count)])
                var counts: [String: Int] = [:]
                var order: [String] = []
                for f in fr[rng] {
                    if counts[f.top] == nil { order.append(f.top) }
                    counts[f.top, default: 0] += 1
                }
                var top = order.first ?? SceneCategory.unknown
                for k in order where counts[k]! > counts[top]! { top = k }
                let seg = fr[rng]
                let n = Double(seg.count)
                out.append(Candidate(
                    clip: c.idx, name: c.name, start: r3(s), end: r3(e), score: seg.map { $0.score }.reduce(0, +) / n, cat: top,
                    faces: seg.map { $0.faces }.max() ?? 0, speech: hasTalk(c, s, e), created: c.created, emb: emb,
                    unusable: Double(seg.filter(Scoring.frameUnusable).count) / n,
                    sharp: seg.map { $0.sharp }.reduce(0, +) / n, motion: seg.map { $0.motion }.reduce(0, +) / n))
            }
        }
        return out
    }

    // MARK: - つなぐ・拍

    /// 同じ動画で、時間が重なる・ほぼ隣り合う区間は 1 つにつなぐ
    static func mergeAdjacent(_ chosen: [Candidate], gap: Double = 0.35) -> [Candidate] {
        var out: [Candidate] = []
        let sorted = chosen.enumerated().sorted { ($0.element.clip, $0.element.start, $0.offset) < ($1.element.clip, $1.element.start, $1.offset) }.map { $0.element }
        for c in sorted {
            if let p = out.last, p.clip == c.clip, c.start - p.end <= ((p.speech && c.speech) ? speechMergeGap : gap) {
                let (s, o) = c.score > p.score ? (c, p) : (p, c)
                let lo = min(p.start, c.start), hi = max(p.end, c.end)
                s.start = lo
                s.end = hi
                s.dur = r3(hi - lo)
                s.speech = p.speech || c.speech
                s.faces = max(p.faces, c.faces)
                s.reason = (s.reason ?? "") + "。隣り合う区間(\(fmt1(o.start))〜\(fmt1(o.end))秒)を1つにつないだ"
                o.reason = "統合: 同じ動画の隣り合う区間と1つにつないだ(→ \(fmt1(lo))〜\(fmt1(hi))秒)"
                out[out.count - 1] = s
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// 拍への合わせ込み: 話していない区間は拍の倍数(2 拍以上)の長さにして、カットを拍に乗せる。話は切らない
    static func snapToBeats(_ chosen: [Candidate], _ byIdx: [Int: ClipAnalysis], beat: Double?) {
        guard let beat, beat > 0 else {
            for c in chosen { c.dur = r3(c.end - c.start) }
            return
        }
        for c in chosen {
            let s0 = c.start, e0 = c.end
            let d = c.end - c.start
            let n: Int
            if c.speech {
                n = Int(ceil(d / beat))                                  // 話は切らず、次の拍まで伸ばす
            } else {
                n = max(Int(ceil(minCutSec / beat / 2)) * 2, Int((d / beat / 2).rounded(.toNearestOrEven)) * 2)   // 1 秒台の細切れにしない
            }
            c.beats = n
            var dur = Double(n) * beat
            guard let cl = byIdx[c.clip] else { continue }
            let (lo, hi) = shotBounds((c.start + c.end) / 2, cl.cuts, cl.duration)      // 元の切り替わりの内側に収める
            if dur > hi - lo {
                if !c.speech {
                    dur = max(beat * 2, Double(Int((hi - lo) / beat / 2) * 2) * beat)
                } else if let fit = fitSpeechToBeats(s0, e0, lo: lo, hi: hi, cl, beat: beat) {
                    // 話が場面の端まで続き、次の拍まで伸ばせない: 話の無い端を削って 1 拍短くする(拍からずれたままにしない。Q-09)
                    c.start = fit.0
                    dur = fit.1 - fit.0
                } else {
                    dur = hi - lo
                }
            }
            c.start = min(max(c.start, lo), max(lo, hi - dur))
            c.end = r3(min(hi, c.start + dur))
            c.start = r3(c.start)
            if cutsSentence(c.start, c.end, cl) > cutsSentence(s0, e0, cl) {
                // 拍に合わせたことで文の途中に掛かった: 拍の長さのまま端を寄せ直す。だめなら拍より文の区切りを優先して元の範囲に戻す
                let L = c.end - c.start
                let opts = [(s0, s0 + L), (e0 - L, e0), (s0, s0 + L + beat), (e0 - L - beat, e0)]
                let base = cutsSentence(s0, e0, cl)
                if let ok = opts.first(where: { o in lo - 1e-6 <= o.0 && o.1 <= hi + 1e-6 && o.0 <= s0 + 1e-6 && o.1 >= e0 - 1e-6
                                                   && cutsSentence(o.0, o.1, cl) <= base }) {
                    c.start = r3(ok.0)
                    c.end = r3(ok.1)
                } else {
                    c.start = s0
                    c.end = e0
                }
            }
            c.dur = r3(c.end - c.start)
        }
    }

    // MARK: - 構成

    /// EDL を作る。target(秒)を省くと素材から決める。beat(秒)を渡すと区間の長さを拍の倍数にそろえる
    public static func plan(_ inputClips: [ClipAnalysis], style: EditStyle = .vlog, target: Double? = nil, mood: String? = nil,
                            beat: Double? = nil, minScore: Double = -0.8, dupSim: Double = Planner.dupSim,
                            mmrLambda: Double = 0.75) -> EditPlan {
        let st = style
        let secPerCut = st.secPerCut ?? minSecPerCut
        let weakSec = st.weakSec ?? weakRepSec
        let fillMin = st.fillMin ?? fillMinScore
        var mood = mood ?? st.mood
        var clips = inputClips
        Scoring.frameScores(&clips, boost: st.boost, faceBoost: st.faceBoost)
        let byIdx = Dictionary(clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        let cands = candidates(clips, maxLen: st.candMax ?? 5.0)
        let simDup = usesFeatures(clips) && dupSim == Planner.dupSim ? Planner.featureDupSim : dupSim
        var warning: String?

        // 0) 映像として使えない動画を、動画ごと除外する(Q-03)
        var usable: [Int: Double] = [:]
        for c in clips { usable[c.idx] = Scoring.clipUsableShare(c) }
        var badClips = Set(usable.filter { $0.value < Scoring.clipUsableMin }.map { $0.key })
        if !badClips.isEmpty && badClips.count == clips.count {
            // すべて使えない: 最も見られる動画だけで作り、利用者に知らせる
            func key(_ c: ClipAnalysis) -> (Double, Double, Double) {
                let b = c.frames.isEmpty ? 255 : c.frames.map { abs($0.bright - 118.0) }.reduce(0, +) / Double(c.frames.count)
                let s = c.frames.isEmpty ? 0 : c.frames.map { $0.score }.reduce(0, +) / Double(c.frames.count)
                return (usable[c.idx] ?? 0, -b, s)
            }
            var keep = clips[0]
            for c in clips.dropFirst() where key(c) > key(keep) { keep = c }
            badClips.remove(keep.idx)
            warning = "映像がとても暗い・ぶれている動画だけでした。いちばん見られる動画で作りました"
        }
        var kept: [Candidate] = []
        for c in cands {
            if badClips.contains(c.clip) {
                c.reason = "除外: 映像として使えない動画(使える映像が \(Int(((usable[c.clip] ?? 0) * 100).rounded()))%)"
            } else if c.unusable > Scoring.segUnusableMax && warning == nil {
                c.reason = "除外: 区間の \(Int((c.unusable * 100).rounded()))% が真っ暗・白飛び・ぼけ・大きなブレ"
            } else {
                kept.append(c)
            }
        }
        if !cands.isEmpty && kept.isEmpty {
            var least = cands[0]
            for c in cands.dropFirst() where (c.unusable, -c.score) < (least.unusable, -least.score) { least = c }
            kept.append(least)
            least.reason = nil
            warning = warning ?? "使える映像がほとんどありませんでした。いちばん見られる場面で作りました"
        }

        // 1) 質の低い候補を外す。各動画の最良の候補は、はっきりした欠陥が無ければ残す
        var bestOf: [Int: Candidate] = [:]
        for c in kept where bestOf[c.clip] == nil || c.score > bestOf[c.clip]!.score { bestOf[c.clip] = c }
        var good: [Candidate] = []
        for c in kept {
            let defect = (c.motion > Scoring.shakeMotion && c.sharp < Scoring.shakeSharp) || c.sharp < Scoring.blurSharp
            if c.score < minScore && !(bestOf[c.clip] === c && !defect) {
                c.reason = "除外: 画質または見どころの評価が低い"
            } else {
                good.append(c)
            }
        }

        // 2) ほぼ同じ場面は評価の高い方だけ残す
        good = good.enumerated().sorted { ($0.element.score, -$0.offset) > ($1.element.score, -$1.offset) }.map { $0.element }
        var uniq: [Candidate] = []
        for c in good {
            let dup = uniq.first { dot($0.emb, c.emb) > simDup && !($0.speech && c.speech) }
            let over = uniq.first { u in
                u.clip == c.clip && min(u.end, c.end) - max(u.start, c.start) > 0.3 * min(u.length, c.length)
            }
            if let over, dup == nil {
                c.reason = "除外: \(over.name) の \(fmt1(over.start))〜\(fmt1(over.end))秒 と時間が重なる(評価の高い方を使用)"
                continue
            }
            if let dup {
                c.reason = "除外: \(dup.name) の \(fmt1(dup.start))秒 とほぼ同じ場面(評価の高い方を使用)"
            } else {
                uniq.append(c)
            }
        }

        // 2b) スタイルの区間の長さの上限(SNS はテンポよく 3 秒まで)。会話の区間は切らない
        if let mc = st.maxCut {
            for c in uniq where !c.speech && c.length > mc + 1e-3 {
                trimToBest(c, mc, byIdx)
                c.reason = "\(st.label)のテンポに合わせて \(fmt1(mc)) 秒に短縮"
            }
        }

        // 3) 長さの決定
        let material = uniq.reduce(0) { $0 + $1.length }
        let target = target ?? min(st.target.hi, max(st.target.lo, st.target.a + st.target.b * material))

        // 4) 選択: 使える動画のすべてから少なくとも 1 区間 → 残りを評価と多様性(MMR)で
        var chosen: [Candidate] = []
        var clipOrder: [Int] = []
        var byClip: [Int: [Candidate]] = [:]
        for c in uniq {
            if byClip[c.clip] == nil { clipOrder.append(c.clip) }
            byClip[c.clip, default: []].append(c)
        }
        func firstMax(_ xs: [Candidate], _ key: (Candidate) -> Double) -> Candidate? {
            var best: Candidate?
            for x in xs where best == nil || key(x) > key(best!) { best = x }
            return best
        }
        for k in clipOrder {
            guard let best = firstMax(byClip[k]!, { $0.score }) else { continue }
            chosen.append(best)
            best.reason = "採用: この動画で最も評価の高い場面(\(best.catJa))"
            if best.score < weakRep && !best.speech && best.length > weakSec + 1e-3 {
                trimToBest(best, weakSec, byIdx)
                best.reason! += "。見どころが少ないため \(fmt1(weakSec)) 秒に短縮"
            }
        }
        var total = chosen.reduce(0) { $0 + $1.length }
        var rest = uniq.filter { c in !chosen.contains { $0 === c } }
        while !rest.isEmpty && total < target {
            var pool = rest.filter { $0.score >= fillMin || total < minOutputSec }
            if total >= fillNear * target { pool = pool.filter { total + $0.length <= fillOver * target } }
            if pool.isEmpty { break }
            let picked = chosen
            func mmr(_ c: Candidate) -> Double {
                let sim = picked.isEmpty ? 0 : picked.map { dot(c.emb, $0.emb) }.max()!
                return mmrLambda * c.score - (1 - mmrLambda) * 3 * sim
            }
            guard let nxt = firstMax(pool, mmr) else { break }
            rest.removeAll { $0 === nxt }
            chosen.append(nxt)
            total += nxt.length
            nxt.reason = nxt.score >= fillMin ? "採用: 評価が高く、他と違う場面(\(nxt.catJa))" : "採用: 完成が短すぎるため、評価は低いが足した(\(nxt.catJa))"
        }

        // 4b) 評価の低い代表を最短まで縮めて場所を空け、良い場面を足す(Q-12)
        let maxSeg0 = max(byClip.count, Int(target / secPerCut))
        for x in rest.enumerated().sorted(by: { ($0.element.score, -$0.offset) > ($1.element.score, -$1.offset) }).map({ $0.element }) {
            if x.score < fillMin || chosen.count >= maxSeg0 { break }
            let xd = x.length
            var need = total + xd - (shrinkOver * target - 0.05)
            if need <= 0 || chosen.contains(where: { dot(x.emb, $0.emb) > simDup }) { continue }
            let cheap = chosen.filter { !$0.speech && $0.score < x.score - roomGain && $0.length > minCutSec + 1e-3 }
                .sorted { $0.score < $1.score }
            if cheap.reduce(0, { $0 + $1.length - minCutSec }) < need - 1e-6 { continue }
            for c in cheap {
                if need <= 1e-6 { break }
                let d = c.length
                let nd = max(minCutSec, d - need)
                trimToBest(c, nd, byIdx)
                need -= d - c.length
                total -= d - c.length
                c.reason = (c.reason ?? "") + "。より良い場面を入れるため \(fmt1(nd)) 秒に短縮"
            }
            rest.removeAll { $0 === x }
            chosen.append(x)
            total += xd
            x.reason = "採用: 評価の低い場面を短くして足した、より良い場面(\(x.catJa))"
        }
        chosen = mergeAdjacent(chosen)
        if let mc = st.maxCut {                                       // つないだ区間も、スタイルの長さの上限に収める
            for c in chosen where !c.speech && c.length > mc + 1e-3 { trimToBest(c, mc, byIdx) }
        }
        total = chosen.reduce(0) { $0 + $1.length }
        rest = rest.filter { c in !chosen.contains { $0 === c } }
        for c in rest where c.reason == nil {
            c.reason = c.score < fillMin ? "不採用: 評価が低く、長さを埋めるためだけには使わない" : "不採用: 長さの上限に収まらない(評価が下位)"
        }
        // 各動画の代表は残す
        var reps: [Int: Candidate] = [:]
        for k in clipOrder { if let b = firstMax(byClip[k]!, { $0.score }) { reps[k] = b } }
        func isRep(_ c: Candidate) -> Bool { reps[c.clip] === c }
        let maxSeg = max(reps.count, Int(target / secPerCut))
        while chosen.count > maxSeg {
            guard let worst = chosen.filter({ !isRep($0) }).min(by: { $0.score < $1.score }) else { break }
            chosen.removeAll { $0 === worst }
            total -= worst.length
            worst.reason = "不採用: 切れ目が多くなりすぎるため(評価が下位)"
        }
        while total > target * 1.25 && chosen.count > reps.count {
            guard let worst = chosen.filter({ !isRep($0) }).min(by: { $0.score < $1.score }) else { break }
            chosen.removeAll { $0 === worst }
            total -= worst.length
            worst.reason = "不採用: 全体の長さに収めるため(評価が下位)"
        }
        // まだ長いとき: まず見どころの少ない場面(会話なし)を最短まで縮める(Q-15)
        if total > target * shrinkOver {
            var excess = total - (shrinkOver * target - 0.05)
            for c in chosen.filter({ !$0.speech && $0.score < weakRep }).sorted(by: { $0.score < $1.score }) {
                let d = c.length
                if excess <= 1e-6 || d <= minCutSec + 1e-3 { continue }
                let nd = max(minCutSec, d - excess)
                trimToBest(c, nd, byIdx)
                excess -= d - c.length
                c.reason = (c.reason ?? "") + "。全体の長さに収めるため \(fmt1(nd)) 秒に短縮"
            }
            total = chosen.reduce(0) { $0 + $1.length }
        }
        // それでも長いとき: 会話の無い区間を中央に寄せてそろって短くする(最短 2 秒)
        if total > target * shrinkOver {
            let quiet = chosen.filter { !$0.speech }
            let fixed = chosen.filter { $0.speech }.reduce(0) { $0 + $1.length }
            let room = max(0, target - fixed)
            let qsum = quiet.reduce(0) { $0 + $1.length }
            if !quiet.isEmpty && qsum > room {
                let r = max(room / qsum, 0)
                for c in quiet {
                    let d = c.length
                    let nd = max(2.0, d * r)
                    if nd < d {
                        let mid = (c.start + c.end) / 2
                        c.start = r3(mid - nd / 2)
                        c.end = r3(mid + nd / 2)
                        c.reason = (c.reason ?? "") + "。全体の長さに合わせて短縮"
                    }
                }
            }
        }

        // 5) 順番: 撮影した順。締めは景色、冒頭は掴み
        chosen.sort { ($0.created, $0.clip, $0.start) < ($1.created, $1.clip, $1.start) }
        if !chosen.isEmpty {
            let tail = chosen.suffix(max(1, chosen.count / 4))
            if let endC = tail.reversed().first(where: { SceneCategory.ending.contains($0.cat) }), endC !== chosen.last {
                chosen.removeAll { $0 === endC }
                chosen.append(endC)
                endC.reason = (endC.reason ?? "") + "。締めの場面として最後に配置"
            }
            let head = Array(chosen.prefix(max(1, chosen.count / 4)))
            if let hook = firstMax(head, { $0.score }), hook !== chosen[0], !hook.speech {
                chosen.removeAll { $0 === hook }
                chosen.insert(hook, at: 0)
                hook.reason = (hook.reason ?? "") + "。冒頭の掴みとして最初に配置"
            }
        }
        // 6) 章: 撮影時刻が 20 分以上空いたら章を分ける
        var chapter = 0
        var prevT: Double?
        for c in chosen {
            if let p = prevT, abs(c.created - p) > chapterGap { chapter += 1 }
            c.chapter = chapter
            prevT = c.created
        }
        snapToBeats(chosen, byIdx, beat: beat)
        if mood == nil {
            let lively = Double(chosen.filter { $0.faces > 0 || $0.motion > 8 }.count) / Double(max(1, chosen.count))
            let sceneN = chosen.filter { $0.cat == "scenery" || $0.cat == "night" }.count
            mood = lively > 0.4 ? "bright" : (Double(sceneN) > Double(chosen.count) / 2 ? "emotional" : "calm")
        }
        let segs = chosen.map { $0.segment() }
        let rejected = cands.filter { c in !chosen.contains { $0 === c } }.map { $0.segment() }
        return EditPlan(targetSec: r2(target), materialGoodSec: r2(material), mood: mood ?? "bright", warning: warning,
                        style: st.id, clipsExcludedUnusable: badClips.sorted(), totalSec: r2(segs.reduce(0) { $0 + $1.dur }),
                        segments: segs, rejected: rejected, nCandidates: cands.count, beat: beat)
    }

    /// 2 回に分けて作る(Python の tools と同じ): 1 回目で長さと雰囲気を決め、その BGM の拍に合わせて 2 回目を作る
    public static func planWithMusic(_ clips: [ClipAnalysis], style: EditStyle = .vlog) -> EditPlan {
        let first = plan(clips, style: style)
        let bpm = MusicSynth.mood(first.mood).bpm
        return plan(clips, style: style, target: first.targetSec, mood: first.mood, beat: 60.0 / bpm)
    }
}
