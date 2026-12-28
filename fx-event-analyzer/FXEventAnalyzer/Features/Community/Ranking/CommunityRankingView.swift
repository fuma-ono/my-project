import SwiftUI

/// ランキング(人気 / 継続投稿 / 分析精度)。マイメニューから開く。
/// 既存の `CommunitySavedListView` と同じ枠(V5Viewport・V5Header・V5BottomBar)。幅 214 の列。
/// 分析精度は予想・答え合わせが OFF の間は「準備中」を出し、偽の数値は出さない(サーバーが PREPARING を返す)。
struct CommunityRankingView: View {
    @StateObject private var viewModel: CommunityRankingViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    private let apiClient: APIClient

    init(apiClient: APIClient, tabSelection: Binding<Int>, initialType: CommunityRankingType = .popularity) {
        self.apiClient = apiClient
        _viewModel = StateObject(wrappedValue: CommunityRankingViewModel(
            service: CommunityRankingService(apiClient: apiClient),
            initialType: initialType
        ))
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityRankingText.rankingTitle.text, back: true, onBack: { dismiss() })
            VStack(spacing: 6) {
                CommunityRankingTypePills(selected: viewModel.selected) { type in
                    Task { await viewModel.select(type) }
                }
                .padding(.top, 6)
                content
            }
            .frame(width: V5P.W, height: 398, alignment: .top)
            .position(x: V5P.W / 2, y: 54 + 398 / 2)
            V5BottomBar(selected: $tabSelection)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await viewModel.loadIfNeeded() }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            LoadingView(caption: CommunityModerationText.loading.text)
                .accessibilityIdentifier("community.ranking.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.ranking.error")
        case .loaded(let response):
            loaded(response)
        }
    }

    @ViewBuilder private func loaded(_ response: CommunityRankingResponse) -> some View {
        switch response.status {
        case .preparing:
            CommunityRankingStatusCard(
                systemImage: "hourglass",
                title: CommunityRankingText.preparingTitle.text,
                message: CommunityRankingText.preparingMessage(reason: response.reason).text,
                accessibilityId: "community.ranking.preparing"
            )
        case .empty:
            CommunityRankingStatusCard(
                systemImage: "person.3",
                title: CommunityRankingText.emptyTitle.text,
                message: CommunityRankingText.emptyMessage(type: viewModel.selected).text,
                accessibilityId: "community.ranking.empty"
            )
        case .ready, .unknown:
            ScrollView(showsIndicators: false) {
                VStack(spacing: 5) {
                    if response.followerData == "PREPARING" && viewModel.selected == .popularity {
                        NotoText.text(CommunityRankingText.followerPreparing.text, size: 7.5)
                            .foregroundStyle(V5P.muted)
                            .frame(width: 214, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("community.ranking.followerPreparing")
                    }
                    ForEach(response.items) { item in
                        NavigationLink {
                            CommunityAuthorProfileView(
                                apiClient: apiClient,
                                authorId: item.author.id,
                                tabSelection: $tabSelection
                            )
                        } label: {
                            row(item)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("community.ranking.row.\(item.author.id)")
                    }
                }
                .padding(.bottom, 6)
                .frame(width: V5P.W)
            }
            .accessibilityIdentifier("community.ranking.list")
        }
    }

    private func row(_ item: CommunityRankingItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            NotoText.text("\(item.rank)", size: 11)
                .foregroundStyle(rankColor(item.rank))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    NotoText.text(item.author.displayName, size: 9)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if item.isMe {
                        NotoText.text(CommunityRankingText.me.text, size: 7)
                            .foregroundStyle(V5P.cyan)
                    }
                }
                NotoText.text(
                    CommunityRankingText.metricLine(type: viewModel.selected, metrics: item.metrics),
                    size: 7.5
                )
                .foregroundStyle(SettingsCardStyle.subtitleColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(V5P.muted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 214, alignment: .leading)
        .background(AccountCardBackground())
        .contentShape(Rectangle())
    }

    private func rankColor(_ rank: Int) -> Color {
        switch rank {
        case 1: return V5P.yellow
        case 2, 3: return V5P.cyan
        default: return V5P.muted
        }
    }
}
