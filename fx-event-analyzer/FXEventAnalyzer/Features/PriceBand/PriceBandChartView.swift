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
    /// 詳細(根拠)に出している帯の id(推定の帯・利用者の帯どちらも)。
    var selectedLevelID: String? = nil
    var eventTimes: [Date] = []
    var timeframeLabel: String = PriceBandTimeframe.m15.label
    /// 帯をタップしたとき(詳細に根拠を出す)。
    var onSelectLevel: ((String) -> Void)? = nil
    /// 利用者の帯をドラッグし終えたとき(新しい下限・上限。1 pip 単位に丸め済み)。nil ならドラッグ不可。
    var onCommitUserBand: ((UUID, Double, Double) -> Void)? = nil
    /// VoiceOver の「数値で修正」(ドラッグの代替)。
    var onEditUserBand: ((UUID) -> Void)? = nil

    /// ドラッグ中の帯。開始時の縦軸の範囲を固定して、指の下で目盛りが動かないようにする。
    private struct DragState: Equatable {
        let id: String
        let start: PriceBandSpan
        var current: PriceBandSpan
        let rangeLow: Double
        let rangeHigh: Double
    }
    @State private var drag: DragState? = nil

    private static let width: CGFloat = 198
    var height: CGFloat = 168
    private static let axisWidth: CGFloat = 34
    private static let topMargin: CGFloat = 14
    /// 下端の時刻ラベルの高さぶん。
    private static let bottomMargin: CGFloat = 13

    static func tint(for kind: PriceBandKind) -> Color {
        switch kind {
        case .support: return V5P.green
        case .resistance: return V5P.red
        case .atPrice: return V5P.yellow
        }
    }

    /// ドラッグ中の位置を反映した帯。
    private var shownLevels: [PriceBandLevel] {
        guard let drag else { return levels }
        return levels.map { level in
            guard level.id == drag.id else { return level }
            return PriceBandLevel(
                id: level.id, kind: level.kind, lower: drag.current.lower, upper: drag.current.upper,
                source: level.source, band: level.band
            )
        }
    }

    private var geometry: PriceBandChartGeometry? {
        let candles = snapshot.chart.candles
        var low: Double
        var high: Double
        if let drag {
            low = drag.rangeLow
            high = drag.rangeHigh
        } else if let range = PriceBandChartScale.displayRange(candles: candles, levels: levels) {
            low = range.low
            high = range.high
        } else {
            return nil
        }
        return PriceBandChartGeometry(
            low: low, high: high,
            plotTop: Self.topMargin,
            plotHeight: height - Self.topMargin - Self.bottomMargin,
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
        .frame(width: Self.width, height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PriceBandText.chartAccessibilityLabel(
            symbolName: FXPairSymbol.displayName(symbol), timeframeLabel: timeframeLabel,
            currentPrice: snapshot.currentPrice, symbol: symbol, levels: levels
        ))
        .accessibilityIdentifier("priceBandChart")
    }

    private func chart(_ geo: PriceBandChartGeometry) -> some View {
        let candles = snapshot.chart.candles
        let ticks = PriceBandChartScale.ticks(low: geo.low, high: geo.high, minStep: PriceBandMath.pipSize(symbol: symbol))
        let currentY = geo.y(snapshot.currentPrice)
        let markerIndexes: [Int] = eventTimes.compactMap { PriceBandChartScale.markerIndex(time: $0, candles: candles) }
        let visibleLevels = shownLevels.filter { $0.upper >= geo.low && $0.lower <= geo.high }
        let labeledIDs: [String] = [summary.resistance?.id, summary.support?.id].compactMap { $0 }
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawGrid(context: context, geo: geo, ticks: ticks)
                drawBands(context: context, geo: geo, levels: visibleLevels)
                drawMarkers(context: context, geo: geo, indexes: markerIndexes)
                drawCandles(context: context, geo: geo, candles: candles)
                drawCurrentLine(context: context, geo: geo, lastIndex: candles.count - 1, y: currentY)
            }
            .frame(width: Self.width, height: height)

            // 縦軸の価格(現在価格のピルと重なるものは出さない)。
            ForEach(ticks, id: \.self) { tick in
                let y = geo.y(tick)
                if abs(y - currentY) > 8 {
                    NotoText.text(PriceBandMath.formatPrice(tick, symbol: symbol), size: 7.5)
                        .foregroundStyle(SettingsCardStyle.subtitleColor)
                        .offset(x: geo.plotWidth + 4, y: y - 5)
                }
            }

            // 横軸の時刻(発表時刻はタグで示す)。
            ForEach(timeAxisLabels(candles: candles, geo: geo), id: \.index) { label in
                NotoText.text(label.text, size: 6.5)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .frame(width: 30)
                    .offset(x: min(max(geo.x(index: label.index) - 15, 0), geo.plotWidth - 30), y: height - 11)
                    .accessibilityHidden(true)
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

            // 操作の面(タップで根拠、利用者の帯はドラッグ)。読み上げの要素も兼ねる。
            ForEach(visibleLevels) { level in
                interactionLayer(level: level, geo: geo)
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
        .frame(width: Self.width, height: height, alignment: .topLeading)
    }

    // MARK: - 時刻の軸

    struct TimeAxisLabel: Equatable {
        let index: Int
        let text: String
    }

    /// 横軸に出す時刻(等間隔の 4 点)。分足は時:分、日足・週足は月/日。表示タイムゾーンは設定どおり。
    private func timeAxisLabels(candles: [PriceBandChartCandle], geo: PriceBandChartGeometry) -> [TimeAxisLabel] {
        Self.timeAxisLabels(
            times: candles.map { $0.time }, intraday: snapshot.timeframe == .m15 || snapshot.timeframe == .h1,
            timeZone: AppPreferences.shared.timeZone
        )
    }

    static func timeAxisLabels(times: [Date], intraday: Bool, timeZone: TimeZone, count: Int = 4) -> [TimeAxisLabel] {
        guard times.count >= 2, count >= 2 else { return [] }
        let last = times.count - 1
        var result: [TimeAxisLabel] = []
        for slot in 0..<count {
            let index = Int((Double(last) * Double(slot) / Double(count - 1)).rounded())
            if result.last?.index == index { continue }
            let text = AppPreferences.format(times[index], pattern: intraday ? "HH:mm" : "M/d", timeZone: timeZone)
            result.append(TimeAxisLabel(index: index, text: text))
        }
        return result
    }

    // MARK: - 操作・読み上げ

    private static let edgeHit: CGFloat = 14

    @ViewBuilder
    private func interactionLayer(level: PriceBandLevel, geo: PriceBandChartGeometry) -> some View {
        let top = geo.y(level.upper)
        let bottom = geo.y(level.lower)
        let bandHeight = max(bottom - top, 1)
        let label = PriceBandText.bandAccessibilityLabel(level: level, currentPrice: snapshot.currentPrice, symbol: symbol)
        let editable = level.isUser && onCommitUserBand != nil
        let selected = level.id == selectedLevelID
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: geo.plotWidth, height: bandHeight)
                .contentShape(Rectangle())
                .onTapGesture { onSelectLevel?(level.id) }
                .modifier(OptionalBandDrag(enabled: editable, gesture: dragGesture(level: level, handle: .body, geo: geo)))
                .offset(x: 0, y: top)
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityValue(selected ? "選択中" : "")
                .accessibilityHint(editable ? PriceBandText.userBandHint : "タップで根拠を表示")
                .accessibilityAddTraits(.isButton)
                .accessibilityAdjustableAction { direction in
                    guard editable, case let id? = UUID(uuidString: level.id) else { return }
                    let step = PriceBandMath.pipSize(symbol: symbol)
                    let delta = direction == .increment ? step : -step
                    let next = PriceBandDragMath.apply(
                        handle: .body, start: PriceBandSpan(lower: level.lower, upper: level.upper), deltaPrice: delta,
                        symbol: symbol, bounds: PriceBandSpan(lower: geo.low, upper: geo.high), others: otherUserSpans(excluding: level.id)
                    )
                    onCommitUserBand?(id, next.lower, next.upper)
                }
                .accessibilityAction(named: "数値で修正") {
                    if editable, let id = UUID(uuidString: level.id) { onEditUserBand?(id) }
                }
                .accessibilityIdentifier("priceBandLevel_\(level.id)")
            if editable {
                edgeHandle(level: level, handle: .upperEdge, y: top, geo: geo)
                edgeHandle(level: level, handle: .lowerEdge, y: bottom, geo: geo)
            }
        }
        .frame(width: Self.width, height: height, alignment: .topLeading)
    }

    private func edgeHandle(
        level: PriceBandLevel, handle: PriceBandDragHandle, y: CGFloat, geo: PriceBandChartGeometry
    ) -> some View {
        Color.clear
            .frame(width: geo.plotWidth, height: Self.edgeHit)
            .contentShape(Rectangle())
            .gesture(dragGesture(level: level, handle: handle, geo: geo))
            .offset(x: 0, y: y - Self.edgeHit / 2)
            .accessibilityHidden(true)
    }

    private func otherUserSpans(excluding id: String) -> [PriceBandSpan] {
        levels.filter { $0.isUser && $0.id != id }.map { PriceBandSpan(lower: $0.lower, upper: $0.upper) }
    }

    private func dragGesture(level: PriceBandLevel, handle: PriceBandDragHandle, geo: PriceBandChartGeometry) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if drag == nil {
                    let start = PriceBandSpan(lower: level.lower, upper: level.upper)
                    drag = DragState(id: level.id, start: start, current: start, rangeLow: geo.low, rangeHigh: geo.high)
                    onSelectLevel?(level.id)
                }
                guard let state = drag, state.id == level.id else { return }
                let delta = PriceBandDragMath.priceDelta(
                    translationY: Double(value.translation.height), plotHeight: Double(geo.plotHeight),
                    low: state.rangeLow, high: state.rangeHigh
                )
                var next = state
                next.current = PriceBandDragMath.apply(
                    handle: handle, start: state.start, deltaPrice: delta, symbol: symbol,
                    bounds: PriceBandSpan(lower: state.rangeLow, upper: state.rangeHigh),
                    others: otherUserSpans(excluding: level.id)
                )
                drag = next
            }
            .onEnded { _ in
                defer { drag = nil }
                guard let state = drag, state.id == level.id, state.current != state.start,
                      let id = UUID(uuidString: level.id) else { return }
                onCommitUserBand?(id, state.current.lower, state.current.upper)
            }
    }

    // MARK: - ラベル

    @ViewBuilder
    private func bandLabel(level: PriceBandLevel, geo: PriceBandChartGeometry, showRange: Bool) -> some View {
        let tint = Self.tint(for: level.kind)
        let bandTop = geo.y(level.upper)
        let bandBottom = geo.y(level.lower)
        let top = min(max(bandTop + 0.5, geo.plotTop), height - 22)
        // ラベルは帯の右側(縦軸の左)に右寄せし、帯の高さを超えない。ローソク足と重なっても読めるよう薄い下地を敷く。
        let available = max(bandBottom - top - 1, 0)
        if showRange {
            HStack(spacing: 3) {
                NotoText.text(level.isUser ? PriceBandText.userBandName : PriceBandText.kindName(level.kind), size: 7.5)
                    .foregroundStyle(.white)
                NotoText.text(PriceBandMath.formatRange(lower: level.lower, upper: level.upper, symbol: symbol), size: 7)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 3)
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
                let selected = level.id == selectedUserBandID?.uuidString || level.id == drag?.id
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

/// 条件つきでドラッグを付ける(編集できない帯には付けない)。
private struct OptionalBandDrag<G: Gesture>: ViewModifier {
    let enabled: Bool
    let gesture: G

    func body(content: Content) -> some View {
        if enabled {
            content.gesture(gesture)
        } else {
            content
        }
    }
}
