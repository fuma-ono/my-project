import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1 のサービス(MockAPIClient)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

final class CommunityPostServiceTests: XCTestCase {
    private func query(_ endpoint: Endpoint?, _ name: String) -> String? {
        endpoint?.queryItems.first(where: { $0.name == name })?.value
    }

    func testFetchPostsWithoutFilterSendsNoQuery() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))

        _ = try await CommunityPostService(apiClient: apiClient).fetchPosts()

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }

    func testFetchPostsSendsFilterCursorAndLimit() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))
        let filter = CommunityFeedFilter(fxPairId: "p1", eventId: "e1", kind: .analysis)

        _ = try await CommunityPostService(apiClient: apiClient).fetchPosts(filter: filter, cursor: "CURSOR-2", limit: 20)

        XCTAssertEqual(query(apiClient.lastEndpoint, "fx_pair_id"), "p1")
        XCTAssertEqual(query(apiClient.lastEndpoint, "event_id"), "e1")
        XCTAssertEqual(query(apiClient.lastEndpoint, "kind"), "analysis")
        XCTAssertEqual(query(apiClient.lastEndpoint, "cursor"), "CURSOR-2")
        XCTAssertEqual(query(apiClient.lastEndpoint, "limit"), "20")
        XCTAssertNil(query(apiClient.lastEndpoint, "tab"))
    }

    func testPredictionKindIsLowercaseInTheQuery() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))

        _ = try await CommunityPostService(apiClient: apiClient).fetchPosts(filter: CommunityFeedFilter(kind: .prediction))

        XCTAssertEqual(query(apiClient.lastEndpoint, "kind"), "prediction")
    }

    func testUnknownKindIsNotSent() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.page([], nextCursor: nil))

        _ = try await CommunityPostService(apiClient: apiClient).fetchPosts(filter: CommunityFeedFilter(kind: .unknown))

        XCTAssertNil(query(apiClient.lastEndpoint, "kind"))
    }

    func testFetchPostUsesThePostPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("p1"))

        let post = try await CommunityPostService(apiClient: apiClient).fetchPost(id: "p1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(post.id, "p1")
    }

    func testCreatePostPostsAnEncodedBody() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("new"))
        let body = CommunityPostCreateBody(kind: .analysis, title: "t", body: "b", fxPairId: nil, eventId: "e1")

        let post = try await CommunityPostService(apiClient: apiClient).createPost(body)

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .post)
        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["title"] as? String, "t")
        XCTAssertEqual(json["event_id"] as? String, "e1")
        XCTAssertNil(json["fx_pair_id"])
        XCTAssertEqual(post.id, "new")
    }

    func testEditPostPatchesThePostPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("p1"))

        _ = try await CommunityPostService(apiClient: apiClient).editPost(id: "p1", CommunityPostEditBody(title: nil, body: "b2"))

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .patch)
        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["body"])
    }

    func testDeletePostDeletesThePostPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunityPostService(apiClient: apiClient).deletePost(id: "p1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testFetchPairsPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPairFilterResponse(items: []))

        _ = try await CommunityPostService(apiClient: apiClient).fetchPairs()

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/filters/pairs")
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.count, 0)
    }

    func testFetchFilterEventsAlwaysSendsScope() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityEventFilterResponse(scope: "with_posts", items: []))
        let service = CommunityPostService(apiClient: apiClient)

        _ = try await service.fetchFilterEvents()
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/filters/events")
        XCTAssertEqual(query(apiClient.lastEndpoint, "scope"), "with_posts")
        XCTAssertNil(query(apiClient.lastEndpoint, "timezone"))

        _ = try await service.fetchFilterEvents(timezone: "Asia/Tokyo")
        XCTAssertEqual(query(apiClient.lastEndpoint, "timezone"), "Asia/Tokyo")
    }

    func testFetchPredictableEventsPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityEventFilterPredictableResponse(predictionDeadlineMinutes: 15, items: []))

        _ = try await CommunityPostService(apiClient: apiClient).fetchPredictableEvents(timezone: "UTC")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/predictable-events")
        XCTAssertEqual(query(apiClient.lastEndpoint, "timezone"), "UTC")
    }

    func testErrorsPropagate() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))

        do {
            _ = try await CommunityPostService(apiClient: apiClient).fetchPosts()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, .transport("offline"))
        }
    }
}
