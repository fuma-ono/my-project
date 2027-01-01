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

    // MARK: 2027-01-01 QA(打ち消し・1 つの区切りの 2 つの項目・長さの言い方・絵文字・200 字・反映できる所だけ)

    func testNegationsAreNotReadBackwards() {
        // 打ち消した向きの頼みは、逆にも同じ向きにも変えず「反映できません」に出す
        for text in ["暗くしないで", "明るくしすぎないで", "派手にしないで", "縦にしないで", "短くしないで", "テンポを速くしないで", "暗くしてほしくない"] {
            let r = ReeditRequest.parse(text)
            XCTAssertTrue(r.isEmpty, "\(text): \(r.applied)")
            XCTAssertEqual(r.unknown, [text], text)
        }
        // あり・なしは打ち消しを逆に読む(「消さないで」= 残す)
        XCTAssertEqual(ReeditRequest.parse("字幕は消さないで").subtitles, true)
        XCTAssertEqual(ReeditRequest.parse("字幕を消さなくていい").subtitles, true)
        XCTAssertEqual(ReeditRequest.parse("字幕はいらない").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("字幕を入れないで").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("テロップは表示しないで").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("字幕を付けてほしくない").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("字幕は非表示に").subtitles, false)
        XCTAssertEqual(ReeditRequest.parse("BGMを止めないで").music, .on)
        XCTAssertEqual(ReeditRequest.parse("音楽は消したくない").music, .on)
        XCTAssertEqual(ReeditRequest.parse("日付は出さないで").title, false)
        // 打ち消しの区切りと、ほかの区切りは別に読む
        let m = ReeditRequest.parse("暗くしないで、テンポよく")
        XCTAssertEqual(m.tempo, 1)
        XCTAssertEqual(m.brightness, 0)
        XCTAssertEqual(m.unknown, ["暗くしないで"])
        XCTAssertEqual(ReeditRequest.parse("音楽を静かにしないで").music, nil)
    }

    func testTwoTopicsInOneClause() {
        // 前は区切りの中の最初の「いらない」が両方に効き、字幕も日付も逆になった
        let a = ReeditRequest.parse("字幕を入れて日付はいらない")
        XCTAssertEqual(a.subtitles, true)
        XCTAssertEqual(a.title, false)
        XCTAssertEqual(a.unknown, [])
        let b = ReeditRequest.parse("字幕はいらないけど日付は入れて")
        XCTAssertEqual(b.subtitles, false)
        XCTAssertEqual(b.title, true)
        let c = ReeditRequest.parse("字幕と日付はいらない")
        XCTAssertEqual(c.subtitles, false)
        XCTAssertEqual(c.title, false)
        let d = ReeditRequest.parse("字幕を付けて日付も")
        XCTAssertEqual(d.subtitles, true)
        XCTAssertEqual(d.title, true)
        let e = ReeditRequest.parse("明るい曲にして字幕は消して")
        XCTAssertEqual(e.music, .lively)
        XCTAssertEqual(e.subtitles, false)
        XCTAssertEqual(e.brightness, 0)
        XCTAssertEqual(ReeditRequest.parse("いらないのは字幕").subtitles, false)
        // 字幕は読めても、別の項目の読めない頼みは知らせる
        let f = ReeditRequest.parse("字幕を消してタイトルを大きく")
        XCTAssertEqual(f.subtitles, false)
        XCTAssertNil(f.title)
        XCTAssertEqual(f.unknown, ["字幕を消してタイトルを大きく"])
    }

    func testLengthWordings() {
        XCTAssertEqual(ReeditRequest.parse("1分半").seconds, 90)
        XCTAssertEqual(ReeditRequest.parse("1分半").applied, ["長さ 約1分30秒"])
        let dec = ReeditRequest.parse("1.5分くらい")                          // 「.」で区切らない
        XCTAssertEqual(dec.seconds, 90)
        XCTAssertEqual(dec.unknown, [])
        XCTAssertEqual(ReeditRequest.parse("３０秒").seconds, 30)
        XCTAssertEqual(ReeditRequest.parse("三十秒").seconds, 30)
        XCTAssertEqual(ReeditRequest.parse("一分で").seconds, 60)
        XCTAssertEqual(ReeditRequest.parse("百二十秒").seconds, 120)
        // 「十分」(じゅうぶん)・「3分の1」は長さではない(前は 3 分の動画にした)
        XCTAssertNil(ReeditRequest.parse("明るさは十分です").seconds)
        XCTAssertNil(ReeditRequest.parse("3分の1にして").seconds)
        // 範囲の外は収めて、そのことを知らせる
        let five = ReeditRequest.parse("5分")
        XCTAssertEqual(five.seconds, 180)
        XCTAssertEqual(five.requestedSeconds, 300)
        XCTAssertEqual(five.notApplicable(hasSpeech: true, portrait: false), ["長さ: 8秒〜3分の間で作ります（3分にします）"])
        XCTAssertEqual(ReeditRequest.parse("1分").notApplicable(hasSpeech: true, portrait: false), [])
    }

    func testEmojiAndScreenCount() {
        XCTAssertEqual(ReeditRequest.parse("明るくして🙏").unknown, [])
        XCTAssertEqual(ReeditRequest.parse("明るくして🙏").brightness, 1)
        XCTAssertEqual(ReeditRequest.parse("😊✨").unknown, [])
        XCTAssertEqual(ReeditRequest.parse("よろしくお願いします🙇‍♀️").unknown, [])
        // 200 字は画面の数え方(打った字)で切る。全角・半角をそろえて字が増えても、200 字の中の頼みは読む
        let wide = String(repeating: "㍻", count: 190) + "、明るくして"
        XCTAssertLessThanOrEqual(wide.count, ReeditRequest.maxLength)
        XCTAssertEqual(ReeditRequest.parse(wide).brightness, 1)
    }

    func testApplicableDropsWhatThisVideoCannotDo() {
        let r = ReeditRequest.parse("字幕を付けて、日付を入れて、明るく")
        // 会話が無い・縦: 字幕あり・日付ありは外し、理由を出す
        let portrait = ReeditTarget(hasSpeech: false, portrait: true)
        XCTAssertEqual(r.applicable(portrait).applied, ["明るさ +"])
        XCTAssertEqual(r.notApplicable(portrait).count, 2)
        // 字幕をオフにして作った動画は、そう言う
        let off = ReeditTarget(hasSpeech: false, recognized: false, portrait: false)
        XCTAssertTrue(r.notApplicable(off).contains { $0.contains("字幕をオフにして作った") }, "\(r.notApplicable(off))")
        // 日付のタイトルの無いスタイル(エネルギッシュ)・撮影日のわからない動画
        var clip = TestClips.clip(idx: 0, seconds: 20, created: t0)
        XCTAssertFalse(ReeditTarget(clips: [clip], style: .vlog, hasSpeech: true, recognized: true).hasDate)
        clip.captureDate = "2026-12-24T10:00:00+09:00"
        let energetic = ReeditTarget(clips: [clip], style: .energetic, hasSpeech: true, recognized: true)
        XCTAssertFalse(energetic.titleStyle)
        XCTAssertTrue(energetic.hasDate)
        XCTAssertEqual(r.applicable(energetic).applied, ["明るさ +", "字幕あり"])
        XCTAssertEqual(r.notApplicable(energetic), ["日付: このスタイルには日付のタイトルを入れません"])
        let vlog = ReeditTarget(clips: [clip], style: .vlog, hasSpeech: true, recognized: true)
        XCTAssertEqual(r.applicable(vlog), r)
        XCTAssertEqual(r.notApplicable(vlog), [])
        var noDate = clip
        noDate.captureDate = nil
        XCTAssertEqual(r.notApplicable(ReeditTarget(clips: [noDate], style: .cinema, hasSpeech: true, recognized: true)),
                       ["日付: 撮影日のわかる動画がありません"])
        // 「なし」はいつでも反映できる
        XCTAssertEqual(ReeditRequest.parse("字幕なし、日付なし").applicable(portrait).applied, ["字幕なし", "日付なし"])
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
