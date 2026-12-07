import XCTest
@testable import FXEventAnalyzer

/// 決定済み文言の定数と、表示規則の純ロジック(DQ-4・8・9・10・17・18・26、AR-1〜AR-9)。
final class ReactionAnalysisDisplayRulesTests: XCTestCase {
    private let knownBasis = ReactionAnalysisMeasureBasis(
        ReactionAnalysisMeasureBases(pips: "LAST_CLOSE_MINUS_P0", endValuePips: "MEDIAN_OF_LAST_3_CLOSES_MINUS_P0")
    )
    private let unknownBasis = ReactionAnalysisMeasureBasis(nil)

    private func window(
        _ minutes: Int = 15,
        pips: Double? = nil,
        end: Double? = nil,
        status: ReactionClassificationStatus,
        label: ReactionClassLabel? = nil,
        reason: ReactionReason? = nil
    ) -> ReactionAnalysisWindow {
        ReactionAnalysisWindow(
            minutes: minutes, dataStatus: .available, pips: pips, closePrice: nil, highPips: nil, lowPips: nil, rangePips: nil,
            endValuePips: end, classificationStatus: status, label: label, reason: reason, evidence: nil, overlap: nil
        )
    }

    private func display(
        _ window: ReactionAnalysisWindow,
        direction: ReactionDirection? = .up,
        basis: ReactionAnalysisMeasureBasis? = nil
    ) -> ReactionAnalysisWindowDisplay {
        ReactionAnalysisDisplayRules.display(for: window, initialDirection: direction, basis: basis ?? knownBasis)
    }

    // MARK: 決定済み文言(文書どおりの一字一句)

    func testDecidedTextsAreExactlyAsInTheDocuments() {
        XCTAssertEqual(ReactionAnalysisTexts.signMismatchNote, "表示値と分類判定値で、方向が異なっています。")
        XCTAssertEqual(ReactionAnalysisTexts.zero, "0.00")
        XCTAssertEqual(ReactionAnalysisTexts.insufficientData, "データ不足のため判定できません")
        XCTAssertEqual(ReactionAnalysisTexts.measureBasisUnknown, "判定基準を確認できません")
        XCTAssertEqual(ReactionAnalysisTexts.endValueName, "発表直前との差(直近3分の中央値)")
    }

    // MARK: pips の値(丸め・ゼロ)

    func testPipsValueRoundsToTwoDecimals() {
        XCTAssertEqual(ReactionAnalysisPipsValue(1.234)?.text, "1.23")
        XCTAssertEqual(ReactionAnalysisPipsValue(6.0)?.text, "6.00")
        XCTAssertEqual(ReactionAnalysisPipsValue(-1.5)?.text, "-1.50")
        XCTAssertEqual(ReactionAnalysisPipsValue(-1.5)?.magnitudeText, "1.50")
        XCTAssertEqual(ReactionAnalysisPipsValue(-1.5)?.sign, .negative)
        XCTAssertEqual(ReactionAnalysisPipsValue(0.01)?.sign, .positive)
    }

    func testZeroIsUnsignedAndNeverSigned() {
        for raw in [0.0, -0.0, 0.004, -0.004] {
            let value = ReactionAnalysisPipsValue(raw)
            XCTAssertEqual(value?.sign, .zero, "raw=\(raw)")
            XCTAssertEqual(value?.text, "0.00", "raw=\(raw)")
            XCTAssertEqual(value?.magnitudeText, "0.00", "raw=\(raw)")
        }
    }

    func testMissingOrNonFiniteIsNilNotZero() {
        XCTAssertNil(ReactionAnalysisPipsValue(nil))
        XCTAssertNil(ReactionAnalysisPipsValue(Double.nan))
        XCTAssertNil(ReactionAnalysisPipsValue(Double.infinity))
    }

    // MARK: 符号の注記(DQ-8)

    func testSignNoteOnlyWhenDirectionsDifferAndNeitherIsZero() {
        func apply(_ band: Double?, _ end: Double?) -> Bool {
            ReactionAnalysisDisplayRules.signMismatchApplies(
                band: ReactionAnalysisPipsValue(band), endValue: ReactionAnalysisPipsValue(end)
            )
        }
        XCTAssertTrue(apply(1.2, -0.8))
        XCTAssertTrue(apply(-1.2, 0.8))
        XCTAssertFalse(apply(1.2, 0.8))
        XCTAssertFalse(apply(-1.2, -0.8))
        // どちらかが丸めて 0 なら食い違いではない。
        XCTAssertFalse(apply(0.0, -0.8))
        XCTAssertFalse(apply(1.2, 0.0))
        XCTAssertFalse(apply(0.004, -0.8))
        XCTAssertFalse(apply(1.2, -0.004))
        // 欠けているときは比べられない。
        XCTAssertFalse(apply(nil, -0.8))
        XCTAssertFalse(apply(1.2, nil))
        // 大きさの差が大きいだけでは出さない。
        XCTAssertFalse(apply(0.01, 50.0))
    }

    // MARK: 位置の手がかり(DQ-4・DQ-17・DQ-18)

    private func cue(
        _ label: ReactionClassLabel?, _ direction: ReactionDirection?, band: Double? = 3.0, end: Double? = 2.0
    ) -> ReactionAnalysisPositionCue? {
        ReactionAnalysisDisplayRules.positionCue(
            label: label, direction: direction,
            band: ReactionAnalysisPipsValue(band), endValue: ReactionAnalysisPipsValue(end)
        )
    }

    func testPositionCueFollowsLabelAndInitialDirectionOnly() {
        XCTAssertEqual(cue(.continuation, .up), .upperSideOfP0)
        XCTAssertEqual(cue(.continuation, .down), .lowerSideOfP0)
        XCTAssertEqual(cue(.pullback, .up), .upperSideOfP0)
        XCTAssertEqual(cue(.pullback, .down), .lowerSideOfP0)
        XCTAssertEqual(cue(.reversal, .up), .lowerSideOfP0)
        XCTAssertEqual(cue(.reversal, .down), .upperSideOfP0)
    }

    /// FULL_RETRACE は位置の手がかりを出さない(Y3)。分類なし・未知・方向なしも出さない。
    func testNoPositionCueForFullRetraceUndeterminedUnknownOrNoDirection() {
        XCTAssertNil(cue(.fullRetrace, .up))
        XCTAssertNil(cue(.fullRetrace, .down))
        XCTAssertNil(cue(.undetermined, .up))
        XCTAssertNil(cue(.unknown("X"), .up))
        XCTAssertNil(cue(nil, .up))
        XCTAssertNil(cue(.continuation, .flat))
        XCTAssertNil(cue(.continuation, .unknown("X")))
        XCTAssertNil(cue(.continuation, nil))
    }

    /// R37 案 I: 帯の値が 0.00、または展開部の値が 0.00 のとき出さない。帯の値が欠けたときも出さない。
    func testNoPositionCueWhenBandIsZeroEndIsZeroOrBandMissing() {
        XCTAssertNil(cue(.continuation, .up, band: 0.0, end: 2.0))
        XCTAssertNil(cue(.continuation, .up, band: 0.004, end: 2.0))
        XCTAssertNil(cue(.continuation, .up, band: 3.0, end: 0.0))
        XCTAssertNil(cue(.continuation, .up, band: 3.0, end: -0.004))
        XCTAssertNil(cue(.continuation, .up, band: nil, end: 2.0))
        // 展開部の値が欠けているだけでは抑止しない(文書の抑止条件にない)。
        XCTAssertEqual(cue(.continuation, .up, band: 3.0, end: nil), .upperSideOfP0)
    }

    // MARK: 窓ごとの表示(AR-1〜AR-9)

    func testAR1BandAndEndValueShownWithSignNoteWhenDirectionsDiffer() {
        let d = display(window(pips: 1.2, end: -0.8, status: .classified, label: .fullRetrace))
        XCTAssertEqual(d.outcome, .classified(.fullRetrace))
        XCTAssertEqual(d.bandValue?.text, "1.20")
        XCTAssertEqual(d.endValue?.text, "-0.80")
        XCTAssertEqual(d.signNote, "表示値と分類判定値で、方向が異なっています。")
        XCTAssertNil(d.positionCue, "FULL_RETRACE は位置の手がかりを出さない")
        XCTAssertNil(d.bandBasisNotice)
        XCTAssertNil(d.endValueNotice)
    }

    func testAR1NoSignNoteWhenDirectionsAgree() {
        let d = display(window(pips: 6.0, end: 5.8, status: .classified, label: .continuation))
        XCTAssertNil(d.signNote)
        XCTAssertEqual(d.positionCue, .upperSideOfP0)
    }

    func testAR1ZeroIsUnsignedAndSuppressesCueAndNote() {
        let bandZero = display(window(pips: 0.0, end: -0.8, status: .classified, label: .reversal))
        XCTAssertEqual(bandZero.bandValue?.text, "0.00")
        XCTAssertNil(bandZero.signNote)
        XCTAssertNil(bandZero.positionCue)
        let endZero = display(window(pips: 2.0, end: -0.0, status: .classified, label: .reversal))
        XCTAssertEqual(endZero.endValue?.text, "0.00")
        XCTAssertNil(endZero.signNote)
        XCTAssertNil(endZero.positionCue)
    }

    /// measure_bases が欠落・未知のとき: 展開部の値は出さず「判定基準を確認できません」。帯の値の名前は付けない。注記も出さない。
    func testAR1UnknownOrMissingMeasureBasesShowsNoticeInsteadOfEndValue() {
        let missing = display(window(pips: 1.2, end: -0.8, status: .classified, label: .continuation), basis: unknownBasis)
        XCTAssertNil(missing.endValue)
        XCTAssertEqual(missing.endValueNotice, "判定基準を確認できません")
        XCTAssertEqual(missing.bandBasisNotice, "判定基準を確認できません")
        XCTAssertNil(missing.signNote)

        let strange = ReactionAnalysisMeasureBasis(ReactionAnalysisMeasureBases(pips: "SOMETHING_NEW", endValuePips: "OTHER"))
        XCTAssertFalse(strange.bandKnown)
        XCTAssertFalse(strange.endValueKnown)
        let unknown = display(window(pips: 1.2, end: -0.8, status: .classified, label: .continuation), basis: strange)
        XCTAssertNil(unknown.endValue)
        XCTAssertEqual(unknown.endValueNotice, "判定基準を確認できません")
    }

    /// 展開部の値が元から無いなら(Y1 未実装の現在の応答)、基準が未知でも注意文を出さない(欠けた項目は出さない)。
    func testNoEndValueNoticeWhenEndValueIsAbsent() {
        let d = display(window(pips: 1.2, end: nil, status: .classified, label: .continuation), basis: unknownBasis)
        XCTAssertNil(d.endValue)
        XCTAssertNil(d.endValueNotice)
    }

    /// AR-2: 分類済みで pips が null。帯は数値も位置の手がかりも出さない(0 で埋めない)。展開部の値は出す。注記は出さない。
    func testAR2ClassifiedWithNullPips() {
        let d = display(window(pips: nil, end: 4.0, status: .classified, label: .continuation))
        XCTAssertEqual(d.outcome, .classified(.continuation))
        XCTAssertNil(d.bandValue)
        XCTAssertNil(d.bandBasisNotice)
        XCTAssertNil(d.positionCue)
        XCTAssertEqual(d.endValue?.text, "4.00")
        XCTAssertNil(d.signNote)
    }

    /// AR-3: 分類なし(初動が小さい等)。帯は pips あり、展開部の判定値は出さない。「データ不足」とは言わない。
    func testAR3UndeterminedSmallInitialKeepsBandAndHidesEndValue() {
        let d = display(window(pips: 1.5, end: 9.9, status: .undetermined, label: .undetermined, reason: .smallInitial))
        XCTAssertEqual(d.outcome, .undetermined(.smallInitial))
        XCTAssertEqual(d.bandValue?.text, "1.50")
        XCTAssertNil(d.endValue)
        XCTAssertNil(d.positionCue)
        XCTAssertNil(d.signNote)
    }

    func testAR3AndAR4DataShortageReasonsUseTheInsufficientDataOutcome() {
        for reason in [ReactionReason.missingBars, .baselineUnavailable, .noPriceData] {
            let d = display(window(pips: nil, status: .undetermined, label: .undetermined, reason: reason))
            XCTAssertEqual(d.outcome, .undeterminedInsufficientData, "\(reason)")
            XCTAssertNil(d.bandValue, "0 で埋めない")
            XCTAssertNil(d.endValue)
        }
        let withPips = display(window(pips: 2.0, status: .undetermined, label: .undetermined, reason: .missingBars))
        XCTAssertEqual(withPips.outcome, .undeterminedInsufficientData)
        XCTAssertEqual(withPips.bandValue?.text, "2.00")
    }

    /// データの欠けではない理由(欠損ではなく定義上の結果)は「データ不足」にしない。
    func testNonShortageReasonsAreNotInsufficientData() {
        for reason in [ReactionReason.smallInitial, .noInitialMove, .releaseTimeNotExact, .unknown("NEW")] {
            XCTAssertFalse(ReactionAnalysisDisplayRules.isDataShortage(reason), "\(reason)")
        }
        XCTAssertFalse(ReactionAnalysisDisplayRules.isDataShortage(nil))
    }

    /// AR-5: 発表時刻が EXACT でない。pips は出さない側に倒す(DQ-22 は未決)。
    func testAR5NonExactReleaseTimeHidesPips() {
        let d = display(window(pips: 3.0, status: .undetermined, label: .undetermined, reason: .releaseTimeNotExact))
        XCTAssertEqual(d.outcome, .undetermined(.releaseTimeNotExact))
        XCTAssertNil(d.bandValue)
    }

    /// AR-6・AR-7: 確定前は数値なし(保存行が先に AVAILABLE でも pips を出さない側に倒す。DQ-23 は未決)。
    func testPendingShowsNoNumbers() {
        let d = display(window(pips: 3.0, end: 2.0, status: .pending))
        XCTAssertEqual(d.outcome, .pending)
        XCTAssertNil(d.bandValue)
        XCTAssertNil(d.endValue)
    }

    /// AR-8・AR-9: 参考窓(1・5 分)は pips だけ。判定値を作らない。pips が無ければ項目なし。
    func testReferenceOnlyWindows() {
        let withPips = display(window(1, pips: 4.0, end: 3.0, status: .referenceOnly, reason: .windowTooShort))
        XCTAssertEqual(withPips.outcome, .referenceOnly)
        XCTAssertEqual(withPips.bandValue?.text, "4.00")
        XCTAssertNil(withPips.endValue)
        XCTAssertNil(withPips.positionCue)
        let none = display(window(5, pips: nil, status: .referenceOnly, reason: .windowExcludedByParams))
        XCTAssertNil(none.bandValue)
    }

    func testUnknownClassificationStatusFallsBackWithoutNumbers() {
        let d = display(window(pips: 3.0, end: 2.0, status: .unknown("NEW")))
        XCTAssertEqual(d.outcome, .unrecognized("NEW"))
        XCTAssertNil(d.bandValue)
        XCTAssertNil(d.endValue)
    }

    /// 分類済みなのに label が無い・未知のときは、汎用の分類(.unknown)として扱い、位置の手がかりを出さない。
    func testClassifiedWithMissingLabelHasNoCue() {
        let d = display(window(pips: 3.0, end: 2.0, status: .classified, label: nil))
        XCTAssertEqual(d.outcome, .classified(.unknown("")))
        XCTAssertNil(d.positionCue)
    }

    func testPolicyDefaultHidesDerivedValues() {
        XCTAssertFalse(ReactionAnalysisDisplayPolicy.derivedValuesVisible)
    }
}
