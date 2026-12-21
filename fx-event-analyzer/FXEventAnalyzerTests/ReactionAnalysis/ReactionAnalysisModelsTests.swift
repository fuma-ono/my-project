import XCTest
@testable import FXEventAnalyzer

/// Y1(reaction-analysis)の応答の decode。形は backend の response.ts / スキーマ文書(架空の値)に合わせる。
final class ReactionAnalysisModelsTests: XCTestCase {
    private typealias F = ReactionAnalysisFixtures

    func testDecodesTheFullBodyWithoutPricePoints() throws {
        let r = try F.decode(F.body())
        XCTAssertTrue(r.available)
        XCTAssertNil(r.requiredEntitlement)
        XCTAssertEqual(r.event?.name, "Example indicator")
        XCTAssertEqual(r.event?.releaseDatetimePrecision, .exact)
        XCTAssertEqual(r.fxPair?.symbol, "USDJPY")
        XCTAssertEqual(r.fxPair?.pipSize, 0.01)
        XCTAssertEqual(r.selectablePairs.map(\.symbol), ["USDJPY", "EURUSD"])
        XCTAssertEqual(r.selectablePairs.map(\.isDefault), [true, false])
        XCTAssertEqual(r.marketEvent?.coReleasedIndicators?.first?.indicatorCode, "EXAMPLE_INDICATOR_2")
        XCTAssertEqual(r.meta?.paramSetId, "rx-v1")
        XCTAssertEqual(r.meta?.pricePointsIncluded, false)
        XCTAssertEqual(r.dstMismatchCaution?.active, false)
        XCTAssertEqual(r.initial?.direction, .up)
        XCTAssertEqual(r.windows.map(\.minutes), [1, 5, 15, 30, 60])
        XCTAssertEqual(r.history?.windows.first?.status, .insufficientSample)
        XCTAssertEqual(r.history?.windows.first?.undeterminedByReason["NO_PRICE_DATA"], 1)
        XCTAssertNil(r.history?.windows.first?.shares)
        XCTAssertEqual(r.history?.windows.first?.samples.first?.label, .continuation)
    }

    func testDecodesWindowStatusesLabelsAndEvidence() throws {
        let w = try F.decode(F.body()).windows
        XCTAssertEqual(w[0].classificationStatus, .referenceOnly)
        XCTAssertNil(w[0].label)
        XCTAssertEqual(w[0].reason, .windowTooShort)
        XCTAssertEqual(w[1].reason, .windowExcludedByParams)
        XCTAssertEqual(w[2].classificationStatus, .classified)
        XCTAssertEqual(w[2].label, .continuation)
        XCTAssertNil(w[2].reason)
        XCTAssertEqual(w[2].evidence?.finalOffsetPips, 6.4)
        XCTAssertEqual(w[2].evidence?.borderline, false)
        XCTAssertEqual(w[3].classificationStatus, .undetermined)
        XCTAssertEqual(w[3].label, .undetermined)
        XCTAssertEqual(w[3].reason, .smallInitial)
        XCTAssertNil(w[3].evidence)
        XCTAssertEqual(w[4].classificationStatus, .pending)
        XCTAssertEqual(w[4].dataStatus, .dataPending)
        XCTAssertNil(w[4].label)
        XCTAssertEqual(w[2].overlap?.hasOverlap, false)
    }

    /// 価格点(別ゲート externalDisplay)が未確認のときはキーごと無い。無い・null を 0 にしない。
    func testPricePointKeysAbsentAreNilNotZero() throws {
        let r = try F.decode(F.body())
        XCTAssertNil(r.reference?.preReleasePrice)
        XCTAssertNotNil(r.reference?.preReleaseBarClosedAt)
        XCTAssertTrue(r.windows.allSatisfy { $0.closePrice == nil })
        XCTAssertNil(r.windows[4].pips)
    }

    func testDecodesPricePointsWhenPresent() throws {
        let windows = [
            F.window(15, pips: "6.0", status: "CLASSIFIED", label: "\"CONTINUATION\"", closePrice: "150.06"),
        ].joined(separator: ",")
        let r = try F.decode(F.body(
            meta: F.metaJSON(pricePointsIncluded: true),
            windows: windows,
            reference: #"{"pre_release_price":150.01,"pre_release_bar_closed_at":"2030-01-10T13:30:00.000Z"}"#
        ))
        XCTAssertEqual(r.meta?.pricePointsIncluded, true)
        XCTAssertEqual(r.reference?.preReleasePrice, 150.01)
        XCTAssertEqual(r.windows.first?.closePrice, 150.06)
    }

    /// Y1 の追加項目(end_value_pips / measure_bases)は現在の backend に無い。無いことは nil(0 で埋めない)。
    func testY1AdditionsAreNilWhenAbsent() throws {
        let r = try F.decode(F.body())
        XCTAssertNil(r.meta?.measureBases)
        XCTAssertTrue(r.windows.allSatisfy { $0.endValuePips == nil })
    }

    func testDecodesY1AdditionsWhenPresent() throws {
        let windows = F.window(15, pips: "6.0", endValue: "5.8", status: "CLASSIFIED", label: "\"PULLBACK\"")
        let r = try F.decode(F.body(meta: F.metaJSON(extra: F.knownBases), windows: windows))
        XCTAssertEqual(r.meta?.measureBases?.pips, "LAST_CLOSE_MINUS_P0")
        XCTAssertEqual(r.meta?.measureBases?.endValuePips, "MEDIAN_OF_LAST_3_CLOSES_MINUS_P0")
        XCTAssertEqual(r.windows.first?.endValuePips, 5.8)
    }

    /// measure_bases の形が想定外でも応答全体は落とさない(基準を確認できない扱い)。
    func testMeasureBasesWithUnexpectedShapeDoesNotFailTheDecode() throws {
        let r = try F.decode(F.body(meta: F.metaJSON(extra: #","measure_bases":"unexpected""#)))
        XCTAssertNil(r.meta?.measureBases)
        XCTAssertEqual(r.windows.count, 5)
    }

    func testUnknownEnumValuesFallBackWithoutFailing() throws {
        let windows = [
            F.window(15, pips: "1.0", status: "BRAND_NEW", label: "\"SIDEWAYS\"", reason: "\"NEW_REASON\""),
            F.window(30, dataStatus: "ARCHIVED", status: "UNDETERMINED", label: "\"UNDETERMINED\"", reason: "\"NEW_REASON\""),
        ].joined(separator: ",")
        let r = try F.decode(F.body(windows: windows, initialDirection: "SIDEWAYS"))
        XCTAssertEqual(r.windows[0].classificationStatus, .unknown("BRAND_NEW"))
        XCTAssertEqual(r.windows[0].label, .unknown("SIDEWAYS"))
        XCTAssertEqual(r.windows[0].reason, .unknown("NEW_REASON"))
        XCTAssertEqual(r.windows[1].dataStatus, .unknown("ARCHIVED"))
        XCTAssertEqual(r.initial?.direction, .unknown("SIDEWAYS"))
    }

    func testUnavailableBody() throws {
        let r = try F.decode(F.unavailable)
        XCTAssertFalse(r.available)
        XCTAssertEqual(r.requiredEntitlement, "VIEW_ADVANCED_STATS")
        XCTAssertNil(r.event)
        XCTAssertNil(r.fxPair)
        XCTAssertNil(r.meta)
        XCTAssertNil(r.history)
        XCTAssertTrue(r.windows.isEmpty)
        XCTAssertTrue(r.selectablePairs.isEmpty)
    }

    func testNoUsablePairBody() throws {
        let r = try F.decode(F.noPair)
        XCTAssertTrue(r.available)
        XCTAssertNil(r.fxPair)
        XCTAssertNil(r.reference)
        XCTAssertNil(r.baseline)
        XCTAssertNil(r.initial)
        XCTAssertTrue(r.windows.isEmpty)
        XCTAssertEqual(r.history?.windows.count, 0)
        XCTAssertEqual(r.event?.name, "Example indicator")
    }

    /// 配列のキーが無い・null でも空として読む(落とさない)。
    func testMissingArraysDecodeAsEmpty() throws {
        let json = #"{"event_id":"e0","available":true,"windows":null}"#
        let r = try F.decode(json)
        XCTAssertTrue(r.windows.isEmpty)
        XCTAssertTrue(r.selectablePairs.isEmpty)
    }

    func testDatesWithMillisecondsAreParsed() throws {
        let r = try F.decode(F.body())
        let release = try XCTUnwrap(r.event?.releaseDatetime)
        XCTAssertEqual(release, ISO8601DateFormatter().date(from: "2030-01-10T13:30:00Z"))
        XCTAssertNotNil(r.meta?.barsAsOf)
        XCTAssertNotNil(r.history?.windows.first?.samples.first?.releaseDatetime)
    }

    /// JSON の -0 は 0 として届く。pips の値としてはゼロ(符号なし)。
    func testNegativeZeroInJSONIsZero() throws {
        let windows = F.window(15, pips: "-0", endValue: "0", status: "CLASSIFIED", label: "\"CONTINUATION\"")
        let r = try F.decode(F.body(windows: windows))
        let band = ReactionAnalysisPipsValue(r.windows[0].pips)
        XCTAssertEqual(band?.sign, .zero)
        XCTAssertEqual(band?.text, "0.00")
    }

    func testRequiredFieldMissingFailsTheDecode() {
        XCTAssertThrowsError(try F.decode(#"{"available":true}"#))
    }
}
