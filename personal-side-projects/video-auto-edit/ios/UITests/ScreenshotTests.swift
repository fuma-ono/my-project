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
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-VAEScreenshots", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        // 音声認識などの許可を求める画面が出たら閉じる(写真への追加は allowSystemAlert で許可する)
        addUIInterruptionMonitor(withDescription: "permission") { alert in
            for label in ["許可しない", "Don’t Allow", "Don't Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()
        return app
    }

    /// 写真への追加の許可の画面(springboard)が出ていれば許可する。CI は先に `simctl privacy grant photos-add` しているので、ふつうは出ない
    @MainActor
    private func allowSystemAlert(timeout: TimeInterval) {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return }
        for label in ["許可", "OK", "Allow", "フルアクセスを許可", "Allow Full Access"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return
        }
    }

    /// ホーム →「サンプルで試す」→ 作る前の確認の画面で、サンプル動画の用意が終わる(「1本にまとめる」が押せる)まで待つ
    @MainActor
    private func openSamples(_ app: XCUIApplication) {
        let samples = app.buttons["trySamples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 60), "最初の画面が出ない")
        samples.tap()
        let start = app.buttons["startEdit"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "作る前の確認の画面が出ない")
        // サンプル動画の用意が終わると、動画のまとめ(「3本・計0:21・12月23日」)が出る
        require(app.staticTexts["clipSummary"], timeout: 600, "サンプル動画の用意が終わらない")
        sleep(2)                                                // サムネイルが出るのを待つ
    }

    /// 処理中の画面が出て、動画を見ている段階になるまで待つ
    @MainActor
    private func waitForWorking(_ app: XCUIApplication) {
        let status = app.staticTexts["workStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 60), "処理中の画面が出ない")
        let analyzing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '見ています'"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [analyzing], timeout: 300), .completed, "「動画を見ています」にならない")
    }

    /// できあがりが出るまで待つ(書き出しの短辺 1080 では CI のシミュレーターで数分かかる)
    @MainActor
    private func waitForResult(_ app: XCUIApplication, title: String = "できあがり") {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 1800), "できあがり(\(title))が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["resultVideo"].waitForExistence(timeout: 30))
        sleep(4)                                                // 再生が始まり、処理中の画面が閉じきるのを待つ
    }

    /// iPhone(ライト): A ホーム、B 作る前の確認・スタイル 3 つ・細かい設定、C 処理中、D できあがり(Vlog)・保存した・
    /// AI が選んだ場面・音楽・字幕を直す、D SNS 用(縦)、このアプリについて。できあがりの動画のコマも取り出す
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
        let details = app.buttons["細かい設定"]
        if details.exists {
            details.tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
            snap("03_prepare_details")
        }

        app.buttons["startEdit"].tap()
        waitForWorking(app)
        sleep(2)
        snap("04_working")

        waitForResult(app)
        snap("05_result_vlog")

        // 写真に保存 → 保存しました
        let save = app.buttons["saveButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "写真に保存のボタンが無い")
        save.tap()
        allowSystemAlert(timeout: 5)
        require(app.descendants(matching: .any)["savedLabel"], timeout: 30, "保存しましたにならない")
        sleep(1)
        snap("06_saved")

        // AI が選んだ場面
        app.buttons["scenesButton"].tap()
        let scenesBar = app.navigationBars["AIが選んだ場面"]
        XCTAssertTrue(scenesBar.waitForExistence(timeout: 10), "AI が選んだ場面が出ない")
        sleep(4)                                                // 場面の絵を読み込む
        snap("07_scenes")
        scenesBar.buttons["キャンセル"].tap()
        XCTAssertTrue(scenesBar.waitForNonExistence(timeout: 10))
        sleep(1)

        // 音楽
        app.buttons["musicButton"].tap()
        let musicBar = app.navigationBars["音楽"]
        XCTAssertTrue(musicBar.waitForExistence(timeout: 10), "音楽の画面が出ない")
        sleep(1)
        snap("08_music")
        musicBar.buttons["閉じる"].tap()
        XCTAssertTrue(musicBar.waitForNonExistence(timeout: 10))
        sleep(1)

        // 字幕を直す(見本の字幕)。1 つを左にスワイプして消した状態も撮る(書き出し直しはしない)
        app.buttons["editSubtitles"].tap()
        let editorBar = app.navigationBars["字幕を直す"]
        XCTAssertTrue(editorBar.waitForExistence(timeout: 10), "字幕を直す画面が出ない")
        sleep(2)
        snap("09_subtitle_edit")
        // 行の上の端(時刻の行の右の空き)から左へ払う(真ん中は文字の欄なので、払う動きを文字の欄が受け取ってしまう)
        let firstRow = app.cells.element(boundBy: 0)
        XCTAssertTrue(firstRow.exists, "字幕の行が無い")
        firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.18))
            .press(forDuration: 0.05, thenDragTo: firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.18)))
        sleep(1)
        let remove = app.buttons["消す"]
        if remove.exists { remove.tap() }
        require(app.buttons["元に戻す"], timeout: 5, "左に払って字幕を消せない")
        sleep(1)
        snap("09_subtitle_edit_removed")
        editorBar.buttons["キャンセル"].tap()
        let discard = app.buttons["破棄する"]
        if discard.waitForExistence(timeout: 5) { discard.tap() }
        XCTAssertTrue(editorBar.waitForNonExistence(timeout: 10), "字幕を直す画面が閉じない")
        sleep(1)

        // SNS 用(縦)も作る(同じ解析から。1920×1080 のサンプルを縦いっぱいに切り抜く)
        let sns = app.buttons["makeSNS"]
        XCTAssertTrue(sns.waitForExistence(timeout: 10), "SNS用も作るが無い")
        sns.tap()
        waitForResult(app, title: "SNS用（縦）")
        snap("05_result_sns")

        // 完了 → ホーム → このアプリについて(サンプルなので、保存の確認は出ない)
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 20), "完了でホームに戻らない")
        app.buttons["aboutButton"].tap()
        sleep(2)
        snap("10_about")
        sleep(6)                                                // 動画のコマの書き出し(-VAEExportFrames)が終わるのを待つ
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
        let app = launch(["-VAEDarkMode", "-VAEDemoSubtitles"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_dark")
        openSamples(app)
        snap("02_prepare_dark")
        app.buttons["startEdit"].tap()
        waitForResult(app)
        snap("05_result_dark")
    }

    /// とても大きな文字(アクセシビリティのサイズ): ホーム・作る前の確認・できあがり
    @MainActor
    func test05_LargeText() throws {
        try XCTSkipIf(isPad, "iPad は test06")
        let app = launch(["-VAELargeText", "-VAEDemoSubtitles"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_ax")
        openSamples(app)
        snap("02_prepare_ax")
        app.buttons["startEdit"].tap()
        waitForResult(app)
        snap("05_result_ax")
        app.swipeUp()
        sleep(1)
        snap("05_result_ax_scrolled")
    }

    /// iPad: 縦と横で、ホーム・作る前の確認・できあがり
    @MainActor
    func test06_iPad() throws {
        try XCTSkipUnless(isPad, "iPad だけ")
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["-VAEDemoSubtitles"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60))
        sleep(1)
        snap("01_home_portrait")
        openSamples(app)
        snap("02_prepare_portrait")
        app.buttons["startEdit"].tap()
        waitForResult(app)
        snap("05_result_portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        snap("05_result_landscape")
        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 20))
        sleep(1)
        snap("01_home_landscape")
        openSamples(app)
        snap("02_prepare_landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    /// 要素が出るのを待つ。出なければ、その時の画面を撮り、見えている文字・ボタンをログに出してから失敗にする(CI のログで原因がわかるように)
    @MainActor
    func require(_ element: XCUIElement, timeout: TimeInterval, _ message: String) {
        if element.waitForExistence(timeout: timeout) { return }
        snap("FAIL_\(name.replacingOccurrences(of: " ", with: "_").prefix(40))")
        let app = XCUIApplication()
        let texts = app.staticTexts.allElementsBoundByIndex.prefix(40).map { "\($0.identifier)=\($0.label)" }
        let buttons = app.buttons.allElementsBoundByIndex.prefix(40).map { "\($0.identifier)=\($0.label)" }
        print("VAE-FAIL \(message) texts: \(texts)")
        print("VAE-FAIL \(message) buttons: \(buttons)")
        XCTFail(message)
    }

    @MainActor
    func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let size = shot.image.size, scale = shot.image.scale
        let device = isPad ? "ipad" : "iphone"
        let px = "\(Int(size.width * scale))x\(Int(size.height * scale))"
        print("VAE-SCREENSHOT \(device) \(name) \(px)")
        if let dir = ProcessInfo.processInfo.environment["VAE_SCREENSHOT_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(device)_\(px)_\(name).png")
            // 横向きの画面は、画像の向きの情報だけが横になっている。描き直して、画素を横向きにする
            let img = shot.image
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = img.scale
            let baked = UIGraphicsImageRenderer(size: img.size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: img.size)) }
            do {
                try (baked.pngData() ?? shot.pngRepresentation).write(to: url)
            } catch {
                XCTFail("スクリーンショットを保存できない: \(error)")
            }
        }
    }
}
