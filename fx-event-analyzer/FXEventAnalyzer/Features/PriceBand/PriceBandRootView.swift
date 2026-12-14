import SwiftUI

/// 4 区分の「価格帯分析」。モックデータ限定の見本表示(実価格・保存・AI は無い)。
/// ハブの中に組み込んで使う(幅 214 の中身だけ)。現在価格からの距離(pips)・絶対価格は出さない。
struct PriceBandRootView: View {
    @StateObject private var viewModel: PriceBandViewModel

    init(dataSource: PriceBandDataSource = MockPriceBandDataSource()) {
        _viewModel = StateObject(wrappedValue: PriceBandViewModel(dataSource: dataSource))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            StrategySectionHeaderCard(
                icon: StrategyAnalysisTab.priceRangeAnalysis.icon,
                title: "価格帯分析",
                subtitle: "価格帯ごとの傾向"
            )
            sampleBanner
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
            PriceBandChartCard(snapshot: snapshot)
            ForEach(snapshot.bands) { band in
                PriceBandRowCard(band: band)
            }
            if !snapshot.hasBands {
                StrategyAnalysisComingSoonCard(message: "表示できる価格帯はありません")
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

/// 正規化したローソク足と価格帯(縦軸の数値は出さない)。
struct PriceBandChartCard: View {
    let snapshot: PriceBandSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NotoText.text("見本(架空データ)", size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            Canvas { context, size in
                guard let range = snapshot.chart.range, !snapshot.chart.candles.isEmpty else { return }
                for band in snapshot.chart.visibleBands(snapshot.bands) {
                    let top = size.height * (1 - band.upper)
                    let bottom = size.height * (1 - band.lower)
                    let rect = CGRect(x: 0, y: top, width: size.width, height: max(bottom - top, 1))
                    context.fill(Path(rect), with: .color(Self.color(for: band.kind).opacity(0.25)))
                }
                let count = snapshot.chart.candles.count
                let step = size.width / CGFloat(count)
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
