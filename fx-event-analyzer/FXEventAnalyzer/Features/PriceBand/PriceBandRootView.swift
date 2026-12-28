import SwiftUI

/// 4 区分の「価格帯分析」(オーナーの参考デザイン準拠)。ハブの 214 幅の列にそのまま入れる
/// (ハブは 234×491 のキャンバスを画面幅に拡大するので、214 は画面ほぼ全幅)。
/// 既定は見本表示(架空データ)。サーバーの `price_band_real_enabled` が true のときだけ実データ(`PriceBandEntryView` が選ぶ)。
/// 絶対価格・現在価格からの pips を表示する(オーナー決定 2026-12)。
struct PriceBandRootView: View {
    enum Mode: Equatable {
        /// 架空データの見本。
        case sample
        /// 実データ(分足=15 分足、通貨ペア記号)。
        case real(symbol: String)
    }

    /// 編集ダイアログの種類。
    enum EditorMode: Identifiable, Equatable {
        case add
        case edit(UUID)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let value): return "edit-\(value.uuidString)"
            }
        }
    }

    static let innerWidth: CGFloat = 198
    /// 分析ハブの中身は高さ 398(上余白 8、4 区分 約 43、間隔 7)。1 画面に収めるためチャートは低くする。
    static let chartHeight: CGFloat = 120

    @StateObject private var viewModel: PriceBandViewModel
    @ObservedObject private var wake = ServerWakeStatus.shared
    private let mode: Mode
    private let symbol: String
    private let onSelectSymbol: ((String) -> Void)?
    @State private var editor: EditorMode? = nil
    @State private var selectedUserBandID: UUID? = nil
    @State private var pendingAction: BandAction? = nil
    /// 根拠を出している帯(チャートでタップ・ドラッグした帯。未選択は最も近い帯)。
    @State private var selectedLevelID: String? = nil

    enum BandAction { case edit, delete }

    init(
        dataSource: PriceBandDataSource? = nil,
        mode: Mode = .sample,
        symbol: String? = nil,
        initialTimeframe: PriceBandTimeframe = .m15,
        onSelectSymbol: ((String) -> Void)? = nil
    ) {
        self.mode = mode
        self.onSelectSymbol = onSelectSymbol
        let resolved: String
        switch mode {
        case .sample: resolved = symbol ?? StaticFXPairCatalog.seededSymbols[0]
        case .real(let value): resolved = value
        }
        self.symbol = resolved
        let source: PriceBandDataSource
        if let dataSource {
            source = dataSource
        } else {
            source = SamplePriceBandDataSource(symbol: resolved)
        }
        switch mode {
        case .sample:
            _viewModel = StateObject(wrappedValue: PriceBandViewModel(
                dataSource: source,
                initialTimeframe: initialTimeframe,
                userBandsSymbol: "sample-" + resolved,
                unsupportedTimeframes: [.daily, .weekly],
                persistsUserBands: false,
                initialUserBands: PriceBandSampleData.demoUserBands(symbol: resolved)
            ))
        case .real(let value):
            _viewModel = StateObject(wrappedValue: PriceBandViewModel(
                dataSource: source,
                initialTimeframe: initialTimeframe,
                userBandsSymbol: value,
                unsupportedTimeframes: [.h1, .daily, .weekly]
            ))
        }
    }

    private var isSample: Bool { mode == .sample }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !isSample { realBanner }
            timeframeChips
            HStack(spacing: 4) {
                pairHeader
                Spacer(minLength: 0)
                releaseTimeLabel
            }
            .frame(width: Self.innerWidth, alignment: .leading)
            content
        }
        .padding(8)
        .frame(width: 214, alignment: .leading)
        .background(GradientCardBackground(cornerRadius: 9))
        .accessibilityIdentifier("priceBandRoot")
        .onAppear { if case .preparing(.notLoaded) = viewModel.state { viewModel.load() } }
        .sheet(item: $editor) { current in
            editSheet(for: current)
        }
    }

    // MARK: - バナー

    /// 実データの注記(推定であること・時点・欠けている理由)。AI/LLM は使っていない。
    private var realBanner: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                NotoText.text("実データ(推定)", size: 7.5).foregroundStyle(V5P.cyan)
                NotoText.text("統計的な推定の参考情報です。売買の助言ではありません。", size: 6.3)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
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
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(width: Self.innerWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(V5P.cyan.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(V5P.cyan.opacity(0.35), lineWidth: 0.7))
        )
        .accessibilityIdentifier("priceBandRealBanner")
    }

    private static let asOfFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    // MARK: - 通貨ペア・時間足

    private var pairHeader: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(StaticFXPairCatalog.seededSymbols, id: \.self) { option in
                    Button {
                        onSelectSymbol?(option)
                    } label: {
                        if option == symbol {
                            Label(FXPairSymbol.displayName(option), systemImage: "checkmark")
                        } else {
                            Text(FXPairSymbol.displayName(option))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    // ホーム(HomeView.pairRow)と同じ丸い国旗 2 つ(間隔 2)。
                    HStack(spacing: 2) {
                        CountryFlagView(currencyCode: String(PriceBandMath.normalizedSymbol(symbol).prefix(3)), diameter: 13)
                        CountryFlagView(currencyCode: String(PriceBandMath.normalizedSymbol(symbol).suffix(3)), diameter: 13)
                    }
                    NotoText.text(FXPairSymbol.displayName(symbol), size: 11.5).foregroundStyle(.white)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(SettingsCardStyle.chevronColor)
                }
            }
            .accessibilityIdentifier("priceBandPairPicker")
        }
    }

    /// 発表時刻(最新の発表。表示タイムゾーンの設定どおり。無ければ出さない)。
    @ViewBuilder
    private var releaseTimeLabel: some View {
        if let text = releaseTimeText {
            HStack(spacing: 3) {
                Image(systemName: "clock").font(.system(size: 7)).foregroundStyle(V5P.cyan)
                NotoText.text(PriceBandText.releaseTimeLabel, size: 6.5).foregroundStyle(SettingsCardStyle.subtitleColor)
                NotoText.text(text, size: 7.5).foregroundStyle(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("priceBandReleaseTime")
        }
    }

    private var releaseTimeText: String? {
        guard let release = (viewModel.context?.events ?? []).map({ $0.releaseAt }).max() else { return nil }
        let prefs = AppPreferences.shared
        return "\(prefs.shortDateString(release)) \(prefs.timeString(release)) (\(PriceBandText.timeZoneAbbreviation(prefs.timeZone)))"
    }

    private var timeframeChips: some View {
        HStack(spacing: 3) {
            ForEach(viewModel.timeframeOptions, id: \.self) { timeframe in
                let selected = timeframe == viewModel.selectedTimeframe
                NotoText.text(timeframe.label, size: 7.5)
                    .foregroundStyle(selected ? Color.white : SettingsCardStyle.subtitleColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(selected ? V5P.blue : V5P.panel2.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(selected ? V5P.cyan.opacity(0.6) : V5P.line.opacity(0.9), lineWidth: 0.7)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.select(timeframe) }
                    .accessibilityElement()
                    .accessibilityLabel("\(timeframe.label)足")
                    .accessibilityValue(viewModel.unsupportedTimeframes.contains(timeframe) || !timeframe.isSupportedByServer ? "準備中" : "")
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("priceBandTimeframe_\(timeframe.rawValue)")
            }
        }
        .frame(width: Self.innerWidth)
    }

    // MARK: - 中身

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .preparing(let reason):
            placeholder(reason == .timeframeNotSupported ? PriceBandText.timeframePreparing(viewModel.selectedTimeframe.label) : "分析データ準備中")
        case .loading:
            placeholder(wake.caption("読み込み中…"))
        case .loaded(let snapshot):
            loadedContent(snapshot)
        case .rightsGate, .featureOff:
            placeholder("分析データ準備中")
        case .insufficientData:
            placeholder("データが不足しています")
        case .error:
            placeholder("読み込みに失敗しました")
        }
    }

    private func placeholder(_ message: String) -> some View {
        NotoText.text(message, size: 8)
            .foregroundStyle(SettingsCardStyle.subtitleColor)
            .frame(width: Self.innerWidth, height: 90)
            .background(innerCardBackground)
            .accessibilityIdentifier("priceBandPlaceholder")
    }

    private var innerCardBackground: some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(V5P.panel.opacity(0.6))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(V5P.line.opacity(0.9), lineWidth: 0.7))
    }

    private func loadedContent(_ snapshot: PriceBandSnapshot) -> some View {
        let current = snapshot.currentPrice
        let levels = PriceBandLevel.levels(bands: snapshot.bands, userBands: viewModel.userBands, currentPrice: current)
        let summary = PriceBandSummary.make(levels: levels, currentPrice: current, symbol: symbol)
        let events: [Date] = (viewModel.context?.events ?? []).map { $0.releaseAt }
        var commitHandler: ((UUID, Double, Double) -> Void)? = nil
        if viewModel.userBandsEnabled { commitHandler = commitUserBand }
        return VStack(alignment: .leading, spacing: 5) {
            PriceBandChartView(
                snapshot: snapshot, symbol: symbol, levels: levels, summary: summary,
                selectedUserBandID: effectiveSelectedUserBand?.id,
                selectedLevelID: (selectedLevel(in: levels) ?? summary.nearest)?.id,
                eventTimes: events, timeframeLabel: viewModel.selectedTimeframe.label,
                onSelectLevel: { id in
                    selectedLevelID = id
                    if let uuid = UUID(uuidString: id) { selectedUserBandID = uuid }
                },
                onCommitUserBand: commitHandler,
                onEditUserBand: { id in
                    selectedUserBandID = id
                    editor = .edit(id)
                },
                height: Self.chartHeight
            )
            legendRow
            overviewCard(summary, currentPrice: current)
            if let reaction = viewModel.context?.eventReactions.first {
                reactionCard(reaction)
            }
            basisCard(selectedLevel(in: levels) ?? summary.nearest)
            historyCard()
            editCard()
        }
    }

    // MARK: - カード

    private func card<Inner: View>(
        _ title: String?, id: String, @ViewBuilder inner: () -> Inner
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title { NotoText.text(title, size: 8).foregroundStyle(SettingsCardStyle.subtitleColor) }
            inner()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: Self.innerWidth, alignment: .leading)
        .background(innerCardBackground)
        .accessibilityIdentifier(id)
    }

    /// 発表前後の値動き(発表の 5 時間前〜5 時間後)。発表前の価格と、発表後の高値・安値・変動幅(pips)。
    private func reactionCard(_ reaction: PriceBandEventReaction) -> some View {
        card(PriceBandText.reactionTitle, id: "priceBandReaction") {
            HStack(spacing: 4) {
                NotoText.text(PriceBandText.reactionPreLabel, size: 7.5).foregroundStyle(SettingsCardStyle.subtitleColor)
                NotoText.text(priceText(reaction.prePrice), size: 9).foregroundStyle(.white)
                    .accessibilityIdentifier("priceBandReactionPre")
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                reactionCell(
                    label: PriceBandText.reactionHighLabel, color: V5P.red, price: reaction.postHigh,
                    pips: reaction.postHighPips, id: "priceBandReactionHigh"
                )
                reactionCell(
                    label: PriceBandText.reactionLowLabel, color: V5P.green, price: reaction.postLow,
                    pips: reaction.postLowPips, id: "priceBandReactionLow"
                )
                reactionCell(
                    label: PriceBandText.reactionRangeLabel, color: V5P.cyan, price: nil,
                    pips: reaction.rangePips, id: "priceBandReactionRange", signed: false
                )
            }
            ForEach(reaction.messages, id: \.self) { message in
                NotoText.text(message, size: 6).foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func priceText(_ price: Double?) -> String {
        price.map { PriceBandMath.formatPrice($0, symbol: symbol) } ?? "—"
    }

    private func reactionCell(
        label: String, color: Color, price: Double?, pips: Double?, id: String, signed: Bool = true
    ) -> some View {
        let pipsText: String = pips.map { signed ? PriceBandMath.formatPips($0) : String(format: "%.1f", $0) } ?? "—"
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 5, height: 5)
                NotoText.text(label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            }
            if price != nil {
                NotoText.text(priceText(price), size: 8.5).foregroundStyle(.white)
            }
            HStack(spacing: 2) {
                NotoText.text(pipsText, size: 8.5).foregroundStyle(color)
                NotoText.text("pips", size: 6.5).foregroundStyle(SettingsCardStyle.subtitleColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// 価格帯の概要(抵抗帯まで・支持帯まで・現在価格の 3 列)。
    private func overviewCard(_ summary: PriceBandSummary, currentPrice: Double) -> some View {
        card(PriceBandText.overviewTitle, id: "priceBandDistance") {
            HStack(alignment: .top, spacing: 4) {
                overviewCell(
                    label: PriceBandText.resistanceDistanceLabel, color: V5P.red, pips: summary.resistancePips,
                    price: summary.resistance.map { PriceBandText.nearEdgePrice(level: $0, currentPrice: currentPrice) },
                    id: "priceBandDistanceResistance"
                )
                overviewCell(
                    label: PriceBandText.supportDistanceLabel, color: V5P.green, pips: summary.supportPips,
                    price: summary.support.map { PriceBandText.nearEdgePrice(level: $0, currentPrice: currentPrice) },
                    id: "priceBandDistanceSupport"
                )
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Circle().fill(V5P.blue).frame(width: 5, height: 5)
                        NotoText.text(PriceBandText.currentPriceLabel, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
                    }
                    NotoText.text(priceText(currentPrice), size: 11).foregroundStyle(.white)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("priceBandOverviewCurrent")
            }
        }
    }

    private func overviewCell(label: String, color: Color, pips: Double?, price: Double?, id: String) -> some View {
        let valueText: String = pips.map { PriceBandMath.formatPips($0) } ?? "—"
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 5, height: 5)
                NotoText.text(label, size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            }
            HStack(spacing: 2) {
                NotoText.text(valueText, size: 11).foregroundStyle(color)
                NotoText.text("pips", size: 7).foregroundStyle(SettingsCardStyle.subtitleColor)
            }
            if let price {
                NotoText.text("(\(priceText(price)))", size: 7).foregroundStyle(.white)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// チャートでドラッグし終えた利用者の帯を保存する(見本は保存しない。値の検証は `UserPriceBandEditor`)。
    private func commitUserBand(id: UUID, lower: Double, upper: Double) {
        selectedUserBandID = id
        selectedLevelID = id.uuidString
        viewModel.resizeUserBand(id: id, lower: lower, upper: upper)
    }

    private func selectedLevel(in levels: [PriceBandLevel]) -> PriceBandLevel? {
        guard let id = selectedLevelID else { return nil }
        return levels.first { $0.id == id }
    }

    /// 凡例(抵抗帯・支持帯・自分の帯の色)。1 行に収める。
    private var legendRow: some View {
        HStack(spacing: 8) {
            legendItem(color: V5P.red, text: PriceBandText.legendResistance, dashed: false)
            legendItem(color: V5P.green, text: PriceBandText.legendSupport, dashed: false)
            legendItem(color: V5P.green, text: PriceBandText.legendUser, dashed: true)
            Spacer(minLength: 0)
        }
        .frame(width: Self.innerWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("凡例。赤は抵抗帯、緑は支持帯、破線の枠は自分の帯")
        .accessibilityIdentifier("priceBandLegend")
    }

    private func legendItem(color: Color, text: String, dashed: Bool) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color.opacity(dashed ? 0.10 : 0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 1.5)
                        .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 0.7, dash: dashed ? [2, 1.5] : []))
                )
                .frame(width: 10, height: 6)
            NotoText.text(text, size: 6.5).foregroundStyle(SettingsCardStyle.subtitleColor)
        }
    }

    private func basisCard(_ level: PriceBandLevel?) -> some View {
        let lines = PriceBandText.basisLines(level: level)
        let title: String = {
            guard let level else { return PriceBandText.basisTitle }
            let name = level.isUser ? PriceBandText.userBandName : PriceBandText.kindName(level.kind)
            return "\(PriceBandText.basisTitle)・\(name)"
        }()
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V5P.yellow)
                NotoText.text(title, size: 8).foregroundStyle(.white)
            }
            // 左の青い線は本文の高さに合わせる(overlay なので高さが広がらない)。
            VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { line in
                        NotoText.text(line, size: 7.5)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    NotoText.text(PriceBandText.estimateLimitNote, size: 6)
                        .foregroundStyle(SettingsCardStyle.subtitleColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("priceBandEstimateLimit")
            }
            .padding(.leading, 6)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1).fill(V5P.blue).frame(width: 2)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: Self.innerWidth, alignment: .leading)
        .background(innerCardBackground)
        .accessibilityIdentifier("priceBandBasis")
    }

    /// 過去の反応履歴(サーバーが返したときだけ。日付・アイコン・「支持帯付近で反発 (+42 pips)」)。
    @ViewBuilder
    private func historyCard() -> some View {
        let items = (viewModel.context?.reactionHistory ?? []).filter { $0.kind != nil }.prefix(3)
        if !items.isEmpty {
            card(PriceBandText.historyTitle, id: "priceBandHistory") {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    if let text = PriceBandText.historyText(item) {
                        let bounce = item.kind == .supportBounce
                        HStack(spacing: 4) {
                            NotoText.text(AppPreferences.shared.dateString(item.date), size: 7)
                                .foregroundStyle(SettingsCardStyle.subtitleColor)
                                .frame(width: 44, alignment: .leading)
                            Image(systemName: bounce ? "checkmark.circle.fill" : "arrow.down.right.circle.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(bounce ? V5P.green : V5P.red)
                            NotoText.text(text, size: 7.5).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: - 価格帯の編集

    private var effectiveSelectedUserBand: UserPriceBand? {
        let bands = viewModel.userBands
        if let id = selectedUserBandID, let match = bands.first(where: { $0.id == id }) { return match }
        return bands.last
    }

    private func editCard() -> some View {
        let enabled = viewModel.userBandsEnabled
        let hasBands = !viewModel.userBands.isEmpty
        return HStack(spacing: 5) {
            editButton(icon: "plus", title: "追加", enabled: enabled, id: "priceBandUserAdd") {
                editor = .add
            }
            editButton(icon: "pencil", title: "修正", enabled: enabled && hasBands, id: "priceBandUserEdit") {
                requestBandAction(.edit)
            }
            editButton(icon: "trash", title: "削除", enabled: enabled && hasBands, id: "priceBandUserDelete") {
                requestBandAction(.delete)
            }
        }
        .frame(width: Self.innerWidth)
        .accessibilityIdentifier("priceBandEdit")
        .confirmationDialog(
            pendingAction == .delete ? "削除する価格帯を選択" : "修正する価格帯を選択",
            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
            titleVisibility: .visible
        ) {
            ForEach(viewModel.userBands) { band in
                Button(
                    "\(PriceBandText.userBandName) \(PriceBandMath.formatRange(lower: band.lower, upper: band.upper, symbol: symbol))"
                ) { perform(pendingAction, on: band.id) }
            }
            Button("キャンセル", role: .cancel) { pendingAction = nil }
        } message: {
            Text(isSample ? PriceBandText.sampleEditNote : PriceBandText.userBandNote)
        }
    }

    /// 帯が 1 本ならそのまま実行、複数あれば選択ダイアログ(最後に作った帯が既定)。
    private func requestBandAction(_ action: BandAction) {
        if viewModel.userBands.count > 1 {
            pendingAction = action
        } else if let band = effectiveSelectedUserBand {
            perform(action, on: band.id)
        }
    }

    private func perform(_ action: BandAction?, on id: UUID) {
        selectedUserBandID = id
        switch action {
        case .edit: editor = .edit(id)
        case .delete:
            viewModel.removeUserBand(id: id)
            selectedUserBandID = nil
        case nil: break
        }
        pendingAction = nil
    }

    private func editButton(
        icon: String, title: String, enabled: Bool, id: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                NotoText.text(title, size: 10.5)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(V5P.panel2.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(V5P.blue.opacity(0.85), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func editSheet(for current: EditorMode) -> some View {
        let price = viewModel.state.snapshot?.currentPrice ?? PriceBandSampleData.anchorPrice(symbol: symbol)
        let pip = PriceBandMath.pipSize(symbol: symbol)
        switch current {
        case .add:
            PriceBandEditSheet(
                title: "価格帯を追加", symbol: symbol, initialKind: .support,
                initialLower: price - 15 * pip, initialUpper: price - 5 * pip,
                onSave: { kind, lower, upper in
                    let error = viewModel.addUserBand(lower: lower, upper: upper, kind: kind)
                    if error == nil { editor = nil }
                    return error
                },
                onCancel: { editor = nil }
            )
        case .edit(let id):
            if let band = viewModel.userBands.first(where: { $0.id == id }) {
                PriceBandEditSheet(
                    title: "価格帯を修正", symbol: symbol,
                    initialKind: band.effectiveKind(currentPrice: price) == .resistance ? .resistance : .support,
                    initialLower: band.lower, initialUpper: band.upper,
                    onSave: { kind, lower, upper in
                        let error = viewModel.editUserBand(id: id, lower: lower, upper: upper, kind: kind)
                        if error == nil { editor = nil }
                        return error
                    },
                    onCancel: { editor = nil }
                )
            } else {
                Text("対象の価格帯が見つかりません").padding()
            }
        }
    }
}

/// 価格帯の追加・修正ダイアログ(種類・下限・上限)。シートは拡大キャンバスの外に出るので、通常のサイズで作る。
struct PriceBandEditSheet: View {
    let title: String
    let symbol: String
    let onSave: (PriceBandKind, Double, Double) -> UserPriceBandEditError?
    let onCancel: () -> Void

    @State private var kind: PriceBandKind
    @State private var lowerText: String
    @State private var upperText: String
    @State private var errorMessage: String? = nil

    init(
        title: String, symbol: String, initialKind: PriceBandKind, initialLower: Double, initialUpper: Double,
        onSave: @escaping (PriceBandKind, Double, Double) -> UserPriceBandEditError?,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.onSave = onSave
        self.onCancel = onCancel
        _kind = State(initialValue: initialKind)
        _lowerText = State(initialValue: PriceBandMath.formatPrice(initialLower, symbol: symbol))
        _upperText = State(initialValue: PriceBandMath.formatPrice(initialUpper, symbol: symbol))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Picker("種類", selection: $kind) {
                Text(PriceBandText.supportName).tag(PriceBandKind.support)
                Text(PriceBandText.resistanceName).tag(PriceBandKind.resistance)
            }
            .pickerStyle(.segmented)
            HStack {
                Text("下限").frame(width: 40, alignment: .leading)
                TextField("下限の価格", text: $lowerText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("上限").frame(width: 40, alignment: .leading)
                TextField("上限の価格", text: $upperText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
            }
            if let message = errorMessage {
                Text(message).font(.footnote).foregroundColor(.red)
            }
            HStack {
                Button("キャンセル", action: onCancel)
                Spacer()
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .preferredColorScheme(.dark)
    }

    private func save() {
        guard let values = PriceBandEditInput.parse(lower: lowerText, upper: upperText) else {
            errorMessage = "価格を数値で入力してください。"
            return
        }
        if let error = onSave(kind, values.lower, values.upper) {
            switch error {
            case .invalidPrice: errorMessage = "価格が正しくありません。"
            case .limitReached: errorMessage = "追加できる数の上限です。"
            case .notFound: errorMessage = "対象の価格帯が見つかりません。"
            }
        }
    }
}

/// 『価格帯分析』の入口。サーバーの `price_band_real_enabled`(かつ `price_features_enabled`)が true のときだけ実データ、
/// それ以外(既定・取得失敗・ログアウト)は見本(架空データ)。通貨ペアを切り替えたら作り直す。
struct PriceBandEntryView: View {
    let apiClient: APIClient
    @ObservedObject private var plan = PlanStore.shared
    @State private var symbol: String = StaticFXPairCatalog.seededSymbols[0]

    var body: some View {
        if plan.priceBandRealVisible {
            PriceBandRootView(
                dataSource: RealPriceBandDataSource(apiClient: apiClient, symbol: symbol),
                mode: .real(symbol: symbol),
                onSelectSymbol: { symbol = $0 }
            )
            .id("priceBandReal-" + symbol)
        } else {
            PriceBandRootView(mode: .sample, symbol: symbol, onSelectSymbol: { symbol = $0 })
                .id("priceBandSample-" + symbol)
        }
    }
}
