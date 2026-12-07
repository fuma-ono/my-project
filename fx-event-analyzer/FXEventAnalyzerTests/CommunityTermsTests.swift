import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』穴 3(規約への同意 POST /community/terms/accept)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。
// me の JSON は backend の toMeResponse(CommunityMeProfileTests と同じ形)。

private enum CommunityTermsFixtures {
    static func me(termsVersion: Int?, latest: Int?, name: String = "ユーザー4821") -> CommunityMeProfileResponse {
        CommunityMeProfileResponse(
            id: "11111111-1111-4111-8111-111111111111", handle: nil, displayName: name, status: "active",
            termsVersion: termsVersion, termsAcceptedAt: nil, latestTermsVersion: latest
        )
    }

    static func wrapped(_ code: APIErrorCode, status: Int, reason: String) -> APIErrorWithReason {
        APIErrorWithReason(
            underlying: .server(code: code, message: "m", httpStatus: status), reason: reason, writeMode: nil
        )
    }
}

final class CommunityTermsStatusTests: XCTestCase {
    func testNoAuthorRowIsNotAcceptedWithUnknownVersion() {
        XCTAssertEqual(CommunityTermsStatus.evaluate(nil), .notAccepted(latestVersion: nil))
        XCTAssertNil(CommunityTermsStatus.evaluate(nil).versionToAccept)
    }

    func testNeverAcceptedKeepsTheLatestVersion() {
        let status = CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: nil, latest: 2))

        XCTAssertEqual(status, .notAccepted(latestVersion: 2))
        XCTAssertEqual(status.versionToAccept, 2)
        XCTAssertTrue(status.requiresConsent)
    }

    func testNeverAcceptedWithNoPublishedTermsHasNoVersionToSend() {
        let status = CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: nil, latest: nil))

        XCTAssertEqual(status, .notAccepted(latestVersion: nil))
        XCTAssertNil(status.versionToAccept)
    }

    func testOlderAcceptedVersionNeedsReconsent() {
        let status = CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: 1, latest: 2))

        XCTAssertEqual(status, .reconsentRequired(acceptedVersion: 1, latestVersion: 2))
        XCTAssertEqual(status.versionToAccept, 2)
        XCTAssertTrue(status.requiresConsent)
    }

    func testAcceptedLatestOrNewerIsUpToDate() {
        XCTAssertEqual(CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: 2, latest: 2)), .upToDate)
        XCTAssertEqual(CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: 3, latest: 2)), .upToDate)
        XCTAssertEqual(CommunityTermsStatus.evaluate(CommunityTermsFixtures.me(termsVersion: 1, latest: nil)), .upToDate)
        XCTAssertFalse(CommunityTermsStatus.upToDate.requiresConsent)
        XCTAssertNil(CommunityTermsStatus.upToDate.versionToAccept)
    }
}

final class CommunityTermsServiceTests: XCTestCase {
    func testAcceptPostsTheVersionOnly() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityTermsFixtures.me(termsVersion: 2, latest: 2))

        let me = try await CommunityTermsService(apiClient: apiClient).accept(version: 2)

        XCTAssertEqual(me.termsVersion, 2)
        let endpoint = try XCTUnwrap(apiClient.lastEndpoint)
        XCTAssertEqual(endpoint.path, "community/terms/accept")
        XCTAssertEqual(endpoint.method, .post)
        XCTAssertTrue(endpoint.queryItems.isEmpty)
        let body = try XCTUnwrap(endpoint.body)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object.keys.sorted(), ["version"])
        XCTAssertEqual(object["version"] as? Int, 2)
    }

    func testAcceptPropagatesTheError() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.notConfigured)

        do {
            _ = try await CommunityTermsService(apiClient: apiClient).accept(version: 1)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, .notConfigured)
        }
    }
}

final class CommunityTermsFailureTests: XCTestCase {
    func testClassification() {
        XCTAssertEqual(CommunityTermsFailure.from(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.server(code: .unauthorized, message: "m", httpStatus: 401)), .loginRequired)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.server(code: .forbidden, message: "m", httpStatus: 403)), .forbidden)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.server(code: .validationError, message: "m", httpStatus: 422)), .invalid)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.server(code: .rateLimited, message: "m", httpStatus: 429)), .rateLimited)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.server(code: .internalError, message: "m", httpStatus: 500)), .server)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.decoding("x")), .server)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.transport("offline")), .network)
        XCTAssertEqual(CommunityTermsFailure.from(URLError(.timedOut)), .network)
        XCTAssertEqual(CommunityTermsFailure.from(APIError.unexpectedStatus(418)), .server)
    }

    func testVersionMismatchReasonIsUnwrapped() {
        let error = CommunityTermsFixtures.wrapped(.validationError, status: 422, reason: "TERMS_VERSION_MISMATCH")

        XCTAssertEqual(CommunityTermsFailure.from(error), .versionMismatch)
    }

    func testUnknownReasonFallsBackToTheCode() {
        let error = CommunityTermsFixtures.wrapped(.validationError, status: 422, reason: "SOMETHING_ELSE")

        XCTAssertEqual(CommunityTermsFailure.from(error), .invalid)
    }
}

@MainActor
final class CommunityTermsViewModelTests: XCTestCase {
    private func makeViewModel(_ apiClient: APIClient) -> CommunityTermsViewModel {
        CommunityTermsViewModel(
            service: CommunityTermsService(apiClient: apiClient),
            meService: CommunityMeProfileService(apiClient: apiClient)
        )
    }

    func testInitialStateIsIdle() {
        XCTAssertEqual(makeViewModel(SequentialMockAPIClient([])).state, .idle)
    }

    func testCheckUpToDate() async {
        let apiClient = SequentialMockAPIClient([CommunityTermsFixtures.me(termsVersion: 2, latest: 2)])
        let viewModel = makeViewModel(apiClient)

        await viewModel.check()

        XCTAssertEqual(viewModel.state, .upToDate)
        XCTAssertEqual(apiClient.endpoints.first?.path, "community/me")
    }

    func testCheckRequiresConsentForANewUser() async {
        let viewModel = makeViewModel(SequentialMockAPIClient([CommunityTermsFixtures.me(termsVersion: nil, latest: 2)]))

        await viewModel.check()

        XCTAssertEqual(viewModel.state, .consentRequired(.notAccepted(latestVersion: 2)))
    }

    func testCheckRequiresReconsentWhenTheTermsAreNewer() async {
        let viewModel = makeViewModel(SequentialMockAPIClient([CommunityTermsFixtures.me(termsVersion: 1, latest: 2)]))

        await viewModel.check()

        XCTAssertEqual(viewModel.state, .consentRequired(.reconsentRequired(acceptedVersion: 1, latestVersion: 2)))
    }

    func testCheckTreatsNoAuthorRowAsNotAcceptedWithUnknownVersion() async {
        let viewModel = makeViewModel(SequentialMockAPIClient([APIError.server(code: .notFound, message: "m", httpStatus: 404)]))

        await viewModel.check()

        XCTAssertEqual(viewModel.state, .consentRequired(.notAccepted(latestVersion: nil)))
    }

    func testCheckFailureCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            APIError.transport("offline"),
            CommunityTermsFixtures.me(termsVersion: 2, latest: 2),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.check()
        XCTAssertEqual(viewModel.state, .checkFailed(.network))

        await viewModel.check()
        XCTAssertEqual(viewModel.state, .upToDate)
    }

    func testAcceptSendsTheLatestVersionAndSucceeds() async {
        let accepted = CommunityTermsFixtures.me(termsVersion: 2, latest: 2)
        let apiClient = SequentialMockAPIClient([CommunityTermsFixtures.me(termsVersion: 1, latest: 2), accepted])
        let viewModel = makeViewModel(apiClient)
        await viewModel.check()

        let ok = await viewModel.accept()

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.state, .accepted(accepted))
        XCTAssertEqual(apiClient.endpoints.map { $0.path }, ["community/me", "community/terms/accept"])
        XCTAssertEqual(apiClient.endpoints.last?.method, .post)
    }

    func testAcceptWithUnknownVersionDoesNotCallTheApi() async {
        let apiClient = SequentialMockAPIClient([APIError.server(code: .notFound, message: "m", httpStatus: 404)])
        let viewModel = makeViewModel(apiClient)
        await viewModel.check()

        let ok = await viewModel.accept()

        XCTAssertFalse(ok)
        XCTAssertEqual(viewModel.state, .acceptFailed(.versionUnknown))
        XCTAssertEqual(apiClient.endpoints.count, 1)
    }

    func testAcceptFailureCanBeRetried() async {
        let accepted = CommunityTermsFixtures.me(termsVersion: 2, latest: 2)
        let apiClient = SequentialMockAPIClient([
            CommunityTermsFixtures.me(termsVersion: nil, latest: 2),
            APIError.server(code: .internalError, message: "m", httpStatus: 500),
            accepted,
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.check()

        let first = await viewModel.accept()
        XCTAssertFalse(first)
        XCTAssertEqual(viewModel.state, .acceptFailed(.server))

        let second = await viewModel.accept()
        XCTAssertTrue(second)
        XCTAssertEqual(viewModel.state, .accepted(accepted))
    }

    func testVersionMismatchIsReportedAndACheckRefreshesTheVersion() async {
        let apiClient = SequentialMockAPIClient([
            CommunityTermsFixtures.me(termsVersion: nil, latest: 2),
            CommunityTermsFixtures.wrapped(.validationError, status: 422, reason: "TERMS_VERSION_MISMATCH"),
            CommunityTermsFixtures.me(termsVersion: nil, latest: 3),
        ])
        let viewModel = makeViewModel(apiClient)
        await viewModel.check()

        _ = await viewModel.accept()
        XCTAssertEqual(viewModel.state, .acceptFailed(.versionMismatch))

        await viewModel.check()
        XCTAssertEqual(viewModel.state, .consentRequired(.notAccepted(latestVersion: 3)))
    }

    func testAcceptDoesNothingBeforeCheckOrWhenUpToDate() async {
        let apiClient = SequentialMockAPIClient([CommunityTermsFixtures.me(termsVersion: 2, latest: 2)])
        let viewModel = makeViewModel(apiClient)

        let beforeCheck = await viewModel.accept()
        XCTAssertFalse(beforeCheck)
        XCTAssertEqual(viewModel.state, .idle)

        await viewModel.check()
        let upToDate = await viewModel.accept()
        XCTAssertFalse(upToDate)
        XCTAssertEqual(viewModel.state, .upToDate)
        XCTAssertEqual(apiClient.endpoints.count, 1)
    }
}
