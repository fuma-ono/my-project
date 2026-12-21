import XCTest
@testable import FXEventAnalyzer

/// チャート上の直接操作の純ロジック(丸め・ドラッグの計算・範囲内への制限・順序と重なり)。通信・描画なし。
final class PriceBandDragMathTests: XCTestCase {
    private let jpy = "USDJPY"
    private let eur = "EURUSD"
    private let bounds = PriceBandSpan(lower: 150.00, upper: 155.00)

    private func span(_ lower: Double, _ upper: Double) -> PriceBandSpan { PriceBandSpan(lower: lower, upper: upper) }

    private func assertSpan(_ actual: PriceBandSpan, _ lower: Double, _ upper: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.lower, lower, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(actual.upper, upper, accuracy: 0.000001, file: file, line: line)
    }

    // MARK: - 丸め

    func testSnapJPYToHundredth() {
        XCTAssertEqual(PriceBandDragMath.snap(152.5249, symbol: jpy), 152.52, accuracy: 0.0000001)
        XCTAssertEqual(PriceBandDragMath.snap(152.526, symbol: jpy), 152.53, accuracy: 0.0000001)
    }

    func testSnapNonJPYToTenThousandth() {
        XCTAssertEqual(PriceBandDragMath.snap(1.08524, symbol: eur), 1.0852, accuracy: 0.000000001)
        XCTAssertEqual(PriceBandDragMath.snap(1.08526, symbol: eur), 1.0853, accuracy: 0.000000001)
    }

    func testSnapKeepsNonFiniteAsIs() {
        XCTAssertTrue(PriceBandDragMath.snap(.nan, symbol: jpy).isNaN)
    }

    func testRoundDownAndUp() {
        XCTAssertEqual(PriceBandDragMath.roundDown(152.529, symbol: jpy), 152.52, accuracy: 0.0000001)
        XCTAssertEqual(PriceBandDragMath.roundUp(152.521, symbol: jpy), 152.53, accuracy: 0.0000001)
        XCTAssertEqual(PriceBandDragMath.roundDown(152.52, symbol: jpy), 152.52, accuracy: 0.0000001)
    }

    // MARK: - ドラッグ量 → 価格

    func testPriceDeltaUpwardDragRaisesPrice() {
        // 高さ 100 点で 10 の範囲。上へ 20 点 = +2.0。
        XCTAssertEqual(PriceBandDragMath.priceDelta(translationY: -20, plotHeight: 100, low: 100, high: 110), 2.0, accuracy: 0.0001)
        XCTAssertEqual(PriceBandDragMath.priceDelta(translationY: 10, plotHeight: 100, low: 100, high: 110), -1.0, accuracy: 0.0001)
    }

    func testPriceDeltaInvalidInputsAreZero() {
        XCTAssertEqual(PriceBandDragMath.priceDelta(translationY: 5, plotHeight: 0, low: 100, high: 110), 0)
        XCTAssertEqual(PriceBandDragMath.priceDelta(translationY: 5, plotHeight: 100, low: 110, high: 110), 0)
        XCTAssertEqual(PriceBandDragMath.priceDelta(translationY: .nan, plotHeight: 100, low: 100, high: 110), 0)
    }

    // MARK: - 移動(本体)

    func testBodyMoveKeepsWidthAndSnaps() {
        let result = PriceBandDragMath.apply(
            handle: .body, start: span(152.00, 152.20), deltaPrice: 0.5049, symbol: jpy, bounds: bounds
        )
        assertSpan(result, 152.50, 152.70)
    }

    func testBodyMoveClampsAtTopAndBottomOfChart() {
        let up = PriceBandDragMath.apply(handle: .body, start: span(154.50, 154.80), deltaPrice: 5, symbol: jpy, bounds: bounds)
        assertSpan(up, 154.70, 155.00)
        let down = PriceBandDragMath.apply(handle: .body, start: span(150.20, 150.40), deltaPrice: -5, symbol: jpy, bounds: bounds)
        assertSpan(down, 150.00, 150.20)
    }

    // MARK: - リサイズ(端)

    func testUpperEdgeResizesAndSnaps() {
        let result = PriceBandDragMath.apply(handle: .upperEdge, start: span(152.00, 152.20), deltaPrice: 0.1234, symbol: jpy, bounds: bounds)
        assertSpan(result, 152.00, 152.32)
    }

    func testLowerEdgeResizesAndSnaps() {
        let result = PriceBandDragMath.apply(handle: .lowerEdge, start: span(152.00, 152.20), deltaPrice: -0.1234, symbol: jpy, bounds: bounds)
        assertSpan(result, 151.88, 152.20)
    }

    func testUpperEdgeCannotCrossLowerEdge() {
        let result = PriceBandDragMath.apply(handle: .upperEdge, start: span(152.00, 152.20), deltaPrice: -3, symbol: jpy, bounds: bounds)
        assertSpan(result, 152.00, 152.01)
        XCTAssertLessThan(result.lower, result.upper)
    }

    func testLowerEdgeCannotCrossUpperEdge() {
        let result = PriceBandDragMath.apply(handle: .lowerEdge, start: span(152.00, 152.20), deltaPrice: 3, symbol: jpy, bounds: bounds)
        assertSpan(result, 152.19, 152.20)
        XCTAssertLessThan(result.lower, result.upper)
    }

    func testMinimumWidthIsOnePipForNonJPY() {
        let result = PriceBandDragMath.apply(
            handle: .upperEdge, start: span(1.0800, 1.0820), deltaPrice: -1, symbol: eur, bounds: span(1.07, 1.10)
        )
        assertSpan(result, 1.0800, 1.0801)
    }

    func testEdgesClampToChartBounds() {
        let up = PriceBandDragMath.apply(handle: .upperEdge, start: span(154.00, 154.50), deltaPrice: 10, symbol: jpy, bounds: bounds)
        assertSpan(up, 154.00, 155.00)
        let down = PriceBandDragMath.apply(handle: .lowerEdge, start: span(150.50, 151.00), deltaPrice: -10, symbol: jpy, bounds: bounds)
        assertSpan(down, 150.00, 151.00)
    }

    func testNonFiniteDeltaLeavesBandUnchanged() {
        let start = span(152.00, 152.20)
        XCTAssertEqual(PriceBandDragMath.apply(handle: .body, start: start, deltaPrice: .infinity, symbol: jpy, bounds: bounds), start)
    }

    // MARK: - 順序・重なり

    func testBodyStopsAtNeighborAbove() {
        let others = [span(152.50, 152.70)]
        let result = PriceBandDragMath.apply(
            handle: .body, start: span(152.00, 152.20), deltaPrice: 1, symbol: jpy, bounds: bounds, others: others
        )
        assertSpan(result, 152.30, 152.50)
        XCTAssertFalse(PriceBandDragMath.overlaps(result, others[0]))
    }

    func testBodyStopsAtNeighborBelow() {
        let others = [span(151.50, 151.70)]
        let result = PriceBandDragMath.apply(
            handle: .body, start: span(152.00, 152.20), deltaPrice: -1, symbol: jpy, bounds: bounds, others: others
        )
        assertSpan(result, 151.70, 151.90)
        XCTAssertFalse(PriceBandDragMath.overlaps(result, others[0]))
    }

    func testEdgesStopAtNeighbors() {
        let others = [span(152.50, 152.70), span(151.00, 151.30)]
        let up = PriceBandDragMath.apply(handle: .upperEdge, start: span(152.00, 152.20), deltaPrice: 2, symbol: jpy, bounds: bounds, others: others)
        assertSpan(up, 152.00, 152.50)
        let down = PriceBandDragMath.apply(handle: .lowerEdge, start: span(152.00, 152.20), deltaPrice: -2, symbol: jpy, bounds: bounds, others: others)
        assertSpan(down, 151.30, 152.20)
    }

    func testAlreadyOverlappingNeighborIsIgnored() {
        // 開始時に重なっている帯は、動かす妨げにしない(動けなくなるのを避ける)。
        let others = [span(152.10, 152.40)]
        let result = PriceBandDragMath.apply(
            handle: .body, start: span(152.00, 152.20), deltaPrice: 0.5, symbol: jpy, bounds: bounds, others: others
        )
        assertSpan(result, 152.50, 152.70)
    }

    func testOverlapsTreatsTouchingEdgesAsNotOverlapping() {
        XCTAssertFalse(PriceBandDragMath.overlaps(span(1, 2), span(2, 3)))
        XCTAssertTrue(PriceBandDragMath.overlaps(span(1, 2.5), span(2, 3)))
        XCTAssertTrue(PriceBandDragMath.overlaps(span(2, 3), span(1, 2.5)))
        XCTAssertFalse(PriceBandDragMath.overlaps(span(1, 2), span(3, 4)))
    }

    func testResultAlwaysKeepsLowerBelowUpper() {
        let deltas: [Double] = [-4, -1, -0.37, 0, 0.02, 0.5, 3, 9]
        for handle in [PriceBandDragHandle.upperEdge, .lowerEdge, .body] {
            for delta in deltas {
                let result = PriceBandDragMath.apply(handle: handle, start: span(152.00, 152.20), deltaPrice: delta, symbol: jpy, bounds: bounds)
                XCTAssertLessThan(result.lower, result.upper, "handle \(handle) delta \(delta)")
                XCTAssertGreaterThanOrEqual(result.lower, bounds.lower - 0.000001)
                XCTAssertLessThanOrEqual(result.upper, bounds.upper + 0.000001)
            }
        }
    }

    // MARK: - つかむ位置

    func testHandleHitTesting() {
        // 帯は y 40...80。
        XCTAssertEqual(PriceBandDragMath.handle(atY: 60, bandTopY: 40, bandBottomY: 80), .body)
        XCTAssertEqual(PriceBandDragMath.handle(atY: 42, bandTopY: 40, bandBottomY: 80), .upperEdge)
        XCTAssertEqual(PriceBandDragMath.handle(atY: 36, bandTopY: 40, bandBottomY: 80), .upperEdge)
        XCTAssertEqual(PriceBandDragMath.handle(atY: 83, bandTopY: 40, bandBottomY: 80), .lowerEdge)
        XCTAssertNil(PriceBandDragMath.handle(atY: 20, bandTopY: 40, bandBottomY: 80))
        XCTAssertNil(PriceBandDragMath.handle(atY: 100, bandTopY: 40, bandBottomY: 80))
    }

    func testHandleOnThinBandSplitsAtCenter() {
        XCTAssertEqual(PriceBandDragMath.handle(atY: 50, bandTopY: 50, bandBottomY: 54), .upperEdge)
        XCTAssertEqual(PriceBandDragMath.handle(atY: 54, bandTopY: 50, bandBottomY: 54), .lowerEdge)
    }

    // MARK: - 読み上げ・文言

    func testBandAccessibilityLabelIncludesRangeAndDistance() {
        let level = PriceBandLevel(id: "r", kind: .resistance, lower: 152.70, upper: 152.80, source: .estimated, band: nil)
        let text = PriceBandText.bandAccessibilityLabel(level: level, currentPrice: 152.52, symbol: jpy)
        XCTAssertTrue(text.contains("抵抗帯"))
        XCTAssertTrue(text.contains("152.70–152.80"))
        XCTAssertTrue(text.contains("+18.0"))
    }

    func testUserBandAccessibilityLabelNamesUserBand() {
        let level = PriceBandLevel(id: "u", kind: .support, lower: 152.20, upper: 152.30, source: .user, band: nil)
        let text = PriceBandText.bandAccessibilityLabel(level: level, currentPrice: 152.52, symbol: jpy)
        XCTAssertTrue(text.contains("自分の帯"))
        XCTAssertTrue(text.contains("-22.0"))
    }

    func testBandAccessibilityLabelForBandContainingPrice() {
        let level = PriceBandLevel(id: "a", kind: .atPrice, lower: 152.50, upper: 152.55, source: .estimated, band: nil)
        XCTAssertTrue(PriceBandText.bandAccessibilityLabel(level: level, currentPrice: 152.52, symbol: jpy).contains("現在価格を含みます"))
    }

    func testChartAccessibilityLabelCountsBands() {
        let est = PriceBandLevel(id: "e", kind: .support, lower: 1, upper: 2, source: .estimated, band: nil)
        let user = PriceBandLevel(id: "u", kind: .support, lower: 1, upper: 2, source: .user, band: nil)
        let text = PriceBandText.chartAccessibilityLabel(
            symbolName: "USD/JPY", timeframeLabel: "15分", currentPrice: 152.52, symbol: jpy, levels: [est, est, user]
        )
        XCTAssertTrue(text.contains("USD/JPY 15分"))
        XCTAssertTrue(text.contains("152.52"))
        XCTAssertTrue(text.contains("推定の価格帯 2本"))
        XCTAssertTrue(text.contains("自分の帯 1本"))
    }

    func testTimeframePreparingText() {
        XCTAssertEqual(PriceBandText.timeframePreparing("日足"), "日足は準備中です(データなし)")
    }

    // MARK: - 時間足

    func testTimeframeOptionsOrderAndSupport() {
        XCTAssertEqual(PriceBandTimeframe.allCases.map { $0.label }, ["15分", "1時間", "日足", "週足"])
        XCTAssertEqual(PriceBandTimeframe.h1.apiTimeframe, .h1)
        XCTAssertTrue(PriceBandTimeframe.h1.isSupportedByServer)
    }

    @MainActor
    func testSampleModeDailyAndWeeklyArePreparingWithoutData() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(
            dataSource: source, initialTimeframe: .m15, unsupportedTimeframes: [.daily, .weekly]
        )
        viewModel.select(.daily)
        await viewModel.loadTask?.value
        XCTAssertEqual(viewModel.state, .preparing(.timeframeNotSupported))
        viewModel.select(.weekly)
        await viewModel.loadTask?.value
        XCTAssertEqual(viewModel.state, .preparing(.timeframeNotSupported))
        XCTAssertTrue(source.requested.isEmpty)
    }

    // MARK: - ドラッグ結果の保存(利用者の帯は端末内のみ)

    @MainActor
    func testResizeUserBandFromDragResultIsLocalOnly() {
        let name = "PriceBandDragMathTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = UserPriceBandStore(defaults: defaults)
        let viewModel = PriceBandViewModel(
            dataSource: SamplePriceBandDataSource(), initialTimeframe: .m15, userBandsSymbol: "sample-USDJPY",
            userBandStore: store, unsupportedTimeframes: [.daily, .weekly], persistsUserBands: false,
            initialUserBands: PriceBandSampleData.demoUserBands(symbol: "USDJPY")
        )
        let band = viewModel.userBands[0]
        let moved = PriceBandDragMath.apply(
            handle: .body, start: PriceBandSpan(lower: band.lower, upper: band.upper), deltaPrice: 0.10,
            symbol: "USDJPY", bounds: PriceBandSpan(lower: 150, upper: 155)
        )
        XCTAssertNil(viewModel.resizeUserBand(id: band.id, lower: moved.lower, upper: moved.upper))
        XCTAssertEqual(viewModel.userBands[0].lower, band.lower + 0.10, accuracy: 0.0000001)
        XCTAssertEqual(viewModel.userBands[0].width, band.width, accuracy: 0.0000001)
        XCTAssertTrue(store.load(symbol: "sample-USDJPY").isEmpty, "見本表示の編集は保存しない")
    }
}
