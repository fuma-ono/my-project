import SwiftUI

/// 4 区分の「価格帯分析」。既定は見本表示(架空データ)。サーバーの `price_band_real_enabled` が true のときだけ
/// 実データ(`PriceBandEntryView` が選ぶ)。ハブの中に組み込んで使う(幅 214 の中身だけ)。
/// 現在価格からの距離(pips)・絶対価格は出さない。
struct PriceBandRootView: View {
    enum Mode: Equatable {
        /// 架空データの見本。
        case sample
        /// 実データ(15 分足、通貨ペア記号)。
        case real(symbol: String)
    }

    @StateObject private var viewModel: PriceBandViewModel
    private let mode: Mode

    init(dataSource: PriceBandDataSource = MockPriceBandDataSource(), mode: Mode = .sample) {
        self.mode = mode
        switch mode {
        case .sample:
            _viewModel = StateObject(wrappedValue: PriceBandViewModel(dataSource: dataSource))
        case .real(let symbol):
            _viewModel = StateObject(wrappedValue: PriceBandViewModel(
                dataSource: dataSource,
                timeframeOptions: [.m15],
                initialTimeframe: .m15,
                userBandsSymbol: symbol
            ))
        }
    }

    private var isSample: Bool { mode == .sample }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            StrategySectionHeaderCard(
                icon: StrategyAnalysisTab.priceRangeAnalysis.icon,
                title: "価格帯分析",
                subtitle: "価格帯ごとの傾向"
            )
            if isSample { sampleBanner } else { realBanner }
            timeframePicker
            content
        }
        .frame(width: 214)
        .accessibilityIdentifier("priceBandRoot")
        .onAppear { if case .preparing(.notLoaded) = viewModel.state { viewModel.load() } }
    }

    private var sampleBanner: some View {
        VStack(alignment: .leading, spacing: 2) {
            NotoText.text("見本表示", size: 8.5).foregroundStyle(V5P.cyan)
            NotoText.text("この画面は架空のデータによる見本です。実際の価格・相場ではありません。", size: 6.5)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("priceBandSampleBanner")
    }

    /// 実データの注記(推定であること・時点・欠けている理由)。AI/LLM は使っていないことも示す。
    private var realBanner: some View {
        VStack(alignment: .leading, spacing: 2) {
            NotoText.text("実データ(推定)", size: 8.5).foregroundStyle(V5P.cyan)
            NotoText.text("価格帯は過去の価格から統計的に推定した参考情報です。売買の助言ではありません。", size: 6.5)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
            if let context = viewModel.context {
                if let asOf = context.asOf {
                    NotoText.text("時点: \(Self.asOfFormatter.string(from: asOf))", size: 6.3)
                        .foregroundStyle(SettingsCardStyle.subtitleColor)
                }
                ForEach(context.messages, id: \.self) { message in
                    NotoText.text(message, size: 6.3).foregroundStyle(SettingsCardStyle.subtitleColor)
                }
            }
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("priceBandRealBanner")
    }

    private static let asOfFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    private var timeframePicker: some View {
        HStack(spacing: 4) {
            ForEach(viewModel.timeframeOptions, id: \.self) { timeframe in
                let selected = timeframe == viewModel.selectedTimeframe
                NotoText.text(timeframe.label, size: 7.5)
                    .foregroundStyle(selected ? Color.white : SettingsCardStyle.subtitleColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? V5P.blue : Color.clear, lineWidth: 1))
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.select(timeframe) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("priceBandTimeframe_\(timeframe.rawValue)")
            }
        }
        .frame(width: 214)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .preparing(let reason):
            StrategyAnalysisComingSoonCard(message: reason == .timeframeNotSupported ? "この時間足は準備中です" : "分析データ準備中")
        case .loading:
            StrategyAnalysisComingSoonCard(message: "読み込み中…")
        case .loaded(let snapshot):
            PriceBandChartCard(
                snapshot: snapshot, userBands: viewModel.userBands, isSample: isSample,
                eventTimes: viewModel.context?.events.map { $0.releaseAt } ?? []
            )
            ForEach(snapshot.bands) { band in
                PriceBandRowCard(band: band)
            }
            if !snapshot.hasBands {
                StrategyAnalysisComingSoonCard(message: "表示できる価格帯はありません")
            }
            if viewModel.userBandsEnabled {
                userBandsSection
            }
        case .rightsGate, .featureOff:
            StrategyAnalysisComingSoonCard(message: "分析データ準備中")
        case .insufficientData:
            StrategyAnalysisComingSoonCard(message: "データが不足しています")
        case .error:
            StrategyAnalysisComingSoonCard(message: "読み込みに失敗しました")
        }
    }
}

extension PriceBandRootView {
    /// 自分の価格帯(端末内だけ。サーバーには送らない)。数値は出さず、位置関係と上下・削除の操作だけ。
    @ViewBuilder
    fileprivate var userBandsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                NotoText.text("自分の価格帯(端末内だけに保存)", size: 7.5).foregroundStyle(.white)
                Spacer(minLength: 0)
                NotoText.text("追加", size: 7.5)
                    .foregroundStyle(V5P.cyan)
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.addUserBandAroundCurrentPrice() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("priceBandUserAdd")
            }
            ForEach(Array(viewModel.userBands.enumerated()), id: \.element.id) { index, band in
                HStack(spacing: 8) {
                    NotoText.text("自分の帯 \(index + 1)", size: 7).foregroundStyle(Color.purple)
                    Spacer(minLength: 0)
                    NotoText.text("上へ", size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                        .onTapGesture { viewModel.moveUserBand(id: band.id, direction: .up) }
                        .accessibilityAddTraits(.isButton)
                    NotoText.text("下へ", size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                        .onTapGesture { viewModel.moveUserBand(id: band.id, direction: .down) }
                        .accessibilityAddTraits(.isButton)
                    NotoText.text("削除", size: 7).foregroundStyle(Color.red)
                        .onTapGesture { viewModel.removeUserBand(id: band.id) }
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("priceBandUserBands")
    }
}

/// 正規化したローソク足と価格帯(縦軸の数値は出さない)。
struct PriceBandChartCard: View {
    let snapshot: PriceBandSnapshot
    var userBands: [UserPriceBand] = []
    var isSample: Bool = true
    /// 発表の時刻(縦線)。実データだけ。
    var eventTimes: [Date] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NotoText.text(isSample ? "見本(架空データ)" : "15分足(実データ)", size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            Canvas { context, size in
                guard let range = snapshot.chart.range, !snapshot.chart.candles.isEmpty else { return }
                for band in snapshot.chart.visibleBands(snapshot.bands) {
                    let top = size.height * (1 - band.upper)
                    let bottom = size.height * (1 - band.lower)
                    let rect = CGRect(x: 0, y: top, width: size.width, height: max(bottom - top, 1))
                    context.fill(Path(rect), with: .color(Self.color(for: band.kind).opacity(0.25)))
                }
                for user in userBands {
                    let top = size.height * (1 - range.normalize(user.upper))
                    let bottom = size.height * (1 - range.normalize(user.lower))
                    let rect = CGRect(x: 0, y: top, width: size.width, height: max(bottom - top, 1))
                    context.stroke(Path(rect), with: .color(.purple), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
                let count = snapshot.chart.candles.count
                let step = size.width / CGFloat(count)
                for time in eventTimes {
                    // 発表の時刻に当たる足の位置(足の開始時刻が発表以前で最後のもの)に縦線。範囲外は描かない。
                    guard let first = snapshot.chart.candles.first, let last = snapshot.chart.candles.last,
                          time >= first.time, time <= last.time.addingTimeInterval(900),
                          let index = snapshot.chart.candles.lastIndex(where: { $0.time <= time }) else { continue }
                    let x = step * (CGFloat(index) + 0.5)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(line, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                }
                for (index, candle) in snapshot.chart.candles.enumerated() {
                    let x = step * (CGFloat(index) + 0.5)
                    let high = size.height * (1 - range.normalize(candle.high))
                    let low = size.height * (1 - range.normalize(candle.low))
                    let open = size.height * (1 - range.normalize(candle.open))
                    let close = size.height * (1 - range.normalize(candle.close))
                    var wick = Path()
                    wick.move(to: CGPoint(x: x, y: high))
                    wick.addLine(to: CGPoint(x: x, y: low))
                    let tint: Color = candle.close >= candle.open ? .green : .red
                    context.stroke(wick, with: .color(tint), lineWidth: 0.6)
                    let body = CGRect(x: x - step * 0.3, y: min(open, close), width: step * 0.6, height: max(abs(open - close), 0.6))
                    context.fill(Path(body), with: .color(tint))
                }
            }
            .frame(width: 196, height: 110)
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("priceBandChart")
    }

    static func color(for kind: PriceBandKind) -> Color {
        switch kind {
        case .support: return .green
        case .resistance: return .red
        case .atPrice: return .yellow
        }
    }
}

/// 価格帯 1 本(種類・強さ・位置関係・近さの順位。距離の数値は持たない)。
struct PriceBandRowCard: View {
    let band: PriceBand

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(PriceBandChartCard.color(for: band.kind)).frame(width: 6, height: 6)
            NotoText.text(kindText, size: 7.5).foregroundStyle(.white)
            Spacer(minLength: 0)
            NotoText.text("強さ: \(strengthText) / \(positionText) / 近さ \(band.proximityRank + 1) 番目", size: 6.3)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
    }

    private var kindText: String {
        switch band.kind {
        case .support: return "サポート帯"
        case .resistance: return "レジスタンス帯"
        case .atPrice: return "現在価格の帯"
        }
    }

    private var strengthText: String {
        switch band.strength {
        case .unknown: return "不明"
        case .weak: return "弱"
        case .moderate: return "中"
        case .strong: return "強"
        }
    }

    private var positionText: String {
        switch band.position {
        case .above: return "上"
        case .below: return "下"
        case .containsCurrent: return "内"
        }
    }
}

/// 『価格帯分析』の入口。サーバーの `price_band_real_enabled`(かつ `price_features_enabled`)が true のときだけ実データ、
/// それ以外(既定・取得失敗・ログアウト)は見本(架空データ)。切り替わったら作り直す。
struct PriceBandEntryView: View {
    let apiClient: APIClient
    @ObservedObject private var plan = PlanStore.shared

    var body: some View {
        if plan.priceBandRealVisible {
            let symbol = StaticFXPairCatalog.seededSymbols[0]
            PriceBandRootView(dataSource: RealPriceBandDataSource(apiClient: apiClient, symbol: symbol), mode: .real(symbol: symbol))
                .id("priceBandReal")
        } else {
            PriceBandRootView()
                .id("priceBandSample")
        }
    }
}
