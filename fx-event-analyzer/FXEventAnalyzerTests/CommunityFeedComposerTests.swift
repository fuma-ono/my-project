import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1 の投稿の作成・編集・削除の ViewModel の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

@MainActor
final class CommunityComposerViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient, now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }) -> CommunityComposerViewModel {
        CommunityComposerViewModel(service: CommunityPostService(apiClient: apiClient), now: now)
    }

    private func fill(_ viewModel: CommunityComposerViewModel) {
        viewModel.draftTitle = "  タイトル  "
        viewModel.draftBody = "本文"
    }

    private func sentJSON(_ apiClient: MockAPIClient) throws -> [String: Any] {
        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testInitialStateCannotSubmit() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.state, .editing)
        XCTAssertFalse(viewModel.canSubmit)
        XCTAssertEqual(viewModel.issues, [.titleEmpty, .bodyEmpty])
    }

    func testCanSubmitOnlyWhenBothAreValid() {
        let viewModel = makeViewModel(MockAPIClient())
        viewModel.draftTitle = "t"
        XCTAssertFalse(viewModel.canSubmit)
        viewModel.draftBody = String(repeating: "a", count: 401)
        XCTAssertFalse(viewModel.canSubmit)
        XCTAssertEqual(viewModel.issues, [.bodyTooLong(count: 401)])
        viewModel.draftBody = String(repeating: "a", count: 400)
        XCTAssertTrue(viewModel.canSubmit)
        viewModel.draftTitle = String(repeating: "a", count: 41)
        XCTAssertFalse(viewModel.canSubmit)
    }

    func testCountsIgnoreSurroundingWhitespace() {
        let viewModel = makeViewModel(MockAPIClient())
        viewModel.draftTitle = "  ab  "
        viewModel.draftBody = "\n\nc"

        XCTAssertEqual(viewModel.titleCount, 2)
        XCTAssertEqual(viewModel.bodyCount, 1)
    }

    func testSubmitSendsTrimmedAnalysisBodyWithTags() async throws {
        let apiClient = MockAPIClient()
        let created = CommunityFeedFixtures.post("new", isMine: true)
        apiClient.result = .success(created)
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)
        viewModel.selectedPairId = "p1"
        viewModel.selectedEventId = "e1"

        let result = await viewModel.submit()

        XCTAssertEqual(result, created)
        XCTAssertEqual(viewModel.state, .published(created))
        XCTAssertFalse(viewModel.canSubmit)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .post)
        let json = try sentJSON(apiClient)
        XCTAssertEqual(json["kind"] as? String, "ANALYSIS")
        XCTAssertEqual(json["title"] as? String, "タイトル")
        XCTAssertEqual(json["body"] as? String, "本文")
        XCTAssertEqual(json["fx_pair_id"] as? String, "p1")
        XCTAssertEqual(json["event_id"] as? String, "e1")
        XCTAssertNil(json["prediction"])
    }

    func testSubmitWithoutTagsOmitsThem() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("new"))
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)

        await viewModel.submit()

        let json = try sentJSON(apiClient)
        XCTAssertNil(json["fx_pair_id"])
        XCTAssertNil(json["event_id"])
    }

    func testHeldResponseIsHeldNotPublished() async {
        let apiClient = MockAPIClient()
        let held = CommunityFeedFixtures.post("h", state: .held, isMine: true)
        apiClient.result = .success(held)
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .held(held))
    }

    func testInvalidInputDoesNotCallTheServer() async {
        let apiClient = MockAPIClient()
        let viewModel = makeViewModel(apiClient)
        viewModel.draftTitle = "t"

        let result = await viewModel.submit()

        XCTAssertNil(result)
        XCTAssertNil(apiClient.lastEndpoint)
        XCTAssertEqual(viewModel.state, .editing)
    }

    func testSubmitCannotRunTwiceAfterSuccess() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("new"))
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)
        await viewModel.submit()

        let second = await viewModel.submit()

        XCTAssertNil(second)
        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }

    func testEveryWriteFailureIsClassified() async {
        let rows: [(APIErrorCode, Int, String, CommunityPostsFailure)] = [
            (.rateLimited, 429, "COOLDOWN", .cooldown),
            (.rateLimited, 429, "DAILY_LIMIT", .dailyLimit),
            (.validationError, 422, "FILTER_CONTACT", .filterRejected(.contact)),
            (.validationError, 422, "FILTER_URL", .filterRejected(.url)),
            (.validationError, 422, "FILTER_ASSERTION", .filterRejected(.assertion)),
            (.validationError, 422, "FILTER_DUPLICATE", .filterRejected(.duplicate)),
            (.serviceUnavailable, 503, "FILTER_UNAVAILABLE", .filterUnavailable),
            (.forbidden, 403, "TERMS_NOT_ACCEPTED", .termsNotAccepted),
            (.forbidden, 403, "NOT_INVITED", .notInvited),
            (.forbidden, 403, "ACCOUNT_RESTRICTED", .accountRestricted),
            (.serviceUnavailable, 503, "WRITES_PAUSED", .writesPaused),
            (.serviceUnavailable, 503, "WRITE_MODE_UNAVAILABLE", .writeModeUnavailable),
            (.validationError, 422, "FX_PAIR_NOT_FOUND", .pairNotFound),
            (.validationError, 422, "EVENT_NOT_FOUND", .eventNotFound)
        ]
        for (code, status, reason, expected) in rows {
            let apiClient = MockAPIClient()
            apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: code, status: status, reason: reason))
            let viewModel = makeViewModel(apiClient)
            fill(viewModel)

            let result = await viewModel.submit()

            XCTAssertNil(result, reason)
            XCTAssertEqual(viewModel.state, .failed(expected), reason)
            XCTAssertTrue(viewModel.canSubmit, reason)
        }
    }

    func testCooldownSetsAHintWithTheBackendInterval() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: .rateLimited, status: 429, reason: "COOLDOWN"))
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let viewModel = makeViewModel(apiClient, now: { clock })
        fill(viewModel)

        await viewModel.submit()

        XCTAssertEqual(viewModel.cooldownEndsAt, clock.addingTimeInterval(60))
        XCTAssertEqual(viewModel.cooldownRemainingSeconds(), 60)
    }

    func testCooldownHintIsAbsentWithoutCooldownAndExpires() async {
        let viewModel = makeViewModel(MockAPIClient())
        XCTAssertNil(viewModel.cooldownEndsAt)
        XCTAssertNil(viewModel.cooldownRemainingSeconds())

        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: .rateLimited, status: 429, reason: "COOLDOWN"))
        var current = Date(timeIntervalSince1970: 1_800_000_000)
        let timed = makeViewModel(apiClient, now: { current })
        fill(timed)
        await timed.submit()
        current = current.addingTimeInterval(61)
        XCTAssertNil(timed.cooldownRemainingSeconds())
    }

    func testEditingAfterAFailureClearsTheFailure() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: .validationError, status: 422, reason: "FILTER_URL"))
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)
        await viewModel.submit()
        XCTAssertEqual(viewModel.state, .failed(.filterRejected(.url)))

        viewModel.draftBody = "本文を直した"

        XCTAssertEqual(viewModel.state, .editing)
    }

    func testRetryAfterFailureCanSucceed() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)
        fill(viewModel)
        await viewModel.submit()
        XCTAssertEqual(viewModel.state, .failed(.network))

        let created = CommunityFeedFixtures.post("new")
        apiClient.result = .success(created)
        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .published(created))
    }
}

@MainActor
final class CommunityPostEditViewModelTests: XCTestCase {
    private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeViewModel(
        _ apiClient: APIClient,
        post: CommunityPost? = nil,
        now: Date? = nil
    ) -> CommunityPostEditViewModel {
        let target = post ?? CommunityFeedFixtures.post("p1", title: "元のタイトル", body: "元の本文", isMine: true, createdAt: createdAt)
        let clock = now ?? createdAt.addingTimeInterval(60)
        return CommunityPostEditViewModel(service: CommunityPostService(apiClient: apiClient), post: target, now: { clock })
    }

    func testStartsFromThePostTextWithNoChanges() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.draftTitle, "元のタイトル")
        XCTAssertEqual(viewModel.draftBody, "元の本文")
        XCTAssertFalse(viewModel.hasChanges)
        XCTAssertFalse(viewModel.canSave)
        XCTAssertTrue(viewModel.isEditableByState)
    }

    func testOtherPeoplesPostsAndFramesAreNotEditable() {
        let others = CommunityFeedFixtures.post("p1", isMine: false)
        XCTAssertFalse(makeViewModel(MockAPIClient(), post: others).isEditableByState)
        let frame = CommunityFeedFixtures.post("p1", state: .moderated, isMine: true)
        XCTAssertFalse(makeViewModel(MockAPIClient(), post: frame).isEditableByState)
        let held = CommunityFeedFixtures.post("p1", state: .held, isMine: true)
        XCTAssertTrue(makeViewModel(MockAPIClient(), post: held).isEditableByState)
    }

    func testEditWindowIsFifteenMinutes() {
        XCTAssertTrue(makeViewModel(MockAPIClient(), now: createdAt.addingTimeInterval(15 * 60)).isWithinEditWindow())
        XCTAssertFalse(makeViewModel(MockAPIClient(), now: createdAt.addingTimeInterval(15 * 60 + 1)).isWithinEditWindow())
    }

    func testSaveSendsOnlyTheChangedField() async throws {
        let apiClient = MockAPIClient()
        let updated = CommunityFeedFixtures.post("p1", title: "元のタイトル", body: "新しい本文", isMine: true, createdAt: createdAt)
        apiClient.result = .success(updated)
        let viewModel = makeViewModel(apiClient)
        viewModel.draftBody = "  新しい本文  "
        XCTAssertTrue(viewModel.canSave)

        let result = await viewModel.save()

        XCTAssertEqual(result, updated)
        XCTAssertEqual(viewModel.state, .saved(updated))
        XCTAssertEqual(viewModel.post, updated)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .patch)
        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["body"])
        XCTAssertEqual(json["body"] as? String, "新しい本文")
    }

    func testSaveSendsBothWhenBothChanged() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("p1", isMine: true))
        let viewModel = makeViewModel(apiClient)
        viewModel.draftTitle = "新題"
        viewModel.draftBody = "新本文"

        await viewModel.save()

        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["title", "body"])
    }

    func testEmptyOrTooLongInputBlocksSaving() {
        let viewModel = makeViewModel(MockAPIClient())
        viewModel.draftBody = "   "
        XCTAssertEqual(viewModel.issues, [.bodyEmpty])
        XCTAssertFalse(viewModel.canSave)
        viewModel.draftBody = String(repeating: "a", count: 401)
        XCTAssertFalse(viewModel.canSave)
        viewModel.draftBody = "ok"
        viewModel.draftTitle = String(repeating: "a", count: 41)
        XCTAssertFalse(viewModel.canSave)
    }

    func testPostWithoutATitleCanEditTheBodyOnly() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityFeedFixtures.post("p1", isMine: true))
        let prediction = CommunityFeedFixtures.post("p1", title: nil, body: "本文", isMine: true, createdAt: createdAt)
        let viewModel = makeViewModel(apiClient, post: prediction)
        viewModel.draftBody = "変えた"

        XCTAssertEqual(viewModel.issues, [])
        await viewModel.save()

        let data = try XCTUnwrap(apiClient.lastEndpoint?.body)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["body"])
    }

    func testSaveFailuresAreClassified() async {
        let rows: [(APIErrorCode, Int, String, CommunityPostsFailure)] = [
            (.forbidden, 403, "EDIT_WINDOW_EXPIRED", .editWindowExpired),
            (.forbidden, 403, "POST_NOT_EDITABLE", .postNotEditable),
            (.validationError, 422, "FILTER_NG_WORD", .filterRejected(.ngWord)),
            (.serviceUnavailable, 503, "WRITES_PAUSED", .writesPaused),
            (.forbidden, 403, "TERMS_NOT_ACCEPTED", .termsNotAccepted)
        ]
        for (code, status, reason, expected) in rows {
            let apiClient = MockAPIClient()
            apiClient.result = .failure(CommunityFeedFixtures.wrapped(code: code, status: status, reason: reason))
            let viewModel = makeViewModel(apiClient)
            viewModel.draftBody = "変更"

            let result = await viewModel.save()

            XCTAssertNil(result, reason)
            XCTAssertEqual(viewModel.state, .failed(expected), reason)
        }
    }

    func testNotFoundOnSave() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .notFound, message: "gone", httpStatus: 404))
        let viewModel = makeViewModel(apiClient)
        viewModel.draftBody = "変更"

        await viewModel.save()

        XCTAssertEqual(viewModel.state, .failed(.notFound))
    }

    func testSaveWithNoChangesDoesNotCallTheServer() async {
        let apiClient = MockAPIClient()
        let viewModel = makeViewModel(apiClient)

        let result = await viewModel.save()

        XCTAssertNil(result)
        XCTAssertNil(apiClient.lastEndpoint)
    }
}

@MainActor
final class CommunityPostDeleteViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityPostDeleteViewModel {
        CommunityPostDeleteViewModel(service: CommunityPostService(apiClient: apiClient), postId: "p1")
    }

    func testDeleteSucceeds() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = makeViewModel(apiClient)

        let ok = await viewModel.delete()

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.state, .deleted)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testDeleteNotFoundIsAFailure() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .notFound, message: "gone", httpStatus: 404))
        let viewModel = makeViewModel(apiClient)

        let ok = await viewModel.delete()

        XCTAssertFalse(ok)
        XCTAssertEqual(viewModel.state, .failed(.notFound))
    }

    func testDeleteFailureCanBeRetried() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)
        let first = await viewModel.delete()
        XCTAssertFalse(first)
        XCTAssertEqual(viewModel.state, .failed(.network))

        apiClient.result = .success(EmptyResponse())
        let second = await viewModel.delete()

        XCTAssertTrue(second)
        XCTAssertEqual(viewModel.state, .deleted)
    }

    func testDeleteTwiceAfterSuccessDoesNotCallAgain() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = makeViewModel(apiClient)
        await viewModel.delete()

        let again = await viewModel.delete()

        XCTAssertFalse(again)
        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }
}
