import Foundation
import XCTest
@testable import VAECore

/// Q-38: Python 版(参照のエンジン)と同じ編集の判断をするかを、黄金の入出力(Fixtures/parity/*.json)で確かめる。
/// フィクスチャはエンジンの `tools/parity_fixtures.py export` が作る: 評価の素材セット(SYN-1/2・UGC-VLOG/VERT/SPORT/DAILY)の
/// 解析の特徴量と、合成の境界条件(1 本・30 本・真っ暗・止まった画・長い会話・顔なし・縦だけ・混在)と、それぞれを
/// Vlog / SNS / ゆったり(cinema)で編集した Python 版の判断(構成・書き出しの判断・タイトル・字幕・BGM の拍)。動画・音声は含まない。
///
/// 比べるもの(許容): 区間の数・順番・動画・会話・種類・拍の数・章(完全一致)、始まり・終わり・長さ(±0.002 秒、丸め)、
/// 目標・合計の長さ(±0.011)、雰囲気・BPM・知らせ・除外した動画・候補の数・画面の大きさ(完全一致)、露出のガンマ(±0.002)、
/// ゆっくり寄る・ディゾルブ(一致)、切り抜きの位置(±0.001、切り抜く/切り抜かないは一致)、J/L カットの重ね(一致)、
/// タイトル(一致)、字幕の表示(数・行の文字・時刻 ±0.002)。
///
/// iOS だけの意図した違い(下の `Allowance`。ENGINE_PORTING_SPEC §12):
/// - 見た目の特徴の「ほぼ同じ場面」のしきい値は特徴ごとに違う(CLIP 0.93、色の特徴 0.95、Vision 0.85)。フィクスチャは CLIP の
///   埋め込みを縮めたものなので、Python の 0.93 を渡す
/// - 字幕の確信度の下限は音声認識ごとに違う(Python の ReazonSpeech/Whisper 0.70・0.10、端末 0.5・0.05)。フィクスチャは Python の
///   文字起こしなので Python の値を渡す
/// - 字幕の幅: フォントで測る代わりに、両方で同じ決まった測り方(`SubtitleLayout.approxMeasure`)
/// - ディゾルブ: 元の動画に続きが足りないとき、Python は最後のコマを伸ばして重ね、iOS はディゾルブしない(その所の J/L カットも変わる)
/// - BGM の音そのもの(iOS は測定だけで作り直した合成。比べるのは雰囲気と BPM・拍の長さだけ)
final class ParityTests: XCTestCase {
    // MARK: - フィクスチャの形

    struct Fixture: Decodable {
        var scenario: String
        var clips: [ClipAnalysis]
        var expected: [String: Expected]
    }

    struct ESeg: Decodable {
        var clip: Int
        var start: Double
        var end: Double
        var dur: Double
        var beats: Int?
        var chapter: Int
        var speech: Bool
        var cat: String
        var faces: Int
        var score: Double
        var exposureGamma: Double
        var matchGamma: Double
        var kenBurns: Bool
        var dissolveOut: Bool
        var cropX: Double?
    }

    struct ETitle: Decodable, Equatable {
        var main: String
        var sub: String
        var style: String
    }

    struct ESub: Decodable {
        var s: Double
        var e: Double
        var lines: [String]
    }

    struct EStats: Decodable {
        var droppedLowConfidence: Int
        var skipped: Int
        var tooFast: Int
    }

    struct Expected: Decodable {
        var style: String
        var firstTargetSec: Double
        var targetSec: Double
        var materialGoodSec: Double
        var mood: String
        var bpm: Double
        var beat: Double
        var warning: String?
        var clipsExcludedUnusable: [Int]
        var totalSec: Double
        var nCandidates: Int
        var canvas: [Int]
        var subtitleFontSize: Double
        var segments: [ESeg]
        var ambientPre: [Double]
        var ambientPost: [Double]
        var title: ETitle?
        var subtitles: [ESub]
        /// Python 版そのもの(BudouX の文節)の字幕。端末は BudouX を使わないので、比べるのは `subtitles`(端末と同じ文節の分け方で
        /// Python が作ったもの)。こちらは違いの数を表に出すだけ
        var subtitlesBudoux: [ESub]?
        var subtitleStats: EStats
    }

    // MARK: - 読み込み

    static let styles = ["vlog", "sns", "cinema"]
    /// 違いはすべてテストの失敗にする(最初の測定 16f323a だけ false で表を出して通した)
    static let strict = true
    /// Python の planner.plan の dup_sim(CLIP)。フィクスチャの埋め込みは CLIP を縮めたもの
    static let pythonDupSim = 0.93
    /// Python の render.SUB_MIN_CONF・SUB_MIN_WORD(フィクスチャの文字起こしは Python のもの)
    static let pythonMinConf = 0.70, pythonMinWordConf = 0.10

    static func fixtureURLs() throws -> [URL] {
        guard let dir = Bundle.module.url(forResource: "Fixtures/parity", withExtension: nil)
                ?? Bundle.module.resourceURL?.appendingPathComponent("Fixtures/parity") else {
            throw NSError(domain: "parity", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fixtures/parity が無い"])
        }
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "index.json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return urls
    }

    static func load(_ url: URL) throws -> Fixture {
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        return try dec.decode(Fixture.self, from: Data(contentsOf: url))
    }

    // MARK: - Swift 版の判断

    struct Decided {
        var plan: EditPlan
        var spec: RenderPlanner.Spec
        var title: TitlePlanner.Title?
        var subtitles: [SubtitleEvent]
        var stats: SubtitlePlanner.Stats
    }

    /// アプリの `Planner.planWithMusic` → `RenderPlanner.makeSpec` → `TitlePlanner.plan` → `SubtitlePlanner.events` と同じ流れ。
    /// しきい値だけ Python の値を渡す(上の説明)
    static func decide(_ clips: [ClipAnalysis], style: EditStyle, fontSize: Double) -> Decided {
        let first = Planner.plan(clips, style: style, dupSim: pythonDupSim)
        let bpm = MusicSynth.mood(first.mood).bpm
        var plan = Planner.plan(clips, style: style, target: first.targetSec, mood: first.mood, beat: 60.0 / bpm, dupSim: pythonDupSim)
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: 1080)
        let title = TitlePlanner.plan(clips: clips, segments: plan.segments, style: style.id)
        var words: [Int: [TranscriptWord]] = [:]
        var sentences: [Int: [[Double]]] = [:]
        var durations: [Int: Double] = [:]
        for c in clips {
            if !c.words.isEmpty { words[c.idx] = c.words }
            sentences[c.idx] = c.tsegments
            durations[c.idx] = c.duration
        }
        let layout = SubtitleLayout.forCanvas(width: spec.width, fontSize: fontSize)
        let (evs, stats) = SubtitlePlanner.events(segments: spec.segments, starts: spec.starts, words: words, layout: layout,
                                                  durations: durations, minConf: pythonMinConf, minWordConf: pythonMinWordConf,
                                                  sentences: sentences)
        return Decided(plan: plan, spec: spec, title: title, subtitles: evs, stats: stats)
    }

    // MARK: - 比べる

    /// 意図した違い(理由つき)。当たった数を表に出す
    enum Allowance: String, CaseIterable {
        case dissolveNeedsSourceTail = "iOS はディゾルブに元の動画の続きが要る(Python は最後のコマを伸ばす)"
    }

    struct Result {
        var scenario: String
        var style: String
        var checked = 0
        var mismatches: [String] = []
        var allowed: [Allowance: Int] = [:]
        var segOK = true
        var renderOK = true
        var subOK = true
        var titleOK = true
        var musicOK = true
        /// BudouX(Python 版そのもの)と行の分け方が違う表示の数(参考。端末の文節の分け方による意図した違い)
        var budouxLineDiffs = 0
    }

    static func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol + 1e-9 }

    static func compare(_ fx: Fixture, style: String, exp: Expected, got: Decided) -> Result {
        var r = Result(scenario: fx.scenario, style: style)
        func check(_ ok: Bool, _ what: @autoclosure () -> String, _ group: WritableKeyPath<Result, Bool>) {
            r.checked += 1
            if !ok {
                r.mismatches.append(what())
                r[keyPath: group] = false
            }
        }
        let p = got.plan
        let by = Dictionary(fx.clips.map { ($0.idx, $0) }, uniquingKeysWith: { a, _ in a })
        // 構成
        check(p.mood == exp.mood, "mood \(p.mood) ≠ \(exp.mood)", \.musicOK)
        check(MusicSynth.mood(p.mood).bpm == exp.bpm, "bpm \(MusicSynth.mood(p.mood).bpm) ≠ \(exp.bpm)", \.musicOK)
        check(near(p.beat ?? 0, exp.beat, 1e-6), "beat \(p.beat ?? 0) ≠ \(exp.beat)", \.musicOK)
        check(near(p.targetSec, exp.targetSec, 0.011), "target \(p.targetSec) ≠ \(exp.targetSec)", \.segOK)
        check(near(p.materialGoodSec, exp.materialGoodSec, 0.011), "material \(p.materialGoodSec) ≠ \(exp.materialGoodSec)", \.segOK)
        check(near(p.totalSec, exp.totalSec, 0.011), "total \(p.totalSec) ≠ \(exp.totalSec)", \.segOK)
        check(p.warning == exp.warning, "warning \(p.warning ?? "nil") ≠ \(exp.warning ?? "nil")", \.segOK)
        check(p.clipsExcludedUnusable == exp.clipsExcludedUnusable, "excluded \(p.clipsExcludedUnusable) ≠ \(exp.clipsExcludedUnusable)", \.segOK)
        check(p.nCandidates == exp.nCandidates, "candidates \(p.nCandidates) ≠ \(exp.nCandidates)", \.segOK)
        check(p.segments.count == exp.segments.count, "segments \(p.segments.count) ≠ \(exp.segments.count)", \.segOK)
        check([got.spec.width, got.spec.height] == exp.canvas, "canvas \([got.spec.width, got.spec.height]) ≠ \(exp.canvas)", \.renderOK)
        let n = min(p.segments.count, exp.segments.count)
        var xfAllowed = Set<Int>()
        for i in 0..<n {
            let a = p.segments[i], e = exp.segments[i]
            let tag = "seg\(i)"
            check(a.clip == e.clip, "\(tag) clip \(a.clip) ≠ \(e.clip)", \.segOK)
            guard a.clip == e.clip else { continue }
            check(near(a.start, e.start, 0.002) && near(a.end, e.end, 0.002),
                  "\(tag) [\(a.start), \(a.end)] ≠ [\(e.start), \(e.end)]", \.segOK)
            check(near(a.dur, e.dur, 0.002), "\(tag) dur \(a.dur) ≠ \(e.dur)", \.segOK)
            check(a.beats == e.beats, "\(tag) beats \(a.beats.map(String.init) ?? "nil") ≠ \(e.beats.map(String.init) ?? "nil")", \.segOK)
            check(a.chapter == e.chapter, "\(tag) chapter \(a.chapter) ≠ \(e.chapter)", \.segOK)
            check(a.speech == e.speech, "\(tag) speech \(a.speech) ≠ \(e.speech)", \.segOK)
            check(a.cat == e.cat, "\(tag) cat \(a.cat) ≠ \(e.cat)", \.segOK)
            check(a.faces == e.faces, "\(tag) faces \(a.faces) ≠ \(e.faces)", \.segOK)
            check(near(a.score, e.score, 0.002), "\(tag) score \(a.score) ≠ \(e.score)", \.segOK)
            // 書き出しの判断
            check(near(a.exposureGamma ?? 1, e.exposureGamma, 0.002), "\(tag) gamma \(a.exposureGamma ?? 1) ≠ \(e.exposureGamma)", \.renderOK)
            check(near(a.matchGamma ?? 1, e.matchGamma, 0.002), "\(tag) match \(a.matchGamma ?? 1) ≠ \(e.matchGamma)", \.renderOK)
            check(a.kenBurns == e.kenBurns, "\(tag) kenBurns \(a.kenBurns ?? false) ≠ \(e.kenBurns)", \.renderOK)
            if a.dissolveOut != e.dissolveOut {
                // iOS はディゾルブに元の動画の続きが要る(RenderPlanner.makeSpec)。Python は最後のコマを伸ばす
                let xd = EditStyle.named(style).xfade > 0 ? EditStyle.named(style).xfade : RenderPlanner.xfadeSec
                if e.dissolveOut, a.dissolveOut == false, let c = by[a.clip], a.start + a.dur + xd > c.duration + 1e-3 {
                    r.allowed[.dissolveNeedsSourceTail, default: 0] += 1
                    xfAllowed.insert(i)
                } else {
                    check(false, "\(tag) dissolve \(a.dissolveOut ?? false) ≠ \(e.dissolveOut)", \.renderOK)
                }
            } else {
                r.checked += 1
            }
            switch (a.cropX, e.cropX) {
            case (nil, nil): r.checked += 1
            case let (x?, y?): check(near(x, y, 0.001), "\(tag) cropX \(x) ≠ \(y)", \.renderOK)
            default: check(false, "\(tag) cropX \(a.cropX.map { "\($0)" } ?? "nil") ≠ \(e.cropX.map { "\($0)" } ?? "nil")", \.renderOK)
            }
        }
        if p.segments.count == exp.segments.count {
            for k in 0..<n {
                let allowed = xfAllowed.contains(k) || (k > 0 && xfAllowed.contains(k - 1))
                if allowed && (got.spec.pre[k] != exp.ambientPre[k] || got.spec.post[k] != exp.ambientPost[k]) { continue }
                check(near(got.spec.pre[k], exp.ambientPre[k], 1e-6) && near(got.spec.post[k], exp.ambientPost[k], 1e-6),
                      "seg\(k) J/L pre/post \(got.spec.pre[k])/\(got.spec.post[k]) ≠ \(exp.ambientPre[k])/\(exp.ambientPost[k])", \.renderOK)
            }
        }
        // タイトル
        let t = got.title.map { ETitle(main: $0.main, sub: $0.sub, style: $0.style) }
        check(t == exp.title, "title \(t.map { "\($0)" } ?? "nil") ≠ \(exp.title.map { "\($0)" } ?? "nil")", \.titleOK)
        // 字幕(区間がそろったときだけ意味がある)
        if r.segOK {
            check(got.subtitles.count == exp.subtitles.count, "subtitles \(got.subtitles.count) ≠ \(exp.subtitles.count)", \.subOK)
            for (k, (a, e)) in zip(got.subtitles, exp.subtitles).enumerated() {
                check(a.lines == e.lines, "sub\(k) \(a.lines) ≠ \(e.lines)", \.subOK)
                check(near(a.s, e.s, 0.002) && near(a.e, e.e, 0.002), "sub\(k) [\(a.s), \(a.e)] ≠ [\(e.s), \(e.e)]", \.subOK)
            }
            check(got.stats.droppedLowConfidence == exp.subtitleStats.droppedLowConfidence,
                  "sub dropped \(got.stats.droppedLowConfidence) ≠ \(exp.subtitleStats.droppedLowConfidence)", \.subOK)
            check(got.stats.skipped.count == exp.subtitleStats.skipped, "sub skipped \(got.stats.skipped.count) ≠ \(exp.subtitleStats.skipped)", \.subOK)
            check(got.stats.tooFast == exp.subtitleStats.tooFast, "sub tooFast \(got.stats.tooFast) ≠ \(exp.subtitleStats.tooFast)", \.subOK)
        }
        if let bx = exp.subtitlesBudoux {
            r.budouxLineDiffs = zip(got.subtitles, bx).filter { $0.0.lines != $0.1.lines }.count + abs(got.subtitles.count - bx.count)
        }
        return r
    }

    /// Swift の判断を 1 行の JSON にする(CI のログから Python 側と突き合わせるため)
    static func dump(_ got: Decided) -> String {
        let segs: [[String: Any]] = got.spec.segments.enumerated().map { i, s in
            ["clip": s.clip, "start": s.start, "end": s.end, "dur": s.dur, "beats": s.beats ?? -1, "chapter": s.chapter,
             "speech": s.speech, "cat": s.cat, "faces": s.faces, "score": s.score, "exposure_gamma": s.exposureGamma ?? 1,
             "match_gamma": s.matchGamma ?? 1, "ken_burns": s.kenBurns ?? false, "dissolve_out": s.dissolveOut ?? false,
             "crop_x": s.cropX ?? -1, "pre": got.spec.pre[i], "post": got.spec.post[i]]
        }
        let obj: [String: Any] = [
            "target_sec": got.plan.targetSec, "total_sec": got.plan.totalSec, "mood": got.plan.mood, "n_candidates": got.plan.nCandidates,
            "material_good_sec": got.plan.materialGoodSec, "warning": got.plan.warning ?? "", "excluded": got.plan.clipsExcludedUnusable,
            "canvas": [got.spec.width, got.spec.height], "segments": segs,
            "title": got.title.map { [$0.main, $0.sub, $0.style] } ?? [],
            "subtitles": got.subtitles.map { ["s": $0.s, "e": $0.e, "lines": $0.lines] as [String: Any] },
            "sub_stats": [got.stats.droppedLowConfidence, got.stats.skipped.count, got.stats.tooFast],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    // MARK: - テスト

    func testFixturesArePresent() throws {
        let urls = try Self.fixtureURLs()
        XCTAssertGreaterThanOrEqual(urls.count, 14, "Fixtures/parity の数")
        for u in urls {
            let fx = try Self.load(u)
            XCTAssertFalse(fx.clips.isEmpty, fx.scenario)
            XCTAssertEqual(Set(fx.expected.keys), Set(Self.styles), fx.scenario)
        }
    }

    /// すべての素材 × スタイルで、Python 版と同じ判断か。表(PARITY の行)と、Swift の判断の JSON(PARITY-JSON の行)をログに出す
    func testSwiftMakesTheSameDecisionsAsPython() throws {
        var rows: [Result] = []
        for u in try Self.fixtureURLs() {
            let fx = try Self.load(u)
            for st in Self.styles {
                guard let exp = fx.expected[st] else { continue }
                let got = Self.decide(fx.clips, style: EditStyle.named(st), fontSize: exp.subtitleFontSize)
                let r = Self.compare(fx, style: st, exp: exp, got: got)
                rows.append(r)
                print("PARITY-JSON \(fx.scenario) \(st) \(Self.dump(got))")
                for m in r.mismatches {
                    print("PARITY-MISMATCH \(fx.scenario) \(st): \(m)")
                    if Self.strict { XCTFail("\(fx.scenario) \(st): \(m)") }
                }
            }
        }
        func mark(_ b: Bool) -> String { b ? "OK" : "NG" }
        print("PARITY | scenario | style | 構成 | 書き出し | 字幕 | タイトル | BGM | 一致 / 比べた数 | 許容 | BudouX との行の違い(参考) |")
        for r in rows {
            let allowed = r.allowed.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ",")
            print("PARITY | \(r.scenario) | \(r.style) | \(mark(r.segOK)) | \(mark(r.renderOK)) | \(mark(r.subOK)) | \(mark(r.titleOK)) | "
                  + "\(mark(r.musicOK)) | \(r.checked - r.mismatches.count) / \(r.checked) | \(allowed) | \(r.budouxLineDiffs) |")
        }
        let total = rows.reduce(0) { $0 + $1.checked }, bad = rows.reduce(0) { $0 + $1.mismatches.count }
        print("PARITY-TOTAL \(rows.filter { $0.mismatches.isEmpty }.count) / \(rows.count) scenario×style, \(total - bad) / \(total) checks")
    }
}
