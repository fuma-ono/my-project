import XCTest
@testable import FXEventAnalyzer

/// 価格帯分析(モックデータ限定の先行実装)。変換・整形・エラー分類・ViewModel の状態遷移。
/// 実価格・通信は使わない(固定の架空の値だけ)。
@MainActor
final class PriceBandTests: XCTestCase {
    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    private func candle(_ offset: Int, o: Double, h: Double, l: Double, c: Double) -> TechnicalCandle {
        TechnicalCandle(
            time: PriceBandMockData.baseTime.addingTimeInterval(Double(offset) * 86_400),
            open: o, high: h, low: l, close: c
        )
    }

    private func zone(_ kind: String, _ lower: Double, _ upper: Double, touches: Int? = 2, first: Date? = nil, last: Date? = nil) -> TechnicalKeyZone {
        TechnicalKeyZone(kind: kind, lower: lower, upper: upper, center: nil, touches: touches, highTouches: nil, lowTouches: nil, firstT: first, lastT: last)
    }

    private func response(candles: [TechnicalCandle], zones: [TechnicalKeyZone]?, meta: TechnicalMeta? = nil) -> TechnicalResponse {
        TechnicalResponse(data: TechnicalData(
            fxPairId: nil, symbol: "MOCK/DUMMY", timeframe: "1d", candles: candles,
            indicators: nil, keyZones: zones, meta: meta
        ))
    }

    private func snapshot(_ result: PriceBandMapResult, file: StaticString = #filePath, line: UInt = #line) -> PriceBandSnapshot? {
        guard case .snapshot(let value) = result else {
            XCTFail("snapshot ではない: \(result)", file: file, line: line)
            return nil
        }
        return value
    }

    // MARK: - 時間足

    func testTimeframeOptionsAreTheThreeCandidates() {
        XCTAssertEqual(PriceBandTimeframe.allCases, [.m15, .h1, .daily, .weekly])
        XCTAssertEqual(PriceBandTimeframe.initial, .daily)
        XCTAssertEqual(PriceBandTimeframe.daily.apiTimeframe, .d1)
        XCTAssertEqual(PriceBandTimeframe.m15.apiTimeframe, .m15)
        XCTAssertNil(PriceBandTimeframe.weekly.apiTimeframe, "週足は backend 未対応")
        XCTAssertFalse(PriceBandTimeframe.weekly.isSupportedByServer)
    }

    // MARK: - 強さ・種類

    func testStrengthFromTouches() {
        XCTAssertEqual(PriceBandStrength(touches: nil), .unknown, "欠けは 0 で埋めない")
        XCTAssertEqual(PriceBandStrength(touches: -1), .unknown)
        XCTAssertEqual(PriceBandStrength(touches: 2), .weak)
        XCTAssertEqual(PriceBandStrength(touches: 3), .weak)
        XCTAssertEqual(PriceBandStrength(touches: 4), .moderate)
        XCTAssertEqual(PriceBandStrength(touches: 5), .moderate)
        XCTAssertEqual(PriceBandStrength(touches: 6), .strong)
        XCTAssertLessThan(PriceBandStrength.weak, PriceBandStrength.strong)
    }

    func testKindParsing() {
        XCTAssertEqual(PriceBandKind(apiValue: "support"), .support)
        XCTAssertEqual(PriceBandKind(apiValue: "resistance"), .resistance)
        XCTAssertEqual(PriceBandKind(apiValue: "at_price"), .atPrice)
        XCTAssertNil(PriceBandKind(apiValue: "new_kind"))
    }

    // MARK: - デコード(既存型の再利用)

    func testExistingResponseDecodesAndMaps() throws {
        let json = """
        {
          "data": {
            "symbol": "MOCK/DUMMY",
            "timeframe": "1d",
            "candles": [
              { "t": "2000-01-03T00:00:00Z", "o": 1000, "h": 1010, "l": 995, "c": 1005 },
              { "t": "2000-01-04T00:00:00Z", "o": 1005, "h": 1015, "l": 1000, "c": 1010 },
              { "t": "2000-01-05T00:00:00Z", "o": 1010, "h": 1020, "l": 1005, "c": 1015 },
              { "t": "2000-01-06T00:00:00Z", "o": 1015, "h": 1025, "l": 1010, "c": 1020 },
              { "t": "2000-01-07T00:00:00Z", "o": 1020, "h": 1030, "l": 1015, "c": 1025 }
            ],
            "key_zones": [
              { "kind": "support", "lower": 990, "upper": 1000, "center": 995, "touches": 4, "first_t": "2000-01-03T00:00:00Z", "last_t": "2000-01-05T00:00:00Z" }
            ],
            "meta": { "has_gaps": true, "partial_last": true, "data_source": "MOCK" }
          }
        }
        """
        let decoded = try makeDecoder().decode(TechnicalResponse.self, from: json.data(using: .utf8)!)
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(decoded, timeframe: .daily)))
        XCTAssertEqual(value.bands.count, 1)
        XCTAssertEqual(value.bands[0].kind, .support)
        XCTAssertEqual(value.bands[0].position, .below)
        XCTAssertEqual(value.currentPrice, 1025, accuracy: 0.0001)
        XCTAssertTrue(value.hasGaps)
        XCTAssertTrue(value.partialLast)
        XCTAssertEqual(value.attribution, "価格データの提供元: MOCK")
        XCTAssertEqual(value.notes.count, 2)
    }

    // MARK: - 変換(key_zones → 価格帯)

    func testMapsMockResponseSortedByProximity() throws {
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(PriceBandMockData.response(), timeframe: .daily)))
        XCTAssertEqual(value.currentPrice, 1034.5, accuracy: 0.0001)
        XCTAssertEqual(value.bands.map { $0.kind }, [.atPrice, .support, .resistance])
        XCTAssertEqual(value.bands.map { $0.proximityRank }, [0, 1, 2])
        XCTAssertEqual(value.bands.map { $0.position }, [.containsCurrent, .below, .above])
        XCTAssertEqual(value.bands.map { $0.strength }, [.weak, .moderate, .strong])
        XCTAssertEqual(value.bands[0].timeframe, .daily)
        XCTAssertEqual(value.symbol, "MOCK/DUMMY")
        XCTAssertTrue(value.hasBands)
        XCTAssertEqual(value.skippedBandCount, 0)
    }

    func testZeroBandsIsStillSuccess() throws {
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(PriceBandMockData.response(includeBands: false), timeframe: .daily)))
        XCTAssertTrue(value.bands.isEmpty)
        XCTAssertFalse(value.hasBands)
        let nilZones = response(candles: PriceBandMockData.candles(count: 10), zones: nil)
        XCTAssertEqual(snapshot(PriceBandMapper.map(nilZones, timeframe: .daily))?.bands.count, 0)
    }

    func testInvalidZonesAreSkippedAndCounted() throws {
        let zones = [
            zone("new_kind", 1000, 1010),
            zone("support", 1010, 1000),
            zone("support", .nan, 1000),
            zone("support", 0, 10),
            zone("support", 1000, 1010),
            zone("support", 1000, 1010),
            zone("resistance", 1100, 1110)
        ]
        let source = response(candles: PriceBandMockData.candles(count: 10), zones: zones)
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(source, timeframe: .daily)))
        XCTAssertEqual(value.bands.count, 2)
        XCTAssertEqual(value.skippedBandCount, 5)
    }

    func testMissingTouchesStaysUnknown() throws {
        let source = response(candles: PriceBandMockData.candles(count: 10), zones: [zone("support", 1000, 1005, touches: nil)])
        let band = try XCTUnwrap(snapshot(PriceBandMapper.map(source, timeframe: .daily))?.bands.first)
        XCTAssertNil(band.touches)
        XCTAssertEqual(band.strength, .unknown)
    }

    func testPositionEdges() {
        XCTAssertEqual(PriceBandMapper.position(lower: 101, upper: 110, currentPrice: 100), .above)
        XCTAssertEqual(PriceBandMapper.position(lower: 90, upper: 99, currentPrice: 100), .below)
        XCTAssertEqual(PriceBandMapper.position(lower: 100, upper: 110, currentPrice: 100), .containsCurrent)
        XCTAssertEqual(PriceBandMapper.position(lower: 90, upper: 100, currentPrice: 100), .containsCurrent)
    }

    func testTiesInProximityAreOrderedByLowerEdge() throws {
        // 現在価格 1034.5 から、下の帯の上端(1024.5)と上の帯の下端(1044.5)がどちらも 10 離れている。
        let zones = [zone("resistance", 1044.5, 1050), zone("support", 1020, 1024.5)]
        let source = response(candles: PriceBandMockData.candles(count: 60), zones: zones)
        let bands = try XCTUnwrap(snapshot(PriceBandMapper.map(source, timeframe: .daily))?.bands)
        XCTAssertEqual(bands.map { $0.kind }, [.support, .resistance], "同じ近さは下端の低い順")
    }

    // MARK: - pips を持たない(L17)

    func testModelsExposeNoPips() {
        let value = snapshot(PriceBandMapper.map(PriceBandMockData.response(), timeframe: .daily))
        guard let value, let band = value.bands.first else { return XCTFail("モックの結果が空") }
        let names = Mirror(reflecting: value).children.compactMap { $0.label }
            + Mirror(reflecting: band).children.compactMap { $0.label }
            + Mirror(reflecting: value.chart).children.compactMap { $0.label }
        XCTAssertFalse(names.isEmpty)
        for name in names {
            XCTAssertFalse(name.lowercased().contains("pip"), "pips を持つ項目がある: \(name)")
            XCTAssertFalse(name.lowercased().contains("distance"), "距離の数値を持つ項目がある: \(name)")
        }
    }

    // MARK: - データ不足

    func testInsufficientData() {
        XCTAssertEqual(PriceBandMapper.map(PriceBandMockData.emptyResponse(), timeframe: .daily), .insufficient(.noCandles))
        let broken = [candle(0, o: 1, h: 0.5, l: 0.4, c: 1)]
        XCTAssertEqual(PriceBandMapper.map(response(candles: broken, zones: nil), timeframe: .daily), .insufficient(.noValidCandles))
        let few = PriceBandMockData.candles(count: 3)
        XCTAssertEqual(
            PriceBandMapper.map(response(candles: few, zones: nil), timeframe: .daily),
            .insufficient(.tooFewCandles(have: 3, need: PriceBandMapper.minimumCandles))
        )
    }

    // MARK: - 整形(検証・順序・重複)

    func testShapeDropsInvalidCandlesWithoutRepair() {
        let candles = [
            candle(0, o: 100, h: 110, l: 90, c: 105),
            candle(1, o: 100, h: 90, l: 110, c: 105),
            candle(2, o: 100, h: 110, l: 90, c: .infinity),
            candle(3, o: 0, h: 10, l: 0, c: 5),
            candle(4, o: 120, h: 110, l: 90, c: 105),
            candle(5, o: 100, h: 110, l: 90, c: 111)
        ]
        let chart = PriceBandChartShaper.shape(candles)
        XCTAssertEqual(chart.candles.count, 1)
        XCTAssertEqual(chart.droppedInvalidCount, 5)
        XCTAssertEqual(chart.inputCount, 6)
    }

    func testShapeSortsUnorderedInput() {
        let candles = [
            candle(2, o: 102, h: 103, l: 101, c: 102.5),
            candle(0, o: 100, h: 101, l: 99, c: 100.5),
            candle(1, o: 101, h: 102, l: 100, c: 101.5)
        ]
        let chart = PriceBandChartShaper.shape(candles)
        XCTAssertTrue(chart.wasReordered)
        XCTAssertEqual(chart.candles.map { $0.close }, [100.5, 101.5, 102.5])
        XCTAssertEqual(chart.lastClose, 102.5)
    }

    func testShapeKeepsLaterDuplicate() {
        let candles = [
            candle(0, o: 100, h: 101, l: 99, c: 100.5),
            candle(1, o: 101, h: 102, l: 100, c: 101.5),
            candle(1, o: 101, h: 103, l: 100, c: 102)
        ]
        let chart = PriceBandChartShaper.shape(candles)
        XCTAssertEqual(chart.candles.count, 2)
        XCTAssertEqual(chart.droppedDuplicateCount, 1)
        XCTAssertEqual(chart.candles[1].close, 102, "入力の後ろにあるものを採用")
        XCTAssertFalse(chart.wasReordered)
    }

    func testShapeEmptyInput() {
        let chart = PriceBandChartShaper.shape([])
        XCTAssertTrue(chart.candles.isEmpty)
        XCTAssertNil(chart.range)
        XCTAssertNil(chart.lastClose)
        XCTAssertEqual(chart.validCount, 0)
    }

    // MARK: - 間引き

    func testNoDecimationWithinLimit() {
        let chart = PriceBandChartShaper.shape(PriceBandMockData.candles(count: 60), maxCandles: 60)
        XCTAssertEqual(chart.candles.count, 60)
        XCTAssertFalse(chart.wasDecimated)
        XCTAssertTrue(chart.candles.allSatisfy { $0.sourceCount == 1 })
    }

    func testDecimationBoundsCountAndPreservesExtremes() {
        let source = PriceBandMockData.candles(count: 100)
        let chart = PriceBandChartShaper.shape(source, maxCandles: 30)
        XCTAssertLessThanOrEqual(chart.candles.count, 30)
        XCTAssertTrue(chart.wasDecimated)
        XCTAssertEqual(chart.candles.reduce(0) { $0 + $1.sourceCount }, 100)
        XCTAssertEqual(chart.candles.last?.close, source.last?.close, "最後の終値は変わらない")
        XCTAssertEqual(chart.candles.first?.open, source.first?.open)
        XCTAssertEqual(chart.candles.map { $0.high }.max(), source.map { $0.high }.max())
        XCTAssertEqual(chart.candles.map { $0.low }.min(), source.map { $0.low }.min())
        XCTAssertEqual(chart.lastClose, source.last?.close)
    }

    func testDecimationRemainderGoesToOldestBucket() {
        // 10 本を上限 4 → 束の大きさ 3、端数 1 が最も古い束。
        let chart = PriceBandChartShaper.shape(PriceBandMockData.candles(count: 10), maxCandles: 4)
        XCTAssertEqual(chart.candles.map { $0.sourceCount }, [1, 3, 3, 3])
    }

    func testDecimationLimitBelowOneIsTreatedAsOne() {
        let chart = PriceBandChartShaper.shape(PriceBandMockData.candles(count: 5), maxCandles: 0)
        XCTAssertEqual(chart.candles.count, 1)
        XCTAssertEqual(chart.candles[0].sourceCount, 5)
    }

    // MARK: - 正規化

    func testNormalizeWithPadding() throws {
        let chart = PriceBandChartShaper.shape([candle(0, o: 100, h: 110, l: 100, c: 105)])
        let range = try XCTUnwrap(chart.range)
        XCTAssertEqual(range.low, 100)
        XCTAssertEqual(range.high, 110)
        XCTAssertEqual(range.paddedLow, 99.5, accuracy: 0.0001)
        XCTAssertEqual(range.paddedHigh, 110.5, accuracy: 0.0001)
        XCTAssertEqual(range.normalize(105), 0.5, accuracy: 0.0001)
        XCTAssertEqual(range.normalize(0), 0)
        XCTAssertEqual(range.normalize(1_000), 1)
        XCTAssertEqual(range.normalize(.nan), 0.5)
    }

    func testFlatRangeStillHasSpan() throws {
        let chart = PriceBandChartShaper.shape([candle(0, o: 100, h: 100, l: 100, c: 100)])
        let range = try XCTUnwrap(chart.range)
        XCTAssertGreaterThan(range.paddedHigh, range.paddedLow)
        XCTAssertEqual(range.normalize(100), 0.5, accuracy: 0.0001)
    }

    func testVisibleBandsAreClampedAndOutOfRangeDropped() throws {
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(
            response(candles: PriceBandMockData.candles(count: 20), zones: [
                zone("support", 900, 1001),
                zone("resistance", 5000, 5100)
            ]),
            timeframe: .daily
        )))
        let visible = value.chart.visibleBands(value.bands)
        XCTAssertEqual(visible.count, 1, "範囲外の帯は含めない")
        XCTAssertEqual(visible[0].lower, 0, accuracy: 0.0001, "下は範囲に切り詰める")
        XCTAssertGreaterThan(visible[0].upper, 0)
        XCTAssertLessThan(visible[0].upper, 1)
        XCTAssertTrue(PriceBandChartData.empty.visibleBands(value.bands).isEmpty)
    }

    // MARK: - 帯と足の位置合わせ

    func testCandleIndexRangeForBand() throws {
        let base = PriceBandMockData.baseTime
        let day: TimeInterval = 86_400
        let source = response(candles: PriceBandMockData.candles(count: 10), zones: [
            zone("support", 1000, 1010, first: base.addingTimeInterval(2 * day), last: base.addingTimeInterval(5 * day)),
            zone("support", 1001, 1011, first: base.addingTimeInterval(-3 * day), last: base.addingTimeInterval(4 * day)),
            zone("support", 1002, 1012, first: base.addingTimeInterval(-3 * day), last: base.addingTimeInterval(-1 * day)),
            zone("support", 1003, 1013)
        ])
        let value = try XCTUnwrap(snapshot(PriceBandMapper.map(source, timeframe: .daily)))
        func band(_ lower: Double) throws -> PriceBand {
            try XCTUnwrap(value.bands.first { $0.lower == lower })
        }
        let inside = try band(1000)
        let startsBefore = try band(1001)
        let endsBefore = try band(1002)
        let noTimes = try band(1003)
        XCTAssertEqual(value.chart.candleIndexRange(for: inside), 2...5)
        XCTAssertEqual(value.chart.candleIndexRange(for: startsBefore), 0...4, "開始が足より前なら先頭から")
        XCTAssertNil(value.chart.candleIndexRange(for: endsBefore), "全足より前で終わる帯")
        XCTAssertNil(value.chart.candleIndexRange(for: noTimes), "時刻が無い帯")
    }

    // MARK: - エラー分類

    func testClassifierRightsGateAndFeatureOff() {
        let rights = APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403)
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: rights), .rightsGate)
        let off = APIError.server(code: .notFound, message: "", httpStatus: 404)
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: off), .featureOff)
    }

    func testClassifierOtherServerCodes() {
        func state(_ code: APIErrorCode, _ status: Int) -> PriceBandState {
            PriceBandErrorClassifier.state(forError: APIError.server(code: code, message: "", httpStatus: status))
        }
        XCTAssertEqual(state(.fxPairNotFound, 404), .error(.pairNotFound))
        XCTAssertEqual(state(.validationError, 422), .error(.invalidRequest))
        XCTAssertEqual(state(.rateLimited, 429), .error(.rateLimited))
        XCTAssertEqual(state(.internalError, 500), .error(.serverUnavailable))
        XCTAssertEqual(state(.serviceUnavailable, 503), .error(.serverUnavailable))
        XCTAssertEqual(state(.forbidden, 403), .error(.accessDenied), "権利ゲートとは別の 403")
        XCTAssertEqual(state(.unauthorized, 401), .error(.accessDenied))
        XCTAssertEqual(state(.featureNotEntitled, 403), .error(.accessDenied))
        XCTAssertEqual(state(.subscriptionRequired, 402), .error(.accessDenied))
        XCTAssertEqual(state(.planLimitExceeded, 403), .error(.accessDenied))
        XCTAssertEqual(state(.conflict, 409), .error(.unexpected))
    }

    func testClassifierClientSideErrors() {
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: APIError.notConfigured), .error(.notConfigured))
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: APIError.transport("offline")), .error(.network))
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: APIError.decoding("x")), .error(.decoding))
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: APIError.unexpectedStatus(418)), .error(.unexpected))
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: URLError(.timedOut)), .error(.unexpected))
    }

    func testClassifierUnwrapsReasonError() {
        let inner = APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403)
        let wrapped = APIErrorWithReason(underlying: inner, reason: "x", writeMode: nil)
        XCTAssertEqual(PriceBandErrorClassifier.state(forError: wrapped), .rightsGate)
    }

    // MARK: - ViewModel

    func testInitialStateIsPreparing() {
        let viewModel = PriceBandViewModel(dataSource: MockPriceBandDataSource())
        XCTAssertEqual(viewModel.state, .preparing(.notLoaded))
        XCTAssertEqual(viewModel.selectedTimeframe, .daily)
        XCTAssertEqual(viewModel.timeframeOptions, [.m15, .h1, .daily, .weekly])
    }

    func testFetchSuccess() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertEqual(source.requested, [.d1])
        XCTAssertEqual(viewModel.state.snapshot?.bands.count, 3)
        XCTAssertTrue(viewModel.state.isLoaded)
    }

    func testFetchSuccessWithZeroBands() async {
        let source = MockPriceBandDataSource()
        source.results[.d1] = .success(PriceBandMockData.response(includeBands: false))
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertTrue(viewModel.state.isLoaded)
        XCTAssertEqual(viewModel.state.snapshot?.bands.count, 0)
    }

    func testFetchEmptyIsInsufficientData() async {
        let source = MockPriceBandDataSource()
        source.results[.d1] = .success(PriceBandMockData.emptyResponse())
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .insufficientData(.noCandles))
        XCTAssertNil(viewModel.state.snapshot)
    }

    func testFetchRightsGateHasNoPrices() async {
        let source = MockPriceBandDataSource()
        source.results[.d1] = .failure(APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403))
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .rightsGate)
        XCTAssertNil(viewModel.state.snapshot, "権利ゲートでは価格を持たない")
    }

    func testFetchFeatureOff() async {
        let source = MockPriceBandDataSource()
        source.results[.d1] = .failure(APIError.server(code: .notFound, message: "", httpStatus: 404))
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .featureOff)
    }

    func testFetchValidationError() async {
        let source = MockPriceBandDataSource()
        source.results[.d1] = .failure(APIError.server(code: .validationError, message: "", httpStatus: 422))
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .error(.invalidRequest))
    }

    func testFailureAfterSuccessReplacesPrices() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertTrue(viewModel.state.isLoaded)
        source.results[.d1] = .failure(APIError.transport("offline"))
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .error(.network))
        XCTAssertNil(viewModel.state.snapshot, "失敗したら古い価格を残さない")
    }

    func testSelectTimeframeLoadsThatTimeframe() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        viewModel.select(.m15)
        XCTAssertEqual(viewModel.selectedTimeframe, .m15)
        XCTAssertEqual(viewModel.state, .loading)
        await viewModel.loadTask?.value
        XCTAssertEqual(source.requested, [.m15])
        XCTAssertEqual(viewModel.state.snapshot?.timeframe, .m15)
    }

    func testSelectSameTimeframeDoesNothing() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        viewModel.select(.daily)
        XCTAssertEqual(viewModel.state, .preparing(.notLoaded))
        XCTAssertNil(viewModel.loadTask)
        XCTAssertTrue(source.requested.isEmpty)
    }

    func testWeeklyIsPreparingWithoutRequest() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        viewModel.select(.weekly)
        XCTAssertEqual(viewModel.state, .preparing(.timeframeNotSupported))
        await viewModel.loadTask?.value
        XCTAssertEqual(viewModel.state, .preparing(.timeframeNotSupported))
        XCTAssertTrue(source.requested.isEmpty, "週足は通信しない")
    }

    func testWeeklyAfterLoadedClearsPrices() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source)
        await viewModel.fetch()
        XCTAssertTrue(viewModel.state.isLoaded)
        viewModel.select(.weekly)
        XCTAssertNil(viewModel.state.snapshot)
    }

    func testStaleResultIsDiscardedWhenTimeframeChanges() async {
        let gated = GatedPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: gated)
        viewModel.load() // 日足: 止まった状態で待つ
        await gated.waitUntilWaiting(count: 1)
        XCTAssertEqual(gated.waitingCount, 1)
        let firstTask = viewModel.loadTask

        viewModel.select(.m15) // 15 分足に切り替え(日足は取り消し)
        await viewModel.loadTask?.value
        XCTAssertEqual(viewModel.state.snapshot?.timeframe, .m15)

        gated.release() // 古い日足の応答が遅れて届く
        await firstTask?.value
        XCTAssertEqual(viewModel.state.snapshot?.timeframe, .m15, "古い結果は捨てる")
    }

    func testReloadSameTimeframeDiscardsOlderResult() async {
        let gated = GatedPriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: gated)
        viewModel.load()
        await gated.waitUntilWaiting(count: 1)
        let firstTask = viewModel.loadTask
        viewModel.select(.m15)
        viewModel.select(.daily) // 日足に戻る: 最初の日足の応答は別世代
        await gated.waitUntilWaiting(count: 2)
        gated.release()
        await firstTask?.value
        await viewModel.loadTask?.value
        // どちらの日足が届いても、最終的に日足の成功になる。取り消した側が状態を上書きしていないこと。
        XCTAssertEqual(viewModel.selectedTimeframe, .daily)
        XCTAssertNotNil(viewModel.state.snapshot)
        XCTAssertEqual(viewModel.state.snapshot?.timeframe, .daily)
    }

    func testChartCandleLimitIsPassedToShaper() async {
        let viewModel = PriceBandViewModel(dataSource: MockPriceBandDataSource(), maxChartCandles: 20)
        await viewModel.fetch()
        XCTAssertLessThanOrEqual(viewModel.state.snapshot?.chart.candles.count ?? Int.max, 20)
    }

    // MARK: - モックデータが架空と分かる

    func testMockDataIsObviouslyFictional() {
        XCTAssertTrue(PriceBandMockData.symbol.contains("MOCK"))
        XCTAssertTrue(PriceBandMockData.dataSourceLabel.contains("架空"))
        let response = PriceBandMockData.response()
        XCTAssertEqual(response.data.meta?.dataSource, PriceBandMockData.dataSourceLabel)
        XCTAssertLessThan(response.data.candles[0].time, Date(timeIntervalSince1970: 1_000_000_000), "2001 年より前の架空の日付")
        XCTAssertEqual(response.data.candles.count, 60)
        XCTAssertTrue(response.data.candles.allSatisfy { PriceBandChartShaper.isValid($0) })
    }
}

/// 日足の取得だけ、`release()` まで止める(古い結果の破棄のテスト用)。15 分足はすぐ返す。
private final class GatedPriceBandDataSource: PriceBandDataSource, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []

    var waitingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }

    /// 止まっている取得が `count` 件になるまで待つ(最大およそ 5 秒)。
    func waitUntilWaiting(count: Int) async {
        for _ in 0..<500 where waitingCount < count {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func release() {
        lock.lock()
        let pending = continuations
        continuations = []
        lock.unlock()
        for continuation in pending { continuation.resume() }
    }

    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse {
        if timeframe == .d1 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                continuations.append(continuation)
                lock.unlock()
            }
        }
        return PriceBandMockData.response(timeframe: timeframe)
    }
}
