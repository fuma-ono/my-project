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

    /// 見本 s1_07 の並び: 項目の見出し(右に文字数)→ 入力欄 → … → 下に「キャンセル」「投稿する」を横並び。
    private var form: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tagSection

                    if options.predictionsEnabled {
                        // 予想の入力欄の枠(フラグ ON のときだけ。第 1 版は OFF で出ない)。入力の中身は予想の機能の担当。
                        CommunityFlowCaption(text: CommunityPostFlowText.predictionSlot.text)
                            .accessibilityIdentifier("community.compose.predictionSlot")
                    }

                    fieldLabelRow(title: CommunityFeedText.fieldTitle.text, count: composer.titleCount,
                                  limit: CommunityComposerLimits.titleMaxLength, id: "community.compose.titleCounter")
                    TextField(CommunityPostFlowText.titlePlaceholder.text, text: $composer.draftTitle)
                        .disabled(isSubmitting)
                        .communityFlowField()
                        .accessibilityIdentifier("community.compose.title")

                    fieldLabelRow(title: CommunityFeedText.fieldBody.text, count: composer.bodyCount,
                                  limit: CommunityComposerLimits.bodyMaxLength, id: "community.compose.bodyCounter")
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $composer.draftBody)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 160)
                            .disabled(isSubmitting)
                            .accessibilityIdentifier("community.compose.body")
                        if composer.draftBody.isEmpty {
                            Text(CommunityPostFlowText.bodyPlaceholder.text)
                                .font(.body)
                                .foregroundStyle(CommunityPalette.textPlaceholder)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .communityFlowField()

                    failureSection
                }
                .padding(20)
            }
            HStack(spacing: 14) {
                CommunityFlowSecondaryButton(
                    title: CommunityFeedText.cancel.text,
                    isEnabled: !isSubmitting,
                    accessibilityId: "community.compose.cancelBottom"
                ) {
                    onClose(.cancelled)
                }
                CommunityFlowPrimaryButton(
                    title: isSubmitting ? CommunityFeedText.submitting.text : CommunityFeedText.submit.text,
                    isLoading: isSubmitting,
                    isEnabled: composer.canSubmit,
                    accessibilityId: "community.compose.submit"
                ) {
                    Task { _ = await composer.submit() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
    }

    private var isSubmitting: Bool { composer.state == .submitting }

    private func fieldLabelRow(title: String, count: Int, limit: Int, id: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CommunityPalette.textBody)
            Spacer()
            Text(CommunityFeedText.counter(count: count, max: limit))
                .font(.caption)
                .foregroundStyle(count > limit ? V5P.red : CommunityPalette.textSecondary)
                .accessibilityIdentifier(id)
        }
    }

    // MARK: タグ

    @ViewBuilder private var tagSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CommunityPostFlowText.tagsHeading.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CommunityPalette.textBody)
            if tagOptions.hasLoadError {
                CommunityFlowCaption(text: CommunityPostFlowText.tagsLoadFailed.text)
            }
            HStack(spacing: 10) {
                pairMenu
                eventMenu
            }
        }
    }

    private var pairMenu: some View {
        Menu {
            Button(CommunityPostFlowText.tagNone.text) { composer.selectedPairId = nil }
            ForEach(tagOptions.pairs) { item in
                Button(item.symbol) { composer.selectedPairId = item.fxPairId }
            }
        } label: {
            tagLabel(
                title: CommunityPostFlowText.pairLabel.text,
                value: tagOptions.symbol(forPairId: composer.selectedPairId)
            )
        }
        .disabled(isSubmitting)
        .accessibilityIdentifier("community.compose.pair")
    }

    private var eventMenu: some View {
        Menu {
            Button(CommunityPostFlowText.tagNone.text) { composer.selectedEventId = nil }
            ForEach(tagOptions.events) { item in
                Button(item.name) { composer.selectedEventId = item.eventId }
            }
        } label: {
            tagLabel(
                title: CommunityPostFlowText.eventLabel.text,
                value: tagOptions.eventName(forEventId: composer.selectedEventId)
            )
        }
        .disabled(isSubmitting)
        .accessibilityIdentifier("community.compose.event")
    }

    private func tagLabel(title: String, value: String?) -> some View {
        HStack(spacing: 6) {
            Text(value ?? title)
                .font(.footnote)
                .foregroundStyle(value == nil ? SettingsCardStyle.subtitleColor : Color.white)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2)
                .foregroundStyle(SettingsCardStyle.chevronColor)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.06))
                .overlay(Capsule().stroke(SettingsCardStyle.cardBorder, lineWidth: 1))
        )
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
