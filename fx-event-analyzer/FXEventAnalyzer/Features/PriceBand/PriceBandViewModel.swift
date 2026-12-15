import Combine
import Foundation

/// 価格帯分析のデータの取り先。実装は `MockPriceBandDataSource`(見本。既定)と `RealPriceBandDataSource`
/// (`GET /price-bands`。サーバーの `price_band_real_enabled` が true のときだけ選ぶ)。
protocol PriceBandDataSource {
    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse
}

/// 価格帯分析の ViewModel。状態遷移と時間足の切り替えだけを持つ(View なし)。
/// 時間足を切り替えたら取り直し、途中で切り替わった古い結果は捨てる。
@MainActor
final class PriceBandViewModel: ObservableObject {
    @Published private(set) var state: PriceBandState = .preparing(.notLoaded)
    @Published private(set) var selectedTimeframe: PriceBandTimeframe
    /// 直近の取得に付いた補足(実データ経路だけ。出どころ・時点・欠けている理由・発表の時刻)。
    @Published private(set) var context: PriceBandContext? = nil
    /// 利用者が自分で引いた帯(端末内だけ。`userBandsSymbol` が nil のときは常に空で、編集もできない)。
    @Published private(set) var userBands: [UserPriceBand] = []

    /// 選べる時間足(見本は候補の全部。実データは 15 分足だけ)。
    let timeframeOptions: [PriceBandTimeframe]
    /// 利用者の帯を保存する通貨ペア。nil なら編集を出さない(見本表示)。
    let userBandsSymbol: String?
    /// 端末に保存するか(見本表示のデモ編集は保存しない)。
    let persistsUserBands: Bool
    /// この画面では未対応の時間足(通信せず「準備中」)。例: 実データ経路の日足。
    let unsupportedTimeframes: Set<PriceBandTimeframe>
    var userBandsEnabled: Bool { userBandsSymbol != nil }

    private let dataSource: PriceBandDataSource
    private let maxChartCandles: Int
    private(set) var loadTask: Task<Void, Never>?
    private var generation = 0

    private let userBandStore: UserPriceBandStore

    init(
        dataSource: PriceBandDataSource,
        maxChartCandles: Int = PriceBandChartShaper.defaultMaxCandles,
        timeframeOptions: [PriceBandTimeframe] = PriceBandTimeframe.allCases,
        initialTimeframe: PriceBandTimeframe = PriceBandTimeframe.initial,
        userBandsSymbol: String? = nil,
        userBandStore: UserPriceBandStore = UserPriceBandStore(),
        unsupportedTimeframes: Set<PriceBandTimeframe> = [],
        persistsUserBands: Bool = true,
        initialUserBands: [UserPriceBand] = []
    ) {
        self.unsupportedTimeframes = unsupportedTimeframes
        self.persistsUserBands = persistsUserBands
        self.dataSource = dataSource
        self.maxChartCandles = maxChartCandles
        self.timeframeOptions = timeframeOptions
        self.selectedTimeframe = initialTimeframe
        self.userBandsSymbol = userBandsSymbol
        self.userBandStore = userBandStore
        if let userBandsSymbol, persistsUserBands {
            self.userBands = userBandStore.load(symbol: userBandsSymbol)
        } else if userBandsSymbol != nil {
            self.userBands = initialUserBands
        }
    }

    // MARK: - 利用者の帯(端末内だけ)

    /// 現在価格(読み込み済みのときだけ)を中心にした帯を足す。
    @discardableResult
    func addUserBandAroundCurrentPrice() -> UserPriceBandEditError? {
        guard let price = state.snapshot?.currentPrice else { return .invalidPrice }
        return applyUserEdit(UserPriceBandEditor.addAround(userBands, currentPrice: price))
    }

    @discardableResult
    func addUserBand(lower: Double, upper: Double, kind: PriceBandKind? = nil) -> UserPriceBandEditError? {
        applyUserEdit(UserPriceBandEditor.add(userBands, lower: lower, upper: upper, kind: kind))
    }

    @discardableResult
    func editUserBand(id: UUID, lower: Double, upper: Double, kind: PriceBandKind?) -> UserPriceBandEditError? {
        applyUserEdit(UserPriceBandEditor.edit(userBands, id: id, lower: lower, upper: upper, kind: kind))
    }

    @discardableResult
    func moveUserBand(id: UUID, direction: PriceBandMoveDirection) -> UserPriceBandEditError? {
        applyUserEdit(UserPriceBandEditor.move(userBands, id: id, direction: direction))
    }

    @discardableResult
    func resizeUserBand(id: UUID, lower: Double, upper: Double) -> UserPriceBandEditError? {
        applyUserEdit(UserPriceBandEditor.resize(userBands, id: id, lower: lower, upper: upper))
    }

    @discardableResult
    func removeUserBand(id: UUID) -> UserPriceBandEditError? {
        applyUserEdit(UserPriceBandEditor.remove(userBands, id: id))
    }

    private func applyUserEdit(_ result: Result<[UserPriceBand], UserPriceBandEditError>) -> UserPriceBandEditError? {
        guard let symbol = userBandsSymbol else { return .notFound }
        switch result {
        case .success(let bands):
            userBands = bands
            if persistsUserBands { userBandStore.save(bands, symbol: symbol) }
            return nil
        case .failure(let error):
            return error
        }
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
        if canFetch(selectedTimeframe) {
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
        guard canFetch(requested), let apiTimeframe = requested.apiTimeframe else {
            state = .preparing(.timeframeNotSupported)
            return
        }
        do {
            let response = try await dataSource.fetchTechnical(timeframe: apiTimeframe)
            guard isCurrent(requested: requested, token: token) else { return }
            context = (dataSource as? PriceBandContextProviding)?.latestContext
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

    private func canFetch(_ timeframe: PriceBandTimeframe) -> Bool {
        timeframe.isSupportedByServer && !unsupportedTimeframes.contains(timeframe)
    }

    private func isCurrent(requested: PriceBandTimeframe, token: Int) -> Bool {
        !Task.isCancelled && requested == selectedTimeframe && token == generation
    }
}
