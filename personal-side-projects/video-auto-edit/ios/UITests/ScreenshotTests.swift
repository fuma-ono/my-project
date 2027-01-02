import UIKit
import XCTest

/// 画面のスクリーンショット(App Store 用と、実機の前の画面のレビュー用)。アプリの「サンプルで試す」で撮る(人の写らない、アプリが描いた映像だけ)。
/// iPhone 6.9 インチ(1320×2868)・iPad 13 インチ(2064×2752)のシミュレーターで動かし、PNG を
/// 環境変数 VAE_SCREENSHOT_DIR のフォルダ(CI が TEST_RUNNER_VAE_SCREENSHOT_DIR で渡す)と、テストの結果の添付に残す。
/// iPhone では test01〜test05、iPad では test06 だけを動かす(CI が選ぶ。違う端末ではテストの中でも飛ばす)。
///
/// 起動の引数(アプリの `ScreenshotHooks`。Debug のビルドで `-VAEScreenshots` と一緒のときだけ働く):
/// - `-VAEDemoSubtitles`: サンプル動画に見本の字幕を入れる(サンプルには会話が無く、シミュレーターには端末内の日本語音声認識が無いため)
/// - `-VAEFullResolution`: 書き出しをふだんと同じ短辺 1080 にする(字幕・タイトルの大きさがふだんと同じになる)
/// - `-VAEExportFrames`: できあがった動画から数コマを PNG にする(CI がアプリの書類フォルダから取り出す)
/// - `-VAETooShortSamples`: サンプル動画を 0.15 秒にする(使える動画が無いときの、本当のエラーの画面)
/// - `-VAEDarkMode`: ダークモード、`-VAELargeText`: とても大きな文字(アクセシビリティのサイズ)
final class ScreenshotTests: VAEUITestCase {
    /// iPhone(ライト): A ホーム、B 作る前の確認・スタイル 3 つ・細かい設定、C 処理中、D できあがり(Vlog)・再生中・保存した・
    /// 動画を編集する(カット・字幕・音楽・その他のタブ、AI が選んだ場面・字幕を直す、取っ手を動かして切った 1 本)・別のスタイル、
    /// D SNS 用(縦)、このアプリについて、ホーム画面のアイコン。できあがりの動画のコマも取り出す
    @MainActor
    func test01_MainFlow() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch(["-VAEDemoSubtitles", "-VAEFullResolution", "-VAEExportFrames"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        XCTAssertTrue(app.staticTexts["appTitle"].exists, "アプリの名前が無い")
        XCTAssertFalse(app.staticTexts["シネマ"].exists)
        sleep(1)
        snap("01_home")

        openSamples(app)
        XCTAssertTrue(app.buttons["style-cinema"].exists, "スタイル「ゆったり」が無い")
        snap("02_prepare")                                      // 既定の Vlog
        app.buttons["style-sns"].tap()
        sleep(1)
        snap("03_style_sns")
        app.buttons["style-cinema"].tap()
        sleep(1)
        snap("03_style_yuttari")
        app.buttons["style-vlog"].tap()
        let details = app.buttons["詳細設定"]
        if details.exists {
            details.tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
            snap("03_prepare_details")
        }

        startEditing(app)
        waitForWorking(app)
        sleep(2)
        snap("04_working")

        waitForResult(app)
        snap("05_result_vlog")
        // 動画を押すと再生(再生の丸が消える)。もう一度押すと止まる
        app.descendants(matching: .any)["resultVideo"].tap()
        sleep(2)
        snap("05_result_vlog_playing")
        app.descendants(matching: .any)["resultVideo"].tap()
        sleep(1)

        // 写真に保存 → 保存しました
        saveToPhotos(app)
        sleep(1)
        snap("06_saved")

        // 編集する → 「動画を編集する」の画面(カットのタブ。オーナーの原画 EditA-owner-mock と重ねる 1 枚)
        let before = app.descendants(matching: .any)["resultVideo"].label
        openEditScreen(app)
        sleep(3)                                                // 帯のコマを読み込む
        snap("06_edit_video")

        // 字幕のタブ → 字幕を直す(見本の字幕)。1 つを消した状態も撮る(画面の直しは捨てる)
        openEditTab(app, "editTab-subtitles")
        snap("06_edit_subtitles")
        openEditTool(app, "editSubtitles", bar: "字幕を直す")
        let editorBar = app.navigationBars["字幕を直す"]
        sleep(2)
        snap("09_subtitle_edit")
        // 1 つ目の字幕を消す(行の右のごみ箱。左に払っても消せる)
        let remove = app.buttons["removeSubtitle-0"]
        require(remove, timeout: 5, "字幕を消すボタンが無い")
        remove.tap()
        // 押した操作がシートに届かないことがある(5479b2d の CI で 1 回。画面は押す前のまま)。消えていなければ、もう一度だけ押す
        if !app.buttons["元に戻す"].waitForExistence(timeout: 5), remove.exists {
            print("VAE-HOOK removeSubtitle-0 tap did not land, tapping again")
            remove.tap()
        }
        require(app.buttons["元に戻す"], timeout: 5, "字幕を消せない")
        sleep(1)
        snap("09_subtitle_edit_removed")
        editorBar.buttons["キャンセル"].tap()
        let discard = app.buttons["破棄する"]
        if discard.waitForExistence(timeout: 5) { discard.tap() }
        XCTAssertTrue(editorBar.waitForNonExistence(timeout: 10), "字幕を直す画面が閉じない")
        sleep(1)

        // 音楽のタブ(おまかせ・なし・明るい・おだやか・エモーショナル)
        openEditTool(app, "musicButton", bar: "音楽")
        sleep(1)
        snap("08_music")

        // その他のタブ → AI が選んだ場面
        openEditTab(app, "editTab-other")
        snap("06_edit_other")
        openEditTool(app, "scenesButton", bar: "AIが選んだ場面")
        let scenesBar = app.navigationBars["AIが選んだ場面"]
        sleep(4)                                                // 場面の絵を読み込む
        snap("07_scenes")
        scenesBar.buttons["キャンセル"].tap()
        XCTAssertTrue(scenesBar.waitForNonExistence(timeout: 10))
        sleep(1)

        // カット: 開始の取っ手を右へ、終了の取っ手を左へ動かし、「編集を完了する」で切った 1 本を作る
        openEditTab(app, "editTab-cut")
        let startHandle = app.descendants(matching: .any)["trimStart"]
        let endHandle = app.descendants(matching: .any)["trimEnd"]
        require(startHandle, timeout: 5, "開始の取っ手が無い")
        require(endHandle, timeout: 5, "終了の取っ手が無い")
        XCTAssertEqual(startHandle.value as? String, "0:00.0", "開始が 0 秒から始まらない")
        let s0 = startHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        s0.press(forDuration: 0.3, thenDragTo: s0.withOffset(CGVector(dx: 80, dy: 0)))
        sleep(1)
        let e0 = endHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        e0.press(forDuration: 0.3, thenDragTo: e0.withOffset(CGVector(dx: -60, dy: 0)))
        sleep(1)
        let startValue = startHandle.value as? String ?? ""
        let endValue = endHandle.value as? String ?? ""
        print("VAE-HOOK trim \(startValue) - \(endValue) (before: \(before))")
        XCTAssertNotEqual(startValue, "0:00.0", "開始の取っ手が動かない")
        XCTAssertTrue(app.buttons["editReset"].isEnabled, "動かした後も「リセット」が押せない")
        snap("06_edit_trimmed")
        app.buttons["finishEdit"].tap()
        _ = app.staticTexts["workStatus"].waitForExistence(timeout: 10)   // 書き出し直しの処理中の画面
        waitForResult(app)
        var after = app.descendants(matching: .any)["resultVideo"].label
        for _ in 0..<30 where after == before {
            sleep(2)
            after = app.descendants(matching: .any)["resultVideo"].label
        }
        print("VAE-HOOK trimmed result: \(after)")
        XCTAssertNotEqual(after, before, "切った後も長さが同じ")
        snap("05_result_trimmed")

        // AIに再編集を依頼 → 別のスタイル → SNS用（縦）(同じ解析から。1920×1080 のサンプルを縦いっぱいに切り抜く)
        openRestyle(app)
        sleep(1)
        snap("06_restyle")
        let sns = app.buttons["makeSNS"]
        XCTAssertTrue(sns.waitForExistence(timeout: 10), "SNS用（縦）が無い")
        // 2026-12-31: AIに再編集を依頼の画面。今のスタイル(Vlog = ナチュラル)も文の依頼と一緒に選べる(前のシートでは選べなかった)
        XCTAssertTrue(app.buttons["remake-vlog"].exists, "ナチュラル(Vlog)のカードが無い")
        if !sns.isHittable { app.swipeUp(); sleep(1) }
        sns.tap()
        waitForResult(app, title: "SNS用（縦）")
        snap("05_result_sns")
        // ‹ で最初のできあがりに戻り、もう一度 SNS を選ぶと作り直さずに出す
        app.buttons["resultBack"].tap()
        waitForResult(app)
        openRestyle(app)
        XCTAssertEqual(app.buttons["makeSNS"].value as? String, "作ってあります", "作った SNS用が「作ってあります」にならない")
        if !app.buttons["makeSNS"].isHittable { app.swipeUp(); sleep(1) }
        app.buttons["makeSNS"].tap()
        waitForResult(app, title: "SNS用（縦）")

        // 完了 → ホーム → このアプリについて(サンプルなので、保存の確認は出ない)
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 20), "完了でホームに戻らない")
        app.buttons["aboutButton"].tap()
        sleep(2)
        snap("10_about")
        sleep(6)                                                // 動画のコマの書き出し(-VAEExportFrames)が終わるのを待つ
        snapHomeScreenIcon("13_homescreen_icon")
    }
    /// エラー: 使える動画が無い(0.15 秒の動画だけ。本当のエラーの表示)
    @MainActor
    func test02_ErrorCard() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch(["-VAETooShortSamples"])
        openSamples(app)
        app.buttons["startEdit"].tap()
        XCTAssertTrue(app.staticTexts["この動画からは作れませんでした"].waitForExistence(timeout: 300), "エラーのカードが出ない")
        sleep(2)
        // エラーのカードの間は「1本にまとめる」は押せない(押しても同じエラーになる)。「動画を選び直す」が主な操作
        XCTAssertFalse(app.buttons["startEdit"].isEnabled, "エラーのカードの間も「1本にまとめる」が押せる")
        XCTAssertTrue(app.descendants(matching: .any)["errorRepick"].exists, "「動画を選び直す」が無い")
        XCTAssertTrue(app.staticTexts["動画を選び直すと作れます"].exists)
        snap("11_error")
    }

    /// 処理中に裏に回った(ホームに戻ってから開き直す。本当の止め方と知らせ)
    @MainActor
    func test03_StoppedInBackground() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch()
        openSamples(app)
        app.buttons["startEdit"].tap()
        XCTAssertTrue(app.staticTexts["workStatus"].waitForExistence(timeout: 60), "処理中の画面が出ない")
        sleep(4)
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        require(app.staticTexts["アプリを離れたので止めました。もう一度作りますか？"], timeout: 120, "止めた知らせが出ない")
        sleep(1)
        snap("12_stopped_background")
    }

    /// ダークモード: ホーム・作る前の確認・できあがり
    @MainActor
    func test04_DarkMode() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        // 字幕の大きさが端末での書き出しと同じになるよう、短辺 1080 で書き出す(540 では字幕の最小 36 画素が効いて大きく写った)
        let app = launch(["-VAEDarkMode", "-VAEDemoSubtitles", "-VAEFullResolution"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_dark")
        // ホームのコマの重なりを押しても、「サンプルで試す」と同じに作る前の確認へ進む
        openSamples(app, viaHero: true)
        snap("02_prepare_dark")
        startEditing(app)
        waitForResult(app)
        snap("05_result_dark")
    }

    /// とても大きな文字(アクセシビリティのサイズ): ホーム・作る前の確認・できあがり
    @MainActor
    func test05_LargeText() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch(["-VAELargeText", "-VAEDemoSubtitles", "-VAEFullResolution"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_ax")
        openSamples(app)
        snap("02_prepare_ax")
        startEditing(app)
        waitForResult(app)
        snap("05_result_ax")
        app.swipeUp()
        sleep(1)
        snap("05_result_ax_scrolled")
        // 動画を編集する(大きな文字)
        openEditScreen(app)
        sleep(2)
        snap("06_edit_ax")
        app.swipeUp()
        sleep(1)
        snap("06_edit_ax_scrolled")
    }

    /// iPad: 縦と横で、ホーム・作る前の確認・できあがり
    @MainActor
    func test06_iPad() throws {
        try XCTSkipUnless(isPad, "iPad だけ")
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["-VAEDemoSubtitles", "-VAEFullResolution"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_portrait")
        openSamples(app)
        snap("02_prepare_portrait")
        startEditing(app)
        waitForResult(app)
        snap("05_result_portrait")
        openEditScreen(app)
        sleep(3)
        snap("06_edit_portrait")
        closeEditScreen(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        snap("05_result_landscape")
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 20))
        sleep(1)
        snap("01_home_landscape")
        openSamples(app)
        snap("02_prepare_landscape")
        // L12(2027-01-01): 横の iPad で、スタイルのカードが下の「1本にまとめる」の後ろに隠れない(前は下半分が隠れた)
        let start = app.buttons["startEdit"]
        for id in ["style-vlog", "style-sns", "style-cinema"] {
            let card = app.buttons[id]
            XCTAssertTrue(card.exists, "\(id) が無い")
            XCTAssertLessThanOrEqual(card.frame.maxY, start.frame.minY, "\(id) が「1本にまとめる」に重なる: \(card.frame) / \(start.frame)")
        }
        // 詳細設定の切り替えの行(2027-01-02、オーナーの「押せるようにして」): iPad の横でも、行の全体が 44pt 以上の押せる所で、
        // となりと重ならず、行の上の端・下の端の近くを押すと切り替わる。詳細設定の行は、下の「1本にまとめる」の上に出してから押す
        XCTAssertNotNil(scrollIntoBand(app.buttons["detailsDisclosure"], app), "iPad の横で詳細設定の行を画面の中に出せない")
        app.buttons["detailsDisclosure"].tap()
        sleep(1)
        app.swipeUp()
        sleep(1)
        snap("03_prepare_details_landscape")
        checkDetailToggles(app, "iPad-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        snapHomeScreenIcon("13_homescreen_icon")
    }

    /// 自分の動画のときの見た目(サンプル動画を「写真から選んだ動画」として並べる -VAESamplesAsPicked): 作る前の確認(見出し
    /// 「選んだ動画で作る」・札とカードの絵が動画のコマ)と処理中(札に今見ている動画のコマ)。最後に中止する
    @MainActor
    func test07_OwnVideoLook() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch(["-VAESamplesAsPicked"])
        openSamples(app)
        XCTAssertTrue(app.staticTexts["prepareTitle"].exists, "作る前の確認の見出しが無い")
        XCTAssertEqual(app.staticTexts["prepareTitle"].label, "選んだ動画で作る")
        snap("02_prepare_own")
        app.buttons["detailsDisclosure"].tap()
        sleep(1)
        XCTAssertTrue(app.segmentedControls["bgmPicker"].waitForExistence(timeout: 5) || app.otherElements["bgmPicker"].exists,
                      "BGM の設定が無い")
        app.swipeUp()
        sleep(1)
        snap("03_prepare_details_own")
        app.swipeDown()
        sleep(1)
        startEditing(app)
        waitForWorking(app)
        sleep(2)
        snap("04_working_own")
        app.buttons["cancelEdit"].tap()
        let confirm = app.buttons["中止する"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "中止の確認が出ない")
        confirm.tap()
        require(app.descendants(matching: .any)["stoppedMessage"], timeout: 120, "止めた知らせが出ない")
    }
}
