import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』Round 2A(ヘッダー・機能フラグ・マイメニュー)の純粋なロジックの単体テスト。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。

final class CommunityFeatureFlagsTests: XCTestCase {
    private func prediction(_ direction: String, minutes: Int = 15) -> CommunityPostPrediction {
        CommunityPostPrediction(direction: direction, windowMinutes: minutes, status: "UNVERIFIED")
    }

    private func post(prediction: CommunityPostPrediction?) -> CommunityPost {
        CommunityPost(
            id: "p1", state: .published, kind: .prediction, title: nil, body: "本文",
            author: CommunityPostAuthor(id: "u1", handle: nil, displayName: "A"), isMine: false,
            fxPair: nil, event: nil, prediction: prediction,
            likeCount: 0, commentCount: 0, saveCount: 0, likedByMe: false, savedByMe: false,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), editedAt: nil, attachments: nil
        )
    }

    private func display(_ post: CommunityPost, flags: CommunityFeatureFlags) -> CommunityPostCardDisplay {
        CommunityPostCardDisplay(
            post: post,
            now: Date(timeIntervalSince1970: 1_800_000_000),
            timeZone: TimeZone(identifier: "Asia/Tokyo")!,
            flags: flags
        )
    }

    func testDefaultsAreFailSafe() {
        let flags = CommunityFeatureFlags.default
        XCTAssertFalse(flags.predictionsEnabled)
        XCTAssertTrue(flags.pollsEnabled)
        XCTAssertFalse(flags.showsWithdrawalEntry)
        XCTAssertFalse(flags.showsPredictionInput)
        XCTAssertFalse(flags.showsPredictionTag)
    }

    func testPillTitleFollowsBothFlags() {
        XCTAssertEqual(CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: true).pollPillTitle, "投票")
        XCTAssertEqual(CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: true).pollPillTitle, "予想・投票")
        XCTAssertEqual(CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: false).pollPillTitle, "予想")
        XCTAssertNil(CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: false).pollPillTitle)
    }

    func testPollPillSelectionWhenPredictionsOff() {
        let flags = CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: true)
        let empty = CommunityFeedFilter()
        XCTAssertFalse(flags.isPollPillSelected(filter: empty, pollsOnly: false))
        XCTAssertTrue(flags.isPollPillSelected(filter: empty, pollsOnly: true))
        XCTAssertTrue(flags.isNewPillSelected(filter: empty, pollsOnly: false))
        XCTAssertFalse(flags.isNewPillSelected(filter: empty, pollsOnly: true))
        XCTAssertTrue(flags.pollsOnlyAfterPollPill)
        XCTAssertEqual(flags.filterAfterPollPill(from: CommunityFeedFilter(fxPairId: "p")), CommunityFeedFilter())
        XCTAssertFalse(flags.showsFeedList(pollsOnly: true))
        XCTAssertTrue(flags.showsFeedList(pollsOnly: false))
    }

    func testPollPillSelectionWhenPredictionsOn() {
        let flags = CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: true)
        let predictionFilter = flags.filterAfterPollPill(from: CommunityFeedFilter(eventId: "e"))
        XCTAssertEqual(predictionFilter, CommunityFeedFilter(kind: .prediction))
        XCTAssertTrue(flags.isPollPillSelected(filter: predictionFilter, pollsOnly: false))
        XCTAssertFalse(flags.isNewPillSelected(filter: predictionFilter, pollsOnly: false))
        XCTAssertFalse(flags.pollsOnlyAfterPollPill)
        XCTAssertTrue(flags.showsFeedList(pollsOnly: true))
    }

    func testPillNeverSelectedWhenHidden() {
        let flags = CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: false)
        XCTAssertFalse(flags.isPollPillSelected(filter: CommunityFeedFilter(), pollsOnly: true))
        XCTAssertTrue(flags.isNewPillSelected(filter: CommunityFeedFilter(), pollsOnly: true))
    }

    func testPollSectionNeedsPollsOnAndNoPairOrEvent() {
        let on = CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: true)
        let off = CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: false)
        XCTAssertTrue(on.showsPollSection(filter: CommunityFeedFilter()))
        XCTAssertFalse(on.showsPollSection(filter: CommunityFeedFilter(fxPairId: "p")))
        XCTAssertFalse(on.showsPollSection(filter: CommunityFeedFilter(eventId: "e")))
        XCTAssertFalse(off.showsPollSection(filter: CommunityFeedFilter()))
    }

    func testPredictionTagHiddenWhenFlagOff() {
        XCTAssertNil(CommunityFlagText.predictionTag(for: prediction("UP"), flags: .default))
        XCTAssertNil(display(post(prediction: prediction("UP")), flags: .default).predictionText)
    }

    func testPredictionTagWhenFlagOn() {
        let on = CommunityFeatureFlags(predictionsEnabled: true)
        XCTAssertEqual(CommunityFlagText.predictionTag(for: prediction("UP", minutes: 30), flags: on), "予想: 上昇(30分)")
        XCTAssertEqual(CommunityFlagText.predictionTag(for: prediction("DOWN"), flags: on), "予想: 下落(15分)")
        XCTAssertEqual(CommunityFlagText.predictionTag(for: prediction("SIDE", minutes: 0), flags: on), "予想")
        XCTAssertNil(CommunityFlagText.predictionTag(for: nil, flags: on))
        XCTAssertEqual(display(post(prediction: prediction("UP")), flags: on).predictionText, "予想: 上昇(15分)")
        XCTAssertNil(display(post(prediction: nil), flags: on).predictionText)
    }

    func testPredictionChipDirectionAndFlag() {
        let on = CommunityFeatureFlags(predictionsEnabled: true)
        XCTAssertEqual(CommunityFlagText.predictionChip(for: prediction("UP"), flags: on),
                       CommunityPredictionChip(direction: .up, label: "上昇予想"))
        XCTAssertEqual(CommunityFlagText.predictionChip(for: prediction("DOWN"), flags: on),
                       CommunityPredictionChip(direction: .down, label: "下落予想"))
        XCTAssertNil(CommunityFlagText.predictionChip(for: prediction("SIDE"), flags: on))
        XCTAssertNil(CommunityFlagText.predictionChip(for: nil, flags: on))
        XCTAssertNil(CommunityFlagText.predictionChip(for: prediction("UP"), flags: .default))
        XCTAssertEqual(display(post(prediction: prediction("DOWN")), flags: on).predictionChip?.label, "下落予想")
        XCTAssertNil(display(post(prediction: prediction("DOWN")), flags: .default).predictionChip)
    }
}

final class CommunityHeaderLogicTests: XCTestCase {
    func testUnreadDot() {
        XCTAssertFalse(CommunityHeaderDisplay.showsUnreadDot(unreadCount: 0))
        XCTAssertFalse(CommunityHeaderDisplay.showsUnreadDot(unreadCount: -1))
        XCTAssertTrue(CommunityHeaderDisplay.showsUnreadDot(unreadCount: 1))
        XCTAssertEqual(CommunityHeaderDisplay.bellAccessibilityLabel(unreadCount: 0), "お知らせ")
        XCTAssertEqual(CommunityHeaderDisplay.bellAccessibilityLabel(unreadCount: 3), "お知らせ(未読あり)")
    }

    func testMyMenuRowsHideWithdrawalByDefault() {
        XCTAssertEqual(
            CommunityMyMenuRow.rows(flags: .default),
            [.savedPosts, .ranking, .history, .blockedUsers, .displayName]
        )
        XCTAssertEqual(
            CommunityMyMenuRow.rows(flags: CommunityFeatureFlags(showsWithdrawalEntry: true)),
            [.savedPosts, .ranking, .history, .blockedUsers, .displayName, .withdrawal]
        )
    }

    func testHistoryNameIsShortEverywhere() {
        XCTAssertEqual(CommunityHeaderText.history.text, "分析履歴")
        XCTAssertEqual(CommunityRankingText.historyTitle.text, "分析履歴")
    }

    func testSettingsRowCountAddsCommunityRow() {
        let base = SettingsView.group1RowCount(purchasesEnabled: false, priceFeaturesEnabled: false)
        XCTAssertEqual(SettingsView.group1RowCount(purchasesEnabled: false, priceFeaturesEnabled: false, communityEnabled: true), base + 1)
        XCTAssertTrue(StrategyAnalysisEntryPolicy.isCommunityTabVisible)
    }

    func testEveryNoticeKeyHasItsOwnMessageAndUnknownIsGeneric() {
        let bases = CommunityNoticeBaseKey.allCases.filter { $0 != .unknown }
        XCTAssertEqual(bases.count, 9)
        var seen = Set<String>()
        for base in bases {
            let text = CommunityNoticeText.message(for: CommunityNoticeKey(raw: base.rawValue)).text
            XCTAssertNotEqual(text, CommunityNoticeText.generic.text)
            seen.insert(text)
        }
        XCTAssertEqual(seen.count, 9)
        XCTAssertEqual(
            CommunityNoticeText.message(for: CommunityNoticeKey(raw: "brand_new.x")).text,
            CommunityNoticeText.generic.text
        )
    }
}
