import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』表示整形(日時・文字数カウンター)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。
// 日時は固定の now とタイムゾーンで検証する(端末の時計・ロケール設定に依存させない)。

// MARK: - 日時

final class CommunityDisplayDateTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, in zone: TimeZone? = nil) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone ?? tokyo
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: components)!
    }

    private var now: Date { date(2026, 12, 7, 14, 20) }

    private func relative(_ value: Date, now override: Date? = nil, zone: TimeZone? = nil) -> String {
        CommunityDisplayDate.relative(value, now: override ?? now, timeZone: zone ?? tokyo)
    }

    func testJustNowUnderOneMinute() {
        XCTAssertEqual(relative(now.addingTimeInterval(-30)), "たった今")
        XCTAssertEqual(relative(now.addingTimeInterval(-59)), "たった今")
        XCTAssertEqual(relative(now), "たった今")
    }

    func testFutureDateIsJustNow() {
        // 端末とサーバーの時計のずれで未来になった値。
        XCTAssertEqual(relative(now.addingTimeInterval(120)), "たった今")
    }

    func testMinutesAgo() {
        XCTAssertEqual(relative(now.addingTimeInterval(-60)), "1分前")
        XCTAssertEqual(relative(now.addingTimeInterval(-3 * 60)), "3分前")
        XCTAssertEqual(relative(now.addingTimeInterval(-(59 * 60 + 59))), "59分前")
    }

    func testHoursAgo() {
        XCTAssertEqual(relative(now.addingTimeInterval(-3600)), "1時間前")
        XCTAssertEqual(relative(now.addingTimeInterval(-2 * 3600)), "2時間前")
        XCTAssertEqual(relative(now.addingTimeInterval(-(24 * 3600 - 1))), "23時間前")
    }

    func testYesterday() {
        // ちょうど 24 時間前は時間表記を過ぎ、暦で昨日。
        XCTAssertEqual(relative(date(2026, 12, 6, 14, 20)), "昨日")
        XCTAssertEqual(relative(date(2026, 12, 6, 0, 5)), "昨日")
    }

    func testYesterdayFollowsTimeZone() {
        // 同じ 2 つの時刻でも、暦の日はタイムゾーンで変わる。
        let created = date(2026, 12, 6, 23, 30) // JST 12/06 23:30 = UTC 12/06 14:30
        let current = date(2026, 12, 8, 0, 30) // JST 12/08 00:30 = UTC 12/07 15:30(25 時間後)
        XCTAssertEqual(CommunityDisplayDate.relative(created, now: current, timeZone: tokyo), "12/06 23:30")
        XCTAssertEqual(CommunityDisplayDate.relative(created, now: current, timeZone: utc), "昨日")
    }

    func testAbsoluteSameYear() {
        XCTAssertEqual(relative(date(2026, 12, 5, 9, 5)), "12/05 09:05")
        XCTAssertEqual(relative(date(2026, 1, 2, 23, 59)), "01/02 23:59")
    }

    func testAbsoluteOtherYearIncludesYear() {
        XCTAssertEqual(relative(date(2025, 12, 5, 9, 5)), "2025/12/05 09:05")
    }

    func testAbsoluteFollowsDateFormatSetting() {
        let created = date(2025, 12, 5, 9, 5)
        XCTAssertEqual(
            CommunityDisplayDate.absolute(created, now: now, timeZone: tokyo, dateFormat: "YYYY-MM-DD"),
            "2025-12-05 09:05"
        )
        XCTAssertEqual(
            CommunityDisplayDate.absolute(created, now: now, timeZone: tokyo, dateFormat: "MM/DD/YYYY"),
            "12/05/2025 09:05"
        )
        let sameYear = date(2026, 12, 5, 9, 5)
        XCTAssertEqual(
            CommunityDisplayDate.absolute(sameYear, now: now, timeZone: tokyo, dateFormat: "YYYY年M月D日"),
            "12月5日 09:05"
        )
    }

    func testAbsoluteTwelveHourSetting() {
        let text = CommunityDisplayDate.absolute(date(2026, 12, 5, 9, 5), now: now, timeZone: tokyo, timeFormat: "12H")
        XCTAssertTrue(text.hasPrefix("12/05 "), text)
        XCTAssertTrue(text.contains("9:05"), text)
        XCTAssertFalse(text.contains("09:05"), text)
    }

    func testAbsoluteUsesTimeZone() {
        // UTC 12/05 16:00 は JST では 12/06 01:00。
        let created = date(2026, 12, 5, 16, 0, in: utc)
        XCTAssertEqual(CommunityDisplayDate.absolute(created, now: now, timeZone: tokyo), "12/06 01:00")
        XCTAssertEqual(CommunityDisplayDate.absolute(created, now: now, timeZone: utc), "12/05 16:00")
    }

    func testDateOnlyHasYear() {
        XCTAssertEqual(CommunityDisplayDate.dateOnly(date(2026, 12, 7, 14, 20), timeZone: tokyo), "2026/12/07")
        XCTAssertEqual(
            CommunityDisplayDate.dateOnly(date(2026, 12, 7, 14, 20), timeZone: tokyo, dateFormat: "YYYY-MM-DD"),
            "2026-12-07"
        )
    }

    func testEditRemainingRoundsUp() {
        XCTAssertEqual(CommunityDisplayDate.editRemainingText(postCreatedAt: now, now: now), "あと 15 分")
        XCTAssertEqual(CommunityDisplayDate.editRemainingText(postCreatedAt: now.addingTimeInterval(-4 * 60), now: now), "あと 11 分")
        // 残り 30 秒は「あと 1 分」(0 分と出さない)。
        XCTAssertEqual(CommunityDisplayDate.editRemainingText(postCreatedAt: now.addingTimeInterval(-(14 * 60 + 30)), now: now), "あと 1 分")
    }

    func testEditRemainingIsNilAtAndAfterDeadline() {
        XCTAssertNil(CommunityDisplayDate.editRemainingText(postCreatedAt: now.addingTimeInterval(-15 * 60), now: now))
        XCTAssertNil(CommunityDisplayDate.editRemainingText(postCreatedAt: now.addingTimeInterval(-60 * 60), now: now))
    }
}

// MARK: - 文字数カウンター

final class CommunityDisplayCounterTests: XCTestCase {
    private func repeated(_ count: Int) -> String {
        String(repeating: "あ", count: count)
    }

    func testLimitsReferenceTheValidationConstants() {
        XCTAssertEqual(CommunityDisplayCounter.title("").limit, CommunityComposerLimits.titleMaxLength)
        XCTAssertEqual(CommunityDisplayCounter.body("").limit, CommunityComposerLimits.bodyMaxLength)
        XCTAssertEqual(CommunityDisplayCounter.comment("").limit, CommunityCommentValidation.maxLength)
        XCTAssertEqual(CommunityDisplayCounter.displayName("").limit, CommunityMeProfileValidation.maxLength)
        // 設計資料の値(タイトル 40・本文 400・コメント 200・表示名 24)とも一致する。
        XCTAssertEqual(
            [
                CommunityDisplayCounter.title("").limit,
                CommunityDisplayCounter.body("").limit,
                CommunityDisplayCounter.comment("").limit,
                CommunityDisplayCounter.displayName("").limit,
            ],
            [40, 400, 200, 24]
        )
    }

    func testTextFormat() {
        XCTAssertEqual(CommunityDisplayCounter.comment(repeated(27)).text, "27 / 200")
        XCTAssertEqual(CommunityDisplayCounter.displayName("abc").text, "3 / 24")
        // 表示名の画面の既存のカウンター表記と同じ形。
        XCTAssertEqual(CommunityDisplayCounter.displayName(repeated(9)).text, CommunityMeProfileStrings.counter(9))
    }

    func testCountsTrimmedCodePoints() {
        XCTAssertEqual(CommunityDisplayCounter.comment("  abc \n").count, 3)
        XCTAssertEqual(CommunityDisplayCounter.comment("   \n ").count, 0)
        // コードポイントで数える(絵文字の結合は構成要素ごと)。家族の絵文字 = 3 + ZWJ 2 = 5。
        XCTAssertEqual(CommunityDisplayCounter.comment("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}").count, 5)
        // 内側の改行は 1 文字として数える(正規化しない)。
        XCTAssertEqual(CommunityDisplayCounter.body("a\nb").count, 3)
    }

    func testCountMatchesValidationCount() {
        let sample = "米CPI \u{1F600} 発表後\n見通し"
        XCTAssertEqual(
            CommunityDisplayCounter.comment(sample).count,
            CommunityCommentValidation.count(of: CommunityCommentValidation.trimmed(sample))
        )
        XCTAssertEqual(
            CommunityDisplayCounter.body(sample).count,
            CommunityComposerLimits.count(of: CommunityComposerLimits.trimmed(sample))
        )
    }

    func testEmphasisStartsAtEightyPercentForComment() {
        XCTAssertEqual(CommunityDisplayCounter.comment(repeated(159)).level, .normal)
        XCTAssertEqual(CommunityDisplayCounter.comment(repeated(160)).level, .emphasized)
        XCTAssertEqual(CommunityDisplayCounter.comment(repeated(200)).level, .emphasized)
        XCTAssertEqual(CommunityDisplayCounter.comment(repeated(201)).level, .over)
    }

    func testEmphasisBoundariesForOtherLimits() {
        XCTAssertEqual(CommunityDisplayCounter.title(repeated(31)).level, .normal)
        XCTAssertEqual(CommunityDisplayCounter.title(repeated(32)).level, .emphasized)
        XCTAssertEqual(CommunityDisplayCounter.title(repeated(41)).level, .over)
        XCTAssertEqual(CommunityDisplayCounter.body(repeated(319)).level, .normal)
        XCTAssertEqual(CommunityDisplayCounter.body(repeated(320)).level, .emphasized)
        // 24 の 80% は 19.2。19 は通常、20 から強調。
        XCTAssertEqual(CommunityDisplayCounter.displayName(repeated(19)).level, .normal)
        XCTAssertEqual(CommunityDisplayCounter.displayName(repeated(20)).level, .emphasized)
    }

    func testEmptyIsNormal() {
        XCTAssertEqual(CommunityDisplayCounter.comment("").level, .normal)
        XCTAssertEqual(CommunityDisplayCounter.comment("").text, "0 / 200")
    }

    func testRemainingAndIsOver() {
        XCTAssertEqual(CommunityDisplayCounter(count: 27, limit: 200).remaining, 173)
        XCTAssertFalse(CommunityDisplayCounter(count: 200, limit: 200).isOver)
        XCTAssertEqual(CommunityDisplayCounter(count: 203, limit: 200).remaining, -3)
        XCTAssertTrue(CommunityDisplayCounter(count: 203, limit: 200).isOver)
    }

    func testNegativeInputsAreClamped() {
        let counter = CommunityDisplayCounter(count: -5, limit: -1)
        XCTAssertEqual(counter.count, 0)
        XCTAssertEqual(counter.limit, 0)
        XCTAssertEqual(counter.level, .normal)
    }

    func testAccessibilityValue() {
        XCTAssertEqual(CommunityDisplayCounter(count: 27, limit: 200).accessibilityValue, "27 文字。上限は 200 文字です。")
        XCTAssertEqual(CommunityDisplayCounter(count: 203, limit: 200).accessibilityValue, "上限を 3 文字超えています。")
        XCTAssertFalse(CommunityDisplayCounter(count: 27, limit: 200).accessibilityValue.contains("/"))
    }
}
