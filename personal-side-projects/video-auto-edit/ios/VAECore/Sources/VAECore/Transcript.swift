import Foundation

/// 文字起こしの 1 語(Python の words の dict(s, e, w, p, drop) に相当)。時刻は元の動画の秒
public struct TranscriptWord: Codable, Equatable, Sendable {
    public var s: Double
    public var e: Double
    public var w: String
    /// 認識の確信度(0〜1)。わからなければ nil
    public var p: Double?
    /// 字幕に出さない語(言い淀みなど)
    public var drop: Bool

    public init(s: Double, e: Double, w: String, p: Double? = nil, drop: Bool = false) {
        self.s = s
        self.e = e
        self.w = w
        self.p = p
        self.drop = drop
    }
}

/// 会話の区間(秒の範囲)の扱い。端末の音声認識(語の時刻)と音の分類(会話らしさ)を合わせて、話している区間を作る
public enum SpeechIntervals {
    /// 文の終わりの記号
    public static let sentenceEnd: Set<Character> = ["。", "？", "！", "?", "!"]
    /// これ以上の間が空いたら、別の発話・別の文とみなす
    public static let utteranceGap = 0.6
    public static let sentenceGap = 0.8
    /// これより短い文は、文の区切りに使わない(Python の planner.SENT_MIN と同じ)
    public static let sentenceMin = 0.5
    /// 1 つの文として扱う長さの上限(句読点の無い長い話を区切る)
    public static let sentenceMax = 12.0

    /// 区間の並びを時刻順にし、間が gap 以下のものをつなぎ、minLen より短いものを除く
    public static func merge(_ spans: [[Double]], gap: Double = 0.4, minLen: Double = 0.3) -> [[Double]] {
        let v = spans.filter { $0.count == 2 && $0[1] > $0[0] }.sorted { $0[0] < $1[0] }
        var out: [[Double]] = []
        for x in v {
            if let last = out.last, x[0] - last[1] <= gap {
                out[out.count - 1][1] = max(last[1], x[1])
            } else {
                out.append([x[0], x[1]])
            }
        }
        return out.filter { $0[1] - $0[0] >= minLen }.map { [r3($0[0]), r3($0[1])] }
    }

    /// 語の並びを文に分ける(文の終わりの記号、または長い間で区切る)。戻り値: 文ごとの語の番号の範囲
    public static func sentenceRanges(_ words: [TranscriptWord], gap: Double = sentenceGap, maxLen: Double = sentenceMax) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var i0 = 0
        for i in words.indices {
            let endMark = words[i].w.trimmingCharacters(in: .whitespaces).last.map { sentenceEnd.contains($0) } ?? false
            let last = i == words.count - 1
            let longGap = !last && words[i + 1].s - words[i].e >= gap
            let tooLong = !last && words[i + 1].e - words[i0].s > maxLen
            if endMark || last || longGap || tooLong {
                out.append(i0...i)
                i0 = i + 1
            }
        }
        return out
    }

    /// 文の時刻の範囲 [(始まり, 終わり)](Python の tsegments)。短すぎる文は除く
    public static func sentences(_ words: [TranscriptWord]) -> [[Double]] {
        sentenceRanges(words).compactMap { r in
            let a = words[r.lowerBound].s, b = words[r.upperBound].e
            return b - a >= sentenceMin ? [r3(a), r3(b)] : nil
        }
    }

    /// 会話の区間: 文字起こしの発話(語の間が短いまとまり)と、音の分類で会話らしい区間を合わせる
    public static func combine(words: [TranscriptWord], voiced: [[Double]]) -> [[Double]] {
        var spans: [[Double]] = []
        var cur: [Double]?
        for w in words where w.e > w.s {
            if var c = cur, w.s - c[1] <= utteranceGap {
                c[1] = max(c[1], w.e)
                cur = c
            } else {
                if let c = cur { spans.append(c) }
                cur = [w.s, w.e]
            }
        }
        if let c = cur { spans.append(c) }
        return merge(spans + voiced)
    }
}
