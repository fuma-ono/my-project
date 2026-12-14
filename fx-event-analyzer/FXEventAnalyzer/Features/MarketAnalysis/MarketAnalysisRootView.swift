import SwiftUI

/// 4 区分の「市場分析」(第 1 版: 通貨ペアの 2 か国・地域の金融政策と経済指標の比較)。
/// ハブの中に組み込んで使う(ヘッダー・下部タブ・スクロールはハブが持つ。幅 214 の中身だけ)。
/// 確率・AI・価格由来の値は出さない。取得できない項目は 0 で埋めず「データなし(理由)」を出す。
/// 項目ごとの欠損は理由コードに応じた文言で出す(失敗扱いにしない)。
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

/// 1 か国・地域分のカード(政策金利・直近の変更・履歴・次回会合・主要指標・出典)。
struct MarketCountryCard: View {
    let section: MarketCountrySection

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            NotoText.text("\(section.displayName)(\(section.currency))", size: 9).foregroundStyle(.white)
            NotoText.text(section.centralBank, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
            policyBlock
            row(MarketAnalysisText.nextMeetingLabel, meetingText)
            ForEach(Array(section.macro.enumerated()), id: \.offset) { _, macroRow in
                macroBlock(macroRow)
            }
            ForEach(Array(section.provenances.enumerated()), id: \.offset) { _, provenance in
                provenanceBlock(provenance)
            }
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("marketCountryCard_\(section.region)")
    }

    // MARK: 政策金利

    private var policyBlock: some View {
        let policy = section.policyRate
        return VStack(alignment: .leading, spacing: 3) {
            row(policy.label, currentText)
            if let note = policy.note {
                NotoText.text(note, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                    .accessibilityIdentifier("marketPolicyNote_\(section.region)")
            }
            row(MarketAnalysisText.lastChangeLabel, lastChangeText)
            historyLines
        }
    }

    private var currentText: String {
        switch section.policyRate.current {
        case .available(let point): return MarketAnalysisFormat.policyValue(point.value)
        case .missing(let reason): return MarketAnalysisText.missingText(reason)
        }
    }

    private var lastChangeText: String {
        switch section.policyRate.lastChange {
        case .available(let change):
            let day = MarketAnalysisFormat.day(change.effectiveOn, timeZone: section.timeZone)
            return "\(day) \(MarketAnalysisFormat.policyDirection(change.direction))\n"
                + "\(MarketAnalysisFormat.policyValue(change.from)) → \(MarketAnalysisFormat.policyValue(change.to))"
        case .missing(let reason): return MarketAnalysisText.missingText(reason)
        }
    }

    @ViewBuilder
    private var historyLines: some View {
        switch section.policyRate.history {
        case .available(let history):
            row(MarketAnalysisText.policyHistoryLabel, history.points.map {
                "\(MarketAnalysisFormat.day($0.effectiveOn, timeZone: section.timeZone)) \(MarketAnalysisFormat.policyValue($0.value))"
            }.joined(separator: "\n"))
            if history.lockedOlderCount > 0 {
                NotoText.text(MarketAnalysisText.lockedHistoryText(count: history.lockedOlderCount), size: 6)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
            }
        case .missing(let reason):
            row(MarketAnalysisText.policyHistoryLabel, MarketAnalysisText.missingText(reason))
        }
    }

    // MARK: 次回会合

    private var meetingText: String {
        switch section.policyRate.nextMeeting {
        case .available(let meeting): return MarketAnalysisFormat.meeting(meeting, timeZone: section.timeZone)
        case .missing(let reason): return MarketAnalysisText.missingText(reason)
        }
    }

    // MARK: 経済指標

    private func macroBlock(_ macroRow: MarketMacroRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch macroRow.reading {
            case .available(let reading):
                row(macroRow.label, MarketAnalysisFormat.macroValue(reading.value, unit: reading.unit))
                row("　前回", previousText(reading))
                row("　変化", changeText(reading))
                if let period = reading.referencePeriod {
                    row("　対象期間", period)
                }
            case .missing(let reason):
                row(macroRow.label, MarketAnalysisText.missingText(reason))
            }
        }
    }

    private func previousText(_ reading: MarketMacroReading) -> String {
        switch reading.previous {
        case .available(let number): return MarketAnalysisFormat.macroValue(number.value, unit: reading.unit)
        case .missing(let reason): return MarketAnalysisText.missingText(reason)
        }
    }

    private func changeText(_ reading: MarketMacroReading) -> String {
        switch reading.change {
        case .available(let change): return MarketAnalysisFormat.change(change, unit: reading.unit)
        case .missing(let reason): return MarketAnalysisText.missingText(reason)
        }
    }

    // MARK: 出典

    @ViewBuilder
    private func provenanceBlock(_ provenance: MarketProvenance) -> some View {
        let asOf = MarketAnalysisFormat.day(provenance.asOf, timeZone: section.timeZone)
        let estimate = provenance.isEstimate ? MarketAnalysisText.estimateMark : ""
        NotoText.text("\(MarketAnalysisText.sourceLabel): \(provenance.sourceName)\(estimate) / \(MarketAnalysisText.asOfLabel) \(asOf)", size: 6)
            .foregroundStyle(SettingsCardStyle.subtitleColor)
        if provenance.isStale {
            NotoText.text(MarketAnalysisText.staleNotice, size: 6).foregroundStyle(V5P.cyan)
        }
        if let notice = provenance.attribution?.notice {
            NotoText.text(notice, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            NotoText.text(label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            Spacer(minLength: 0)
            NotoText.text(value, size: 7).foregroundStyle(.white).multilineTextAlignment(.trailing)
        }
    }
}
