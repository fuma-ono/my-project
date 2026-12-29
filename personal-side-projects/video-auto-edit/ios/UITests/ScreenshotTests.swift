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

    /// ホーム →「サンプルで試す」→ 作る前の確認の画面で、サンプル動画の用意が終わる(「1本にまとめる」が押せる)まで待つ。
    /// viaHero: ボタンの代わりにコマの重なり(再生の丸の絵)を押す。絵は読み上げに出さないので、ロゴと見出しの間の位置を押す
    @MainActor
    private func openSamples(_ app: XCUIApplication, viaHero: Bool = false) {
        let samples = app.buttons["trySamples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 60), "最初の画面が出ない")
        if viaHero {
            let logo = app.staticTexts["appTitle"].frame
            let headline = app.staticTexts["撮った動画を、選ぶだけで1本に"]
            XCTAssertTrue(headline.exists, "ホームの見出しが無い")
            let y = (logo.maxY + headline.frame.minY) / 2
            print("VAE-HERO tap y=\(y) logo=\(logo) headline=\(headline.frame)")
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: y)).tap()
        } else {
            samples.tap()
        }
        let start = app.buttons["startEdit"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "作る前の確認の画面が出ない")
        // サンプル動画の用意が終わると、動画のまとめ(「3本・計0:21・12月23日」)が出る
        require(app.staticTexts["clipSummary"], timeout: 600, "サンプル動画の用意が終わらない")
        sleep(2)                                                // サムネイルが出るのを待つ
    }

    /// 要素の今の様子(無ければ nil)。`exists` の後に `isHittable`・`frame` を読むと、その間に要素が作り直されたときに
    /// 「No matches found」でテストがその場で止まる。snapshot() は無ければ throw するだけなので、待ち・押し直しに使える
    @MainActor
    private func peek(_ element: XCUIElement) -> XCUIElementSnapshot? { try? element.snapshot() }

    /// 要素が画面の中に出て、押せる状態で、同じ位置に steady 秒続けてあるまで待つ(できあがりの画面が落ち着くまで)。
    /// 待つ間に要素が消えた回数をログに出す。落ち着いたときの位置を返す(落ち着かなければ nil)
    @MainActor
    private func waitUntilSteady(_ element: XCUIElement, in app: XCUIApplication, steady: TimeInterval = 2,
                                 timeout: TimeInterval, label: String) -> CGRect? {
        let started = Date()
        let end = started.addingTimeInterval(timeout)
        let screen = peek(app)?.frame ?? .zero
        var last: CGRect?
        var since = Date()
        var gone = 0, wasThere = false
        while Date() < end {
            if let s = peek(element), s.isEnabled, !s.frame.isEmpty, screen.isEmpty || screen.contains(s.frame) {
                if last != s.frame { last = s.frame; since = Date() }
                wasThere = true
                if Date().timeIntervalSince(since) >= steady {
                    print("VAE-HOOK \(label) steady after \(String(format: "%.1f", Date().timeIntervalSince(started)))s gone=\(gone) frame=\(s.frame)")
                    return s.frame
                }
            } else {
                if wasThere { gone += 1; wasThere = false }
                last = nil
            }
            usleep(250_000)
        }
        print("VAE-HOOK \(label) not steady in \(Int(timeout))s gone=\(gone)")
        return nil
    }

    /// 画面の要素の木をログに出す(CI のログで、何が出ていたかがわかるように。長いので 150 行まで)
    @MainActor
    private func dumpTree(_ app: XCUIApplication, _ why: String) {
        let lines = app.debugDescription.split(separator: "\n").prefix(150)
        for line in lines { print("VAE-FAIL tree(\(why)) \(line)") }
    }

    /// 「写真に保存」→「保存しました」。押した操作がアプリに届いたかを、保存の段階の記録(Debug のアプリが
    /// ボタンの読み上げの値に出す「idle appear=1」→「tap@0.00>start@0.00>auth=3@0.01>done@2.40」)で確かめ、届いていなければ押し直す(5 回まで)。
    /// 押す前に、ボタンが同じ位置に 2 秒続けてあるまで待ち(できあがりの画面が落ち着くまで)、押すたびに探し直す。
    /// 届いた後は、写真の許可の画面が出れば許可しながら 120 秒まで待つ。記録はログ(VAE-HOOK save)に出す
    @MainActor
    private func saveToPhotos(_ app: XCUIApplication) {
        let save = app.buttons["saveButton"]
        let saved = app.descendants(matching: .any)["savedLabel"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "写真に保存のボタンが無い")
        func trace() -> String {
            if let s = peek(saved) { return s.value as? String ?? "?" }
            if let s = peek(save) { return s.value as? String ?? "?" }
            return "(ボタンが無い)"
        }
        print("VAE-HOOK save before: \(trace())")
        var reached = false
        for attempt in 1...5 {
            if peek(saved) != nil { reached = true; break }
            // 探し直して、押せる状態で落ち着くまで待つ。押すのは、その位置(要素を引き直さないので、押す瞬間に作り直されていても止まらない)
            guard let frame = waitUntilSteady(save, in: app, timeout: 30, label: "save \(attempt)") else {
                print("VAE-HOOK save tap \(attempt): ボタンが落ち着かない: \(trace())")
                continue
            }
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                .tap()
            // 押した操作がアプリに届くと、記録が「tap@」から始まる(届く前は「idle」)
            let end = Date().addingTimeInterval(5)
            repeat {
                if peek(saved) != nil || trace().hasPrefix("tap") { reached = true; break }
                usleep(250_000)
            } while Date() < end
            print("VAE-HOOK save tap \(attempt) reached=\(reached): \(trace())")
            if reached { break }
        }
        if !reached {
            dumpTree(app, "save")
            XCTFail("写真に保存を押しても届かない(保存の記録: \(trace()))")
        }
        let deadline = Date().addingTimeInterval(120)
        while peek(saved) == nil && Date() < deadline {
            allowSystemAlert(timeout: 0)
            _ = saved.waitForExistence(timeout: 2)
        }
        print("VAE-HOOK save end: \(trace())")
        if peek(saved) == nil { dumpTree(app, "saved") }
        require(saved, timeout: 1, "保存しましたにならない(保存の記録: \(trace()))")
    }

    /// 処理中の画面が出て、動画を見ている段階になるまで待つ
    @MainActor
    private func waitForWorking(_ app: XCUIApplication) {
        let status = app.staticTexts["workStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 60), "処理中の画面が出ない")
        let analyzing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '見ています'"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [analyzing], timeout: 300), .completed, "「動画を見ています」にならない")
    }

    /// 「1本にまとめる」を押し、処理中の画面(またはできあがり)が出たのを確かめる。60 秒で出なければ、ボタンが押せる状態のまま
    /// 残っていれば押した操作が届かなかったとして押し直す(3 回まで)。押すのはそのときのボタンの位置(押す瞬間に作り直されていても止まらない)
    @MainActor
    private func startEditing(_ app: XCUIApplication) {
        let start = app.buttons["startEdit"]
        let status = app.staticTexts["workStatus"]
        let result = app.navigationBars["できあがり"]
        for attempt in 1...3 {
            guard let s = peek(start), s.isEnabled, !s.frame.isEmpty else {
                print("VAE-HOOK start \(attempt): 1本にまとめるが押せる状態で無い")
                break
            }
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: s.frame.midX, dy: s.frame.midY))
                .tap()
            let end = Date().addingTimeInterval(60)
            var began = false
            repeat {
                if peek(status) != nil || peek(result) != nil { began = true; break }
                usleep(500_000)
            } while Date() < end
            print("VAE-HOOK start tap \(attempt) began=\(began)")
            if began { return }
        }
        snap("FAIL_start_\(name.replacingOccurrences(of: " ", with: "_").prefix(30))")
        dumpTree(app, "start")
        XCTFail("1本にまとめるを押しても処理中の画面が出ない")
    }

    /// できあがりが出るまで待つ(書き出しの短辺 1080 では CI のシミュレーターで数分かかる)。待つ間、1 分ごとに処理中の文をログに出し、
    /// 出なければその時の画面を撮り、画面の要素の木をログに出してから失敗にする(どこで止まったかが CI のログでわかるように)
    @MainActor
    private func waitForResult(_ app: XCUIApplication, title: String = "できあがり") {
        let bar = app.navigationBars[title]
        let status = app.staticTexts["workStatus"]
        let started = Date()
        let end = started.addingTimeInterval(1800)
        var nextLog = started.addingTimeInterval(60)
        while peek(bar) == nil && Date() < end {
            _ = bar.waitForExistence(timeout: 5)
            if Date() >= nextLog {
                nextLog = Date().addingTimeInterval(60)
                let label = peek(status)?.label ?? "(処理中の画面が無い)"
                print("VAE-HOOK wait \(title) \(Int(Date().timeIntervalSince(started)))s: \(label)")
            }
        }
        if peek(bar) == nil {
            snap("FAIL_result_\(name.replacingOccurrences(of: " ", with: "_").prefix(30))")
            dumpTree(app, "result")
            XCTFail("できあがり(\(title))が出ない")
            return
        }
        print("VAE-HOOK result \(title) after \(Int(Date().timeIntervalSince(started)))s")
        XCTAssertTrue(app.descendants(matching: .any)["resultVideo"].waitForExistence(timeout: 30))
        sleep(4)                                                // 再生が始まり、処理中の画面が閉じきるのを待つ
    }

    /// iPhone(ライト): A ホーム、B 作る前の確認・スタイル 3 つ・細かい設定、C 処理中、D できあがり(Vlog)・保存した・
    /// AI が選んだ場面・音楽・字幕を直す、D SNS 用(縦)、このアプリについて、ホーム画面のアイコン。できあがりの動画のコマも取り出す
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

        // 写真に保存 → 保存しました
        saveToPhotos(app)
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
        // 1 つ目の字幕を消す(行の右のごみ箱。左に払っても消せる)
        let remove = app.buttons["removeSubtitle-0"]
        require(remove, timeout: 5, "字幕を消すボタンが無い")
        remove.tap()
        require(app.buttons["元に戻す"], timeout: 5, "字幕を消せない")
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
        snapHomeScreenIcon("13_homescreen_icon")
    }

    /// ホーム画面(springboard)に出たアプリのアイコンを撮る(アイコンを実際の大きさで確かめるため)。アプリを閉じてから撮る
    @MainActor
    private func snapHomeScreenIcon(_ name: String) {
        XCUIDevice.shared.press(.home)
        sleep(3)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["Clipwrap"]
        if !icon.exists {
            // 1 ページ目に無ければ、次のページへ
            springboard.swipeLeft()
            sleep(2)
        }
        print("VAE-HOOK homescreen icon exists=\(icon.exists)")
        snap(name)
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
