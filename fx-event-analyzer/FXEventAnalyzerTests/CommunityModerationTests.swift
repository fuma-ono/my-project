import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I4(通報・ブロック・ブロック一覧)の単体テスト。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。

private func bodyDictionary(_ endpoint: Endpoint?) -> [String: Any]? {
    guard let body = endpoint?.body else { return nil }
    return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

// MARK: - DTO

final class CommunityModerationModelsTests: XCTestCase {
    func testReportReasonRawValuesAreTheApiValuesInScreenOrder() {
        XCTAssertEqual(
            CommunityReportReason.allCases.map { $0.rawValue },
            ["SPAM", "HARASSMENT", "SOLICITATION_FRAUD", "PERSONAL_INFO", "INAPPROPRIATE", "OTHER"]
        )
    }

    func testReportRequestEncodesSnakeCaseKeysAndOmitsNilNote() throws {
        let request = CommunityReportRequest(
            targetType: .post, targetId: "80000000-0000-0000-0000-000000000001", reason: .solicitationFraud, note: nil
        )
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["target_type"] as? String, "post")
        XCTAssertEqual(json["target_id"] as? String, "80000000-0000-0000-0000-000000000001")
        XCTAssertEqual(json["reason"] as? String, "SOLICITATION_FRAUD")
        XCTAssertNil(json["note"])
        XCTAssertEqual(json.count, 3)
    }

    func testReportRequestEncodesNoteWhenPresent() throws {
        let request = CommunityReportRequest(targetType: .comment, targetId: "x", reason: .other, note: "詳細")
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["target_type"] as? String, "comment")
        XCTAssertEqual(json["note"] as? String, "詳細")
    }

    func testBlockedUsersDecodeWithBackendDates() throws {
        let data = CommunityModerationFixtures.data(CommunityModerationFixtures.blockedUsersTwo)
        let response = try CommunityModerationFixtures.decoder().decode(CommunityBlockedUsersResponse.self, from: data)

        XCTAssertEqual(response.items.count, 2)
        XCTAssertEqual(response.items[0].id, "70000000-0000-0000-0000-000000000001")
        XCTAssertEqual(response.items[0].displayName, "スパム太郎(サンプル)")
        XCTAssertNotNil(response.items[0].blockedAt)
        XCTAssertNotNil(response.items[1].blockedAt)
    }

    func testBlockedUsersDecodeEmptyList() throws {
        let data = CommunityModerationFixtures.data(CommunityModerationFixtures.blockedUsersEmpty)
        let response = try CommunityModerationFixtures.decoder().decode(CommunityBlockedUsersResponse.self, from: data)

        XCTAssertTrue(response.items.isEmpty)
    }
}

// MARK: - サービス(パス・メソッド・body)

final class CommunityModerationServiceTests: XCTestCase {
    func testReportPostsToTheReportsPathWithTheReasonInTheBody() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let service = CommunityModerationService(apiClient: apiClient)

        try await service.report(CommunityReportRequest(targetType: .post, targetId: "p1", reason: .harassment, note: nil))

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/reports")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .post)
        let body = bodyDictionary(apiClient.lastEndpoint)
        XCTAssertEqual(body?["reason"] as? String, "HARASSMENT")
        XCTAssertEqual(body?["target_id"] as? String, "p1")
    }

    func testBlockPutsToTheBlocksPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunityModerationService(apiClient: apiClient).block(userId: "u1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/blocks/u1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
        XCTAssertNil(apiClient.lastEndpoint?.body)
    }

    func testUnblockDeletesTheBlocksPath() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())

        try await CommunityModerationService(apiClient: apiClient).unblock(userId: "u1")

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/blocks/u1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .delete)
    }

    func testFetchBlockedUsersGetsTheMyBlocksPath() async throws {
        let apiClient = MockAPIClient()
        let expected = CommunityBlockedUsersResponse(items: [CommunityModerationFixtures.blockedUser("u1")])
        apiClient.result = .success(expected)

        let result = try await CommunityModerationService(apiClient: apiClient).fetchBlockedUsers()

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/blocks")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(result, expected)
    }

    func testServiceRethrowsApiErrors() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .conflict, message: "dup", httpStatus: 409))

        do {
            try await CommunityModerationService(apiClient: apiClient).report(
                CommunityReportRequest(targetType: .post, targetId: "p1", reason: .spam, note: nil)
            )
            XCTFail("Expected an error to be thrown")
        } catch let error as APIError {
            XCTAssertEqual(error, .server(code: .conflict, message: "dup", httpStatus: 409))
        } catch {
            XCTFail("Expected APIError, got \(error)")
        }
    }
}

// MARK: - 失敗の分類

final class CommunityModerationFailureTests: XCTestCase {
    private func server(_ code: APIErrorCode, _ status: Int) -> APIError {
        APIError.server(code: code, message: "m", httpStatus: status)
    }

    func testStatusAndCodeMapping() {
        XCTAssertEqual(CommunityModerationFailure.from(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(CommunityModerationFailure.from(APIError.transport("x")), .network)
        XCTAssertEqual(CommunityModerationFailure.from(APIError.decoding("x")), .server)
        XCTAssertEqual(CommunityModerationFailure.from(server(.unauthorized, 401)), .loginRequired)
        XCTAssertEqual(CommunityModerationFailure.from(server(.forbidden, 403)), .forbidden)
        XCTAssertEqual(CommunityModerationFailure.from(server(.notFound, 404)), .notFound)
        XCTAssertEqual(CommunityModerationFailure.from(server(.conflict, 409)), .conflict)
        XCTAssertEqual(CommunityModerationFailure.from(server(.validationError, 422)), .invalid)
        XCTAssertEqual(CommunityModerationFailure.from(server(.rateLimited, 429)), .rateLimited)
        XCTAssertEqual(CommunityModerationFailure.from(server(.serviceUnavailable, 503)), .server)
        XCTAssertEqual(CommunityModerationFailure.from(server(.internalError, 500)), .server)
        XCTAssertEqual(CommunityModerationFailure.from(APIError.unexpectedStatus(429)), .rateLimited)
        XCTAssertEqual(CommunityModerationFailure.from(APIError.unexpectedStatus(502)), .server)
    }

    func testNonApiErrorIsANetworkFailure() {
        struct Other: Error {}
        XCTAssertEqual(CommunityModerationFailure.from(Other()), .network)
    }

    func testReasonTakesPrecedenceOverTheCode() {
        let forbidden = server(.forbidden, 403)
        XCTAssertEqual(CommunityModerationFailure.from(forbidden, reason: "NOT_INVITED"), .notInvited)
        XCTAssertEqual(CommunityModerationFailure.from(forbidden, reason: "ACCOUNT_RESTRICTED"), .accountRestricted)
        XCTAssertEqual(CommunityModerationFailure.from(forbidden, reason: "TERMS_NOT_ACCEPTED"), .termsNotAccepted)
        let unavailable = server(.serviceUnavailable, 503)
        XCTAssertEqual(CommunityModerationFailure.from(unavailable, reason: "WRITES_PAUSED"), .writesPaused)
        XCTAssertEqual(CommunityModerationFailure.from(unavailable, reason: "WRITE_MODE_UNAVAILABLE"), .writeModeUnavailable)
        let invalid = server(.validationError, 422)
        XCTAssertEqual(CommunityModerationFailure.from(invalid, reason: "PREDICTION_DEADLINE_PASSED"), .predictionRejected)
        XCTAssertEqual(CommunityModerationFailure.from(invalid, reason: "PREDICTION_ALREADY_EXISTS"), .predictionRejected)
    }

    func testUnknownReasonFallsBackToTheCode() {
        XCTAssertEqual(CommunityModerationFailure.from(server(.forbidden, 403), reason: "SOMETHING_NEW"), .forbidden)
        XCTAssertNil(CommunityModerationFailure.failure(forReason: nil))
        XCTAssertNil(CommunityModerationFailure.failure(forReason: "SOMETHING_NEW"))
    }
}

// MARK: - 文言テーブル(【仮】)

final class CommunityModerationTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityModerationText.all + CommunitySavedText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testBlockTextsDoNotUseTheWordSearch() {
        for draft in CommunityModerationText.blockTexts {
            XCTAssertFalse(draft.text.contains("検索"), draft.text)
        }
    }

    func testEveryReasonHasADistinctGatedLabel() {
        let labels = CommunityReportReason.allCases.map { CommunityModerationText.reasonLabel($0) }
        XCTAssertEqual(Set(labels.map { $0.text }).count, CommunityReportReason.allCases.count)
        for label in labels {
            XCTAssertEqual(label.gate, .k6)
        }
    }

    func testEveryFailureHasAMessage() {
        let failures: [CommunityModerationFailure] = [
            .notConfigured, .loginRequired, .accountRestricted, .notInvited, .termsNotAccepted, .forbidden,
            .writesPaused, .writeModeUnavailable, .notFound, .conflict, .invalid, .predictionRejected,
            .rateLimited, .network, .server
        ]
        for failure in failures {
            XCTAssertFalse(CommunityModerationText.message(for: failure).text.isEmpty)
        }
    }
}

// MARK: - 通報シートの状態機械

@MainActor
final class CommunityReportViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: MockAPIClient) -> CommunityReportViewModel {
        CommunityReportViewModel(
            service: CommunityModerationService(apiClient: apiClient), targetType: .post, targetId: "p1"
        )
    }

    func testInitialStateCannotSubmitUntilAReasonIsSelected() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertNil(viewModel.selectedReason)
        XCTAssertFalse(viewModel.canSubmit)

        viewModel.select(.spam)

        XCTAssertEqual(viewModel.selectedReason, .spam)
        XCTAssertTrue(viewModel.canSubmit)
    }

    func testSubmitWithoutAReasonDoesNothing() async {
        let apiClient = MockAPIClient()
        let viewModel = makeViewModel(apiClient)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertTrue(apiClient.requestedPaths.isEmpty)
    }

    func testSubmitSuccessSendsTheSelectedReasonAndEndsSubmitted() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.personalInfo)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .submitted)
        XCTAssertEqual(apiClient.requestedPaths, ["community/reports"])
        XCTAssertEqual(bodyDictionary(apiClient.lastEndpoint)?["reason"] as? String, "PERSONAL_INFO")
        XCTAssertFalse(viewModel.canSubmit)
    }

    func testAfterSubmittedAnotherSubmitAndSelectAreIgnored() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.spam)
        await viewModel.submit()

        viewModel.select(.other)
        await viewModel.submit()

        XCTAssertEqual(viewModel.selectedReason, .spam)
        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }

    func testConflictBecomesDuplicateAndCannotBeSentAgain() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .conflict, message: "dup", httpStatus: 409))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.spam)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .duplicate)
        XCTAssertFalse(viewModel.canSubmit)
    }

    func testFailureCanBeRetriedAndThenSucceeds() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.inappropriate)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .failed(.network))
        XCTAssertTrue(viewModel.canSubmit)

        apiClient.result = .success(EmptyResponse())
        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .submitted)
        XCTAssertEqual(apiClient.requestedPaths.count, 2)
    }

    func testRateLimitedFailureIsClassified() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.server(code: .rateLimited, message: "slow", httpStatus: 429))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.other)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .failed(.rateLimited))
    }

    func testSelectingAfterAFailureReturnsToIdle() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.spam)
        await viewModel.submit()

        viewModel.select(.harassment)

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertEqual(viewModel.selectedReason, .harassment)
    }
}

// MARK: - ブロック確認の状態機械

@MainActor
final class CommunityBlockConfirmViewModelTests: XCTestCase {
    func testConfirmSuccessEndsBlocked() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = CommunityBlockConfirmViewModel(
            service: CommunityModerationService(apiClient: apiClient), userId: "u1", displayName: "K"
        )

        XCTAssertEqual(viewModel.state, .confirming)
        await viewModel.confirm()

        XCTAssertEqual(viewModel.state, .blocked)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/blocks/u1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .put)
    }

    func testConfirmFailureCanBeRetried() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = CommunityBlockConfirmViewModel(
            service: CommunityModerationService(apiClient: apiClient), userId: "u1", displayName: "K"
        )

        await viewModel.confirm()
        XCTAssertEqual(viewModel.state, .failed(.network))

        apiClient.result = .success(EmptyResponse())
        await viewModel.confirm()
        XCTAssertEqual(viewModel.state, .blocked)
    }

    func testConfirmAfterBlockedDoesNotSendAgain() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(EmptyResponse())
        let viewModel = CommunityBlockConfirmViewModel(
            service: CommunityModerationService(apiClient: apiClient), userId: "u1", displayName: "K"
        )
        await viewModel.confirm()

        await viewModel.confirm()

        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }
}

// MARK: - ブロック一覧の状態機械

@MainActor
final class CommunityBlockedListViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityBlockedListViewModel {
        CommunityBlockedListViewModel(service: CommunityModerationService(apiClient: apiClient))
    }

    func testInitialStateIsLoading() {
        XCTAssertEqual(makeViewModel(MockAPIClient()).state, .loading)
    }

    func testLoadShowsTheUsers() async {
        let apiClient = MockAPIClient()
        let users = [CommunityModerationFixtures.blockedUser("u1"), CommunityModerationFixtures.blockedUser("u2")]
        apiClient.result = .success(CommunityBlockedUsersResponse(items: users))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(users))
    }

    func testLoadWithNoUsersIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityBlockedUsersResponse(items: []))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .empty)
    }

    func testLoadFailureIsAnErrorThatCanBeRetried() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.network))

        apiClient.result = .success(CommunityBlockedUsersResponse(items: []))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .empty)
    }

    func testUnblockRemovesTheRowAndEndsEmptyWhenLast() async {
        let apiClient = SequentialMockAPIClient([
            CommunityBlockedUsersResponse(items: [CommunityModerationFixtures.blockedUser("u1")]),
            EmptyResponse()
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.unblock(userId: "u1")

        XCTAssertEqual(viewModel.state, .empty)
        XCTAssertTrue(viewModel.unblockingUserIds.isEmpty)
        XCTAssertNil(viewModel.unblockFailure)
        XCTAssertEqual(apiClient.endpoints.last?.path, "community/blocks/u1")
        XCTAssertEqual(apiClient.endpoints.last?.method, .delete)
    }

    func testUnblockFailureKeepsTheListAndReportsTheFailure() async {
        let users = [CommunityModerationFixtures.blockedUser("u1"), CommunityModerationFixtures.blockedUser("u2")]
        let apiClient = SequentialMockAPIClient([
            CommunityBlockedUsersResponse(items: users),
            APIError.transport("offline")
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()

        await viewModel.unblock(userId: "u1")

        XCTAssertEqual(viewModel.state, .loaded(users))
        XCTAssertEqual(viewModel.unblockFailure, .network)
        XCTAssertTrue(viewModel.unblockingUserIds.isEmpty)
    }

    func testReloadClearsAnUnblockFailure() async {
        let users = [CommunityModerationFixtures.blockedUser("u1")]
        let apiClient = SequentialMockAPIClient([
            CommunityBlockedUsersResponse(items: users),
            APIError.transport("offline"),
            CommunityBlockedUsersResponse(items: users)
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.load()
        await viewModel.unblock(userId: "u1")
        XCTAssertNotNil(viewModel.unblockFailure)

        await viewModel.load()

        XCTAssertNil(viewModel.unblockFailure)
    }
}

// MARK: - reason つきラッパー(APIErrorWithReason)の分類

/// 基盤の APIClient は community/ の経路で reason があるとき `APIErrorWithReason` を投げる。
/// `CommunityModerationFailure.from(_:)` は先頭で unwrap するため、ラッパーを `.network` に誤分類しない。
/// 行は計画書(apiclient_option_c_final_plan.txt)7.1 の「ラッパーする」行と「導入後・unwrap あり」列に 1 対 1。
final class CommunityModerationWrappedFailureTests: XCTestCase {
    struct Row {
        let code: APIErrorCode
        let status: Int
        let reason: String
        let expected: CommunityModerationFailure
    }

    static let rows: [Row] = [
        Row(code: .forbidden, status: 403, reason: "NOT_INVITED", expected: .notInvited),
        Row(code: .forbidden, status: 403, reason: "ACCOUNT_RESTRICTED", expected: .accountRestricted),
        Row(code: .forbidden, status: 403, reason: "TERMS_NOT_ACCEPTED", expected: .termsNotAccepted),
        Row(code: .forbidden, status: 403, reason: "EDIT_WINDOW_EXPIRED", expected: .forbidden),
        Row(code: .forbidden, status: 403, reason: "POST_NOT_EDITABLE", expected: .forbidden),
        Row(code: .forbidden, status: 403, reason: "NOT_ALLOWED", expected: .forbidden),
        Row(code: .forbidden, status: 403, reason: "COMMUNITY_AUTHOR_REQUIRED", expected: .forbidden),
        Row(code: .conflict, status: 409, reason: "ALREADY_REPORTED", expected: .conflict),
        Row(code: .conflict, status: 409, reason: "ALREADY_VOTED", expected: .conflict),
        Row(code: .conflict, status: 409, reason: "POLL_CLOSED", expected: .conflict),
        Row(code: .conflict, status: 409, reason: "PREDICTION_ALREADY_EXISTS", expected: .predictionRejected),
        Row(code: .validationError, status: 422, reason: "CANNOT_REPORT_OWN", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "CANNOT_BLOCK_SELF", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_CONTACT", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_URL", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_DUPLICATE", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_NG_WORD", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_ASSERTION", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FILTER_REJECTED", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "TERMS_VERSION_MISMATCH", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "FX_PAIR_NOT_FOUND", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "EVENT_NOT_FOUND", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "PREDICTIONS_DISABLED", expected: .invalid),
        Row(code: .validationError, status: 422, reason: "PREDICTION_EVENT_NOT_EXACT", expected: .predictionRejected),
        Row(code: .validationError, status: 422, reason: "PREDICTION_EVENT_NOT_AVAILABLE", expected: .predictionRejected),
        Row(code: .validationError, status: 422, reason: "PREDICTION_DEADLINE_PASSED", expected: .predictionRejected),
        Row(code: .rateLimited, status: 429, reason: "DAILY_LIMIT", expected: .rateLimited),
        Row(code: .rateLimited, status: 429, reason: "COOLDOWN", expected: .rateLimited),
        Row(code: .rateLimited, status: 429, reason: "MINUTE_LIMIT", expected: .rateLimited),
        Row(code: .rateLimited, status: 429, reason: "PREDICTION_DAILY_LIMIT", expected: .predictionRejected),
        Row(code: .serviceUnavailable, status: 503, reason: "WRITES_PAUSED", expected: .writesPaused),
        Row(code: .serviceUnavailable, status: 503, reason: "WRITE_MODE_UNAVAILABLE", expected: .writeModeUnavailable),
        Row(code: .serviceUnavailable, status: 503, reason: "FILTER_UNAVAILABLE", expected: .server),
    ]

    private static func wrapper(_ row: Row) -> APIErrorWithReason {
        APIErrorWithReason(
            underlying: .server(code: row.code, message: "m", httpStatus: row.status),
            reason: row.reason,
            writeMode: nil
        )
    }

    // M4-1
    func testWrappedErrorsFollowTheTruthTable() {
        for row in Self.rows {
            let failure = CommunityModerationFailure.from(Self.wrapper(row))
            XCTAssertEqual(failure, row.expected, "\(row.status) \(row.reason)")
            // 有効化後に誤分類(.network)へ落ちないこと。
            XCTAssertNotEqual(failure, .network, "\(row.status) \(row.reason) must not be misclassified as network")
        }
    }

    // M4-2
    func testWrapperAndExplicitReasonAreEquivalent() {
        for row in Self.rows {
            let wrapper = Self.wrapper(row)
            XCTAssertEqual(
                CommunityModerationFailure.from(wrapper),
                CommunityModerationFailure.from(wrapper.underlying, reason: wrapper.reason),
                "\(row.status) \(row.reason)"
            )
        }
    }

    func testReasonlessErrorsKeepTheirMapping() {
        // reason なしのエラー(ラッパーにならない)は従来どおり code / HTTP で分類される。
        XCTAssertEqual(
            CommunityModerationFailure.from(APIError.server(code: .conflict, message: "m", httpStatus: 409)), .conflict
        )
        XCTAssertEqual(
            CommunityModerationFailure.from(APIError.server(code: .unauthorized, message: "m", httpStatus: 401)), .loginRequired
        )
        XCTAssertEqual(CommunityModerationFailure.from(APIError.unexpectedStatus(404)), .notFound)
    }
}

// MARK: - 通報シート: ラッパー経由(M4-4・M4-5)

@MainActor
final class CommunityReportViewModelWrappedErrorTests: XCTestCase {
    private func makeViewModel(_ apiClient: MockAPIClient) -> CommunityReportViewModel {
        CommunityReportViewModel(
            service: CommunityModerationService(apiClient: apiClient), targetType: .post, targetId: "p1"
        )
    }

    // M4-4
    func testReportDuplicateViaWrapperBecomesDuplicate() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIErrorWithReason(
            underlying: .server(code: .conflict, message: "dup", httpStatus: 409),
            reason: "ALREADY_REPORTED",
            writeMode: nil
        ))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.spam)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .duplicate)
        XCTAssertFalse(viewModel.canSubmit)
    }

    // M4-5
    func testReportDailyLimitViaWrapperIsRateLimited() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIErrorWithReason(
            underlying: .server(code: .rateLimited, message: "slow", httpStatus: 429),
            reason: "DAILY_LIMIT",
            writeMode: nil
        ))
        let viewModel = makeViewModel(apiClient)
        viewModel.select(.other)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .failed(.rateLimited))
    }
}

// MARK: - 実クライアント(スタブ)経由(E1。基盤の S2 を取り込んだ後に成立する)

/// URLProtocol で応答を返し、基盤の `URLSessionAPIClient` → サービス → VM → 状態まで通す。
/// 他のテストファイルの URLProtocol(private)とは別の名前にしてある。
private final class ModerationStubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.handler?(request) ?? (200, Data("{}".utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class CommunityModerationThroughRealClientTests: XCTestCase {
    // E1
    func testReportDuplicateThroughRealClient() async {
        let body = Data(#"{"error":{"code":"CONFLICT","message":"dup","reason":"ALREADY_REPORTED"}}"#.utf8)
        ModerationStubURLProtocol.handler = { _ in (409, body) }
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityModerationThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModerationStubURLProtocol.self]
        let client = URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
        let viewModel = CommunityReportViewModel(
            service: CommunityModerationService(apiClient: client), targetType: .post, targetId: "p1"
        )
        viewModel.select(.spam)

        await viewModel.submit()

        XCTAssertEqual(viewModel.state, .duplicate)
    }
}
