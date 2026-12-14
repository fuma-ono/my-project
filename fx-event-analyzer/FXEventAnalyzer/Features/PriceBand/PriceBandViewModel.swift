import Combine
import Foundation

/// 価格帯分析のデータの取り先。実装は今はモックだけ(`MockPriceBandDataSource`)。
/// 実 API への接続(`GET /fx-pairs/{id}/technical` を呼ぶ薄いアダプタ)は、価格の権利確認まで書かない(保留)。
protocol PriceBandDataSource {
    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse
}

/// 価格帯分析の ViewModel。状態遷移と時間足の切り替えだけを持つ(View なし)。
/// 時間足を切り替えたら取り直し、途中で切り替わった古い結果は捨てる。
@MainActor
final class PriceBandViewModel: ObservableObject {
    @Published private(set) var state: PriceBandState = .preparing(.notLoaded)
    @Published private(set) var selectedTimeframe: PriceBandTimeframe = PriceBandTimeframe.initial

    /// 選べる時間足(候補の全部。未決の範囲は PriceBandTimeframe に記録)。
    let timeframeOptions: [PriceBandTimeframe] = PriceBandTimeframe.allCases

    private let dataSource: PriceBandDataSource
    private let maxChartCandles: Int
    private(set) var loadTask: Task<Void, Never>?
    private var generation = 0

    init(dataSource: PriceBandDataSource, maxChartCandles: Int = PriceBandChartShaper.defaultMaxCandles) {
        self.dataSource = dataSource
        self.maxChartCandles = maxChartCandles
    }

    /// 時間足を選ぶ。同じ時間足なら何もしない。
    func select(_ timeframe: PriceBandTimeframe) {
        guard timeframe != selectedTimeframe else { return }
        selectedTimeframe = timeframe
        load()
    }

    func load() {
        loadTask?.cancel()
        generation += 1
        if selectedTimeframe.isSupportedByServer {
            state = .loading
        } else {
            state = .preparing(.timeframeNotSupported)
        }
        loadTask = Task { await fetch() }
    }

    /// 取得して状態を更新する(テストから直接呼べる)。
    func fetch() async {
        let requested = selectedTimeframe
        let token = generation
        guard let apiTimeframe = requested.apiTimeframe else {
            state = .preparing(.timeframeNotSupported)
            return
        }
        do {
            let response = try await dataSource.fetchTechnical(timeframe: apiTimeframe)
            guard isCurrent(requested: requested, token: token) else { return }
            switch PriceBandMapper.map(response, timeframe: requested, maxChartCandles: maxChartCandles) {
            case .snapshot(let snapshot):
                state = .loaded(snapshot)
            case .insufficient(let reason):
                state = .insufficientData(reason)
            }
        } catch {
            guard isCurrent(requested: requested, token: token) else { return }
            state = PriceBandErrorClassifier.state(forError: error)
        }
    }

    private func isCurrent(requested: PriceBandTimeframe, token: Int) -> Bool {
        !Task.isCancelled && requested == selectedTimeframe && token == generation
    }
}
