import XCTest
@testable import FXEventAnalyzer

/// Y1 の ViewModel の状態遷移。権利ゲートの下では数値が出ないこと(403 DATA_RIGHTS_UNCONFIRMED)、
/// 既定の方針(L17: 派生値を隠す)では 200 でも数値が載らないことを確かめる。
@MainActor
final class ReactionAnalysisViewModelTests: XCTestCase {
    private typealias F = ReactionAnalysisFixtures

    private struct StubService: ReactionAnalysisServicing {
        let result: Result<ReactionAnalysisResponse, Error>
        func fetch(eventId: String, fxPairId: String?) async throws -> ReactionAnalysisResponse {
            try result.get()
        }
    }

    private func viewModel(
        _ result: Result<ReactionAnalysisResponse, Error>,
        visible: Bool? = nil
    ) -> ReactionAnalysisViewModel {
        let service = StubService(result: result)
        if let visible {
            return ReactionAnalysisViewModel(service: service, eventId: "e1", fxPairId: nil, derivedValuesVisible: visible)
        }
        return ReactionAnalysisViewModel(service: service, eventId: "e1", fxPairId: nil)
    }

    private func server(_ code: APIErrorCode, _ status: Int) -> APIError {
        .server(code: code, message: "m", httpStatus: status)
    }

    func testStartsLoading() {
        XCTAssertEqual(viewModel(.failure(APIError.notConfigured)).state, .loading)
    }

    // MARK: ゲートとエラー

    func testDataRightsUnconfirmedIsGatedAndCarriesNoNumbers() async {
        let vm = viewModel(.failure(server(.dataRightsUnconfirmed, 403)), visible: true)
        await vm.load()
        XCTAssertEqual(vm.state, .gated(.dataRightsUnconfirmed))
        // 状態のどこにも分類名・pips・数値を持たない(値の入れ物が無い)。
        let text = String(describing: vm.state).lowercased()
        for forbidden in ["continuation", "pullback", "reversal", "pips", "classified", "windows"] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
    }

    func testPriceFeatureOffIsGatedAsFeatureUnavailable() async {
        let vm = viewModel(.failure(server(.notFound, 404)))
        await vm.load()
        XCTAssertEqual(vm.state, .gated(.featureUnavailable))
    }

    func testProPermission403IsNotEntitled() async {
        let vm = viewModel(.failure(server(.featureNotEntitled, 403)))
        await vm.load()
        XCTAssertEqual(vm.state, .notEntitled)
    }

    func testUnauthorized() async {
        let vm = viewModel(.failure(server(.unauthorized, 401)))
        await vm.load()
        XCTAssertEqual(vm.state, .unauthorized)
    }

    func testNotFoundKinds() async {
        let event = viewModel(.failure(server(.eventNotFound, 404)))
        await event.load()
        XCTAssertEqual(event.state, .notFound(.event))
        let pair = viewModel(.failure(server(.fxPairNotFound, 404)))
        await pair.load()
        XCTAssertEqual(pair.state, .notFound(.fxPair))
    }

    func testValidationError422() async {
        let vm = viewModel(.failure(server(.validationError, 422)))
        await vm.load()
        XCTAssertEqual(vm.state, .invalidRequest)
    }

    func testClientSideFailures() async {
        let notConfigured = viewModel(.failure(APIError.notConfigured))
        await notConfigured.load()
        XCTAssertEqual(notConfigured.state, .notConfigured)

        let transport = viewModel(.failure(APIError.transport("offline")))
        await transport.load()
        XCTAssertEqual(transport.state, .error(.transport))

        let decoding = viewModel(.failure(APIError.decoding("bad")))
        await decoding.load()
        XCTAssertEqual(decoding.state, .error(.decoding))

        let unexpected = viewModel(.failure(server(.internalError, 500)))
        await unexpected.load()
        XCTAssertEqual(unexpected.state, .error(.unexpected(httpStatus: 500)))
    }

    // MARK: 200

    func testAvailableFalseIsLocked() async throws {
        let vm = viewModel(.success(try F.decode(F.unavailable)), visible: true)
        await vm.load()
        XCTAssertEqual(vm.state, .locked)
    }

    func testNoUsablePair() async throws {
        let vm = viewModel(.success(try F.decode(F.noPair)), visible: true)
        await vm.load()
        XCTAssertEqual(vm.state, .noPair)
    }

    /// 既定(L17: 派生値を隠す)では、数値のある 200 でも「数値なし」の状態になり、窓・ラベル・pips が状態に残らない。
    func testDefaultPolicyDropsDerivedValuesFromTheState() async throws {
        let body = F.body(
            meta: F.metaJSON(extra: F.knownBases),
            windows: F.window(15, pips: "6.0", endValue: "5.8", status: "CLASSIFIED", label: "\"CONTINUATION\"")
        )
        let vm = viewModel(.success(try F.decode(body)))
        await vm.load()
        guard case .loadedWithoutNumbers(let summary) = vm.state else {
            return XCTFail("expected loadedWithoutNumbers, got \(vm.state)")
        }
        XCTAssertEqual(summary.name, "Example indicator")
        XCTAssertEqual(summary.fxPairSymbol, "USDJPY")
        XCTAssertEqual(summary.selectablePairs.count, 2)
        XCTAssertEqual(summary.releaseDatetimePrecision, .exact)
        let text = String(describing: vm.state).lowercased()
        for forbidden in ["continuation", "6.0", "5.8", "windows", "pips", "history", "overlap"] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
    }

    func testExplicitHiddenPolicyBehavesLikeTheDefault() async throws {
        let vm = viewModel(.success(try F.decode(F.body())), visible: false)
        await vm.load()
        guard case .loadedWithoutNumbers = vm.state else { return XCTFail("\(vm.state)") }
    }

    /// 方針が true(権利確認後に見直したとき)だけ、表示規則を通した数値ありのモデルが作られる。
    func testVisiblePolicyBuildsThePresentation() async throws {
        let windows = [
            F.window(1, pips: "4.0", status: "REFERENCE_ONLY", reason: "\"WINDOW_TOO_SHORT\""),
            F.window(15, pips: "1.2", endValue: "-0.8", status: "CLASSIFIED", label: "\"CONTINUATION\""),
            F.window(30, pips: "0.0", endValue: "2.0", status: "CLASSIFIED", label: "\"REVERSAL\""),
            F.window(60, dataStatus: "DATA_PENDING", status: "PENDING"),
        ].joined(separator: ",")
        let body = F.body(meta: F.metaJSON(extra: F.knownBases), windows: windows)
        let vm = viewModel(.success(try F.decode(body)), visible: true)
        await vm.load()
        guard case .loaded(let presentation) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(presentation.summary.name, "Example indicator")
        XCTAssertEqual(presentation.windows.map(\.minutes), [1, 15, 30, 60])
        let w15 = presentation.windows[1]
        XCTAssertEqual(w15.bandValue?.text, "1.20")
        XCTAssertEqual(w15.signNote, ReactionAnalysisTexts.signMismatchNote)
        XCTAssertEqual(w15.positionCue, .upperSideOfP0)
        let w30 = presentation.windows[2]
        XCTAssertEqual(w30.bandValue?.text, "0.00")
        XCTAssertNil(w30.positionCue)
        XCTAssertNil(w30.signNote)
        XCTAssertEqual(presentation.windows[3].outcome, .pending)
        XCTAssertFalse(presentation.isEntirelyInsufficient)
    }

    func testVisiblePolicyWithEveryClassifiedWindowShortOfDataIsInsufficientData() async throws {
        let windows = [
            F.window(1, pips: "null", status: "REFERENCE_ONLY", reason: "\"WINDOW_TOO_SHORT\""),
            F.window(15, status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"NO_PRICE_DATA\""),
            F.window(30, status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"MISSING_BARS\""),
            F.window(60, status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"BASELINE_UNAVAILABLE\""),
        ].joined(separator: ",")
        let vm = viewModel(.success(try F.decode(F.body(windows: windows))), visible: true)
        await vm.load()
        guard case .insufficientData(let presentation) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertTrue(presentation.windows.allSatisfy { $0.bandValue == nil && $0.endValue == nil })
    }

    /// SMALL_INITIAL は欠損ではないので、画面全体を「データ不足」の状態にしない。
    func testSmallInitialOnlyIsNotInsufficientData() async throws {
        let windows = [
            F.window(15, pips: "0.5", status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"SMALL_INITIAL\""),
        ].joined(separator: ",")
        let vm = viewModel(.success(try F.decode(F.body(windows: windows))), visible: true)
        await vm.load()
        guard case .loaded = vm.state else { return XCTFail("\(vm.state)") }
    }

    func testVisibleWithoutEventBlockIsADecodingError() async throws {
        let json = #"{"event_id":"e0","available":true,"event":null,"fx_pair":{"fx_pair_id":"p","symbol":"USDJPY","pip_size":0.01},"windows":[]}"#
        let vm = viewModel(.success(try F.decode(json)), visible: true)
        await vm.load()
        XCTAssertEqual(vm.state, .error(.decoding))
    }

    func testLoadReplacesAPreviousError() async throws {
        final class Flip: ReactionAnalysisServicing {
            var calls = 0
            let response: ReactionAnalysisResponse
            init(_ response: ReactionAnalysisResponse) { self.response = response }
            func fetch(eventId: String, fxPairId: String?) async throws -> ReactionAnalysisResponse {
                calls += 1
                if calls == 1 { throw APIError.transport("offline") }
                return response
            }
        }
        let vm = ReactionAnalysisViewModel(
            service: Flip(try F.decode(F.unavailable)), eventId: "e1", fxPairId: nil
        )
        await vm.load()
        XCTAssertEqual(vm.state, .error(.transport))
        await vm.load()
        XCTAssertEqual(vm.state, .locked)
    }
}
