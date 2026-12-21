import XCTest
@testable import FXEventAnalyzer

/// 新エンドポイントの応答(固定 JSON)の読み取り・整形・文言。
final class MarketAnalysisDecodeTests: XCTestCase {
    private func usdjpy() throws -> MarketComparison { try MarketFixtures.comparison(MarketFixtures.usdjpy) }

    // MARK: AVAILABLE と RANGE

    func testDecodesPairMetaAndCacheAndIgnoresUnknownKeys() throws {
        let result = try usdjpy()
        XCTAssertEqual(result.pairSymbol, "USDJPY")
        XCTAssertEqual(result.pair.baseCurrency, "USD")
        XCTAssertEqual(result.countries.map(\.region), ["US", "JP"])
        XCTAssertFalse(result.meta.containsEstimates)
        XCTAssertFalse(result.meta.containsProbabilities)
        XCTAssertFalse(result.meta.containsAIGeneratedText)
        XCTAssertFalse(result.meta.containsPriceDerivedValues)
        XCTAssertEqual(result.meta.plan, "FREE")
        XCTAssertEqual(result.cache?.clientMaxAgeSeconds, 300)
        XCTAssertTrue(result.hasAnyData)
        XCTAssertTrue(result.hasMissingData)
        XCTAssertFalse(result.hasTemporaryFailures)
    }

    func testRangePolicyValueAndLastChangeAndHistory() throws {
        let us = try usdjpy().countries[0]
        XCTAssertEqual(us.policyRate.historyKind, "DECISIONS")
        XCTAssertEqual(us.policyRate.current.value?.value, .range(lower: 3.75, upper: 4))
        XCTAssertEqual(MarketAnalysisFormat.policyValue(try XCTUnwrap(us.policyRate.current.value?.value)), "3.75〜4.00%")
        let change = try XCTUnwrap(us.policyRate.lastChange.value)
        XCTAssertEqual(change.direction, .cut)
        XCTAssertEqual(change.from, .range(lower: 4, upper: 4.25))
        let history = try XCTUnwrap(us.policyRate.history.value)
        XCTAssertEqual(history.points.count, 2)
        XCTAssertEqual(history.lockedOlderCount, 3)
        XCTAssertEqual(MarketAnalysisText.lockedHistoryText(count: history.lockedOlderCount), "ほか 3 件はプランの上限で非表示")
    }

    // MARK: POINT・日銀の公式名・注記・stale

    func testPointPolicyValueUsesOfficialNameAndNote() throws {
        let jp = try usdjpy().countries[1]
        XCTAssertEqual(jp.policyRate.label, "基準貸付利率(日銀)")
        XCTAssertEqual(jp.policyRate.rateType, "BASIC_LOAN_RATE")
        XCTAssertEqual(jp.policyRate.historyKind, "CHANGES")
        XCTAssertNotNil(jp.policyRate.note)
        XCTAssertEqual(jp.policyRate.current.value?.value, .point(percent: 0.5))
        XCTAssertEqual(MarketAnalysisFormat.policyValue(.point(percent: 0.5)), "0.50%")
        XCTAssertEqual(jp.policyRate.lastChange.value?.direction, .hike)
        XCTAssertEqual(MarketAnalysisFormat.policyDirection(.hike), "引き上げ")
    }

    func testStaleFlagAndNoEstimates() throws {
        let jp = try usdjpy().countries[1]
        XCTAssertTrue(try XCTUnwrap(jp.policyRate.current.value).provenance.isStale)
        XCTAssertFalse(try XCTUnwrap(jp.policyRate.current.value).provenance.isEstimate)
        let us = try usdjpy().countries[0]
        XCTAssertFalse(try XCTUnwrap(us.policyRate.current.value).provenance.isStale)
        XCTAssertTrue(jp.provenances.contains { $0.isStale })
    }

    // MARK: 次回会合

    func testNextMeetingWithPeriodAndWithout() throws {
        let result = try usdjpy()
        let jp = result.countries[1]
        let meeting = try XCTUnwrap(jp.policyRate.nextMeeting.value)
        XCTAssertEqual(meeting.meeting, MarketMeetingPeriod(startDate: "2026-12-18", endDate: "2026-12-19"))
        XCTAssertEqual(meeting.releasePrecision, "DATE_ONLY")
        XCTAssertTrue(meeting.isProvisional)
        XCTAssertEqual(MarketAnalysisFormat.meeting(meeting, timeZone: jp.timeZone), "2026-12-18〜2026-12-19(あと 12 日)(日程は暫定)")
        let us = result.countries[0]
        let fomc = try XCTUnwrap(us.policyRate.nextMeeting.value)
        XCTAssertNil(fomc.meeting)
        // 米東部の日付(UTC 19:00 = 米東部 14:00 の 12/10)。
        XCTAssertEqual(MarketAnalysisFormat.meeting(fomc, timeZone: us.timeZone), "2026-12-10(あと 3 日)")
    }

    // MARK: 経済指標

    func testMacroReadingPreviousAndChange() throws {
        let us = try usdjpy().countries[0]
        let cpi = try XCTUnwrap(us.macro.first { $0.indicatorCode == "US_CPI" }?.reading.value)
        XCTAssertEqual(cpi.value, 3.0)
        XCTAssertEqual(cpi.previous.value?.value, 2.9)
        XCTAssertEqual(cpi.change.value?.direction, .up)
        XCTAssertEqual(cpi.referencePeriod, "2026-10")
        XCTAssertEqual(MarketAnalysisFormat.change(try XCTUnwrap(cpi.change.value), unit: cpi.unit), "↑ +0.1%")
        XCTAssertEqual(MarketAnalysisFormat.macroValue(cpi.value, unit: cpi.unit), "3%")
        let core = try XCTUnwrap(us.macro.first { $0.key == "CORE_CPI" }?.reading.value)
        XCTAssertEqual(core.previous.missingReason?.code, .insufficientHistory)
        XCTAssertEqual(core.change.missingReason?.code, .insufficientHistory)
        XCTAssertNil(core.referencePeriod)
    }

    func testNumberFormatKeepsRealDecimalsAndNeverGroups() {
        XCTAssertEqual(MarketAnalysisFormat.number(150000), "150000")
        XCTAssertEqual(MarketAnalysisFormat.number(2.5), "2.5")
        XCTAssertEqual(MarketAnalysisFormat.number(-0.25), "-0.25")
        XCTAssertEqual(MarketAnalysisFormat.number(0), "0")
    }

    // MARK: 準備中の指標のまとめ・コンパクト表示

    func testUnregisteredAndNotIngestedIndicatorsAreGroupedPerCountry() throws {
        let us = try usdjpy().countries[0]
        XCTAssertEqual(us.preparingMacro.map { $0.key }, ["PCE"])
        XCTAssertEqual(MarketAnalysisText.preparingIndicators(us.preparingMacro.map { $0.label }), "準備中の指標: PCE")
        let usDetailed = us.detailedMacro.map { $0.key }
        XCTAssertFalse(usDetailed.contains("PCE"))
        XCTAssertTrue(usDetailed.contains("UNEMPLOYMENT"), "発表待ち・プラン上限などは項目ごとに残す")
        XCTAssertTrue(usDetailed.contains("EMPLOYMENT"))
        XCTAssertTrue(usDetailed.contains("GDP"))
        let jp = try usdjpy().countries[1]
        XCTAssertEqual(jp.preparingMacro.count, jp.macro.count)
        XCTAssertTrue(jp.detailedMacro.isEmpty)
        XCTAssertEqual(
            MarketAnalysisText.preparingIndicators(jp.preparingMacro.map { $0.label }),
            "準備中の指標: " + jp.preparingMacro.map { $0.label }.joined(separator: "・")
        )
        XCTAssertEqual(us.preparingMacro.count + us.detailedMacro.count, us.macro.count)
    }

    func testMacroLineIsOneLineAndNeverShowsZeroForMissing() throws {
        let us = try usdjpy().countries[0]
        let cpi = MarketAnalysisFormat.macroLine(try XCTUnwrap(us.macro.first { $0.key == "CPI" }))
        XCTAssertEqual(cpi.value, "3%")
        XCTAssertFalse(cpi.isMissing)
        XCTAssertEqual(cpi.change, "↑ +0.1%")
        XCTAssertEqual(cpi.detail, "前回 2.9%・対象 2026-10")
        XCTAssertEqual(cpi.nextRelease, "次回 12/10 22:30")
        let core = MarketAnalysisFormat.macroLine(try XCTUnwrap(us.macro.first { $0.key == "CORE_CPI" }))
        XCTAssertEqual(core.value, "3.2%")
        XCTAssertEqual(core.change, MarketAnalysisText.shortMissingText(MarketMissingReason(code: .insufficientHistory)))
        XCTAssertNil(core.detail)
        XCTAssertNil(core.nextRelease)
        let unemployment = MarketAnalysisFormat.macroLine(try XCTUnwrap(us.macro.first { $0.key == "UNEMPLOYMENT" }))
        XCTAssertEqual(unemployment.value, MarketAnalysisText.shortMissingText(MarketMissingReason(code: .noReleaseYet)))
        XCTAssertTrue(unemployment.isMissing)
        XCTAssertNil(unemployment.change)
        XCTAssertEqual(unemployment.nextRelease, "次回 12/23 22:30", "値が未取込でも次回の予定は出せる")
        for key in ["CPI", "CORE_CPI", "UNEMPLOYMENT", "EMPLOYMENT", "GDP"] {
            let line = MarketAnalysisFormat.macroLine(try XCTUnwrap(us.macro.first { $0.key == key }))
            XCTAssertFalse(line.value.contains("\n"))
            XCTAssertFalse((line.change ?? "").contains("\n"))
        }
    }

    func testNextReleaseFormatsInTokyoTimeAndDateOnlyAndProvisional() {
        XCTAssertEqual(MarketAnalysisFormat.nextRelease(MarketNextRelease(releaseAt: "2026-12-23T13:30:00.000Z")), "次回 12/23 22:30")
        XCTAssertEqual(
            MarketAnalysisFormat.nextRelease(MarketNextRelease(releaseAt: "2026-12-23T13:30:00.000Z", releasePrecision: "DATE_ONLY")),
            "次回 12/23"
        )
        XCTAssertEqual(
            MarketAnalysisFormat.nextRelease(MarketNextRelease(releaseAt: "2026-12-23T13:30:00.000Z", isProvisional: true)),
            "次回 12/23 22:30(暫定)"
        )
        XCTAssertNil(MarketAnalysisFormat.nextRelease(MarketNextRelease(releaseAt: "garbage")))
    }

    func testMissingNextReleaseKeyDecodesAsNoSchedule() throws {
        let json = #"{"key":"CPI","label":"CPI","indicator_code":"US_CPI","reading":"# + MarketFixtures.missing("NO_RELEASE_YET") + "}"
        let row = try MarketFixtures.decode(MarketMacroRow.self, json)
        XCTAssertEqual(row.nextRelease.missingReason?.code, .noScheduledMeeting)
        XCTAssertNil(MarketAnalysisFormat.macroLine(row).nextRelease)
    }

    func testGbpUsdPolicyRateIsPreparingWithReasonNotInvented() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.gbpusd)
        XCTAssertEqual(result.pairSymbol, "GBPUSD")
        let gb = result.countries[0]
        XCTAssertEqual(gb.knownRegion, .gb)
        XCTAssertEqual(gb.displayName, "英国")
        XCTAssertEqual(gb.policyRate.current.missingReason?.code, .notIngested)
        XCTAssertFalse(try XCTUnwrap(gb.policyRate.current.missingReason).message.isEmpty)
        XCTAssertNil(gb.policyRate.current.value)
        XCTAssertEqual(gb.policyRate.nextMeeting.missingReason?.code, .indicatorNotRegistered)
        let cpi = MarketAnalysisFormat.macroLine(try XCTUnwrap(gb.macro.first { $0.key == "CPI" }))
        XCTAssertEqual(cpi.value, "3.4%")
        XCTAssertEqual(cpi.change, "↓ -0.2%")
        XCTAssertEqual(cpi.nextRelease, "次回 12/17 16:00")
        XCTAssertEqual(gb.preparingMacro.map { $0.key }, ["CORE_CPI"])
    }

    // MARK: 欠損の理由コード(9 種)

    func testEveryMissingCodeIsDecodedAndHasItsOwnJapaneseText() throws {
        let result = try usdjpy()
        let eu = try MarketFixtures.comparison(MarketFixtures.eurjpy)
        var codes = Set<MarketMissingCode>()
        for section in result.countries + eu.countries {
            for reason in section.missingReasons { codes.insert(reason.code) }
        }
        for code in MarketMissingCode.knownCases {
            XCTAssertTrue(codes.contains(code), "fixture does not cover \(code)")
            let text = MarketAnalysisText.missingText(MarketMissingReason(code: code, message: "backend"))
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("backend"), "known codes use the app's own text: \(code)")
            XCTAssertNotEqual(text, "0")
        }
        let texts = Set(MarketMissingCode.knownCases.map { MarketAnalysisText.missingText(MarketMissingReason(code: $0)) })
        XCTAssertEqual(texts.count, MarketMissingCode.knownCases.count, "each code has a distinct message")
    }

    func testEachMissingCodeAppearsOnTheExpectedItem() throws {
        let us = try usdjpy().countries[0]
        func code(_ key: String) -> MarketMissingCode? { us.macro.first { $0.key == key }?.reading.missingReason?.code }
        XCTAssertEqual(code("PCE"), .indicatorNotRegistered)
        XCTAssertEqual(code("UNEMPLOYMENT"), .noReleaseYet)
        XCTAssertEqual(code("EMPLOYMENT"), .valueNotPublished)
        XCTAssertEqual(code("GDP"), .planLocked)
        let jp = try usdjpy().countries[1]
        XCTAssertEqual(jp.macro.first { $0.key == "CPI" }?.reading.missingReason?.code, .notIngested)
        let eu = try MarketFixtures.comparison(MarketFixtures.eurjpy).countries[0]
        XCTAssertEqual(eu.policyRate.lastChange.missingReason?.code, .ambiguousDirection)
        XCTAssertEqual(eu.policyRate.history.missingReason?.code, .temporarilyUnavailable)
        XCTAssertEqual(eu.policyRate.nextMeeting.missingReason?.code, .noScheduledMeeting)
    }

    func testUnknownCodeStatusAndBrokenDataBecomeMissingNotZero() throws {
        let unknown = try MarketFixtures.decode(MarketField<MarketNumber>.self, MarketFixtures.missing("SOME_NEW_CODE", "新しい理由"))
        XCTAssertEqual(unknown.missingReason?.code, .unknown("SOME_NEW_CODE"))
        XCTAssertEqual(MarketAnalysisText.missingText(try XCTUnwrap(unknown.missingReason)), "データなし(新しい理由)")
        let noMessage = try MarketFixtures.decode(MarketField<MarketNumber>.self, #"{"status":"MISSING","reason":{"code":"X"}}"#)
        XCTAssertEqual(MarketAnalysisText.missingText(try XCTUnwrap(noMessage.missingReason)), "データなし(理由は不明)")
        for json in [#"{"status":"SOMETHING_ELSE","data":1}"#, #"{"status":"AVAILABLE","data":"not a number"}"#, #"{"status":"AVAILABLE"}"#, "{}"] {
            let field = try MarketFixtures.decode(MarketField<MarketNumber>.self, json)
            XCTAssertNil(field.value, json)
            XCTAssertNotNil(field.missingReason, json)
        }
    }

    func testUnknownPolicyKindDegradesOnlyThatField() throws {
        let json = MarketFixtures.available(#"{"effective_on":"2026-01-01","value":{"kind":"BAND","x":1},"provenance":"#
            + MarketFixtures.provenance(asOf: "2026-01-01") + "}")
        let field = try MarketFixtures.decode(MarketField<MarketPolicyPoint>.self, json)
        XCTAssertNil(field.value)
    }

    // MARK: 出所・告知

    func testEcbAttributionNoticeIsCarriedAndShown() throws {
        let eu = try MarketFixtures.comparison(MarketFixtures.eurjpy).countries[0]
        let provenance = try XCTUnwrap(eu.policyRate.current.value?.provenance)
        XCTAssertEqual(provenance.attribution?.source, "欧州中央銀行(ECB)")
        XCTAssertEqual(provenance.attribution?.notice, "この情報は ECB のウェブサイトで無料で入手できます。")
        XCTAssertTrue(eu.provenances.contains { $0.attribution?.notice != nil })
    }

    func testProvenancesAreUnique() throws {
        let us = try usdjpy().countries[0]
        let names = us.provenances.map { $0.sourceName + ($0.attribution?.notice ?? "") }
        XCTAssertEqual(names.count, Set(names).count)
    }

    func testEstimateFlagIsHonoredIfEverTrue() throws {
        let json = MarketFixtures.provenance(asOf: "2026-01-01").replacingOccurrences(of: #""is_estimate":false"#, with: #""is_estimate":true"#)
        XCTAssertTrue(try MarketFixtures.decode(MarketProvenance.self, json).isEstimate)
    }

    func testDayFormatting() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(MarketAnalysisFormat.day("2026-10-30", timeZone: tokyo), "2026-10-30")
        XCTAssertEqual(MarketAnalysisFormat.day("2026-12-18T20:00:00.000Z", timeZone: tokyo), "2026-12-19")
        XCTAssertEqual(MarketAnalysisFormat.day("garbage-value-here", timeZone: tokyo), "garbage-va")
    }

    // MARK: 文言

    func testProvisionalTextsAreMarkedAndMentionIndependentCalculation() {
        for text in MarketAnalysisText.provisionalTexts {
            XCTAssertTrue(text.hasPrefix(MarketAnalysisText.provisionalMark), text)
        }
        XCTAssertTrue(MarketAnalysisText.independentCalculationNote.contains("独立した計算結果"))
    }

    func testEveryFailureHasText() {
        let failures: [MarketAnalysisFailure] = [.notConfigured, .unauthorized, .forbidden, .notEntitled, .dataRightsUnconfirmed, .notFound,
                                                 .rateLimited, .validation, .serverUnavailable, .transport, .decoding, .unexpectedStatus(500), .allFetchesFailed, .unknown]
        for failure in failures {
            XCTAssertFalse(MarketAnalysisText.failureText(failure).isEmpty)
        }
    }

    // MARK: 失敗の分類

    func testFailureClassification() {
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.transport("x")), .transport)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.decoding("x")), .decoding)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.unexpectedStatus(418)), .unexpectedStatus(418))
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .unauthorized, message: "", httpStatus: 401)), .unauthorized)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .featureNotEntitled, message: "", httpStatus: 403)), .notEntitled)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .dataRightsUnconfirmed, message: "", httpStatus: 403)), .dataRightsUnconfirmed)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .fxPairNotFound, message: "", httpStatus: 404)), .notFound)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .rateLimited, message: "", httpStatus: 429)), .rateLimited)
        XCTAssertEqual(MarketAnalysisFailure.classify(APIError.server(code: .serviceUnavailable, message: "", httpStatus: 503)), .serverUnavailable)
        XCTAssertEqual(MarketAnalysisFailure.classify(NSError(domain: "x", code: 1)), .unknown)
        let wrapped = APIErrorWithReason(underlying: .server(code: .rateLimited, message: "", httpStatus: 429), reason: "r", writeMode: nil)
        XCTAssertEqual(MarketAnalysisFailure.classify(wrapped), .rateLimited)
        XCTAssertTrue(MarketAnalysisFailure.transport.isRetryable)
        XCTAssertFalse(MarketAnalysisFailure.notEntitled.isRetryable)
    }

    func testPairMapping() throws {
        XCTAssertEqual(MarketPair(symbol: "usdjpy")?.base, .us)
        XCTAssertEqual(MarketPair(symbol: "EURUSD")?.quote, .us)
        XCTAssertNil(MarketPair(symbol: "NZDUSD"))
        XCTAssertEqual(MarketPair(symbol: "GBPUSD")?.base, .gb)
        XCTAssertEqual(MarketPair(symbol: "AUDUSD")?.base, .au)
        XCTAssertEqual(MarketPair(symbol: "USDCAD")?.quote, .ca)
        XCTAssertNil(MarketPair(symbol: "USDUSD"))
        XCTAssertNil(MarketPair(symbol: "USD"))
    }
}
