import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1 の DTO・入力検証の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

final class CommunityPostModelsTests: XCTestCase {
    private func decodePage(_ json: String) throws -> CommunityPostPage {
        try CommunityFeedFixtures.decoder().decode(CommunityPostPage.self, from: CommunityFeedFixtures.data(json))
    }

    func testPageDecodesAPredictionPostAndFrames() throws {
        let page = try decodePage(CommunityFeedFixtures.pageWithFrames)

        XCTAssertEqual(page.items.count, 3)
        XCTAssertEqual(page.nextCursor, "CURSOR-2")

        let first = page.items[0]
        XCTAssertEqual(first.id, "bbbbbbbb-0000-4000-8000-000000000001")
        XCTAssertEqual(first.state, .published)
        XCTAssertTrue(first.state.showsBody)
        XCTAssertEqual(first.kind, .prediction)
        XCTAssertNil(first.title)
        XCTAssertEqual(first.body, "本文")
        XCTAssertEqual(first.author?.displayName, "ユーザー0002")
        XCTAssertNil(first.author?.handle)
        XCTAssertEqual(first.isMine, false)
        XCTAssertFalse(first.isOwn)
        XCTAssertEqual(first.fxPair?.symbol, "USDJPY")
        XCTAssertEqual(first.event?.name, "米雇用統計")
        XCTAssertNotNil(first.event?.releaseDate)
        XCTAssertEqual(first.prediction?.direction, "UP")
        XCTAssertEqual(first.prediction?.windowMinutes, 30)
        XCTAssertEqual(first.prediction?.status, "UNVERIFIED")
        XCTAssertEqual(first.likeCount, 2)
        XCTAssertEqual(first.commentCount, 1)
        XCTAssertEqual(first.saveCount, 0)
        XCTAssertEqual(first.likedByMe, false)
        XCTAssertEqual(first.savedByMe, false)
        XCTAssertNil(first.editedAt)
        XCTAssertEqual(first.attachments?.count, 0)
        XCTAssertEqual(first.createdAt, Date(timeIntervalSince1970: 1_796_173_323))

        XCTAssertEqual(page.items[1].state, .moderated)
        XCTAssertFalse(page.items[1].state.showsBody)
        XCTAssertNil(page.items[1].title)
        XCTAssertNil(page.items[1].kind)
        XCTAssertNil(page.items[1].attachments)
        XCTAssertFalse(page.items[1].isOwn)
        XCTAssertEqual(page.items[2].state, .deletedByAuthor)
    }

    func testNullsDecodeAsNil() throws {
        let page = try decodePage(CommunityFeedFixtures.pageWithNulls)
        let post = try XCTUnwrap(page.items.first)

        XCTAssertEqual(post.kind, .analysis)
        XCTAssertEqual(post.title, "タイトル")
        XCTAssertNil(post.author)
        XCTAssertNil(post.fxPair)
        XCTAssertNil(post.event)
        XCTAssertNil(post.prediction)
        XCTAssertNil(page.nextCursor)
    }

    func testEmptyItemsKeepTheCursor() throws {
        let withCursor = try decodePage(CommunityFeedFixtures.pageEmptyWithCursor)
        XCTAssertEqual(withCursor.items, [])
        XCTAssertEqual(withCursor.nextCursor, "CURSOR-SKIP")

        let last = try decodePage(CommunityFeedFixtures.pageEmptyLast)
        XCTAssertEqual(last.items, [])
        XCTAssertNil(last.nextCursor)
    }

    func testHeldOwnPostIgnoresUnknownFieldsAndReadsEditedAt() throws {
        let post = try CommunityFeedFixtures.decoder().decode(
            CommunityPost.self, from: CommunityFeedFixtures.data(CommunityFeedFixtures.heldOwnPost)
        )

        XCTAssertEqual(post.state, .held)
        XCTAssertTrue(post.state.showsBody)
        XCTAssertTrue(post.isOwn)
        XCTAssertNil(post.event?.name)
        XCTAssertNotNil(post.editedAt)
        XCTAssertEqual(post.attachments?.count, 0)
    }

    func testUnknownStateAndKindDecodeAsUnknownAndFractionalDateIsRead() throws {
        let post = try CommunityFeedFixtures.decoder().decode(
            CommunityPost.self, from: CommunityFeedFixtures.data(CommunityFeedFixtures.futureValuesPost)
        )

        XCTAssertEqual(post.state, .unknown)
        XCTAssertFalse(post.state.showsBody)
        XCTAssertEqual(post.kind, .unknown)
    }

    func testStateAndKindRawValues() {
        let pairs: [(String, CommunityPostState)] = [
            ("PUBLISHED", .published), ("HELD", .held), ("MODERATED", .moderated),
            ("UNDER_REVIEW", .underReview), ("DELETED_BY_AUTHOR", .deletedByAuthor)
        ]
        for (raw, expected) in pairs {
            XCTAssertEqual(CommunityPostState(rawValue: raw), expected)
        }
        XCTAssertEqual(CommunityPostKind(rawValue: "ANALYSIS"), .analysis)
        XCTAssertEqual(CommunityPostKind(rawValue: "PREDICTION"), .prediction)
        XCTAssertEqual(CommunityPostKind.analysis.queryValue, "analysis")
        XCTAssertEqual(CommunityPostKind.prediction.queryValue, "prediction")
        XCTAssertNil(CommunityPostKind.unknown.queryValue)
    }

    func testCreateBodyEncodesSnakeCaseKeysAndOmitsNil() throws {
        let body = CommunityPostCreateBody(kind: .analysis, title: "t", body: "b", fxPairId: "p1", eventId: nil)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])

        XCTAssertEqual(json["kind"] as? String, "ANALYSIS")
        XCTAssertEqual(json["title"] as? String, "t")
        XCTAssertEqual(json["body"] as? String, "b")
        XCTAssertEqual(json["fx_pair_id"] as? String, "p1")
        XCTAssertNil(json["event_id"])
        XCTAssertNil(json["prediction"])
        XCTAssertEqual(Set(json.keys), ["kind", "title", "body", "fx_pair_id"])
    }

    func testEditBodyOmitsUnchangedFields() throws {
        let onlyBody = CommunityPostEditBody(title: nil, body: "b2")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(onlyBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["body"])
    }

    func testFilterDTOsDecode() throws {
        let decoder = CommunityFeedFixtures.decoder()

        let pairs = try decoder.decode(CommunityPairFilterResponse.self, from: CommunityFeedFixtures.data(CommunityFeedFixtures.pairs))
        XCTAssertEqual(pairs.items.map(\.symbol), ["EURUSD", "USDJPY"])
        XCTAssertEqual(pairs.items[1].fxPairId, "p2")
        XCTAssertEqual(pairs.items[1].baseCurrency, "USD")
        XCTAssertEqual(pairs.items[1].quoteCurrency, "JPY")

        let events = try decoder.decode(CommunityEventFilterResponse.self, from: CommunityFeedFixtures.data(CommunityFeedFixtures.filterEvents))
        XCTAssertEqual(events.scope, "with_posts")
        XCTAssertEqual(events.items.first?.eventId, "e2")
        XCTAssertEqual(events.items.first?.date, "2030-01-08")
        XCTAssertEqual(events.items.first?.postCount, 5)

        let predictable = try decoder.decode(
            CommunityEventFilterPredictableResponse.self, from: CommunityFeedFixtures.data(CommunityFeedFixtures.predictableEvents)
        )
        XCTAssertEqual(predictable.predictionDeadlineMinutes, 15)
        XCTAssertEqual(predictable.items.first?.fxPairs.first?.symbol, "USDJPY")
        XCTAssertEqual(predictable.items.first?.windowMinutes, [15, 30, 60])
    }

    func testFilterEmptyArraysDecode() throws {
        let decoder = CommunityFeedFixtures.decoder()
        let pairs = try decoder.decode(CommunityPairFilterResponse.self, from: CommunityFeedFixtures.data(#"{"items":[]}"#))
        XCTAssertEqual(pairs.items, [])
        let events = try decoder.decode(CommunityEventFilterResponse.self, from: CommunityFeedFixtures.data(#"{"scope":"with_posts","items":[]}"#))
        XCTAssertEqual(events.items, [])
    }

    func testFeedFilterIsEmpty() {
        XCTAssertTrue(CommunityFeedFilter().isEmpty)
        XCTAssertTrue(CommunityFeedFilter(kind: .unknown).isEmpty)
        XCTAssertFalse(CommunityFeedFilter(fxPairId: "p1").isEmpty)
        XCTAssertFalse(CommunityFeedFilter(kind: .analysis).isEmpty)
    }
}

final class CommunityComposerValidationTests: XCTestCase {
    func testLimitsMatchTheBackend() {
        XCTAssertEqual(CommunityComposerLimits.titleMaxLength, 40)
        XCTAssertEqual(CommunityComposerLimits.bodyMaxLength, 400)
        XCTAssertEqual(CommunityComposerLimits.cooldownSeconds, 60)
        XCTAssertEqual(CommunityComposerLimits.editWindowMinutes, 15)
    }

    func testEmptyAndWhitespaceAreIssues() {
        XCTAssertEqual(CommunityComposerLimits.titleIssue(""), .titleEmpty)
        XCTAssertEqual(CommunityComposerLimits.titleIssue("  \n "), .titleEmpty)
        XCTAssertEqual(CommunityComposerLimits.bodyIssue("   "), .bodyEmpty)
        XCTAssertEqual(CommunityComposerLimits.issues(title: "", body: ""), [.titleEmpty, .bodyEmpty])
    }

    func testTitleBoundary() {
        XCTAssertNil(CommunityComposerLimits.titleIssue(String(repeating: "あ", count: 40)))
        XCTAssertEqual(CommunityComposerLimits.titleIssue(String(repeating: "あ", count: 41)), .titleTooLong(count: 41))
        // 前後の空白は数えない。
        XCTAssertNil(CommunityComposerLimits.titleIssue("  " + String(repeating: "a", count: 40) + "  "))
    }

    func testBodyBoundary() {
        XCTAssertNil(CommunityComposerLimits.bodyIssue(String(repeating: "あ", count: 400)))
        XCTAssertEqual(CommunityComposerLimits.bodyIssue(String(repeating: "あ", count: 401)), .bodyTooLong(count: 401))
    }

    func testCountsCodePointsNotUTF16Units() {
        // 絵文字 1 つ = 1 コードポイント(UTF-16 では 2)。40 個は上限ちょうど。
        XCTAssertEqual(CommunityComposerLimits.count(of: "😀"), 1)
        XCTAssertNil(CommunityComposerLimits.titleIssue(String(repeating: "😀", count: 40)))
        XCTAssertEqual(CommunityComposerLimits.titleIssue(String(repeating: "😀", count: 41)), .titleTooLong(count: 41))
    }

    func testValidInputHasNoIssues() {
        XCTAssertEqual(CommunityComposerLimits.issues(title: "タイトル", body: "本文"), [])
    }
}
