import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』2 巡目の投稿の流れ(同意 → 表示名 → 作成)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。
// GET と PUT が同じパス(community/me)のため、MockAPIClient ではなく「メソッド + パス」ごとに結果を順に返す専用のクライアントを使う。

private final class FlowScriptedAPIClient: APIClient {
    private var scripts: [String: [Result<Any, Error>]] = [:]
    private(set) var calls: [String] = []
    private let lock = NSLock()

    /// 同じ「メソッド パス」に複数の結果を並べると順に返し、最後の 1 つは繰り返す。
    func script(_ method: Endpoint.Method, _ path: String, _ results: [Result<Any, Error>]) {
        scripts["\(method.rawValue) \(path)"] = results
    }

    func count(_ method: Endpoint.Method, _ path: String) -> Int {
        calls.filter { $0 == "\(method.rawValue) \(path)" }.count
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let key = "\(endpoint.method.rawValue) \(endpoint.path)"
        lock.lock()
        calls.append(key)
        var queue = scripts[key] ?? []
        var outcome: Result<Any, Error>?
        if queue.count > 1 {
            outcome = queue.removeFirst()
        } else if queue.count == 1 {
            outcome = queue[0]
        }
        scripts[key] = queue
        lock.unlock()
        guard let outcome else { throw APIError.notConfigured }
        switch outcome {
        case .success(let value):
            guard let typed = value as? T else {
                throw APIError.decoding("FlowScriptedAPIClient: result type mismatch for \(key)")
            }
            return typed
        case .failure(let error):
            throw error
        }
    }
}

private enum FlowFixtures {
    static let accessNeedsTerms = CommunityPollFixtures.access(canPost: false, canComment: false, reason: .termsNotAccepted)
    static let accessOpen = CommunityPollFixtures.access(canPost: true, canComment: true, reason: nil)
    static let notFound = APIError.server(code: .notFound, message: "m", httpStatus: 404)
    static let serverError = APIError.server(code: .internalError, message: "m", httpStatus: 500)
    static let nameRejected = APIError.server(code: .validationError, message: "m", httpStatus: 422)

    static func profile(name: String, termsVersion: Int?, latest: Int?) -> CommunityMeProfileResponse {
        CommunityMeProfileResponse(
            id: "11111111-1111-4111-8111-111111111111", handle: nil, displayName: name, status: "active",
            termsVersion: termsVersion, termsAcceptedAt: nil, latestTermsVersion: latest
        )
    }

    static func access(_ value: CommunityAccessResponse) -> Result<Any, Error> { .success(value) }
    static func fail(_ error: Error) -> Result<Any, Error> { .failure(error) }
    static func ok(_ me: CommunityMeProfileResponse) -> Result<Any, Error> { .success(me) }
}

@MainActor
final class CommunityPostFlowViewModelTests: XCTestCase {
    private func makeFlow(_ client: FlowScriptedAPIClient) -> CommunityPostFlowViewModel {
        let access = CommunityAccessViewModel(service: CommunityAccessService(apiClient: client))
        return CommunityPostFlowViewModel(access: access, apiClient: client)
    }

    /// 初めての利用者(作者の行が無い)の下ごしらえ。
    private func scriptNewUser(_ client: FlowScriptedAPIClient) {
        client.script(.get, "community/me/access", [FlowFixtures.access(FlowFixtures.accessNeedsTerms), FlowFixtures.access(FlowFixtures.accessOpen)])
        client.script(.get, "community/me", [FlowFixtures.fail(FlowFixtures.notFound)])
        client.script(.put, "community/me", [FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: nil, latest: 2))])
        client.script(.post, "community/terms/accept", [FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: 2, latest: 2))])
    }

    func testAlreadyAllowedGoesStraightToCompose() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [FlowFixtures.access(FlowFixtures.accessOpen)])
        let flow = makeFlow(client)

        await flow.startIfNeeded()

        XCTAssertEqual(flow.step, .compose)
        XCTAssertEqual(client.calls, ["GET community/me/access"])
    }

    func testStartIfNeededRunsOnlyOnce() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [FlowFixtures.access(FlowFixtures.accessOpen)])
        let flow = makeFlow(client)

        await flow.startIfNeeded()
        await flow.startIfNeeded()

        XCTAssertEqual(client.count(.get, "community/me/access"), 1)
    }

    func testFirstPostRunsConsentThenNameThenCompose() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        let flow = makeFlow(client)

        await flow.startIfNeeded()
        XCTAssertEqual(flow.step, .consent)
        XCTAssertFalse(flow.isReconsent)

        await flow.agree()
        XCTAssertEqual(flow.step, .displayName)
        // 同意の画面の「同意する」は端末内の記録だけ(通信しない)。
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 0)
        XCTAssertEqual(client.count(.put, "community/me"), 0)

        flow.draftName = "  たろう  "
        XCTAssertTrue(flow.canSaveName)
        await flow.saveName()

        XCTAssertEqual(flow.step, .compose)
        XCTAssertNil(flow.nameFailure)
        // backend の順序: PUT(作者の行・最新の版)→ accept → アクセス判定の読み直し。
        XCTAssertEqual(client.calls, [
            "GET community/me/access", "GET community/me", "PUT community/me",
            "POST community/terms/accept", "GET community/me/access"
        ])
    }

    func testDeclineIsViewOnlyAndSendsNothing() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        let flow = makeFlow(client)
        await flow.startIfNeeded()

        flow.decline()

        XCTAssertEqual(flow.step, .declined)
        XCTAssertEqual(client.count(.put, "community/me"), 0)
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 0)
        // 閉じたあとに agree / saveName が呼ばれても進まない。
        await flow.agree()
        await flow.saveName()
        XCTAssertEqual(flow.step, .declined)
    }

    func testDisplayNameSaveFailureStaysOnTheInputScreenWithInlineError() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.put, "community/me", [FlowFixtures.fail(FlowFixtures.nameRejected)])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "公式"

        await flow.saveName()

        XCTAssertEqual(flow.step, .displayName)
        XCTAssertEqual(flow.nameFailure, .profile(.nameNotAvailable))
        XCTAssertEqual(flow.nameErrorMessage, CommunityMeProfileStrings.nameNotAvailableError)
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 0)
        XCTAssertFalse(flow.isWorking)

        // 入力を直すと失敗の表示は消える。
        flow.draftName = "公式ではない名前"
        XCTAssertNil(flow.nameFailure)
        XCTAssertNil(flow.nameErrorMessage)
    }

    func testNetworkFailureOnSaveStaysOnTheInputScreen() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.put, "community/me", [FlowFixtures.fail(APIError.transport("offline"))])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "たろう"

        await flow.saveName()

        XCTAssertEqual(flow.step, .displayName)
        XCTAssertEqual(flow.nameFailure, .profile(.network))
    }

    func testAcceptFailureAfterSuccessfulSaveRetriesOnlyTheAccept() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.post, "community/terms/accept", [
            FlowFixtures.fail(FlowFixtures.serverError),
            FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: 2, latest: 2))
        ])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "たろう"

        await flow.saveName()
        XCTAssertEqual(flow.step, .displayName)
        XCTAssertEqual(flow.nameFailure, .terms(.server))
        XCTAssertEqual(client.count(.put, "community/me"), 1)

        await flow.saveName()
        XCTAssertEqual(flow.step, .compose)
        XCTAssertEqual(client.count(.put, "community/me"), 1)
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 2)
    }

    func testMissingLatestVersionFailsTheAcceptWithoutSending() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.put, "community/me", [FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: nil, latest: nil))])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "たろう"

        await flow.saveName()

        XCTAssertEqual(flow.step, .displayName)
        XCTAssertEqual(flow.nameFailure, .terms(.versionUnknown))
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 0)
    }

    func testVersionMismatchReturnsToConsentWithAFreshVersion() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.get, "community/me", [
            FlowFixtures.fail(FlowFixtures.notFound),
            FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: nil, latest: 3))
        ])
        client.script(.post, "community/terms/accept", [
            FlowFixtures.fail(CommunityFeedFixtures.wrapped(code: .validationError, status: 422, reason: "TERMS_VERSION_MISMATCH")),
            FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: 3, latest: 3))
        ])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        flow.draftName = "たろう"

        await flow.saveName()
        XCTAssertEqual(flow.step, .consent)
        XCTAssertEqual(flow.consentFailure, .versionMismatch)

        await flow.agree()
        XCTAssertEqual(flow.step, .displayName)
        XCTAssertNil(flow.consentFailure)
        await flow.saveName()
        XCTAssertEqual(flow.step, .compose)
        XCTAssertEqual(client.count(.put, "community/me"), 1)
    }

    func testReconsentAcceptsDirectlyAndKeepsTheName() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [FlowFixtures.access(FlowFixtures.accessNeedsTerms), FlowFixtures.access(FlowFixtures.accessOpen)])
        client.script(.get, "community/me", [FlowFixtures.ok(FlowFixtures.profile(name: "はなこ", termsVersion: 1, latest: 2))])
        client.script(.post, "community/terms/accept", [
            FlowFixtures.fail(APIError.transport("offline")),
            FlowFixtures.ok(FlowFixtures.profile(name: "はなこ", termsVersion: 2, latest: 2))
        ])
        let flow = makeFlow(client)

        await flow.startIfNeeded()
        XCTAssertEqual(flow.step, .consent)
        XCTAssertTrue(flow.isReconsent)

        await flow.agree()
        XCTAssertEqual(flow.step, .consent)
        XCTAssertEqual(flow.consentFailure, .network)
        XCTAssertEqual(flow.consentErrorMessage, CommunityPostFlowText.termsErrorNetwork.text)

        await flow.agree()
        XCTAssertEqual(flow.step, .compose)
        XCTAssertNil(flow.consentFailure)
        XCTAssertEqual(client.count(.put, "community/me"), 0)
    }

    func testExistingAuthorKeepsTheCurrentNameWithoutPut() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        client.script(.get, "community/me", [FlowFixtures.ok(FlowFixtures.profile(name: "ユーザー4821", termsVersion: nil, latest: 2))])
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()
        XCTAssertEqual(flow.draftName, "ユーザー4821")
        XCTAssertTrue(flow.canKeepCurrentName)

        await flow.keepCurrentName()

        XCTAssertEqual(flow.step, .compose)
        XCTAssertEqual(client.count(.put, "community/me"), 0)
        XCTAssertEqual(client.count(.post, "community/terms/accept"), 1)
    }

    func testNotInvitedAndPausedAreBlockedNotPromptedForConsent() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [
            FlowFixtures.access(CommunityPollFixtures.access(canPost: false, canComment: false, reason: .notInvited))
        ])
        let flow = makeFlow(client)

        await flow.startIfNeeded()

        XCTAssertEqual(flow.step, .blocked(.notInvited))
        XCTAssertEqual(client.count(.get, "community/me"), 0)
    }

    func testAccessLoadFailureIsBlockedWithRetry() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [
            FlowFixtures.fail(FlowFixtures.serverError),
            FlowFixtures.access(FlowFixtures.accessOpen)
        ])
        let flow = makeFlow(client)

        await flow.startIfNeeded()
        guard case .blocked(let guidance) = flow.step, case .loadFailed = guidance else {
            return XCTFail("expected blocked(loadFailed), got \(flow.step)")
        }

        await flow.start()
        XCTAssertEqual(flow.step, .compose)
    }

    func testProfileCheckFailureIsRetryable() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/me/access", [FlowFixtures.access(FlowFixtures.accessNeedsTerms)])
        client.script(.get, "community/me", [
            FlowFixtures.fail(FlowFixtures.serverError),
            FlowFixtures.ok(FlowFixtures.profile(name: "たろう", termsVersion: nil, latest: 2))
        ])
        let flow = makeFlow(client)

        await flow.startIfNeeded()
        XCTAssertEqual(flow.step, .checkFailed(.server))

        await flow.start()
        XCTAssertEqual(flow.step, .consent)
    }

    func testNameValidationBlocksSaveAndShowsLengthError() async {
        let client = FlowScriptedAPIClient()
        scriptNewUser(client)
        let flow = makeFlow(client)
        await flow.startIfNeeded()
        await flow.agree()

        flow.draftName = "   "
        XCTAssertFalse(flow.canSaveName)
        XCTAssertNil(flow.nameErrorMessage)

        flow.draftName = String(repeating: "あ", count: CommunityMeProfileValidation.maxLength + 1)
        XCTAssertFalse(flow.canSaveName)
        XCTAssertEqual(flow.nameErrorMessage, CommunityMeProfileStrings.tooLongError)

        await flow.saveName()
        XCTAssertEqual(client.count(.put, "community/me"), 0)
    }
}

@MainActor
final class CommunityComposeOptionsViewModelTests: XCTestCase {
    func testLoadsPairsAndEventsAndResolvesLabels() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/filters/pairs", [.success(CommunityPairFilterResponse(items: [
            CommunityPairFilterItem(fxPairId: "p1", symbol: "USDJPY", baseCurrency: "USD", quoteCurrency: "JPY")
        ]))])
        client.script(.get, "community/filters/events", [.success(CommunityEventFilterResponse(scope: "with_posts", items: [
            CommunityEventFilterItem(eventId: "e1", name: "米雇用統計", countryCode: "US", currencyCode: "USD", date: "2030-01-08", postCount: 2)
        ]))])
        let viewModel = CommunityComposeOptionsViewModel(service: CommunityPostService(apiClient: client))

        await viewModel.load()

        XCTAssertEqual(viewModel.symbol(forPairId: "p1"), "USDJPY")
        XCTAssertEqual(viewModel.eventName(forEventId: "e1"), "米雇用統計")
        XCTAssertNil(viewModel.symbol(forPairId: nil))
        XCTAssertNil(viewModel.eventName(forEventId: "unknown"))
        XCTAssertFalse(viewModel.hasLoadError)
    }

    func testLoadFailureIsNotFatalAndFlagged() async {
        let client = FlowScriptedAPIClient()
        client.script(.get, "community/filters/pairs", [.failure(FlowFixtures.serverError)])
        client.script(.get, "community/filters/events", [.failure(APIError.transport("offline"))])
        let viewModel = CommunityComposeOptionsViewModel(service: CommunityPostService(apiClient: client))

        await viewModel.load()

        XCTAssertTrue(viewModel.hasLoadError)
        XCTAssertTrue(viewModel.pairs.isEmpty)
        XCTAssertTrue(viewModel.events.isEmpty)
    }
}

final class CommunityComposePairChipsTests: XCTestCase {
    private func item(_ id: String, _ symbol: String) -> CommunityPairFilterItem {
        CommunityPairFilterItem(fxPairId: id, symbol: symbol, baseCurrency: nil, quoteCurrency: nil)
    }

    private var all: [CommunityPairFilterItem] {
        ["USDJPY", "EURUSD", "EURJPY", "GBPUSD", "AUDUSD", "USDCAD", "GBPJPY"].enumerated().map { item("p\($0.offset)", $0.element) }
    }

    func testDisplayNameHasSlashAndKeyIgnoresSlash() {
        XCTAssertEqual(CommunityComposePairChips.displayName("USDJPY"), "USD/JPY")
        XCTAssertEqual(CommunityComposePairChips.displayName("USD/JPY"), "USD/JPY")
        XCTAssertEqual(CommunityComposePairChips.key("gbp/jpy"), "GBPJPY")
    }

    func testPrimaryChipsAreResolvedBySymbolAndOthersAreTheRest() {
        XCTAssertEqual(CommunityComposePairChips.item(forPrimary: "GBPJPY", in: all)?.fxPairId, "p6")
        XCTAssertNil(CommunityComposePairChips.item(forPrimary: "GBPJPY", in: []))
        let others = CommunityComposePairChips.others(in: all).map(\.symbol)
        XCTAssertEqual(others, ["EURJPY", "GBPUSD", "AUDUSD", "USDCAD"])
        // 6 つの分析ペアと GBP/JPY は、チップかメニューのどちらかで必ず選べる。
        let reachable = Set(CommunityComposePairChips.primarySymbols + others)
        for symbol in ["USDJPY", "EURUSD", "EURJPY", "GBPUSD", "AUDUSD", "USDCAD", "GBPJPY"] {
            XCTAssertTrue(reachable.contains(symbol), symbol)
        }
    }

    func testOtherChipIsSelectedOnlyForNonChipPairs() {
        XCTAssertEqual(CommunityComposePairChips.selectedOther(selectedId: "p3", in: all)?.symbol, "GBPUSD")
        XCTAssertNil(CommunityComposePairChips.selectedOther(selectedId: "p0", in: all))
        XCTAssertNil(CommunityComposePairChips.selectedOther(selectedId: nil, in: all))
        XCTAssertNil(CommunityComposePairChips.selectedOther(selectedId: "zzz", in: all))
    }

    func testPickingAgainDeselects() {
        XCTAssertNil(CommunityComposePairChips.toggled(current: "p1", picked: "p1"))
        XCTAssertEqual(CommunityComposePairChips.toggled(current: "p1", picked: "p2"), "p2")
        XCTAssertEqual(CommunityComposePairChips.toggled(current: nil, picked: "p2"), "p2")
    }

    func testProBadgeIsShownOnlyForProPlan() {
        XCTAssertTrue(StrategyAnalysisHubHeaderRules.showsProBadge(plan: .pro))
        XCTAssertFalse(StrategyAnalysisHubHeaderRules.showsProBadge(plan: .free))
    }
}

final class CommunityPostFlowTextTests: XCTestCase {
    func testPredictionIsOffByDefault() {
        XCTAssertFalse(CommunityComposeOptions().predictionsEnabled)
        XCTAssertEqual(CommunityComposeOptions(predictionsEnabled: true).predictionsEnabled, true)
    }

    func testPostFailurePresentationMapping() {
        XCTAssertEqual(CommunityPostFlowText.presentation(for: .termsNotAccepted), .needsConsent)
        for failure in [CommunityPostsFailure.accountRestricted, .notInvited, .writesPaused, .writeModeUnavailable, .dailyLimit, .editWindowExpired] {
            XCTAssertEqual(CommunityPostFlowText.presentation(for: failure), .dialog, "\(failure)")
        }
        let inline: [CommunityPostsFailure] = [
            .cooldown, .filterRejected(.contact), .filterRejected(.url), .filterRejected(.ngWord),
            .filterRejected(.assertion), .filterRejected(.duplicate), .filterRejected(.other), .network, .server, .invalid
        ]
        for failure in inline {
            XCTAssertEqual(CommunityPostFlowText.presentation(for: failure), .inline, "\(failure)")
        }
    }

    func testEveryTermsFailureHasAMessage() {
        let all: [CommunityTermsFailure] = [
            .notConfigured, .loginRequired, .versionMismatch, .versionUnknown, .forbidden, .invalid, .rateLimited, .network, .server
        ]
        for failure in all {
            XCTAssertFalse(CommunityPostFlowText.message(for: failure).text.isEmpty, "\(failure)")
        }
    }

    func testTextsAreNonEmptyAndHaveNoTeaserWords() {
        XCTAssertFalse(CommunityPostFlowText.all.isEmpty)
        for entry in CommunityPostFlowText.all {
            XCTAssertFalse(entry.text.isEmpty)
            for banned in ["準備中", "近日公開", "Coming soon"] {
                XCTAssertFalse(entry.text.contains(banned), entry.text)
            }
        }
    }

    func testGuidelineHasFourItems() {
        XCTAssertEqual(CommunityPostFlowText.guidelineItems.count, 4)
    }
}
