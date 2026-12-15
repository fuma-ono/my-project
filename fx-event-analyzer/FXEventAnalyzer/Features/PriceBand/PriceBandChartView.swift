import SwiftUI

/// ローソク足+価格帯のチャート(参考デザイン準拠)。
/// 右に縦軸の価格、右端に現在価格の青いピル、発表の時刻に破線+青い「発表時刻」タグ、
/// 抵抗帯(赤い半透明)・支持帯(緑の半透明)に名前と価格範囲のラベル。利用者の帯は破線の枠。
struct PriceBandChartView: View {
    let snapshot: PriceBandSnapshot
    let symbol: String
    let levels: [PriceBandLevel]
    let summary: PriceBandSummary
    var selectedUserBandID: UUID? = nil
    var eventTimes: [Date] = []

    private static let width: CGFloat = 198
    private static let height: CGFloat = 156
    private static let axisWidth: CGFloat = 34
    private static let topMargin: CGFloat = 14
    private static let bottomMargin: CGFloat = 4

    static func tint(for kind: PriceBandKind) -> Color {
        switch kind {
        case .support: return V5P.green
        case .resistance: return V5P.red
        case .atPrice: return V5P.yellow
        }
    }

    private var geometry: PriceBandChartGeometry? {
        let candles = snapshot.chart.candles
        guard let range = PriceBandChartScale.displayRange(candles: candles, levels: levels) else { return nil }
        return PriceBandChartGeometry(
            low: range.low, high: range.high,
            plotTop: Self.topMargin,
            plotHeight: Self.height - Self.topMargin - Self.bottomMargin,
            plotWidth: Self.width - Self.axisWidth,
            candleCount: candles.count
        )
    }

    var body: some View {
        Group {
            if let geo = geometry {
                chart(geo)
            } else {
                Color.clear
            }
        }
        .frame(width: Self.width, height: Self.height)
        .accessibilityIdentifier("priceBandChart")
    }

    private func chart(_ geo: PriceBandChartGeometry) -> some View {
        let candles = snapshot.chart.candles
        let ticks = PriceBandChartScale.ticks(low: geo.low, high: geo.high, minStep: PriceBandMath.pipSize(symbol: symbol))
        let currentY = geo.y(snapshot.currentPrice)
        let markerIndexes: [Int] = eventTimes.compactMap { PriceBandChartScale.markerIndex(time: $0, candles: candles) }
        let visibleLevels = levels.filter { $0.upper >= geo.low && $0.lower <= geo.high }
        let labeledIDs: [String] = [summary.resistance?.id, summary.support?.id].compactMap { $0 }
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawGrid(context: context, geo: geo, ticks: ticks)
                drawBands(context: context, geo: geo, levels: visibleLevels)
                drawMarkers(context: context, geo: geo, indexes: markerIndexes)
                drawCandles(context: context, geo: geo, candles: candles)
                drawCurrentLine(context: context, geo: geo, lastIndex: candles.count - 1, y: currentY)
            }
            .frame(width: Self.width, height: Self.height)

            // 縦軸の価格(現在価格のピルと重なるものは出さない)。
            ForEach(ticks, id: \.self) { tick in
                let y = geo.y(tick)
                if abs(y - currentY) > 8 {
                    NotoText.text(PriceBandMath.formatPrice(tick, symbol: symbol), size: 7.5)
                        .foregroundStyle(SettingsCardStyle.subtitleColor)
                        .offset(x: geo.plotWidth + 4, y: y - 5)
                }
            }

            // 現在価格のピル。
            NotoText.text(PriceBandMath.formatPrice(snapshot.currentPrice, symbol: symbol), size: 7.5)
                .foregroundStyle(.white)
                .frame(width: Self.axisWidth, height: 12)
                .background(RoundedRectangle(cornerRadius: 4).fill(V5P.blue))
                .offset(x: geo.plotWidth + 1, y: currentY - 6)
                .accessibilityIdentifier("priceBandCurrentPrice")

            // 帯のラベル(名前+価格範囲)。
            ForEach(visibleLevels) { level in
                bandLabel(level: level, geo: geo, showRange: labeledIDs.contains(level.id))
            }

            // 発表時刻のタグ。
            if let index = markerIndexes.last {
                let tagX = min(max(geo.x(index: index) - 22, 0), geo.plotWidth - 44)
                NotoText.text(PriceBandText.releaseTag, size: 7.5)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 12)
                    .background(RoundedRectangle(cornerRadius: 4).fill(V5P.blue))
                    .offset(x: tagX, y: 0)
                    .accessibilityIdentifier("priceBandReleaseTag")
            }
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
    }

    // MARK: - ラベル

    @ViewBuilder
    private func bandLabel(level: PriceBandLevel, geo: PriceBandChartGeometry, showRange: Bool) -> some View {
        let tint = Self.tint(for: level.kind)
        let bandTop = geo.y(level.upper)
        let bandBottom = geo.y(level.lower)
        let top = min(max(bandTop + 1.5, geo.plotTop), Self.height - 22)
        // ラベルは帯の右側(縦軸の左)に右寄せし、帯の高さを超えない。ローソク足と重なっても読めるよう薄い下地を敷く。
        let available = max(bandBottom - top - 1, 0)
        if showRange {
            VStack(alignment: .trailing, spacing: 0) {
                NotoText.text(level.isUser ? PriceBandText.userBandName : PriceBandText.kindName(level.kind), size: 8)
                    .foregroundStyle(.white)
                NotoText.text(PriceBandMath.formatRange(lower: level.lower, upper: level.upper, symbol: symbol), size: 7.5)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.35)))
            .frame(width: geo.plotWidth - 3, height: available, alignment: .topTrailing)
            .clipped()
            .offset(x: 0, y: top)
        } else if level.isUser {
            NotoText.text(PriceBandText.userBandName, size: 6.5)
                .foregroundStyle(tint)
                .padding(.horizontal, 2)
                .background(RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.35)))
                .frame(width: geo.plotWidth - 3, height: available, alignment: .topTrailing)
                .clipped()
                .offset(x: 0, y: top)
        }
    }

    // MARK: - 描画

    private func drawGrid(context: GraphicsContext, geo: PriceBandChartGeometry, ticks: [Double]) {
        for tick in ticks {
            var line = Path()
            let y = geo.y(tick)
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: geo.plotWidth, y: y))
            context.stroke(line, with: .color(Color.white.opacity(0.07)), lineWidth: 0.5)
        }
        var axis = Path()
        axis.move(to: CGPoint(x: geo.plotWidth, y: geo.plotTop))
        axis.addLine(to: CGPoint(x: geo.plotWidth, y: geo.plotTop + geo.plotHeight))
        context.stroke(axis, with: .color(Color.white.opacity(0.25)), lineWidth: 0.6)
    }

    private func drawBands(context: GraphicsContext, geo: PriceBandChartGeometry, levels: [PriceBandLevel]) {
        for level in levels {
            let top = geo.y(level.upper)
            let bottom = geo.y(level.lower)
            let rect = CGRect(x: 0, y: top, width: geo.plotWidth, height: max(bottom - top, 1))
            let tint = Self.tint(for: level.kind)
            if level.isUser {
                let selected = level.id == selectedUserBandID?.uuidString
                context.fill(Path(rect), with: .color(tint.opacity(0.10)))
                context.stroke(
                    Path(rect), with: .color(tint.opacity(0.9)),
                    style: StrokeStyle(lineWidth: selected ? 1.3 : 0.8, dash: [3, 2])
                )
            } else {
                context.fill(Path(rect), with: .color(tint.opacity(0.30)))
                context.stroke(Path(rect), with: .color(tint.opacity(0.6)), lineWidth: 0.6)
            }
        }
    }

    private func drawMarkers(context: GraphicsContext, geo: PriceBandChartGeometry, indexes: [Int]) {
        for index in indexes {
            let x = geo.x(index: index)
            var line = Path()
            line.move(to: CGPoint(x: x, y: 12))
            line.addLine(to: CGPoint(x: x, y: geo.plotTop + geo.plotHeight))
            context.stroke(line, with: .color(Color.white.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [2.5, 2]))
        }
    }

    private func drawCandles(context: GraphicsContext, geo: PriceBandChartGeometry, candles: [PriceBandChartCandle]) {
        for (index, candle) in candles.enumerated() {
            let x = geo.x(index: index)
            let tint: Color = candle.close >= candle.open ? V5P.green : V5P.red
            var wick = Path()
            wick.move(to: CGPoint(x: x, y: geo.y(candle.high)))
            wick.addLine(to: CGPoint(x: x, y: geo.y(candle.low)))
            context.stroke(wick, with: .color(tint), lineWidth: 0.7)
            let openY = geo.y(candle.open)
            let closeY = geo.y(candle.close)
            let body = CGRect(
                x: x - geo.step * 0.36, y: min(openY, closeY),
                width: geo.step * 0.72, height: max(abs(openY - closeY), 0.8)
            )
            context.fill(Path(body), with: .color(tint))
        }
    }

    private func drawCurrentLine(context: GraphicsContext, geo: PriceBandChartGeometry, lastIndex: Int, y: CGFloat) {
        var line = Path()
        line.move(to: CGPoint(x: geo.x(index: max(lastIndex, 0)), y: y))
        line.addLine(to: CGPoint(x: geo.plotWidth, y: y))
        context.stroke(line, with: .color(V5P.blue.opacity(0.8)), style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))
    }
}
