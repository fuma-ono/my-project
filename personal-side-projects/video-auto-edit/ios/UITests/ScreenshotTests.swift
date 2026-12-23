import UIKit
import XCTest

/// App Store 用のスクリーンショット(アプリの「サンプル動画で試す」で撮る。人の写らない、アプリが描いた映像だけ)。
/// iPhone 6.9 インチ(1320×2868)・iPad 13 インチ(2064×2752)のシミュレーターで動かし、PNG を
/// 環境変数 VAE_SCREENSHOT_DIR のフォルダ(CI が TEST_RUNNER_VAE_SCREENSHOT_DIR で渡す)と、テストの結果の添付に残す
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAppStoreScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-VAEScreenshots", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        // 許可を求める画面が出たら閉じる(スクリーンショットに入れない)
        addUIInterruptionMonitor(withDescription: "permission") { alert in
            for label in ["許可しない", "Don’t Allow", "Don't Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()
        XCTAssertTrue(app.buttons["trySamples"].waitForExistence(timeout: 60), "最初の画面が出ない")
        // 画面の名前は「Clipwrap」(オーナー承認 2026-12-23)。スタイルの「ゆったり」(中の名前は cinema)
        XCTAssertTrue(app.navigationBars["Clipwrap"].exists || app.staticTexts["Clipwrap"].exists, "画面の名前が Clipwrap でない")
        XCTAssertTrue(app.buttons["ゆったり"].exists, "スタイルに「ゆったり」が無い")
        XCTAssertFalse(app.buttons["シネマ"].exists, "スタイルに「シネマ」を出さない")
        sleep(1)
        snap("01_home")

        app.buttons["trySamples"].tap()
        let progress = app.descendants(matching: .any)["progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 60), "進み具合が出ない")
        sleep(6)                                                // 「動画を解析しています」の途中
        snap("02_working")

        let result = app.descendants(matching: .any)["resultVideo"]
        XCTAssertTrue(result.waitForExistence(timeout: 900), "できあがりが出ない")
        sleep(4)                                                // 再生が始まり、できあがりの位置まで送られるのを待つ
        snap("03_result")

        app.buttons["aboutButton"].tap()
        sleep(2)
        snap("04_about")
    }

    @MainActor
    func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let size = shot.image.size, scale = shot.image.scale
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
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
