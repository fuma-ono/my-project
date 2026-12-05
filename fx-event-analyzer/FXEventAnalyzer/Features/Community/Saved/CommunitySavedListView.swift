import SwiftUI

/// 保存した投稿(stages_v7 s1_08)。構造だけのスケルトン(見た目・最終の文言は UI の最終仕様の後。文言は全て【仮】)。
/// 既存の `SupportHistoryView` と同じ枠(V5Viewport・V5Header・V5BottomBar)と部品だけで組み、独自の色・余白は置かない。
/// 行は最小の骨組み(作者・タイトル・本文の抜粋・保存を外す)。フィードのカード(I1〜I3)は承認前のため作らない。
/// 予想のラベル・免責(K4・C-3)の表示は未決のため、行には出さない。
struct CommunitySavedListView: View {
    @StateObject private var viewModel: CommunitySavedViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, tabSelection: Binding<Int>) {
        _viewModel = StateObject(wrappedValue: CommunitySavedViewModel(
            service: CommunitySavedService(apiClient: apiClient)
        ))
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunitySavedText.title.text, back: true, onBack: { dismiss() })
            Group {
                content
            }
            .frame(width: V5P.W, height: 398)
            .position(x: V5P.W / 2, y: 54 + 398 / 2)
            V5BottomBar(selected: $tabSelection)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await viewModel.load() }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            LoadingView(caption: CommunityModerationText.loading.text)
                .accessibilityIdentifier("community.saves.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.saves.error")
        case .empty:
            VStack(spacing: 8) {
                FXEmptyState(
                    icon: "bookmark",
                    title: CommunitySavedText.emptyTitle.text,
                    message: CommunitySavedText.emptyMessage.text
                )
                .accessibilityIdentifier("community.saves.empty")
                // 空のページが続いて読み飛ばしの上限に達したときは、続きを読む道を残す。
                if viewModel.hasMore {
                    AccountSecondaryButton(title: CommunitySavedText.loadMore.text) {
                        Task { await viewModel.loadMore() }
                    }
                    .disabled(viewModel.isLoadingMore)
                    .accessibilityIdentifier("community.saves.loadMore")
                }
            }
        case .loaded(let items):
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(items) { item in
                        row(item)
                    }
                    if let failure = viewModel.unsaveFailure {
                        NotoText.text(CommunityModerationText.message(for: failure).text, size: 7.5)
                            .foregroundStyle(V5P.red)
                            .frame(width: 214, alignment: .leading)
                            .accessibilityIdentifier("community.saves.unsaveError")
                    }
                    if viewModel.hasMore {
                        if viewModel.loadMoreFailed {
                            NotoText.text(CommunitySavedText.loadMoreFailed.text, size: 7.5)
                                .foregroundStyle(V5P.red)
                                .frame(width: 214, alignment: .leading)
                        }
                        AccountSecondaryButton(title: CommunitySavedText.loadMore.text) {
                            Task { await viewModel.loadMore() }
                        }
                        .disabled(viewModel.isLoadingMore)
                        .accessibilityIdentifier("community.saves.loadMore")
                    }
                }
                .padding(.vertical, 6)
                .frame(width: V5P.W)
            }
            .accessibilityIdentifier("community.saves.list")
        }
    }

    private func notice(for state: CommunitySavedItemState) -> CommunityDraftText? {
        switch state {
        case .published:
            return nil
        case .held:
            return CommunitySavedText.heldNotice
        case .moderated, .underReview, .deletedByAuthor, .unknown:
            return CommunitySavedText.frameNotice
        }
    }

    private func row(_ item: CommunitySavedItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let draft = notice(for: item.state) {
                NotoText.text(draft.text, size: 8.5)
                    .foregroundStyle(V5P.muted)
            }
            if item.state.showsBody {
                if let author = item.author {
                    NotoText.text(author.displayName, size: 8)
                        .foregroundStyle(V5P.muted)
                }
                NotoText.text(item.title ?? "", size: 9.5)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                NotoText.text(item.body ?? "", size: 8)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .lineLimit(3)
            }
            HStack {
                Spacer(minLength: 4)
                Button {
                    Task { await viewModel.unsave(postId: item.id) }
                } label: {
                    NotoText.text(CommunitySavedText.unsave.text, size: 8.5)
                        .foregroundStyle(V5P.cyan)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.unsavingIds.contains(item.id))
                .accessibilityIdentifier("community.saves.unsave.\(item.id)")
            }
        }
        .padding(10)
        .frame(width: 214, alignment: .leading)
        .background(AccountCardBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.saves.row.\(item.id)")
    }
}
