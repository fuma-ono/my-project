import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』穴 1(通貨ペア・イベントの絞り込みシートの ViewModel)の単体テスト。未実行(コンパイラ無し。CI で初めて実行される)。

@MainActor
final class CommunityFilterSheetViewModelTests: XCTestCase {
    private let pairs = [
        CommunityPairFilterItem(fxPairId: "p1", symbol: "USDJPY", baseCurrency: "USD", quoteCurrency: "JPY"),
        CommunityPairFilterItem(fxPairId: "p2", symbol: "EURUSD", baseCurrency: "EUR", quoteCurrency: "USD"),
    ]
    private let events = [
        CommunityEventFilterItem(eventId: "e1", name: "US CPI", countryCode: "US", currencyCode: "USD", date: "2030-01-10", postCount: 3),
    ]

    private func makeViewModel(
        _ apiClient: APIClient,
        filter: CommunityFeedFilter = CommunityFeedFilter(),
        timezone: String? = nil
    ) -> CommunityFilterSheetViewModel {
        CommunityFilterSheetViewModel(service: CommunityPostService(apiClient: apiClient), filter: filter, timezone: timezone)
    }

    func testInitialStateAndSelectionComeFromTheFilter() {
        let viewModel = makeViewModel(
            SequentialMockAPIClient([]), filter: CommunityFeedFilter(fxPairId: "p1", eventId: "e1", kind: .prediction)
        )

        XCTAssertEqual(viewModel.pairsState, .idle)
        XCTAssertEqual(viewModel.eventsState, .idle)
        XCTAssertEqual(viewModel.selectedPairId, "p1")
        XCTAssertEqual(viewModel.selectedEventId, "e1")
        XCTAssertFalse(viewModel.hasChanges)
        XCTAssertTrue(viewModel.hasSelection)
    }

    func testLoadPairsShowsTheItems() async {
        let apiClient = SequentialMockAPIClient([CommunityPairFilterResponse(items: pairs)])
        let viewModel = makeViewModel(apiClient)

        await viewModel.loadPairs()

        XCTAssertEqual(viewModel.pairsState, .loaded(pairs))
        XCTAssertEqual(apiClient.endpoints.first?.path, "community/filters/pairs")
    }

    func testLoadPairsWithNothingIsEmpty() async {
        let viewModel = makeViewModel(SequentialMockAPIClient([CommunityPairFilterResponse(items: [])]))

        await viewModel.loadPairs()

        XCTAssertEqual(viewModel.pairsState, .empty)
    }

    func testLoadPairsFailureIsAnErrorThatCanBeRetried() async {
        let apiClient = SequentialMockAPIClient([
            APIError.transport("offline"),
            CommunityPairFilterResponse(items: pairs),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.loadPairs()
        XCTAssertEqual(viewModel.pairsState, .error(.network))

        await viewModel.loadPairs()
        XCTAssertEqual(viewModel.pairsState, .loaded(pairs))
    }

    func testLoadEventsSendsTheScopeAndTimezone() async {
        let apiClient = SequentialMockAPIClient([CommunityEventFilterResponse(scope: "with_posts", items: events)])
        let viewModel = makeViewModel(apiClient, timezone: "Asia/Tokyo")

        await viewModel.loadEvents()

        XCTAssertEqual(viewModel.eventsState, .loaded(events))
        let endpoint = apiClient.endpoints.first
        XCTAssertEqual(endpoint?.path, "community/filters/events")
        XCTAssertEqual(endpoint?.queryItems.first(where: { $0.name == "scope" })?.value, "with_posts")
        XCTAssertEqual(endpoint?.queryItems.first(where: { $0.name == "timezone" })?.value, "Asia/Tokyo")
    }

    func testLoadEventsEmptyAndFailureAreIndependentOfPairs() async {
        let apiClient = SequentialMockAPIClient([
            CommunityPairFilterResponse(items: pairs),
            APIError.server(code: .internalError, message: "x", httpStatus: 500),
        ])
        let viewModel = makeViewModel(apiClient)

        await viewModel.loadPairs()
        await viewModel.loadEvents()

        XCTAssertEqual(viewModel.pairsState, .loaded(pairs))
        XCTAssertEqual(viewModel.eventsState, .error(.server))
    }

    func testLoadEventsWithNothingIsEmpty() async {
        let viewModel = makeViewModel(SequentialMockAPIClient([CommunityEventFilterResponse(scope: nil, items: [])]))

        await viewModel.loadEvents()

        XCTAssertEqual(viewModel.eventsState, .empty)
    }

    func testDraftFilterKeepsTheKindAndTracksChanges() {
        let viewModel = makeViewModel(SequentialMockAPIClient([]), filter: CommunityFeedFilter(kind: .analysis))
        XCTAssertFalse(viewModel.hasChanges)
        XCTAssertFalse(viewModel.hasSelection)

        viewModel.selectedPairId = "p2"
        viewModel.selectedEventId = "e1"

        XCTAssertEqual(viewModel.draftFilter, CommunityFeedFilter(fxPairId: "p2", eventId: "e1", kind: .analysis))
        XCTAssertTrue(viewModel.hasChanges)
        XCTAssertTrue(viewModel.hasSelection)
    }

    func testClearPairEventAndAll() {
        let viewModel = makeViewModel(
            SequentialMockAPIClient([]), filter: CommunityFeedFilter(fxPairId: "p1", eventId: "e1", kind: .analysis)
        )

        viewModel.clearPair()
        XCTAssertEqual(viewModel.draftFilter, CommunityFeedFilter(eventId: "e1", kind: .analysis))
        XCTAssertTrue(viewModel.hasChanges)

        viewModel.clearEvent()
        XCTAssertEqual(viewModel.draftFilter, CommunityFeedFilter(kind: .analysis))

        viewModel.selectedPairId = "p1"
        viewModel.clearAll()
        XCTAssertFalse(viewModel.hasSelection)
        XCTAssertEqual(viewModel.draftFilter, CommunityFeedFilter(kind: .analysis))
    }

    func testReselectingTheOriginalValuesIsNotAChange() {
        let viewModel = makeViewModel(SequentialMockAPIClient([]), filter: CommunityFeedFilter(fxPairId: "p1"))
        viewModel.selectedPairId = "p2"
        XCTAssertTrue(viewModel.hasChanges)

        viewModel.selectedPairId = "p1"

        XCTAssertFalse(viewModel.hasChanges)
    }
}
