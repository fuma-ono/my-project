import XCTest
@testable import FXEventAnalyzer

// みんなの分析 r53: 投稿詳細(注目価格帯・サムネイル・コメントのいいね/並び/返信)とランキング(メダル・一言・フォロー)の単体テスト。
// 新しい項目はどれも任意(古いサーバーでも decode できる)。

final class CommunityDetailRankingR53Tests: XCTestCase {
    // MARK: 投稿の新しい項目

    func testPostDecodesFocusPriceBandAndThumbnailAttachment() {
        let post = CommunityPreviewFixtures.decode(CommunityPost.self, CommunityPreviewFixtures.postCPI)
        XCTAssertEqual(post.focusPriceBand, CommunityPostPriceBand(low: "149.5", high: "150"))
        XCTAssertEqual(post.focusPriceBand?.text(pairSymbol: post.fxPair?.symbol), "149.50 – 150.00")
        XCTAssertEqual(post.attachments?.count, 1)
    }

    func testOlderPostWithoutTheNewFieldsStillDecodes() {
        let post = CommunityPreviewFixtures.decode(CommunityPost.self, CommunityPreviewFixtures.postOwn)
        XCTAssertNil(post.focusPriceBand)
        XCTAssertEqual(post.attachments, [])
    }

    func testAttachmentToleratesUnknownShape() throws {
        let json = #"[ { "url": "https://example.com/a.png", "thumbnail_url": "https://example.com/t.png" }, { "kind": "x" } ]"#
        let list = try JSONDecoder().decode([CommunityPostAttachment].self, from: Data(json.utf8))
        XCTAssertEqual(list[0].thumbnailUrl, "https://example.com/t.png")
        XCTAssertEqual(list[0].url, "https://example.com/a.png")
        XCTAssertNil(list[1].url)
    }

    // MARK: コメントの新しい項目

    func testCommentDecodesLikeAndReplyFields() {
        let page = CommunityPreviewFixtures.decode(CommunityCommentPage.self, CommunityPreviewFixtures.commentPage)
        XCTAssertEqual(page.items[0].likeCount, 12)
        XCTAssertEqual(page.items[0].likedByMe, false)
        XCTAssertEqual(page.items[0].replyCount, 2)
        XCTAssertNil(page.items[0].parentCommentId)
        XCTAssertTrue(page.items[0].supportsLike)
        XCTAssertEqual(page.items[1].likedByMe, true)
    }

    func testCommentWithoutTheFieldsHidesLikeControls() {
        let item = CommunityCommentFixtures.comment("c1")
        XCTAssertFalse(item.supportsLike)
        let display = CommunityCommentDisplay(item: item, now: Date(), timeZone: TimeZone(identifier: "UTC") ?? .current)
        XCTAssertFalse(display.supportsLike)
        XCTAssertNil(display.likeCount)
        XCTAssertFalse(display.isReply)
    }

    func testReplyIsMarkedAsReply() {
        var item = CommunityCommentFixtures.comment("c2")
        item.parentCommentId = "c1"
        item.likeCount = 0
        let display = CommunityCommentDisplay(item: item, now: Date(), timeZone: TimeZone(identifier: "UTC") ?? .current)
        XCTAssertTrue(display.isReply)
        XCTAssertTrue(display.supportsLike)
        XCTAssertEqual(display.likeCount, 0)
    }

    // MARK: サービス

    func testFetchCommentsSendsSortOnlyWhenGiven() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentPage(items: [], nextCursor: nil))
        _ = try await CommunityCommentService(apiClient: apiClient).fetchComments(postId: "p1", sort: .popular)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "sort" })?.value, "popular")
        _ = try await CommunityCommentService(apiClient: apiClient).fetchComments(postId: "p1")
        XCTAssertNil(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "sort" }))
    }

    func testLikeAndUnlikeUsePutAndDelete() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentLikeResult(liked: true, likeCount: 4))
        let liked = try await CommunityCommentService(apiClient: apiClient).like(commentId: "c1")
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/comments/c1/like")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        XCTAssertEqual(liked.likeCount, 4)
        apiClient.result = .success(CommunityCommentLikeResult(liked: false, likeCount: 3))
        let unliked = try await CommunityCommentService(apiClient: apiClient).unlike(commentId: "c1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
        XCTAssertFalse(unliked.liked)
    }

    func testReplySendsParentCommentId() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityCommentFixtures.comment("c9", isMine: true))
        _ = try await CommunityCommentService(apiClient: apiClient).create(postId: "p1", body: "返信です", parentCommentId: "c1")
        let body = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(object?["parent_comment_id"] as? String, "c1")
        XCTAssertEqual(object?["body"] as? String, "返信です")
    }

    // MARK: 一覧の ViewModel

    @MainActor
    func testToggleLikeIsOptimisticAndRollsBackOnFailure() async {
        var item = CommunityCommentFixtures.comment("c1")
        item.likeCount = 3
        item.likedByMe = false
        let apiClient = MockAPIClient()
        apiClient.results["community/posts/p1/comments"] = .success(CommunityCommentPage(items: [item], nextCursor: nil))
        apiClient.results["community/comments/c1/like"] = .success(CommunityCommentLikeResult(liked: true, likeCount: 4))
        let list = CommunityCommentListViewModel(service: CommunityCommentService(apiClient: apiClient), postId: "p1")
        await list.load()
        XCTAssertTrue(list.supportsExtras)

        await list.toggleLike(commentId: "c1")
        guard case .loaded(let after) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(after[0].likeCount, 4)
        XCTAssertEqual(after[0].likedByMe, true)

        apiClient.results["community/comments/c1/like"] = .failure(APIError.server(code: .internalError, message: "m", httpStatus: 500))
        await list.toggleLike(commentId: "c1")
        guard case .loaded(let rolledBack) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(rolledBack[0].likeCount, 4)
        XCTAssertEqual(rolledBack[0].likedByMe, true)
    }

    @MainActor
    func testServerWithoutLikeFieldsDoesNotSupportLike() async {
        let apiClient = MockAPIClient()
        apiClient.results["community/posts/p1/comments"] = .success(CommunityCommentFixtures.page(["c1"], nextCursor: nil))
        let list = CommunityCommentListViewModel(service: CommunityCommentService(apiClient: apiClient), postId: "p1")
        await list.load()
        // 既定の並びは最新(sort=latest)。
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "sort" })?.value, "latest")
        await list.toggleLike(commentId: "c1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
    }

    @MainActor
    func testSelectingPopularReloadsWithSort() async {
        var item = CommunityCommentFixtures.comment("c1")
        item.likeCount = 1
        let apiClient = MockAPIClient()
        apiClient.results["community/posts/p1/comments"] = .success(CommunityCommentPage(items: [item], nextCursor: nil))
        let list = CommunityCommentListViewModel(service: CommunityCommentService(apiClient: apiClient), postId: "p1")
        await list.load()
        await list.select(sort: .popular)
        XCTAssertEqual(list.sort, .popular)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "sort" })?.value, "popular")
    }

    // MARK: 文言

    func testCommentsHeadingWithCount() {
        XCTAssertEqual(CommunityViewText.commentsHeadingWithCount(48), "コメント (48)")
        XCTAssertEqual(CommunityViewText.sortTitle(.latest), "最新のコメント")
        XCTAssertEqual(CommunityViewText.sortChoice(.popular), "人気")
    }

    // MARK: ランキング

    func testRankingAuthorDecodesBioAndFollowedByMe() {
        let response = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity)
        XCTAssertEqual(response.items[0].author.bio, "米指標の発表後の値動きを中心に分析しています。")
        XCTAssertEqual(response.items[0].author.followedByMe, false)
        XCTAssertNil(response.items[1].author.bio)
    }

    func testMedalOnlyForTopThree() {
        XCTAssertNotNil(CommunityRankingMedal.medal(for: 1))
        XCTAssertNotNil(CommunityRankingMedal.medal(for: 3))
        XCTAssertNil(CommunityRankingMedal.medal(for: 4))
    }

    func testPopularityShortLine() {
        let response = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity)
        XCTAssertEqual(CommunityRankingText.popularityShortLine(response.items[0].metrics), "いいね 342・フォロワー 0")
    }

    func testCardMetricLineMatchesDesign() {
        let response = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularityDesign)
        XCTAssertEqual(response.items.count, 5)
        XCTAssertEqual(CommunityRankingText.cardMetricLine(type: .popularity, metrics: response.items[0].metrics), "いいね 2,842 ・ フォロワー 0")
        XCTAssertEqual(CommunityRankingText.cardMetricLine(type: .streak, metrics: CommunityRankingMetrics(
            score: nil, likeTotal: nil, followerCount: nil, postCount: nil, currentStreak: 5, longestStreak: 9,
            activeWeeks: 20, hitRate: nil, graded: nil, hits: nil, misses: nil, draws: nil)), "連続 5週 ・ 最長 9週")
    }

    @MainActor
    func testFollowRegistryKeepsOneModelPerAuthorId() {
        let registry = CommunityFollowRegistry(service: CommunityFollowService(apiClient: MockAPIClient()))
        let first = registry.viewModel(authorId: "a1", initial: CommunityFollowState(following: false))
        let second = registry.viewModel(authorId: "a1", initial: CommunityFollowState(following: true))
        XCTAssertTrue(first === second)
        XCTAssertFalse(second.state.following)
    }
}
