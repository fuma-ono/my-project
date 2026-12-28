import XCTest
@testable import FXEventAnalyzer

/// 価格帯分析の実データ経路(`GET /price-bands`)と、利用者の帯(端末内だけの編集)。
/// 通信はしない(固定の架空の JSON・MockAPIClient)。
@MainActor
final class PriceBandRealTests: XCTestCase {
    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    private func makeDefaults() -> UserDefaults {
        let name = "PriceBandRealTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// 6 本の足(2000 年の架空の日付・架空の価格)+ 帯 1 本 + 発表 1 件。
    private let sampleJSON = """
    {
      "data": {
        "fx_pair_id": "00000000-0000-0000-0000-000000000001",
        "symbol": "TESTPR",
        "timeframe": "15m",
        "as_of": "2000-01-03T01:40:00Z",
        "candles": [
          { "t": "2000-01-03T00:00:00Z", "o": 100, "h": 101, "l": 99, "c": 100 },
          { "t": "2000-01-03T00:15:00Z", "o": 100, "h": 102, "l": 99.5, "c": 101 },
          { "t": "2000-01-03T00:30:00Z", "o": 101, "h": 103, "l": 100, "c": 102 },
          { "t": "2000-01-03T00:45:00Z", "o": 102, "h": 103, "l": 100.5, "c": 101 },
          { "t": "2000-01-03T01:00:00Z", "o": 101, "h": 102, "l": 99.8, "c": 100.5 },
          { "t": "2000-01-03T01:15:00Z", "o": 100.5, "h": 101.5, "l": 99.7, "c": 100.2 }
        ],
        "events": [
          { "event_id": "e1", "release_at": "2000-01-03T00:30:00Z", "importance": "HIGH", "name": "TEST", "currency": "USD",
            "window_from": "2000-01-02T22:30:00Z", "window_to": "2000-01-03T02:30:00Z" }
        ],
        "bands": [
          { "kind": "support", "origin": "estimated", "lower": 99, "upper": 99.8, "center": 99.4, "touches": 4,
            "high_touches": 0, "low_touches": 4, "event_touches": 1, "bar_touches": 3, "score": 6,
            "first_t": "2000-01-03T00:00:00Z", "last_t": "2000-01-03T01:15:00Z" }
        ],
        "meta": {
          "provenance": { "method": "swing_cluster_event_weighted_v1", "llm_used": false, "data_source": "TEST_SOURCE" },
          "bar_count": 6, "source_row_cap_hit": false, "last_bar_t": "2000-01-03T01:15:00Z",
          "missing_reasons": ["NO_EVENTS_IN_RANGE", "HAS_GAPS", "SOME_FUTURE_CODE"]
        }
      }
    }
    """

    private func decodeSample() throws -> PriceBandsResponse {
        try makeDecoder().decode(PriceBandsResponse.self, from: sampleJSON.data(using: .utf8)!)
    }

    // MARK: - 応答 → 既存の変換層

    func testDecodeAndConvertToTechnicalResponse() throws {
        let response = try decodeSample()
        XCTAssertEqual(response.data.candles.count, 6)
        XCTAssertEqual(response.data.bands?.first?.eventTouches, 1)
        let technical = response.asTechnicalResponse()
        XCTAssertEqual(technical.data.keyZones?.count, 1)
        XCTAssertEqual(technical.data.keyZones?.first?.kind, "support")
        XCTAssertEqual(technical.data.meta?.dataSource, "TEST_SOURCE")
        XCTAssertEqual(technical.data.meta?.hasGaps, true)
        guard case .snapshot(let snapshot) = PriceBandMapper.map(technical, timeframe: .m15) else {
            return XCTFail("snapshot ではない")
        }
        XCTAssertEqual(snapshot.bands.count, 1)
        XCTAssertEqual(snapshot.bands[0].position, .below)
        XCTAssertEqual(snapshot.bands[0].strength, .moderate)
        XCTAssertEqual(snapshot.currentPrice, 100.2, accuracy: 0.0001)
        XCTAssertTrue(snapshot.hasGaps)
    }

    func testDecodeToleratesMissingOptionalSections() throws {
        let json = #"{"data":{"candles":[]}}"#
        let response = try makeDecoder().decode(PriceBandsResponse.self, from: json.data(using: .utf8)!)
        XCTAssertNil(response.data.bands)
        XCTAssertEqual(response.context.missingReasons, [])
        XCTAssertEqual(PriceBandMapper.map(response.asTechnicalResponse(), timeframe: .m15), .insufficient(.noCandles))
    }

    func testContextKeepsEventsAndKnownMessagesOnly() throws {
        let context = try decodeSample().context
        XCTAssertEqual(context.method, "swing_cluster_event_weighted_v1")
        XCTAssertEqual(context.llmUsed, false)
        XCTAssertEqual(context.events.count, 1)
        XCTAssertEqual(context.events.first?.eventId, "e1")
        XCTAssertEqual(context.missingReasons.count, 3)
        XCTAssertEqual(context.messages.count, 2, "知らないコードは出さない")
        XCTAssertNotNil(PriceBandContext.message(forMissingReason: "STALE_DATA"))
        XCTAssertNil(PriceBandContext.message(forMissingReason: "SOME_FUTURE_CODE"))
    }

    // MARK: - 過去の反応履歴

    func testDecodeReactionHistoryIsOptionalAndDropsUnknownKinds() throws {
        let absent = try makeDecoder().decode(PriceBandsResponse.self, from: #"{"data":{"candles":[]}}"#.data(using: .utf8)!)
        XCTAssertTrue(absent.context.reactionHistory.isEmpty)
        let json = """
        {"data":{"candles":[],"reaction_history":[
          {"date":"2000-01-03T00:30:00Z","kind":"SUPPORT_BOUNCE","pips":42},
          {"date":"2000-01-02T00:30:00Z","kind":"RESISTANCE_REJECT","pips":-35},
          {"date":"2000-01-01T00:30:00Z","kind":"FUTURE_KIND","pips":10}
        ]}}
        """
        let response = try makeDecoder().decode(PriceBandsResponse.self, from: json.data(using: .utf8)!)
        let history = response.context.reactionHistory
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(PriceBandText.historyText(history[0]), "支持帯付近で反発 (+42 pips)")
        XCTAssertEqual(PriceBandText.historyText(history[1]), "抵抗帯付近で反落 (-35 pips)")
    }

    // MARK: - 発表前後の値動き

    func testDecodeEventReactionsKeepsMissingAsNil() throws {
        let json = """
        {"data":{"candles":[],"event_reactions":[
          {"event_id":"e1","release_at":"2000-01-03T00:30:00Z","pre_price":100.0,"post_high":100.45,"post_low":99.7,
           "range":0.75,"range_pips":75.0,"post_high_pips":45.0,"post_low_pips":-30.0,"post_bar_count":20,"missing_reasons":[]},
          {"event_id":"e2","release_at":"2000-01-02T00:30:00Z","pre_price":null,"post_high":null,"post_low":null,
           "range":null,"range_pips":null,"post_high_pips":null,"post_low_pips":null,"post_bar_count":0,
           "missing_reasons":["NO_PRE_BARS","NO_POST_BARS","SOME_FUTURE_CODE"]}
        ]}}
        """
        let response = try makeDecoder().decode(PriceBandsResponse.self, from: json.data(using: .utf8)!)
        let reactions = response.context.eventReactions
        XCTAssertEqual(reactions.count, 2)
        XCTAssertEqual(reactions[0].prePrice, 100.0)
        XCTAssertEqual(reactions[0].postHigh, 100.45)
        XCTAssertEqual(reactions[0].postLow, 99.7)
        XCTAssertEqual(reactions[0].rangePips, 75.0)
        XCTAssertEqual(reactions[0].postLowPips, -30.0)
        XCTAssertTrue(reactions[0].messages.isEmpty)
        XCTAssertNil(reactions[1].prePrice)
        XCTAssertNil(reactions[1].rangePips)
        XCTAssertFalse(reactions[1].hasAnyValue)
        XCTAssertEqual(reactions[1].messages.count, 2, "知らないコードは出さない")
    }

    func testResponseWithoutEventReactionsStillDecodes() throws {
        let response = try decodeSample()
        XCTAssertNil(response.data.eventReactions)
        XCTAssertEqual(response.context.eventReactions, [])
    }

    func testSampleReactionIsConsistent() {
        let r = PriceBandSampleData.eventReaction(symbol: "USDJPY", timeframe: .m15)
        XCTAssertEqual(r.rangePips ?? 0, 52, accuracy: 0.001)
        XCTAssertEqual(((r.postHigh ?? 0) - (r.postLow ?? 0)) / 0.01, 52, accuracy: 0.001)
        XCTAssertEqual(r.prePrice ?? 0, 152.52 + 0.09, accuracy: 0.0001)
        let source = SamplePriceBandDataSource(symbol: "USDJPY")
        XCTAssertNil(source.latestContext)
    }

    // MARK: - データ源

    func testEndpointQuery() {
        let endpoint = RealPriceBandDataSource.endpoint(symbol: "USDJPY")
        XCTAssertEqual(endpoint.path, "price-bands")
        XCTAssertEqual(endpoint.method, .get)
        let items = Dictionary(uniqueKeysWithValues: endpoint.queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["pair"], "USDJPY")
        XCTAssertEqual(items["timeframe"], "15m")
        XCTAssertEqual(items["lookback_days"], "14")
        XCTAssertEqual(items["limit"], "400")
    }

    func testDataSourceFetchesAndKeepsContext() async throws {
        let api = MockAPIClient()
        api.results["price-bands"] = .success(try decodeSample())
        let source = RealPriceBandDataSource(apiClient: api, symbol: "USDJPY")
        XCTAssertNil(source.latestContext)
        let technical = try await source.fetchTechnical(timeframe: .m15)
        XCTAssertEqual(technical.data.candles.count, 6)
        XCTAssertEqual(api.requestedPaths, ["price-bands"])
        XCTAssertEqual(source.latestContext?.events.count, 1)
    }

    func testDataSourceRejectsOtherTimeframesWithoutCalling() async {
        let api = MockAPIClient()
        let source = RealPriceBandDataSource(apiClient: api)
        do {
            _ = try await source.fetchTechnical(timeframe: .d1)
            XCTFail("投げるはず")
        } catch {
            XCTAssertEqual(error as? PriceBandRealError, .unsupportedTimeframe)
        }
        XCTAssertTrue(api.requestedPaths.isEmpty)
    }

    func testViewModelRealModeLoadsAndExposesContext() async throws {
        let api = MockAPIClient()
        api.results["price-bands"] = .success(try decodeSample())
        let viewModel = PriceBandViewModel(
            dataSource: RealPriceBandDataSource(apiClient: api, symbol: "TESTPR"),
            timeframeOptions: [.m15], initialTimeframe: .m15,
            userBandsSymbol: "TESTPR", userBandStore: UserPriceBandStore(defaults: makeDefaults())
        )
        XCTAssertEqual(viewModel.timeframeOptions, [.m15])
        XCTAssertEqual(viewModel.selectedTimeframe, .m15)
        XCTAssertNil(viewModel.context)
        await viewModel.fetch()
        XCTAssertTrue(viewModel.state.isLoaded)
        XCTAssertEqual(viewModel.context?.events.count, 1)
    }

    func testRealModeGateErrorsKeepSampleSafeStates() async {
        let api = MockAPIClient()
        api.results["price-bands"] = .failure(APIError.server(code: .dataRightsUnconfirmed, message: "x", httpStatus: 403))
        let viewModel = PriceBandViewModel(
            dataSource: RealPriceBandDataSource(apiClient: api),
            timeframeOptions: [.m15], initialTimeframe: .m15
        )
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .rightsGate)
        XCTAssertNil(viewModel.context)
        api.results["price-bands"] = .failure(APIError.server(code: .notFound, message: "x", httpStatus: 404))
        await viewModel.fetch()
        XCTAssertEqual(viewModel.state, .featureOff)
    }

    func testSampleViewModelDefaultsUnchangedAndHasNoUserBands() {
        let viewModel = PriceBandViewModel(dataSource: MockPriceBandDataSource())
        XCTAssertEqual(viewModel.timeframeOptions, [.daily, .weekly, .m15])
        XCTAssertEqual(viewModel.selectedTimeframe, .daily)
        XCTAssertFalse(viewModel.userBandsEnabled)
        XCTAssertEqual(viewModel.addUserBand(lower: 1, upper: 2), .notFound)
        XCTAssertTrue(viewModel.userBands.isEmpty)
    }

    // MARK: - フラグ

    func testFlagDefaultsAndVisibility() {
        let store = PlanStore()
        XCTAssertFalse(store.priceBandRealEnabled)
        XCTAssertFalse(store.priceBandRealVisible)
        store.set(plan: .free, limits: .free(), priceFeaturesEnabled: true, priceBandRealEnabled: false)
        XCTAssertFalse(store.priceBandRealVisible)
        store.set(plan: .free, limits: .free(), priceFeaturesEnabled: false, priceBandRealEnabled: true)
        XCTAssertFalse(store.priceBandRealVisible, "価格由来の表示が閉じていれば実データも出さない")
        store.set(plan: .free, limits: .free(), priceFeaturesEnabled: true, priceBandRealEnabled: true)
        XCTAssertTrue(store.priceBandRealVisible)
    }

    func testEntitlementsDecodeAndLoadResetsFlag() async throws {
        let absent = try makeDecoder().decode(EntitlementsResponse.self, from: #"{"features":[]}"#.data(using: .utf8)!)
        let present = try makeDecoder().decode(EntitlementsResponse.self, from: #"{"features":[],"price_band_real_enabled":true}"#.data(using: .utf8)!)
        XCTAssertNil(absent.priceBandRealEnabled)
        XCTAssertEqual(present.priceBandRealEnabled, true)

        let api = MockAPIClient()
        api.results["entitlements"] = .success(EntitlementsResponse(features: [], plan: .free, limits: nil, priceFeaturesEnabled: true, priceBandRealEnabled: true))
        let store = PlanStore()
        await store.load(apiClient: api)
        XCTAssertTrue(store.priceBandRealVisible)
        api.results["entitlements"] = .failure(APIError.transport("offline"))
        await store.load(apiClient: api)
        XCTAssertFalse(store.priceBandRealEnabled, "取得に失敗したら見本表示に戻す")
        store.set(plan: .free, limits: .free(), priceFeaturesEnabled: true, priceBandRealEnabled: true)
        store.reset()
        XCTAssertFalse(store.priceBandRealEnabled)
    }

    // MARK: - 利用者の帯(純ロジック)

    private func band(_ lower: Double, _ upper: Double) -> UserPriceBand {
        UserPriceBand(id: UUID(), lower: lower, upper: upper, createdAt: Date(timeIntervalSince1970: 0))
    }

    func testAddNormalizesAndValidates() throws {
        let added = try UserPriceBandEditor.add([], lower: 102, upper: 100).get()
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added[0].lower, 100)
        XCTAssertEqual(added[0].upper, 102)
        XCTAssertEqual(UserPriceBandEditor.add([], lower: .nan, upper: 1), .failure(.invalidPrice))
        XCTAssertEqual(UserPriceBandEditor.add([], lower: 0, upper: 1), .failure(.invalidPrice))
        XCTAssertEqual(UserPriceBandEditor.add([], lower: -1, upper: 1), .failure(.invalidPrice))
        XCTAssertEqual(UserPriceBandEditor.add([], lower: .infinity, upper: 1), .failure(.invalidPrice))
        let flat = try UserPriceBandEditor.add([], lower: 100, upper: 100).get()
        XCTAssertGreaterThan(flat[0].width, 0, "幅 0 の帯は作らない")
        XCTAssertLessThan(flat[0].lower, 100)
    }

    func testLimitPerSymbol() throws {
        var bands: [UserPriceBand] = []
        for index in 0..<UserPriceBandEditor.maxPerSymbol {
            bands = try UserPriceBandEditor.add(bands, lower: 100 + Double(index), upper: 100.5 + Double(index)).get()
        }
        XCTAssertEqual(UserPriceBandEditor.add(bands, lower: 1, upper: 2), .failure(.limitReached))
    }

    func testAddAroundCurrentPrice() throws {
        let bands = try UserPriceBandEditor.addAround([], currentPrice: 100).get()
        XCTAssertEqual(bands[0].center, 100, accuracy: 1e-9)
        XCTAssertEqual(bands[0].width, 0.1, accuracy: 1e-9)
        XCTAssertEqual(bands[0].position(currentPrice: 100), .containsCurrent)
        XCTAssertEqual(UserPriceBandEditor.addAround([], currentPrice: 0), .failure(.invalidPrice))
    }

    func testMoveByWidthAndResizeAndRemove() throws {
        let original = band(100, 101)
        var bands = [original, band(50, 51)]
        bands = try UserPriceBandEditor.move(bands, id: original.id, direction: .up).get()
        XCTAssertEqual(bands[0].lower, 101, accuracy: 1e-9)
        XCTAssertEqual(bands[0].upper, 102, accuracy: 1e-9)
        bands = try UserPriceBandEditor.move(bands, id: original.id, direction: .down).get()
        XCTAssertEqual(bands[0].lower, 100, accuracy: 1e-9)
        XCTAssertEqual(bands[1].lower, 50, "他の帯は動かない")
        bands = try UserPriceBandEditor.resize(bands, id: original.id, lower: 105, upper: 103).get()
        XCTAssertEqual(bands[0].lower, 103)
        XCTAssertEqual(bands[0].upper, 105)
        XCTAssertEqual(UserPriceBandEditor.resize(bands, id: original.id, lower: -1, upper: 2), .failure(.invalidPrice))
        XCTAssertEqual(UserPriceBandEditor.move(bands, id: UUID(), direction: .up), .failure(.notFound))
        bands = try UserPriceBandEditor.remove(bands, id: original.id).get()
        XCTAssertEqual(bands.count, 1)
        XCTAssertEqual(UserPriceBandEditor.remove(bands, id: original.id), .failure(.notFound))
    }

    func testMoveDownRejectedWhenItWouldGoNonPositive() {
        let bands = [band(0.5, 2)]
        XCTAssertEqual(UserPriceBandEditor.move(bands, id: bands[0].id, direction: .down), .failure(.invalidPrice))
    }

    // MARK: - 端末内の保存

    func testStorePersistsPerSymbolAndSurvivesRecreate() {
        let defaults = makeDefaults()
        let first = UserPriceBandStore(defaults: defaults)
        let usd = [band(100, 101)]
        first.save(usd, symbol: "USDJPY")
        first.save([band(1.1, 1.2)], symbol: "EURUSD")
        let second = UserPriceBandStore(defaults: defaults)
        XCTAssertEqual(second.load(symbol: "USDJPY"), usd)
        XCTAssertEqual(second.load(symbol: "EURUSD").count, 1)
        XCTAssertTrue(second.load(symbol: "EURJPY").isEmpty)
        second.save([], symbol: "USDJPY")
        XCTAssertTrue(UserPriceBandStore(defaults: defaults).load(symbol: "USDJPY").isEmpty)
        XCTAssertEqual(UserPriceBandStore(defaults: defaults).load(symbol: "EURUSD").count, 1)
    }

    func testStoreIgnoresCorruptData() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: UserPriceBandStore.defaultsKey)
        XCTAssertTrue(UserPriceBandStore(defaults: defaults).load(symbol: "USDJPY").isEmpty)
    }

    func testViewModelEditsPersistAndReload() async throws {
        let defaults = makeDefaults()
        let api = MockAPIClient()
        api.results["price-bands"] = .success(try decodeSample())
        func make() -> PriceBandViewModel {
            PriceBandViewModel(
                dataSource: RealPriceBandDataSource(apiClient: api, symbol: "TESTPR"),
                timeframeOptions: [.m15], initialTimeframe: .m15,
                userBandsSymbol: "TESTPR", userBandStore: UserPriceBandStore(defaults: defaults)
            )
        }
        let viewModel = make()
        XCTAssertEqual(viewModel.addUserBandAroundCurrentPrice(), .invalidPrice, "読み込み前は現在価格が無い")
        await viewModel.fetch()
        XCTAssertNil(viewModel.addUserBandAroundCurrentPrice())
        XCTAssertEqual(viewModel.userBands.count, 1)
        let id = viewModel.userBands[0].id
        XCTAssertNil(viewModel.moveUserBand(id: id, direction: .up))
        XCTAssertNil(viewModel.addUserBand(lower: 90, upper: 91))
        XCTAssertEqual(viewModel.userBands.count, 2)

        let reloaded = make()
        XCTAssertEqual(reloaded.userBands, viewModel.userBands, "再起動しても残る")
        XCTAssertNil(reloaded.removeUserBand(id: id))
        XCTAssertEqual(make().userBands.count, 1)
        // サーバーの帯とは混ざらない(価格帯の数は変わらない)。
        XCTAssertEqual(viewModel.state.snapshot?.bands.count, 1)
    }
}
