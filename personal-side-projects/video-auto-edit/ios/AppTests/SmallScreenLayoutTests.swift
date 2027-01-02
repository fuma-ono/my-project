import CoreGraphics
import XCTest
@testable import AIVideoEdit

/// 小さな iPhone・大きな文字のホームの並べ方(`HomeView.fit`・`ShortHomePlate`)。並び方そのものは UI テスト DeviceLayoutTests
/// (CI の layout ジョブ、SE・mini・16e・Plus・6.9 インチ)で、画面の中にあるか・重ならないか・44pt あるかを確かめる
final class SmallScreenLayoutTests: XCTestCase {
    /// 標準の文字の大きさの、絵の所より下の部品の高さの目安(pt。原画の画素 × k、「サンプルで試す」は 44pt)
    private func measured(k: CGFloat) -> (text: CGFloat, buttons: CGFloat, privacy: CGFloat) {
        (text: (29 + 190 + 28 + 42) * k, buttons: (129 + 26.5) * k + 44, privacy: 33 * k)
    }

    /// 縦横比が原画と同じ iPhone(6.9 インチ・Plus・16e・mini)の標準の文字では、ホームは原画どおり(絵を縮めない・ボタンを下に付けない)
    func testStandardPhonesKeepOwnerLayout() {
        for (w, h) in [(440.0, 956.0), (430.0, 932.0), (402.0, 874.0), (393.0, 852.0), (390.0, 844.0), (375.0, 812.0)] {
            let k = HomeView.k(column: OwnerArt.columnWidth(w), height: h)
            let m = measured(k: k)
            let fit = HomeView.fit(k: k, screenHeight: h, text: m.text, buttons: m.buttons, privacy: m.privacy)
            XCTAssertEqual(fit.cut, 0, "\(w)×\(h) で絵を縮めた")
            XCTAssertFalse(fit.sticky, "\(w)×\(h) でボタンを下に付けた")
        }
    }

    /// iPhone SE(375×667): 絵の所だけを縮めて、鍵の行まで 1 画面に入れる(ボタンは原画どおり見出しの下)
    func testSEShrinksOnlyTheArt() {
        let k = HomeView.k(column: 375, height: 667)
        let m = measured(k: k)
        let lift = OwnerArt.topLift(CGSize(width: 375, height: 667), k: k)
        XCTAssertEqual(lift, 29, accuracy: 1)
        let fit = HomeView.fit(k: k, screenHeight: 667, text: m.text, buttons: m.buttons, privacy: m.privacy, lift: lift)
        XCTAssertGreaterThan(fit.cut, 30)
        // 上を詰めた分だけ、絵を縮める量が減る
        XCTAssertLessThan(fit.cut, HomeView.fit(k: k, screenHeight: 667, text: m.text, buttons: m.buttons, privacy: m.privacy).cut)
        XCTAssertFalse(fit.sticky)
        let hero = (HomeLayout.heroBottom - HomeLayout.heroTop) * k
        XCTAssertLessThanOrEqual(fit.cut, hero * HomeLayout.maxHeroCut + 1)
        // 縮めた後の全体の高さが画面に入る
        let total = HomeLayout.heroBottom * k - lift - fit.cut + m.text + HomeLayout.buttonGap * k + m.buttons
            + HomeLayout.lockGap * k + m.privacy + HomeLayout.bottomMin * k
        XCTAssertLessThanOrEqual(total, 667 + 1)
        // 縮めた絵: 縦横の比は変えず(1 つの倍率)、絵の所の上の端から始まり、縮めた絵の所の下の端で終わる
        let s = ShortHomePlate.scale(k: k, cut: fit.cut)
        XCTAssertGreaterThanOrEqual(s, 1 - HomeLayout.maxHeroCut)
        XCTAssertLessThan(s, 1)
        XCTAssertEqual(ShortHomePlate.mapY(HomeLayout.heroTop, k: k, cut: fit.cut), HomeLayout.heroTop * k, accuracy: 0.01)
        XCTAssertEqual(ShortHomePlate.mapY(HomeLayout.heroBottom, k: k, cut: fit.cut), HomeLayout.heroBottom * k - fit.cut, accuracy: 0.5)
    }

    /// とても大きな文字で絵を縮めても入らないときは、主なボタンを画面の下に付ける(スクロールしないで押せる)
    func testLargeTextPinsButtons() {
        let k = HomeView.k(column: 375, height: 667)
        let m = measured(k: k)
        let fit = HomeView.fit(k: k, screenHeight: 667, text: m.text * 2.6, buttons: m.buttons * 2, privacy: m.privacy * 3)
        XCTAssertTrue(fit.sticky)
        let hero = (HomeLayout.heroBottom - HomeLayout.heroTop) * k
        XCTAssertLessThanOrEqual(fit.cut, (hero * HomeLayout.maxHeroCut).rounded(.up))
    }

    /// まだ測っていない最初の 1 回は原画どおり
    func testUnmeasuredKeepsOwnerLayout() {
        let fit = HomeView.fit(k: 0.44, screenHeight: 667, text: 0, buttons: 0, privacy: 0)
        XCTAssertEqual(fit.cut, 0)
        XCTAssertFalse(fit.sticky)
    }

    // MARK: 処理中

    /// 縦横比が原画と同じ iPhone では前と同じ(幅と高さの小さい方の倍率で、絵を出す)
    func testWorkingStandardPhonesUnchanged() {
        for (w, h) in [(440.0, 956.0), (430.0, 932.0), (393.0, 852.0), (390.0, 844.0), (375.0, 812.0)] {
            let fit = WorkingView.fit(width: w, height: h, ax: false, upper: 216, lower: 364)
            XCTAssertEqual(fit.k, max(0.40, min(OwnerArt.columnWidth(w) / OwnerArt.mockWidth, h / OwnerArt.screenHeight)), accuracy: 1e-9)
            XCTAssertTrue(fit.showArt, "\(w)×\(h) で絵が出ない")
            XCTAssertEqual(fit.shift, 0)
        }
    }

    /// iPhone SE: 前は絵を出さなかった。幅の倍率で、空きを詰めて絵を出す(ずらすのは少しだけ)。とても大きな文字では出さない
    func testWorkingSEShowsArt() {
        let fit = WorkingView.fit(width: 375, height: 667, ax: false, upper: 216, lower: 364)
        XCTAssertTrue(fit.showArt)
        XCTAssertEqual(fit.k, 375 / OwnerArt.mockWidth, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(fit.shift, WorkingLayout.maxArtShift * fit.k)
        // 見出しの上 + 見出しから下 + 最小の空きが画面に入る
        let top = WorkingLayout.titleTop * fit.k - fit.shift
        XCTAssertLessThanOrEqual(top + (216 + 364 + WorkingLayout.minGap) * fit.k, 667 + 0.5)
        XCTAssertFalse(WorkingView.fit(width: 375, height: 667, ax: true, upper: 216, lower: 364).showArt)
        // まだ測っていない最初の 1 回は前のまま(絵を出さない)
        XCTAssertFalse(WorkingView.fit(width: 375, height: 667, ax: false, upper: 0, lower: 0).showArt)
        // 文字が大きくて札が状態の表示にかかるほどずらすなら、絵は出さない
        XCTAssertFalse(WorkingView.fit(width: 375, height: 667, ax: false, upper: 700, lower: 600).showArt)
    }

    /// 縦の短い iPhone は SE(16:9)だけ。ほかの iPhone・iPad では上を詰めない(原画どおり)
    func testShortPhoneIsOnlySE() {
        XCTAssertTrue(OwnerArt.isShortPhone(CGSize(width: 375, height: 667)))
        for (w, h) in [(440.0, 956.0), (430.0, 932.0), (402.0, 874.0), (393.0, 852.0), (390.0, 844.0), (375.0, 812.0),
                       (1032.0, 1376.0), (820.0, 1180.0), (667.0, 375.0), (956.0, 440.0)] {
            let size = CGSize(width: w, height: h)
            XCTAssertFalse(OwnerArt.isShortPhone(size), "\(w)×\(h)")
            XCTAssertEqual(OwnerArt.topLift(size, k: OwnerArt.columnWidth(w) / OwnerArt.mockWidth), 0, "\(w)×\(h)")
        }
    }

    /// 大きな文字の見出しは文節の所でだけ折り返す(標準は原画どおりの文)
    func testHeadlineKeepsPhrasesTogether() {
        XCTAssertEqual(HomeView.headlineText(large: false), "撮った動画を、\n選ぶだけで1本に")
        let large = HomeView.headlineText(large: true)
        XCTAssertEqual(large.replacingOccurrences(of: "\u{2060}", with: ""), "撮った動画を、\n選ぶだけで1本に")
        XCTAssertTrue(large.contains("1\u{2060}本\u{2060}に"))
        XCTAssertFalse(large.contains("た\u{2060}動"), "文節の間では折り返せる")
    }
}
