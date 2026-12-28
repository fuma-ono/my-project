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
            VStack(alignment: .leading, spacing: 0) {
                CommunityRankingTypePills(selected: viewModel.selected) { type in
                    Task { await viewModel.select(type) }
                }
                .padding(.leading, CommunityMetrics.u(35))
                .padding(.top, 2)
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
                VStack(alignment: .leading, spacing: CommunityMetrics.u(24)) {
                    if response.followerData == "PREPARING" && viewModel.selected == .popularity {
                        HStack(spacing: CommunityMetrics.u(11)) {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: CommunityMetrics.u(27)))
                                .foregroundStyle(CommunityRankingMedal.gold.top)
                                .accessibilityHidden(true)
                            NotoText.text(CommunityRankingText.followerPreparing.text, size: CommunityMetrics.u(24.5))
                                .foregroundStyle(CommunityPalette.hex(0xE2F1FF))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .frame(width: CommunityMetrics.u(770), height: CommunityMetrics.u(34), alignment: .leading)
                        .padding(.leading, CommunityMetrics.u(47))
                        .padding(.top, CommunityMetrics.u(18))
                        .padding(.bottom, CommunityMetrics.u(9))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("community.ranking.followerPreparing")
                    }
                    ForEach(response.items) { item in
                        row(item)
                    }
                }
                .padding(.leading, CommunityMetrics.u(20))
                .padding(.vertical, 4)
                .frame(width: V5P.W, alignment: .leading)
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
                ZStack(alignment: .topLeading) {
                    Color.clear
                    CommunityRankBadge(rank: item.rank)
                        .padding(.leading, u(15))
                        .padding(.top, u(32))
                    CommunityAvatar(
                        initial: CommunityPostCardDisplay.initial(of: item.author.displayName),
                        name: item.author.displayName,
                        diameterPx: 108
                    )
                    .padding(.leading, u(130))
                    .padding(.top, u(24))
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: u(10)) {
                            NotoText.text(item.author.displayName, size: u(29))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if item.rank == 1 {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: u(22)))
                                    .foregroundStyle(CommunityPalette.hex(0xFBD14A))
                                    .frame(width: u(42), height: u(42))
                                    .background(Circle().fill(CommunityPalette.hex(0x3C4038)))
                                    .accessibilityHidden(true)
                            }
                            if item.isMe {
                                NotoText.text(CommunityRankingText.me.text, size: u(22))
                                    .foregroundStyle(V5P.cyan)
                            }
                        }
                        .frame(width: u(follow == nil ? 540 : 385), height: u(48), alignment: .leading)
                        .padding(.top, u(26))
                        NotoText.text(metricText(item), size: u(22.5))
                            .foregroundStyle(CommunityPalette.hex(0x5CD8FF))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(height: u(44), alignment: .leading)
                        if let bio = item.author.bio, !bio.isEmpty {
                            NotoText.text(String(bio.prefix(80)), size: u(20.6))
                                .foregroundStyle(CommunityPalette.hex(0xD8EAFA))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(width: u(460), alignment: .leading)
                                .padding(.top, u(7))
                                .accessibilityIdentifier("community.ranking.bio.\(item.author.id)")
                        }
                    }
                    .padding(.leading, u(260))
                    .padding(.bottom, u(26))
                }
                .frame(width: u(812), alignment: .topLeading)
                .frame(minHeight: u(156), alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("community.ranking.row.\(item.author.id)")
            if let follow {
                CommunityFollowButton(viewModel: follow, authorName: item.author.displayName, outlined: true)
                    .padding(.top, u(27))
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
