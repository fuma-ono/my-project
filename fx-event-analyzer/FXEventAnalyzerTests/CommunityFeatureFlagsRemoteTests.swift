import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』機能フラグ(GET /community/me/access の features)の decode と安全側の fallback の単体テスト。
// 未実行(この PC にコンパイラが無い。CI で初めて実行される)。

@MainActor
final class CommunityFeatureFlagsRemoteTests: XCTestCase {
    private func decode(_ json: String) throws -> CommunityAccessResponse {
        try CommunityPollFixtures.decoder().decode(CommunityAccessResponse.self, from: CommunityPollFixtures.data(json))
    }

    private func freshCache() -> CommunityFeatureFlagsCache {
        let suite = "flags-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return CommunityFeatureFlagsCache(defaults: defaults)
    }

    private func viewModel(_ apiClient: MockAPIClient, cache: CommunityFeatureFlagsCache) -> CommunityAccessViewModel {
        CommunityAccessViewModel(service: CommunityAccessService(apiClient: apiClient), flagsCache: cache)
    }

    private func body(features: String) -> String {
        """
        { "mode": "open", "can_post": true, "can_comment": true, "reason": null, "write_mode": "open", "features": \(features) }
        """
    }

    // MARK: decode

    func testDecodesAllThreeFlags() throws {
        let access = try decode(body(features: #"{ "predictions_enabled": true, "polls_enabled": false, "withdrawal_entry_enabled": true }"#))
        XCTAssertEqual(access.features, CommunityFeaturesPayload(predictionsEnabled: true, pollsEnabled: false, withdrawalEntryEnabled: true))
    }

    func testOldBackendWithoutFeaturesStillDecodes() throws {
        let access = try decode(CommunityPollFixtures.accessOpenAllowed)
        XCTAssertNil(access.features)
        XCTAssertTrue(access.canPost)
    }

    func testWrongTypeOrMissingFlagBecomesNilWithoutFailingDecode() throws {
        let access = try decode(body(features: #"{ "predictions_enabled": "yes", "polls_enabled": false }"#))
        XCTAssertEqual(access.features, CommunityFeaturesPayload(predictionsEnabled: nil, pollsEnabled: false, withdrawalEntryEnabled: nil))
    }

    // MARK: resolve

    func testResolveFromPayload() {
        let flags = CommunityFeatureFlags.resolve(
            payload: CommunityFeaturesPayload(predictionsEnabled: true, pollsEnabled: false, withdrawalEntryEnabled: true),
            cachedPolls: true
        )
        XCTAssertEqual(flags, CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: false, showsWithdrawalEntry: true))
    }

    func testResolveWithoutPayloadIsSafeDefault() {
        XCTAssertEqual(CommunityFeatureFlags.resolve(payload: nil, cachedPolls: nil), CommunityFeatureFlags.default)
        XCTAssertFalse(CommunityFeatureFlags.resolve(payload: nil, cachedPolls: nil).predictionsEnabled)
        XCTAssertFalse(CommunityFeatureFlags.resolve(payload: nil, cachedPolls: nil).showsWithdrawalEntry)
    }

    func testResolveWithoutPayloadUsesCachedPollsOnly() {
        let flags = CommunityFeatureFlags.resolve(payload: nil, cachedPolls: false)
        XCTAssertFalse(flags.pollsEnabled)
        XCTAssertFalse(flags.predictionsEnabled)
        XCTAssertFalse(flags.showsWithdrawalEntry)
    }

    // MARK: view model fallback

    func testLoadingStateIsSafeDefault() {
        let vm = viewModel(MockAPIClient(), cache: freshCache())
        XCTAssertEqual(vm.featureFlags, CommunityFeatureFlags.default)
    }

    func testLoadedFlagsAreUsedAndPollsValueIsCached() async {
        let cache = freshCache()
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil, features: CommunityFeaturesPayload(predictionsEnabled: true, pollsEnabled: false, withdrawalEntryEnabled: false)))
        let vm = viewModel(apiClient, cache: cache)
        await vm.load()

        XCTAssertEqual(vm.featureFlags, CommunityFeatureFlags(predictionsEnabled: true, pollsEnabled: false, showsWithdrawalEntry: false))
        XCTAssertEqual(cache.cachedPolls, false)
    }

    func testFailureAfterSuccessTurnsPredictionsOffAndKeepsCachedPolls() async {
        let cache = freshCache()
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil, features: CommunityFeaturesPayload(predictionsEnabled: true, pollsEnabled: false, withdrawalEntryEnabled: true)))
        let vm = viewModel(apiClient, cache: cache)
        await vm.load()

        apiClient.result = .failure(APIError.notConfigured)
        await vm.load()

        XCTAssertEqual(vm.featureFlags, CommunityFeatureFlags(predictionsEnabled: false, pollsEnabled: false, showsWithdrawalEntry: false))
    }

    func testFailureWithoutCacheIsDefault() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.notConfigured)
        let vm = viewModel(apiClient, cache: freshCache())
        await vm.load()

        XCTAssertEqual(vm.featureFlags, CommunityFeatureFlags.default)
    }

    func testOldBackendResponseWithoutFeaturesIsSafeDefault() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil))
        let vm = viewModel(apiClient, cache: freshCache())
        await vm.load()

        XCTAssertEqual(vm.featureFlags, CommunityFeatureFlags.default)
    }
}
