import SwiftUI

/// 4 区分の「市場分析」(第 1 版: 通貨ペアの 2 か国・地域の金融政策と経済指標の比較)。
/// ハブの中に組み込んで使う(ヘッダー・下部タブ・スクロールはハブが持つ。幅 214 の中身だけ)。
/// 確率・AI・価格由来の値は出さない。取得できない項目は 0 で埋めず「データなし(理由)」を出す。
/// 日銀・ECB の決定値・履歴などバックエンド側が未整備の項目は、その旨を表示する(失敗扱いにしない)。
struct MarketAnalysisRootView: View {
    private let service: MarketAnalysisProviding
    @State private var pairSymbol: String

    /// 第 1 版で選べるペア(米・日・欧の 3 か国の組み合わせ)。
    static let pairOptions = ["USDJPY", "EURUSD", "EURJPY"]

    init(service: MarketAnalysisProviding, initialPair: String = "USDJPY") {
        self.service = service
        _pairSymbol = State(initialValue: initialPair)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            StrategySectionHeaderCard(
                icon: StrategyAnalysisTab.marketAnalysis.icon,
                title: "市場分析",
                subtitle: "2 か国の金融政策と経済指標の比較"
            )
            pairPicker
            MarketAnalysisContentView(pairSymbol: pairSymbol, service: service)
                .id(pairSymbol)
        }
        .frame(width: 214)
        .accessibilityIdentifier("marketAnalysisRoot")
    }

    private var pairPicker: some View {
        HStack(spacing: 4) {
            ForEach(Self.pairOptions, id: \.self) { symbol in
                let selected = symbol == pairSymbol
                NotoText.text(symbol, size: 7.5)
                    .foregroundStyle(selected ? Color.white : SettingsCardStyle.subtitleColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? V5P.blue : Color.clear, lineWidth: 1))
                    .contentShape(Rectangle())
                    .onTapGesture { pairSymbol = symbol }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("marketAnalysisPair_\(symbol)")
            }
        }
        .frame(width: 214)
    }
}

/// 1 ペア分の読み込みと表示。ペアが変わったら作り直す(`.id`)。
struct MarketAnalysisContentView: View {
    @StateObject private var viewModel: MarketAnalysisViewModel

    init(pairSymbol: String, service: MarketAnalysisProviding) {
        _viewModel = StateObject(wrappedValue: MarketAnalysisViewModel(pairSymbol: pairSymbol, service: service))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch viewModel.state {
            case .loading:
                messageCard("読み込み中…")
            case .loaded(let comparison):
                ForEach(comparison.sections, id: \.region) { section in
                    MarketCountryCard(section: section)
                }
                messageCard(MarketAnalysisText.scopeNote)
                messageCard(MarketAnalysisText.independentCalculationNote)
                messageCard(MarketAnalysisText.disclaimer)
            case .gated(let reason):
                messageCard(MarketAnalysisText.gateText(reason))
            case .preparing(let reason):
                messageCard(MarketAnalysisText.preparingText(reason))
            case .error(let failure):
                VStack(alignment: .leading, spacing: 6) {
                    NotoText.text(MarketAnalysisText.failureText(failure), size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                    NotoText.text("再読み込み", size: 7.5).foregroundStyle(V5P.cyan)
                        .onTapGesture { Task { await viewModel.load() } }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("marketAnalysisRetry")
                }
                .padding(9)
                .frame(width: 214, alignment: .leading)
                .background(GradientCardBackground())
            }
        }
        .frame(width: 214)
        .task { await viewModel.load() }
    }

    private func messageCard(_ text: String) -> some View {
        StrategyAnalysisComingSoonCard(message: text)
    }
}

/// 1 か国・地域分のカード(政策金利・次回会合・主要指標・出典)。
struct MarketCountryCard: View {
    let section: CountrySection

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            NotoText.text("\(section.region.displayName)(\(section.region.currencyCode))", size: 9).foregroundStyle(.white)
            row("政策金利", policyText)
            row("方向", directionText)
            row("次回会合", meetingText)
            ForEach(Array(section.macro.enumerated()), id: \.offset) { _, reading in
                row(reading.name, macroText(reading))
            }
            ForEach(Array(section.sources.enumerated()), id: \.offset) { _, source in
                NotoText.text("\(MarketAnalysisText.sourceLabel): \(source.name)", size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                if let notice = source.notice {
                    NotoText.text(notice, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                }
            }
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("marketCountryCard_\(section.region.rawValue)")
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            NotoText.text(label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            Spacer(minLength: 0)
            NotoText.text(value, size: 7).foregroundStyle(.white).multilineTextAlignment(.trailing)
        }
    }

    private var policyText: String {
        switch section.policyRate.current {
        case .available(let point):
            if point.lowerPercent == point.upperPercent { return String(format: "%.2f%%", point.upperPercent) }
            return String(format: "%.2f〜%.2f%%", point.lowerPercent, point.upperPercent)
        case .noData(let reason):
            return MarketAnalysisText.noDataText(reason)
        }
    }

    private var directionText: String {
        switch section.policyRate.direction {
        case .available(let direction):
            switch direction {
            case .rising: return "上昇"
            case .hold: return "据え置き"
            case .falling: return "低下"
            }
        case .noData(let reason):
            return MarketAnalysisText.noDataText(reason)
        }
    }

    private var meetingText: String {
        switch section.nextMeeting {
        case .available(let meeting):
            return meeting.decisionDay.ymdText
        case .noData(let reason):
            return MarketAnalysisText.noDataText(reason)
        }
    }

    private func macroText(_ reading: MacroReading) -> String {
        switch reading.value {
        case .available(let value):
            let digits = value.valueDecimals ?? 1
            let number = String(format: "%.\(digits)f", value.latest) + (value.unit ?? "")
            switch value.change {
            case .available(.up): return number + " ↑"
            case .available(.down): return number + " ↓"
            case .available(.flat): return number + " →"
            case .noData: return number
            }
        case .noData(let reason):
            return MarketAnalysisText.noDataText(reason)
        }
    }
}
