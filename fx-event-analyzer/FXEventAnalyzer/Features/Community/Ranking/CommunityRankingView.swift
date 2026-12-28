import SwiftUI

/// ランキング(人気 / 継続投稿 / 分析精度)。マイメニューから開く。
/// 既存の `CommunitySavedListView` と同じ枠(V5Viewport・V5Header・V5BottomBar)。幅 214 の列。
/// 分析精度は予想・答え合わせが OFF の間は「準備中」を出し、偽の数値は出さない(サーバーが PREPARING を返す)。
struct CommunityRankingView: View {
    @StateObject private var viewModel: CommunityRankingViewModel
    @StateObject private var follows: CommunityFollowRegistry
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.communityFeatureFlags) private var environmentFlags

    private let apiClient: APIClient
    /// 固定の機能フラグ(マイメニュー・プレビュー用)。nil のときは環境の値を使う。フォローのボタンはフォロー機能が ON のときだけ出す。
    private let flagsOverride: CommunityFeatureFlags?

    init(
        apiClient: APIClient,
        tabSelection: Binding<Int>,
        initialType: CommunityRankingType = .popularity,
        flags: CommunityFeatureFlags? = nil
    ) {
        self.apiClient = apiClient
        self.flagsOverride = flags
        _follows = StateObject(wrappedValue: CommunityFollowRegistry(service: CommunityFollowService(apiClient: apiClient)))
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

    private var showsFollow: Bool { (flagsOverride ?? environmentFlags).followEnabled }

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
                VStack(spacing: CommunityMetrics.u(24)) {
                    if response.followerData == "PREPARING" && viewModel.selected == .popularity {
                        HStack(spacing: 4) {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: CommunityMetrics.u(30)))
                                .foregroundStyle(CommunityRankingMedal.gold.top)
                                .accessibilityHidden(true)
                            NotoText.text(CommunityRankingText.followerPreparing.text, size: CommunityMetrics.u(28))
                                .foregroundStyle(CommunityPalette.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: CommunityMetrics.u(782), alignment: .leading)
                        .padding(.bottom, CommunityMetrics.u(2))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("community.ranking.followerPreparing")
                    }
                    ForEach(response.items) { item in
                        row(item)
                    }
                }
                .padding(.vertical, 4)
                .frame(width: V5P.W)
            }
            .accessibilityIdentifier("community.ranking.list")
        }
    }

    /// 1 行 = 光る角丸のカード。左にメダル(1〜3 位)か順位、丸いアバター、名前・数値・一言、右にフォロー。
    /// 押すと作者のプロフィール(フォローのボタンだけは別に押せる)。
    private func row(_ item: CommunityRankingItem) -> some View {
        let follow: CommunityFollowViewModel? = (showsFollow && !item.isMe)
            ? follows.viewModel(
                authorId: item.author.id,
                initial: CommunityFollowState(following: item.author.followedByMe ?? false)
            )
            : nil
        let u = CommunityMetrics.u
        return ZStack(alignment: .topTrailing) {
            NavigationLink {
                CommunityAuthorProfileView(
                    apiClient: apiClient,
                    authorId: item.author.id,
                    tabSelection: $tabSelection
                )
            } label: {
                HStack(alignment: .center, spacing: 0) {
                    CommunityRankBadge(rank: item.rank)
                        .frame(width: u(130))
                    CommunityAvatar(
                        initial: CommunityPostCardDisplay.initial(of: item.author.displayName),
                        name: item.author.displayName,
                        diameterPx: 108
                    )
                    VStack(alignment: .leading, spacing: u(8)) {
                        HStack(spacing: u(10)) {
                            NotoText.text(item.author.displayName, size: u(32))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if item.rank == 1 {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: u(22)))
                                    .foregroundStyle(CommunityRankingMedal.gold.top)
                                    .padding(u(8))
                                    .background(Circle().fill(CommunityRankingMedal.gold.glow.opacity(0.25)))
                                    .accessibilityHidden(true)
                            }
                            if item.isMe {
                                NotoText.text(CommunityRankingText.me.text, size: u(24))
                                    .foregroundStyle(V5P.cyan)
                            }
                        }
                        .padding(.trailing, follow == nil ? 0 : u(150))
                        NotoText.text(metricText(item), size: u(25))
                            .foregroundStyle(CommunityPalette.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let bio = item.author.bio, !bio.isEmpty {
                            NotoText.text(String(bio.prefix(80)), size: u(23))
                                .foregroundStyle(CommunityPalette.textBody)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("community.ranking.bio.\(item.author.id)")
                        }
                    }
                    .padding(.leading, u(22))
                    .padding(.trailing, u(24))
                    Spacer(minLength: 0)
                }
                .padding(.leading, u(16))
                .padding(.vertical, u(24))
                .frame(minHeight: u(190))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("community.ranking.row.\(item.author.id)")
            if let follow {
                CommunityFollowButton(viewModel: follow, authorName: item.author.displayName, outlined: true)
                    .padding(.top, u(26))
                    .padding(.trailing, u(24))
            }
        }
        .frame(width: u(812), alignment: .leading)
        .background(CommunityRankingCardBackground(rank: item.rank))
    }

    private func metricText(_ item: CommunityRankingItem) -> String {
        switch viewModel.selected {
        case .popularity: return CommunityRankingText.cardMetricLine(type: .popularity, metrics: item.metrics)
        default: return CommunityRankingText.cardMetricLine(type: viewModel.selected, metrics: item.metrics)
        }
    }
}
