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

    /// 区間 [start, end] の中の語を、文ごとに分け、確信度の高い文だけを返す
    public static func confidentGroups(_ words: [TranscriptWord], start: Double, end: Double) -> (groups: [[TranscriptWord]], dropped: Int) {
        let inside = words.filter { start <= $0.s && $0.e <= end }
        var keep: [[TranscriptWord]] = []
        var dropped = 0
        for r in SpeechIntervals.sentenceRanges(inside) {
            let ws = Array(inside[r])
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

    /// segments と starts は書き出しの設計図(RenderPlanner.Spec)のもの。words は動画ごとの文字起こし
    public static func events(segments: [PlanSegment], starts: [Double], words: [Int: [TranscriptWord]],
                              layout: SubtitleLayout) -> (events: [SubtitleEvent], stats: Stats) {
        var stats = Stats()
        var evs: [SubtitleEvent] = []
        for (i, s) in segments.enumerated() where i < starts.count {
            guard let ws = words[s.clip], !ws.isEmpty else { continue }
            let a = starts[i], b = starts[i] + s.dur
            let segEnd = s.start + s.dur
            let (groups, dr) = confidentGroups(ws, start: s.start, end: segEnd)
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
