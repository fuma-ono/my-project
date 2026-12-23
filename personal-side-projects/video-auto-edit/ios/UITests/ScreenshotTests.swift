import UIKit
import XCTest

/// 画面のスクリーンショット(App Store 用と、実機の前の画面のレビュー用)。アプリの「サンプル動画で試す」で撮る(人の写らない、アプリが描いた映像だけ)。
/// iPhone 6.9 インチ(1320×2868)・iPad 13 インチ(2064×2752)のシミュレーターで動かし、PNG を
/// 環境変数 VAE_SCREENSHOT_DIR のフォルダ(CI が TEST_RUNNER_VAE_SCREENSHOT_DIR で渡す)と、テストの結果の添付に残す。
/// iPad では CI が test01 だけを動かす(最初の画面・スタイル・処理中・できあがり・保存/共有・字幕を直す・このアプリについて)。
///
/// 起動の引数(アプリの `ScreenshotHooks`。`-VAEScreenshots` と一緒のときだけ働く):
/// - `-VAEDemoSubtitles`: サンプル動画に見本の字幕を入れる(サンプルには会話が無く、シミュレーターには端末内の日本語音声認識が無いため)
/// - `-VAEFullResolution`: 書き出しをふだんと同じ短辺 1080 にする(字幕・タイトルの大きさがふだんと同じになる)
/// - `-VAEExportFrames`: できあがった動画から数コマを PNG にする(CI がアプリの書類フォルダから取り出す)
/// - `-VAESeedPhotoLibrary`: 起動時にサンプル動画 3 本を「写真」に追加する(動画を選ぶ画面に動画が並ぶように)
/// - `-VAETooShortSamples`: サンプル動画を 0.15 秒にする(使える動画が無いときの、本当のエラーの画面)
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

    /// できあがりが出るまで待つ(書き出しの短辺 1080 では CI のシミュレーターで数分かかる)
    @MainActor
    private func waitForResult(_ app: XCUIApplication) {
        let result = app.descendants(matching: .any)["resultVideo"]
        XCTAssertTrue(result.waitForExistence(timeout: 1800), "できあがりが出ない")
        sleep(4)                                                // 再生が始まり、できあがりの位置まで送られるのを待つ
    }

    /// 1 最初の画面、3 スタイル選び、4 処理中、5 できあがり、6 共有・保存、7 字幕を直す、9 このアプリについて(iPhone・iPad)
    @MainActor
    func test01_MainFlow() throws {
        // iPhone では書き出しをふだんと同じ大きさにし、できあがりの動画のコマも取り出す(iPad は画面だけなので速い設定)
        let app = launch(["-VAEDemoSubtitles"] + (isPad ? [] : ["-VAEFullResolution", "-VAEExportFrames"]))
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        // 画面の名前は「Clipwrap」(オーナー承認 2026-12-23)。スタイルの「ゆったり」(中の名前は cinema)
        XCTAssertTrue(app.navigationBars["Clipwrap"].exists || app.staticTexts["Clipwrap"].exists, "画面の名前が Clipwrap でない")
        XCTAssertTrue(app.buttons["ゆったり"].exists, "スタイルに「ゆったり」が無い")
        XCTAssertFalse(app.buttons["シネマ"].exists, "スタイルに「シネマ」を出さない")
        sleep(1)
        snap("01_home")                                         // スタイルは既定の Vlog

        app.buttons["SNS"].tap()
        sleep(1)
        snap("03_style_sns")
        app.buttons["ゆったり"].tap()
        sleep(1)
        snap("03_style_yuttari")
        app.buttons["Vlog"].tap()
        sleep(1)

        app.buttons["trySamples"].tap()
        let progress = app.descendants(matching: .any)["progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 60), "進み具合が出ない")
        // 「動画を解析しています」になるまで待つ(サンプルの用意の段階で撮らない)
        let analyzing = NSPredicate(format: "value CONTAINS '解析'")
        let reached = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: analyzing, object: progress)], timeout: 120)
        XCTAssertEqual(reached, .completed, "「動画を解析しています」にならない")
        sleep(3)
        snap("04_working")

        waitForResult(app)
        snap("05_result")

        // 6 共有シート
        let share = app.buttons["共有"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "共有のボタンが無い")
        share.tap()
        sleep(4)
        snap("06_share_sheet")
        dismissShareSheet(app)

        // 6 写真に保存 → 保存しました
        let save = app.buttons["写真に保存"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "写真に保存のボタンが無い")
        save.tap()
        allowSystemAlert(timeout: 5)
        XCTAssertTrue(app.buttons["保存しました"].waitForExistence(timeout: 30), "保存しましたにならない")
        sleep(1)
        snap("06_saved")

        // 7 字幕を直す画面(見本の字幕)。1 つ消した状態も撮る(書き出し直しはしない)
        let editSubs = app.buttons["editSubtitles"]
        XCTAssertTrue(editSubs.waitForExistence(timeout: 10), "字幕を直すのボタンが無い")
        editSubs.tap()
        let editorBar = app.navigationBars["字幕を直す"]
        XCTAssertTrue(editorBar.waitForExistence(timeout: 10), "字幕を直す画面が出ない")
        sleep(1)
        snap("07_subtitle_edit")
        let remove = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'removeSubtitle-'")).firstMatch
        XCTAssertTrue(remove.exists, "字幕を消すボタンが無い")
        remove.tap()
        sleep(1)
        snap("07_subtitle_edit_removed")
        editorBar.buttons["閉じる"].tap()
        XCTAssertTrue(editorBar.waitForNonExistence(timeout: 10), "字幕を直す画面が閉じない")
        sleep(1)

        // 5 使った場面を開いた状態
        let scenes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '使った場面'")).firstMatch
        XCTAssertTrue(scenes.exists, "使った場面が無い")
        scenes.tap()
        sleep(1)
        app.scrollViews.firstMatch.swipeUp()
        sleep(2)
        snap("05_result_scenes")

        // 9 このアプリについて
        app.buttons["aboutButton"].tap()
        sleep(2)
        snap("09_about")
        if !isPad { sleep(6) }                                  // 動画のコマの書き出し(-VAEExportFrames)が終わるのを待つ
    }

    /// 2 動画選び(写真の PhotosPicker)。起動時にサンプル動画 3 本を「写真」に追加してから開く(iPhone)
    @MainActor
    func test02_PhotosPicker() throws {
        let app = launch(["-VAESeedPhotoLibrary"])
        let pick = app.buttons["pickVideos"]
        let deadline = Date().addingTimeInterval(180)
        while !pick.exists && Date() < deadline {
            allowSystemAlert(timeout: 2)
        }
        XCTAssertTrue(pick.waitForExistence(timeout: 5), "サンプルの追加のあとに最初の画面が出ない")
        sleep(1)
        pick.tap()
        sleep(25)                                               // 写真の一覧(別のプロセス)が読み込まれるのを待つ(CI のシミュレーターでは 6 秒では「読み込み中」だった)
        snap("02_picker")
    }

    /// 5 できあがり(SNS 縦 9:16)と、SNS の動画のコマ(iPhone)
    @MainActor
    func test03_SNSResult() throws {
        let app = launch(["-VAEDemoSubtitles", "-VAEFullResolution", "-VAEExportFrames"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        app.buttons["SNS"].tap()
        sleep(1)
        app.buttons["trySamples"].tap()
        waitForResult(app)
        snap("05_result_sns")
        sleep(6)                                                // 動画のコマの書き出しが終わるのを待つ
    }

    /// 8 エラー: 使える動画が無い(0.15 秒の動画だけ。本当のエラーの表示)(iPhone)
    @MainActor
    func test04_ErrorNoUsableVideo() throws {
        let app = launch(["-VAETooShortSamples"])
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        app.buttons["trySamples"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["errorMessage"].waitForExistence(timeout: 120), "エラーが出ない")
        sleep(1)
        snap("08_error_no_usable_video")
    }

    /// 8 処理中に裏に回った(ホームに戻ってから開き直す。本当の止め方と知らせ)(iPhone)
    @MainActor
    func test05_StoppedInBackground() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        app.buttons["trySamples"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["progress"].waitForExistence(timeout: 60), "進み具合が出ない")
        sleep(5)
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["stoppedMessage"].waitForExistence(timeout: 60), "止めた知らせが出ない")
        sleep(1)
        snap("08_stopped_background")
    }

    /// 共有シートを閉じる(閉じるボタン → 外を押す → 下に払う)
    @MainActor
    private func dismissShareSheet(_ app: XCUIApplication) {
        let save = app.buttons["写真に保存"]
        for label in ["閉じる", "Close", "キャンセル", "Cancel"] {
            let b = app.buttons[label]
            if b.exists && b.isHittable {
                b.tap()
                sleep(2)
                if save.isHittable { return }
            }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        sleep(2)
        if save.isHittable { return }
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mid.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        sleep(2)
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
            do {
                try shot.pngRepresentation.write(to: url)
            } catch {
                XCTFail("スクリーンショットを保存できない: \(error)")
            }
        }
    }
}
