import AVFoundation
import VAECore
import XCTest
@testable import AIVideoEdit

/// 実機の前の QA(2027-01-01): オーナーの原画から作った 4 つの画面(できあがり・動画を編集する・シェアする・AIに再編集を依頼)を
/// 組み合わせて使ったときの不具合の直しを確かめる(IOS_APP.md「4 つの画面の実機の前の QA」)
final class NewScreensQATests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-qa4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    @MainActor
    func waitFor(timeout: Double, _ what: String, _ ok: @escaping @MainActor () -> Bool) async throws {
        let t0 = Date()
        while !ok() {
            if Date().timeIntervalSince(t0) > timeout { XCTFail("\(what) にならない"); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    // MARK: シェアする

    /// 知らせの文は本当の理由を言う。前は写真に保存できなかった・写真の目印が無いときも「Instagramが見つかりません」と出た
    func testShareNotesTellTheRealReason() {
        let failed = SocialShare.outcome(.instagram, saved: false, localID: nil) { _ in true }
        XCTAssertEqual(failed.plan, .shareSheet)
        XCTAssertEqual(failed.note, "写真に保存できなかったので、共有の画面を開きます")
        let noID = SocialShare.outcome(.instagram, saved: true, localID: nil) { _ in true }
        XCTAssertEqual(noID.plan, .shareSheet)
        XCTAssertEqual(noID.note, "写真に保存しました。共有の画面で「Instagram」を選んでください")
        let missing = SocialShare.outcome(.instagram, saved: true, localID: "A/L0/001") { _ in false }
        XCTAssertEqual(missing.plan, .shareSheet)
        XCTAssertEqual(missing.note, "写真に保存しました。共有の画面を開きます（Instagramが見つかりません）")
        let ok = SocialShare.outcome(.instagram, saved: true, localID: "A/L0/001") { _ in true }
        XCTAssertEqual(ok.plan, .openApp(SocialShare.instagramURL(localID: "A/L0/001")!))
        XCTAssertEqual(ok.note, "写真に保存しました。Instagramを開きます")
        // 保存できなかったときは、前に残っていた目印(書き出し直す前の動画のもの)を使わない
        XCTAssertEqual(SocialShare.outcome(.instagram, saved: false, localID: "OLD/L0/001") { _ in true }.plan, .shareSheet)
        XCTAssertEqual(SocialShare.outcome(.tiktok, saved: false, localID: nil) { _ in true }.note,
                       "写真に保存できなかったので、共有の画面を開きます")
        XCTAssertEqual(SocialShare.outcome(.youtube, saved: true, localID: "A") { _ in true }.note,
                       "写真に保存しました。共有の画面で「YouTube」を選んでください")
    }

    // MARK: 動画を編集する

    static func result(_ durs: [Double], size: CGSize = CGSize(width: 1920, height: 1080)) throws -> EditResult {
        let plan = try EditTrimTests.plan(durs)
        return EditResult(outputURL: URL(fileURLWithPath: "/tmp/none.mp4"), plan: plan, outputSize: size,
                          duration: durs.reduce(0, +), styleID: "vlog", subtitleBase: [], subtitleEvents: [], baseNotes: [])
    }

    /// 「編集を完了する」は残る長さが 1 秒以上のときだけ(前は 0.05 秒まで押せて、間の場面を外すと 0.1 秒の動画ができた)
    func testFinishNeedsOneSecondLeft() throws {
        let r = try Self.result([4, 5, 5])
        var d = EditDraft(result: r, baseShortSide: 1080)
        XCTAssertTrue(EditTrim.canFinish(r, d))
        d.removedScenes = [0]
        d.start = 3.0
        d.end = 4.5                                                    // 残るのは 2 つ目の場面の 0.5 秒だけ
        XCTAssertEqual(EditTrim.length(r.plan, removing: d.removedScenes, from: d.start, to: d.end), 0.5, accuracy: 1e-9)
        XCTAssertFalse(EditTrim.canFinish(r, d))
        d.end = 5.0
        XCTAssertTrue(EditTrim.canFinish(r, d))
        d.start = 0.5
        d.end = 3.5                                                    // 外した場面の中だけ = 何も残らない
        XCTAssertFalse(EditTrim.canFinish(r, d))
        // 元が 1 秒より短い動画は、切らなければ完了できる
        let tiny = try Self.result([0.8])
        XCTAssertTrue(EditTrim.canFinish(tiny, EditDraft(result: tiny, baseShortSide: 1080)))
        XCTAssertFalse(EditTrim.tooShortMessage.isEmpty)
    }

    /// 縦の動画(SNS用)は、横のカードで切り抜かずに収める(前は上下の 7 割が見えず、切り取りを確かめられなかった)
    func testPortraitVideoIsNotCroppedInTheEditCard() {
        XCTAssertEqual(EditTrim.previewGravity(CGSize(width: 1080, height: 1920)), .resizeAspect)
        XCTAssertEqual(EditTrim.previewGravity(CGSize(width: 1920, height: 1080)), .resizeAspectFill)
    }

    // MARK: AIに再編集を依頼

    /// 依頼した長さにできなかったときの知らせ(依頼どおりに見せかけない)
    func testRequestedLengthNote() {
        let minute = ReeditRequest.parse("1分にして")
        XCTAssertEqual(EditorModel.requestedLengthNote(minute, duration: 40),
                       "依頼の長さ（約1分）にするには使える場面が足りず、40秒になりました")
        XCTAssertNil(EditorModel.requestedLengthNote(minute, duration: 57))
        XCTAssertNil(EditorModel.requestedLengthNote(ReeditRequest.parse("短くして"), duration: 5))
    }

    /// 反映できない所は「反映する内容」にも、できあがりの記録にも入れない。動画を編集するで選んだ音楽の雰囲気は引き継ぐ。
    /// 依頼なしで選んだスタイルは、依頼つきで作ったものがあっても、依頼なしのものを 1 本だけ作って、次からはそれを出す
    @MainActor
    func testReeditAppliesOnlyWhatItCanKeepsMoodAndReusesPlainVersions() async throws {
        executionTimeAllowance = 900
        var first = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        first.context.moodOverride = "calm"                           // 動画を編集するの音楽で「おだやか」を選んだ
        let model = EditorModel()
        model.path = [.prepare]
        let id = model.present(first)
        // 字幕をオフにして作った動画・日付のタイトルの無いエネルギッシュ
        let req = ReeditRequest.parse("字幕を付けて、日付を入れて、明るくして、1分に")
        XCTAssertEqual(model.reeditApplicable(req, for: id, style: .energetic).applied, ["明るさ +", "長さ 約1分"])
        let na = model.reeditNotApplicable(req, for: id, style: .energetic)
        XCTAssertTrue(na.contains { $0.hasPrefix("字幕:") && $0.contains("字幕をオフにして作った") }, "\(na)")
        XCTAssertTrue(na.contains { $0 == "日付: このスタイルには日付のタイトルを入れません" }, "\(na)")
        model.makeReeditVersion(of: id, style: .energetic, request: req, name: "エネルギッシュ")
        try await waitFor(timeout: 300, "1 本目の書き出しが終わる") { !model.isBusy }
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        let e = try XCTUnwrap(model.results.last)
        XCTAssertEqual(e.parentID, id)
        XCTAssertEqual(e.reeditApplied, ["明るさ +", "長さ 約1分"], "反映できない字幕あり・日付ありを記録しない")
        XCTAssertEqual(e.plan.mood, "calm", "選んだ音楽の雰囲気が AI の雰囲気に戻った")
        XCTAssertTrue(e.notes.contains { $0.hasPrefix("依頼の長さ（約1分）にするには") }, "\(e.notes)")

        // 依頼なしのエネルギッシュ: 依頼つきのものはあるが、依頼なしは無いので作る
        model.makeReeditVersion(of: id, style: .energetic, request: ReeditRequest(), name: "エネルギッシュ")
        XCTAssertTrue(model.isBusy, "依頼なしのエネルギッシュを作らない")
        try await waitFor(timeout: 300, "2 本目の書き出しが終わる") { !model.isBusy }
        XCTAssertEqual(model.results.count, 3)
        let plain = try XCTUnwrap(model.results.last)
        XCTAssertEqual(plain.reeditApplied, [])
        XCTAssertEqual(model.plainVersion(of: id, style: "energetic"), plain.id)
        // もう一度: 作り直さずに出す(前はそのたびに作り直して増えた)
        model.makeReeditVersion(of: id, style: .energetic, request: ReeditRequest(), name: "エネルギッシュ")
        XCTAssertFalse(model.isBusy, "依頼なしのエネルギッシュを作り直した")
        XCTAssertEqual(model.results.count, 3)
        XCTAssertEqual(model.path, [.prepare, .result(id), .result(plain.id)])
        // 反映できる所の無い依頼(字幕をオフにして作った動画の「字幕を付けて」だけ)は、依頼なしと同じ
        model.makeReeditVersion(of: id, style: .energetic, request: ReeditRequest.parse("字幕を付けて"), name: "エネルギッシュ")
        XCTAssertFalse(model.isBusy, "反映できない依頼だけで作り直した")
        XCTAssertEqual(model.results.count, 3)
        model.reset()
    }
}
