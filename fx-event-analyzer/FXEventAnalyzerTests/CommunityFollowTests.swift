import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』フォロー・おすすめの単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

private func samplePost(
    id: String = "p1",
    state: String = "PUBLISHED",
    isMine: Bool = false,
    authorId: String = "a1",
    follow: String = #", "follower_count": 3, "following_count": 1, "followed_by_me": false"#
) -> CommunityPost {
    let json = """
    {
      "id": "\(id)", "state": "\(state)", "kind": "ANALYSIS", "title": "t", "body": "b",
      "author": { "id": "\(authorId)", "handle": null, "display_name": "ユーザー0002"\(follow) },
      "is_mine": \(isMine), "fx_pair": null, "event": null, "prediction": null,
      "like_count": 0, "comment_count": 0, "save_count": 0, "liked_by_me": false, "saved_by_me": false,
      "created_at": "2026-12-28T00:00:00Z", "edited_at": null, "attachments": []
    }
    """
    // swiftlint:disable:next force_try
    return try! CommunityFeedFixtures.decoder().decode(CommunityPost.self, from: Data(json.utf8))
}

// MARK: - DTO

final class CommunityFollowModelsTests: XCTestCase {
    func testAuthorDecodesFollowFields() {
        let author = samplePost().author
        XCTAssertEqual(author?.followerCount, 3)
        XCTAssertEqual(author?.followingCount, 1)
        XCTAssertEqual(author?.followedByMe, false)
    }

    func testAuthorWithoutFollowFieldsDecodesAsNil() {
        let author = samplePost(follow: "").author
        XCTAssertNil(author?.followerCount)
        XCTAssertNil(author?.followingCount)
        XCTAssertNil(author?.followedByMe)
        XCTAssertEqual(CommunityFollowState(author: author!), CommunityFollowState(following: false, followerCount: nil))
    }

    func testResponseDecodes() throws {
        let response = try CommunityFeedFixtures.decoder().decode(
            CommunityFollowResponse.self, from: Data(#"{ "following": true, "follower_count": 4, "future": 1 }"#.utf8)
        )
        XCTAssertEqual(response, CommunityFollowResponse(following: true, followerCount: 4))
    }

    func testStateNeverHasANegativeCount() {
        XCTAssertEqual(CommunityFollowState(following: false, followerCount: -2).followerCount, 0)
    }
}

// MARK: - Service

final class CommunityFollowServiceTests: XCTestCase {
    func testFollowIsPutOnTheFollowPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFollowResponse(following: true, followerCount: 4))

        let response = try await CommunityFollowService(apiClient: apiClient).follow(authorId: "a1")

        XCTAssertEqual(response, CommunityFollowResponse(following: true, followerCount: 4))
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/follows/a1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }

    func testUnfollowIsDeleteOnTheFollowPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFollowResponse(following: false, followerCount: 3))

        let response = try await CommunityFollowService(apiClient: apiClient).unfollow(authorId: "a1")

        XCTAssertEqual(response.following, false)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/follows/a1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testFeedQueryIsSentOnlyForNonDefaultFeeds() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))
        let service = CommunityPostService(apiClient: apiClient)
        func feedQuery() -> String? { apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "feed" })?.value }

        _ = try await service.fetchPosts(filter: CommunityFeedFilter())
        XCTAssertNil(feedQuery())
        _ = try await service.fetchPosts(filter: CommunityFeedFilter(feed: .recommended))
        XCTAssertEqual(feedQuery(), "recommended")
        _ = try await service.fetchPosts(filter: CommunityFeedFilter(feed: .following), cursor: "C")
        XCTAssertEqual(feedQuery(), "following")
    }
}

// MARK: - ViewModel

@MainActor
final class CommunityFollowViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: MockAPIClient, following: Bool = false, count: Int? = 3) -> CommunityFollowViewModel {
        CommunityFollowViewModel(
            service: CommunityFollowService(apiClient: apiClient),
            authorId: "a1",
            initial: CommunityFollowState(following: following, followerCount: count)
        )
    }

    func testFollowSetsTheServerState() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFollowResponse(following: true, followerCount: 9))
        let viewModel = makeViewModel(apiClient)

        await viewModel.toggle()

        XCTAssertEqual(viewModel.state, CommunityFollowState(following: true, followerCount: 9))
        XCTAssertFalse(viewModel.isInFlight)
        XCTAssertNil(viewModel.failure)
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
    }

    func testUnfollowUsesDelete() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFollowResponse(following: false, followerCount: 2))
        let viewModel = makeViewModel(apiClient, following: true)

        await viewModel.toggle()

        XCTAssertEqual(viewModel.state, CommunityFollowState(following: false, followerCount: 2))
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testFailureRollsBackAndClassifiesTheError() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .rateLimited, message: "m", httpStatus: 429))
        let viewModel = makeViewModel(apiClient)

        await viewModel.toggle()

        XCTAssertEqual(viewModel.state, CommunityFollowState(following: false, followerCount: 3))
        XCTAssertEqual(viewModel.failure, .rateLimited)
        viewModel.dismissFailure()
        XCTAssertNil(viewModel.failure)
    }

    func testUnknownCountStaysUnknownWhileOptimistic() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient, count: nil)

        await viewModel.toggle()

        XCTAssertEqual(viewModel.state, CommunityFollowState(following: false, followerCount: nil))
        XCTAssertEqual(viewModel.failure, .network)
    }
}

@MainActor
final class CommunityFollowRegistryTests: XCTestCase {
    private func registry() -> CommunityFollowRegistry {
        CommunityFollowRegistry(service: CommunityFollowService(apiClient: MockAPIClient()))
    }

    func testOneViewModelPerAuthorAcrossPosts() {
        let registry = registry()
        let first = registry.viewModel(for: samplePost(id: "p1", authorId: "a1"))
        let second = registry.viewModel(for: samplePost(id: "p2", authorId: "a1"))
        let other = registry.viewModel(for: samplePost(id: "p3", authorId: "a2"))
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
        XCTAssertFalse(first === other)
        registry.reset()
        XCTAssertFalse(first === registry.viewModel(for: samplePost(id: "p1", authorId: "a1")))
    }

    func testNoViewModelForOwnPostsFramesOrMissingAuthors() {
        let registry = registry()
        XCTAssertNil(registry.viewModel(for: samplePost(isMine: true)))
        XCTAssertNil(registry.viewModel(for: samplePost(state: "HELD")))
    }

    func testInitialStateComesFromTheAuthor() {
        let followed = samplePost(follow: #", "follower_count": 7, "following_count": 0, "followed_by_me": true"#)
        XCTAssertEqual(
            registry().viewModel(for: followed)?.state,
            CommunityFollowState(following: true, followerCount: 7)
        )
    }
}

// MARK: - フラグ・切り替えの行

final class CommunityFollowFlagsTests: XCTestCase {
    func testFlagsComeFromThePayloadAndDefaultOff() {
        let on = CommunityFeatureFlags.resolve(
            payload: CommunityFeaturesPayload(followEnabled: true, recommendedEnabled: false), cachedPolls: nil
        )
        XCTAssertTrue(on.followEnabled)
        XCTAssertFalse(on.recommendedEnabled)
        let old = CommunityFeatureFlags.resolve(payload: CommunityFeaturesPayload(pollsEnabled: true), cachedPolls: nil)
        XCTAssertFalse(old.followEnabled)
        XCTAssertFalse(old.recommendedEnabled)
        XCTAssertFalse(CommunityFeatureFlags.resolve(payload: nil, cachedPolls: nil).followEnabled)
    }

    func testPayloadDecodesTheNewKeysAndIgnoresWrongTypes() throws {
        let json = #"{ "follow_enabled": true, "recommended_enabled": "yes" }"#
        let payload = try JSONDecoder().decode(CommunityFeaturesPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.followEnabled, true)
        XCTAssertNil(payload.recommendedEnabled)
    }

    func testFeedKindChoices() {
        XCTAssertEqual(CommunityFeatureFlags().feedKindChoices, [])
        XCTAssertEqual(CommunityFeatureFlags(followEnabled: true).feedKindChoices, [.latest, .following])
        XCTAssertEqual(CommunityFeatureFlags(recommendedEnabled: true).feedKindChoices, [.latest, .recommended])
        XCTAssertEqual(
            CommunityFeatureFlags(followEnabled: true, recommendedEnabled: true).feedKindChoices,
            [.latest, .recommended, .following]
        )
    }

    func testFeedKindDoesNotCountAsAFilterAndNewPillStaysSelected() {
        let filter = CommunityFeedFilter(feed: .following)
        XCTAssertTrue(filter.isEmpty)
        XCTAssertTrue(CommunityFeatureFlags(followEnabled: true).isNewPillSelected(filter: filter, pollsOnly: false))
        XCTAssertNil(CommunityFeedKind.latest.queryValue)
        XCTAssertEqual(CommunityFeedKind.following.queryValue, "following")
        // 「新着」を押すと新着順に戻る。
        XCTAssertEqual(CommunityFilterRowDisplay.clearedFilter(from: filter).feed, .latest)
    }

    func testTextsAreUngatedAndTitlesCoverEveryKind() {
        XCTAssertTrue(CommunityFollowText.all.allSatisfy { $0.gate == .ungated })
        for kind in CommunityFeedKind.allCases {
            XCTAssertFalse(CommunityFollowText.feedTitle(kind).text.isEmpty)
        }
    }
}
