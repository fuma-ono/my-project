import Foundation

/// 完成動画の字幕を作る(Python の render の字幕の部分の移植)。採用した区間の会話だけを、区間ごとに作り、カットをまたがない
public enum SubtitlePlanner {
    /// 字幕にする文の、語の確信度の平均の下限(端末の音声認識の確信度。実機の素材で未校正)。間違った字幕より、字幕なしを選ぶ
    public static let minConf = 0.5
    /// 1 語でもこれを下回る文は出さない
    public static let minWordConf = 0.05
    /// これより短い文(相づち・断片)は出さない
    public static let minSec = 0.7

    public struct Stats: Sendable, Equatable {
        public var droppedLowConfidence = 0
        public var skipped: [String] = []
        public var tooFast = 0
        public init() {}
    }

    /// 語の終わりが区間の終わりをこれ以内だけ越えても、その語を字幕に入れる(Q-28。Python の SUB_END_TOL)。
    /// 文字起こしの最後の語の終わりは、動画の長さを少し越えることがある(「た。」が落ちて「思いまし」で切れていた)
    public static let endTolerance = 0.06

    /// 区間 [start, end] の中の語を、文ごとに分け、確信度の高い文だけを返す。
    /// 語の始まりが区間の中で、終わりが end + 0.06 秒以内。区間が動画の終わり(clipDuration − 0.06 秒以降)まで使うなら、
    /// 最後の語は越えていても入れる(Python の render.confident_words)
    public static func confidentGroups(_ words: [TranscriptWord], start: Double, end: Double,
                                       clipDuration: Double? = nil, minConf: Double = SubtitlePlanner.minConf,
                                       minWordConf: Double = SubtitlePlanner.minWordConf,
                                       sentences: [[Double]]? = nil) -> (groups: [[TranscriptWord]], dropped: Int) {
        let tol = clipDuration.map { end >= $0 - endTolerance } == true ? 1.0 : endTolerance
        let inside = words.filter { start <= $0.s && $0.s < end && $0.e <= end + tol }
        var keep: [[TranscriptWord]] = []
        var dropped = 0
        for ws in sentenceGroups(inside, start: start, end: end, sentences: sentences) {
            let ps = ws.compactMap { $0.p }
            let known = ps.contains { $0 > 0 }                     // 確信度が付いていない認識結果(すべて 0)は判定しない
            let confOK = !known || (ps.reduce(0, +) / Double(ps.count) >= minConf && (ps.min() ?? 1) >= minWordConf)
            if confOK && ws.last!.e - ws.first!.s >= minSec {
                keep.append(ws)
            } else {
                dropped += 1
            }
        }
        return (keep, dropped)
    }

    /// 語を文ごとに分ける。sentences(動画の文の区切り = ClipAnalysis.tsegments)があれば Python の render.confident_words と同じく、
    /// 区間に掛かる文ごとに、語を重なりが最も大きい 1 つの文にだけ入れる(どの文とも重ならない語は出さない)。
    /// 無ければ語の句読点・間で文に分ける(端末の tsegments も同じ分け方の 0.5 秒以上の文なので、0.7 秒以上の文を出す結果は同じ)
    static func sentenceGroups(_ inside: [TranscriptWord], start: Double, end: Double, sentences: [[Double]]?) -> [[TranscriptWord]] {
        guard let sentences else { return SpeechIntervals.sentenceRanges(inside).map { Array(inside[$0]) } }
        let sgs = sentences.filter { $0.count == 2 && $0[1] > start && $0[0] < end }
        var groups = [[TranscriptWord]](repeating: [], count: sgs.count)
        for w in inside {
            var best: Int?, bestOv = 0.0
            for (i, sg) in sgs.enumerated() {
                let ov = min(w.e, sg[1]) - max(w.s, sg[0])
                if ov > bestOv {
                    best = i
                    bestOv = ov
                }
            }
            if let best { groups[best].append(w) }
        }
        return groups.filter { !$0.isEmpty }
    }

    /// segments と starts は書き出しの設計図(RenderPlanner.Spec)のもの。words は動画ごとの文字起こし
    /// durations は動画ごとの長さ(動画の終わりまで使う区間の最後の語を残すため。無ければ 0.06 秒の許容だけ)。
    /// sentences: 動画ごとの文の区切り(ClipAnalysis.tsegments)。渡すと Python と同じく文の区切りで語を分ける(Q-38)。
    /// minConf・minWordConf: 確信度の下限(既定は端末の音声認識の値。Python の文字起こしと比べるテストでは Python の値を渡す)
    public static func events(segments: [PlanSegment], starts: [Double], words: [Int: [TranscriptWord]],
                              layout: SubtitleLayout, durations: [Int: Double] = [:], minConf: Double = SubtitlePlanner.minConf,
                              minWordConf: Double = SubtitlePlanner.minWordConf,
                              sentences: [Int: [[Double]]] = [:]) -> (events: [SubtitleEvent], stats: Stats) {
        var stats = Stats()
        var evs: [SubtitleEvent] = []
        for (i, s) in segments.enumerated() where i < starts.count {
            guard let ws = words[s.clip], !ws.isEmpty else { continue }
            let a = starts[i], b = starts[i] + s.dur
            let segEnd = s.start + s.dur
            let (groups, dr) = confidentGroups(ws, start: s.start, end: segEnd, clipDuration: durations[s.clip],
                                               minConf: minConf, minWordConf: minWordConf, sentences: sentences[s.clip])
            stats.droppedLowConfidence += dr
            for g in groups {                                       // 文ごとに別の字幕にする
                let (cleaned, why) = Captions.cleanWords(Captions.dedupeRepeats(g))
                guard let kept0 = cleaned else {
                    stats.skipped.append(why ?? "")
                    continue
                }
                let kept = Captions.arabicNumerals(kept0)            // 日付・時刻・数量は算用数字
                let mapped = kept.map { w -> TranscriptWord in
                    var x = w
                    x.s = w.s - s.start + a
                    x.e = min(w.e - s.start + a, b)
                    return x
                }
                for var e in layout.buildEvents(mapped) {
                    e.e = min(e.e, b)
                    e.segStart = a
                    e.segEnd = b
                    e.voiceStart = e.srcS
                    if e.e - e.s > 0.2 && Captions.chars(e.lines) > 0 { evs.append(e) }
                }
            }
        }
        evs.sort { $0.s < $1.s }
        if evs.count > 1 {
            for k in 0..<(evs.count - 1) { evs[k].e = min(evs[k].e, evs[k + 1].s - 0.02) }   // 字幕どうしを重ねない
        }
        evs = evs.filter { $0.e - $0.s > 0.2 }
        stats.tooFast = Captions.fitReadingSpeed(&evs)             // 1 秒 8 文字まで
        return (evs, stats)
    }
}
