import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I3 アンケート(GET /community/polls、GET /community/polls/:id、POST /community/polls/:id/vote)と
// 予想の型(CommunityPredictionInfo)の単体テスト。未実行(この PC にコンパイラが無い。CI で初めて実行される)。

private func pollBody(_ endpoint: Endpoint?) -> [String: Any]? {
    guard let body = endpoint?.body else { return nil }
    return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

// MARK: - DTO

final class CommunityPollModelsTests: XCTestCase {
    private func decode(_ json: String) throws -> CommunityPoll {
        try CommunityPollFixtures.decoder().decode(CommunityPoll.self, from: CommunityPollFixtures.data(json))
    }

    func testOpenUnvotedPollDecodesWithoutResults() throws {
        let poll = try decode(CommunityPollFixtures.pollOpenUnvoted)

        XCTAssertEqual(poll.id, CommunityPollFixtures.pollA)
        XCTAssertEqual(poll.kind, "official")
        XCTAssertEqual(poll.status, .open)
        XCTAssertNil(poll.eventId)
        XCTAssertEqual(poll.options.map { $0.id }, [CommunityPollFixtures.optionUp, CommunityPollFixtures.optionDown])
        XCTAssertEqual(poll.options.map { $0.position }, [0, 1])
        XCTAssertFalse(poll.resultsVisible)
        XCTAssertNil(poll.myOptionId)
        XCTAssertNil(poll.results)
        XCTAssertFalse(poll.hasVoted)
        XCTAssertTrue(poll.canVote)
        // 日付は小数秒なし・Z 付き(2026-12-01T00:00:00Z)。
        XCTAssertEqual(poll.opensAt, Date(timeIntervalSince1970: 1_796_083_200))
        XCTAssertEqual(poll.closesAt.timeIntervalSince(poll.opensAt), 19 * 86_400 + 9 * 3_600)
    }

    func testVotedPollWithSmallSampleHasCountsAndNullPercentages() throws {
        let poll = try decode(CommunityPollFixtures.pollVotedSmallSample)

        XCTAssertEqual(poll.myOptionId, CommunityPollFixtures.optionUp)
        XCTAssertEqual(poll.eventId, "e0000000-0000-4000-8000-000000000001")
        XCTAssertTrue(poll.resultsVisible)
        XCTAssertTrue(poll.hasVoted)
        XCTAssertFalse(poll.canVote)
        let results = try XCTUnwrap(poll.results)
        XCTAssertEqual(results.totalVotes, 4)
        XCTAssertTrue(results.smallSample)
        XCTAssertEqual(results.options.map { $0.votes }, [3, 1])
        XCTAssertEqual(results.options.map { $0.optionId }, [CommunityPollFixtures.optionUp, CommunityPollFixtures.optionDown])
        XCTAssertNil(results.options[0].percentage)
        XCTAssertNil(results.options[1].percentage)
    }

    func testClosedPollShowsPercentagesAndCannotBeVotedOn() throws {
        let poll = try decode(CommunityPollFixtures.pollClosedWithPercentages)

        XCTAssertEqual(poll.status, .closed)
        XCTAssertTrue(poll.resultsVisible)
        XCTAssertNil(poll.myOptionId)
        XCTAssertFalse(poll.canVote)
        let results = try XCTUnwrap(poll.results)
        XCTAssertFalse(results.smallSample)
        XCTAssertEqual(results.totalVotes, 11)
        XCTAssertEqual(results.options.map { $0.percentage }, [72.7, 27.3])
    }

    func testUnknownStatusExtraFieldsAndEmptyOptionsAreTolerated() throws {
        let poll = try decode(CommunityPollFixtures.pollUnknownsAndExtras)

        XCTAssertEqual(poll.status, .unknown)
        XCTAssertEqual(poll.kind, "future_kind")
        XCTAssertTrue(poll.options.isEmpty)
        XCTAssertFalse(poll.canVote)
    }

    func testListResponseDecodesDataArray() throws {
        let data = CommunityPollFixtures.data(CommunityPollFixtures.pollListTwo)
        let response = try CommunityPollFixtures.decoder().decode(CommunityPollListResponse.self, from: data)

        XCTAssertEqual(response.data.map { $0.id }, [CommunityPollFixtures.pollA, CommunityPollFixtures.pollB])
    }

    func testEmptyListDecodes() throws {
        let data = CommunityPollFixtures.data(CommunityPollFixtures.pollListEmpty)
        let response = try CommunityPollFixtures.decoder().decode(CommunityPollListResponse.self, from: data)

        XCTAssertTrue(response.data.isEmpty)
    }

    func testMissingRequiredKeyFailsToDecode() {
        let json = "{ \"id\": \"x\" }"
        XCTAssertThrowsError(try decode(json))
    }

    func testVoteRequestEncodesOnlyOptionId() throws {
        let data = try JSONEncoder().encode(CommunityPollVoteRequest(optionId: CommunityPollFixtures.optionUp))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["option_id"] as? String, CommunityPollFixtures.optionUp)
        XCTAssertEqual(json.count, 1)
    }

    func testWithMyOptionChangesOnlyTheChoice() {
        let poll = CommunityPollFixtures.poll("p1")
        let voted = poll.withMyOption(CommunityPollFixtures.optionDown)

        XCTAssertEqual(voted.myOptionId, CommunityPollFixtures.optionDown)
        XCTAssertEqual(voted.id, poll.id)
        XCTAssertEqual(voted.options, poll.options)
        XCTAssertEqual(voted.status, .open)
        XCTAssertEqual(voted.withMyOption(nil), poll)
    }

    func testMarkedClosedOnlyChangesTheStatus() {
        let poll = CommunityPollFixtures.poll("p1")
        let closed = poll.markedClosed()

        XCTAssertEqual(closed.status, .closed)
        XCTAssertFalse(closed.canVote)
        XCTAssertEqual(closed.options, poll.options)
    }

    func testListStatusRawValuesAreTheApiValues() {
        XCTAssertEqual(CommunityPollListStatus.open.rawValue, "open")
        XCTAssertEqual(CommunityPollListStatus.closed.rawValue, "closed")
    }
}

// MARK: - 予想の型(受け取りだけ)

final class CommunityPredictionInfoTests: XCTestCase {
    private struct Holder: Decodable {
        let prediction: CommunityPredictionInfo?
    }

    private func decode(_ json: String) throws -> CommunityPredictionInfo {
        try CommunityPollFixtures.decoder().decode(CommunityPredictionInfo.self, from: CommunityPollFixtures.data(json))
    }

    func testDecodesTheBackendShape() throws {
        let info = try decode(CommunityPollFixtures.predictionUp30)

        XCTAssertEqual(info.direction, .up)
        XCTAssertEqual(info.window, .minutes30)
        XCTAssertEqual(info.window.minutes, 30)
        XCTAssertEqual(info.status, .unverified)
    }

    func testEveryWindowIsDecoded() throws {
        let cases: [(Int, CommunityPredictionInfoWindow)] = [(15, .minutes15), (30, .minutes30), (60, .minutes60)]
        for (minutes, window) in cases {
            let info = try decode("{ \"direction\": \"DOWN\", \"window_minutes\": \(minutes), \"status\": \"UNVERIFIED\" }")
            XCTAssertEqual(info.direction, .down)
            XCTAssertEqual(info.window, window)
            XCTAssertEqual(info.window.minutes, minutes)
        }
        XCTAssertEqual(CommunityPredictionInfoWindow.allCases.count, 4)
    }

    func testUnknownValuesFallBackInsteadOfFailing() throws {
        let info = try decode("{ \"direction\": \"SIDEWAYS\", \"window_minutes\": 5, \"status\": \"VERIFIED\", \"extra\": 1 }")

        XCTAssertEqual(info.direction, .unknown)
        XCTAssertEqual(info.window, .unknown)
        XCTAssertNil(info.window.minutes)
        XCTAssertEqual(info.status, .unknown)
    }

    func testMissingStatusIsNil() throws {
        let info = try decode("{ \"direction\": \"UP\", \"window_minutes\": 15 }")

        XCTAssertNil(info.status)
    }

    func testMissingDirectionFailsToDecode() {
        XCTAssertThrowsError(try decode("{ \"window_minutes\": 15 }"))
    }

    func testNullPredictionInsideAPostLikeObjectIsNil() throws {
        let decoder = CommunityPollFixtures.decoder()
        let none = try decoder.decode(Holder.self, from: CommunityPollFixtures.data("{ \"prediction\": null }"))
        XCTAssertNil(none.prediction)
        let absent = try decoder.decode(Holder.self, from: CommunityPollFixtures.data("{}"))
        XCTAssertNil(absent.prediction)
        let some = try decoder.decode(
            Holder.self, from: CommunityPollFixtures.data("{ \"prediction\": " + CommunityPollFixtures.predictionUp30 + " }")
        )
        XCTAssertEqual(some.prediction?.direction, .up)
    }
}

// MARK: - サービス

final class CommunityPollServiceTests: XCTestCase {
    func testFetchPollsSendsTheStatusQueryAndUnwrapsData() async throws {
        let apiClient = MockAPIClient()
        let polls = [CommunityPollFixtures.poll("p1"), CommunityPollFixtures.poll("p2")]
        apiClient.result = .success(CommunityPollListResponse(data: polls))

        let result = try await CommunityPollService(apiClient: apiClient).fetchPolls()

        XCTAssertEqual(result, polls)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/polls")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "status" })?.value, "open")
    }

    func testFetchPollsClosedSendsClosed() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollListResponse(data: []))

        _ = try await CommunityPollService(apiClient: apiClient).fetchPolls(status: .closed)

        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "status" })?.value, "closed")
    }

    func testFetchPollGetsTheDetailPath() async throws {
        let apiClient = MockAPIClient()
        let poll = CommunityPollFixtures.poll("p1")
        apiClient.result = .success(poll)

        let result = try await CommunityPollService(apiClient: apiClient).fetchPoll(id: "p1")

        XCTAssertEqual(result, poll)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/polls/p1")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
    }

    func testVotePostsTheOptionIdToTheVotePath() async throws {
        let apiClient = MockAPIClient()
        let voted = CommunityPollFixtures.poll("p1", myOptionId: CommunityPollFixtures.optionUp)
        apiClient.result = .success(voted)

        let result = try await CommunityPollService(apiClient: apiClient)
            .vote(pollId: "p1", optionId: CommunityPollFixtures.optionUp)

        XCTAssertEqual(result, voted)
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/polls/p1/vote")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .post)
        XCTAssertEqual(pollBody(apiClient.lastEndpoint)?["option_id"] as? String, CommunityPollFixtures.optionUp)
    }

    func testServiceRethrowsTheWrappedError() async {
        let apiClient = MockAPIClient()
        let error = CommunityPollFixtures.wrapped(.conflict, 409, reason: "ALREADY_VOTED")
        apiClient.result = .failure(error)

        do {
            _ = try await CommunityPollService(apiClient: apiClient).vote(pollId: "p1", optionId: "o")
            XCTFail("expected a throw")
        } catch let thrown as APIErrorWithReason {
            XCTAssertEqual(thrown, error)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}

// MARK: - 失敗の分類(真理値表。ラッパーあり・なし)

final class CommunityPollFailureTests: XCTestCase {
    struct Row {
        let code: APIErrorCode
        let status: Int
        let reason: String
        let expected: CommunityPollFailure
    }

    /// backend の投票・取得の失敗(routes/communityPolls.ts と repositories/communityPollsRepository.ts)に対応。
    static let rows: [Row] = [
        Row(code: .conflict, status: 409, reason: "ALREADY_VOTED", expected: .alreadyVoted),
        Row(code: .conflict, status: 409, reason: "POLL_CLOSED", expected: .pollClosed),
        Row(code: .conflict, status: 409, reason: "SOMETHING_NEW", expected: .general(.conflict)),
        Row(code: .forbidden, status: 403, reason: "ACCOUNT_RESTRICTED", expected: .general(.accountRestricted)),
        Row(code: .validationError, status: 422, reason: "SOMETHING_NEW", expected: .general(.invalid)),
        Row(code: .rateLimited, status: 429, reason: "MINUTE_LIMIT", expected: .general(.rateLimited))
    ]

    private func wrapper(_ row: Row) -> APIErrorWithReason {
        CommunityPollFixtures.wrapped(row.code, row.status, reason: row.reason)
    }

    func testWrappedErrorsFollowTheTruthTable() {
        for row in Self.rows {
            let failure = CommunityPollFailure.from(wrapper(row))
            XCTAssertEqual(failure, row.expected, "\(row.status) \(row.reason)")
            XCTAssertNotEqual(failure, .general(.network), "\(row.status) \(row.reason) must not be misclassified as network")
        }
    }

    func testWrapperAndExplicitReasonAreEquivalent() {
        for row in Self.rows {
            let wrapped = wrapper(row)
            XCTAssertEqual(
                CommunityPollFailure.from(wrapped),
                CommunityPollFailure.from(wrapped.underlying, reason: wrapped.reason),
                "\(row.status) \(row.reason)"
            )
        }
    }

    func testReasonlessErrorsFollowTheStatusAndCode() {
        func server(_ code: APIErrorCode, _ status: Int) -> APIError {
            APIError.server(code: code, message: "m", httpStatus: status)
        }
        // reason の無い 409 は重複とも締切とも決められない(一般の衝突)。
        XCTAssertEqual(CommunityPollFailure.from(server(.conflict, 409)), .general(.conflict))
        XCTAssertEqual(CommunityPollFailure.from(server(.unauthorized, 401)), .general(.loginRequired))
        XCTAssertEqual(CommunityPollFailure.from(server(.notFound, 404)), .general(.notFound))
        XCTAssertEqual(CommunityPollFailure.from(server(.internalError, 500)), .general(.server))
        XCTAssertEqual(CommunityPollFailure.from(APIError.transport("offline")), .general(.network))
        XCTAssertEqual(CommunityPollFailure.from(APIError.notConfigured), .general(.notConfigured))
        XCTAssertEqual(CommunityPollFailure.from(APIError.unexpectedStatus(409)), .general(.conflict))
    }

    func testReasonOnANonConflictDoesNotBecomeAVoteFailure() {
        let forbidden = APIError.server(code: .forbidden, message: "m", httpStatus: 403)
        XCTAssertEqual(CommunityPollFailure.from(forbidden, reason: "ALREADY_VOTED"), .general(.forbidden))
    }

    func testNonApiErrorIsANetworkFailure() {
        struct Other: Error {}
        XCTAssertEqual(CommunityPollFailure.from(Other()), .general(.network))
    }
}

// MARK: - 文言テーブル(【仮】)

final class CommunityPollTextTests: XCTestCase {
    private let forbiddenWords = ["準備中", "近日公開", "近日", "順次", "coming soon"]

    func testNoTextAnnouncesSomethingComingSoon() {
        for draft in CommunityPollText.all {
            XCTAssertFalse(draft.text.isEmpty)
            for word in forbiddenWords {
                XCTAssertFalse(draft.text.contains(word), "\(draft.text) contains \(word)")
            }
        }
    }

    func testEveryFailureHasAMessage() {
        let failures: [CommunityPollFailure] = [
            .alreadyVoted, .pollClosed, .general(.network), .general(.accountRestricted), .general(.notFound),
            .general(.loginRequired), .general(.rateLimited), .general(.server)
        ]
        for failure in failures {
            XCTAssertFalse(CommunityPollText.message(for: failure).text.isEmpty)
        }
        XCTAssertEqual(CommunityPollText.message(for: .alreadyVoted), CommunityPollText.alreadyVoted)
        XCTAssertEqual(CommunityPollText.message(for: .pollClosed), CommunityPollText.pollClosed)
        XCTAssertEqual(
            CommunityPollText.message(for: .general(.accountRestricted)),
            CommunityModerationText.message(for: .accountRestricted)
        )
    }

    func testPercentageAndVoteCountFormatting() {
        XCTAssertEqual(CommunityPollText.percentage(72.7), "72.7%")
        XCTAssertEqual(CommunityPollText.percentage(50), "50.0%")
        XCTAssertNil(CommunityPollText.percentage(nil))
        XCTAssertEqual(CommunityPollText.voteCount(3), "3票")
    }
}

// MARK: - ViewModel(一覧と投票)

@MainActor
final class CommunityPollViewModelTests: XCTestCase {
    private let up = CommunityPollFixtures.optionUp
    private let down = CommunityPollFixtures.optionDown

    private func makeViewModel(_ apiClient: APIClient) -> CommunityPollViewModel {
        CommunityPollViewModel(service: CommunityPollService(apiClient: apiClient))
    }

    /// 一覧を読み込んだ状態の ViewModel(最初の 1 回の送信 = 一覧の取得は `polls` を返し、以降は `apiClient` へ渡す)。
    private func loadedViewModel(_ polls: [CommunityPoll], then apiClient: APIClient) async -> CommunityPollViewModel {
        let loader = MockAPIClient()
        loader.result = .success(CommunityPollListResponse(data: polls))
        let viewModel = makeViewModel(CommunityPollSwitchingAPIClient(first: loader, then: apiClient))
        await viewModel.load()
        return viewModel
    }

    func testInitialStateIsLoadingAndOpen() {
        let viewModel = makeViewModel(MockAPIClient())

        XCTAssertEqual(viewModel.state, .loading)
        XCTAssertEqual(viewModel.listStatus, .open)
    }

    func testLoadShowsThePolls() async {
        let polls = [CommunityPollFixtures.poll("p1"), CommunityPollFixtures.poll("p2")]
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollListResponse(data: polls))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .loaded(polls))
    }

    func testLoadWithNoPollsIsEmpty() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollListResponse(data: []))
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

        apiClient.result = .success(CommunityPollListResponse(data: []))
        await viewModel.load()
        XCTAssertEqual(viewModel.state, .empty)
    }

    func testLoadWithStatusSwitchesTheFilterAndKeepsItForTheNextLoad() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollListResponse(data: []))
        let viewModel = makeViewModel(apiClient)

        await viewModel.load(status: .closed)
        XCTAssertEqual(viewModel.listStatus, .closed)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "status" })?.value, "closed")

        await viewModel.load()
        XCTAssertEqual(viewModel.listStatus, .closed)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "status" })?.value, "closed")
    }

    func testVoteSuccessReplacesThePollWithTheServerResponse() async {
        let before = CommunityPollFixtures.poll("p1")
        let results = CommunityPollResults(
            totalVotes: 4, smallSample: true,
            options: [
                CommunityPollResultOption(optionId: up, votes: 3, percentage: nil),
                CommunityPollResultOption(optionId: down, votes: 1, percentage: nil)
            ]
        )
        let after = CommunityPollFixtures.poll("p1", myOptionId: up, results: results)
        let voteClient = MockAPIClient()
        voteClient.result = .success(after)
        let viewModel = await loadedViewModel([before, CommunityPollFixtures.poll("p2")], then: voteClient)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([after, CommunityPollFixtures.poll("p2")]))
        XCTAssertTrue(viewModel.votingPollIds.isEmpty)
        XCTAssertNil(viewModel.voteFailures["p1"])
        XCTAssertEqual(voteClient.lastEndpoint?.path, "community/polls/p1/vote")
    }

    func testVoteShowsTheChoiceBeforeTheServerAnswers() async {
        let before = CommunityPollFixtures.poll("p1")
        let after = CommunityPollFixtures.poll("p1", myOptionId: up)
        let observing = CommunityPollObservingAPIClient(result: after)
        let viewModel = await loadedViewModel([before], then: observing)
        let observation = CommunityPollObservation()
        observing.onSend = {
            observation.state = viewModel.state
            observation.voting = viewModel.votingPollIds
        }

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(observation.state, .loaded([before.withMyOption(up)]))
        XCTAssertEqual(observation.voting, ["p1"])
        XCTAssertEqual(viewModel.state, .loaded([after]))
        XCTAssertTrue(viewModel.votingPollIds.isEmpty)
    }

    func testVoteFailureRollsBackAndReportsTheFailure() async {
        let before = CommunityPollFixtures.poll("p1")
        let voteClient = MockAPIClient()
        voteClient.result = .failure(CommunityPollFixtures.wrapped(.forbidden, 403, reason: "ACCOUNT_RESTRICTED"))
        let viewModel = await loadedViewModel([before], then: voteClient)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([before]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .general(.accountRestricted))
        XCTAssertTrue(viewModel.votingPollIds.isEmpty)
    }

    func testNetworkFailureRollsBackAndTheVoteCanBeRetried() async {
        let before = CommunityPollFixtures.poll("p1")
        let after = CommunityPollFixtures.poll("p1", myOptionId: down)
        let sequence = SequentialMockAPIClient([APIError.transport("offline"), after])
        let viewModel = await loadedViewModel([before], then: sequence)

        await viewModel.vote(pollId: "p1", optionId: down)
        XCTAssertEqual(viewModel.state, .loaded([before]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .general(.network))

        await viewModel.vote(pollId: "p1", optionId: down)
        XCTAssertEqual(viewModel.state, .loaded([after]))
        XCTAssertNil(viewModel.voteFailures["p1"])
    }

    func testAlreadyVotedSyncsWithTheServersPoll() async {
        let before = CommunityPollFixtures.poll("p1")
        let fresh = CommunityPollFixtures.poll("p1", myOptionId: down)
        let sequence = SequentialMockAPIClient([CommunityPollFixtures.wrapped(.conflict, 409, reason: "ALREADY_VOTED"), fresh])
        let viewModel = await loadedViewModel([before], then: sequence)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([fresh]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .alreadyVoted)
        XCTAssertEqual(sequence.endpoints.map { $0.path }, ["community/polls/p1/vote", "community/polls/p1"])
    }

    func testAlreadyVotedWithoutAResyncRestoresTheOriginalPoll() async {
        let before = CommunityPollFixtures.poll("p1")
        let sequence = SequentialMockAPIClient([
            CommunityPollFixtures.wrapped(.conflict, 409, reason: "ALREADY_VOTED"), APIError.transport("offline")
        ])
        let viewModel = await loadedViewModel([before], then: sequence)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([before]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .alreadyVoted)
    }

    func testPollClosedDuringTheVoteSyncsWithTheServersPoll() async {
        let before = CommunityPollFixtures.poll("p1")
        let results = CommunityPollResults(totalVotes: 2, smallSample: true, options: [])
        let fresh = CommunityPollFixtures.poll("p1", status: .closed, results: results)
        let sequence = SequentialMockAPIClient([CommunityPollFixtures.wrapped(.conflict, 409, reason: "POLL_CLOSED"), fresh])
        let viewModel = await loadedViewModel([before], then: sequence)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([fresh]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .pollClosed)
    }

    func testPollClosedWithoutAResyncMarksThePollClosed() async {
        let before = CommunityPollFixtures.poll("p1")
        let sequence = SequentialMockAPIClient([
            CommunityPollFixtures.wrapped(.conflict, 409, reason: "POLL_CLOSED"), APIError.transport("offline")
        ])
        let viewModel = await loadedViewModel([before], then: sequence)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([before.markedClosed()]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .pollClosed)
    }

    func testVoteOnAClosedPollIsRefusedWithoutARequest() async {
        let closed = CommunityPollFixtures.poll("p1", status: .closed)
        let voteClient = MockAPIClient()
        let viewModel = await loadedViewModel([closed], then: voteClient)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loaded([closed]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .pollClosed)
        XCTAssertTrue(voteClient.requestedPaths.isEmpty)
    }

    func testVoteOnAnAlreadyVotedPollIsRefusedWithoutARequest() async {
        let voted = CommunityPollFixtures.poll("p1", myOptionId: up)
        let voteClient = MockAPIClient()
        let viewModel = await loadedViewModel([voted], then: voteClient)

        await viewModel.vote(pollId: "p1", optionId: down)

        XCTAssertEqual(viewModel.state, .loaded([voted]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .alreadyVoted)
        XCTAssertTrue(voteClient.requestedPaths.isEmpty)
    }

    func testVoteForAnOptionOfAnotherPollIsInvalidWithoutARequest() async {
        let poll = CommunityPollFixtures.poll("p1")
        let voteClient = MockAPIClient()
        let viewModel = await loadedViewModel([poll], then: voteClient)

        await viewModel.vote(pollId: "p1", optionId: "not-an-option")

        XCTAssertEqual(viewModel.state, .loaded([poll]))
        XCTAssertEqual(viewModel.voteFailures["p1"], .general(.invalid))
        XCTAssertTrue(voteClient.requestedPaths.isEmpty)
    }

    func testVoteForAnUnknownPollDoesNothing() async {
        let voteClient = MockAPIClient()
        let viewModel = await loadedViewModel([CommunityPollFixtures.poll("p1")], then: voteClient)

        await viewModel.vote(pollId: "missing", optionId: up)

        XCTAssertTrue(viewModel.voteFailures.isEmpty)
        XCTAssertTrue(voteClient.requestedPaths.isEmpty)
    }

    func testVoteBeforeTheListIsLoadedDoesNothing() async {
        let voteClient = MockAPIClient()
        let viewModel = makeViewModel(voteClient)

        await viewModel.vote(pollId: "p1", optionId: up)

        XCTAssertEqual(viewModel.state, .loading)
        XCTAssertTrue(voteClient.requestedPaths.isEmpty)
    }

    func testClearVoteFailureAndReloadClearTheFailures() async {
        let poll = CommunityPollFixtures.poll("p1", status: .closed)
        let voteClient = MockAPIClient()
        voteClient.result = .success(CommunityPollListResponse(data: [poll]))
        let viewModel = await loadedViewModel([poll], then: voteClient)
        await viewModel.vote(pollId: "p1", optionId: up)
        XCTAssertNotNil(viewModel.voteFailures["p1"])

        viewModel.clearVoteFailure(pollId: "p1")
        XCTAssertNil(viewModel.voteFailures["p1"])

        await viewModel.vote(pollId: "p1", optionId: up)
        XCTAssertNotNil(viewModel.voteFailures["p1"])
        await viewModel.load()
        XCTAssertTrue(viewModel.voteFailures.isEmpty)
    }
}

/// 送信の直前の ViewModel の状態を記録する入れ物(クロージャから var を直接書き換えないための参照型)。
final class CommunityPollObservation {
    var state: CommunityPollListState?
    var voting: Set<String>?
}

/// 最初の `send` は `first`、2 回目以降は `then` へ渡す API クライアント(一覧を読んでから投票、の流れを 1 つのサービスで通す)。
final class CommunityPollSwitchingAPIClient: APIClient {
    private let first: APIClient
    private let then: APIClient
    private var used = false
    private let lock = NSLock()

    init(first: APIClient, then: APIClient) {
        self.first = first
        self.then = then
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        lock.lock()
        let isFirst = !used
        used = true
        lock.unlock()
        if isFirst {
            return try await first.send(endpoint)
        }
        return try await then.send(endpoint)
    }
}

// MARK: - 実クライアント(スタブ)経由

/// URLProtocol で応答を返し、`URLSessionAPIClient` → サービス → ViewModel / DTO まで通す。他のテストの URLProtocol とは別の名前。
private final class PollStubURLProtocol: URLProtocol {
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
final class CommunityPollThroughRealClientTests: XCTestCase {
    private func makeClient() -> URLSessionAPIClient {
        let store = DiagnosticsStore(defaults: UserDefaults(suiteName: "CommunityPollThroughRealClientTests-\(UUID().uuidString)")!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PollStubURLProtocol.self]
        return URLSessionAPIClient(
            session: URLSession(configuration: configuration),
            baseURLProvider: { URL(string: "https://api.example.invalid/api/v1") },
            authTokenProvider: { "test-token" },
            diagnosticsStore: { store }
        )
    }

    func testListAndVoteThroughTheRealClientDecodeTheBackendShape() async {
        let listBody = Data(CommunityPollFixtures.pollListTwo.utf8)
        let voteBody = Data(CommunityPollFixtures.pollVotedSmallSample.utf8)
        PollStubURLProtocol.handler = { request in
            if request.httpMethod == "POST" { return (201, voteBody) }
            return (200, listBody)
        }
        let viewModel = CommunityPollViewModel(service: CommunityPollService(apiClient: makeClient()))

        await viewModel.load()
        guard case .loaded(let polls) = viewModel.state else {
            XCTFail("expected loaded, got \(viewModel.state)")
            return
        }
        XCTAssertEqual(polls.map { $0.id }, [CommunityPollFixtures.pollA, CommunityPollFixtures.pollB])

        await viewModel.vote(pollId: CommunityPollFixtures.pollA, optionId: CommunityPollFixtures.optionUp)

        guard case .loaded(let after) = viewModel.state else {
            XCTFail("expected loaded, got \(viewModel.state)")
            return
        }
        XCTAssertEqual(after.first?.myOptionId, CommunityPollFixtures.optionUp)
        XCTAssertEqual(after.first?.results?.totalVotes, 4)
        XCTAssertNil(viewModel.voteFailures[CommunityPollFixtures.pollA])
    }

    func testAlreadyVotedThroughTheRealClientBecomesAlreadyVoted() async {
        let conflict = Data(#"{"error":{"code":"CONFLICT","message":"You have already voted in this poll.","reason":"ALREADY_VOTED"}}"#.utf8)
        let listBody = Data(CommunityPollFixtures.pollListTwo.utf8)
        let fresh = Data(CommunityPollFixtures.pollVotedSmallSample.utf8)
        PollStubURLProtocol.handler = { request in
            if request.httpMethod == "POST" { return (409, conflict) }
            if request.url?.path.hasSuffix("/community/polls") == true { return (200, listBody) }
            return (200, fresh)
        }
        let viewModel = CommunityPollViewModel(service: CommunityPollService(apiClient: makeClient()))
        await viewModel.load()

        await viewModel.vote(pollId: CommunityPollFixtures.pollA, optionId: CommunityPollFixtures.optionDown)

        XCTAssertEqual(viewModel.voteFailures[CommunityPollFixtures.pollA], .alreadyVoted)
        guard case .loaded(let polls) = viewModel.state else {
            XCTFail("expected loaded, got \(viewModel.state)")
            return
        }
        // 取り直した詳細(自分の投票は up)で置き換わっている。
        XCTAssertEqual(polls.first?.myOptionId, CommunityPollFixtures.optionUp)
    }
}
