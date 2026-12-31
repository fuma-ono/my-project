import XCTest
@testable import VAECore

/// 「AIに再編集を依頼」の文の読み替え(端末の中の決まり)と、読み替えた設定の効き目(2026-12-31)
final class ReeditRequestTests: XCTestCase {
    let t0 = 1_700_000_000.0

    // MARK: 読み替え

    func testPlaceholderExamplesAreUnderstood() {
        // 原画の欄の例「もう少し明るくしてください」「テロップを追加してください」
        let r = ReeditRequest.parse("もう少し明るくしてください\nテロップを追加してください")
        XCTAssertEqual(r.brightness, 1)
        XCTAssertEqual(r.subtitles, true)
        XCTAssertEqual(r.unknown, [])
        XCTAssertEqual(r.applied, ["明るさ +", "字幕あり"])
        XCTAssertFalse(r.isEmpty)
    }

    func testEachRule() {
        XCTAssertEqual(ReeditRequest.parse("暗くして").brightness, -1)
        XCTAssertEqual(ReeditRequest.parse("明るすぎるので抑えて").brightness, -1)
        XCTAssertEqual(ReeditRequest.parse("暗いので明るめに").brightness, 1)
        XCTAssertEqual(ReeditRequest.parse("もっと鮮やかに").vivid, 1)
        XCTAssertEqual(ReeditRequest.parse("落ち着いた色合いに").vivid, -1)
        XCTAssertEqual(ReeditRequest.parse("字幕を消して").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("テロップはいらない").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("字幕をつけて").subtitles, true)
        XCTAssertEqual(ReeditRequest.parse("日付を入れて").title, true)
        XCTAssertEqual(ReeditRequest.parse("タイトルなしで").title, false)
        XCTAssertEqual(ReeditRequest.parse("短くして").length, -1)
        XCTAssertEqual(ReeditRequest.parse("長すぎる").length, -1)
        XCTAssertEqual(ReeditRequest.parse("もう少し長めに").length, 1)
        XCTAssertEqual(ReeditRequest.parse("短すぎるので").length, 1)
        XCTAssertEqual(ReeditRequest.parse("30秒くらいに").seconds, 30)
        XCTAssertEqual(ReeditRequest.parse("１分にして").seconds, 60)              // 全角の数字
        XCTAssertEqual(ReeditRequest.parse("1分30秒").seconds, 90)
        XCTAssertEqual(ReeditRequest.parse("3秒").seconds, 8)                     // 8〜180 秒に収める
        XCTAssertEqual(ReeditRequest.parse("テンポよく").tempo, 1)
        XCTAssertEqual(ReeditRequest.parse("ゆっくり見せて").tempo, -1)
        XCTAssertEqual(ReeditRequest.parse("音楽なしで").music, .off)
        XCTAssertEqual(ReeditRequest.parse("BGMはいらない").music, .off)
        XCTAssertEqual(ReeditRequest.parse("ＢＧＭを静かな曲に").music, .calm)
        XCTAssertEqual(ReeditRequest.parse("静かにして").music, .calm)
        XCTAssertEqual(ReeditRequest.parse("BGMを入れて").music, .on)
        XCTAssertEqual(ReeditRequest.parse("縦にして").orientation, .portrait)
    }

    func testMusicWordsDoNotTurnIntoBrightnessOrColor() {
        // 「明るい曲」は音楽の雰囲気(明るさではない)。「落ち着いた曲」も色ではない
        let a = ReeditRequest.parse("明るい曲にして")
        XCTAssertEqual(a.music, .lively)
        XCTAssertEqual(a.brightness, 0)
        let b = ReeditRequest.parse("落ち着いた曲がいい")
        XCTAssertEqual(b.music, .calm)
        XCTAssertEqual(b.vivid, 0)
    }

    func testUnknownTextIsReportedNotGuessed() {
        // 読めない頼みは「反映できません」に出す(わかるふりをしない)
        let r = ReeditRequest.parse("犬をもっと映して、明るくして、テロップを大きくして")
        XCTAssertEqual(r.brightness, 1)
        XCTAssertNil(r.subtitles)                                               // 「大きく」は字幕のあり・なしではない
        XCTAssertEqual(r.unknown, ["犬をもっと映して", "テロップを大きくして"])
        // 何も読めない
        let n = ReeditRequest.parse("いい感じにしてほしい")
        XCTAssertTrue(n.isEmpty)
        XCTAssertEqual(n.unknown, ["いい感じにしてほしい"])
        // 頼みの言い回しだけは知らせない
        XCTAssertEqual(ReeditRequest.parse("よろしくお願いします").unknown, [])
        XCTAssertTrue(ReeditRequest.parse("").isEmpty)
        // 1 つの区切りの中で、読めた言葉の残りに別の頼みがある
        let p = ReeditRequest.parse("明るくして文字を大きく")
        XCTAssertEqual(p.brightness, 1)
        XCTAssertEqual(p.unknown, ["明るくして文字を大きく"])
    }

    func testLaterMentionWinsAndAppliedOrder() {
        let r = ReeditRequest.parse("明るくして。やっぱり暗くして。音楽なし、字幕なし、テンポよく、短めに")
        XCTAssertEqual(r.brightness, -1)
        XCTAssertEqual(r.applied, ["明るさ −", "字幕なし", "長さ 短め", "テンポ 速め", "音楽なし"])
    }

    func testTextIsCutAt200Characters() {
        let long = String(repeating: "あ", count: 300) + "、明るくして"
        XCTAssertEqual(ReeditRequest.parse(long).brightness, 0)                 // 200 字より後は読まない
        XCTAssertEqual(ReeditRequest.maxLength, 200)
    }

    func testNotApplicable() {
        let r = ReeditRequest.parse("字幕を付けて、日付を入れて")
        XCTAssertEqual(r.notApplicable(hasSpeech: false, portrait: true).count, 2)
        XCTAssertEqual(r.notApplicable(hasSpeech: true, portrait: false), [])
    }

    // MARK: 効き目

    func testColorGradeEffects() {
        let base = ColorGrade.standard
        XCTAssertEqual(base, ColorGrade(saturation: 1.08, contrast: 1.03, exposure: 0))
        let up = ReeditRequest.parse("明るく鮮やかに").grade(base)
        XCTAssertEqual(up.exposure, ColorGrade.exposureStep, accuracy: 1e-9)
        XCTAssertEqual(up.saturation, 1.08 * ColorGrade.vividUp, accuracy: 1e-9)
        let down = ReeditRequest.parse("暗めで、落ち着いた色に").grade(base)
        XCTAssertLessThan(down.exposure, 0)
        XCTAssertLessThan(down.saturation, base.saturation)
        XCTAssertEqual(ReeditRequest().grade(base), base)
        // エネルギッシュは前からの仕上げより鮮やか・強いコントラスト
        XCTAssertGreaterThan(EditStyle.energetic.grade.saturation, ColorGrade.standard.saturation)
        XCTAssertGreaterThan(EditStyle.energetic.grade.contrast, ColorGrade.standard.contrast)
        XCTAssertEqual(EditStyle.vlog.grade, .standard)
        XCTAssertEqual(EditStyle.cinema.grade, .standard)
        XCTAssertEqual(EditStyle.sns.grade, .standard)
    }

    func testSpecCarriesStyleGrade() {
        let clips = [TestClips.clip(idx: 0, seconds: 20, created: t0), TestClips.clip(idx: 1, seconds: 20, created: t0 + 60)]
        var plan = Planner.planWithMusic(clips, style: .energetic)
        XCTAssertEqual(plan.style, "energetic")
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: clips, short: 360)
        XCTAssertEqual(spec.grade, .energetic)
        XCTAssertGreaterThan(spec.width, spec.height)                           // 横
        XCTAssertTrue(spec.tails.allSatisfy { $0 == 0 })                         // ディゾルブなし
        var vplan = Planner.planWithMusic(clips, style: .vlog)
        XCTAssertEqual(RenderPlanner.makeSpec(plan: &vplan, clips: clips, short: 360).grade, .standard)
    }

    func testEnergeticHasShorterCutsAndBrightMusicThanNatural() {
        let clips = (0..<4).map { TestClips.clip(idx: $0, seconds: 24, sceneSec: 3, created: t0 + Double($0) * 60) }
        let vlog = Planner.planWithMusic(clips, style: .vlog)
        let energetic = Planner.planWithMusic(clips, style: .energetic)
        func meanCut(_ p: EditPlan) -> Double { p.segments.map(\.dur).reduce(0, +) / Double(max(1, p.segments.count)) }
        XCTAssertLessThan(meanCut(energetic), meanCut(vlog))
        XCTAssertTrue(energetic.segments.allSatisfy { $0.speech || $0.dur <= 3.5 + 0.6 }, "\(energetic.segments.map(\.dur))")
        XCTAssertEqual(energetic.mood, "bright")
        XCTAssertEqual(EditStyle.named("energetic"), .energetic)
        XCTAssertFalse(EditStyle.all.contains(.energetic))                      // 作る前の確認には出さない(パリティは 3 つのまま)
    }

    func testLengthAndTempoChangeThePlan() {
        let clips = (0..<5).map { TestClips.clip(idx: $0, seconds: 30, sceneSec: 3, created: t0 + Double($0) * 60) }
        let base = Planner.planForRequest(clips, ReeditRequest().planInputs(.vlog))
        // 依頼が無いときは planWithMusic と同じ
        let plain = Planner.planWithMusic(clips, style: .vlog)
        XCTAssertEqual(base.segments.map(\.start), plain.segments.map(\.start))
        XCTAssertEqual(base.targetSec, plain.targetSec)
        let short = Planner.planForRequest(clips, ReeditRequest.parse("短くして").planInputs(.vlog))
        XCTAssertLessThan(short.targetSec, base.targetSec)
        XCTAssertLessThan(short.totalSec, base.totalSec)
        let long = Planner.planForRequest(clips, ReeditRequest.parse("長くして").planInputs(.vlog))
        XCTAssertGreaterThan(long.targetSec, base.targetSec)
        let secs = Planner.planForRequest(clips, ReeditRequest.parse("20秒").planInputs(.vlog))
        XCTAssertEqual(secs.targetSec, 20, accuracy: 0.01)
        let fast = Planner.planForRequest(clips, ReeditRequest.parse("テンポよく").planInputs(.vlog))
        func meanCut(_ p: EditPlan) -> Double { p.segments.map(\.dur).reduce(0, +) / Double(max(1, p.segments.count)) }
        XCTAssertLessThan(meanCut(fast), meanCut(base))
        let slow = ReeditRequest.parse("ゆっくり").planInputs(.vlog).style
        XCTAssertGreaterThan(slow.secPerCut ?? 0, Planner.minSecPerCut)
        XCTAssertEqual(slow.id, "vlog")
    }

    func testMusicMoodAndOrientation() {
        let clips = [TestClips.clip(idx: 0, seconds: 20, created: t0), TestClips.clip(idx: 1, seconds: 20, created: t0 + 60)]
        XCTAssertEqual(Planner.planForRequest(clips, ReeditRequest.parse("静かな曲に").planInputs(.energetic)).mood, "calm")
        XCTAssertEqual(Planner.planForRequest(clips, ReeditRequest.parse("明るい曲で").planInputs(.cinema)).mood, "bright")
        XCTAssertEqual(ReeditRequest.parse("縦にして").resolvedStyle(.cinema), .sns)
        XCTAssertEqual(ReeditRequest.parse("横にして").resolvedStyle(.sns), .vlog)
        XCTAssertEqual(ReeditRequest.parse("横にして").resolvedStyle(.cinema), .cinema)
    }
}
