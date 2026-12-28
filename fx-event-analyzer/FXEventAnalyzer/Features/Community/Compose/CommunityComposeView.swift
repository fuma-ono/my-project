import SwiftUI

/// 3. 投稿の作成の画面(4. 投稿もここの送信)。分析(ANALYSIS)の投稿だけ。【仮】構造だけ。
/// 入力・検証・送信・失敗の分類は既存の `CommunityComposerViewModel` を使う(失敗の文言は `CommunityFeedText.message(for:)`)。
/// - 予想の入力欄: `options.predictionsEnabled` が false(既定)のときは出さない。
/// - 失敗: 入力欄のそばに一文を常に出し、再試行しても変わらないもの(上限・停止・招待外など)はダイアログも出す。
///   同意が要る失敗(termsNotAccepted)は同意の流れへ戻る導線を出す(`onTermsRequired`)。
/// - 成功: 公開は「投稿しました」、確認中(202)は確認ののち公開される旨を出す。どちらも `onPosted` を呼んでから、閉じるで終わる。
struct CommunityComposeView: View {
    @StateObject private var composer: CommunityComposerViewModel
    @StateObject private var tagOptions: CommunityComposeOptionsViewModel
    @State private var dialogMessage: String?
    @State private var reportedResult = false
    @State private var showsHelp = false
    @State private var shouldDefaultPair: Bool
    @Environment(\.flowUnit) private var unit

    private let options: CommunityComposeOptions
    private let onPosted: (CommunityPost) -> Void
    private let onClose: (CommunityPostFlowResult) -> Void
    private let onTermsRequired: () -> Void

    init(
        apiClient: APIClient,
        options: CommunityComposeOptions,
        onPosted: @escaping (CommunityPost) -> Void,
        onClose: @escaping (CommunityPostFlowResult) -> Void,
        onTermsRequired: @escaping () -> Void,
        initialTitle: String = "",
        initialBody: String = "",
        initialPairId: String? = nil
    ) {
        // 見本は USD/JPY を最初から選んだ状態。初期値の指定があるとき(プレビュー)は既定を入れない。
        _shouldDefaultPair = State(initialValue: initialPairId == nil)
        let service = CommunityPostService(apiClient: apiClient)
        let composerModel = CommunityComposerViewModel(service: service)
        // 見た目の書き出し(プレビュー)用の初期値。通常は空のまま。
        composerModel.draftTitle = initialTitle
        composerModel.draftBody = initialBody
        composerModel.selectedPairId = initialPairId
        _composer = StateObject(wrappedValue: composerModel)
        _tagOptions = StateObject(wrappedValue: CommunityComposeOptionsViewModel(service: service))
        self.options = options
        self.onPosted = onPosted
        self.onClose = onClose
        self.onTermsRequired = onTermsRequired
    }

    var body: some View {
        content
            .task {
                await tagOptions.load()
                // 候補が読めたら USD/JPY を最初から選ぶ(任意の項目。もう一度押せば外せる。外したあとは入れ直さない)。
                if shouldDefaultPair {
                    shouldDefaultPair = false
                    if composer.selectedPairId == nil,
                       let item = CommunityComposePairChips.item(forPrimary: CommunityComposePairChips.primarySymbols[0], in: tagOptions.pairs) {
                        composer.selectedPairId = item.fxPairId
                    }
                }
            }
            .onChange(of: composer.state) { _, newState in
                handle(newState)
            }
            .alert(
                CommunityPostFlowText.dialogTitle.text,
                isPresented: Binding(
                    get: { dialogMessage != nil },
                    set: { if !$0 { dialogMessage = nil } }
                ),
                actions: {
                    Button(CommunityPostFlowText.ok.text, role: .cancel) {}
                },
                message: {
                    Text(dialogMessage ?? "")
                }
            )
            .sheet(isPresented: $showsHelp) { CommunityComposeHelpSheet() }
            .accessibilityIdentifier("community.compose")
    }

    @ViewBuilder private var content: some View {
        switch composer.state {
        case .published(let post):
            resultPanel(title: CommunityPostFlowText.publishedTitle.text, detail: nil, post: post, held: false)
        case .held(let post):
            resultPanel(title: CommunityPostFlowText.heldTitle.text, detail: CommunityFeedText.held.text, post: post, held: true)
        case .editing, .submitting, .failed:
            form
        }
    }

    // MARK: 入力

    /// 新デザイン(852px 幅の見本)の並び: 通貨ペア(チップ)→ イベント(1 行の選択)→ [予想: フラグ ON のときだけ]→ タイトル → 本文(見出しの右に文字数)
    /// → 注意の枠 → 下に「キャンセル」「投稿する」を横並び。下のタブバーは枠(`CommunityFlowChrome`)が出す。
    private var form: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    tagSection

                    if options.predictionsEnabled {
                        // 予想の入力欄の枠(フラグ ON のときだけ。第 1 版は OFF で出ない)。入力の中身は予想の機能の担当。
                        CommunityFlowCaption(text: CommunityPostFlowText.predictionSlot.text)
                            .accessibilityIdentifier("community.compose.predictionSlot")
                            .flowGap(24)
                    }

                    fieldLabelRow(title: CommunityFeedText.fieldTitle.text, count: composer.titleCount,
                                  limit: CommunityComposerLimits.titleMaxLength, id: "community.compose.titleCounter")
                        .flowGap(44)
                    HStack(spacing: 21 * unit) {
                        Image(systemName: "pencil.line")
                            .font(.system(size: 42 * unit, weight: .regular))
                            .foregroundStyle(CommunityComposePalette.iconBlue)
                            .frame(width: 40 * unit)
                            .accessibilityHidden(true)
                        ZStack(alignment: .leading) {
                            if composer.draftTitle.isEmpty {
                                FlowText.text(CommunityPostFlowText.composeTitlePlaceholder.text, px: 31)
                                    .foregroundStyle(CommunityComposePalette.placeholder)
                                    .lineLimit(1)
                                    .allowsHitTesting(false)
                            }
                            TextField("", text: $composer.draftTitle)
                                .flowFont(px: 31)
                                .disabled(isSubmitting)
                                .accessibilityIdentifier("community.compose.title")
                        }
                    }
                    .frame(height: 88 * unit)
                    .padding(.horizontal, 37 * unit)
                    .foregroundStyle(Color.white)
                    .background(CommunityComposeBox())
                    .flowGap(11)

                    fieldLabelRow(title: CommunityFeedText.fieldBody.text, count: composer.bodyCount,
                                  limit: CommunityComposerLimits.bodyMaxLength, id: "community.compose.bodyCounter")
                        .flowGap(39)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $composer.draftBody)
                            .scrollContentBackground(.hidden)
                            .flowFont(px: 31)
                            .foregroundStyle(Color.white)
                            .disabled(isSubmitting)
                            .padding(.horizontal, -5)
                            .padding(.vertical, -8)
                            .accessibilityIdentifier("community.compose.body")
                        if composer.draftBody.isEmpty {
                            FlowText.text(CommunityPostFlowText.composeBodyPlaceholder.text, px: 31)
                                .foregroundStyle(CommunityComposePalette.placeholder)
                                .lineSpacing(2 * unit)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 470 * unit, alignment: .leading)
                                .allowsHitTesting(false)
                        }
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 40 * unit, weight: .regular))
                            .foregroundStyle(CommunityComposePalette.iconBlue)
                            .frame(width: 40 * unit)
                            .offset(x: -(106 - 39) * unit, y: 3 * unit)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .padding(.leading, 106 * unit)
                    .padding(.trailing, 28 * unit)
                    .padding(.top, 27 * unit)
                    .padding(.bottom, 20 * unit)
                    .frame(height: 313 * unit, alignment: .topLeading)
                    .background(CommunityComposeBox(fill: CommunityComposePalette.bodyFill))
                    .flowGap(12)

                    noticeBox
                        .flowGap(31)

                    failureSection
                        .flowGap(16)
                }
                .padding(.horizontal, 33 * unit)
                .padding(.top, 34.5 * unit)
                .padding(.bottom, 24 * unit)
            }
            HStack(spacing: 33 * unit) {
                CommunityComposeCancelButton(
                    title: CommunityFeedText.cancel.text,
                    isEnabled: !isSubmitting,
                    accessibilityId: "community.compose.cancelBottom"
                ) {
                    onClose(.cancelled)
                }
                CommunityComposeSubmitButton(
                    title: isSubmitting ? CommunityFeedText.submitting.text : CommunityFeedText.submit.text,
                    isLoading: isSubmitting,
                    isEnabled: composer.canSubmit,
                    accessibilityId: "community.compose.submit"
                ) {
                    Task { _ = await composer.submit() }
                }
            }
            .padding(.horizontal, 33 * unit)
            .padding(.bottom, 128 * unit)
        }
    }

    private var isSubmitting: Bool { composer.state == .submitting }

    private func sectionLabel(_ text: String) -> some View {
        FlowText.text(text, px: 33)
            .foregroundStyle(Color.white)
            .frame(height: 44 * unit)
    }

    private func fieldLabelRow(title: String, count: Int, limit: Int, id: String) -> some View {
        HStack(alignment: .lastTextBaseline) {
            sectionLabel(title)
            Spacer()
            FlowText.text(CommunityFeedText.counter(count: count, max: limit), px: 28)
                .foregroundStyle(count > limit ? V5P.red : Color.white)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 2 * unit)
    }

    /// 注意の枠(見本の黄色の文字と電球)。文言は同意画面の要約の既存の項目。
    private var noticeBox: some View {
        HStack(spacing: 24 * unit) {
            Image(systemName: "lightbulb")
                .font(.system(size: 46 * unit, weight: .medium))
                .foregroundStyle(CommunityComposePalette.notice)
                .frame(width: 40 * unit)
                .accessibilityHidden(true)
            FlowText.text(CommunityPostFlowText.composeNotice, px: 26)
                .foregroundStyle(CommunityComposePalette.notice)
                .lineSpacing(1 * unit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 462 * unit, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.leading, 39 * unit)
        .padding(.trailing, 22 * unit)
        .frame(maxWidth: .infinity, minHeight: 126 * unit, alignment: .leading)
        .background(CommunityComposeBox(radius: 28, fill: CommunityComposePalette.noticeFill, glow: 0.25))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community.compose.notice")
    }

    // MARK: タグ

    @ViewBuilder private var tagSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 「?」は見出しではなく「通貨ペア」の行の右(「その他」のチップの真上)。行の高さは変えない。
            HStack(spacing: 0) {
                sectionLabel(CommunityPostFlowText.pairLabel.text)
                Spacer(minLength: 0)
            }
            .overlay(alignment: .trailing) {
                CommunityComposeHelpButton { showsHelp = true }
                    .padding(.trailing, 67 * unit)
            }
            if tagOptions.hasLoadError {
                CommunityFlowCaption(text: CommunityPostFlowText.tagsLoadFailed.text)
            }
            pairChips
                .flowGap(17)
            sectionLabel(CommunityPostFlowText.eventLabel.text)
                .flowGap(45)
            eventMenu
                .flowGap(11)
        }
    }

    /// 通貨ペアのチップ(見本の幅 198・180・178・178、間 17.7px)。もう一度押すと外す。送る値(`fx_pair_id`)は候補のまま。
    private var pairChips: some View {
        let items = tagOptions.pairs
        let widths: [CGFloat] = [198, 180, 178, 178]
        return HStack(spacing: 17.7 * unit) {
            ForEach(Array(CommunityComposePairChips.primarySymbols.enumerated()), id: \.offset) { index, symbol in
                let item = CommunityComposePairChips.item(forPrimary: symbol, in: items)
                let selected = item != nil && composer.selectedPairId == item?.fxPairId
                Button {
                    if let item {
                        composer.selectedPairId = CommunityComposePairChips.toggled(current: composer.selectedPairId, picked: item.fxPairId)
                    }
                } label: {
                    chipLabel(CommunityComposePairChips.displayName(symbol), selected: selected, showsArrow: false)
                        .frame(width: widths[index] * unit)
                        .background(pillBackground(selected: selected))
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting || item == nil)
                .opacity(item == nil ? 0.5 : 1)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("community.compose.pair.\(symbol)")
            }
            otherMenu(items: items)
                .frame(width: widths[3] * unit)
        }
        .frame(height: 67 * unit)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.compose.pair")
    }

    private func chipLabel(_ text: String, selected: Bool, showsArrow: Bool) -> some View {
        HStack(spacing: 14 * unit) {
            FlowText.text(text, px: 29)
                .foregroundStyle(selected ? Color.white : CommunityComposePalette.chipText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if showsArrow {
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 22 * unit))
                    .foregroundStyle(Color.white)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 67 * unit)
    }

    /// 「その他」: チップにしない候補のメニュー。選んだペアがここにあるときは、その名前を選択の見た目で出す。
    private func otherMenu(items: [CommunityPairFilterItem]) -> some View {
        let others = CommunityComposePairChips.others(in: items)
        let current = CommunityComposePairChips.selectedOther(selectedId: composer.selectedPairId, in: items)
        let selected = current != nil
        return Menu {
            if others.isEmpty {
                Text(CommunityPostFlowText.pairOtherEmpty.text)
            }
            ForEach(others) { item in
                Button {
                    composer.selectedPairId = CommunityComposePairChips.toggled(current: composer.selectedPairId, picked: item.fxPairId)
                } label: {
                    if composer.selectedPairId == item.fxPairId {
                        Label(CommunityComposePairChips.displayName(item), systemImage: "checkmark")
                    } else {
                        Text(CommunityComposePairChips.displayName(item))
                    }
                }
            }
        } label: {
            chipLabel(
                current.map { CommunityComposePairChips.displayName($0) } ?? CommunityPostFlowText.pairOther.text,
                selected: selected,
                showsArrow: true
            )
            .background(pillBackground(selected: selected))
        }
        .disabled(isSubmitting)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("community.compose.pair.other")
    }

    @ViewBuilder private func pillBackground(selected: Bool) -> some View {
        if selected {
            Capsule()
                .fill(CommunityComposePalette.chipSelectedFill)
                .overlay(Capsule().strokeBorder(CommunityComposePalette.chipSelectedBorder, lineWidth: 3.5 * unit))
                .shadow(color: Color(red: 0, green: 0.7, blue: 1).opacity(0.75), radius: 9 * unit)
        } else {
            Capsule()
                .fill(CommunityComposePalette.chipFill)
                .overlay(Capsule().strokeBorder(CommunityComposePalette.chipBorder, lineWidth: 3 * unit))
        }
    }

    private var eventMenu: some View {
        Menu {
            Button(CommunityPostFlowText.tagNone.text) { composer.selectedEventId = nil }
            ForEach(tagOptions.events) { item in
                Button(item.name) { composer.selectedEventId = item.eventId }
            }
        } label: {
            let value = tagOptions.eventName(forEventId: composer.selectedEventId)
            HStack(spacing: 28 * unit) {
                Image(systemName: "calendar")
                    .font(.system(size: 36 * unit, weight: .regular))
                    .foregroundStyle(CommunityComposePalette.iconCyan)
                    .frame(width: 40 * unit)
                    .accessibilityHidden(true)
                FlowText.text(value ?? CommunityPostFlowText.tagNone.text, px: 31)
                    .foregroundStyle(value == nil ? CommunityComposePalette.placeholder : Color.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 28 * unit, weight: .bold))
                    .foregroundStyle(CommunityComposePalette.iconCyan)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 37 * unit)
            .frame(height: 85 * unit)
            .background(CommunityComposeBox(radius: 42))
        }
        .disabled(isSubmitting)
        .accessibilityIdentifier("community.compose.event")
    }

    // MARK: 失敗

    @ViewBuilder private var failureSection: some View {
        if let message = inputIssueMessage {
            CommunityFlowErrorText(text: message, accessibilityId: "community.compose.issue")
        }
        if case .failed(let failure) = composer.state {
            CommunityFlowErrorText(text: failureText(failure), accessibilityId: "community.compose.failure")
            if CommunityPostFlowText.presentation(for: failure) == .needsConsent {
                CommunityFlowSecondaryButton(
                    title: CommunityPostFlowText.consentRequiredButton.text,
                    accessibilityId: "community.compose.consent"
                ) {
                    onTermsRequired()
                }
            }
        }
    }

    /// 入力の不備(長さの超過だけ。空欄は送信ボタンが押せないだけで文は出さない)。
    private var inputIssueMessage: String? {
        for issue in composer.issues {
            switch issue {
            case .titleTooLong, .bodyTooLong:
                return CommunityFeedText.message(for: issue).text
            case .titleEmpty, .bodyEmpty:
                continue
            }
        }
        return nil
    }

    private func failureText(_ failure: CommunityPostsFailure) -> String {
        if failure == .cooldown, let seconds = composer.cooldownRemainingSeconds() {
            return CommunityPostFlowText.cooldownRemaining(seconds: seconds).text
        }
        return CommunityFeedText.message(for: failure).text
    }

    private func handle(_ state: CommunityComposerState) {
        switch state {
        case .failed(let failure):
            if CommunityPostFlowText.presentation(for: failure) == .dialog {
                dialogMessage = CommunityFeedText.message(for: failure).text
            }
        case .published(let post), .held(let post):
            if !reportedResult {
                reportedResult = true
                onPosted(post)
            }
        case .editing, .submitting:
            break
        }
    }

    // MARK: 結果

    private func resultPanel(title: String, detail: String?, post: CommunityPost, held: Bool) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: held ? "clock.badge.checkmark" : "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(V5P.cyan)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.white)
                .accessibilityIdentifier(held ? "community.compose.held" : "community.compose.published")
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CommunityFlowPrimaryButton(title: CommunityPostFlowText.close.text, accessibilityId: "community.compose.done") {
                if held {
                    onClose(CommunityPostFlowResult.held(post))
                } else {
                    onClose(CommunityPostFlowResult.posted(post))
                }
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
