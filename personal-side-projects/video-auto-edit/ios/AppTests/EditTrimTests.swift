import AVFoundation
import CoreMedia
import VAECore
import XCTest
@testable import AIVideoEdit

/// 「動画を編集する」の切り取り(2026-12-31、オーナーの原画 EditA-owner-mock.jpeg「これも再現して」)。
/// 計画の区間を完成の時刻 [開始, 終了] に縮める計算・字幕のずらし・直しの引き継ぎ(書き出さない)と、
/// 実際に切って書き出し直したときの長さ・始まりのずれ・映像・音・字幕の時刻(合成の動画 2 本、書き出し 2 回)
final class EditTrimTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-trim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 区間の長さ 4・5・5 秒(元の動画の 10・20・30 秒から)の計画
    static func plan(_ durs: [Double] = [4, 5, 5]) throws -> EditPlan {
        let segs = durs.enumerated().map { i, d -> String in
            let start = Double(10 * (i + 1))
            return """
            {"clip": \(i), "name": "c\(i)", "start": \(start), "end": \(start + d), "score": 0.5, "cat": "scenery", "cat_ja": "景色",
             "faces": 0, "speech": false, "created": \(i), "unusable": 0, "sharp": 0.5, "motion": 0.1, "dur": \(d), "chapter": 0, "reason": ""}
            """
        }
        let json = """
        {"target_sec": 14, "material_good_sec": 14, "mood": "bright", "style": "vlog", "clips_excluded_unusable": [],
         "total_sec": \(durs.reduce(0, +)), "segments": [\(segs.joined(separator: ","))], "rejected": [], "n_candidates": 3}
        """
        return try EditPlan.from(json: Data(json.utf8))
    }

    // MARK: - 計算(書き出さない)

    /// 前を 2.5 秒・後ろを 3 秒切る: 最初の区間は元の動画の始まりが 2.5 秒後ろへ、最後の区間は短く。長さは 11 − 2.5
    func testCutKeepsTheRangeAndShiftsTheSourceStart() throws {
        let p = try Self.plan()
        let c = try XCTUnwrap(EditTrim.cut(p, removing: [], from: 2.5, to: 11))
        XCTAssertEqual(c.plan.segments.count, 3)
        XCTAssertEqual(c.plan.segments[0].start, 12.5, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[0].dur, 1.5, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[0].end, 14.0, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[1].start, 20, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[1].dur, 5, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[2].start, 30, accuracy: 1e-9)
        XCTAssertEqual(c.plan.segments[2].dur, 2, accuracy: 1e-9)
        XCTAssertEqual(c.plan.totalSec, 8.5, accuracy: 1e-9)
        XCTAssertEqual(c.pieces.map(\.newStart), [0, 1.5, 6.5])
        XCTAssertEqual(c.pieces.map(\.oldStart), [2.5, 4, 9])
        XCTAssertEqual(EditTrim.length(p, removing: [], from: 2.5, to: 11), 8.5, accuracy: 1e-9)
    }

    /// 外す場面と切り取りを一緒に: 外した場面の後ろは前へ詰める。すべて外れると nil
    func testCutWithRemovedSceneAndNothingLeft() throws {
        let p = try Self.plan()
        let c = try XCTUnwrap(EditTrim.cut(p, removing: [1], from: 0, to: 14))
        XCTAssertEqual(c.plan.segments.map(\.clip), [0, 2])
        XCTAssertEqual(c.plan.totalSec, 9, accuracy: 1e-9)
        XCTAssertEqual(c.pieces, [EditTrim.Piece(oldStart: 0, oldEnd: 4, newStart: 0), EditTrim.Piece(oldStart: 9, oldEnd: 14, newStart: 4)])
        XCTAssertNil(EditTrim.cut(p, removing: [0], from: 0.5, to: 3.5), "外した場面の中だけを残すと何も残らない")
        // 0.05 秒より短い切れ端は使わない(一瞬だけの場面にしない)
        let d = try XCTUnwrap(EditTrim.cut(p, removing: [], from: 3.98, to: 14))
        XCTAssertEqual(d.plan.segments.map(\.clip), [1, 2])
    }

    /// 0.1 秒に丸める・長さは 1 秒より短くしない(動かした方を詰める)・終わり近くは最後まで
    func testClamp() {
        var c = EditTrim.clamp(start: 3.04, end: 14, duration: 14, moving: .start)
        XCTAssertEqual(c.start, 3.0, accuracy: 1e-9)
        XCTAssertEqual(c.end, 14, accuracy: 1e-9)
        c = EditTrim.clamp(start: 13.6, end: 14, duration: 14, moving: .start)
        XCTAssertEqual(c.start, 13.0, accuracy: 1e-9)
        c = EditTrim.clamp(start: 5, end: 5.4, duration: 14, moving: .end)
        XCTAssertEqual(c.end, 6.0, accuracy: 1e-9)
        c = EditTrim.clamp(start: -1, end: 13.97, duration: 13.97, moving: .end)
        XCTAssertEqual(c.start, 0)
        XCTAssertEqual(c.end, 13.97, accuracy: 1e-9, "最後まで(0.1 秒の刻みに無い長さでも)")
    }

    /// 字幕をずらす: 切った所にかかる字幕は残る所だけに縮め、短すぎる・残らない字幕は出さない。カットをまたがない
    func testSubtitlesShiftWithTheCut() throws {
        let p = try Self.plan()
        let c = try XCTUnwrap(EditTrim.cut(p, removing: [], from: 2.5, to: 11))
        let evs = [SubtitleEvent(s: 1, e: 3, lines: ["a"]), SubtitleEvent(s: 3.5, e: 4, lines: ["b"]),
                   SubtitleEvent(s: 5, e: 7, lines: ["c"]), SubtitleEvent(s: 12, e: 13.5, lines: ["d"]),
                   SubtitleEvent(s: 2.4, e: 2.6, lines: ["e"])]
        let m = EditTrim.map(evs, c.pieces)
        XCTAssertEqual(m.map(\.old), [0, 1, 2], "後ろの字幕・0.1 秒しか残らない字幕は出さない")
        XCTAssertEqual(m[0].event.s, 0, accuracy: 1e-9)
        XCTAssertEqual(m[0].event.e, 0.5, accuracy: 1e-9)
        XCTAssertEqual(m[1].event.s, 1.0, accuracy: 1e-9)
        XCTAssertEqual(m[1].event.e, 1.5, accuracy: 1e-9)
        XCTAssertEqual(m[2].event.s, 2.5, accuracy: 1e-9)
        XCTAssertEqual(m[2].event.e, 4.5, accuracy: 1e-9)
        XCTAssertEqual(m[2].event.lines, ["c"])
    }

    /// 字幕の直しを引き継ぐ(番号が詰まっても、直した字幕・消した字幕のまま)
    func testSubtitleEditsCarryOver() {
        let evs = [SubtitleEvent(s: 0, e: 1, lines: ["あ"]), SubtitleEvent(s: 1, e: 2, lines: ["い"]),
                   SubtitleEvent(s: 2, e: 3, lines: ["う"]), SubtitleEvent(s: 3, e: 4, lines: ["え"])]
        var edits = SubtitleEditList(events: evs)
        edits.remove(1)
        edits.setText("うう", for: 2)
        edits.setText("ええ", for: 0)
        let kept = [1, 2, 3]                                           // 0 は切った所
        let list = EditTrim.remap(edits, kept: kept, events: kept.map { evs[$0] })
        XCTAssertEqual(list.items.count, 3)
        XCTAssertTrue(list.items[0].removed)
        XCTAssertEqual(list.items[1].text, "うう")
        XCTAssertTrue(list.items[1].isEdited)
        XCTAssertFalse(list.items[2].isEdited)
        XCTAssertEqual(list.editedCount, 1)
        XCTAssertEqual(list.removedCount, 1)
    }

    func testTimeLabels() {
        XCTAssertEqual(EditTrim.bubbleTime(0), "0:00.0")
        XCTAssertEqual(EditTrim.bubbleTime(14), "0:14.0")
        XCTAssertEqual(EditTrim.bubbleTime(65.26), "1:05.3")
        // 秒の決まりは長さの札と同じ(L11、2027-01-01 から四捨五入。前は切り捨てで 14.9 秒が 00:14 だった)
        XCTAssertEqual(EditTrim.clockTime(14.9), "00:15")
        XCTAssertEqual(EditTrim.clockTime(14.4), "00:14")
        XCTAssertEqual(EditTrim.clockTime(0), "00:00")
        XCTAssertEqual(EditTrim.badge(14.0), "0:14")
        XCTAssertEqual(MusicMood.allCases.map(\.label), ["明るい", "おだやか", "エモーショナル"])
    }

    /// L11(2027-01-01): 切った動画の長さ 8.5 秒が、長さの札では 0:09、再生の行では 00:08 と出ていた。
    /// 長さを出す所(札・再生の行・まとめの「計」・「9秒」・知らせ)は、みな同じ決まり(0.5 秒からは上へ)で同じ秒になる
    func testEveryDurationDisplayUsesOneRoundingRule() {
        for (t, n) in [(0.0, 0), (0.49, 0), (0.5, 1), (8.4, 8), (8.5, 9), (8.4999999, 9), (8.51, 9), (14.9667, 15), (59.5, 60), (65.26, 65),
                       (-1, 0), (.nan, 0), (.infinity, 0)] {
            XCTAssertEqual(Format.wholeSeconds(t), n, "\(t)")
            let mm = String(format: "%02d:%02d", n / 60, n % 60)
            let m = String(format: "%d:%02d", n / 60, n % 60)
            XCTAssertEqual(EditTrim.clockTime(t), mm, "再生の行 \(t)")
            XCTAssertEqual(EditTrim.badge(t), m, "長さの札 \(t)")
            XCTAssertEqual(Format.duration(t), m, "長さ \(t)")
            XCTAssertEqual(Format.seconds(t), n < 60 ? "\(n)秒" : (n % 60 == 0 ? "\(n / 60)分" : "\(n / 60)分\(n % 60)秒"), "秒 \(t)")
        }
        // 札と再生の行の「/ 長さ」が同じ秒(8.5 秒)
        XCTAssertEqual(EditTrim.badge(8.5), "0:09")
        XCTAssertEqual(EditTrim.clockTime(8.5), "00:09")
        XCTAssertEqual(EditResult.lengthNotes(styleID: "sns", duration: 8.5), ["素材が少ないため9秒になりました。動画を増やすと長くなります"])
    }

    // MARK: - 実際に切って書き出し直す

    /// 前 1 秒・後ろ 1.5 秒を切り、音楽なしで書き出し直す。長さ = 終了 − 開始、最初の区間の元の動画の始まりは 1 秒後ろ、
    /// 新しい x 秒の映像・音は前の x + 1 秒と同じ(合成の動画 a は 440Hz・b は 330Hz の音)、字幕は 1 秒前へずれ、直しも入る
    @MainActor
    func testTrimRerenderKeepsPictureSoundAndSubtitlesAligned() async throws {
        executionTimeAllowance = 600                                   // 書き出し 2 回
        let inputs = try await Milestone3Tests.makeTwoClips(in: dir, audio: true, seconds: 6)
        let pipeline = EditPipeline()
        pipeline.shortSide = 180
        pipeline.options.subtitles = false
        pipeline.options.title = false                                 // 映像の比べ合わせにタイトルが入らないように
        pipeline.options.music = false                                 // 音の高さを、元の音(440Hz・330Hz)で比べる
        pipeline.options.fixedSubtitles = [SubtitleEvent(s: 0.5, e: 2.0, lines: ["はじめ"]),
                                           SubtitleEvent(s: 3.0, e: 4.2, lines: ["まんなか"]),
                                           SubtitleEvent(s: 5.2, e: 5.8, lines: ["うしろ"])]
        let first = try await pipeline.run(inputs: inputs, style: .vlog, workDir: dir.appendingPathComponent("job", isDirectory: true))
        XCTAssertGreaterThan(first.render.duration, 8.5, "合成の 2 本から 8.5 秒より長い動画のはず")
        let model = EditorModel()
        let id = model.present(first)
        let r = try XCTUnwrap(model.result(id))
        XCTAssertEqual(r.subtitleBase.count, 3)

        var d = EditDraft(result: r, baseShortSide: model.renderShortSide)
        XCTAssertNil(EditTrim.application(for: r, draft: d, baseShortSide: model.renderShortSide), "直しが無ければ書き出さない")
        // BGM の雰囲気を選ぶと、書き出しの設定だけが変わる(計画の mood = AI が選んだものは変えない)
        var moody = d
        moody.music = .mood("calm")
        let ma = try XCTUnwrap(EditTrim.application(for: r, draft: moody, baseShortSide: model.renderShortSide))
        XCTAssertEqual(ma.render.moodOverride, "calm")
        XCTAssertEqual(ma.stored.moodOverride, "calm")
        XCTAssertEqual(ma.render.plan.mood, first.context.plan.mood)
        XCTAssertEqual(ma.render.plan.segments.count, first.context.plan.segments.count, "雰囲気だけでは場面は変わらない")

        let c = EditTrim.clamp(start: 1.0, end: ((r.duration - 1.5) * 10).rounded(.down) / 10, duration: r.duration, moving: .end)
        d.start = c.start
        d.end = c.end
        XCTAssertEqual(d.music, .off)
        var edits = try XCTUnwrap(d.subtitleEdits)
        edits.setText("なおした", for: 1)
        d.subtitleEdits = edits
        let app = try XCTUnwrap(EditTrim.application(for: r, draft: d, baseShortSide: model.renderShortSide))
        XCTAssertEqual(app.stage, "カットしています")
        // できあがりに残す設定には、直した字幕を入れない(この動画の字幕は元から決まった字幕なので、新しい時刻の直す前のもの)
        XCTAssertEqual(app.stored.text.fixedSubtitles, app.subtitleBase)
        XCTAssertNotEqual(app.render.text.fixedSubtitles?.map(\.lines), app.subtitleBase.map(\.lines), "書き出しには直した字幕")

        // 前の動画の、残す所の映像の色・音の高さ(書き出し直すと前の動画のファイルは消える)。
        // 切った後の区間の真ん中(カットの重ね・最後のフェードアウトから離れた所)で比べる
        let cut = try XCTUnwrap(EditTrim.cut(r.plan, removing: [], from: d.start, to: d.end))
        let newTotal = d.end - d.start
        let probes = cut.pieces.map { $0.newStart + ($0.oldEnd - $0.oldStart) / 2 }
            .filter { $0 > 0.5 && $0 < newTotal - 1.6 }
        XCTAssertFalse(probes.isEmpty, "比べる所が無い(区間 \(cut.pieces))")
        let expectedSubs = EditTrim.map(r.subtitleBase, cut.pieces)
        var oldColor: [[Double]] = []
        var oldTone: [Double] = []
        for x in probes {
            oldColor.append(try await Self.meanRGB(r.outputURL, at: d.start + x))
            oldTone.append(try await Self.toneHz(r.outputURL, at: d.start + x))
        }

        model.rerender(id, .edits(app))
        XCTAssertTrue(model.isBusy)
        try await waitUntilIdle(model, timeout: 400)
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let t = try XCTUnwrap(model.result(id))
        print("VAE-TEST trim: \(r.duration) s -> \(t.duration) s (range \(d.start)–\(d.end)), segments " +
              "\(r.plan.segments.map(\.dur)) -> \(t.plan.segments.map(\.dur))")
        XCTAssertEqual(t.duration, d.end - d.start, accuracy: 0.05, "長さ = 終了 − 開始")
        XCTAssertEqual(t.plan.segments[0].start, r.plan.segments[0].start + d.start, accuracy: 0.002, "最初の区間の始まりが開始の分だけ後ろ")
        XCTAssertEqual(t.context?.music, false)
        XCTAssertEqual(t.context?.text.fixedSubtitles, t.subtitleBase)
        XCTAssertFalse(t.savedToPhotos)

        // 映像と音: 新しい x 秒 = 前の x + 開始 秒
        for (i, x) in probes.enumerated() {
            let col = try await Self.meanRGB(t.outputURL, at: x)
            let tone = try await Self.toneHz(t.outputURL, at: x)
            let diff = zip(col, oldColor[i]).map { abs($0 - $1) }.max() ?? 0
            print("VAE-TEST trim probe \(x) s: color \(oldColor[i]) -> \(col) (max diff \(diff)), tone \(oldTone[i]) -> \(tone) Hz")
            XCTAssertLessThan(diff, 14, "映像が \(x) 秒でずれている")
            XCTAssertEqual(tone, oldTone[i], accuracy: oldTone[i] * 0.12, "音が \(x) 秒でずれている")
        }
        print("VAE-TEST trim tones (a = 440Hz, b = 330Hz の合成の音を 0 を横切る回数で測った値): \(oldTone)")
        if oldTone.count >= 2 { XCTAssertNotEqual(oldTone.first ?? 0, oldTone.last ?? 0, accuracy: 40, "2 つの動画の音が見分けられない") }

        // 字幕: 開始の分だけ前へ。最初の字幕(0.5〜2.0 秒)は 0〜1 秒に縮み、2 つ目は直した文字。焼き込んだ字幕の時刻も同じ
        XCTAssertEqual(t.subtitleBase.count, expectedSubs.count)
        XCTAssertGreaterThanOrEqual(expectedSubs.count, 2, "\(expectedSubs.map(\.event.s))")
        if r.plan.segments[0].dur >= 2.0 {
            XCTAssertEqual(t.subtitleBase[0].s, 0, accuracy: 0.002)
            XCTAssertEqual(t.subtitleBase[0].e, 1.0, accuracy: 0.002)
        }
        for (i, e) in expectedSubs.enumerated() where i < t.subtitleBase.count {
            XCTAssertEqual(t.subtitleBase[i].s, e.event.s, accuracy: 0.002)
            XCTAssertEqual(t.subtitleBase[i].e, e.event.e, accuracy: 0.002)
            XCTAssertEqual(e.event.s, r.subtitleBase[e.old].s - d.start, accuracy: 0.6, "字幕は開始の分だけ前へ")
        }
        XCTAssertEqual(t.subtitleEvents.count, expectedSubs.count, "焼き込んだ字幕")
        let k = try XCTUnwrap(expectedSubs.firstIndex(where: { $0.old == 1 }), "2 つ目の字幕が残っていない")
        XCTAssertEqual(t.subtitleEvents[k].lines.joined(), "なおした")
        XCTAssertEqual(t.subtitleEvents[k].s, t.subtitleBase[k].s, accuracy: 0.002)
        XCTAssertEqual(t.subtitleEdits?.editedCount, 1, "直しが引き継がれる")
        XCTAssertTrue(t.subtitleEdits?.items[k].isEdited ?? false)
        model.reset()
    }

    // MARK: - 道具

    @MainActor
    func waitUntilIdle(_ model: EditorModel, timeout: Double) async throws {
        let t0 = Date()
        while model.isBusy {
            if Date().timeIntervalSince(t0) > timeout {
                XCTFail("時間内に終わらなかった(\(model.status))")
                return
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// コマの色の平均(R, G, B。0〜255)
    static func meanRGB(_ url: URL, at t: Double) async throws -> [Double] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        let px = try XCTUnwrap(MediaIO.rgba(cg))
        var sum = [0.0, 0.0, 0.0]
        let n = px.width * px.height
        for i in 0..<n {
            for c in 0..<3 { sum[c] += Double(px.bytes[i * 4 + c]) }
        }
        return sum.map { $0 / Double(max(1, n)) }
    }

    /// t 秒のまわり 0.2 秒の音の高さ(0 を横切る回数から。左の音)
    static func toneHz(_ url: URL, at t: Double) async throws -> Double {
        let sr = 48000
        let pcm = try await MediaIO.readPCM(asset: AVURLAsset(url: url), start: max(0, t - 0.1), duration: 0.2, sampleRate: sr, channels: 2)
        let x = try XCTUnwrap(pcm, "音声トラックが無い")
        let left = stride(from: 0, to: x.count, by: 2).map { x[$0] }
        var crossings = 0
        for i in 1..<left.count where (left[i - 1] < 0) != (left[i] < 0) { crossings += 1 }
        return Double(crossings) / 2 / (Double(left.count) / Double(sr))
    }
}
