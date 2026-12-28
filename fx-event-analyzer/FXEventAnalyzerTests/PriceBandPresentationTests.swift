import XCTest
@testable import FXEventAnalyzer

/// 価格帯分析の表示ロジック(pips の計算・ポイント文・編集操作・見本データの形)。通信なし。
@MainActor
final class PriceBandPresentationTests: XCTestCase {
    private func level(
        _ kind: PriceBandKind, _ lower: Double, _ upper: Double, user: Bool = false, band: PriceBand? = nil
    ) -> PriceBandLevel {
        PriceBandLevel(
            id: "\(kind)-\(lower)-\(upper)", kind: kind, lower: lower, upper: upper,
            source: user ? .user : .estimated, band: band
        )
    }

    // MARK: - pips の計算

    func testPipSize() {
        XCTAssertEqual(PriceBandMath.pipSize(symbol: "USDJPY"), 0.01, accuracy: 1e-12)
        XCTAssertEqual(PriceBandMath.pipSize(symbol: "USD/JPY"), 0.01, accuracy: 1e-12)
        XCTAssertEqual(PriceBandMath.pipSize(symbol: "EURJPY"), 0.01, accuracy: 1e-12)
        XCTAssertEqual(PriceBandMath.pipSize(symbol: "EURUSD"), 0.0001, accuracy: 1e-12)
    }

    func testPipDistanceMatchesReferenceDesign() {
        let current = 152.52
        let resistance = level(.resistance, 152.70, 152.80)
        let support = level(.support, 152.30, 152.40)
        XCTAssertEqual(PriceBandMath.signedPips(level: resistance, currentPrice: current, symbol: "USDJPY"), 18.0, accuracy: 0.0001)
        XCTAssertEqual(PriceBandMath.signedPips(level: support, currentPrice: current, symbol: "USDJPY"), -12.0, accuracy: 0.0001)
    }

    func testPipDistanceForNonJpyPair() {
        let resistance = level(.resistance, 1.0870, 1.0880)
        XCTAssertEqual(PriceBandMath.signedPips(level: resistance, currentPrice: 1.0852, symbol: "EURUSD"), 18.0, accuracy: 0.0001)
    }

    func testPipDistanceInsideBandIsZero() {
        let inside = level(.support, 152.40, 152.60)
        XCTAssertEqual(PriceBandMath.signedPips(level: inside, currentPrice: 152.52, symbol: "USDJPY"), 0, accuracy: 0.0001)
    }

    func testFormatPips() {
        XCTAssertEqual(PriceBandMath.formatPips(18), "+18.0")
        XCTAssertEqual(PriceBandMath.formatPips(-12), "-12.0")
        XCTAssertEqual(PriceBandMath.formatPips(0), "0.0")
        XCTAssertEqual(PriceBandMath.formatPips(-0.04), "0.0")
        XCTAssertEqual(PriceBandMath.formatPips(17.96), "+18.0")
        XCTAssertEqual(PriceBandMath.formatPips(.nan), "—")
    }

    func testFormatPriceAndRange() {
        XCTAssertEqual(PriceBandMath.formatPrice(152.5, symbol: "USDJPY"), "152.50")
        XCTAssertEqual(PriceBandMath.formatPrice(1.0852, symbol: "EURUSD"), "1.0852")
        XCTAssertEqual(PriceBandMath.formatRange(lower: 152.70, upper: 152.80, symbol: "USDJPY"), "152.70–152.80")
    }

    // MARK: - 近い帯・ポイント文

    func testSummaryPicksNearestPerKindAndOverall() {
        let levels = [
            level(.resistance, 152.70, 152.80),
            level(.resistance, 153.20, 153.30),
            level(.support, 152.30, 152.40),
            level(.support, 151.90, 152.00)
        ]
        let summary = PriceBandSummary.make(levels: levels, currentPrice: 152.52, symbol: "USDJPY")
        XCTAssertEqual(try XCTUnwrap(summary.resistancePips), 18.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(summary.supportPips), -12.0, accuracy: 0.0001)
        XCTAssertEqual(summary.nearest?.kind, .support)
        XCTAssertEqual(summary.nearest?.lower ?? 0, 152.30, accuracy: 0.0001)
    }

    func testSummaryWithNoBands() {
        let summary = PriceBandSummary.make(levels: [], currentPrice: 152.52, symbol: "USDJPY")
        XCTAssertNil(summary.nearest)
        XCTAssertNil(summary.resistancePips)
        XCTAssertNil(summary.supportPips)
        XCTAssertEqual(PriceBandText.pointText(summary: summary, currentPrice: 152.52, symbol: "USDJPY"), PriceBandText.noBandPoint)
    }

    func testPointTextForNearestSupport() {
        let levels = [level(.resistance, 152.70, 152.80), level(.support, 152.30, 152.40)]
        let summary = PriceBandSummary.make(levels: levels, currentPrice: 152.52, symbol: "USDJPY")
        XCTAssertEqual(
            PriceBandText.pointText(summary: summary, currentPrice: 152.52, symbol: "USDJPY"),
            "152.30–152.40の支持帯が近く、これまでの反応が多い価格帯です。"
        )
    }

    func testPointTextWhenInsideBandAndUserBand() {
        let levels = [level(.resistance, 152.50, 152.60, user: true)]
        let summary = PriceBandSummary.make(levels: levels, currentPrice: 152.52, symbol: "USDJPY")
        let text = PriceBandText.pointText(summary: summary, currentPrice: 152.52, symbol: "USDJPY")
        XCTAssertTrue(text.contains("の中にあり"))
        XCTAssertTrue(text.contains("自分で引いた抵抗帯"))
    }

    func testPointTextIsNonAdvisory() {
        let levels = [level(.resistance, 152.70, 152.80), level(.support, 152.30, 152.40)]
        let summary = PriceBandSummary.make(levels: levels, currentPrice: 152.52, symbol: "USDJPY")
        let text = PriceBandText.pointText(summary: summary, currentPrice: 152.52, symbol: "USDJPY")
        for word in ["おすすめ", "買い", "売り", "上がる", "下がる", "可能性"] {
            XCTAssertFalse(text.contains(word), "助言・予測に見える語: \(word)")
        }
        XCTAssertTrue(PriceBandText.disclaimer.contains("将来を保証するものではありません"))
        XCTAssertTrue(PriceBandText.disclaimer.hasSuffix("(仮)"))
    }

    // MARK: - 根拠

    func testBasisDefaultsWhenNoData() {
        XCTAssertEqual(PriceBandText.basisLines(level: nil), PriceBandText.defaultBasis)
        let plain = level(.support, 152.30, 152.40)
        XCTAssertEqual(PriceBandText.basisLines(level: plain), PriceBandText.defaultBasis)
    }

    func testBasisFromTouches() {
        let band = PriceBand(
            kind: .support, lower: 152.30, upper: 152.40, touches: 6, highTouches: 1, lowTouches: 5,
            strength: .strong, timeframe: .m15, firstTime: nil, lastTime: nil, position: .below, proximityRank: 0
        )
        let lines = PriceBandText.basisLines(level: level(.support, 152.30, 152.40, band: band))
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], "過去に6回反応した価格帯(高値側1回・安値側5回)")
        XCTAssertTrue(lines[1].contains("強"))
    }

    func testBasisForUserBand() {
        let lines = PriceBandText.basisLines(level: level(.support, 152.30, 152.40, user: true))
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("自分で引いた"))
    }

    // MARK: - 利用者の帯の編集

    func testEditInputParse() {
        let parsed = PriceBandEditInput.parse(lower: " 152.30 ", upper: "152.40")
        XCTAssertEqual(parsed?.lower ?? 0, 152.30, accuracy: 0.0001)
        XCTAssertEqual(parsed?.upper ?? 0, 152.40, accuracy: 0.0001)
        XCTAssertNil(PriceBandEditInput.parse(lower: "abc", upper: "152.40"))
        XCTAssertNil(PriceBandEditInput.parse(lower: "0", upper: "152.40"))
        XCTAssertNil(PriceBandEditInput.parse(lower: "-1", upper: "152.40"))
        XCTAssertNil(PriceBandEditInput.parse(lower: "", upper: ""))
    }

    func testAddKeepsKindAndEditChangesKind() throws {
        let added = try UserPriceBandEditor.add([], lower: 152.30, upper: 152.40, kind: .support).get()
        XCTAssertEqual(added.first?.kind, .support)
        let id = try XCTUnwrap(added.first?.id)
        let edited = try UserPriceBandEditor.edit(added, id: id, lower: 152.90, upper: 152.80, kind: .resistance).get()
        XCTAssertEqual(edited.count, 1)
        XCTAssertEqual(edited[0].kind, .resistance)
        XCTAssertEqual(edited[0].lower, 152.80, accuracy: 0.0001, "上下が逆なら入れ替える")
        XCTAssertEqual(edited[0].upper, 152.90, accuracy: 0.0001)
    }

    func testEditUnknownIdAndInvalidPrice() throws {
        let added = try UserPriceBandEditor.add([], lower: 1, upper: 2, kind: .support).get()
        XCTAssertEqual(UserPriceBandEditor.edit(added, id: UUID(), lower: 1, upper: 2, kind: .support), .failure(.notFound))
        let id = added[0].id
        XCTAssertEqual(UserPriceBandEditor.edit(added, id: id, lower: -1, upper: 2, kind: .support), .failure(.invalidPrice))
    }

    func testUserBandEffectiveKind() {
        let above = UserPriceBand(lower: 153, upper: 154)
        let below = UserPriceBand(lower: 151, upper: 152)
        let inside = UserPriceBand(lower: 152, upper: 153)
        XCTAssertEqual(above.effectiveKind(currentPrice: 152.5), .resistance)
        XCTAssertEqual(below.effectiveKind(currentPrice: 152.5), .support)
        XCTAssertEqual(inside.effectiveKind(currentPrice: 152.5), .atPrice)
        XCTAssertEqual(UserPriceBand(lower: 153, upper: 154, kind: .support).effectiveKind(currentPrice: 152.5), .support)
    }

    func testUserBandDecodesOldDataWithoutKind() throws {
        let json = """
        {"id":"11111111-1111-1111-1111-111111111111","lower":1.0,"upper":2.0,"createdAt":0}
        """
        let decoded = try JSONDecoder().decode(UserPriceBand.self, from: Data(json.utf8))
        XCTAssertNil(decoded.kind)
        let roundTrip = try JSONDecoder().decode(
            UserPriceBand.self, from: JSONEncoder().encode(UserPriceBand(lower: 1, upper: 2, kind: .resistance))
        )
        XCTAssertEqual(roundTrip.kind, .resistance)
    }

    func testViewModelAddEditRemoveInSampleModeDoesNotPersist() async {
        let name = "PriceBandPresentationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = UserPriceBandStore(defaults: defaults)
        let viewModel = PriceBandViewModel(
            dataSource: SamplePriceBandDataSource(), initialTimeframe: .m15, userBandsSymbol: "sample-USDJPY",
            userBandStore: store, unsupportedTimeframes: [.weekly], persistsUserBands: false
        )
        XCTAssertTrue(viewModel.userBandsEnabled)
        XCTAssertNil(viewModel.addUserBand(lower: 152.60, upper: 152.65, kind: .resistance))
        let id = viewModel.userBands[0].id
        XCTAssertNil(viewModel.editUserBand(id: id, lower: 152.55, upper: 152.58, kind: .support))
        XCTAssertEqual(viewModel.userBands[0].kind, .support)
        XCTAssertEqual(store.load(symbol: "sample-USDJPY"), [], "見本の編集は保存しない")
        XCTAssertNil(viewModel.removeUserBand(id: id))
        XCTAssertTrue(viewModel.userBands.isEmpty)
    }

    func testViewModelPersistsAndReloadsKindInRealMode() {
        let name = "PriceBandPresentationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = UserPriceBandStore(defaults: defaults)
        let viewModel = PriceBandViewModel(dataSource: SamplePriceBandDataSource(), userBandsSymbol: "USDJPY", userBandStore: store)
        XCTAssertNil(viewModel.addUserBand(lower: 152.30, upper: 152.40, kind: .support))
        let reloaded = PriceBandViewModel(dataSource: SamplePriceBandDataSource(), userBandsSymbol: "USDJPY", userBandStore: store)
        XCTAssertEqual(reloaded.userBands.first?.kind, .support)
    }

    // MARK: - 時間足

    func testUnsupportedTimeframeShowsPreparingWithoutFetching() async {
        let source = MockPriceBandDataSource()
        let viewModel = PriceBandViewModel(
            dataSource: source, initialTimeframe: .daily, unsupportedTimeframes: [.daily, .weekly]
        )
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .preparing(.timeframeNotSupported))
        XCTAssertTrue(source.requested.isEmpty)
    }

    func testTimeframeLabels() {
        XCTAssertEqual(PriceBandTimeframe.allCases.map { $0.label }, ["日足", "週足", "分足"])
    }

    // MARK: - 見本データの形

    func testSampleDataShapeMatchesReferenceDesign() throws {
        XCTAssertEqual(PriceBandSampleData.closeOffsetsPips.count, PriceBandSampleData.candleCount)
        XCTAssertEqual(PriceBandSampleData.closeOffsetsPips.last, 0)
        let response = PriceBandSampleData.response(symbol: "USDJPY", timeframe: .m15)
        let result = PriceBandMapper.map(response, timeframe: .m15)
        guard case .snapshot(let snapshot) = result else { return XCTFail("見本が変換できない") }
        XCTAssertEqual(snapshot.currentPrice, 152.52, accuracy: 0.0001)
        XCTAssertEqual(snapshot.chart.candles.count, PriceBandSampleData.candleCount)
        XCTAssertEqual(snapshot.bands.count, 2)
        let resistance = try XCTUnwrap(snapshot.bands.first { $0.kind == .resistance })
        let support = try XCTUnwrap(snapshot.bands.first { $0.kind == .support })
        XCTAssertEqual(resistance.lower, 152.70, accuracy: 0.0001)
        XCTAssertEqual(resistance.upper, 152.80, accuracy: 0.0001)
        XCTAssertEqual(support.lower, 152.30, accuracy: 0.0001)
        XCTAssertEqual(support.upper, 152.40, accuracy: 0.0001)
        let levels = PriceBandLevel.levels(bands: snapshot.bands, userBands: [], currentPrice: snapshot.currentPrice)
        let summary = PriceBandSummary.make(levels: levels, currentPrice: snapshot.currentPrice, symbol: "USDJPY")
        XCTAssertEqual(try XCTUnwrap(summary.resistancePips), 18.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(summary.supportPips), -12.0, accuracy: 0.001)
    }

    func testSampleCandlesAreValidForAllPairs() {
        for symbol in StaticFXPairCatalog.seededSymbols {
            let candles = PriceBandSampleData.candles(symbol: symbol, timeframe: .m15)
            XCTAssertEqual(candles.count, PriceBandSampleData.candleCount)
            XCTAssertTrue(candles.allSatisfy { PriceBandChartShaper.isValid($0) }, symbol)
        }
    }

    func testSampleReleaseMarkerFallsInsideChart() async throws {
        let source = SamplePriceBandDataSource()
        let viewModel = PriceBandViewModel(dataSource: source, initialTimeframe: .m15)
        await viewModel.fetch()
        let snapshot = try XCTUnwrap(viewModel.state.snapshot)
        let event = try XCTUnwrap(viewModel.context?.events.first)
        XCTAssertEqual(PriceBandChartScale.markerIndex(time: event.releaseAt, candles: snapshot.chart.candles), PriceBandSampleData.releaseIndex)
        XCTAssertNil(PriceBandChartScale.markerIndex(time: PriceBandMockData.baseTime.addingTimeInterval(-3600), candles: snapshot.chart.candles))
    }

    // MARK: - 縦軸

    func testTicksUseNiceSteps() {
        let ticks = PriceBandChartScale.ticks(low: 152.18, high: 152.82, minStep: 0.01)
        XCTAssertEqual(ticks.count, 4)
        XCTAssertEqual(ticks[0], 152.2, accuracy: 0.00001)
        XCTAssertEqual(ticks[3], 152.8, accuracy: 0.00001)
        XCTAssertTrue(PriceBandChartScale.ticks(low: 1, high: 1).isEmpty)
    }

    func testDisplayRangeIncludesNearbyBandsButNotFarOnes() throws {
        let sample = PriceBandSampleData.candles(symbol: "USDJPY", timeframe: .m15)
        let chart = PriceBandChartShaper.shape(sample)
        let near = level(.resistance, 152.70, 152.80)
        let far = level(.resistance, 200, 201)
        let range = try XCTUnwrap(PriceBandChartScale.displayRange(candles: chart.candles, levels: [near, far]))
        XCTAssertGreaterThan(range.high, 152.80)
        XCTAssertLessThan(range.high, 160)
    }

    func testGeometryMapsPricesTopDown() {
        let geo = PriceBandChartGeometry(low: 100, high: 110, plotTop: 10, plotHeight: 100, plotWidth: 106, candleCount: 10)
        XCTAssertEqual(geo.y(110), 10, accuracy: 0.001)
        XCTAssertEqual(geo.y(100), 110, accuracy: 0.001)
        XCTAssertEqual(geo.y(105), 60, accuracy: 0.001)
        XCTAssertEqual(geo.y(500), 10, accuracy: 0.001)
    }

    func testNearEdgePrice() {
        let res = level(.resistance, 152.70, 152.80)
        let sup = level(.support, 152.30, 152.40)
        let at = level(.atPrice, 152.50, 152.60)
        XCTAssertEqual(PriceBandText.nearEdgePrice(level: res, currentPrice: 152.52), 152.70, accuracy: 0.0001)
        XCTAssertEqual(PriceBandText.nearEdgePrice(level: sup, currentPrice: 152.52), 152.40, accuracy: 0.0001)
        XCTAssertEqual(PriceBandText.nearEdgePrice(level: at, currentPrice: 152.52), 152.52, accuracy: 0.0001)
    }

    func testTimeAxisLabelsAndZoneAbbreviation() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let base = Date(timeIntervalSince1970: 946_857_600) // 2000-01-03 00:00 UTC = 09:00 JST
        let times = (0..<10).map { base.addingTimeInterval(Double($0) * 900) }
        let labels = PriceBandChartView.timeAxisLabels(times: times, intraday: true, timeZone: tokyo)
        XCTAssertEqual(labels.count, 4)
        XCTAssertEqual(labels.first?.text, "09:00")
        XCTAssertEqual(labels.last?.index, 9)
        XCTAssertEqual(PriceBandChartView.timeAxisLabels(times: times, intraday: false, timeZone: tokyo).first?.text, "1/3")
        XCTAssertTrue(PriceBandChartView.timeAxisLabels(times: [base], intraday: true, timeZone: tokyo).isEmpty)
        XCTAssertEqual(PriceBandText.timeZoneAbbreviation(tokyo), "JST")
    }
}
