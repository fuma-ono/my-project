import AVFoundation
import Foundation
import VAECore

// 「動画を編集する」の画面(オーナーの原画 EditA-owner-mock.jpeg、2026-12-31「これも再現して」)の中身:
// 画面の中で直したこと(切り取り・外す場面・字幕・音楽・撮影日のタイトル・画質)をまとめて持ち、「編集を完了する」で 1 回だけ書き出し直す。
// 切り取りは、できあがりの動画のファイルを切るのではなく、計画(区間)を完成の時刻 [開始, 終了] の中だけに縮めて書き出し直す。
// そのため、最後のフェードアウト・BGM の終わり(主和音で終える)・撮影日のタイトル(新しい最初に出す)は、切った後の長さに合わせて作り直され、
// 字幕は今の動画で見えている時刻のまま(直しも残して)新しい時刻にずらす。解析・場面の選び直しはしない

/// 画面の中の直し(書き出す前)。「リセット」で画面に来たときの値に戻す
struct EditDraft: Equatable, Sendable {
    /// 音楽: おまかせ(AI が動画に合わせて選んだ雰囲気)・アプリが作る音楽の雰囲気を選ぶ・なし(元の音だけ)
    enum Music: Equatable, Hashable, Sendable {
        case auto
        case mood(String)
        case off

        var isOn: Bool { self != .off }
        /// BGM の雰囲気の上書き(おまかせ・なしは nil)
        var mood: String? {
            if case .mood(let m) = self { return m }
            return nil
        }
    }

    /// 完成の動画の中で残す所(秒)
    var start: Double
    var end: Double
    /// 外す場面(できあがりの計画の区間の番号)
    var removedScenes: Set<Int> = []
    /// 字幕の直し(字幕が無いできあがりでは nil)
    var subtitleEdits: SubtitleEditList?
    var music: Music
    /// 冒頭の撮影日のタイトル
    var title: Bool
    var quality: RenderQuality

    /// 今のできあがりから(切り取りなし・外す場面なし・今の設定)
    init(result r: EditResult, baseShortSide: Int) {
        start = 0
        end = r.duration
        subtitleEdits = r.subtitleEdits
        if r.context?.music == false {
            music = .off
        } else if let m = r.context?.moodOverride {
            music = .mood(m)
        } else {
            music = .auto
        }
        title = r.context?.text.title != nil
        quality = EditTrim.currentQuality(r, baseShortSide: baseShortSide)
    }

    /// 切り取っている(前か後ろを 0.05 秒より多く)
    func isTrimmed(_ duration: Double) -> Bool { start > 0.05 || end < duration - 0.05 }
}

/// 書き出し直しに渡すもの(EditorModel.rerender の .edits)
struct EditApplication: Sendable {
    /// 書き出しに使う(直した字幕を、新しい時刻で入れる)
    var render: EditPipeline.RenderContext
    /// できあがりに残す(字幕の直しは入れない。後から場面を外す・音楽を変えるときの元)
    var stored: EditPipeline.RenderContext
    /// 新しい時刻の字幕(直す前)と直し
    var subtitleBase: [SubtitleEvent]
    var subtitleEdits: SubtitleEditList?
    /// 処理中の画面の文
    var stage: String
}

enum EditTrim {
    /// 1 本の長さの下限(秒)。これより短くは切れない
    static let minLength = 1.0
    /// 切り取りの刻み(秒。吹き出しの 0.1 秒と同じ)
    static let step = 0.1
    /// 切った後の区間がこれより短ければ使わない(1 コマ分ほど)
    static let minPiece = 0.05
    /// 切った後の字幕がこれより短ければ出さない(一瞬だけ出る字幕にしない)
    static let minSubtitle = 0.3

    /// 古い時刻の [oldStart, oldEnd] を、新しい時刻の newStart から置いた(切った後の 1 区間)
    struct Piece: Equatable, Sendable {
        var oldStart: Double
        var oldEnd: Double
        var newStart: Double
        var newEnd: Double { newStart + (oldEnd - oldStart) }
    }

    static func r3(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }

    /// 開始・終了を 0.1 秒に丸めて、長さの下限を守る(動かしたのが開始なら開始を、終了なら終了を詰める)
    static func clamp(start: Double, end: Double, duration: Double, moving: TrimEdge) -> (start: Double, end: Double) {
        let len = min(minLength, duration)
        var a = (max(0, start) / step).rounded() * step
        var b = (min(duration, end) / step).rounded() * step
        if end >= duration - step / 2 { b = duration }                  // 終わりまで(0.1 秒の刻みに無い最後も)
        if start <= step / 2 { a = 0 }
        if b - a < len {
            switch moving {
            case .start: a = max(0, b - len)
            case .end: b = min(duration, a + len)
            }
        }
        return (r3(a), r3(b))
    }

    enum TrimEdge: Sendable { case start, end }

    /// 区間ごとの完成の中の始まり(区間の長さを足し合わせる。書き出しと同じ)
    static func starts(_ plan: EditPlan) -> [Double] {
        var t = 0.0
        return plan.segments.map { s in
            defer { t += s.dur }
            return t
        }
    }

    /// 計画を、完成の時刻 [a, b] の中で、外す場面(drop)を除いた所だけにする。区間の始まり(元の動画の時刻)と長さを縮める。
    /// 何も残らなければ nil
    static func cut(_ plan: EditPlan, removing drop: Set<Int>, from a: Double, to b: Double) -> (plan: EditPlan, pieces: [Piece])? {
        var segs: [PlanSegment] = []
        var pieces: [Piece] = []
        var t = 0.0, nt = 0.0
        for (i, s0) in plan.segments.enumerated() {
            let st = t, en = t + s0.dur
            t = en
            if drop.contains(i) { continue }
            let lo = max(st, a), hi = min(en, b)
            guard hi - lo >= minPiece else { continue }
            var s = s0
            s.start = r3(s0.start + (lo - st))
            s.dur = r3(hi - lo)
            s.end = r3(s.start + s.dur)
            segs.append(s)
            pieces.append(Piece(oldStart: lo, oldEnd: lo + s.dur, newStart: nt))
            nt += s.dur
        }
        guard !segs.isEmpty else { return nil }
        var p = plan
        p.segments = segs
        p.totalSec = (segs.reduce(0) { $0 + $1.dur } * 100).rounded() / 100
        return (p, pieces)
    }

    /// 「編集を完了する」を押せるか。残る長さが 1 秒(元がそれより短ければ元の長さ)以上。
    /// 取っ手の間は 1 秒より短くならないが、間の場面を外すと短くなる(前は 0.05 秒まで押せて、0.1 秒の動画ができた。
    /// 何も残らないときは押せず、理由も出なかった)
    static func canFinish(_ r: EditResult, _ d: EditDraft) -> Bool {
        let full = length(r.plan, removing: [], from: 0, to: .infinity)
        let len = length(r.plan, removing: d.removedScenes, from: d.start, to: d.end)
        return len >= min(minLength, full) - 0.001
    }

    static let tooShortMessage = "残る所が短すぎます。外す場面を減らすか、開始と終了の間を広げてください（1秒以上）"

    /// 「動画を編集する」のカード(横)での出し方。縦の動画は切らずに収める
    static func previewGravity(_ size: CGSize) -> AVLayerVideoGravity {
        size.height > size.width ? .resizeAspect : .resizeAspectFill
    }

    /// 切った後の長さ(秒)。何も残らなければ 0
    static func length(_ plan: EditPlan, removing drop: Set<Int>, from a: Double, to b: Double) -> Double {
        guard let c = cut(plan, removing: drop, from: a, to: b) else { return 0 }
        return c.plan.segments.reduce(0) { $0 + $1.dur }
    }

    /// 字幕を新しい時刻にずらす。いちばん長く重なる区間の中だけに縮め、短くなりすぎたもの・残らない所のものは出さない。
    /// old = 元の字幕の番号(直しを引き継ぐため)
    static func map(_ events: [SubtitleEvent], _ pieces: [Piece]) -> [(old: Int, event: SubtitleEvent)] {
        var out: [(old: Int, event: SubtitleEvent)] = []
        for (i, e) in events.enumerated() {
            var best: Piece?
            var overlap = 0.0
            for p in pieces {
                let ov = min(e.e, p.oldEnd) - max(e.s, p.oldStart)
                if ov > overlap {
                    overlap = ov
                    best = p
                }
            }
            guard let p = best, overlap >= min(minSubtitle, e.e - e.s) - 1e-9 else { continue }
            let d = p.newStart - p.oldStart
            func shift(_ x: Double) -> Double { r3(min(max(x, p.oldStart), p.oldEnd) + d) }
            var x = e
            x.s = shift(e.s)
            x.e = shift(e.e)
            x.srcS = shift(e.srcS)
            x.srcE = shift(e.srcE)
            x.voiceStart = shift(e.voiceStart)
            x.segStart = shift(e.segStart.isFinite ? e.segStart : p.oldStart)
            x.segEnd = shift(e.segEnd.isFinite ? e.segEnd : p.oldEnd)
            out.append((i, x))
        }
        return out
    }

    /// 字幕の直しを、ずらした字幕に引き継ぐ(kept[新しい番号] = 元の番号)
    static func remap(_ edits: SubtitleEditList, kept: [Int], events: [SubtitleEvent]) -> SubtitleEditList {
        var list = SubtitleEditList(events: events)
        for (newID, oldID) in kept.enumerated() {
            guard let item = edits.items.first(where: { $0.id == oldID }) else { continue }
            if item.isEdited { list.setText(item.text, for: newID) }
            if item.removed { list.remove(newID) }
        }
        return list
    }

    /// 今のできあがりの画質(書き出しの短辺から。「軽め」の短辺より大きければ「標準」)
    static func currentQuality(_ r: EditResult, baseShortSide: Int) -> RenderQuality {
        guard let spec = r.context?.spec else { return .standard }
        let short = min(spec.width, spec.height)
        let light = EditorModel.shortSide(base: baseShortSide, quality: .light)
        return light < baseShortSide && short <= light ? .light : .standard
    }

    /// 撮影日のタイトルを出せるか(撮影日のわかる動画で、タイトルのあるスタイル。SNS用（縦）には無い)
    static func titleAvailable(_ r: EditResult) -> Bool {
        guard let ctx = r.context else { return false }
        return TitlePlanner.plan(clips: ctx.clips, segments: r.plan.segments, style: ctx.style.id) != nil
    }

    /// 画面の直しを、書き出し直しの設定にする。直しが無い・何も残らないときは nil
    static func application(for r: EditResult, draft d: EditDraft, baseShortSide: Int) -> EditApplication? {
        guard let base = r.context else { return nil }
        let initial = EditDraft(result: r, baseShortSide: baseShortSide)
        guard d != initial else { return nil }
        var ctx = base
        let timeline = d.isTrimmed(r.duration) || !d.removedScenes.isEmpty
        var subsBase = r.subtitleBase
        var subsEdits = d.subtitleEdits ?? r.subtitleEdits
        var plan = base.plan
        if timeline {
            // できあがりの計画(書き出しで元の動画に合わせて縮めた後。今の動画の時刻と同じ)を切る
            guard let c = cut(r.plan, removing: d.removedScenes, from: d.start, to: d.end) else { return nil }
            plan = c.plan
            let mapped = map(r.subtitleBase, c.pieces)
            subsBase = mapped.map(\.event)
            if let e = subsEdits { subsEdits = remap(e, kept: mapped.map(\.old), events: subsBase) }
        }
        if subsBase.isEmpty { subsEdits = nil }
        let currentShort = min(base.spec.width, base.spec.height)
        let short = d.quality == initial.quality ? currentShort : EditorModel.shortSide(base: baseShortSide, quality: d.quality)
        if timeline || short != currentShort {
            var p = plan
            var spec = RenderPlanner.makeSpec(plan: &p, clips: base.clips, short: short)
            spec.grade = base.spec.grade                               // 再編集の依頼の色(明るさ・鮮やかさ)はそのまま
            ctx.plan = p
            ctx.spec = spec
        }
        if d.title {
            if timeline || base.text.title == nil {
                ctx.text.title = TitlePlanner.plan(clips: base.clips, segments: ctx.plan.segments, style: base.style.id)
            }
        } else {
            ctx.text.title = nil
        }
        ctx.music = d.music.isOn
        ctx.moodOverride = d.music.mood
        var stored = ctx
        // できあがりに残す設定には直しを入れない。元から決まった字幕(画面の確かめの見本の字幕)だけは、新しい時刻のものにする
        stored.text.fixedSubtitles = base.text.fixedSubtitles == nil ? nil : subsBase
        if !subsBase.isEmpty {
            // 今の動画で見えている字幕(直しを入れたもの)を、新しい時刻で焼き込む(行の幅は新しい大きさで確かめ直す)
            let edits = subsEdits ?? SubtitleEditList(events: subsBase)
            ctx.text.fixedSubtitles = edits.apply(to: subsBase, layout: ctx.subtitleLayout)
        } else if !r.subtitleBase.isEmpty {
            ctx.text.fixedSubtitles = []                                // 字幕はすべて切った所にあった
        }
        let stage: String
        if timeline && d.isTrimmed(r.duration) {
            stage = "カットしています"
        } else if timeline {
            stage = "場面を外してまとめ直しています"
        } else {
            stage = "編集を反映しています"
        }
        return EditApplication(render: ctx, stored: stored, subtitleBase: subsBase, subtitleEdits: subsEdits, stage: stage)
    }

    /// 0:00.0(吹き出しの時刻)
    static func bubbleTime(_ t: Double) -> String {
        let d = Int((max(0, t) * 10).rounded())
        return String(format: "%d:%02d.%d", d / 600, (d / 10) % 60, d % 10)
    }

    /// 00:00(再生の行の時刻)。秒の決まりは長さの札と同じ Format.wholeSeconds(L11: 前は切り捨てで、8.5 秒が 00:08、札は 0:09 だった)
    static func clockTime(_ t: Double) -> String {
        let n = Format.wholeSeconds(t)
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    /// 長さの札(0:14。Format.duration と同じ決まり Format.wholeSeconds)
    static func badge(_ t: Double) -> String { Format.duration(t) }
}

/// BGM の雰囲気(MusicSynth の bright / calm / emotional。アプリが作る音楽で、曲の一覧ではない)
enum MusicMood: String, CaseIterable, Identifiable, Sendable {
    case bright, calm, emotional
    var id: String { rawValue }
    var label: String {
        switch self {
        case .bright: return "明るい"
        case .calm: return "おだやか"
        case .emotional: return "エモーショナル"
        }
    }

    static func label(_ id: String) -> String { MusicMood(rawValue: id)?.label ?? "明るい" }
}
