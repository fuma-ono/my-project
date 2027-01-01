import UIKit
import XCTest

/// 小さな iPhone・大きな文字での並び方(CI の layout ジョブだけで動かす。App Store のスクリーンショットのジョブでは動かさない)。
/// 画面は 6.9 インチの原画の寸法を幅で縮めて描いているので、SE(375×667)・mini(375×812)・16e(390×844)・Plus(430×932)と、
/// 大きな文字(xxxLarge・AX3。CI が環境変数 VAE_TEXT_SIZE で選ぶ)で、主ボタンが画面の外に出ないか・重ならないか・押す所が 44pt あるかを確かめ、
/// 画面を撮る(VAE_SCREENSHOT_DIR。CI が端末・文字の大きさごとのフォルダを渡す)。
///
/// 確かめること(標準の文字の大きさ):
/// - ホーム: 「動画を選ぶ」「サンプルで試す」がスクロールしないで画面の中にあり、押せて、44pt 以上。上の行・見出し・下の文・ボタン・鍵の行が重ならない
/// - 作る前の確認: 下に付いた「1本にまとめる」がいつも画面の中(スクロールしても)。戻る・変更・スタイル・詳細設定が 44pt 以上で、重ならない
/// - 処理中: 「中止」が画面の中・44pt 以上
/// - できあがり: 「写真に保存」「編集する」・ホームの印(doneButton)・‹ が押せる。行・ヒントのカードが 44pt 以上(できあがりは縦にスクロールする画面なので、保存はスクロールして届けばよい)
/// 大きな文字では、画面がスクロールすることを許し、主ボタンが押せること(スクロールして届く)・44pt 以上を確かめる
final class DeviceLayoutTests: VAEUITestCase {
    /// CI が選んだ文字の大きさ(無ければ標準)
    private var textSize: String { ProcessInfo.processInfo.environment["VAE_TEXT_SIZE"] ?? "" }
    private var largeText: Bool { !textSize.isEmpty }

    override func setUp() {
        // 1 つの確かめが失敗しても、残りの画面を撮り、ほかの確かめも続ける(並び方の問題を 1 回の CI で全部見るため)
        continueAfterFailure = true
    }

    /// 画面(アプリの窓)の大きさ
    @MainActor
    private func window(_ app: XCUIApplication) -> CGRect {
        let w = app.windows.firstMatch
        if let s = peek(w), !s.frame.isEmpty { return s.frame }
        return app.frame
    }

    /// 上下の安全な領域の目安(状態の表示・ホームのバー)。ホームボタンのある iPhone(縦 667)は上 20・下 0、ほかは上 44・下 20
    @MainActor
    private func insets(_ app: XCUIApplication) -> (top: CGFloat, bottom: CGFloat) {
        let w = window(app)
        let tall = max(w.width, w.height) >= 800
        return tall ? (44, 20) : (20, 0)
    }

    /// 要素がスクロールしないで画面の中(上下の安全な領域の内側)に全部見えていて、押せて、押す所が 44pt 以上
    @MainActor
    private func assertOnScreen(_ el: XCUIElement, _ app: XCUIApplication, _ what: String,
                                minTap: CGFloat = 44, file: StaticString = #filePath, line: UInt = #line) {
        guard let s = peek(el) else {
            XCTFail("\(what) が無い", file: file, line: line)
            return
        }
        let w = window(app), ins = insets(app)
        let safe = CGRect(x: w.minX, y: w.minY + ins.top, width: w.width, height: w.height - ins.top - ins.bottom)
        let f = s.frame
        print("VAE-LAYOUT \(what) frame=\(f) window=\(w) safe=\(safe)")
        XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(f),
                      "\(what) が画面の安全な領域の外にはみ出す(\(f)、安全な領域 \(safe))", file: file, line: line)
        XCTAssertTrue(el.isHittable, "\(what) が押せない", file: file, line: line)
        if minTap > 0 {
            XCTAssertGreaterThanOrEqual(f.height, minTap - 0.5, "\(what) の押す所の高さが \(minTap)pt より小さい(\(f.height))", file: file, line: line)
            XCTAssertGreaterThanOrEqual(f.width, minTap - 0.5, "\(what) の押す所の幅が \(minTap)pt より小さい(\(f.width))", file: file, line: line)
        }
    }

    /// 押す所が 44pt 以上(画面の中にあるかは問わない。スクロールの中の物)
    @MainActor
    private func assertTapSize(_ el: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let s = peek(el) else {
            XCTFail("\(what) が無い", file: file, line: line)
            return
        }
        print("VAE-LAYOUT \(what) frame=\(s.frame)")
        XCTAssertGreaterThanOrEqual(s.frame.height, 43.5, "\(what) の押す所の高さが 44pt より小さい(\(s.frame.height))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.frame.width, 43.5, "\(what) の押す所の幅が 44pt より小さい(\(s.frame.width))", file: file, line: line)
    }

    /// 要素どうしが重ならない(1pt より大きく重なれば失敗)。無い要素は飛ばす
    @MainActor
    private func assertNoOverlap(_ items: [(String, XCUIElement)], file: StaticString = #filePath, line: UInt = #line) {
        let frames = items.compactMap { name, el -> (String, CGRect)? in
            guard let s = peek(el), !s.frame.isEmpty else { return nil }
            return (name, s.frame)
        }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let r = frames[i].1.intersection(frames[j].1)
                if !r.isNull && r.width > 1 && r.height > 1 {
                    XCTFail("\(frames[i].0) と \(frames[j].0) が重なる(\(frames[i].1) / \(frames[j].1))", file: file, line: line)
                }
            }
        }
    }

    /// 起動(文字の大きさは CI の VAE_TEXT_SIZE。launch が -VAETypeSize で渡す)
    @MainActor
    private func start(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(extra)
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        sleep(1)
        return app
    }

    /// シートを閉じる(上の帯のボタン)
    @MainActor
    private func closeSheet(_ app: XCUIApplication, bar: String, button: String) {
        let nav = app.navigationBars[bar]
        XCTAssertTrue(nav.waitForExistence(timeout: 10), "\(bar) が出ない")
        // 押した操作が届かないことがある(シートの出る動きの途中など)ので、閉じなければもう一度押す。破棄の確認が出れば破棄する
        for _ in 1...3 {
            if let b = peek(nav.buttons[button]), b.isEnabled { nav.buttons[button].tap() }
            let discard = app.buttons["破棄する"]
            if discard.waitForExistence(timeout: 2) { discard.tap() }
            if nav.waitForNonExistence(timeout: 6) { break }
        }
        XCTAssertFalse(nav.exists, "\(bar) が閉じない")
        sleep(1)
    }

    // MARK: - 主な流れ(ホーム → このアプリについて → 作る前の確認 → 詳細設定 → 処理中 → できあがり → シート → SNS 用)

    @MainActor
    func testA_MainFlow() throws {
        try XCTSkipIf(isPad, "iPhone だけ")
        let app = start(["-VAEDemoSubtitles"])

        // A ホーム
        snap("L01_home")
        let pick = app.buttons["pickVideos"], samples = app.buttons["trySamples"]
        // 標準の文字では見出しの下に、大きな文字では画面の下に付けて、どちらもスクロールしないで押せる
        assertOnScreen(pick, app, "ホームの「動画を選ぶ」")
        assertOnScreen(samples, app, "ホームの「サンプルで試す」")
        assertOnScreen(app.buttons["aboutButton"], app, "このアプリについて(丸)")
        assertNoOverlap([("動画を選ぶ", pick), ("サンプルで試す", samples), ("このアプリについて", app.buttons["aboutButton"])])
        if !largeText {
            // 大きな文字では、下に付けたボタンの後ろを中身がスクロールする(重なりは見ない)
            assertNoOverlap([("Clipwrap", app.staticTexts["appTitle"]), ("このアプリについて", app.buttons["aboutButton"]),
                             ("見出し", app.staticTexts["撮った動画を、選ぶだけで1本に"]),
                             ("下の文", app.staticTexts["AIが良い場面を選んで、音楽と字幕をつけます"]),
                             ("動画を選ぶ", pick), ("サンプルで試す", samples),
                             ("鍵の行", app.descendants(matching: .any)["privacyCaption"])])
        }
        if largeText {
            app.swipeUp()
            sleep(1)
            snap("L01_home_scrolled")
            app.swipeDown()
            sleep(1)
        }

        // このアプリについて
        app.buttons["aboutButton"].tap()
        // 押した操作が届かないことがある(5479b2d の CI の 16e で 1 回。画面はホームのまま)。出なければ、もう一度だけ押す
        if !app.navigationBars["このアプリについて"].waitForExistence(timeout: 10) {
            print("VAE-LAYOUT aboutButton tap did not land, tapping again")
            app.buttons["aboutButton"].tap()
        }
        XCTAssertTrue(app.navigationBars["このアプリについて"].waitForExistence(timeout: 10), "このアプリについてが出ない")
        sleep(2)
        snap("L10_about")
        app.swipeUp()
        sleep(1)
        snap("L10_about_scrolled")
        closeSheet(app, bar: "このアプリについて", button: "閉じる")

        // B 作る前の確認(サンプル)
        openSamples(app)
        snap("L02_prepare")
        let startButton = app.buttons["startEdit"]
        assertOnScreen(startButton, app, "作る前の確認の「1本にまとめる」")
        assertOnScreen(app.buttons["backButton"], app, "戻る")
        assertTapSize(app.buttons["repick"], "変更")
        for id in ["style-vlog", "style-sns", "style-cinema"] { assertTapSize(app.buttons[id], id) }
        assertTapSize(app.buttons["detailsDisclosure"], "詳細設定")
        assertNoOverlap([("戻る", app.buttons["backButton"]), ("見出し", app.staticTexts["prepareTitle"]),
                         ("動画のまとめ", app.staticTexts["clipSummary"]), ("変更", app.buttons["repick"])])
        assertNoOverlap([("Vlog", app.buttons["style-vlog"]), ("SNS", app.buttons["style-sns"]),
                         ("ゆったり", app.buttons["style-cinema"]), ("詳細設定", app.buttons["detailsDisclosure"])])
        // 下に付いた「1本にまとめる」と、その上の鍵の行は重ならない
        assertNoOverlap([("1本にまとめる", startButton), ("下の注意", app.staticTexts["bottomCaption"])])
        app.swipeUp()
        sleep(1)
        snap("L02_prepare_scrolled")
        assertOnScreen(startButton, app, "スクロールした後の「1本にまとめる」")
        // 詳細設定を開く(スクロールの下の方)
        let details = app.buttons["detailsDisclosure"]
        if !details.isHittable { app.swipeUp(); sleep(1) }
        details.tap()
        sleep(1)
        app.swipeUp()
        sleep(1)
        snap("L03_details_open")
        app.swipeUp()
        sleep(1)
        snap("L03_details_open_bottom")
        assertOnScreen(startButton, app, "詳細設定を開いた後の「1本にまとめる」")
        // 切り替え(システムのスイッチ): 読み上げの要素の枠は文字とスイッチの大きさ(28〜38pt)で、行の高さ(44pt にした)にはならない。
        // そのため、押せることと、行の間(上の行の上から次の行の上まで)が 44pt 以上あることを確かめる
        let subs = app.switches["subtitlesToggle"], title = app.switches["titleToggle"]
        if let a = peek(subs), let b = peek(title) {
            print("VAE-LAYOUT toggles \(a.frame) / \(b.frame)")
            XCTAssertGreaterThanOrEqual(b.frame.minY - a.frame.minY, 43.5, "詳細設定の切り替えの行の間が 44pt より狭い")
            XCTAssertGreaterThanOrEqual(a.frame.width, 44)
            XCTAssertTrue(subs.isHittable && title.isHittable, "詳細設定の切り替えが押せない")
        }
        details.tap()                                           // 閉じる
        sleep(1)
        app.swipeDown()
        app.swipeDown()
        sleep(1)

        // C 処理中
        startEditing(app)
        waitForWorking(app)
        sleep(2)
        snap("L04_working")
        assertOnScreen(app.buttons["cancelEdit"], app, "処理中の「中止」")

        // D できあがり(Vlog)
        waitForResult(app)
        snap("L05_result_vlog")
        assertOnScreen(app.buttons["doneButton"], app, "完了", minTap: 0)
        let save = app.buttons["saveButton"]
        if !save.isHittable { app.swipeUp(); sleep(1) }
        assertOnScreen(save, app, "写真に保存")
        assertTapSize(app.buttons["editButton"], "編集する")
        assertOnScreen(app.buttons["resultBack"], app, "戻る", minTap: 44)
        app.swipeUp()
        sleep(1)
        snap("L05_result_vlog_scrolled")
        for id in ["restyleRow", "editVideoRow", "shareButton", "saveStill"] { assertTapSize(app.buttons[id], id) }
        app.swipeDown()
        sleep(1)

        // 動画を編集する(2026-12-31、オーナーの原画): 押す所 44pt・「編集を完了する」が画面の中・タブ・取っ手
        openEditScreen(app)
        sleep(2)
        snap("L06_edit_video")
        for id in ["editBack", "editReset", "editTab-cut", "editTab-subtitles", "musicButton", "editTab-other",
                   "editPlay", "editFullscreen", "editPreview"] { assertTapSize(app.buttons[id], id) }
        assertTapSize(app.descendants(matching: .any)["trimStart"], "開始の取っ手")
        assertTapSize(app.descendants(matching: .any)["trimEnd"], "終了の取っ手")
        assertOnScreen(app.buttons["finishEdit"], app, "編集を完了する")
        assertNoOverlap([("戻る", app.buttons["editBack"]), ("名前", app.staticTexts["editVideoTitle"]), ("リセット", app.buttons["editReset"])])
        assertNoOverlap([("カット", app.buttons["editTab-cut"]), ("字幕", app.buttons["editTab-subtitles"]),
                         ("音楽", app.buttons["musicButton"]), ("その他", app.buttons["editTab-other"])])
        let bgm = app.buttons["bgmRow"]
        if !bgm.isHittable { app.swipeUp(); sleep(1); snap("L06_edit_video_scrolled") }
        assertTapSize(bgm, "BGMを追加する")
        app.swipeDown()
        sleep(1)

        openEditTool(app, "scenesButton", bar: "AIが選んだ場面")
        sleep(4)
        snap("L07_scenes")
        let removeScene = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'removeScene-'")).firstMatch
        if removeScene.exists { assertTapSize(removeScene, "外す") }
        closeSheet(app, bar: "AIが選んだ場面", button: "キャンセル")
        snap("L06_edit_other")

        openEditTool(app, "musicButton", bar: "音楽")
        sleep(1)
        snap("L08_music")
        for id in ["musicAuto", "musicOff", "music-bright", "music-calm", "music-emotional"] { assertTapSize(app.buttons[id], id) }

        openEditTool(app, "editSubtitles", bar: "字幕を直す")
        sleep(2)
        snap("L09_subtitle_edit")
        let removeSubtitle = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'removeSubtitle-'")).firstMatch
        if removeSubtitle.exists { assertTapSize(removeSubtitle, "字幕を消す") }
        closeSheet(app, bar: "字幕を直す", button: "キャンセル")
        closeEditScreen(app)

        // SNS 用(縦): AIに再編集を依頼 → 別のスタイル
        openRestyle(app)
        sleep(1)
        snap("L06_restyle")
        let sns = app.buttons["makeSNS"]
        XCTAssertTrue(sns.waitForExistence(timeout: 10), "SNS用（縦）が無い")
        if !sns.isHittable { app.swipeUp(); sleep(1) }
        assertTapSize(sns, "SNS用（縦）")
        sns.tap()
        waitForResult(app, title: "SNS用（縦）")
        snap("L05_result_sns")
        let saveSNS = app.buttons["saveButton"]
        if !saveSNS.isHittable { app.swipeUp(); sleep(1); snap("L05_result_sns_scrolled") }
        assertOnScreen(saveSNS, app, "SNS 用の「写真に保存」")
    }

    // MARK: - エラーのカード(使える動画が無い)

    @MainActor
    func testB_ErrorCard() throws {
        try XCTSkipIf(isPad, "iPhone だけ")
        let app = start(["-VAETooShortSamples"])
        openSamples(app)
        app.buttons["startEdit"].tap()
        XCTAssertTrue(app.staticTexts["この動画からは作れませんでした"].waitForExistence(timeout: 300), "エラーのカードが出ない")
        sleep(2)
        snap("L11_error")
        // カードが出ると、カードが下の「1本にまとめる」の上に見えるまで自動でスクロールする(SE・大きな文字でも、スクロールしないで押せる)
        let repick = app.descendants(matching: .any)["errorRepick"].firstMatch
        assertOnScreen(repick, app, "エラーのカードの「動画を選び直す」")
        assertOnScreen(app.buttons["startEdit"], app, "エラーの時の「1本にまとめる」(押せない見た目)", minTap: 44)
        assertNoOverlap([("動画を選び直す", repick), ("1本にまとめる", app.buttons["startEdit"])])
    }

    // MARK: - 自分の動画のとき(作る前の確認・処理中)

    @MainActor
    func testC_OwnVideo() throws {
        try XCTSkipIf(isPad, "iPhone だけ")
        let app = start(["-VAESamplesAsPicked"])
        openSamples(app)
        snap("L02_prepare_own")
        assertOnScreen(app.buttons["startEdit"], app, "自分の動画の「1本にまとめる」")
        startEditing(app)
        waitForWorking(app)
        sleep(2)
        snap("L04_working_own")
        assertOnScreen(app.buttons["cancelEdit"], app, "自分の動画の処理中の「中止」")
        app.buttons["cancelEdit"].tap()
        let confirm = app.buttons["中止する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "中止の確認が出ない")
        confirm.tap()
        require(app.descendants(matching: .any)["stoppedMessage"], timeout: 120, "止めた知らせが出ない")
        sleep(1)
        snap("L12_stopped")
    }

    // MARK: - シェアする・AIに再編集を依頼の押す所、横向きの「動画を編集する」(2027-01-01 QA)

    @MainActor
    func testE_ShareReeditAndLandscapeEdit() throws {
        try XCTSkipIf(isPad, "iPhone だけ")
        let app = start(["-VAEDemoSubtitles"])
        openSamples(app)
        startEditing(app)
        waitForResult(app)

        // シェアする: 上の帯の ‹・ホームの印は画面の中、行・ボタンは 44pt 以上で重ならない
        let row = app.buttons["shareButton"]
        require(row, timeout: 10, "シェアするの行が無い")
        if !row.isHittable { app.swipeUp(); sleep(1) }
        row.tap()
        require(app.staticTexts["shareTitle"], timeout: 15, "シェアするの画面が出ない")
        sleep(2)
        snap("L15_share")
        assertOnScreen(app.buttons["shareBack"], app, "シェアするの ‹")
        assertOnScreen(app.buttons["shareHome"], app, "シェアするのホームの印")
        for id in ["shareSaveButton", "share-instagram", "share-tiktok", "share-youtube", "shareOther", "shareGoHome"] {
            assertTapSize(app.buttons[id], id)
        }
        assertNoOverlap([("Instagram", app.buttons["share-instagram"]), ("TikTok", app.buttons["share-tiktok"]),
                         ("YouTube", app.buttons["share-youtube"]), ("その他", app.buttons["shareOther"]),
                         ("ホームに戻る", app.buttons["shareGoHome"])])
        app.swipeUp()
        sleep(1)
        snap("L15_share_scrolled")
        app.buttons["shareBack"].tap()
        XCTAssertTrue(resultTitle(app).waitForExistence(timeout: 15), "シェアするから戻らない")
        sleep(1)

        // AIに再編集を依頼: カード・文の欄・再編集を依頼するが 44pt 以上、カードどうしが重ならない
        openRestyle(app)
        sleep(1)
        snap("L16_reedit")
        assertOnScreen(app.buttons["reeditBack"], app, "AIに再編集を依頼の ‹")
        for id in ["remake-cinema", "remake-vlog", "remake-energetic"] { assertTapSize(app.buttons[id], id) }
        assertNoOverlap([("シネマ風", app.buttons["remake-cinema"]), ("ナチュラル", app.buttons["remake-vlog"]),
                         ("エネルギッシュ", app.buttons["remake-energetic"])])
        assertTapSize(app.descendants(matching: .any)["reeditText"], "文の欄")
        let submit = app.buttons["reeditSubmit"]
        if !submit.isHittable { app.swipeUp(); sleep(1); snap("L16_reedit_scrolled") }
        assertTapSize(submit, "再編集を依頼する")
        XCTAssertTrue(submit.isHittable, "再編集を依頼するが押せない")
        app.buttons["reeditBack"].tap()
        XCTAssertTrue(resultTitle(app).waitForExistence(timeout: 15), "AIに再編集を依頼から戻らない")
        sleep(1)

        // 動画を編集するを横にする: 下に付いた「編集を完了する」と ‹ が画面の中で押せる
        openEditScreen(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        snap("L17_edit_landscape")
        for (id, what) in [("finishEdit", "横の「編集を完了する」"), ("editBack", "横の動画を編集するの ‹")] {
            let el = app.buttons[id]
            guard let s = peek(el) else { XCTFail("\(what) が無い"); continue }
            print("VAE-LAYOUT \(what) frame=\(s.frame) window=\(window(app))")
            XCTAssertTrue(window(app).insetBy(dx: -0.5, dy: -0.5).contains(s.frame), "\(what) が画面の外(\(s.frame))")
            XCTAssertTrue(el.isHittable, "\(what) が押せない")
            XCTAssertGreaterThanOrEqual(s.frame.height, 43.5, "\(what) の押す所の高さが 44pt より小さい")
        }
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        closeEditScreen(app)
    }

    // MARK: - 横向き(iPhone の横。ホーム・作る前の確認)

    @MainActor
    func testD_Landscape() throws {
        try XCTSkipIf(isPad, "iPhone だけ")
        let app = start()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        snap("L14_home_landscape")
        // 横では縦に入らないので、主なボタンを画面の下に付ける(スクロールしないで押せる)
        // (下へ払う操作はしない: SE の横では画面の上の端から払うことになり、通知の画面が出てしまった)
        assertOnScreen(app.buttons["pickVideos"], app, "横のホームの「動画を選ぶ」")
        assertOnScreen(app.buttons["trySamples"], app, "横のホームの「サンプルで試す」")
        openSamples(app)
        snap("L14_prepare_landscape")
        // 下に付いた「1本にまとめる」は横でも画面の中
        let startButton = app.buttons["startEdit"]
        guard let s = peek(startButton) else { return XCTFail("横の「1本にまとめる」が無い") }
        XCTAssertTrue(window(app).insetBy(dx: -0.5, dy: -0.5).contains(s.frame), "横の「1本にまとめる」が画面の外(\(s.frame))")
        XCTAssertTrue(startButton.isHittable, "横の「1本にまとめる」が押せない")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
    }
}
