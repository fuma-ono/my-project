import SwiftUI

/// ブロックしたユーザー(stages_v7 s1_14。設定または「みんなの分析」のメニューから開く)。
/// 構造だけのスケルトン(見た目・最終の文言は UI の最終仕様の後。文言は全て【仮】)。
/// 既存の `SupportHistoryView` と同じ枠(V5Viewport・V5Header・V5BottomBar)と部品だけで組み、独自の色・余白は置かない。
struct CommunityBlockedListView: View {
    @StateObject private var viewModel: CommunityBlockedListViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, tabSelection: Binding<Int>) {
        _viewModel = StateObject(wrappedValue: CommunityBlockedListViewModel(
            service: CommunityModerationService(apiClient: apiClient)
        ))
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityModerationText.blockedListTitle.text, back: true, onBack: { dismiss() })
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
                .accessibilityIdentifier("community.blocks.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.blocks.error")
        case .empty:
            FXEmptyState(
                icon: "person.crop.circle.badge.xmark",
                title: CommunityModerationText.blockedListEmptyTitle.text,
                message: CommunityModerationText.blockedListEmptyMessage.text
            )
            .accessibilityIdentifier("community.blocks.empty")
        case .loaded(let users):
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(users) { user in
                        row(user)
                    }
                    if let failure = viewModel.unblockFailure {
                        NotoText.text(CommunityModerationText.message(for: failure).text, size: 7.5)
                            .foregroundStyle(V5P.red)
                            .frame(width: 214, alignment: .leading)
                            .accessibilityIdentifier("community.blocks.unblockError")
                    }
                    NotoText.text(CommunityModerationText.unblockHint.text, size: 7)
                        .foregroundStyle(SettingsCardStyle.subtitleColor)
                        .frame(width: 214, alignment: .leading)
                }
                .padding(.vertical, 6)
                .frame(width: V5P.W)
            }
            .accessibilityIdentifier("community.blocks.list")
        }
    }

    private func row(_ user: CommunityBlockedUser) -> some View {
        HStack(spacing: 6) {
            NotoText.text(user.displayName, size: 9.5)
                .foregroundStyle(.white)
                .lineLimit(1)
                .accessibilityIdentifier("community.blocks.row.\(user.userId)")
            Spacer(minLength: 4)
            Button {
                Task { await viewModel.unblock(userId: user.userId) }
            } label: {
                NotoText.text(CommunityModerationText.unblock.text, size: 8.5)
                    .foregroundStyle(V5P.cyan)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.unblockingUserIds.contains(user.userId))
            .accessibilityIdentifier("community.blocks.unblock.\(user.userId)")
        }
        .padding(.horizontal, 10)
        .frame(width: 214, height: 30)
        .background(AccountCardBackground())
    }
}
