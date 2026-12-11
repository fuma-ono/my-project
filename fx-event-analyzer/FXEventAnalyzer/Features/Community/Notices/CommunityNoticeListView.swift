import SwiftUI

/// 運営からのお知らせの一覧(ベルから開く)。【仮】
/// 状態: 読み込み中 / 0 件 / エラー(再試行)/ 一覧(未読の印・タップで既読)/ 続きの読み込み(失敗時は再試行)。
/// ViewModel は親(`CommunityFeedRootView`)のものを共有する(既読にするとヘッダーの未読の点も消える)。
struct CommunityNoticeListView: View {
    @ObservedObject var viewModel: CommunityNoticeViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    init(viewModel: CommunityNoticeViewModel, tabSelection: Binding<Int>) {
        _viewModel = ObservedObject(wrappedValue: viewModel)
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityNoticeText.title.text, back: true, onBack: { dismiss() })
            content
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
                .accessibilityIdentifier("community.notices.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityNoticeText.message(for: failure).text,
                retryTitle: CommunityNoticeText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.notices.error")
        case .empty:
            FXEmptyState(
                icon: "bell.slash",
                title: CommunityNoticeText.emptyTitle.text,
                message: ""
            )
            .accessibilityIdentifier("community.notices.empty")
        case .loaded(let items):
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(items) { item in
                        row(item)
                    }
                    if let failure = viewModel.markReadFailure {
                        NotoText.text(CommunityNoticeText.message(for: failure).text, size: 7.5)
                            .foregroundStyle(V5P.red)
                            .frame(width: 214, alignment: .leading)
                            .accessibilityIdentifier("community.notices.markReadError")
                    }
                    if viewModel.hasMore {
                        loadMoreArea
                    }
                }
                .padding(.vertical, 6)
                .frame(width: V5P.W)
            }
            .refreshable { await viewModel.load() }
            .accessibilityIdentifier("community.notices.list")
        }
    }

    private func row(_ item: CommunityNoticeItem) -> some View {
        Button {
            Task { await viewModel.markRead(id: item.id) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if item.isUnread {
                        NotoText.text(CommunityNoticeText.unreadBadge.text, size: 7)
                            .foregroundStyle(V5P.red)
                            .accessibilityIdentifier("community.notices.unread.\(item.id)")
                    }
                    Spacer(minLength: 0)
                    NotoText.text(Self.timeText(item.createdAt), size: 7)
                        .foregroundStyle(V5P.muted)
                }
                NotoText.text(CommunityNoticeText.message(for: item.noticeKey).text, size: 9)
                    .foregroundStyle(item.isUnread ? Color.white : V5P.muted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 214, alignment: .leading)
            .background(AccountCardBackground())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.markingReadIds.contains(item.id))
        .accessibilityIdentifier("community.notices.row.\(item.id)")
    }

    private var loadMoreArea: some View {
        VStack(spacing: 4) {
            if viewModel.loadMoreFailed {
                NotoText.text(CommunityNoticeText.loadMoreFailed.text, size: 7.5)
                    .foregroundStyle(V5P.red)
                    .accessibilityIdentifier("community.notices.loadMoreFailed")
            }
            Button {
                Task { await viewModel.loadMore() }
            } label: {
                NotoText.text(
                    viewModel.loadMoreFailed ? CommunityNoticeText.retry.text : CommunityNoticeText.loadMore.text,
                    size: 8.5
                )
                .foregroundStyle(V5P.cyan)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoadingMore)
            .accessibilityIdentifier("community.notices.loadMore")
        }
        .frame(width: 214)
    }

    @MainActor
    private static func timeText(_ date: Date) -> String {
        let preferences = AppPreferences.shared
        return CommunityDisplayDate.relative(
            date,
            now: Date(),
            timeZone: preferences.timeZone,
            dateFormat: preferences.display.dateFormat,
            timeFormat: preferences.display.timeFormat
        )
    }
}
