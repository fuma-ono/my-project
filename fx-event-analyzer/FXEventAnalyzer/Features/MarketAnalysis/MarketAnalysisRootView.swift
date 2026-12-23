import SwiftUI

/// 4 区分の「市場分析」(第 1 版: 通貨ペアの 2 か国・地域の金融政策と経済指標の比較)。
/// ハブの中に組み込んで使う(ヘッダー・下部タブ・スクロールはハブが持つ。幅 214 の中身だけ)。
/// 確率・AI・価格由来の値は出さない。取得できない項目は 0 で埋めず「データなし(理由)」を出す。
/// 項目ごとの欠損は理由コードに応じた文言で出す(失敗扱いにしない)。
struct MarketAnalysisRootView: View {
    private let service: MarketAnalysisProviding
    @State private var pairSymbol: String

    /// 選べるペア(米・日・欧・英・豪・加。backend の対応ペアと同じ)。
    static let pairOptions = ["USDJPY", "EURUSD", "EURJPY", "GBPUSD", "AUDUSD", "USDCAD"]

    init(service: MarketAnalysisProviding, initialPair: String = "USDJPY") {
        self.service = service
        _pairSymbol = State(initialValue: initialPair)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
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

    /// 6 ペアを 1 行に並べる(等幅の細いチップ。USD/JPY の短い表記)。
    private var pairPicker: some View {
        HStack(spacing: 2) {
            ForEach(Self.pairOptions, id: \.self) { symbol in
                let selected = symbol == pairSymbol
                NotoText.text(Self.shortLabel(symbol), size: 6)
                    .foregroundStyle(selected ? Color.white : SettingsCardStyle.subtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? V5P.blue : Color.clear, lineWidth: 1))
                    .contentShape(Rectangle())
                    .onTapGesture { pairSymbol = symbol }
                    .accessibilityLabel(symbol)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("marketAnalysisPair_\(symbol)")
            }
        }
        .frame(width: 214)
    }

    /// "USDJPY" -> "USD/JPY"(6 文字のときだけ)。
    static func shortLabel(_ symbol: String) -> String {
        guard symbol.count == 6 else { return symbol }
        return "\(symbol.prefix(3))/\(symbol.suffix(3))"
    }
}

/// 1 ペア分の読み込みと表示。ペアが変わったら作り直す(`.id`)。
struct MarketAnalysisContentView: View {
    @StateObject private var viewModel: MarketAnalysisViewModel
    @ObservedObject private var wake = ServerWakeStatus.shared

    init(pairSymbol: String, service: MarketAnalysisProviding) {
        _viewModel = StateObject(wrappedValue: MarketAnalysisViewModel(pairSymbol: pairSymbol, service: service))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch viewModel.state {
            case .loading:
                messageCard(wake.caption("読み込み中…"))
            case .loaded(let comparison):
                ForEach(comparison.sections, id: \.region) { section in
                    MarketCountryCard(section: section)
                }
                notesCard(freshness: MarketAnalysisFormat.freshness(
                    comparison.meta.dataAsOf, now: Date(), timeZone: AppPreferences.shared.timeZone))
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

    /// 仮の注記 3 つを 1 枚にまとめたカード(文言は変えない)。
    private func notesCard(freshness: MarketAnalysisFormat.Freshness?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(MarketAnalysisText.provisionalTexts, id: \.self) { text in
                NotoText.text(text, size: 6.5).foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let freshness, freshness.lastUpdatedText != nil || freshness.isStale {
                HStack(spacing: 4) {
                    if let text = freshness.lastUpdatedText {
                        NotoText.text(text, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                            .accessibilityIdentifier("marketLastUpdated")
                    }
                    if freshness.isStale {
                        NotoText.text("更新が遅れています", size: 6).foregroundStyle(Color.black)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(V5P.yellow))
                            .accessibilityIdentifier("marketStaleChip")
                    }
                }
            }
        }
        .padding(9)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("marketNotesCard")
    }

    private func messageCard(_ text: String) -> some View {
        StrategyAnalysisComingSoonCard(message: text)
    }
}

/// 1 か国・地域分のカード(政策金利・直近の変更・履歴・次回会合・主要指標・出典)。
struct MarketCountryCard: View {
    let section: MarketCountrySection

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            NotoText.text("\(section.displayName)(\(section.currency))", size: 9).foregroundStyle(.white)
            NotoText.text(section.centralBank, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
            policyBlock
            keyRow(MarketAnalysisText.nextMeetingLabel, meetingText)
            macroSection
            ForEach(Array(section.provenances.enumerated()), id: \.offset) { _, provenance in
                provenanceBlock(provenance)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground())
        .accessibilityIdentifier("marketCountryCard_\(section.region)")
    }

    // MARK: 政策金利

    private var policyBlock: some View {
        let policy = section.policyRate
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                NotoText.text(policy.label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                Spacer(minLength: 0)
                NotoText.text(currentText, size: policy.current.isAvailable ? 14 : 7.5)
                    .foregroundStyle(policy.current.isAvailable ? Color.white : V5P.cyan)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("marketPolicyValue_\(section.region)")
            }
            if let note = policy.note {
                NotoText.text(note, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                    .accessibilityIdentifier("marketPolicyNote_\(section.region)")
            }
            if let reason = policy.current.missingReason {
                // 政策金利が未取り込みの国: 直近の変更・履歴は同じ理由なので出さず、理由を 1 か所に書く。
                NotoText.text(reason.message.isEmpty ? MarketAnalysisText.missingText(reason) : reason.message, size: 6)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("marketPolicyReason_\(section.region)")
            } else {
                keyRow(MarketAnalysisText.lastChangeLabel, lastChangeText)
                historyLines
            }
        }
    }

    private var currentText: String {
        switch section.policyRate.current {
        case .available(let point): return MarketAnalysisFormat.policyValue(point.value)
        case .missing(let reason): return MarketAnalysisText.shortMissingText(reason)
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

    private var macroSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(section.detailedMacro.enumerated()), id: \.offset) { _, macroRow in
                macroLine(macroRow)
            }
            if !section.preparingMacro.isEmpty {
                NotoText.text(MarketAnalysisText.preparingIndicators(section.preparingMacro.map { $0.label }), size: 6.5)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("marketPreparingIndicators_\(section.region)")
            }
        }
        .padding(.top, 1)
    }

    /// 1 指標 = 1 行(折り返さない)。ラベル・値・変化を左に、次回の発表予定を右に置く。
    private func macroLine(_ macroRow: MarketMacroRow) -> some View {
        let line = MarketAnalysisFormat.macroLine(macroRow)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                NotoText.text(line.label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: 62, alignment: .leading)
                NotoText.text(line.value, size: line.isMissing ? 6.5 : 8)
                    .foregroundStyle(line.isMissing ? SettingsCardStyle.subtitleColor : Color.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let change = line.change {
                    NotoText.text(change, size: 6.5).foregroundStyle(SettingsCardStyle.subtitleColor)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                if let next = line.nextRelease {
                    NotoText.text(next, size: 6).foregroundStyle(V5P.cyan)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("marketMacroLine_\(section.region)_\(macroRow.key)")
        .accessibilityValue(line.detail ?? "")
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

    /// 重要な行(直近の変更・次回会合)。値を大きめにする。
    private func keyRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            NotoText.text(label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            Spacer(minLength: 0)
            NotoText.text(value, size: 8.5).foregroundStyle(.white).multilineTextAlignment(.trailing)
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

