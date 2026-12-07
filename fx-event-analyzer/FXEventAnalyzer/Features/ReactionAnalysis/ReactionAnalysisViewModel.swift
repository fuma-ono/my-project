import Combine
import Foundation

// MARK: - 画面向けモデル

/// 引き継ぎ情報(派生でないデータ)。数値なしの状態でも出せる範囲だけ。
struct ReactionAnalysisEventSummary: Equatable {
    let name: String
    let countryCode: String
    let currencyCode: String?
    let releaseDatetime: Date
    let releaseDatetimePrecision: ReactionReleasePrecision
    let fxPairSymbol: String?
    let selectablePairs: [ReactionAnalysisSelectablePair]

    init?(response: ReactionAnalysisResponse) {
        guard let event = response.event else { return nil }
        name = event.name
        countryCode = event.countryCode
        currencyCode = event.currencyCode
        releaseDatetime = event.releaseDatetime
        releaseDatetimePrecision = event.releaseDatetimePrecision
        fxPairSymbol = response.fxPair?.symbol
        selectablePairs = response.selectablePairs
    }
}

/// 数値ありの画面向けモデル。**派生 pips の生の値(Double)は公開しない**。公開するのは表示規則を通した
/// `ReactionAnalysisWindowDisplay`(丸め・ゼロ・符号の注記・位置の手がかり)だけ。
/// L17 により、`ReactionAnalysisDisplayPolicy.derivedValuesVisible` が false の間は、ViewModel はこれを作らない。
struct ReactionAnalysisPresentation: Equatable {
    let summary: ReactionAnalysisEventSummary
    let windows: [ReactionAnalysisWindowDisplay]

    /// 分類の対象の窓(参考窓を除く)がすべて「データ不足のため判定できません」のとき true。
    var isEntirelyInsufficient: Bool {
        let classifiable = windows.filter { $0.outcome != .referenceOnly }
        return !classifiable.isEmpty && classifiable.allSatisfy { $0.outcome == .undeterminedInsufficientData }
    }

    init(summary: ReactionAnalysisEventSummary, windows: [ReactionAnalysisWindowDisplay]) {
        self.summary = summary
        self.windows = windows
    }

    init?(response: ReactionAnalysisResponse) {
        guard let summary = ReactionAnalysisEventSummary(response: response) else { return nil }
        let basis = ReactionAnalysisMeasureBasis(response.meta?.measureBases)
        let direction = response.initial?.direction
        self.init(
            summary: summary,
            windows: response.windows.map {
                ReactionAnalysisDisplayRules.display(for: $0, initialDirection: direction, basis: basis)
            }
        )
    }
}

// MARK: - 状態

enum ReactionAnalysisGate: Equatable {
    /// 403 DATA_RIGHTS_UNCONFIRMED。
    case dataRightsUnconfirmed
    /// 404 NOT_FOUND(価格機能フラグ OFF)。
    case featureUnavailable
}

enum ReactionAnalysisNotFound: Equatable {
    case event
    case fxPair
}

enum ReactionAnalysisState: Equatable {
    case loading
    /// 権利ゲート(数値は一切無い)。
    case gated(ReactionAnalysisGate)
    /// 200 だが、派生値は載せない(方針 `derivedValuesVisible` が false)。引き継ぎ情報のみ。
    case loadedWithoutNumbers(ReactionAnalysisEventSummary)
    /// 200 で数値あり(方針が true のときだけ)。
    case loaded(ReactionAnalysisPresentation)
    /// 200 で数値あり、かつ分類の対象の窓がすべてデータ不足。
    case insufficientData(ReactionAnalysisPresentation)
    /// 200 available:false(VIEW_ADVANCED_STATS なし。ロック表示)。
    case locked
    /// 200 だが使えるペアが無い(fx_pair が null)。
    case noPair
    /// 403 FEATURE_NOT_ENTITLED。
    case notEntitled
    case unauthorized
    case notFound(ReactionAnalysisNotFound)
    case invalidRequest
    case notConfigured
    /// 通信失敗・デコード失敗・分類できない応答。文言は未決(UXQ-16 ほか)のため、分類だけを持つ。
    case error(ReactionAnalysisFailure)
}

// MARK: - ViewModel

/// Y1 の ViewModel(画面なし・入口なし)。`GET /events/{id}/reaction-analysis` を 1 回読んで状態に落とす。
@MainActor
final class ReactionAnalysisViewModel: ObservableObject {
    @Published private(set) var state: ReactionAnalysisState = .loading

    let eventId: String
    let fxPairId: String?
    private let service: ReactionAnalysisServicing
    private let derivedValuesVisible: Bool

    init(
        service: ReactionAnalysisServicing,
        eventId: String,
        fxPairId: String?,
        derivedValuesVisible: Bool = ReactionAnalysisDisplayPolicy.derivedValuesVisible
    ) {
        self.service = service
        self.eventId = eventId
        self.fxPairId = fxPairId
        self.derivedValuesVisible = derivedValuesVisible
    }

    func load() async {
        state = .loading
        do {
            let response = try await service.fetch(eventId: eventId, fxPairId: fxPairId)
            state = Self.state(for: response, derivedValuesVisible: derivedValuesVisible)
        } catch {
            state = Self.state(forFailure: ReactionAnalysisFailure.classify(error))
        }
    }

    nonisolated static func state(forFailure failure: ReactionAnalysisFailure) -> ReactionAnalysisState {
        switch failure {
        case .dataRightsUnconfirmed: return .gated(.dataRightsUnconfirmed)
        case .featureUnavailable: return .gated(.featureUnavailable)
        case .notEntitled: return .notEntitled
        case .unauthorized: return .unauthorized
        case .eventNotFound: return .notFound(.event)
        case .fxPairNotFound: return .notFound(.fxPair)
        case .invalidRequest: return .invalidRequest
        case .notConfigured: return .notConfigured
        case .transport, .decoding, .unexpected: return .error(failure)
        }
    }

    nonisolated static func state(for response: ReactionAnalysisResponse, derivedValuesVisible: Bool) -> ReactionAnalysisState {
        guard response.available else { return .locked }
        guard response.fxPair != nil else { return .noPair }
        // 派生値を載せない方針の間は、応答の窓・ラベル・pips をここで捨てる(引き継ぎ情報だけ残す)。
        guard derivedValuesVisible else {
            guard let summary = ReactionAnalysisEventSummary(response: response) else { return .error(.decoding) }
            return .loadedWithoutNumbers(summary)
        }
        guard let presentation = ReactionAnalysisPresentation(response: response) else { return .error(.decoding) }
        return presentation.isEntirelyInsufficient ? .insufficientData(presentation) : .loaded(presentation)
    }
}
