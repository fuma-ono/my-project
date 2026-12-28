import SwiftUI

/// 投稿詳細とコメント(stages_v7 s1_05・s1_06・s1_36・s1_37・s1_38)。フィードから push で開く(HQ 既定)。
/// 構成: ヘッダー(戻る +「投稿」)/ 投稿の本体(カードと同じ。全文)/ コメント一覧 / 下に固定のコメント入力欄。
/// - フィードのカードから渡された投稿を最初に表示し、`CommunityPostDetailViewModel.load()` で再取得して更新する。
/// - 取得失敗・見つからない(404)・読み込み中は、フィードと同じ型の状態表示にした(見本に絵が無いため。HQ 既定)。
/// - 免責の注記(予想つき投稿用)は第 1 版が予想 OFF のため出さない(見本の文言は法務確認待ち)。
/// - 下部のタブバーは出さない(見本の詳細にも無い)。
struct CommunityPostDetailView: View {
    @StateObject private var detail: CommunityPostDetailViewModel
    @StateObject private var composer: CommunityCommentComposerViewModel
    @StateObject private var keyboard = CommunityKeyboardObserver()
    @StateObject private var follows: CommunityFollowRegistry
    @ObservedObject private var access: CommunityAccessViewModel
    @Environment(\.communityFeatureFlags) private var flags
    @Environment(\.dismiss) private var dismiss

    private let apiClient: APIClient
    /// 編集・削除で投稿が変わったとき(フィードの読み直しなど。親が渡す)。
    private let onChanged: (() -> Void)?
    @State private var editTarget: CommunityPost?
    @State private var pendingPostDelete: CommunityPost?
    @State private var reportTarget: CommunityReportTarget?
    @State private var blockTarget: CommunityBlockTarget?
    @State private var pendingDelete: CommunityCommentItem?
    @State private var toastMessage: String?

    init(apiClient: APIClient, post: CommunityPost, access: CommunityAccessViewModel, onChanged: (() -> Void)? = nil) {
        self.apiClient = apiClient
        self.onChanged = onChanged
        _detail = StateObject(wrappedValue: CommunityPostDetailViewModel(
            postService: CommunityPostService(apiClient: apiClient),
            commentService: CommunityCommentService(apiClient: apiClient),
            reactionService: CommunityReactionService(apiClient: apiClient),
            postId: post.id,
            initialPost: post
        ))
        _composer = StateObject(wrappedValue: CommunityCommentComposerViewModel(
            service: CommunityCommentService(apiClient: apiClient),
            postId: post.id
        ))
        _follows = StateObject(wrappedValue: CommunityFollowRegistry(service: CommunityFollowService(apiClient: apiClient)))
        _access = ObservedObject(wrappedValue: access)
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityViewText.detailTitle.text, back: true, onBack: { dismiss() })
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: CommunityMetrics.u(24)) {
                        postSection
                        commentsSection
                    }
                    .padding(.horizontal, CommunityMetrics.cardMargin)
                    .padding(.top, CommunityMetrics.u(20))
                    .padding(.bottom, CommunityMetrics.u(40))
                }
                .refreshable { await detail.load() }
                if detail.post?.state.showsBody == true {
                    CommunityCommentInputView(composer: composer, access: access, onSubmitted: { item in
                        detail.comments.appendCreated(item)
                    })
                    .padding(.horizontal, CommunityMetrics.u(20))
                    .padding(.bottom, CommunityMetrics.u(16) + keyboard.liftInCanvasUnits)
                }
            }
            .frame(width: V5P.W, height: V5P.H - 54)
            .position(x: V5P.W / 2, y: 54 + (V5P.H - 54) / 2)
            .communityToast($toastMessage, bottomInset: CommunityMetrics.u(240))
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await detail.load() }
        .sheet(item: $reportTarget) { target in
            CommunityReportSheetView(apiClient: apiClient, targetType: target.type, targetId: target.id)
        }
        .sheet(item: $blockTarget, onDismiss: { Task { await detail.load() } }) { target in
            CommunityBlockConfirmView(apiClient: apiClient, userId: target.userId, displayName: target.displayName)
        }
        .sheet(item: $editTarget) { target in
            CommunityPostEditView(apiClient: apiClient, post: target, onSaved: { updated in
                detail.replacePost(updated)
                onChanged?()
            })
        }
        .communityPostDeleteDialog(
            pendingPost: $pendingPostDelete,
            apiClient: apiClient,
            onDeleted: { _ in
                onChanged?()
                dismiss()
            },
            onFailed: { message in toastMessage = message }
        )
        .alert(
            CommunityCommentText.deleteConfirmTitle.text,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { item in
            Button(CommunityViewText.cancel.text, role: .cancel) {}
            Button(CommunityFeedText.deleteConfirm.text) {
                Task { await deleteComment(item) }
            }
        } message: { _ in
            Text("\(CommunityViewText.commentDeleteBodyIrreversible.text)\n\(CommunityViewText.commentDeleteBodyOthers.text)")
        }
    }

    // MARK: 投稿の本体

    @ViewBuilder private var postSection: some View {
        switch detail.state {
        case .loading:
            CommunityPostSkeletonCard()
        case .notFound:
            CommunityStatusView(
                systemImage: "nosign",
                title: CommunityViewText.postNotFoundTitle.text,
                message: CommunityFeedText.errorNotFound.text,
                accessibilityId: "community.detail.notFound"
            )
        case .error(let failure):
            CommunityStatusView(
                systemImage: "exclamationmark.triangle",
                title: errorTitle(for: failure),
                message: CommunityFeedText.message(for: failure).text,
                actionTitle: CommunityFeedText.retry.text,
                emphasizesAction: true,
                accessibilityId: "community.detail.error",
                onAction: { Task { await detail.load() } }
            )
        case .loaded(let post):
            let follow = flags.followEnabled ? follows.viewModel(for: post) : nil
            VStack(spacing: CommunityMetrics.u(16)) {
                if post.state.showsBody {
                    CommunityPostDetailCardView(
                        display: CommunityPostCardDisplay.make(post: post, flags: flags),
                        attachments: post.attachments ?? [],
                        focusPriceBand: post.focusPriceBand,
                        reaction: detail.reaction,
                        follow: follow,
                        onReport: reportAction(for: post),
                        onBlock: blockAction(for: post),
                        ownActions: CommunityOwnPostActions(post: post, now: Date()),
                        onEdit: { editTarget = post },
                        onDelete: { pendingPostDelete = post }
                    )
                } else {
                    CommunityPostCardView(
                        display: CommunityPostCardDisplay.make(post: post, flags: flags),
                        reaction: detail.reaction,
                        follow: follow,
                        isDetail: true,
                        onReport: reportAction(for: post),
                        onBlock: blockAction(for: post),
                        ownActions: CommunityOwnPostActions(post: post, now: Date()),
                        onEdit: { editTarget = post },
                        onDelete: { pendingPostDelete = post }
                    )
                }
                if post.prediction != nil && flags.showsPredictionTag {
                    comparisonEntry(for: post)
                }
                if let reaction = detail.reaction {
                    CommunityReactionFailureNotice(viewModel: reaction)
                }
                if let follow {
                    CommunityFollowFailureNotice(viewModel: follow)
                }
                if detail.refreshFailed {
                    CommunityInlineNotice(text: CommunityFeedText.errorNetwork.text, accessibilityId: "community.detail.refreshFailed")
                }
            }
        }
    }

    /// 予想つきの投稿だけ、アプリの分析との比較の画面を開く入口を出す(予想が OFF の間は出ない)。
    private func comparisonEntry(for post: CommunityPost) -> some View {
        NavigationLink {
            CommunityComparisonView(apiClient: apiClient, postId: post.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(V5P.cyan)
                NotoText.text(CommunityRankingText.comparisonEntry.text, size: 8.5)
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V5P.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(AccountCardBackground())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.detail.comparisonEntry")
    }

    private func errorTitle(for failure: CommunityPostsFailure) -> String {
        switch failure {
        case .accountRestricted, .forbidden, .notInvited:
            return CommunityViewText.accessDeniedTitle.text
        default:
            return CommunityFeedText.errorTitle.text
        }
    }

    private func reportAction(for post: CommunityPost) -> (() -> Void)? {
        guard !post.isOwn, post.state == .published, post.author != nil else { return nil }
        return { reportTarget = CommunityReportTarget(type: .post, id: post.id) }
    }

    private func blockAction(for post: CommunityPost) -> (() -> Void)? {
        guard !post.isOwn, post.state == .published, let author = post.author else { return nil }
        return { blockTarget = CommunityBlockTarget(userId: author.id, displayName: author.displayName) }
    }

    // MARK: コメント

    @ViewBuilder private var commentsSection: some View {
        if detail.post?.state.showsBody == true {
            CommunityCommentsSectionView(
                list: detail.comments,
                onReport: { item in reportTarget = CommunityReportTarget(type: .comment, id: item.id) },
                onBlock: { item in
                    if let author = item.author {
                        blockTarget = CommunityBlockTarget(userId: author.id, displayName: author.displayName)
                    }
                },
                onDelete: { item in pendingDelete = item },
                onReply: { item in
                    composer.replyTarget = CommunityCommentReplyTarget(
                        commentId: item.id, authorName: item.author?.displayName ?? ""
                    )
                },
                totalCount: detail.post?.commentCount
            )
        }
    }

    private func deleteComment(_ item: CommunityCommentItem) async {
        await detail.comments.delete(commentId: item.id)
        if let failure = detail.comments.deleteFailure {
            toastMessage = CommunityCommentText.message(for: failure).text
        } else {
            toastMessage = CommunityViewText.commentDeleted.text
        }
    }
}

/// 通報シートの対象(`.sheet(item:)` 用)。
struct CommunityReportTarget: Identifiable, Equatable {
    let type: CommunityReportTargetType
    let id: String
}

/// ブロック確認の対象(`.sheet(item:)` 用)。
struct CommunityBlockTarget: Identifiable, Equatable {
    let userId: String
    let displayName: String
    var id: String { userId }
}
