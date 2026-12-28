import Foundation
import os

/// 処理の段階ごとの時間を足し合わせる(速さの測定用)。既定では記録しない(`enabled = false` のときは時刻も取らない)。
/// 速さのテスト(`PerformanceBenchmarkTests`)が有効にして、段階ごとの合計・回数を表にする。
/// 同時に、Instruments で見られるように signpost(区間)も出す(subsystem jp.fuma.vae.aivideoedit、category perf)
final class PerfStats: @unchecked Sendable {
    static let shared = PerfStats()
    static let signposter = OSSignposter(subsystem: "jp.fuma.vae.aivideoedit", category: "perf")

    /// 測り始めの印(end に渡す)。記録しないときは key が空
    struct Token: @unchecked Sendable {
        var key: String
        var start: UInt64
        var state: OSSignpostIntervalState?
    }

    struct Entry: Sendable {
        var total: Double = 0
        var count = 0
        var max: Double = 0
    }

    private let lock = NSLock()
    private var on = false
    private var entries: [String: Entry] = [:]
    private var gauges: [String: Int] = [:]
    private var peaks: [String: Int] = [:]

    var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); on = newValue; lock.unlock() }
    }

    func reset() {
        lock.lock()
        entries = [:]
        gauges = [:]
        peaks = [:]
        lock.unlock()
    }

    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    func begin(_ key: String) -> Token {
        guard enabled else { return Token(key: "", start: 0, state: nil) }
        let sp = Self.signposter
        let state = sp.beginInterval("stage", id: sp.makeSignpostID(), "\(key, privacy: .public)")
        return Token(key: key, start: Self.now(), state: state)
    }

    /// 測り終わり。戻り値は秒(記録しないときは 0)
    @discardableResult
    func end(_ t: Token) -> Double {
        guard !t.key.isEmpty else { return 0 }
        let s = Double(Self.now() &- t.start) / 1e9
        if let st = t.state { Self.signposter.endInterval("stage", st) }
        add(t.key, s)
        return s
    }

    func add(_ key: String, _ seconds: Double) {
        lock.lock()
        if on {
            var e = entries[key] ?? Entry()
            e.total += seconds
            e.count += 1
            e.max = Swift.max(e.max, seconds)
            entries[key] = e
        }
        lock.unlock()
    }

    /// 同時に進んでいる数(合成の依頼の数など)を 1 増やす・減らす。いちばん多かった数を覚える
    func enter(_ key: String) {
        lock.lock()
        if on {
            let v = (gauges[key] ?? 0) + 1
            gauges[key] = v
            peaks[key] = Swift.max(peaks[key] ?? 0, v)
        }
        lock.unlock()
    }

    func leave(_ key: String) {
        lock.lock()
        if on { gauges[key] = (gauges[key] ?? 0) - 1 }
        lock.unlock()
    }

    func snapshot() -> [String: Entry] { lock.lock(); defer { lock.unlock() }; return entries }
    func peak(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; return peaks[key] ?? 0 }

    /// 1 行ずつ「段階 合計 秒(回数、1 回の平均 ミリ秒)」
    func report(prefix: String = "") -> String {
        let snap = snapshot()
        return snap.keys.sorted().filter { $0.hasPrefix(prefix) }.map { k in
            let e = snap[k]!
            return String(format: "%@ %.3f s (n=%ld, avg %.2f ms, max %.2f ms)", k, e.total, e.count,
                          e.count > 0 ? e.total / Double(e.count) * 1000 : 0, e.max * 1000)
        }.joined(separator: "\n")
    }
}
