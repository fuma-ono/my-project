import SwiftUI

/// コメント 1 件(stages_v7 s1_05・s1_15・s1_37・s1_38)。丸い頭文字・名前・時刻・「・・・」/ 本文。
/// 枠だけの状態は文字だけの枠(本文・投稿者・理由は出さない)。
/// 「・・・」は他人のコメントなら通報・ブロック、自分のコメントなら削除(確認ダイアログは呼び出し側)。
struct CommunityCommentRowView: View {
    let display: CommunityCommentDisplay
    var isDeleting = false
    var onDelete: (() -> Void)?
    var onReport: (() -> Void)?
    var onBlock: (() -> Void)?

    var body: some View {
        if let frame = display.frame {
            CommunityFrameNoticeView(
                text: frame.text.text,
                showsIcon: false,
                accessibilityId: "community.comment.frame.\(display.id)"
            )
        } else {
            HStack(alignment: .top, spacing: CommunityMetrics.u(20)) {
                CommunityAvatar(initial: display.avatarInitial, name: display.authorName, diameterPx: 56)
                VStack(alignment: .leading, spacing: CommunityMetrics.u(10)) {
                    HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(14)) {
                        CommunityFont.text(display.authorName, px: 23)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        CommunityFont.text(display.timeText, px: 19)
                            .foregroundStyle(CommunityPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CommunityViewText.a11yAuthorLine(author: display.authorName, time: display.timeText))
                    if display.isOwnHeld {
                        CommunityFont.text(CommunityCommentText.heldNotice.text, px: 19)
                            .foregroundStyle(CommunityPalette.eventText)
                            .accessibilityIdentifier("community.comment.held.\(display.id)")
                    }
                    if let text = display.body {
                        CommunityFont.text(text, px: 22.5)
                            .foregroundStyle(CommunityPalette.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
                menu
            }
            .padding(.horizontal, CommunityMetrics.u(15))
            .opacity(isDeleting ? 0.5 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("community.comment.row.\(display.id)")
        }
    }

    @ViewBuilder private var menu: some View {
        if onDelete != nil || onReport != nil || onBlock != nil {
            Menu {
                if let onDelete {
                    Button(CommunityCommentText.delete.text) { onDelete() }
                }
                if let onReport {
                    Button(CommunityModerationText.reportSubmit.text) { onReport() }
                }
                if let onBlock {
                    Button(CommunityModerationText.blockConfirm.text) { onBlock() }
                }
            } label: {
                CommunityDotsLabel()
            }
            .disabled(isDeleting)
            .accessibilityLabel(CommunityViewText.menuTitle.text)
            .accessibilityIdentifier("community.comment.menu.\(display.id)")
        }
    }
}

/// コメント一覧(見出し + 状態の切り替え + さらに表示)。`CommunityCommentListViewModel` を観測する。
/// 取得に失敗したら再試行、0 件なら「コメントはまだありません」。追加読み込みは「さらに表示」ボタン(HQ 既定)。
/// 自分のコメントの削除の確認・完了は呼び出し側(`onDelete`)。
struct CommunityCommentsSectionView: View {
    @ObservedObject var list: CommunityCommentListViewModel
    var onReport: (CommunityCommentItem) -> Void
    var onBlock: (CommunityCommentItem) -> Void
    var onDelete: (CommunityCommentItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(22)) {
            CommunityFont.text(CommunityViewText.commentsHeading.text, px: 26)
                .foregroundStyle(Color.white)
                .padding(.horizontal, CommunityMetrics.u(15))
                .accessibilityAddTraits(.isHeader)
            content
        }
        .accessibilityIdentifier("community.comments")
    }

    @ViewBuilder private var content: some View {
        switch list.state {
        case .loading:
            ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, CommunityMetrics.u(40))
                .accessibilityLabel(CommunityViewText.a11yLoading.text)
                .accessibilityIdentifier("community.comments.loading")
        case .empty:
            VStack(spacing: CommunityMetrics.u(16)) {
                CommunityFont.text(CommunityCommentText.emptyTitle.text, px: 22)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .frame(maxWidth: .infinity)
                if list.hasMore {
                    loadMoreButton
                }
            }
            .padding(.vertical, CommunityMetrics.u(30))
            .accessibilityIdentifier("community.comments.empty")
        case .error(let failure):
            VStack(spacing: CommunityMetrics.u(16)) {
                CommunityFont.text(CommunityCommentText.errorTitle.text, px: 24)
                    .foregroundStyle(Color.white)
                CommunityFont.text(CommunityCommentText.message(for: failure).text, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                CommunityOutlineButton(
                    title: CommunityCommentText.retry.text,
                    px: 22,
                    textColor: Color.white,
                    minWidth: 200,
                    height: 56
                ) {
                    Task { await list.load() }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, CommunityMetrics.u(30))
            .accessibilityIdentifier("community.comments.error")
        case .loaded(let items):
            LazyVStack(alignment: .leading, spacing: CommunityMetrics.u(30)) {
                ForEach(items) { item in
                    row(item)
                }
            }
            if list.hasMore {
                VStack(spacing: CommunityMetrics.u(10)) {
                    if list.loadMoreFailed {
                        CommunityFont.text(CommunityCommentText.loadMoreFailed.text, px: 20)
                            .foregroundStyle(CommunityPalette.hex(0xF25577))
                    }
                    loadMoreButton
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func row(_ item: CommunityCommentItem) -> some View {
        let display = CommunityCommentDisplay.make(item: item)
        return CommunityCommentRowView(
            display: display,
            isDeleting: list.deletingIds.contains(item.id),
            onDelete: display.isOwn && display.frame == nil ? { onDelete(item) } : nil,
            onReport: display.blockableAuthorId != nil ? { onReport(item) } : nil,
            onBlock: display.blockableAuthorId != nil ? { onBlock(item) } : nil
        )
    }

    private var loadMoreButton: some View {
        CommunityOutlineButton(
            title: CommunityCommentText.loadMore.text,
            px: 22,
            minWidth: 220,
            height: 56,
            isLoading: list.isLoadingMore
        ) {
            Task { await list.loadMore() }
        }
        .accessibilityIdentifier("community.comments.loadMore")
    }
}

/// コメント入力欄(stages_v7 s1_05・s1_06)。
/// - 畳んだ状態: 「コメントを書く」+「送信」(入力が空のあいだ送信は無効)。入力を始めると広がる。
/// - 広がった状態: 複数行の入力 + カウンター(「27 / 200」。上限の 80% から強調)+「キャンセル」「送信」。
/// - 書き込めないとき(招待外・停止中など)は、入力欄の代わりに案内の帯を出す(s1_24 の推奨案)。
/// 送信の結果(確認中・失敗)は入力欄の上に一言。結果は入力を始めると消える。
struct CommunityCommentInputView: View {
    @ObservedObject var composer: CommunityCommentComposerViewModel
    @ObservedObject var access: CommunityAccessViewModel
    let onSubmitted: (CommunityCommentItem) -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        if access.canComment {
            inputBar
        } else if let guidance = access.guidance {
            guidanceBar(guidance)
        } else {
            // アクセス判定の読み込み中。入力欄は出すが、押せない。
            disabledBar
        }
    }

    // MARK: 案内

    @ViewBuilder
    private func guidanceBar(_ guidance: CommunityAccessGuidance) -> some View {
        if case .loadFailed = guidance {
            CommunityGuidanceBar(
                text: CommunityAccessText.message(for: guidance).text,
                retryTitle: CommunityAccessText.retry.text,
                onRetry: { Task { await access.load() } },
                accessibilityId: "community.comment.guidance"
            )
        } else {
            CommunityGuidanceBar(
                text: CommunityAccessText.message(for: guidance).text,
                accessibilityId: "community.comment.guidance"
            )
        }
    }

    private var disabledBar: some View {
        HStack {
            CommunityFont.text(CommunityCommentText.inputPlaceholder.text, px: 24)
                .foregroundStyle(CommunityPalette.textPlaceholder)
            Spacer(minLength: 0)
            sendLabel(isEnabled: false)
        }
        .padding(.horizontal, CommunityMetrics.u(40))
        .frame(height: CommunityMetrics.u(103))
        .background(barBackground)
        .opacity(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CommunityCommentText.inputPlaceholder.text)
        .accessibilityAddTraits(.isStaticText)
    }

    // MARK: 入力欄

    private var isExpanded: Bool {
        isFocused || !composer.draft.isEmpty
    }

    private var counter: CommunityDisplayCounter {
        CommunityDisplayCounter.comment(composer.draft)
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(10)) {
            resultNotice
            VStack(alignment: .leading, spacing: CommunityMetrics.u(12)) {
                HStack(alignment: .center, spacing: CommunityMetrics.u(16)) {
                    TextField(
                        "",
                        text: $composer.draft,
                        prompt: CommunityFont.text(CommunityCommentText.inputPlaceholder.text, px: 24)
                            .foregroundStyle(CommunityPalette.textPlaceholder),
                        axis: .vertical
                    )
                    .font(CommunityFont.font(px: 24))
                    .foregroundStyle(Color.white)
                    .tint(CommunityPalette.accent)
                    .lineLimit(1...(isExpanded ? 5 : 1))
                    .focused($isFocused)
                    .submitLabel(.return)
                    .accessibilityLabel(CommunityCommentText.inputPlaceholder.text)
                    .accessibilityValue(counter.accessibilityValue)
                    .accessibilityIdentifier("community.comment.input")
                    if !isExpanded {
                        sendButton
                    }
                }
                if isExpanded {
                    HStack(spacing: CommunityMetrics.u(20)) {
                        CommunityFont.text(counter.text, px: 20)
                            .foregroundStyle(counterColor)
                            .accessibilityHidden(true)
                            .accessibilityIdentifier("community.comment.counter")
                        Spacer(minLength: 0)
                        Button {
                            composer.draft = ""
                            composer.dismissResult()
                            isFocused = false
                        } label: {
                            CommunityFont.text(CommunityViewText.cancel.text, px: 24)
                                .foregroundStyle(CommunityPalette.linkLight)
                                .frame(minHeight: CommunityMetrics.u(60))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("community.comment.cancel")
                        sendButton
                    }
                }
            }
            .padding(.horizontal, CommunityMetrics.u(36))
            .padding(.vertical, CommunityMetrics.u(18))
            .frame(minHeight: CommunityMetrics.u(103))
            .background(barBackground)
        }
        .onChange(of: composer.draft) { _, newValue in
            // 入力を始めたら、前の結果(失敗・確認中)を消す。送信成功で draft が空になったときは消さない。
            if !newValue.isEmpty {
                composer.dismissResult()
            }
        }
    }

    private var counterColor: Color {
        switch counter.level {
        case .normal: return CommunityPalette.textSecondary
        case .emphasized: return CommunityPalette.eventText
        case .over: return CommunityPalette.hex(0xF25577)
        }
    }

    private var barBackground: some View {
        RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
            .fill(Color(red: 0, green: 30 / 255, blue: 70 / 255).opacity(0.9))
            .overlay(
                RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
                    .stroke(CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2))
            )
    }

    private var sendButton: some View {
        Button {
            Task {
                if let item = await composer.submit() {
                    isFocused = false
                    onSubmitted(item)
                }
            }
        } label: {
            sendLabel(isEnabled: composer.canSubmit)
        }
        .buttonStyle(.plain)
        .disabled(!composer.canSubmit)
        .accessibilityLabel(CommunityCommentText.send.text)
        .accessibilityIdentifier("community.comment.send")
    }

    private func sendLabel(isEnabled: Bool) -> some View {
        ZStack {
            if composer.isSubmitting {
                ProgressView().tint(.white).scaleEffect(0.5)
            } else {
                CommunityFont.text(CommunityCommentText.send.text, px: 24)
                    .foregroundStyle(isEnabled ? Color.white : CommunityPalette.textDisabled)
            }
        }
        .frame(width: CommunityMetrics.u(160), height: CommunityMetrics.u(66))
        .background(
            Capsule()
                .fill(isEnabled ? AnyShapeStyle(CommunityPalette.primaryGradient) : AnyShapeStyle(CommunityPalette.disabledButtonFill))
                .overlay(
                    Capsule().stroke(
                        isEnabled ? CommunityPalette.primaryBorder : CommunityPalette.disabledButtonBorder,
                        lineWidth: CommunityMetrics.u(2)
                    )
                )
        )
    }

    // MARK: 結果

    @ViewBuilder private var resultNotice: some View {
        switch composer.state {
        case .failed(let failure):
            CommunityFont.text(CommunityCommentText.message(for: failure).text, px: 21)
                .foregroundStyle(CommunityPalette.hex(0xF25577))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CommunityMetrics.u(20))
                .accessibilityIdentifier("community.comment.failure")
        case .held:
            CommunityFont.text(CommunityCommentText.submittedHeld.text, px: 21)
                .foregroundStyle(CommunityPalette.eventText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CommunityMetrics.u(20))
                .accessibilityIdentifier("community.comment.held")
        case .idle, .submitting, .submitted:
            EmptyView()
        }
    }
}
