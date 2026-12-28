import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』ランキング・分析履歴・アプリの分析との比較(api-design.md 44 章)の単体テスト。
// 未実行(コンパイラ無し。CI で初めて実行される)。

final class CommunityRankingModelsTests: XCTestCase {
    func testPopularityDecodesMetricsAndFollowerPreparing() {
        let response = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity)

        XCTAssertEqual(response.status, .ready)
        XCTAssertEqual(response.followerData, "PREPARING")
        XCTAssertEqual(response.items.count, 3)
        XCTAssertEqual(response.items[0].rank, 1)
        XCTAssertEqual(response.items[0].author.displayName, "FXトレーダーK")
        XCTAssertEqual(response.items[0].metrics.score, 342)
        XCTAssertEqual(response.items[0].metrics.followerCount, 0)
        XCTAssertTrue(response.items[1].isMe)
        XCTAssertFalse(response.items[0].isMe)
        XCTAssertEqual(response.items[0].id, response.items[0].author.id)
    }

    func testStreakAndAccuracyMetricsDecode() {
        let streak = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.streak)
        XCTAssertEqual(streak.items[0].metrics.currentStreak, 12)
        XCTAssertEqual(streak.items[0].metrics.activeWeeks, 14)
        XCTAssertNil(streak.items[0].metrics.score)

        let accuracy = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyReady)
        XCTAssertEqual(accuracy.minGraded, 5)
        XCTAssertEqual(accuracy.items[0].metrics.hitRate, 83.3)
        XCTAssertEqual(accuracy.items[1].metrics.hitRate, 60)
        XCTAssertEqual(accuracy.items[0].metrics.draws, 2)
    }

    func testPreparingAndEmptyStatusDecode() {
        let preparing = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyPreparing)
        XCTAssertEqual(preparing.status, .preparing)
        XCTAssertEqual(preparing.reason, "PREDICTIONS_OFF")
        XCTAssertTrue(preparing.items.isEmpty)

        let empty = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.rankingEmpty)
        XCTAssertEqual(empty.status, .empty)
    }

    func testUnknownStatusDecodesAsUnknownInsteadOfFailing() throws {
        let json = #"{ "type": "popularity", "status": "SOMETHING_NEW", "reason": null, "items": [] }"#
        let response = try CommunityRankingFixtures.decoder().decode(CommunityRankingResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.status, .unknown)
    }

    func testProfileDecodesStrengthsAndAccuracyStates() {
        let profile = CommunityRankingFixtures.decode(CommunityAuthorProfile.self, CommunityRankingFixtures.profile)
        XCTAssertEqual(profile.status, .ready)
        XCTAssertEqual(profile.stats?.postCount, 18)
        XCTAssertNil(profile.stats?.followerCount)
        XCTAssertEqual(profile.stats?.streak.currentStreak, 5)
        XCTAssertEqual(profile.strengths?.pairs.first?.label, "USDJPY")
        XCTAssertEqual(profile.strengths?.events.count, 2)
        XCTAssertEqual(profile.accuracy?.status, "PREPARING")
        XCTAssertNil(profile.accuracy?.summary)

        let insufficient = CommunityRankingFixtures.decode(CommunityAuthorProfile.self, CommunityRankingFixtures.profileInsufficient)
        XCTAssertEqual(insufficient.stats?.followerCount, 12)
        XCTAssertEqual(insufficient.accuracy?.status, "INSUFFICIENT")
        XCTAssertEqual(insufficient.accuracy?.summary?.graded, 3)
        XCTAssertNil(insufficient.accuracy?.summary?.hitRate)
    }

    func testProfileInPreparingHasNoStats() throws {
        let json = #"{ "author": { "id": "a", "handle": null, "display_name": "x" }, "is_me": false, "status": "PREPARING", "reason": "FEATURE_OFF" }"#
        let profile = try CommunityRankingFixtures.decoder().decode(CommunityAuthorProfile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.status, .preparing)
        XCTAssertNil(profile.stats)
        XCTAssertNil(profile.strengths)
        XCTAssertNil(profile.accuracy)
    }

    func testHistoryDecodesEveryResultStatus() {
        let history = CommunityRankingFixtures.decode(CommunityHistoryResponse.self, CommunityRankingFixtures.history)
        XCTAssertEqual(history.status, .ready)
        XCTAssertEqual(history.items.map(\.result.status), ["PENDING", "UNAVAILABLE", "HIT", "MISS", "DRAW"])
        XCTAssertEqual(history.items[1].result.message, "判定できません(価格データ準備中)")
        XCTAssertEqual(history.items[0].directionLabel, "上昇")
        XCTAssertEqual(history.items[0].windowMinutes, 15)
        XCTAssertNotNil(history.items[0].releaseDatetime)
        XCTAssertEqual(history.summary?.hits, 3)
    }

    func testComparisonDecodesMatchPreparingAndNoOutlook() {
        let match = CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonMatch)
        XCTAssertEqual(match.status, "READY")
        XCTAssertEqual(match.label, "アプリの分析")
        XCTAssertEqual(match.agreement, "MATCH")
        XCTAssertEqual(match.user?.direction, "UP")
        XCTAssertEqual(match.app?.direction, "UP")
        XCTAssertEqual(match.app?.samples, 5)
        XCTAssertEqual(match.points?.count, 3)
        XCTAssertTrue(match.note.contains("AIではありません"))

        let differ = CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonDiffer)
        XCTAssertNil(differ.app?.direction)
        XCTAssertEqual(differ.app?.status, "MIXED")

        let preparing = CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonPreparing)
        XCTAssertEqual(preparing.status, "PREPARING")
        XCTAssertNil(preparing.app)
        XCTAssertEqual(preparing.reason, "PRICE_DATA_NOT_READY")

        let none = CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonNoOutlook)
        XCTAssertEqual(none.status, "NO_USER_OUTLOOK")
        XCTAssertNil(none.user)
        XCTAssertNil(none.points)

        let off = CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonFeatureOff)
        XCTAssertNil(off.user)
        XCTAssertEqual(off.reason, "FEATURE_OFF")
    }
}

final class CommunityRankingServiceTests: XCTestCase {
    func testFetchRankingSendsTypeAndLimit() async throws {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.streak))

        _ = try await CommunityRankingService(apiClient: apiClient).fetchRanking(type: .streak, limit: 10)

        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/rankings")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
        let items = apiClient.lastEndpoint?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "type" })?.value, "streak")
        XCTAssertEqual(items.first(where: { $0.name == "limit" })?.value, "10")
    }

    func testOtherEndpointsUseTheirPaths() async throws {
        let apiClient = MockAPIClient()
        let service = CommunityRankingService(apiClient: apiClient)

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityAuthorProfile.self, CommunityRankingFixtures.profile))
        _ = try await service.fetchProfile(authorId: "a1")
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/authors/a1/profile")

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityHistoryResponse.self, CommunityRankingFixtures.history))
        _ = try await service.fetchHistory()
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/me/history")

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityComparison.self, CommunityRankingFixtures.comparisonMatch))
        _ = try await service.fetchComparison(postId: "p1")
        XCTAssertEqual(apiClient.lastEndpoint?.path, "community/posts/p1/comparison")
        XCTAssertEqual(apiClient.lastEndpoint?.method, .get)
    }
}

@MainActor
final class CommunityRankingViewModelTests: XCTestCase {
    func testLoadShowsTheLoadedRanking() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity))
        let viewModel = CommunityRankingViewModel(service: CommunityRankingService(apiClient: apiClient))
        XCTAssertEqual(viewModel.state, .loading)

        await viewModel.load()

        guard case .loaded(let response) = viewModel.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(response.items.count, 3)
        XCTAssertEqual(viewModel.selected, .popularity)
    }

    func testSelectingAnotherTypeLoadsIt() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyPreparing))
        let viewModel = CommunityRankingViewModel(service: CommunityRankingService(apiClient: apiClient))

        await viewModel.select(.accuracy)

        XCTAssertEqual(viewModel.selected, .accuracy)
        XCTAssertEqual(apiClient.lastEndpoint?.queryItems.first(where: { $0.name == "type" })?.value, "accuracy")
        guard case .loaded(let response) = viewModel.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(response.status, .preparing)
    }

    func testSelectingTheSameTypeDoesNotReload() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity))
        let viewModel = CommunityRankingViewModel(service: CommunityRankingService(apiClient: apiClient))
        await viewModel.load()
        let before = apiClient.requestedPaths.count

        await viewModel.select(.popularity)

        XCTAssertEqual(apiClient.requestedPaths.count, before)
    }

    func testLoadIfNeededDoesNotReloadAfterASuccess() async {
        let apiClient = MockAPIClient()
        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity))
        let viewModel = CommunityRankingViewModel(service: CommunityRankingService(apiClient: apiClient))

        await viewModel.loadIfNeeded()
        await viewModel.loadIfNeeded()

        XCTAssertEqual(apiClient.requestedPaths.count, 1)
    }

    func testFailureBecomesAnErrorStateAndRetryRecovers() async {
        let apiClient = MockAPIClient()
        apiClient.result = .failure(APIError.transport("offline"))
        let viewModel = CommunityRankingViewModel(service: CommunityRankingService(apiClient: apiClient))

        await viewModel.load()
        XCTAssertEqual(viewModel.state, .error(.network))

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity))
        await viewModel.loadIfNeeded()
        guard case .loaded = viewModel.state else { return XCTFail("expected loaded after retry") }
    }

    func testProfileHistoryAndComparisonLoad() async {
        let apiClient = MockAPIClient()
        let service = CommunityRankingService(apiClient: apiClient)

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityAuthorProfile.self, CommunityRankingFixtures.profile))
        let profile = CommunityAuthorProfileViewModel(service: service, authorId: "a1")
        await profile.load()
        guard case .loaded(let loadedProfile) = profile.state else { return XCTFail("profile") }
        XCTAssertEqual(loadedProfile.strengths?.pairs.first?.label, "USDJPY")

        apiClient.result = .success(CommunityRankingFixtures.decode(CommunityHistoryResponse.self, CommunityRankingFixtures.history))
        let history = CommunityHistoryViewModel(service: service)
        await history.load()
        guard case .loaded(let loadedHistory) = history.state else { return XCTFail("history") }
        XCTAssertEqual(loadedHistory.items.count, 5)

        apiClient.result = .failure(APIError.server(code: .notFound, message: "m", httpStatus: 404))
        let comparison = CommunityComparisonViewModel(service: service, postId: "p1")
        await comparison.load()
        XCTAssertEqual(comparison.state, .error(.notFound))
    }
}

final class CommunityRankingDisplayTests: XCTestCase {
    func testPercentDropsAnEmptyDecimal() {
        XCTAssertEqual(CommunityRankingDisplay.percent(80), "80%")
        XCTAssertEqual(CommunityRankingDisplay.percent(83.3), "83.3%")
    }

    func testResultLabels() {
        func label(_ status: String, _ message: String? = nil) -> String {
            CommunityRankingDisplay.resultLabel(CommunityResultBlock(status: status, message: message))
        }
        XCTAssertEqual(label("HIT"), "的中")
        XCTAssertEqual(label("MISS"), "外れ")
        XCTAssertEqual(label("DRAW"), "変化なし")
        XCTAssertEqual(label("PENDING"), "結果待ち")
        XCTAssertEqual(label("UNAVAILABLE"), "判定できません(価格データ準備中)")
        XCTAssertEqual(label("UNAVAILABLE", "サーバーの文言"), "サーバーの文言")
        XCTAssertEqual(label("PREPARING"), "答え合わせは準備中です")
        XCTAssertEqual(CommunityRankingDisplay.resultKind("???"), .unknown)
    }

    func testMetricLines() {
        let popularity = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.popularity)
        XCTAssertEqual(
            CommunityRankingText.metricLine(type: .popularity, metrics: popularity.items[0].metrics),
            "スコア 342(いいね 342・フォロワー 0)"
        )
        let streak = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.streak)
        XCTAssertEqual(
            CommunityRankingText.metricLine(type: .streak, metrics: streak.items[1].metrics),
            "5週連続(最長 9週・投稿した週 20)"
        )
        let accuracy = CommunityRankingFixtures.decode(CommunityRankingResponse.self, CommunityRankingFixtures.accuracyReady)
        XCTAssertEqual(
            CommunityRankingText.metricLine(type: .accuracy, metrics: accuracy.items[0].metrics),
            "的中率 83.3%(判定 6件)"
        )
    }

    func testPreparingMessagesAreHonestPerReason() {
        XCTAssertEqual(CommunityRankingText.preparingMessage(reason: "PREDICTIONS_OFF").text, CommunityRankingText.preparingPredictionsOff.text)
        XCTAssertEqual(CommunityRankingText.preparingMessage(reason: "GRADING_OFF").text, CommunityRankingText.preparingGradingOff.text)
        XCTAssertEqual(CommunityRankingText.preparingMessage(reason: "DATA_NOT_READY").text, CommunityRankingText.preparingDataNotReady.text)
        XCTAssertEqual(CommunityRankingText.preparingMessage(reason: "PRICE_DATA_NOT_READY").text, CommunityRankingText.preparingPriceData.text)
        XCTAssertEqual(CommunityRankingText.preparingMessage(reason: nil).text, CommunityRankingText.preparingFeatureOff.text)
    }

    func testAgreementTitles() {
        XCTAssertEqual(CommunityRankingText.agreementTitle("MATCH").text, "一致")
        XCTAssertEqual(CommunityRankingText.agreementTitle("DIFFER").text, "異なる")
        XCTAssertEqual(CommunityRankingText.agreementTitle("UNKNOWN").text, "判断できません")
        XCTAssertEqual(CommunityRankingText.agreementTitle(nil).text, "判断できません")
    }

    func testTextTableHasNoEmptyOrDuplicatedEntriesAndNeverCallsTheAppAnalysisAI() {
        let texts = CommunityRankingText.all.map(\.text)
        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(texts).count, texts.count)
        XCTAssertEqual(CommunityRankingText.compareApp.text, "アプリの分析")
        XCTAssertFalse(CommunityRankingText.compareApp.text.contains("AI"))
        XCTAssertFalse(CommunityRankingText.comparisonEntry.text.contains("AI"))
    }

    func testMyMenuListsRankingAndHistory() {
        let rows = CommunityMyMenuRow.rows(flags: .default)
        XCTAssertTrue(rows.contains(.ranking))
        XCTAssertTrue(rows.contains(.history))
    }
}
