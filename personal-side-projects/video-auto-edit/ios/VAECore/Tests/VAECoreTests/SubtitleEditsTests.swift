import XCTest
@testable import VAECore

/// 字幕を後から直す(文字の修正・削除)の決まり。時刻は変えず、直した字幕だけ行を分け直す
final class SubtitleEditsTests: XCTestCase {
    let layout = SubtitleLayout.forCanvas(width: 1920, fontSize: 70)   // 横の書き出しと同じ(Q-37 で 54 → 70)

    func events() -> [SubtitleEvent] {
        [
            SubtitleEvent(s: 1.0, e: 2.4, lines: ["今日は駅前のカフェに来ました"], segStart: 0, segEnd: 5),
            SubtitleEvent(s: 2.5, e: 4.0, lines: ["ここのケーキが", "すごくおいしいんです"], segStart: 0, segEnd: 5),
            SubtitleEvent(s: 5.2, e: 6.6, lines: ["また来たいです"], segStart: 5, segEnd: 9),
        ]
    }

    func testStartsUnchangedAndApplyKeepsEverything() {
        let list = SubtitleEditList(events: events())
        XCTAssertEqual(list.items.map { $0.id }, [0, 1, 2])
        XCTAssertEqual(list.items[1].text, "ここのケーキが\nすごくおいしいんです")
        XCTAssertFalse(list.hasChanges)
        XCTAssertEqual(list.apply(to: events(), layout: layout), events())
    }

    func testEditingTextChangesOnlyThatLineAndKeepsTiming() {
        var list = SubtitleEditList(events: events())
        list.setText("今日は駅前の喫茶店に来ました", for: 0)
        XCTAssertTrue(list.hasChanges)
        XCTAssertEqual(list.editedCount, 1)
        let out = list.apply(to: events(), layout: layout)
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].lines, ["今日は駅前の喫茶店に来ました"])
        XCTAssertEqual(out[0].s, 1.0)
        XCTAssertEqual(out[0].e, 2.4)
        XCTAssertEqual(out[0].segStart, 0)
        XCTAssertEqual(out[0].segEnd, 5)
        XCTAssertEqual(Array(out[1...]), Array(events()[1...]))
    }

    func testWhitespaceAndLineBreakOnlyChangesAreNotEdits() {
        var list = SubtitleEditList(events: events())
        list.setText("  ここのケーキがすごくおいしいんです \n", for: 1)
        XCTAssertFalse(list.items[1].isEdited)
        XCTAssertFalse(list.hasChanges)
        XCTAssertEqual(list.apply(to: events(), layout: layout)[1].lines, ["ここのケーキが", "すごくおいしいんです"])
    }

    func testRemoveRestoreAndEmptyText() {
        var list = SubtitleEditList(events: events())
        list.remove(1)
        XCTAssertEqual(list.removedCount, 1)
        var out = list.apply(to: events(), layout: layout)
        XCTAssertEqual(out.map { $0.lines.joined() }, ["今日は駅前のカフェに来ました", "また来たいです"])
        list.restore(1)
        XCTAssertFalse(list.hasChanges)
        // 文字を空にした字幕も出さない。戻すと元の文字になる
        list.setText(" \n ", for: 2)
        XCTAssertTrue(list.items[2].isHidden)
        out = list.apply(to: events(), layout: layout)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.last?.lines, ["ここのケーキが", "すごくおいしいんです"])
        list.restore(2)
        XCTAssertEqual(list.items[2].text, "また来たいです")
        // 消した字幕に文字を入れると、出すことにする
        list.remove(0)
        list.setText("こんにちは", for: 0)
        XCTAssertFalse(list.items[0].removed)
        list.revertAll()
        XCTAssertFalse(list.hasChanges)
        list.setText("別の文", for: 0)
        list.remove(0)
        list.revert(0)
        XCTAssertEqual(list.items[0].text, "今日は駅前のカフェに来ました")
        XCTAssertFalse(list.items[0].removed)
    }

    func testUserLineBreaksAreKeptWhenTheyFit() {
        XCTAssertEqual(SubtitleEditList.lines(for: "ここのケーキが\nとてもおいしい", layout: layout), ["ここのケーキが", "とてもおいしい"])
        // 空の行・行の前後の空白・全角空白は取り除く。行の中の空白は 1 つに
        XCTAssertEqual(SubtitleEditList.lines(for: "\n  ABC　 DEF \n\n", layout: layout), ["ABC DEF"])
        // 改行が 3 行以上なら、つなげて自動の改行(2 行)に
        let three = SubtitleEditList.lines(for: "ここの\nケーキが\nすごくおいしいんです", layout: layout)
        XCTAssertEqual(three.count, 2)
        XCTAssertEqual(three.joined(), "ここのケーキがすごくおいしいんです")
    }

    func testLongTextIsRewrappedIntoTwoLinesOfAtMost16Chars() {
        let text = "ここのケーキがすごくおいしいので、また来たいです"
        let ls = SubtitleEditList.lines(for: text, layout: layout)
        XCTAssertEqual(ls.count, 2)
        XCTAssertEqual(ls.joined(), text)
        XCTAssertTrue(ls.allSatisfy { layout.fits($0) }, "\(ls)")
        XCTAssertNil(SubtitleEditList.problem(text, layout: layout))
    }

    func testProblemsForTooLongOrTooManyLines() {
        let long = String(repeating: "あ", count: 33)
        XCTAssertEqual(SubtitleEditList.problem(long, layout: layout), "32文字までにしてください（今は33文字）")
        XCTAssertEqual(SubtitleEditList.problem("一\n二\n三", layout: layout), "字幕は2行までです")
        XCTAssertNil(SubtitleEditList.problem("", layout: layout), "空 = 出さない。問題ではない")
        // 字数は足りても、狭い画面(縦の SNS)で 2 行に収まらない
        let narrow = SubtitleLayout.forCanvas(width: 360, fontSize: 36)
        XCTAssertNotNil(SubtitleEditList.problem(String(repeating: "漢", count: 30), layout: narrow))
        var list = SubtitleEditList(events: events())
        list.setText(long, for: 2)
        XCTAssertEqual(list.firstProblem(layout: layout)?.id, 2)
        list.remove(2)
        XCTAssertNil(list.firstProblem(layout: layout), "消した字幕の問題は数えない")
    }

    func testHardWrapNeverLosesText() {
        let narrow = SubtitleLayout.forCanvas(width: 360, fontSize: 36)
        let text = String(repeating: "漢", count: 30)
        let ls = SubtitleEditList.lines(for: text, layout: narrow)
        XCTAssertEqual(ls.joined(), text)
        XCTAssertGreaterThan(ls.count, 2)
        XCTAssertTrue(ls.allSatisfy { narrow.fits($0) })
    }
}
