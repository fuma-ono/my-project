import Foundation

/// 画面向けモデルに派生 pips(DP-1〜DP-9)を載せるかの方針。
///
/// オーナー決定 2026-11-30 (1) L17: 「派生 pips はすべて隠す。帯の pips も同じ権利の問いの下にあり、隠す。
/// 『ラベルは出して数値だけ隠す』状態にはしない。画面は数値が無くても成立させる。権利確認後に見直す余地を残す。」
/// そのため既定は false。false の間、ViewModel は 200 が来ても数値なしの状態(引き継ぎ情報のみ)にする。
/// 権利確認後に見直すときは、この値ではなく ViewModel の引数で切り替える(テストはこの引数を使う)。
enum ReactionAnalysisDisplayPolicy {
    static let derivedValuesVisible = false
}

// MARK: - pips の値(2 桁に丸め、ゼロは符号なし)

enum ReactionAnalysisPipsSign: Equatable {
    case zero
    case positive
    case negative
}

/// 2 桁に丸めた pips(DQ-9)。丸めて 0 のときは符号なしの「0.00」(「+0.00」「−0.00」を作らない)。
/// JSON の -0 は 0 として届く(丸め後の符号は失われる)ので、ゼロは方向の根拠に使わない。
struct ReactionAnalysisPipsValue: Equatable {
    /// 符号つきの 1/100 単位(例 -1.234 → -123)。
    let hundredths: Int

    /// nil・非有限(NaN / ∞)・極端に大きい値は値なし(0 で埋めない)。
    init?(_ raw: Double?) {
        guard let raw, raw.isFinite else { return nil }
        let scaled = (raw * 100).rounded(.toNearestOrAwayFromZero)
        guard abs(scaled) < 1e12 else { return nil }
        self.hundredths = Int(scaled)
    }

    var sign: ReactionAnalysisPipsSign {
        hundredths == 0 ? .zero : (hundredths > 0 ? .positive : .negative)
    }

    var isZero: Bool { hundredths == 0 }

    /// 符号なしの絶対値の文字列(例 "6.00"、ゼロは "0.00")。
    var magnitudeText: String {
        let magnitude = abs(hundredths)
        return String(format: "%ld.%02ld", magnitude / 100, magnitude % 100)
    }

    /// 暫定の文字列: ゼロ → "0.00"(決定済み)、負 → "-" + 絶対値、正 → 絶対値(正の「+」の有無は未決。View が `sign` で決める)。
    var text: String {
        switch sign {
        case .zero: return ReactionAnalysisTexts.zero
        case .positive: return magnitudeText
        case .negative: return "-" + magnitudeText
        }
    }
}

// MARK: - 値の基準(meta.measure_bases)

/// `meta.measure_bases` の確認(DQ-10)。欠落・未知の基準名は「確認できない」(推測しない)。
struct ReactionAnalysisMeasureBasis: Equatable {
    static let knownBandBasis = "LAST_CLOSE_MINUS_P0"
    static let knownEndValueBasis = "MEDIAN_OF_LAST_3_CLOSES_MINUS_P0"

    let bandKnown: Bool
    let endValueKnown: Bool

    init(_ bases: ReactionAnalysisMeasureBases?) {
        bandKnown = bases?.pips == Self.knownBandBasis
        endValueKnown = bases?.endValuePips == Self.knownEndValueBasis
    }
}

// MARK: - 窓ごとの表示結果

/// 位置の手がかり(R37 案 I)。窓末が P0 のどちら側かを、ラベルと `initial.direction` から言える範囲だけで表す。
enum ReactionAnalysisPositionCue: Equatable {
    case upperSideOfP0
    case lowerSideOfP0
}

enum ReactionAnalysisWindowOutcome: Equatable {
    /// 分類できた(label。未知のラベルは `.unknown`)。
    case classified(ReactionClassLabel)
    /// 分類できず、理由がデータの欠け。文は `ReactionAnalysisTexts.insufficientData`。
    case undeterminedInsufficientData
    /// 分類できず、理由はデータの欠けではない(SMALL_INITIAL など)。理由の文は UI・法務で未決のため理由コードだけ持つ。
    case undetermined(ReactionReason?)
    /// 窓が未確定(「確定前」)。数値なし。
    case pending
    /// 1・5 分の参考窓(分類の対象外)。
    case referenceOnly
    /// 未知の classification_status(汎用の表示にフォールバック)。数値なし。
    case unrecognized(String)
}

struct ReactionAnalysisWindowDisplay: Equatable {
    let minutes: Int
    let outcome: ReactionAnalysisWindowOutcome
    /// 帯の値(既存 pips)。欠け・出さない行は nil(0 を作らない)。
    let bandValue: ReactionAnalysisPipsValue?
    /// 帯の基準名が確認できないとき「判定基準を確認できません」(帯の値の名前は付けない)。
    let bandBasisNotice: String?
    /// 展開部の値『発表直前との差(直近3分の中央値)』。欠けた項目は出さない(nil)。基準が確認できないときも nil。
    let endValue: ReactionAnalysisPipsValue?
    /// 展開部の値があるのに基準を確認できないとき「判定基準を確認できません」。
    let endValueNotice: String?
    /// 符号の注記。方向が異なるときだけ。
    let signNote: String?
    let positionCue: ReactionAnalysisPositionCue?
}

// MARK: - 純ロジック

enum ReactionAnalysisDisplayRules {
    /// 符号の注記を出すか(DQ-8)。2 桁に丸めて、どちらも 0 でなく、符号が異なるときだけ。
    /// どちらかが 0.00 なら食い違いではない。大きさの差が大きいだけでは出さない。
    static func signMismatchApplies(band: ReactionAnalysisPipsValue?, endValue: ReactionAnalysisPipsValue?) -> Bool {
        guard let band, let endValue, !band.isZero, !endValue.isZero else { return false }
        return band.sign != endValue.sign
    }

    /// 位置の手がかり(DQ-4・DQ-17・DQ-18)。
    ///  - 言えるのはラベルと `initial.direction` の範囲だけ: CONTINUATION・PULLBACK = 初動と同じ側、REVERSAL = 初動と逆側。
    ///  - FULL_RETRACE(Y3)・UNDETERMINED・未知のラベルでは出さない。direction が UP / DOWN でないときも出さない。
    ///  - 帯の値が欠けたとき(DQ-18)、帯の値が 0.00 のとき、展開部の値が 0.00 のとき(R37 案 I)は出さない。
    ///    ゼロを方向・位置の根拠に使わない。
    static func positionCue(
        label: ReactionClassLabel?,
        direction: ReactionDirection?,
        band: ReactionAnalysisPipsValue?,
        endValue: ReactionAnalysisPipsValue?
    ) -> ReactionAnalysisPositionCue? {
        guard let band, !band.isZero else { return nil }
        if let endValue, endValue.isZero { return nil }
        guard let label, let direction else { return nil }
        let sameSide: Bool
        switch label {
        case .continuation, .pullback: sameSide = true
        case .reversal: sameSide = false
        case .fullRetrace, .undetermined, .unknown: return nil
        }
        switch (direction, sameSide) {
        case (.up, true), (.down, false): return .upperSideOfP0
        case (.down, true), (.up, false): return .lowerSideOfP0
        case (.flat, _), (.unknown, _): return nil
        }
    }

    /// 理由がデータの欠けか(「データ不足のため判定できません」を当てる理由)。
    /// 注意: この集合は y1_api_design_v5_2 3.4 の「提案(確認を依頼)」= DQ-28(確認待ち)。
    /// SMALL_INITIAL・NO_INITIAL_MOVE・RELEASE_TIME_NOT_EXACT は欠損ではなく定義上の結果なので当てない。
    /// DQ-28 の回答で範囲が変わったら、この関数だけを直す。
    static func isDataShortage(_ reason: ReactionReason?) -> Bool {
        switch reason {
        case .some(.noPriceData), .some(.missingBars), .some(.baselineUnavailable): return true
        default: return false
        }
    }

    /// 1 つの窓の表示結果(AR-1〜AR-9 のうち、文書で確定している部分)。
    static func display(
        for window: ReactionAnalysisWindow,
        initialDirection: ReactionDirection?,
        basis: ReactionAnalysisMeasureBasis
    ) -> ReactionAnalysisWindowDisplay {
        let band = ReactionAnalysisPipsValue(window.pips)
        let bandNotice: (ReactionAnalysisPipsValue?) -> String? = { value in
            (value != nil && !basis.bandKnown) ? ReactionAnalysisTexts.measureBasisUnknown : nil
        }

        switch window.classificationStatus {
        case .classified:
            // AR-1・AR-2。
            let end = ReactionAnalysisPipsValue(window.endValuePips)
            let shownEnd = basis.endValueKnown ? end : nil
            let endNotice = (end != nil && !basis.endValueKnown) ? ReactionAnalysisTexts.measureBasisUnknown : nil
            let note = (basis.bandKnown && basis.endValueKnown && signMismatchApplies(band: band, endValue: end))
                ? ReactionAnalysisTexts.signMismatchNote : nil
            // 位置の手がかりは、基準が未確認で数値を出さない場合も 0 の判定には元の値を使う(出さない側に倒す)。
            let cue = positionCue(label: window.label, direction: initialDirection, band: band, endValue: end)
            return ReactionAnalysisWindowDisplay(
                minutes: window.minutes,
                outcome: .classified(window.label ?? .unknown("")),
                bandValue: band,
                bandBasisNotice: bandNotice(band),
                endValue: shownEnd,
                endValueNotice: endNotice,
                signNote: note,
                positionCue: cue
            )

        case .undetermined:
            // AR-3・AR-4・AR-5。判定値の項目は出さない。
            let outcome: ReactionAnalysisWindowOutcome = isDataShortage(window.reason)
                ? .undeterminedInsufficientData : .undetermined(window.reason)
            // 非 EXACT(RELEASE_TIME_NOT_EXACT)の窓の pips は表示しない(提案。DQ-22 は未決のため、出さない側に倒す)。
            let shownBand = window.reason == .releaseTimeNotExact ? nil : band
            return ReactionAnalysisWindowDisplay(
                minutes: window.minutes,
                outcome: outcome,
                bandValue: shownBand,
                bandBasisNotice: bandNotice(shownBand),
                endValue: nil,
                endValueNotice: nil,
                signNote: nil,
                positionCue: nil
            )

        case .pending:
            // AR-6・AR-7。「確定前」。pips は出さない(提案。DQ-23 は未決のため、出さない側に倒す)。
            return ReactionAnalysisWindowDisplay(
                minutes: window.minutes,
                outcome: .pending,
                bandValue: nil,
                bandBasisNotice: nil,
                endValue: nil,
                endValueNotice: nil,
                signNote: nil,
                positionCue: nil
            )

        case .referenceOnly:
            // AR-8・AR-9。参考として pips だけ。判定値・分類名・根拠は作らない。pips が無ければ項目なし(bandValue が nil)。
            return ReactionAnalysisWindowDisplay(
                minutes: window.minutes,
                outcome: .referenceOnly,
                bandValue: band,
                bandBasisNotice: bandNotice(band),
                endValue: nil,
                endValueNotice: nil,
                signNote: nil,
                positionCue: nil
            )

        case .unknown(let raw):
            return ReactionAnalysisWindowDisplay(
                minutes: window.minutes,
                outcome: .unrecognized(raw),
                bandValue: nil,
                bandBasisNotice: nil,
                endValue: nil,
                endValueNotice: nil,
                signNote: nil,
                positionCue: nil
            )
        }
    }
}
