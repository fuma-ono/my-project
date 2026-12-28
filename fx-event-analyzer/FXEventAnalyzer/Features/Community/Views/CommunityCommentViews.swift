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
    /// コメントのいいね・返信(サーバーが項目を送らないときは nil のまま = ボタンを出さない)。
    var onToggleLike: (() -> Void)?
    /// いいねのボタンを出すか(サーバーがいいねの項目を送り、フラグが ON のときだけ)。
    var showsLike = false
    /// 返信のボタン(最上位の公開中のコメントだけ。返信には返信できないので、返信の行では nil)。
    var onReply: (() -> Void)?

    var body: some View {
        if let frame = display.frame {
            CommunityFrameNoticeView(
                text: frame.text.text,
                showsIcon: false,
                accessibilityId: "community.comment.frame.\(display.id)"
            )
        } else {
            HStack(alignment: .top, spacing: CommunityMetrics.u(22)) {
                CommunityAvatar(
                    initial: display.avatarInitial, name: display.authorName,
                    diameterPx: display.isReply ? 76 : 92, rounded: true
                )
                VStack(alignment: .leading, spacing: CommunityMetrics.u(12)) {
                    HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(14)) {
                        CommunityFont.text(display.authorName, px: 28)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        CommunityFont.text(display.timeText, px: 21)
                            .foregroundStyle(CommunityPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 0)
                        menu
                    }
                    .accessibilityElement(children: .contain)
                    if display.isOwnHeld {
                        CommunityFont.text(CommunityCommentText.heldNotice.text, px: 19)
                            .foregroundStyle(CommunityPalette.eventText)
                            .accessibilityIdentifier("community.comment.held.\(display.id)")
                    }
                    if let text = display.body {
                        CommunityFont.text(text, px: 30)
                            .foregroundStyle(Color.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if showsLike || onReply != nil {
                        actionLine
                            .padding(.top, CommunityMetrics.u(4))
                    }
                }
            }
            .padding(.horizontal, CommunityMetrics.u(26))
            .padding(.vertical, CommunityMetrics.u(22))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CommunityCardBackground(border: CommunityPalette.hex(0x1673CC), glow: 4))
            .padding(.leading, display.isReply ? CommunityMetrics.u(40) : 0)
            .opacity(isDeleting ? 0.5 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("community.comment.row.\(display.id)")
        }
    }

    /// 👍 の件数(押すと切り替え)と「返信」(サーバーがいいねの項目を送るときだけ)。
    private var actionLine: some View {
        HStack(spacing: CommunityMetrics.u(44)) {
            if showsLike {
            Button {
                onToggleLike?()
            } label: {
                HStack(spacing: CommunityMetrics.u(10)) {
                    Image(systemName: display.likedByMe ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.system(size: CommunityMetrics.u(30), weight: .regular))
                        .foregroundStyle(display.likedByMe ? CommunityPalette.liked : CommunityPalette.textCount)
                    CommunityFont.text("\(display.likeCount ?? 0)", px: 25)
                        .foregroundStyle(display.likedByMe ? CommunityPalette.liked : CommunityPalette.textCount)
                }
                .frame(minHeight: CommunityMetrics.u(50))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onToggleLike == nil)
            .accessibilityLabel(CommunityViewText.a11yLikeButton(liked: display.likedByMe))
            .accessibilityAddTraits(display.likedByMe ? .isSelected : [])
            .accessibilityIdentifier("community.comment.like.\(display.id)")
            }
            if let onReply {
                Button(action: onReply) {
                    HStack(spacing: CommunityMetrics.u(10)) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: CommunityMetrics.u(26), weight: .regular))
                            .foregroundStyle(CommunityPalette.textCount)
                            .accessibilityHidden(true)
                        CommunityFont.text(CommunityViewText.commentReply.text, px: 22)
                            .foregroundStyle(CommunityPalette.textCount)
                    }
                    .frame(minHeight: CommunityMetrics.u(50))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.comment.reply.\(display.id)")
            }
            Spacer(minLength: 0)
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
    /// 「返信」を押したとき(nil なら返信は出さない)。
    var onReply: ((CommunityCommentItem) -> Void)?
    /// コメントのいいね・人気順を出すか(`features.comment_likes_enabled`。既定 OFF = 古いサーバーでは何も出さない)。
    var likesEnabled = false
    /// 投稿のコメント数(見出しの「コメント (48)」。分からなければ数は出さない)。
    var totalCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(22)) {
            HStack(alignment: .center) {
                Image(systemName: "bubble.left")
                    .font(.system(size: CommunityMetrics.u(30), weight: .regular))
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .padding(.trailing, CommunityMetrics.u(10))
                    .accessibilityHidden(true)
                CommunityFont.text(
                    totalCount.map { CommunityViewText.commentsHeadingWithCount($0) } ?? CommunityViewText.commentsHeading.text,
                    px: 30
                )
                    .foregroundStyle(Color.white)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("community.comments.heading")
                Spacer(minLength: 0)
                // 「最新」「人気」の切り替え。人気はいいねが ON のときだけなので、選べるものが 1 つしか無ければ出さない。
                if list.supportsExtras && likesEnabled && !list.popularDisabled {
                    sortMenu
                }
            }
            .padding(.horizontal, CommunityMetrics.u(15))
            if let likeFailure = list.likeFailure {
                CommunityFont.text(CommunityCommentText.message(for: likeFailure).text, px: 20)
                    .foregroundStyle(CommunityPalette.hex(0xF25577))
                    .padding(.horizontal, CommunityMetrics.u(15))
                    .accessibilityIdentifier("community.comments.likeFailure")
            }
            content
        }
        .accessibilityIdentifier("community.comments")
    }

    /// 「最新のコメント ▼」(最新 / 人気)。サーバーが並びに対応しているときだけ。
    private var sortMenu: some View {
        Menu {
            ForEach(CommunityCommentSort.allCases.filter { $0 != .popular || (likesEnabled && !list.popularDisabled) }, id: \.self) { sort in
                Button {
                    Task { await list.select(sort: sort) }
                } label: {
                    if sort == list.sort {
                        Label(CommunityViewText.sortChoice(sort), systemImage: "checkmark")
                    } else {
                        Text(CommunityViewText.sortChoice(sort))
                    }
                }
            }
        } label: {
            HStack(spacing: CommunityMetrics.u(8)) {
                CommunityFont.text(CommunityViewText.sortTitle(list.sort), px: 23)
                    .foregroundStyle(CommunityPalette.textSecondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: CommunityMetrics.u(20), weight: .semibold))
                    .foregroundStyle(CommunityPalette.textSecondary)
            }
            .frame(minHeight: CommunityMetrics.u(52))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("community.comments.sort")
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
                    repliesBlock(parent: item)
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
        let showsLike = likesEnabled && !list.likesDisabledByServer && display.supportsLike
        // 返信できるのは公開中の最上位のコメントだけ(返信への返信は 422 PARENT_IS_REPLY)。
        let canReply = onReply != nil && !display.isReply && item.state == .published
        return CommunityCommentRowView(
            display: display,
            isDeleting: list.deletingIds.contains(item.id),
            onDelete: display.isOwn && display.frame == nil ? { onDelete(item) } : nil,
            onReport: display.blockableAuthorId != nil ? { onReport(item) } : nil,
            onBlock: display.blockableAuthorId != nil ? { onBlock(item) } : nil,
            onToggleLike: showsLike ? { Task { await list.toggleLike(commentId: item.id) } } : nil,
            showsLike: showsLike,
            onReply: canReply ? { onReply?(item) } : nil
        )
    }

    /// 親のコメントの下の返信(「返信 N件を表示」→ 返信の行 → さらに表示 / 閉じる)。親の `reply_count` が 0 で、まだ何も開いていなければ何も出さない。
    @ViewBuilder
    private func repliesBlock(parent: CommunityCommentItem) -> some View {
        let thread = list.threads[parent.id] ?? CommunityReplyThread()
        let count = max(0, parent.replyCount ?? 0)
        if thread.isExpanded {
            VStack(alignment: .leading, spacing: CommunityMetrics.u(20)) {
                ForEach(thread.items) { reply in
                    row(reply)
                }
                if thread.isLoading {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(CommunityViewText.a11yLoading.text)
                        .accessibilityIdentifier("community.comment.replies.loading.\(parent.id)")
                } else if thread.loadFailed {
                    VStack(spacing: CommunityMetrics.u(10)) {
                        CommunityFont.text(CommunityCommentText.repliesLoadFailed.text, px: 20)
                            .foregroundStyle(CommunityPalette.hex(0xF25577))
                        replyLinkButton(
                            title: CommunityCommentText.retry.text,
                            id: "community.comment.replies.retry.\(parent.id)"
                        ) {
                            Task {
                                if thread.hasLoaded {
                                    await list.loadMoreReplies(parentId: parent.id)
                                } else {
                                    await list.loadReplies(parentId: parent.id)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                } else if thread.hasMore {
                    replyLinkButton(
                        title: CommunityCommentText.loadMoreReplies.text,
                        id: "community.comment.replies.more.\(parent.id)"
                    ) {
                        Task { await list.loadMoreReplies(parentId: parent.id) }
                    }
                }
                replyLinkButton(
                    title: CommunityCommentText.hideReplies.text,
                    id: "community.comment.replies.hide.\(parent.id)"
                ) {
                    Task { await list.toggleReplies(parentId: parent.id) }
                }
            }
            .accessibilityIdentifier("community.comment.replies.\(parent.id)")
        } else if count > 0 {
            replyLinkButton(
                title: CommunityCommentText.showReplies(count: count),
                id: "community.comment.replies.show.\(parent.id)"
            ) {
                Task { await list.toggleReplies(parentId: parent.id) }
            }
        }
    }

    private func replyLinkButton(title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CommunityFont.text(title, px: 22)
                .foregroundStyle(CommunityPalette.linkLight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: CommunityMetrics.u(56))
                .padding(.leading, CommunityMetrics.u(80))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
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
            Image(systemName: "pencil.line")
                .font(.system(size: CommunityMetrics.u(32), weight: .regular))
                .foregroundStyle(CommunityComposePalette.iconBlue)
                .accessibilityHidden(true)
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
            replyChip
            VStack(alignment: .leading, spacing: CommunityMetrics.u(12)) {
                HStack(alignment: .center, spacing: CommunityMetrics.u(16)) {
                    Image(systemName: "pencil.line")
                        .font(.system(size: CommunityMetrics.u(32), weight: .regular))
                        .foregroundStyle(CommunityComposePalette.iconBlue)
                        .accessibilityHidden(true)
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

    /// 紙飛行機つきの青い「送信」(見本の詳細。入力が空のあいだは押せないが、見た目は青のまま少し淡くする)。
    private func sendLabel(isEnabled: Bool) -> some View {
        ZStack {
            if composer.isSubmitting {
                ProgressView().tint(.white).scaleEffect(0.5)
            } else {
                HStack(spacing: CommunityMetrics.u(10)) {
                    Image(systemName: "paperplane")
                        .font(.system(size: CommunityMetrics.u(30), weight: .semibold))
                    CommunityFont.text(CommunityCommentText.send.text, px: 28)
                }
                .foregroundStyle(Color.white)
            }
        }
        .frame(width: CommunityMetrics.u(176), height: CommunityMetrics.u(80))
        .background(
            Capsule()
                .fill(LinearGradient(
                    colors: [CommunityPalette.hex(0x0E5FD6), CommunityPalette.hex(0x0A3FA8)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().stroke(CommunityPalette.hex(0x39A0FF), lineWidth: CommunityMetrics.u(2.5)))
                .shadow(color: CommunityPalette.hex(0x1E8CFF).opacity(0.6), radius: 2.5)
        )
        .opacity(isEnabled ? 1 : 0.85)
    }

    // MARK: 返信の相手

    /// 「返信」を押したとき、入力欄の上に「○○ に返信」と ×(取り消し)を出す。
    @ViewBuilder private var replyChip: some View {
        if let target = composer.replyTarget {
            HStack(spacing: CommunityMetrics.u(12)) {
                CommunityFont.text(target.authorName + CommunityViewText.replyingTo.text, px: 21)
                    .foregroundStyle(CommunityPalette.linkLight)
                    .lineLimit(1)
                Button {
                    composer.replyTarget = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: CommunityMetrics.u(28)))
                        .foregroundStyle(CommunityPalette.textSecondary)
                        .frame(minWidth: CommunityMetrics.u(50), minHeight: CommunityMetrics.u(50))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CommunityViewText.cancel.text)
                .accessibilityIdentifier("community.comment.replyCancel")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, CommunityMetrics.u(20))
            .accessibilityIdentifier("community.comment.replyTarget")
        }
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
