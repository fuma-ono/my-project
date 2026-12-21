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
        onTermsRequired: @escaping () -> Void
    ) {
        let service = CommunityPostService(apiClient: apiClient)
        _composer = StateObject(wrappedValue: CommunityComposerViewModel(service: service))
        _tagOptions = StateObject(wrappedValue: CommunityComposeOptionsViewModel(service: service))
        self.options = options
        self.onPosted = onPosted
        self.onClose = onClose
        self.onTermsRequired = onTermsRequired
    }

    var body: some View {
        content
            .task { await tagOptions.load() }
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

    /// 見本 s1_07 の並び: 通貨ペア(ピル)→ イベント(1 行の選択)→ [予想: フラグ ON のときだけ]→ タイトル → 本文(見出しの右に文字数)
    /// → 注意の枠 → 下に「キャンセル」「投稿する」を横並び。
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
                        .flowGap(28)
                    ZStack(alignment: .leading) {
                        if composer.draftTitle.isEmpty {
                            FlowText.text(CommunityPostFlowText.titlePlaceholder.text, px: 24)
                                .foregroundStyle(CommunityPalette.textPlaceholder)
                                .allowsHitTesting(false)
                        }
                        TextField("", text: $composer.draftTitle)
                            .flowFont(px: 24)
                            .disabled(isSubmitting)
                            .accessibilityIdentifier("community.compose.title")
                    }
                    .frame(height: 64 * unit)
                    .padding(.horizontal, 26 * unit)
                    .foregroundStyle(Color.white)
                    .background(fieldBackground(radius: 20))
                    .flowGap(6)

                    fieldLabelRow(title: CommunityFeedText.fieldBody.text, count: composer.bodyCount,
                                  limit: CommunityComposerLimits.bodyMaxLength, id: "community.compose.bodyCounter")
                        .flowGap(10)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $composer.draftBody)
                            .scrollContentBackground(.hidden)
                            .flowFont(px: 22)
                            .foregroundStyle(CommunityPalette.textBody)
                            .disabled(isSubmitting)
                            .padding(.horizontal, -5)
                            .padding(.vertical, -8)
                            .accessibilityIdentifier("community.compose.body")
                        if composer.draftBody.isEmpty {
                            FlowText.text(CommunityPostFlowText.bodyPlaceholder.text, px: 22)
                                .foregroundStyle(CommunityPalette.textPlaceholder)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 26 * unit)
                    .padding(.vertical, 16 * unit)
                    .frame(height: 250 * unit, alignment: .topLeading)
                    .background(fieldBackground(radius: 20))
                    .flowGap(6)

                    noticeBox
                        .flowGap(26)

                    failureSection
                        .flowGap(16)
                }
                .padding(.horizontal, 40 * unit)
                .padding(.top, 25 * unit)
                .padding(.bottom, 24 * unit)
            }
            HStack(spacing: 30 * unit) {
                CommunityFlowSecondaryButton(
                    title: CommunityFeedText.cancel.text,
                    isEnabled: !isSubmitting,
                    accessibilityId: "community.compose.cancelBottom"
                ) {
                    onClose(.cancelled)
                }
                .frame(width: 360 * unit)
                CommunityFlowPrimaryButton(
                    title: isSubmitting ? CommunityFeedText.submitting.text : CommunityFeedText.submit.text,
                    isLoading: isSubmitting,
                    isEnabled: composer.canSubmit,
                    accessibilityId: "community.compose.submit"
                ) {
                    Task { _ = await composer.submit() }
                }
            }
            .padding(.horizontal, 40 * unit)
            .padding(.bottom, 181 * unit)
        }
    }

    private var isSubmitting: Bool { composer.state == .submitting }

    private func fieldBackground(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius * unit, style: .continuous)
            .fill(CommunityPalette.optionFill)
            .overlay(RoundedRectangle(cornerRadius: radius * unit, style: .continuous).stroke(CommunityPalette.optionBorder, lineWidth: 2 * unit))
    }

    private func sectionLabel(_ text: String) -> some View {
        FlowText.text(text, px: 22)
            .foregroundStyle(CommunityPalette.textSecondary)
            .frame(height: 32 * unit)
    }

    private func fieldLabelRow(title: String, count: Int, limit: Int, id: String) -> some View {
        HStack {
            sectionLabel(title)
            Spacer()
            FlowText.text(CommunityFeedText.counter(count: count, max: limit), px: 19)
                .foregroundStyle(count > limit ? V5P.red : CommunityPalette.textSecondary)
                .accessibilityIdentifier(id)
        }
    }

    /// 注意の枠(見本の琥珀色)。文言は同意画面の要約の既存の項目。
    private var noticeBox: some View {
        FlowText.text(CommunityPostFlowText.composeNotice, px: 19)
            .foregroundStyle(CommunityPalette.eventText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22 * unit)
            .padding(.vertical, 18 * unit)
            .background(
                RoundedRectangle(cornerRadius: 16 * unit, style: .continuous)
                    .fill(CommunityPalette.eventText.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: 16 * unit, style: .continuous)
                        .stroke(CommunityPalette.eventText.opacity(0.4), lineWidth: 2 * unit))
            )
            .accessibilityIdentifier("community.compose.notice")
    }

    // MARK: タグ

    @ViewBuilder private var tagSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel(CommunityPostFlowText.pairLabel.text)
            if tagOptions.hasLoadError {
                CommunityFlowCaption(text: CommunityPostFlowText.tagsLoadFailed.text)
            }
            pairPills
                .flowGap(4)
            sectionLabel(CommunityPostFlowText.eventLabel.text)
                .flowGap(22)
            eventMenu
                .flowGap(2)
        }
    }

    private var pairPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12 * unit) {
                ForEach(tagOptions.pairs) { item in
                    let selected = composer.selectedPairId == item.fxPairId
                    Button {
                        composer.selectedPairId = selected ? nil : item.fxPairId
                    } label: {
                        FlowText.text(item.symbol, px: 21)
                            .foregroundStyle(selected ? Color.white : CommunityPalette.textSecondary)
                            .padding(.horizontal, 20 * unit)
                            .frame(height: 52 * unit)
                            .background(pillBackground(selected: selected))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 8 * unit)
            .padding(.horizontal, 4 * unit)
        }
        .padding(.horizontal, -4 * unit)
        .padding(.vertical, -8 * unit)
        .frame(height: 52 * unit)
        .accessibilityIdentifier("community.compose.pair")
    }

    @ViewBuilder private func pillBackground(selected: Bool) -> some View {
        if selected {
            Capsule()
                .fill(LinearGradient(colors: [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color(red: 0, green: 150 / 255, blue: 1).opacity(0.75), radius: 7 * unit)
        } else {
            Capsule()
                .fill(CommunityPalette.pillFill)
                .overlay(Capsule().stroke(CommunityPalette.pillBorder, lineWidth: 2 * unit))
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
            HStack(spacing: 8 * unit) {
                FlowText.text(value ?? CommunityPostFlowText.tagNone.text, px: 22)
                    .foregroundStyle(value == nil ? CommunityPalette.textSecondary : Color.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 18 * unit, weight: .semibold))
                    .foregroundStyle(CommunityPalette.hex(0x00B4EC))
            }
            .padding(.horizontal, 26 * unit)
            .frame(height: 58 * unit)
            .background(
                Capsule()
                    .fill(CommunityPalette.optionFill)
                    .overlay(Capsule().stroke(CommunityPalette.optionBorder, lineWidth: 2 * unit))
            )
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
