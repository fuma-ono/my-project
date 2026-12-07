import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』穴 2・4(投稿詳細の ViewModel・いいね保存の橋渡し)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

final class CommunityReactionStateBridgeTests: XCTestCase {
    func testStateFromPostUsesTheFlagsAndCounts() {
        let post = CommunityPost(
            id: "p1", state: .published, kind: .analysis, title: "t", body: "b", author: nil, isMine: false,
            fxPair: nil, event: nil, prediction: nil, likeCount: 7, commentCount: 1, saveCount: 3,
            likedByMe: true, savedByMe: false, createdAt: CommunityFeedFixtures.sampleDate, editedAt: nil, attachments: []
        )

        XCTAssertEqual(
            CommunityReactionState(from: post),
            CommunityReactionState(liked: true, likeCount: 7, saved: false, saveCount: 3)
        )
    }

    func testNilFieldsBecomeNotLikedAndZero() {
        let frame = CommunityPost(
            id: "p2", state: .moderated, kind: nil, title: nil, body: nil, author: nil, isMine: nil,
            fxPair: nil, event: nil, prediction: nil, likeCount: nil, commentCount: nil, saveCount: nil,
            likedByMe: nil, savedByMe: nil, createdAt: CommunityFeedFixtures.sampleDate, editedAt: nil, attachments: nil
        )

        XCTAssertEqual(
            CommunityReactionState(from: frame),
            CommunityReactionState(liked: false, likeCount: 0, saved: false, saveCount: 0)
        )
    }

    func testNegativeCountsAreClampedToZero() {
        let post = CommunityPost(
            id: "p3", state: .published, kind: .analysis, title: "t", body: "b", author: nil, isMine: false,
            fxPair: nil, event: nil, prediction: nil, likeCount: -2, commentCount: 0, saveCount: -1,
            likedByMe: false, savedByMe: true, createdAt: CommunityFeedFixtures.sampleDate, editedAt: nil, attachments: []
        )

        let state = CommunityReactionState(from: post)

        XCTAssertEqual(state.likeCount, 0)
        XCTAssertEqual(state.saveCount, 0)
        XCTAssertTrue(state.saved)
    }
}

@MainActor
final class CommunityPostDetailViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient, postId: String = "p1", initial: CommunityPost? = nil) -> CommunityPostDetailViewModel {
        CommunityPostDetailViewModel(
            postService: CommunityPostService(apiClient: apiClient),
            commentService: CommunityCommentService(apiClient: apiClient),
            reactionService: CommunityReactionService(apiClient: apiClient),
            postId: postId,
            initialPost: initial
        )
    }

    private func likedPost(_ id: String = "p1", likeCount: Int = 4) -> CommunityPost {
        CommunityPost(
            id: id, state: .published, kind: .analysis, title: "タイトル", body: "本文", author: nil, isMine: false,
            fxPair: nil, event: nil, prediction: nil, likeCount: likeCount, commentCount: 0, saveCount: 0,
            likedByMe: true, savedByMe: false, createdAt: CommunityFeedFixtures.sampleDate, editedAt: nil, attachments: []
        )
    }

    func testWithoutInitialPostStartsLoadingWithNoReaction() {
        let viewModel = makeViewModel(SequentialMockAPIClient([]))

        XCTAssertEqual(viewModel.state, .loading)
        XCTAssertNil(viewModel.reaction)
        XCTAssertNil(viewModel.post)
    }

    func testInitialPostIsShownAtOnceAndSeedsTheReaction() {
        let viewModel = makeViewModel(SequentialMockAPIClient([]), initial: likedPost())

        XCTAssertEqual(viewModel.state, .loaded(likedPost()))
        XCTAssertEqual(viewModel.reaction?.state, CommunityReactionState(liked: true, likeCount: 4, saved: false, saveCount: 0))
    }

    func testLoadFetchesThePostThenTheComments() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.post("p1"),
            CommunityCommentFixtures.page(["c1", "c2"], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(CommunityFeedFixtures.post("p1")))
        XCTAssertEqual(viewModel.comments.state, .loaded([CommunityCommentFixtures.comment("c1"), CommunityCommentFixtures.comment("c2")]))
        XCTAssertEqual(apiClient.endpoints.map { $0.path }, ["community/posts/p1", "community/posts/p1/comments"])
        XCTAssertNotNil(viewModel.reaction)
        XCTAssertFalse(viewModel.isRefreshing)
    }

    func testEmptyCommentsAreEmpty() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.post("p1"),
            CommunityCommentFixtures.page([], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.comments.state, .empty)
    }

    func testNotFoundBecomesNotFoundAndSkipsTheComments() async {
        let apiClient = SequentialMockAPIClient([
            APIError.server(code: .notFound, message: "Post not found.", httpStatus: 404),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .notFound)
        XCTAssertNil(viewModel.reaction)
        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testFailureWithoutInitialPostIsAnErrorThatCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            APIError.server(code: .internalError, message: "x", httpStatus: 500),
            CommunityFeedFixtures.post("p1"),
            CommunityCommentFixtures.page([], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.server))

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .loaded(CommunityFeedFixtures.post("p1")))
    }

    func testRefreshFailureKeepsTheInitialPostAndStillLoadsComments() async {
        let apiClient = SequentialMockAPIClient([
            APIError.transport("offline"),
            CommunityCommentFixtures.page(["c1"], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient, initial: likedPost())

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(likedPost()))
        XCTAssertTrue(viewModel.refreshFailed)
        XCTAssertEqual(viewModel.comments.state, .loaded([CommunityCommentFixtures.comment("c1")]))
    }

    func testNotFoundOnRefreshReplacesTheInitialPost() async {
        let apiClient = SequentialMockAPIClient([
            APIError.server(code: .notFound, message: "gone", httpStatus: 404),
        ])
        let viewModel = makeViewModel(apiClient, initial: likedPost())

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .notFound)
        XCTAssertNil(viewModel.reaction)
    }

    func testRefreshUpdatesTheReactionCounts() async {
        let apiClient = SequentialMockAPIClient([
            likedPost(likeCount: 9),
            CommunityCommentFixtures.page([], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient, initial: likedPost(likeCount: 4))

        await viewModel.load()

        XCTAssertEqual(viewModel.reaction?.state.likeCount, 9)
    }

    func testModeratedFrameHasNoReactionAndNoCommentRequest() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.post("p1", state: .moderated, title: nil, body: nil, isMine: nil),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.post?.state, .moderated)
        XCTAssertNil(viewModel.reaction)
        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testHeldOwnPostLoadsCommentsButHasNoReaction() async {
        let apiClient = SequentialMockAPIClient([
            CommunityFeedFixtures.post("p1", state: .held, isMine: true),
            CommunityCommentFixtures.page([], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertNil(viewModel.reaction)
        XCTAssertEqual(viewModel.comments.state, .empty)
    }

    func testReplacePostSwapsTheShownPostOnlyForTheSameId() {
        let viewModel = makeViewModel(SequentialMockAPIClient([]), initial: likedPost())
        let edited = CommunityFeedFixtures.post("p1", title: "編集後")

        viewModel.replacePost(edited)
        XCTAssertEqual(viewModel.post?.title, "編集後")

        viewModel.replacePost(CommunityFeedFixtures.post("other", title: "別"))
        XCTAssertEqual(viewModel.post?.title, "編集後")
    }

    func testReactionIsKeptWhenTheRefreshedValuesAreTheSame() async {
        let apiClient = SequentialMockAPIClient([
            likedPost(likeCount: 4),
            CommunityCommentFixtures.page([], nextCursor: nil),
        ])
        let viewModel = makeViewModel(apiClient, initial: likedPost(likeCount: 4))
        let before = viewModel.reaction

        await viewModel.load()

        XCTAssertTrue(viewModel.reaction === before)
    }
}
