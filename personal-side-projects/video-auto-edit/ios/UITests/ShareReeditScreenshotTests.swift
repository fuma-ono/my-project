import UIKit
import XCTest

/// オーナーの原画の「シェアする」(EditB-owner-mock.jpeg)・「AIに再編集を依頼」(Reedit-owner-mock.png)の画面(2026-12-31)。
/// CI の screenshots ジョブで撮る(iPhone 6.9 インチは test01・test02、iPad は testIPad)。原画と重ねて比べる画像:
/// 14_share(保存の前)・15_reedit(何も書いていない)。ほかに保存した後・TikTok の行・文を書いた後・依頼した後・大きな文字・iPad
final class ShareReeditScreenshotTests: VAEUITestCase {
    @MainActor
    func openShare(_ app: XCUIApplication) {
        let row = app.buttons["shareButton"]
        require(row, timeout: 10, "シェアするの行が無い")
        if !row.isHittable { app.swipeUp(); sleep(1) }
        row.tap()
        // 押した操作が届かないことがある(0702065 の CI の iPad で 1 回。できあがりが出た直後、画面は押す前のまま)。出なければ、もう一度だけ押す
        if !app.staticTexts["shareTitle"].waitForExistence(timeout: 15), row.exists {
            print("VAE-HOOK shareButton tap did not land, tapping again")
            row.tap()
        }
        require(app.staticTexts["shareTitle"], timeout: 15, "シェアするの画面が出ない")
        sleep(2)
    }

    @MainActor
    func backToResult(_ app: XCUIApplication, from id: String, title: String = "できあがり") {
        app.buttons[id].tap()
        XCTAssertTrue(resultTitle(app, title).waitForExistence(timeout: 15), "できあがりに戻らない")
        sleep(1)
    }

    /// iPhone: シェアする(保存の前・保存した後・TikTok → 共有の画面)、AIに再編集を依頼(何も書いていない・文を書いた後)→ 依頼 → ゆったりのできあがり
    @MainActor
    func test01_ShareAndReedit() throws {
        try XCTSkipIf(isPad, "iPad は testIPad")
        let app = launch(["-VAEDemoSubtitles", "-VAEFullResolution", "-VAEReeditDemoText"])
        openSamples(app)
        startEditing(app)
        waitForResult(app)

        // シェアする
        openShare(app)
        snap("14_share")
        for id in ["shareBack", "shareHome", "shareSaveButton", "share-instagram", "share-tiktok", "share-youtube", "shareOther", "shareGoHome"] {
            XCTAssertTrue(app.buttons[id].exists, "\(id) が無い")
        }
        app.buttons["shareSaveButton"].tap()
        allowSystemAlert(timeout: 3)
        require(app.descendants(matching: .any)["shareSavedLabel"], timeout: 90, "写真に保存できない")
        sleep(1)
        snap("14_share_saved")
        backToResult(app, from: "shareBack")

        // AIに再編集を依頼(Vlog の動画では原画どおり左のゆったりが選んである)
        openRestyle(app)
        sleep(2)
        snap("15_reedit")
        let cinema = app.buttons["remake-cinema"]
        XCTAssertTrue(cinema.exists, "ゆったりのカードが無い")
        XCTAssertTrue(cinema.isSelected, "ゆったりが選ばれていない")
        XCTAssertTrue(app.buttons["remake-vlog"].exists && app.buttons["remake-energetic"].exists)
        XCTAssertTrue(app.buttons["reeditSubmit"].isEnabled)
        // 文の欄を押すと、見本の依頼が入る(-VAEReeditDemoText)。読み替えた内容と、反映できない所が出る
        let box = app.descendants(matching: .any)["reeditText"]
        require(box, timeout: 5, "文の欄が無い")
        box.tap()
        require(app.descendants(matching: .any)["reeditSummary"], timeout: 10, "反映する内容が出ない")
        let done = app.buttons["完了"]
        if done.waitForExistence(timeout: 3) { done.tap() }
        sleep(2)
        let applied = app.descendants(matching: .any)["reeditApplied"]
        XCTAssertTrue(applied.exists, "反映する内容が無い")
        print("VAE-HOOK reedit applied: \(applied.label)")
        XCTAssertTrue(app.descendants(matching: .any)["reeditNotApplied"].exists, "反映できない所が無い")
        snap("15_reedit_typed")
        let submit = app.buttons["reeditSubmit"]
        if !submit.isHittable { app.swipeUp(); sleep(1) }
        snap("15_reedit_typed_scrolled")
        submit.tap()
        waitForResult(app, title: "ゆったり")
        snap("15_reedit_result")

        // できあがり → シェアする → TikTok(写真に保存して、共有の画面)
        backToResult(app, from: "resultBack")
        openShare(app)
        app.buttons["share-tiktok"].tap()
        allowSystemAlert(timeout: 3)
        // 知らせは 0.7 秒の後に共有の画面の下に隠れる(読み上げの木からも外れる)ので、出たかをログに残すだけにする(文はユニットテストで確かめる)
        let note = app.descendants(matching: .any)["shareNote"]
        print("VAE-HOOK share note seen=\(note.waitForExistence(timeout: 10)) label=\(note.exists ? note.label : "-")")
        sleep(3)
        snap("14_share_tiktok")
    }

    /// とても大きな文字: シェアする・AIに再編集を依頼(上と下)
    @MainActor
    func test02_LargeText() throws {
        try XCTSkipIf(isPad, "iPad は testIPad")
        let app = launch(["-VAELargeText", "-VAEDemoSubtitles", "-VAEFullResolution"])
        openSamples(app)
        startEditing(app)
        waitForResult(app)
        openShare(app)
        snap("14_share_ax")
        app.swipeUp()
        sleep(1)
        snap("14_share_ax_scrolled")
        app.swipeDown()
        sleep(1)
        backToResult(app, from: "shareBack")
        openRestyle(app)
        sleep(2)
        snap("15_reedit_ax")
        app.swipeUp()
        sleep(1)
        app.swipeUp()
        sleep(1)
        snap("15_reedit_ax_scrolled")
        XCTAssertTrue(app.buttons["reeditSubmit"].exists)
    }

    /// iPad の縦: シェアする・AIに再編集を依頼
    @MainActor
    func testIPad() throws {
        try XCTSkipUnless(isPad, "iPad だけ")
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["-VAEDemoSubtitles", "-VAEFullResolution"])
        openSamples(app)
        startEditing(app)
        waitForResult(app)
        openShare(app)
        snap("14_share_portrait")
        backToResult(app, from: "shareBack")
        openRestyle(app)
        sleep(2)
        snap("15_reedit_portrait")
    }
}
