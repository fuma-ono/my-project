import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』View 1 巡目が使う、表示用の純粋なロジックの単体テスト
// (アンケートの表示値・投稿カードの表示値・フィルタ行・コメントの枠・追加の文言)。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。日時は固定の now で検証する。

private enum ViewLogicFixtures {
    static let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func post(
        id: String = "p1",
        state: CommunityPostState = .published,
        title: String? = "タイトル",
        body: String? = "本文",
        author: String? = "FXトレーダーK",
        isMine: Bool? = false,
        pair: String? = "USD/JPY",
        event: String? = "米CPI",
        likes: Int? = 342,
        comments: Int? = 48,
        saves: Int? = 12,
        createdAt: Date = now.addingTimeInterval(-2 * 3600),
        editedAt: Date? = nil
    ) -> CommunityPost {
        CommunityPost(
            id: id,
            state: state,
            kind: .analysis,
            title: title,
            body: body,
            author: author.map { CommunityPostAuthor(id: "u1", handle: nil, displayName: $0) },
            isMine: isMine,
            fxPair: pair.map { CommunityPostPair(id: "pair", symbol: $0) },
            event: event.map { CommunityPostEvent(id: "event", name: $0, releaseDate: nil) },
            prediction: nil,
            likeCount: likes,
            commentCount: comments,
            saveCount: saves,
            likedByMe: false,
            savedByMe: false,
            createdAt: createdAt,
            editedAt: editedAt,
            attachments: nil
        )
    }

    static let options = [
        CommunityPollOption(id: "o3", label: "利上げ", position: 2),
        CommunityPollOption(id: "o1", label: "利下げ", position: 0),
        CommunityPollOption(id: "o2", label: "据え置き", position: 1)
    ]

    static func results(smallSample: Bool = false, percentages: [Double?] = [68, 24, 8]) -> CommunityPollResults {
        CommunityPollResults(
            totalVotes: smallSample ? 6 : 12_458,
            smallSample: smallSample,
            options: [
                CommunityPollResultOption(optionId: "o1", votes: 8_471, percentage: percentages[0]),
                CommunityPollResultOption(optionId: "o2", votes: 2_990, percentage: percentages[1]),
                CommunityPollResultOption(optionId: "o3", votes: 997, percentage: percentages[2])
            ]
        )
    }

    static func poll(
        status: CommunityPollStatus = .open,
        myOptionId: String? = nil,
        results: CommunityPollResults? = nil,
        closesIn seconds: TimeInterval = 2 * 86_400 + 600
    ) -> CommunityPoll {
        CommunityPoll(
            id: "poll1",
            kind: "OFFICIAL",
            question: "次回FOMCはどうなる?",
            status: status,
            eventId: nil,
            opensAt: now.addingTimeInterval(-86_400),
            closesAt: now.addingTimeInterval(seconds),
            options: options,
            resultsVisible: results != nil,
            myOptionId: myOptionId,
            results: results
        )
    }

    static func comment(
        state: CommunityCommentItemState = .published,
        isMine: Bool? = false,
        author: String? = "ユキ",
        body: String? = "コメント"
    ) -> CommunityCommentItem {
        CommunityCommentItem(
            id: "c1",
            postId: "p1",
            state: state,
            body: body,
            author: author.map { CommunityCommentAuthor(id: "u2", handle: nil, displayName: $0) },
            isMine: isMine,
            createdAt: now.addingTimeInterval(-3600)
        )
    }
}

// MARK: - 公式アンケート

final class CommunityPollDisplayTests: XCTestCase {
    private let now = ViewLogicFixtures.now

    func testOpenUnvotedHasNoResults() {
        let display = CommunityPollCardDisplay(poll: ViewLogicFixtures.poll(), now: now)

        XCTAssertEqual(display.status, .open)
        XCTAssertTrue(display.canVote)
        XCTAssertFalse(display.showsResults)
        XCTAssertNil(display.voterCountText)
        XCTAssertNil(display.myAnswerText)
        XCTAssertNil(display.centerPercentText)
        XCTAssertEqual(display.remainingText, "残り 2日")
        XCTAssertTrue(display.options.allSatisfy { $0.percentText == nil && $0.fraction == nil && $0.votesText == nil })
    }

    func testOptionsAreSortedByPosition() {
        let display = CommunityPollCardDisplay(poll: ViewLogicFixtures.poll(), now: now)

        XCTAssertEqual(display.options.map { $0.label }, ["利下げ", "据え置き", "利上げ"])
    }

    func testVotedShowsResultsAndMyAnswer() {
        let poll = ViewLogicFixtures.poll(myOptionId: "o1", results: ViewLogicFixtures.results())
        let display = CommunityPollCardDisplay(poll: poll, now: now)

        XCTAssertEqual(display.status, .voted)
        XCTAssertFalse(display.canVote)
        XCTAssertTrue(display.showsResults)
        XCTAssertEqual(display.myAnswerText, "あなたの回答: 利下げ")
        XCTAssertEqual(display.voterCountText, "12,458人が投票")
        XCTAssertEqual(display.options.map { $0.percentText }, ["68%", "24%", "8%"])
        XCTAssertEqual(display.options.first?.fraction ?? -1, 0.68, accuracy: 0.0001)
        XCTAssertEqual(display.options.map { $0.isMine }, [true, false, false])
        XCTAssertEqual(display.centerPercentText, "68%")
    }

    func testClosedShowsFinalResultsAndNoRemaining() {
        let poll = ViewLogicFixtures.poll(status: .closed, results: ViewLogicFixtures.results())
        let display = CommunityPollCardDisplay(poll: poll, now: now)

        XCTAssertEqual(display.status, .closed)
        XCTAssertFalse(display.canVote)
        XCTAssertNil(display.remainingText)
        XCTAssertTrue(display.showsResults)
    }

    func testClosedWinsOverVoted() {
        let poll = ViewLogicFixtures.poll(status: .closed, myOptionId: "o2", results: ViewLogicFixtures.results())

        XCTAssertEqual(CommunityPollCardDisplay(poll: poll, now: now).status, .closed)
    }

    func testSmallSampleHidesPercentages() {
        let poll = ViewLogicFixtures.poll(myOptionId: "o1", results: ViewLogicFixtures.results(smallSample: true, percentages: [nil, nil, nil]))
        let display = CommunityPollCardDisplay(poll: poll, now: now)

        XCTAssertTrue(display.isSmallSample)
        XCTAssertTrue(display.options.allSatisfy { $0.percentText == nil && $0.fraction == nil })
        XCTAssertEqual(display.options.first?.votesText, "8471票")
        XCTAssertNil(display.centerPercentText)
    }

    func testSmallSampleIgnoresPercentagesEvenIfServerSentThem() {
        // サーバーが小標本で割合を返しても、クライアントは出さない(票数だけ)。
        let poll = ViewLogicFixtures.poll(myOptionId: "o1", results: ViewLogicFixtures.results(smallSample: true, percentages: [50, 30, 20]))
        let display = CommunityPollCardDisplay(poll: poll, now: now)

        XCTAssertTrue(display.options.allSatisfy { $0.percentText == nil })
        XCTAssertNil(display.centerPercentText)
    }

    func testPercentRoundsToInteger() {
        XCTAssertEqual(CommunityPollCardDisplay.percentText(68.4), "68%")
        XCTAssertEqual(CommunityPollCardDisplay.percentText(68.5), "69%")
        XCTAssertEqual(CommunityPollCardDisplay.percentText(0), "0%")
    }

    func testRemainingText() {
        let base = now
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(2 * 86_400 + 5), now: base), "残り 2日")
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(86_400), now: base), "残り 1日")
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(86_399), now: base), "残り 23時間")
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(3_600), now: base), "残り 1時間")
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(3_599), now: base), "残り 59分")
        XCTAssertEqual(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(5), now: base), "残り 1分")
        XCTAssertNil(CommunityPollCardDisplay.remainingText(closesAt: base, now: base))
        XCTAssertNil(CommunityPollCardDisplay.remainingText(closesAt: base.addingTimeInterval(-10), now: base))
    }

    func testGroupedNumber() {
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(0), "0")
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(999), "999")
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(1_000), "1,000")
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(12_458), "12,458")
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(1_234_567), "1,234,567")
        XCTAssertEqual(CommunityPollCardDisplay.groupedNumber(-1_234), "-1,234")
    }

    func testListStateToSectionKind() {
        XCTAssertEqual(CommunityPollListState.loading.sectionKind, .loading)
        XCTAssertEqual(CommunityPollListState.empty.sectionKind, .empty)
        XCTAssertEqual(CommunityPollListState.error(.network).sectionKind, .error)
        XCTAssertEqual(CommunityPollListState.loaded([ViewLogicFixtures.poll()]).sectionKind, .polls)
    }
}

// MARK: - 投稿カード

final class CommunityPostCardDisplayTests: XCTestCase {
    private func display(_ post: CommunityPost) -> CommunityPostCardDisplay {
        CommunityPostCardDisplay(post: post, now: ViewLogicFixtures.now, timeZone: ViewLogicFixtures.tokyo)
    }

    func testPublishedPostShowsEverything() {
        let value = display(ViewLogicFixtures.post())

        XCTAssertNil(value.frame)
        XCTAssertFalse(value.isOwnHeld)
        XCTAssertEqual(value.authorName, "FXトレーダーK")
        XCTAssertEqual(value.avatarInitial, "F")
        XCTAssertEqual(value.timeText, "2時間前")
        XCTAssertEqual(value.pairText, "USD/JPY")
        XCTAssertEqual(value.eventText, "米CPI")
        XCTAssertEqual(value.likeCount, 342)
        XCTAssertEqual(value.commentCount, 48)
        XCTAssertEqual(value.saveCount, 12)
        XCTAssertFalse(value.isEdited)
    }

    func testNilCountsAreZero() {
        let value = display(ViewLogicFixtures.post(likes: nil, comments: nil, saves: nil))

        XCTAssertEqual(value.likeCount, 0)
        XCTAssertEqual(value.commentCount, 0)
        XCTAssertEqual(value.saveCount, 0)
    }

    func testNegativeCountsAreClampedToZero() {
        XCTAssertEqual(display(ViewLogicFixtures.post(likes: -3)).likeCount, 0)
    }

    func testEditedMark() {
        let value = display(ViewLogicFixtures.post(editedAt: ViewLogicFixtures.now.addingTimeInterval(-600)))

        XCTAssertTrue(value.isEdited)
    }

    func testOwnHeldPostShowsBodyWithBadge() {
        let value = display(ViewLogicFixtures.post(state: .held, isMine: true))

        XCTAssertNil(value.frame)
        XCTAssertTrue(value.isOwnHeld)
    }

    func testFrameKindsByState() {
        XCTAssertNil(CommunityPostFrameKind.kind(for: .published))
        XCTAssertNil(CommunityPostFrameKind.kind(for: .held))
        XCTAssertEqual(CommunityPostFrameKind.kind(for: .moderated), .unavailable)
        XCTAssertEqual(CommunityPostFrameKind.kind(for: .unknown), .unavailable)
        XCTAssertEqual(CommunityPostFrameKind.kind(for: .underReview), .underReview)
        XCTAssertEqual(CommunityPostFrameKind.kind(for: .deletedByAuthor), .deleted)
    }

    func testFrameTextsMatchTheMock() {
        XCTAssertEqual(CommunityPostFrameKind.unavailable.text.text, "この投稿は表示できません")
        XCTAssertEqual(CommunityPostFrameKind.underReview.text.text, "この投稿は確認中のため表示を制限しています")
        XCTAssertEqual(CommunityPostFrameKind.deleted.text.text, "この投稿は削除されました")
    }

    func testFramePostHasNoBodyAuthorOrReason() {
        // 枠では本文・投稿者が nil で届く(表示側は frame を見て出さない)。
        let value = display(ViewLogicFixtures.post(state: .moderated, title: nil, body: nil, author: nil, pair: nil, event: nil, likes: nil, comments: nil, saves: nil))

        XCTAssertEqual(value.frame, .unavailable)
        XCTAssertEqual(value.authorName, "")
        XCTAssertEqual(value.avatarInitial, "?")
    }

    func testAvatarInitial() {
        XCTAssertEqual(CommunityPostCardDisplay.initial(of: "為替の森"), "為")
        XCTAssertEqual(CommunityPostCardDisplay.initial(of: "  alice"), "A")
        XCTAssertEqual(CommunityPostCardDisplay.initial(of: ""), "?")
        XCTAssertEqual(CommunityPostCardDisplay.initial(of: "   "), "?")
    }

    func testBodyCollapsible() {
        XCTAssertFalse(CommunityPostCardDisplay.isCollapsible(nil))
        XCTAssertFalse(CommunityPostCardDisplay.isCollapsible("短い本文"))
        XCTAssertFalse(CommunityPostCardDisplay.isCollapsible(String(repeating: "あ", count: 44)))
        XCTAssertTrue(CommunityPostCardDisplay.isCollapsible(String(repeating: "あ", count: 45)))
        XCTAssertTrue(CommunityPostCardDisplay.isCollapsible("1行目\n2行目\n3行目"))
        XCTAssertFalse(CommunityPostCardDisplay.isCollapsible("1行目\n2行目"))
    }

    func testPredictionIsNotShown() {
        // 予想つきの投稿が届いても、表示用の値に予想は載らない(第 1 版は予想 OFF)。
        let post = CommunityPost(
            id: "p9", state: .published, kind: .prediction, title: nil, body: "本文",
            author: CommunityPostAuthor(id: "u1", handle: nil, displayName: "A"), isMine: false,
            fxPair: nil, event: nil,
            prediction: CommunityPostPrediction(direction: "UP", windowMinutes: 15, status: "UNVERIFIED"),
            likeCount: 0, commentCount: 0, saveCount: 0, likedByMe: false, savedByMe: false,
            createdAt: ViewLogicFixtures.now, editedAt: nil, attachments: nil
        )
        let value = display(post)

        XCTAssertNil(value.pairText)
        XCTAssertNil(value.eventText)
        XCTAssertNil(value.title)
    }
}

// MARK: - フィルタ行

final class CommunityFilterRowDisplayTests: XCTestCase {
    func testNoFilterSelectsNewest() {
        let row = CommunityFilterRowDisplay(filter: CommunityFeedFilter())

        XCTAssertTrue(row.isNewSelected)
        XCTAssertFalse(row.isPairSelected)
        XCTAssertFalse(row.isEventSelected)
    }

    func testPairFilterSelectsPair() {
        let row = CommunityFilterRowDisplay(filter: CommunityFeedFilter(fxPairId: "pair1"))

        XCTAssertFalse(row.isNewSelected)
        XCTAssertTrue(row.isPairSelected)
        XCTAssertFalse(row.isEventSelected)
    }

    func testBothFiltersSelectBoth() {
        let row = CommunityFilterRowDisplay(filter: CommunityFeedFilter(fxPairId: "pair1", eventId: "event1"))

        XCTAssertFalse(row.isNewSelected)
        XCTAssertTrue(row.isPairSelected)
        XCTAssertTrue(row.isEventSelected)
    }

    func testClearedFilterKeepsKind() {
        let filter = CommunityFeedFilter(fxPairId: "p", eventId: "e", kind: .analysis)
        let cleared = CommunityFilterRowDisplay.clearedFilter(from: filter)

        XCTAssertNil(cleared.fxPairId)
        XCTAssertNil(cleared.eventId)
        XCTAssertEqual(cleared.kind, .analysis)
    }

    func testRemovingOneConditionKeepsTheOther() {
        let filter = CommunityFeedFilter(fxPairId: "p", eventId: "e")

        XCTAssertEqual(CommunityFilterRowDisplay.removingPair(from: filter), CommunityFeedFilter(fxPairId: nil, eventId: "e"))
        XCTAssertEqual(CommunityFilterRowDisplay.removingEvent(from: filter), CommunityFeedFilter(fxPairId: "p", eventId: nil))
    }

    func testEventDateText() {
        XCTAssertEqual(CommunityEventFilterDisplay.dateText("2030-01-08"), "2030/01/08")
        XCTAssertEqual(CommunityEventFilterDisplay.dateText("2030-01-08", dateFormat: "YYYY-MM-DD"), "2030-01-08")
        XCTAssertEqual(CommunityEventFilterDisplay.dateText("2030-01-08T00:00:00Z"), "2030/01/08")
        XCTAssertNil(CommunityEventFilterDisplay.dateText(nil))
        XCTAssertNil(CommunityEventFilterDisplay.dateText("not a date"))
    }
}

// MARK: - コメント

final class CommunityCommentDisplayTests: XCTestCase {
    private func display(_ item: CommunityCommentItem) -> CommunityCommentDisplay {
        CommunityCommentDisplay(item: item, now: ViewLogicFixtures.now, timeZone: ViewLogicFixtures.tokyo)
    }

    func testPublishedOthersCommentCanBeModerated() {
        let value = display(ViewLogicFixtures.comment())

        XCTAssertNil(value.frame)
        XCTAssertEqual(value.authorName, "ユキ")
        XCTAssertEqual(value.avatarInitial, "ユ")
        XCTAssertEqual(value.timeText, "1時間前")
        XCTAssertEqual(value.blockableAuthorId, "u2")
        XCTAssertFalse(value.isOwn)
    }

    func testOwnCommentIsNotBlockable() {
        let value = display(ViewLogicFixtures.comment(isMine: true))

        XCTAssertTrue(value.isOwn)
        XCTAssertNil(value.blockableAuthorId)
    }

    func testOwnHeldCommentShowsBodyWithBadge() {
        let value = display(ViewLogicFixtures.comment(state: .held, isMine: true))

        XCTAssertNil(value.frame)
        XCTAssertTrue(value.isOwnHeld)
    }

    func testFrameStates() {
        XCTAssertEqual(display(ViewLogicFixtures.comment(state: .moderated, author: nil, body: nil)).frame, .unavailable)
        XCTAssertEqual(display(ViewLogicFixtures.comment(state: .underReview, author: nil, body: nil)).frame, .unavailable)
        XCTAssertEqual(display(ViewLogicFixtures.comment(state: .unknown, author: nil, body: nil)).frame, .unavailable)
        XCTAssertEqual(display(ViewLogicFixtures.comment(state: .deletedByAuthor, author: nil, body: nil)).frame, .deleted)
    }

    func testFrameTexts() {
        XCTAssertEqual(CommunityCommentDisplay.Frame.unavailable.text.text, "このコメントは表示できません")
        XCTAssertEqual(CommunityCommentDisplay.Frame.deleted.text.text, "このコメントは削除されました")
    }
}

// MARK: - 追加の文言

final class CommunityViewTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoAnnouncementWords() {
        for draft in CommunityViewText.all {
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "「\(draft.text)」に予告の語「\(word)」が含まれる")
            }
        }
    }

    func testNoSampleOrDraftMarkersOnScreen() {
        // 見本の「(サンプル)」「【仮・法務確認中】」は画面に出さない。
        for draft in CommunityViewText.all {
            XCTAssertFalse(draft.text.contains("サンプル"), draft.text)
            XCTAssertFalse(draft.text.contains("【仮"), draft.text)
        }
    }

    func testNoPredictionWords() {
        // 第 1 版は予想 OFF。追加の文言に予想の語を置かない(投稿の入口も「分析を投稿する」)。
        for draft in CommunityViewText.all {
            XCTAssertFalse(draft.text.contains("予想"), draft.text)
        }
    }

    func testMockWordingIsKept() {
        XCTAssertEqual(CommunityViewText.pillNew.text, "新着")
        XCTAssertEqual(CommunityViewText.pillPair.text, "通貨ペア別")
        XCTAssertEqual(CommunityViewText.pillEvent.text, "イベント別")
        XCTAssertEqual(CommunityViewText.clearCondition.text, "条件をクリア")
        XCTAssertEqual(CommunityViewText.pollEmptyTitle.text, "現在、実施中のアンケートはありません")
        XCTAssertEqual(CommunityViewText.pollMyAnswer("利下げ"), "あなたの回答: 利下げ")
        XCTAssertEqual(CommunityViewText.pollVoterCount("12,458"), "12,458人が投票")
    }

    func testAccessibilityHelpers() {
        XCTAssertEqual(CommunityViewText.a11yLikeButton(liked: false), "いいね")
        XCTAssertEqual(CommunityViewText.a11yLikeButton(liked: true), "いいねを外す")
        XCTAssertEqual(CommunityViewText.a11yCount("いいね", 342), "いいね 342件")
        XCTAssertEqual(CommunityViewText.a11yClearChip("USD/JPY"), "USD/JPYの絞り込みを解除")
    }
}

// MARK: - ハブ内のレイアウト規則(入口の一本化・アンケートの見出し・スクロール)

final class CommunityEmbeddedLayoutTests: XCTestCase {
    func testFabIsShownInBothEmbeddedAndStandalone() {
        XCTAssertTrue(CommunityComposeEntry.showsFab(embedded: true))
        XCTAssertTrue(CommunityComposeEntry.showsFab(embedded: false))
    }

    /// 丸い + の上端(帯の下端から 63+94px)と下の余白(10px)より多く空けて、最後のカードが覆われないようにする。
    func testListBottomPaddingClearsFab() {
        XCTAssertGreaterThanOrEqual(CommunityComposeEntry.reservedBottomPx, 63 + 94 + 10)
    }

    func testOpenPollHeaderShowsCalloutAndRemainingTimeBesideQuestion() {
        let display = CommunityPollCardDisplay(poll: ViewLogicFixtures.poll(), now: ViewLogicFixtures.now)
        XCTAssertEqual(CommunityPollCardView.headerCallout(display), CommunityViewText.pollCallout.text)
        XCTAssertFalse(CommunityPollCardView.showsClockInHeader(display))
        XCTAssertEqual(CommunityPollCardView.remainingChipText(display), "残り 2日")
    }

    func testVotedPollHasNoRemainingChip() {
        let poll = ViewLogicFixtures.poll(myOptionId: "o1", results: ViewLogicFixtures.results())
        let display = CommunityPollCardDisplay(poll: poll, now: ViewLogicFixtures.now)
        XCTAssertEqual(CommunityPollCardView.headerCallout(display), CommunityViewText.pollCallout.text)
        XCTAssertNil(CommunityPollCardView.remainingChipText(display))
    }

    func testPairLabelInsertsSlashForSixLetterSymbols() {
        XCTAssertEqual(CommunityPostCardDisplay.pairLabel("USDJPY"), "USD/JPY")
        XCTAssertEqual(CommunityPostCardDisplay.pairLabel("USD/JPY"), "USD/JPY")
    }

    func testProBadgeIsShownOnlyForProPlan() {
        XCTAssertTrue(StrategyAnalysisHubHeaderRules.showsProBadge(plan: .pro))
        XCTAssertFalse(StrategyAnalysisHubHeaderRules.showsProBadge(plan: .free))
        XCTAssertEqual(StrategyAnalysisHubHeaderRules.title, "イベント戦略分析")
    }

    func testBodyPreviewKeepsTwoShortLinesAndTruncatesLongOnes() {
        XCTAssertEqual(CommunityBodyPreview.collapsed("一行目\n二行目\n三行目"), "一行目\n二行目")
        let long = String(repeating: "あ", count: 200)
        let preview = CommunityBodyPreview.collapsed(long)
        XCTAssertTrue(preview.hasSuffix("…"))
        XCTAssertLessThanOrEqual(preview.count, 30 * 2 - 7 + 1)
    }

    func testOnlyCommunitySectionScrollsItself() {
        XCTAssertTrue(StrategyAnalysisLayout.usesOwnScroll(.communityAnalysis))
        XCTAssertFalse(StrategyAnalysisLayout.usesOwnScroll(.marketAnalysis))
        XCTAssertFalse(StrategyAnalysisLayout.usesOwnScroll(.priceRangeAnalysis))
        XCTAssertFalse(StrategyAnalysisLayout.usesOwnScroll(.eventAnalysis))
    }

    func testEmbeddedFeedUsesMockCardWidth() {
        // 見本(s1_01)どおり、ハブ内でもカード幅 220(左右の余白はカードの余白)で並べる。
        XCTAssertEqual(CommunityMetrics.feedHorizontalInset(embedded: true), CommunityMetrics.cardMargin)
        XCTAssertEqual(CommunityMetrics.feedHorizontalInset(embedded: false), CommunityMetrics.cardMargin)
        XCTAssertEqual(CommunityMetrics.composeBarHorizontalInset(embedded: true), CommunityMetrics.u(20))
        XCTAssertGreaterThan(CommunityMetrics.composeBarHorizontalInset(embedded: false), 0)
        XCTAssertLessThan(CommunityMetrics.filterRowVerticalInsets(embedded: true).top, 1)
        XCTAssertGreaterThan(CommunityMetrics.filterRowVerticalInsets(embedded: false).top, 0)
    }
}
