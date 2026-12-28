import XCTest
@testable import FXEventAnalyzer

// みんなの分析 r57: 投稿詳細を backend の実契約(api-design 32.6)に合わせた分のテスト。
// 返信(遅延読み込み)・並び(latest / popular / 指定なし・フォールバック)・コメントのいいね({liked, like_count})・
// 注目価格帯の桁・作者の bio・PUT /community/me の bio・フラグ comment_likes_enabled。

/// 送られたエンドポイントを記録し、`handler` が返した結果を返す API クライアント(1 回の要求ごとに結果を変えたいテスト用)。
final class WireRecordingAPIClient: APIClient {
    private(set) var endpoints: [Endpoint] = []
    var handler: (Endpoint) -> Result<Any, Error>

    init(_ handler: @escaping (Endpoint) -> Result<Any, Error>) {
        self.handler = handler
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        endpoints.append(endpoint)
        switch handler(endpoint) {
        case .success(let value):
            guard let typed = value as? T else { throw APIError.decoding("type mismatch for \(endpoint.path)") }
            return typed
        case .failure(let error):
            throw error
        }
    }

    func value(_ name: String, at index: Int) -> String? {
        endpoints[index].queryItems.first(where: { $0.name == name })?.value
    }
}

private func item(
    _ id: String, likes: Int? = nil, liked: Bool? = nil, replies: Int? = nil, parent: String? = nil, mine: Bool = false
) -> CommunityCommentItem {
    var value = CommunityCommentFixtures.comment(id, isMine: mine)
    value.likeCount = likes
    value.likedByMe = liked
    value.replyCount = replies
    value.parentCommentId = parent
    return value
}

private func failure(_ code: APIErrorCode, _ status: Int, reason: String? = nil) -> Error {
    if let reason {
        return CommunityCommentFixtures.wrapped(code, status: status, reason: reason)
    }
    return APIError.server(code: code, message: "m", httpStatus: status)
}

// MARK: - モデル

final class CommunityWireR57ModelTests: XCTestCase {
    func testPriceBandFormatsJPYPairsWithTwoDecimalsAndOthersWithFour() {
        let band = CommunityPostPriceBand(low: "149.5", high: "150")
        XCTAssertEqual(band.text(pairSymbol: "USDJPY"), "149.50 – 150.00")
        XCTAssertEqual(band.text(pairSymbol: "EURUSD"), "149.5000 – 150.0000")
        XCTAssertEqual(CommunityPostPriceBand(low: "1.0845", high: "1.09125").text(pairSymbol: "EURUSD"), "1.0845 – 1.09125")
        // 切り捨てない(3 桁の値は JPY でもそのまま)。
        XCTAssertEqual(CommunityPostPriceBand(low: "149.125", high: "150").text(pairSymbol: "GBPJPY"), "149.125 – 150.00")
        XCTAssertEqual(band.text, "149.50 – 150.00")
    }

    func testCommentDecodesBioAndRealContractFields() throws {
        let json = """
        { "id": "c1", "post_id": "p1", "state": "PUBLISHED", "body": "同意です",
          "author": { "id": "a1", "handle": null, "display_name": "ユーザーB", "bio": "雇用統計が得意" },
          "is_mine": false, "created_at": "2026-12-02T02:00:00Z",
          "parent_comment_id": null, "reply_count": 2, "like_count": 5, "liked_by_me": true }
        """
        let value = try CommunityCommentFixtures.decoder().decode(CommunityCommentItem.self, from: CommunityCommentFixtures.data(json))
        XCTAssertEqual(value.author?.bio, "雇用統計が得意")
        XCTAssertEqual(value.replyCount, 2)
        XCTAssertNil(value.parentCommentId)
        XCTAssertEqual(value.likeCount, 5)
    }

    func testReplyFrameKeepsParentId() throws {
        let json = #"{ "id": "r1", "state": "MODERATED", "created_at": "2026-12-02T02:00:00Z", "parent_comment_id": "c1" }"#
        let value = try CommunityCommentFixtures.decoder().decode(CommunityCommentItem.self, from: CommunityCommentFixtures.data(json))
        XCTAssertEqual(value.parentCommentId, "c1")
        XCTAssertNil(value.likeCount)
    }

    func testPostAndSavedAuthorsDecodeBio() throws {
        let post = #"{ "id": "a1", "handle": null, "display_name": "K", "bio": "ひとこと" }"#
        let author = try JSONDecoder().decode(CommunityPostAuthor.self, from: Data(post.utf8))
        XCTAssertEqual(author.bio, "ひとこと")
        let saved = try JSONDecoder().decode(CommunitySavedAuthor.self, from: Data(post.utf8))
        XCTAssertEqual(saved.bio, "ひとこと")
        let old = try JSONDecoder().decode(CommunityPostAuthor.self, from: Data(#"{ "id": "a1", "handle": null, "display_name": "K" }"#.utf8))
        XCTAssertNil(old.bio)
    }

    func testAccessFeaturesDecodeCommentLikesAndDefaultToOff() throws {
        let on = try JSONDecoder().decode(CommunityFeaturesPayload.self, from: Data(#"{ "comment_likes_enabled": true }"#.utf8))
        XCTAssertEqual(on.commentLikesEnabled, true)
        XCTAssertTrue(CommunityFeatureFlags.resolve(payload: on, cachedPolls: nil).commentLikesEnabled)
        let missing = try JSONDecoder().decode(CommunityFeaturesPayload.self, from: Data(#"{ "polls_enabled": true }"#.utf8))
        XCTAssertNil(missing.commentLikesEnabled)
        XCTAssertFalse(CommunityFeatureFlags.resolve(payload: missing, cachedPolls: nil).commentLikesEnabled)
        XCTAssertFalse(CommunityFeatureFlags.resolve(payload: nil, cachedPolls: nil).commentLikesEnabled)
        XCTAssertFalse(CommunityFeatureFlags.default.commentLikesEnabled)
    }

    func testLikeResultDecodes() throws {
        let result = try JSONDecoder().decode(CommunityCommentLikeResult.self, from: Data(CommunityCommentFixtures.likeAdded.utf8))
        XCTAssertEqual(result, CommunityCommentLikeResult(liked: true, likeCount: 3))
    }

    func testMeProfileUpdateEncodesOnlyGivenKeys() throws {
        func keys(_ update: CommunityMeProfileUpdate) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
        }
        XCTAssertEqual(Set(try keys(CommunityMeProfileUpdate(displayName: "A")).keys), ["display_name"])
        XCTAssertEqual(Set(try keys(CommunityMeProfileUpdate(bio: "ひとこと")).keys), ["bio"])
        XCTAssertEqual(try keys(CommunityMeProfileUpdate(bio: ""))["bio"] as? String, "")
        XCTAssertEqual(Set(try keys(CommunityMeProfileUpdate(displayName: "A", bio: "B")).keys), ["display_name", "bio"])
    }

    func testBioValidation() {
        XCTAssertEqual(CommunityMeProfileBioValidation.validate("  こんにちは \n"), .valid("こんにちは"))
        XCTAssertEqual(CommunityMeProfileBioValidation.validate("   "), .valid(""))
        XCTAssertTrue(CommunityMeProfileBioValidation.validate(String(repeating: "あ", count: 80)).isValid)
        XCTAssertEqual(CommunityMeProfileBioValidation.validate(String(repeating: "あ", count: 81)), .tooLong(count: 81))
    }

    func testNewTextsAreNotPlaceholderAnnouncements() {
        XCTAssertEqual(CommunityCommentText.showReplies(count: 3), "返信 3件を表示")
        for failure in [CommunityCommentFailure.invalidParent, .parentIsReply, .commentLikesDisabled] {
            let text = CommunityCommentText.message(for: failure).text
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("準備中") || text.contains("近日"))
        }
    }
}

// MARK: - サービス

final class CommunityWireR57ServiceTests: XCTestCase {
    func testFetchRepliesUsesRepliesPathWithCursorAndLimitAndNoSort() async throws {
        let client = WireRecordingAPIClient { _ in .success(CommunityCommentPage(items: [], nextCursor: nil)) }
        let service = CommunityCommentService(apiClient: client)
        _ = try await service.fetchReplies(commentId: "c1")
        XCTAssertEqual(client.endpoints[0].path, "community/comments/c1/replies")
        XCTAssertEqual(client.endpoints[0].queryItems.count, 0)
        _ = try await service.fetchReplies(commentId: "c1", cursor: "CUR", limit: 5)
        XCTAssertEqual(client.value("cursor", at: 1), "CUR")
        XCTAssertEqual(client.value("limit", at: 1), "5")
        XCTAssertNil(client.value("sort", at: 1))
    }

    func testReplyRequestCarriesParentAndOmitsItForNormalComments() throws {
        let reply = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            CommunityCommentCreateRequest(body: "返信", parentCommentId: "c1")
        )) as? [String: Any]
        XCTAssertEqual(reply?["parent_comment_id"] as? String, "c1")
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CommunityCommentCreateRequest(body: "x"))) as? [String: Any]
        XCTAssertEqual(Set(plain?.keys.map { $0 } ?? []), ["body"])
    }

    func testMeProfileServiceSendsOnlyTheChangedBio() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityMeProfileResponse(
            id: "u1", handle: nil, displayName: "A", status: "ACTIVE", termsVersion: 1, termsAcceptedAt: nil,
            latestTermsVersion: 1, bio: "雇用統計が得意"
        ))
        let updated = try await CommunityMeProfileService(apiClient: apiClient).update(CommunityMeProfileUpdate(bio: "雇用統計が得意"))
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        let object = try JSONSerialization.jsonObject(with: XCTUnwrap(apiClient.lastEndpoint?.body)) as? [String: Any]
        XCTAssertEqual(object?.count, 1)
        XCTAssertEqual(object?["bio"] as? String, "雇用統計が得意")
        XCTAssertEqual(updated.bio, "雇用統計が得意")
    }
}

// MARK: - 一覧(並び・返信・いいね)

@MainActor
final class CommunityWireR57ListTests: XCTestCase {
    private func makeList(_ client: APIClient) -> CommunityCommentListViewModel {
        CommunityCommentListViewModel(service: CommunityCommentService(apiClient: client), postId: "p1")
    }

    func testFirstLoadSendsSortLatest() async {
        let client = WireRecordingAPIClient { _ in .success(CommunityCommentPage(items: [item("a")], nextCursor: nil)) }
        await makeList(client).load()
        XCTAssertEqual(client.value("sort", at: 0), "latest")
    }

    func testChangingTheSortResetsTheCursor() async {
        let client = WireRecordingAPIClient { endpoint in
            let cursor = endpoint.queryItems.first(where: { $0.name == "cursor" })?.value
            return .success(CommunityCommentPage(items: [item(cursor == nil ? "a" : "b")], nextCursor: cursor == nil ? "LATEST-CUR" : nil))
        }
        let list = makeList(client)
        await list.load()
        await list.loadMore()
        XCTAssertEqual(client.value("cursor", at: 1), "LATEST-CUR")
        XCTAssertEqual(client.value("sort", at: 1), "latest")
        await list.select(sort: .popular)
        let last = client.endpoints.count - 1
        XCTAssertEqual(client.value("sort", at: last), "popular")
        XCTAssertNil(client.value("cursor", at: last))
        XCTAssertEqual(list.sort, .popular)
    }

    func testSortDisabledFallsBackSilentlyToLatest() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.queryItems.contains(where: { $0.name == "sort" && $0.value == "popular" }) {
                return .failure(failure(.validationError, 422, reason: "SORT_DISABLED"))
            }
            return .success(CommunityCommentPage(items: [item("a")], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        await list.select(sort: .popular)
        XCTAssertEqual(list.sort, .latest)
        XCTAssertTrue(list.popularDisabled)
        XCTAssertEqual(list.state, .loaded([item("a")]))
        XCTAssertEqual(client.value("sort", at: client.endpoints.count - 1), "latest")
        // 人気は選べなくなる。
        await list.select(sort: .popular)
        XCTAssertEqual(list.sort, .latest)
    }

    func testServerThatRejectsSortFallsBackToTheDefaultOrder() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.queryItems.contains(where: { $0.name == "sort" }) {
                return .failure(failure(.validationError, 422))
            }
            return .success(CommunityCommentPage(items: [item("a")], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        XCTAssertFalse(list.supportsExtras)
        XCTAssertEqual(list.state, .loaded([item("a")]))
        XCTAssertNil(client.value("sort", at: client.endpoints.count - 1))
    }

    func testRealErrorsOnTheFirstPageAreNotSwallowed() async {
        let client = WireRecordingAPIClient { _ in .failure(failure(.notFound, 404)) }
        let list = makeList(client)
        await list.load()
        XCTAssertEqual(list.state, .error(.notFound))
        XCTAssertTrue(list.supportsExtras)
    }

    func testRepliesAreLoadedLazilyAndPaged() async {
        let parent = item("c1", likes: 0, liked: false, replies: 3)
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.path == "community/posts/p1/comments" {
                return .success(CommunityCommentPage(items: [parent], nextCursor: nil))
            }
            let cursor = endpoint.queryItems.first(where: { $0.name == "cursor" })?.value
            if cursor == nil {
                return .success(CommunityCommentPage(items: [item("r1", parent: "c1"), item("r2", parent: "c1")], nextCursor: "R-CUR"))
            }
            return .success(CommunityCommentPage(items: [item("r3", parent: "c1")], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        XCTAssertEqual(client.endpoints.count, 1, "返信は開くまで読まない")

        await list.toggleReplies(parentId: "c1")
        XCTAssertEqual(client.endpoints.last?.path, "community/comments/c1/replies")
        XCTAssertEqual(list.threads["c1"]?.items.map(\.id), ["r1", "r2"])
        XCTAssertEqual(list.threads["c1"]?.isExpanded, true)
        XCTAssertEqual(list.threads["c1"]?.hasMore, true)

        await list.loadMoreReplies(parentId: "c1")
        XCTAssertEqual(client.value("cursor", at: client.endpoints.count - 1), "R-CUR")
        XCTAssertEqual(list.threads["c1"]?.items.map(\.id), ["r1", "r2", "r3"])
        XCTAssertEqual(list.threads["c1"]?.hasMore, false)

        // 閉じて開き直しても読み直さない。
        let count = client.endpoints.count
        await list.toggleReplies(parentId: "c1")
        XCTAssertEqual(list.threads["c1"]?.isExpanded, false)
        await list.toggleReplies(parentId: "c1")
        XCTAssertEqual(list.threads["c1"]?.isExpanded, true)
        XCTAssertEqual(client.endpoints.count, count)
    }

    func testReplyLoadFailureCanBeRetried() async {
        var fail = true
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.path == "community/posts/p1/comments" {
                return .success(CommunityCommentPage(items: [item("c1", replies: 1)], nextCursor: nil))
            }
            return fail ? .failure(failure(.notFound, 404)) : .success(CommunityCommentPage(items: [item("r1", parent: "c1")], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        await list.toggleReplies(parentId: "c1")
        XCTAssertEqual(list.threads["c1"]?.loadFailed, true)
        XCTAssertEqual(list.threads["c1"]?.hasLoaded, false)
        fail = false
        await list.loadReplies(parentId: "c1")
        XCTAssertEqual(list.threads["c1"]?.loadFailed, false)
        XCTAssertEqual(list.threads["c1"]?.items.map(\.id), ["r1"])
    }

    func testCreatedReplyBumpsParentCountAndJoinsLoadedThread() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.path == "community/posts/p1/comments" {
                return .success(CommunityCommentPage(items: [item("c1", replies: 1)], nextCursor: nil))
            }
            return .success(CommunityCommentPage(items: [item("r1", parent: "c1")], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        // 未読み込みの返信は足さず、件数だけ増やす。
        list.appendCreated(item("r2", parent: "c1", mine: true))
        XCTAssertEqual(list.threads["c1"]?.items.count ?? 0, 0)
        guard case .loaded(let after) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(after[0].replyCount, 2)
        XCTAssertEqual(after.count, 1, "返信は最上位の一覧に出ない")

        await list.toggleReplies(parentId: "c1")
        list.appendCreated(item("r3", parent: "c1", mine: true))
        list.appendCreated(item("r3", parent: "c1", mine: true))
        XCTAssertEqual(list.threads["c1"]?.items.map(\.id), ["r1", "r3"])
    }

    func testDeletingAReplyDecrementsTheParentCount() async {
        let client = WireRecordingAPIClient { endpoint in
            switch (endpoint.method, endpoint.path) {
            case (.get, "community/posts/p1/comments"):
                return .success(CommunityCommentPage(items: [item("c1", replies: 1)], nextCursor: nil))
            case (.get, _):
                return .success(CommunityCommentPage(items: [item("r1", parent: "c1", mine: true)], nextCursor: nil))
            default:
                return .success(EmptyResponse())
            }
        }
        let list = makeList(client)
        await list.load()
        await list.toggleReplies(parentId: "c1")
        await list.delete(commentId: "r1")
        XCTAssertEqual(list.threads["c1"]?.items.count, 0)
        guard case .loaded(let after) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(after[0].replyCount, 0)
    }

    func testLikeUsesTheCountReturnedByTheServer() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.method == .put { return .success(CommunityCommentLikeResult(liked: true, likeCount: 10)) }
            return .success(CommunityCommentPage(items: [item("c1", likes: 3, liked: false)], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        await list.toggleLike(commentId: "c1")
        guard case .loaded(let after) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(after[0].likeCount, 10, "楽観的な 4 ではなく、サーバーの値")
        XCTAssertEqual(after[0].likedByMe, true)
    }

    func testLikeOnAReplyWorksAndUnlikeUsesDelete() async {
        let client = WireRecordingAPIClient { endpoint in
            switch (endpoint.method, endpoint.path) {
            case (.get, "community/posts/p1/comments"):
                return .success(CommunityCommentPage(items: [item("c1", likes: 0, liked: false, replies: 1)], nextCursor: nil))
            case (.get, _):
                return .success(CommunityCommentPage(items: [item("r1", likes: 2, liked: true, parent: "c1")], nextCursor: nil))
            case (.delete, _):
                return .success(CommunityCommentLikeResult(liked: false, likeCount: 1))
            default:
                return .failure(failure(.internalError, 500))
            }
        }
        let list = makeList(client)
        await list.load()
        await list.toggleReplies(parentId: "c1")
        await list.toggleLike(commentId: "r1")
        XCTAssertEqual(client.endpoints.last?.method, .delete)
        XCTAssertEqual(client.endpoints.last?.path, "community/comments/r1/like")
        XCTAssertEqual(list.threads["c1"]?.items.first?.likeCount, 1)
        XCTAssertEqual(list.threads["c1"]?.items.first?.likedByMe, false)
    }

    func testLikeNotFoundRollsBackAndReports() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.method == .put { return .failure(failure(.notFound, 404)) }
            return .success(CommunityCommentPage(items: [item("c1", likes: 3, liked: false)], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        await list.toggleLike(commentId: "c1")
        guard case .loaded(let after) = list.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(after[0].likeCount, 3)
        XCTAssertEqual(after[0].likedByMe, false)
        XCTAssertEqual(list.likeFailure, .notFound)
        XCTAssertFalse(list.likesDisabledByServer)
    }

    func testLikesDisabledByServerHidesFurtherLikes() async {
        let client = WireRecordingAPIClient { endpoint in
            if endpoint.method == .put { return .failure(failure(.forbidden, 403, reason: "COMMENT_LIKES_DISABLED")) }
            return .success(CommunityCommentPage(items: [item("c1", likes: 3, liked: false)], nextCursor: nil))
        }
        let list = makeList(client)
        await list.load()
        await list.toggleLike(commentId: "c1")
        XCTAssertTrue(list.likesDisabledByServer)
        let count = client.endpoints.count
        await list.toggleLike(commentId: "c1")
        XCTAssertEqual(client.endpoints.count, count)
    }

    func testReplyRowsHideTheReplyAction() {
        let reply = CommunityCommentDisplay(item: item("r1", likes: 0, parent: "c1"), now: Date(), timeZone: TimeZone(identifier: "UTC") ?? .current)
        XCTAssertTrue(reply.isReply)
        let top = CommunityCommentDisplay(item: item("c1", likes: 0, replies: 2), now: Date(), timeZone: TimeZone(identifier: "UTC") ?? .current)
        XCTAssertFalse(top.isReply)
        XCTAssertEqual(top.replyCount, 2)
    }
}

// MARK: - 返信の作成

@MainActor
final class CommunityWireR57ComposerTests: XCTestCase {
    private func makeComposer(_ client: APIClient) -> CommunityCommentComposerViewModel {
        let composer = CommunityCommentComposerViewModel(service: CommunityCommentService(apiClient: client), postId: "p1")
        composer.replyTarget = CommunityCommentReplyTarget(commentId: "c1", authorName: "ユキ")
        composer.draft = "返信です"
        return composer
    }

    func testPublishedReplyClearsTheTarget() async throws {
        let client = WireRecordingAPIClient { _ in .success(item("r1", parent: "c1", mine: true)) }
        let composer = makeComposer(client)
        let created = await composer.submit()
        XCTAssertEqual(created?.parentCommentId, "c1")
        XCTAssertNil(composer.replyTarget)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(client.endpoints[0].body)) as? [String: Any]
        XCTAssertEqual(body?["parent_comment_id"] as? String, "c1")
        guard case .submitted = composer.state else { return XCTFail("expected submitted") }
    }

    func testHeldReplyShowsTheHeldState() async {
        var held = item("r1", parent: "c1", mine: true)
        held = CommunityCommentItem(
            id: held.id, postId: "p1", state: .held, body: "確認中", author: held.author, isMine: true, createdAt: held.createdAt,
            parentCommentId: "c1"
        )
        let client = WireRecordingAPIClient { _ in .success(held) }
        let composer = makeComposer(client)
        _ = await composer.submit()
        guard case .held(let result) = composer.state else { return XCTFail("expected held") }
        XCTAssertEqual(result.parentCommentId, "c1")
    }

    func testParentErrorsKeepTheDraftAndAreClassified() async {
        let cases: [(Error, CommunityCommentFailure)] = [
            (failure(.notFound, 404), .notFound),
            (failure(.validationError, 422, reason: "INVALID_PARENT_COMMENT"), .invalidParent),
            (failure(.validationError, 422, reason: "PARENT_IS_REPLY"), .parentIsReply)
        ]
        for (error, expected) in cases {
            let client = WireRecordingAPIClient { _ in .failure(error) }
            let composer = makeComposer(client)
            let result = await composer.submit()
            XCTAssertNil(result)
            XCTAssertEqual(composer.state, .failed(expected))
            XCTAssertEqual(composer.draft, "返信です")
            XCTAssertNotNil(composer.replyTarget)
        }
    }
}

// MARK: - ひとこと(PUT /community/me)

@MainActor
final class CommunityWireR57ProfileTests: XCTestCase {
    private func me(name: String = "ユーザー1", bio: String? = nil) -> CommunityMeProfileResponse {
        CommunityMeProfileResponse(
            id: "u1", handle: nil, displayName: name, status: "ACTIVE", termsVersion: 1, termsAcceptedAt: nil,
            latestTermsVersion: 1, bio: bio
        )
    }

    private func loaded(_ client: WireRecordingAPIClient) async -> CommunityMeProfileViewModel {
        let viewModel = CommunityMeProfileViewModel(apiClient: client)
        await viewModel.load()
        return viewModel
    }

    private func body(_ client: WireRecordingAPIClient) throws -> [String: Any] {
        let data = try XCTUnwrap(client.endpoints.last?.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLoadFillsTheBio() async {
        let client = WireRecordingAPIClient { _ in .success(self.me(bio: "雇用統計が得意")) }
        let viewModel = await loaded(client)
        XCTAssertEqual(viewModel.draftBio, "雇用統計が得意")
        XCTAssertEqual(viewModel.bioCounterText, "7 / 80")
        XCTAssertFalse(viewModel.isBioChanged)
    }

    func testBioOnlyChangeSendsOnlyBio() async throws {
        let client = WireRecordingAPIClient { endpoint in
            .success(endpoint.method == .put ? self.me(bio: "新しい") : self.me())
        }
        let viewModel = await loaded(client)
        viewModel.draftBio = "新しい"
        XCTAssertTrue(viewModel.canSave)
        let updated = await viewModel.save()
        XCTAssertEqual(updated?.bio, "新しい")
        let sent = try body(client)
        XCTAssertEqual(Set(sent.keys), ["bio"])
        XCTAssertEqual(viewModel.saveState, .saved)
    }

    func testNameOnlyChangeDoesNotSendBio() async throws {
        let client = WireRecordingAPIClient { endpoint in
            .success(endpoint.method == .put ? self.me(name: "新名") : self.me(bio: "既存"))
        }
        let viewModel = await loaded(client)
        viewModel.draftName = "新名"
        _ = await viewModel.save()
        XCTAssertEqual(Set(try body(client).keys), ["display_name"])
    }

    func testClearingTheBioSendsAnEmptyString() async throws {
        let client = WireRecordingAPIClient { endpoint in
            .success(endpoint.method == .put ? self.me() : self.me(bio: "既存"))
        }
        let viewModel = await loaded(client)
        viewModel.draftBio = "  "
        _ = await viewModel.save()
        XCTAssertEqual(try body(client)["bio"] as? String, "")
        XCTAssertEqual(viewModel.draftBio, "")
    }

    func testNothingChangedSendsNothing() async {
        let client = WireRecordingAPIClient { _ in .success(self.me(bio: "既存")) }
        let viewModel = await loaded(client)
        let result = await viewModel.save()
        XCTAssertNil(result)
        XCTAssertEqual(viewModel.saveState, .saved)
        XCTAssertEqual(client.endpoints.count, 1, "GET だけ")
    }

    func testTooLongBioCannotBeSaved() async {
        let client = WireRecordingAPIClient { _ in .success(self.me()) }
        let viewModel = await loaded(client)
        viewModel.draftBio = String(repeating: "あ", count: 81)
        XCTAssertFalse(viewModel.canSave)
        XCTAssertEqual(viewModel.errorMessage, CommunityMeProfileStrings.bioTooLongError)
    }

    func testRejectedBioShowsABioAwareMessage() async {
        let client = WireRecordingAPIClient { endpoint in
            endpoint.method == .put ? .failure(failure(.validationError, 422)) : .success(self.me())
        }
        let viewModel = await loaded(client)
        viewModel.draftBio = "NG"
        _ = await viewModel.save()
        XCTAssertEqual(viewModel.errorMessage, CommunityMeProfileStrings.bioNotAvailableError)
    }
}
