import UIKit
import XCTest

/// UI テストの共通の部品(起動・サンプルを開く・作る・できあがりを待つ・撮る・確かめる)。
/// `ScreenshotTests`(App Store・画面のレビュー用、6.9 インチ・iPad)と `DeviceLayoutTests`(小さな iPhone・大きな文字の並び方)が使う
class VAEUITestCase: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-VAEScreenshots", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + extra
        // 文字の大きさ(CI の layout ジョブが TEST_RUNNER_VAE_TEXT_SIZE で選ぶ: xxxLarge・ax3。アプリの -VAETypeSize)
        if let size = ProcessInfo.processInfo.environment["VAE_TEXT_SIZE"], !size.isEmpty {
            app.launchArguments += ["-VAETypeSize", size]
        }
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
    func allowSystemAlert(timeout: TimeInterval) {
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
    func openSamples(_ app: XCUIApplication, viaHero: Bool = false) {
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
    func peek(_ element: XCUIElement) -> XCUIElementSnapshot? { try? element.snapshot() }

    /// 要素が画面の中に出て、押せる状態で、同じ位置に steady 秒続けてあるまで待つ(できあがりの画面が落ち着くまで)。
    /// 待つ間に要素が消えた回数をログに出す。落ち着いたときの位置を返す(落ち着かなければ nil)
    @MainActor
    func waitUntilSteady(_ element: XCUIElement, in app: XCUIApplication, steady: TimeInterval = 2,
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
    func dumpTree(_ app: XCUIApplication, _ why: String) {
        let lines = app.debugDescription.split(separator: "\n").prefix(150)
        for line in lines { print("VAE-FAIL tree(\(why)) \(line)") }
    }

    /// 「写真に保存」→「保存しました」。押した操作がアプリに届いたかを、保存の段階の記録(Debug のアプリが
    /// ボタンの読み上げの値に出す「idle appear=1」→「tap@0.00>start@0.00>auth=3@0.01>done@2.40」)で確かめ、届いていなければ押し直す(5 回まで)。
    /// 押す前に、ボタンが同じ位置に 2 秒続けてあるまで待ち(できあがりの画面が落ち着くまで)、押すたびに探し直す。
    /// 届いた後は、写真の許可の画面が出れば許可しながら 120 秒まで待つ。記録はログ(VAE-HOOK save)に出す
    @MainActor
    func saveToPhotos(_ app: XCUIApplication) {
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
    func waitForWorking(_ app: XCUIApplication) {
        let status = app.staticTexts["workStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 60), "処理中の画面が出ない")
        let analyzing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '見ています'"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [analyzing], timeout: 300), .completed, "「動画を見ています」にならない")
    }

    /// 「1本にまとめる」を押し、処理中の画面(またはできあがり)が出たのを確かめる。60 秒で出なければ、ボタンが押せる状態のまま
    /// 残っていれば押した操作が届かなかったとして押し直す(3 回まで)。押すのはそのときのボタンの位置(押す瞬間に作り直されていても止まらない)
    @MainActor
    func startEditing(_ app: XCUIApplication) {
        let start = app.buttons["startEdit"]
        let status = app.staticTexts["workStatus"]
        let result = resultTitle(app)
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
    func waitForResult(_ app: XCUIApplication, title: String = "できあがり") {
        let bar = resultTitle(app, title)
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


    /// できあがりの上の帯の名前(2026-12-31 からアプリが描く帯。OS の帯は出さない)。名前が title のもの
    @MainActor
    func resultTitle(_ app: XCUIApplication, _ title: String = "できあがり") -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'resultTitle' AND label == %@", title)).firstMatch
    }

    /// できあがりの「編集する」→「動画を編集する」の画面(2026-12-31 から。前は編集の道具のシート)。もう開いていれば何もしない
    @MainActor
    func openEditScreen(_ app: XCUIApplication) {
        let title = app.staticTexts["editVideoTitle"]
        if peek(title) != nil { return }
        let edit = app.buttons["editButton"]
        require(edit, timeout: 10, "編集するが無い")
        if !edit.isHittable { app.swipeDown(); sleep(1) }
        edit.tap()
        require(title, timeout: 10, "動画を編集するの画面が出ない")
        sleep(1)
    }

    /// 「動画を編集する」の画面のタブ(editTab-cut・editTab-subtitles・musicButton・editTab-other)を押す
    @MainActor
    func openEditTab(_ app: XCUIApplication, _ id: String) {
        openEditScreen(app)
        let tab = app.buttons[id]
        require(tab, timeout: 5, "タブ \(id) が無い")
        tab.tap()
        sleep(1)
    }

    /// 「動画を編集する」の画面の道具: 場面(その他のタブの scenesButton)・字幕を直す(字幕のタブの editSubtitles)を押し、
    /// そのシート(名前 bar)が出るまで待つ。音楽(musicButton)は画面の中のタブ(シートは無い)なので、タブを開くだけ
    @MainActor
    func openEditTool(_ app: XCUIApplication, _ id: String, bar: String) {
        switch id {
        case "musicButton":
            openEditTab(app, "musicButton")
            require(app.buttons["musicAuto"], timeout: 5, "音楽の選び方が無い")
            return
        case "scenesButton":
            openEditTab(app, "editTab-other")
        case "editSubtitles":
            openEditTab(app, "editTab-subtitles")
        default:
            openEditScreen(app)
        }
        let tool = app.buttons[id]
        require(tool, timeout: 5, "\(id) が無い")
        if !tool.isHittable { app.swipeUp(); sleep(1) }
        tool.tap()
        XCTAssertTrue(app.navigationBars[bar].waitForExistence(timeout: 15), "\(bar) が出ない")
    }

    /// 「動画を編集する」の画面を ‹ で閉じる(直しがあれば「破棄して戻る」)。できあがりに戻るまで待つ
    @MainActor
    func closeEditScreen(_ app: XCUIApplication) {
        let back = app.buttons["editBack"]
        guard peek(back) != nil else { return }
        back.tap()
        let discard = app.buttons["破棄して戻る"]
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        XCTAssertTrue(app.staticTexts["editVideoTitle"].waitForNonExistence(timeout: 10), "動画を編集するの画面が閉じない")
        sleep(1)
    }

    /// できあがりの「AIに再編集を依頼」→ AIに再編集を依頼の画面を開く(2026-12-31 から。前は別のスタイルのシート。押すのは呼んだ側)
    @MainActor
    func openRestyle(_ app: XCUIApplication) {
        let row = app.buttons["restyleRow"]
        require(row, timeout: 10, "AIに再編集を依頼が無い")
        if !row.isHittable { app.swipeUp(); sleep(1) }
        row.tap()
        require(app.staticTexts["reeditTitle"], timeout: 15, "AIに再編集を依頼の画面が出ない")
    }

    /// ホーム画面(springboard)に出たアプリのアイコンを撮る(アイコンを実際の大きさで確かめるため)。アプリを閉じてから撮る
    @MainActor
    func snapHomeScreenIcon(_ name: String) {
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


    /// 識別子で 1 つ目の要素(型を問わない。詳細設定の切り替えの行は、読み上げでは「切り替え」の 1 つの要素)
    @MainActor
    func anyElement(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// 詳細設定の切り替えの行(字幕・撮影日。2027-01-02、オーナーの「押せるようにして」)を確かめる。詳細設定を開いた後に呼ぶ。
    /// 1) 今のスクロールのまま、読み上げの要素の枠(= 押せる所)を測ってログに出す(VAE-LAYOUT toggleHit。画面と重ねる絵に使う)。
    ///    高さ・幅 44pt 以上、2 つの行と、となり(詳細設定の行・BGM・画質)が重ならない
    /// 2) 行ごとに、戻るボタンの下から「1本にまとめる」の上までに入るようにスクロールして、「1本にまとめる」と重ならないこと・押せることを見て、
    ///    行の上の端の近く・下の端の近く(スイッチの無い左の方)を押して値が変わる(上で変わり、下で戻る)ことを確かめる
    @MainActor
    func checkDetailToggles(_ app: XCUIApplication, _ tag: String, file: StaticString = #filePath, line: UInt = #line) {
        let ids = ["subtitlesToggle", "titleToggle"]
        let neighbours = [("詳細設定", "detailsDisclosure"), ("BGM", "bgmPicker"), ("画質", "qualityPicker")]
        var frames: [(String, CGRect)] = []
        for id in ids {
            guard let s = peek(anyElement(app, id)) else {
                XCTFail("\(tag): \(id) が無い", file: file, line: line)
                continue
            }
            print("VAE-LAYOUT toggleHit \(tag) \(id) frame=\(s.frame) type=\(s.elementType.rawValue) value=\(String(describing: s.value)) label=\(s.label)")
            XCTAssertGreaterThanOrEqual(s.frame.height, 43.5, "\(tag): \(id) の押せる所の高さが 44pt より小さい(\(s.frame.height))", file: file, line: line)
            XCTAssertGreaterThanOrEqual(s.frame.width, 43.5, "\(tag): \(id) の押せる所の幅が 44pt より小さい(\(s.frame.width))", file: file, line: line)
            frames.append((id, s.frame))
        }
        for (name, id) in neighbours {
            guard let s = peek(anyElement(app, id)), !s.frame.isEmpty else { continue }
            print("VAE-LAYOUT toggleHit \(tag) \(id) frame=\(s.frame)")
            frames.append((name, s.frame))
        }
        if let w = peek(app.windows.firstMatch) { print("VAE-LAYOUT toggleHit \(tag) window=\(w.frame)") }
        // 読み上げの要素が行ごとに 1 つだけか(行の中に、ほかのスイッチの要素が残っていないか)
        for id in ids {
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: id).count, 1, "\(tag): \(id) の要素が 1 つでない", file: file, line: line)
        }
        let rowFrames = frames.filter { ids.contains($0.0) }.map(\.1)
        for sw in app.switches.allElementsBoundByIndex {
            guard let s = peek(sw) else { continue }
            print("VAE-LAYOUT toggleHit \(tag) switch id=\(s.identifier) label=\(s.label) frame=\(s.frame)")
            // 行の中に別のスイッチの要素があるとき: 名前・識別子のある物は読み上げが 2 つになるので失敗。名前も識別子も無い物は
            // (アプリは読み上げの要素にしていない UISwitch。UI テストの木には出ることがある)ログに残す
            if !ids.contains(s.identifier), rowFrames.contains(where: { $0.intersects(s.frame) }) {
                print("VAE-LAYOUT toggleHit \(tag) extra switch in row: id=\(s.identifier) label=\(s.label) frame=\(s.frame)")
                XCTAssertTrue(s.label.isEmpty && s.identifier.isEmpty,
                              "\(tag): 切り替えの行の中に、名前のある別のスイッチの要素がある(\(s.identifier) \(s.label) \(s.frame))", file: file, line: line)
            }
        }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let r = frames[i].1.intersection(frames[j].1)
                XCTAssertFalse(!r.isNull && r.width > 0.5 && r.height > 0.5,
                               "\(tag): \(frames[i].0) と \(frames[j].0) の押せる所が重なる(\(frames[i].1) / \(frames[j].1))", file: file, line: line)
            }
        }

        let start = app.buttons["startEdit"]
        for id in ids {
            let el = anyElement(app, id)
            guard let s = scrollIntoBand(el, app) else {
                XCTFail("\(tag): \(id) を画面の中に出せない", file: file, line: line)
                continue
            }
            if let b = peek(start) {
                let r = s.frame.intersection(b.frame)
                XCTAssertFalse(!r.isNull && r.width > 0.5 && r.height > 0.5,
                               "\(tag): \(id) と「1本にまとめる」が重なる(\(s.frame) / \(b.frame))", file: file, line: line)
            }
            XCTAssertTrue(el.isHittable, "\(tag): \(id) が押せない", file: file, line: line)
            let before = s.value as? String
            let f = s.frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // 左から 25%(文字の所。スイッチは右の端)、上の端・下の端から 3pt(行の外の、広げた間の所)
            let x = f.minX + f.width * 0.25
            for (edge, y, want) in [("上", f.minY + 3, false), ("下", f.maxY - 3, true)] {
                print("VAE-LAYOUT toggleHit \(tag) tap \(id) \(edge) at (\(x), \(y)) before=\(String(describing: el.value))")
                origin.withOffset(CGVector(dx: x, dy: y)).tap()
                let changed = waitFor(timeout: 3) { (self.peek(el)?.value as? String).map { ($0 == before) == want } ?? false }
                print("VAE-LAYOUT toggleHit \(tag) tap \(id) \(edge) after=\(String(describing: peek(el)?.value))")
                XCTAssertTrue(changed, "\(tag): \(id) の\(edge)の端の近くを押しても\(want ? "元に戻らない" : "切り替わらない")(値 \(String(describing: peek(el)?.value)))",
                              file: file, line: line)
            }
        }
    }

    /// 要素が、戻るボタンの下から「1本にまとめる」の上までに全部入るまで、少しずつスクロールする(入れば、そのときの様子を返す)
    @MainActor
    func scrollIntoBand(_ el: XCUIElement, _ app: XCUIApplication) -> XCUIElementSnapshot? {
        for _ in 0..<8 {
            guard let s = peek(el) else { return nil }
            let top = (peek(app.buttons["backButton"])?.frame.maxY ?? 100) + 8
            let bottom = (peek(app.buttons["startEdit"])?.frame.minY ?? app.frame.maxY) - 8
            let f = s.frame
            if f.minY >= top && f.maxY <= bottom { return s }
            // 上に隠れている → 下へ動かす(指を下へ)。下に隠れている → 上へ
            let dy: CGFloat = f.minY < top ? min(top - f.minY + 12, 220) : -min(f.maxY - bottom + 12, 220)
            print("VAE-LAYOUT scrollIntoBand \(el.identifier) frame=\(f) band=\(top)...\(bottom) drag=\(dy)")
            // 指は画面の左の端の近く(行・スイッチ・ボタンの無い所)から
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 12, dy: (top + bottom) / 2))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: 300, thenHoldForDuration: 0.3)
            sleep(1)
        }
        return nil
    }

    /// 条件が true になるまで待つ(0.2 秒ごと)
    @MainActor
    func waitFor(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        return condition()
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
