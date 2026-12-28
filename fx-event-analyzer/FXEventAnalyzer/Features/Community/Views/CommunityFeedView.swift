import SwiftUI

/// 絞り込みシートの種類(`.sheet(item:)` 用)。
enum CommunityFilterSheetKind: String, Identifiable {
    case pair
    case event

    var id: String { rawValue }
}

/// 絞り込みシートの入れ物。シートが開いている間だけ `CommunityFilterSheetViewModel` を 1 つ保つ
/// (`.sheet` の中身は親の更新のたびに作り直されるため、ViewModel をここの `@StateObject` に持たせる)。
struct CommunityFilterSheetHost: View {
    @StateObject private var viewModel: CommunityFilterSheetViewModel
    let kind: CommunityFilterSheetKind
    let dateFormat: String
    let onApply: (CommunityFeedFilter, String?, String?) -> Void

    init(
        kind: CommunityFilterSheetKind,
        apiClient: APIClient,
        filter: CommunityFeedFilter,
        timezone: String?,
        dateFormat: String,
        onApply: @escaping (CommunityFeedFilter, String?, String?) -> Void
    ) {
        self.kind = kind
        self.dateFormat = dateFormat
        self.onApply = onApply
        _viewModel = StateObject(wrappedValue: CommunityFilterSheetViewModel(
            service: CommunityPostService(apiClient: apiClient),
            filter: filter,
            timezone: timezone
        ))
    }

    var body: some View {
        CommunityFilterSheetView(
            kind: kind == .pair ? .pair : .event,
            viewModel: viewModel,
            dateFormat: dateFormat,
            onApply: onApply
        )
    }
}

/// フィード(stages_v7 s1_01〜s1_04・s1_16〜s1_18)。フィルタ行・条件チップ・公式アンケート・投稿カード・下部の投稿の入口。
/// 状態の見た目は `CommunityFeedViewModel.state` の切り替えだけで決まる(loading はスケルトン、empty は条件のクリア、
/// error は再試行)。追加読み込みは末尾の「さらに表示」ボタン(HQ 既定)。引っ張って更新で先頭から読み直す。
/// 「予想・投票」ピルと予想タグは機能フラグ(`CommunityFeatureFlags`。予想は既定 OFF、投票は既定 ON)で出し分ける。
/// 「N件の投稿」、アバター画像は出さない(API に総数・画像が無い)。
/// 詳細への遷移(push)と投稿作成の呼び出しは親に渡す(`onOpenPost`・`onCompose`)。
struct CommunityFeedView: View {
    @StateObject private var feed: CommunityFeedViewModel
    @StateObject private var polls: CommunityPollViewModel
    @StateObject private var reactions: CommunityReactionRegistry
    @StateObject private var follows: CommunityFollowRegistry
    @ObservedObject private var access: CommunityAccessViewModel
    @Environment(\.communityFeatureFlags) private var flags

    private let apiClient: APIClient
    private let onOpenPost: (CommunityPost) -> Void
    private let onCompose: (() -> Void)?
    private let embedded: Bool
    /// 「ランキング」「分析履歴」の入口(親が画面を開く。nil のときはリンクを出さない)。
    private let onOpenRanking: (() -> Void)?
    private let onOpenHistory: (() -> Void)?

    @State private var didLoad = false
    /// 予想 OFF のとき、「投票」ピルで投票だけを見せる表示。
    @State private var pollsOnly = false
    @State private var filterSheet: CommunityFilterSheetKind?
    @State private var pairLabel: String?
    @State private var eventLabel: String?
    @State private var reportTarget: CommunityReportTarget?
    @State private var blockTarget: CommunityBlockTarget?
    @State private var editTarget: CommunityPost?
    @State private var pendingDelete: CommunityPost?
    @State private var toastMessage: String?

    init(
        apiClient: APIClient,
        access: CommunityAccessViewModel,
        onOpenPost: @escaping (CommunityPost) -> Void,
        onCompose: (() -> Void)? = nil,
        embedded: Bool = false,
        onOpenRanking: (() -> Void)? = nil,
        onOpenHistory: (() -> Void)? = nil
    ) {
        self.embedded = embedded
        self.onOpenRanking = onOpenRanking
        self.onOpenHistory = onOpenHistory
        self.apiClient = apiClient
        self.onOpenPost = onOpenPost
        self.onCompose = onCompose
        _feed = StateObject(wrappedValue: CommunityFeedViewModel(service: CommunityPostService(apiClient: apiClient)))
        _polls = StateObject(wrappedValue: CommunityPollViewModel(service: CommunityPollService(apiClient: apiClient)))
        _reactions = StateObject(wrappedValue: CommunityReactionRegistry(service: CommunityReactionService(apiClient: apiClient)))
        _follows = StateObject(wrappedValue: CommunityFollowRegistry(service: CommunityFollowService(apiClient: apiClient)))
        _access = ObservedObject(wrappedValue: access)
    }

    var body: some View {
        VStack(spacing: 0) {
            filterRow
            ZStack(alignment: .bottom) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: CommunityMetrics.u(28) + 1.1) {
                        feedKindRow
                        hubLinksRow
                        conditionChips
                        if flags.showsPollSection(filter: feed.filter) {
                            CommunityPollSectionView(viewModel: polls)
                        }
                        if flags.showsFeedList(pollsOnly: pollsOnly) {
                            feedContent
                        }
                    }
                    .padding(.horizontal, CommunityMetrics.feedHorizontalInset(embedded: embedded))
                    .padding(.top, CommunityMetrics.u(12))
                    .padding(.bottom, CommunityMetrics.u(CommunityComposeEntry.reservedBottomPx)
                        + (embedded ? CommunityMetrics.embeddedComposeLift : 0))
                }
                .refreshable { await reloadAll() }
                bottomEntry
                    .padding(.horizontal, CommunityMetrics.composeBarHorizontalInset(embedded: embedded))
                    .padding(.bottom, CommunityMetrics.u(10) + (embedded ? CommunityMetrics.embeddedComposeLift : 0))
            }
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            async let loadedFeed: Void = feed.load()
            async let loadedPolls: Void = polls.load()
            async let loadedAccess: Void = access.load()
            await loadedFeed
            await loadedPolls
            await loadedAccess
        }
        .sheet(item: $filterSheet) { kind in
            CommunityFilterSheetHost(
                kind: kind,
                apiClient: apiClient,
                filter: feed.filter,
                timezone: AppPreferences.shared.display.timezone,
                dateFormat: AppPreferences.shared.display.dateFormat,
                onApply: { filter, pair, event in
                    Task { await apply(filter: filter, pairLabel: pair, eventLabel: event) }
                }
            )
        }
        .sheet(item: $reportTarget) { target in
            CommunityReportSheetView(apiClient: apiClient, targetType: target.type, targetId: target.id)
        }
        .sheet(item: $blockTarget, onDismiss: { Task { await reloadAll() } }) { target in
            CommunityBlockConfirmView(apiClient: apiClient, userId: target.userId, displayName: target.displayName)
        }
        .sheet(item: $editTarget) { target in
            CommunityPostEditView(apiClient: apiClient, post: target, onSaved: { updated in
                feed.replacePost(updated)
            })
        }
        .communityPostDeleteDialog(
            pendingPost: $pendingDelete,
            apiClient: apiClient,
            onDeleted: { post in
                reactions.reset()
                feed.removePost(id: post.id)
                toastMessage = CommunityFeedText.deleted.text
            },
            onFailed: { message in toastMessage = message }
        )
        .communityToast($toastMessage, bottomInset: CommunityMetrics.u(240))
    }

    // MARK: 読み込み・絞り込み

    private func reloadAll() async {
        reactions.reset()
        follows.reset()
        async let reloadedFeed: Void = feed.reload()
        async let reloadedPolls: Void = polls.load()
        await reloadedFeed
        await reloadedPolls
    }

    private func apply(filter: CommunityFeedFilter, pairLabel pair: String?, eventLabel event: String?) async {
        // チップの名前は、条件が変わらなければ前のものを残し、変わったら新しい名前(取れなければ汎用の名前)にする。
        if filter.fxPairId != feed.filter.fxPairId { pairLabel = pair }
        if filter.eventId != feed.filter.eventId { eventLabel = event }
        if filter.fxPairId == nil { pairLabel = nil }
        if filter.eventId == nil { eventLabel = nil }
        reactions.reset()
        follows.reset()
        await feed.applyFilter(filter)
    }

    private func applyDirect(_ filter: CommunityFeedFilter) {
        if filter.fxPairId == nil { pairLabel = nil }
        if filter.eventId == nil { eventLabel = nil }
        reactions.reset()
        follows.reset()
        Task { await feed.applyFilter(filter) }
    }

    // MARK: フィルタ行・条件チップ

    private var filterRow: some View {
        let row = CommunityFilterRowDisplay(filter: feed.filter)
        return HStack(spacing: CommunityMetrics.u(13)) {
            CommunityFilterPill(
                title: CommunityViewText.pillNew.text,
                isSelected: flags.isNewPillSelected(filter: feed.filter, pollsOnly: pollsOnly),
                accessibilityId: "community.feed.pill.new",
                fillsWidth: true
            ) {
                pollsOnly = false
                applyDirect(CommunityFilterRowDisplay.clearedFilter(from: feed.filter))
            }
            CommunityFilterPill(
                title: CommunityViewText.pillPair.text,
                isSelected: row.isPairSelected,
                accessibilityId: "community.feed.pill.pair",
                fillsWidth: true
            ) {
                pollsOnly = false
                filterSheet = .pair
            }
            CommunityFilterPill(
                title: CommunityViewText.pillEvent.text,
                isSelected: row.isEventSelected,
                accessibilityId: "community.feed.pill.event",
                fillsWidth: true
            ) {
                pollsOnly = false
                filterSheet = .event
            }
            if let pollTitle = flags.pollPillTitle {
                CommunityFilterPill(
                    title: pollTitle,
                    isSelected: flags.isPollPillSelected(filter: feed.filter, pollsOnly: pollsOnly),
                    accessibilityId: "community.feed.pill.poll",
                    fillsWidth: true
                ) {
                    pollsOnly = flags.pollsOnlyAfterPollPill
                    applyDirect(flags.filterAfterPollPill(from: feed.filter))
                }
            }
        }
        .padding(.horizontal, CommunityMetrics.feedHorizontalInset(embedded: embedded))
        .padding(.top, CommunityMetrics.filterRowVerticalInsets(embedded: embedded).top)
        .padding(.bottom, CommunityMetrics.filterRowVerticalInsets(embedded: embedded).bottom)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.feed.filterRow")
    }

    /// 「新着」の中の切り替え(新着順 / おすすめ / フォロー中)。フィルタ行の 4 つのピルは変えず、新着を選んでいるときだけ一覧の上に出す。
    /// 右端に「ランキング ›」「分析履歴 ›」の小さな文字リンクを並べる(`hubLinks`。切り替えの行が出ていないときは、リンクだけの細い行を出す)。
    @ViewBuilder private var feedKindRow: some View {
        let choices = flags.feedKindChoices
        if !choices.isEmpty,
           flags.isNewPillSelected(filter: feed.filter, pollsOnly: pollsOnly),
           flags.showsFeedList(pollsOnly: pollsOnly) {
            HStack(spacing: CommunityMetrics.u(14)) {
                CommunityFeedKindRow(choices: choices, selected: feed.filter.feed) { kind in
                    var next = feed.filter
                    next.feed = kind
                    applyDirect(next)
                }
                hubLinks
            }
        }
    }

    /// 切り替えの行が出ていないとき(通貨ペア別・イベント別・予想・投票を選んでいる、またはおすすめ・フォローが OFF)の、リンクだけの行。
    @ViewBuilder private var hubLinksRow: some View {
        let kindRowVisible = !flags.feedKindChoices.isEmpty
            && flags.isNewPillSelected(filter: feed.filter, pollsOnly: pollsOnly)
            && flags.showsFeedList(pollsOnly: pollsOnly)
        if !kindRowVisible, onOpenRanking != nil || onOpenHistory != nil {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                hubLinks
            }
        }
    }

    @ViewBuilder private var hubLinks: some View {
        HStack(spacing: CommunityMetrics.u(26)) {
            if let onOpenRanking {
                hubLink(title: CommunityRankingText.rankingTitle.text, id: "community.feed.link.ranking", action: onOpenRanking)
            }
            if let onOpenHistory {
                hubLink(title: CommunityRankingText.historyTitle.text, id: "community.feed.link.history", action: onOpenHistory)
            }
        }
        .fixedSize()
    }

    private func hubLink(title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CommunityFont.text(title + " ›", px: 19)
                .foregroundStyle(CommunityPalette.linkLight)
                .lineLimit(1)
                .frame(minHeight: CommunityMetrics.u(46))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var conditionChips: some View {
        if feed.filter.fxPairId != nil || feed.filter.eventId != nil {
            HStack(spacing: CommunityMetrics.u(14)) {
                if feed.filter.fxPairId != nil {
                    CommunityConditionChip(
                        title: pairLabel ?? CommunityViewText.pillPair.text,
                        accessibilityId: "community.feed.chip.pair"
                    ) {
                        applyDirect(CommunityFilterRowDisplay.removingPair(from: feed.filter))
                    }
                }
                if feed.filter.eventId != nil {
                    CommunityConditionChip(
                        title: eventLabel ?? CommunityViewText.pillEvent.text,
                        accessibilityId: "community.feed.chip.event"
                    ) {
                        applyDirect(CommunityFilterRowDisplay.removingEvent(from: feed.filter))
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: 本体(状態の切り替え)

    @ViewBuilder private var feedContent: some View {
        switch feed.state {
        case .idle, .loading:
            CommunityFeedSkeleton()
        case .empty:
            emptyView
        case .error(let failure):
            CommunityStatusView(
                systemImage: "exclamationmark.triangle",
                title: Self.errorTitle(for: failure),
                message: CommunityFeedText.message(for: failure).text,
                actionTitle: CommunityFeedText.retry.text,
                emphasizesAction: true,
                accessibilityId: "community.feed.error",
                onAction: { Task { await reloadAll() } }
            )
        case .loaded(let posts):
            postsList(posts)
        }
    }

    /// 取得の失敗の題名。権限の失敗(403 系)は別の題名(s1_18 の注記)。
    static func errorTitle(for failure: CommunityPostsFailure) -> String {
        switch failure {
        case .accountRestricted, .forbidden, .notInvited:
            return CommunityViewText.accessDeniedTitle.text
        default:
            return CommunityFeedText.errorTitle.text
        }
    }

    @ViewBuilder private var emptyView: some View {
        if feed.filter.feed == .following {
            CommunityStatusView(
                title: CommunityFollowText.emptyFollowingTitle.text,
                message: CommunityFollowText.emptyFollowingMessage.text,
                accessibilityId: "community.feed.empty"
            )
        } else if feed.filter.isEmpty {
            CommunityStatusView(
                title: CommunityFeedText.emptyTitle.text,
                message: "",
                accessibilityId: "community.feed.empty"
            )
        } else {
            CommunityStatusView(
                title: CommunityFeedText.emptyTitle.text,
                message: CommunityFeedText.emptyFilteredMessage.text,
                actionTitle: CommunityViewText.clearCondition.text,
                accessibilityId: "community.feed.empty",
                onAction: { applyDirect(CommunityFeedFilter()) }
            )
        }
        if feed.hasMore {
            loadMoreArea
        }
    }

    private func postsList(_ posts: [CommunityPost]) -> some View {
        VStack(spacing: CommunityMetrics.u(32)) {
            LazyVStack(spacing: CommunityMetrics.u(32)) {
                ForEach(posts) { post in
                    postRow(post)
                }
            }
            if feed.hasMore {
                loadMoreArea
            }
        }
        .accessibilityIdentifier("community.feed.list")
    }

    private func postRow(_ post: CommunityPost) -> some View {
        let reaction = reactions.viewModel(for: post)
        let follow = flags.followEnabled ? follows.viewModel(for: post) : nil
        return VStack(spacing: CommunityMetrics.u(12)) {
            CommunityPostCardView(
                display: CommunityPostCardDisplay.make(post: post, flags: flags),
                reaction: reaction,
                follow: follow,
                onOpenDetail: post.state.showsBody ? { onOpenPost(post) } : nil,
                onReport: canModerate(post) ? { reportTarget = CommunityReportTarget(type: .post, id: post.id) } : nil,
                onBlock: canModerate(post) ? { blockTarget = blockTargetFor(post) } : nil,
                ownActions: CommunityOwnPostActions(post: post, now: Date()),
                onEdit: { editTarget = post },
                onDelete: { pendingDelete = post }
            )
            if let reaction {
                CommunityReactionFailureNotice(viewModel: reaction)
            }
            if let follow {
                CommunityFollowFailureNotice(viewModel: follow)
            }
        }
    }

    /// 通報・ブロックの入口を出す投稿(他人の公開中の投稿。自分の投稿は編集・削除)。
    private func canModerate(_ post: CommunityPost) -> Bool {
        !post.isOwn && post.state == .published && post.author != nil
    }

    private func blockTargetFor(_ post: CommunityPost) -> CommunityBlockTarget? {
        guard let author = post.author else { return nil }
        return CommunityBlockTarget(userId: author.id, displayName: author.displayName)
    }

    private var loadMoreArea: some View {
        VStack(spacing: CommunityMetrics.u(12)) {
            if feed.loadMoreFailed {
                CommunityFont.text(CommunityFeedText.loadMoreFailed.text, px: 21)
                    .foregroundStyle(CommunityPalette.hex(0xF25577))
                    .accessibilityIdentifier("community.feed.loadMoreFailed")
            }
            CommunityOutlineButton(
                title: CommunityFeedText.loadMore.text,
                px: 24,
                minWidth: 260,
                height: 64,
                isLoading: feed.isLoadingMore
            ) {
                Task { await feed.loadMore() }
            }
            .accessibilityIdentifier("community.feed.loadMore")
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 下部の投稿の入口・書き込みの案内

    @ViewBuilder private var bottomEntry: some View {
        if access.canPost {
            composeEntry(isEnabled: true)
        } else if let guidance = access.guidance {
            VStack(spacing: CommunityMetrics.u(10)) {
                guidanceBar(guidance)
                if guidance == .accountRestricted {
                    composeEntry(isEnabled: false)
                }
            }
        } else {
            // アクセス判定の読み込み中。入口は出すが、押せない(隠さない)。
            composeEntry(isEnabled: false)
        }
    }

    private func composeEntry(isEnabled: Bool) -> some View {
        CommunityComposeEntry(
            title: CommunityViewText.composeBarTitle.text,
            subtitle: CommunityViewText.composeBarSubtitle.text,
            isEnabled: isEnabled,
            showsFab: CommunityComposeEntry.showsFab(embedded: embedded)
        ) {
            onCompose?()
        }
    }

    @ViewBuilder
    private func guidanceBar(_ guidance: CommunityAccessGuidance) -> some View {
        if case .loadFailed = guidance {
            CommunityGuidanceBar(
                text: CommunityAccessText.message(for: guidance).text,
                retryTitle: CommunityAccessText.retry.text,
                onRetry: { Task { await access.load() } },
                accessibilityId: "community.feed.guidance"
            )
        } else {
            CommunityGuidanceBar(
                text: CommunityAccessText.message(for: guidance).text,
                accessibilityId: "community.feed.guidance"
            )
        }
    }
}
