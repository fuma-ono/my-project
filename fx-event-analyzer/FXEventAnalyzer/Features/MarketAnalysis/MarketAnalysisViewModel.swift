import Combine
import Foundation

/// 表示を止める理由(ゲート)。どのゲートに載せるかはオーナー判断 M7 が未決のため、理由の型だけ持つ。
enum MarketGateReason: Equatable {
    /// プラン・機能の権限がない。
    case notEntitled
    /// 公開前(別ゲートで閉じている)。M7 が決まるまでの仮の入口。
    case rolloutClosed
    /// データの利用権が未確認。
    case dataRightsUnconfirmed
}

/// 準備中の理由。架空の値は描かない。
enum MarketPreparingReason: Equatable {
    /// 米・日・欧の 3 か国の外の通貨を含むペア(対応表に無い)。
    case unsupportedPair
    /// 取得はできたが、値がひとつも無い。
    case noData
}

enum MarketAnalysisState: Equatable {
    case loading
    /// 成功。一部欠損があるかは `MarketComparison.hasMissingData`(欠損の理由は各項目の `MarketField.missing`)。
    case loaded(MarketComparison)
    case gated(MarketGateReason)
    case error(MarketAnalysisFailure)
    case preparing(MarketPreparingReason)
}

@MainActor
final class MarketAnalysisViewModel: ObservableObject {
    @Published private(set) var state: MarketAnalysisState = .loading

    let pairSymbol: String
    private let service: MarketAnalysisProviding
    private let gate: () -> MarketGateReason?

    /// - gate: 表示してよいなら nil、閉じているなら理由。既定は常に開(ゲートの決定は M7 待ち)。
    init(
        pairSymbol: String,
        service: MarketAnalysisProviding,
        gate: @escaping () -> MarketGateReason? = { nil }
    ) {
        self.pairSymbol = pairSymbol
        self.service = service
        self.gate = gate
    }

    func load() async {
        if let reason = gate() {
            state = .gated(reason)
            return
        }
        guard MarketPair(symbol: pairSymbol) != nil else {
            state = .preparing(.unsupportedPair)
            return
        }
        state = .loading
        do {
            let comparison = try await service.loadComparison(pairSymbol: pairSymbol)
            state = Self.state(for: comparison)
        } catch let error as MarketAnalysisServiceError {
            switch error {
            case .unsupportedPair: state = .preparing(.unsupportedPair)
            }
        } catch {
            let failure = MarketAnalysisFailure.classify(error)
            // この API の 404 は未対応のペア(FX_PAIR_NOT_FOUND)。
            state = failure == .notFound ? .preparing(.unsupportedPair) : Self.state(for: failure)
        }
    }

    /// 取得した比較から状態を決める。値がひとつも無ければ、一時的な読み取り失敗なら失敗、そうでなければ準備中。
    static func state(for comparison: MarketComparison) -> MarketAnalysisState {
        if comparison.hasAnyData { return .loaded(comparison) }
        return comparison.hasTemporaryFailures ? .error(.allFetchesFailed) : .preparing(.noData)
    }

    static func state(for failure: MarketAnalysisFailure) -> MarketAnalysisState {
        switch failure {
        case .notEntitled: return .gated(.notEntitled)
        case .dataRightsUnconfirmed: return .gated(.dataRightsUnconfirmed)
        default: return .error(failure)
        }
    }
}
