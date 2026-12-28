import SwiftUI

/// 詳細へ push する投稿(`navigationDestination(item:)` の Hashable 用。同じ ID は同じ投稿として扱う)。
struct CommunityOpenedPost: Hashable, Identifiable {
    let post: CommunityPost

    var id: String { post.id }

    static func == (lhs: CommunityOpenedPost, rhs: CommunityOpenedPost) -> Bool {
        lhs.post.id == rhs.post.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(post.id)
    }
}

/// 『みんなの分析』フィードの入口の画面(別担当が配線する単体のルート View)。
/// 既存の I4 の画面(`CommunitySavedListView` など)と同じ枠(`V5Viewport`・`V5Header`・`V5BottomBar`)の中に、
/// フィード(`CommunityFeedView`)を置く。詳細は同じ `NavigationStack` に push、通報・ブロック・絞り込みは sheet。
/// - 依存の注入: `apiClient`(既存の `APIClient`)と `tabSelection`(下部タブの選択。他の画面と同じ)。
///   `onBack` を渡すとヘッダーに戻るを出す(渡さなければ出さない)。`onCompose` は投稿作成(2 巡目)の呼び出し口。
/// - 見本(s1_01)の上部の 4 区分(イベント分析 / 市場分析 / 価格帯分析 / みんなの分析)は A 側の部品のため、ここには含めない。
/// - アクセス判定(`CommunityAccessViewModel`)は画面が開いたときに 1 回読み、フィードと詳細で共有する。機能フラグ(予想・投票・退会の入口)も同じ応答の `features` から得る。
struct CommunityFeedRootView: View {
    @Binding var tabSelection: Int
    @StateObject private var access: CommunityAccessViewModel
    @StateObject private var notices: CommunityNoticeViewModel
    @State private var openedPost: CommunityOpenedPost?
    @State private var headerRoute: CommunityHeaderRoute?
    /// ハブの「ランキング ›」「分析履歴 ›」から開く画面。
    @State private var hubLink: CommunityHubLink?

    /// 固定の機能フラグ(プレビュー・テスト用)。nil のときは backend の値(`access.featureFlags`。失敗時は安全側)を使う。
    private let flagsOverride: CommunityFeatureFlags?
    private var flags: CommunityFeatureFlags { flagsOverride ?? access.featureFlags }
    private let apiClient: APIClient
    private let onBack: (() -> Void)?
    private let onCompose: (() -> Void)?
    private let embedded: Bool
    @State private var showPostFlow = false
    @State private var feedReloadToken = 0

    init(
        apiClient: APIClient,
        tabSelection: Binding<Int>,
        onBack: (() -> Void)? = nil,
        onCompose: (() -> Void)? = nil,
        embedded: Bool = false,
        flags: CommunityFeatureFlags? = nil
    ) {
        self.flagsOverride = flags
        self.embedded = embedded
        self.apiClient = apiClient
        self.onBack = onBack
        self.onCompose = onCompose
        _tabSelection = tabSelection
        _access = StateObject(wrappedValue: CommunityAccessViewModel(
            service: CommunityAccessService(apiClient: apiClient)
        ))
        _notices = StateObject(wrappedValue: CommunityNoticeViewModel(
            service: CommunityNoticeService(apiClient: apiClient)
        ))
    }

    var body: some View {
        if embedded { embeddedBody } else { standaloneBody }
    }

    /// 4 区分のハブの中に置く形。ヘッダー・下部タブ・NavigationStack はハブ側のものを使う。
    /// オーナー判断(2026-12-15): ベル・アバターの行はこの画面に置かない(入口はホーム画面にある)。
    /// お知らせ・マイメニューの View と `headerActions` はコードに残すが、ここからは参照しない。
    private var embeddedBody: some View {
        VStack(spacing: 0) {
            // 見本どおりカード幅 220 で並べるため、214 の列より広い 234 で置く(中央寄せで左右に 10 ずつはみ出す)。
            feedView(embedded: true)
                .frame(width: V5P.W)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .environment(\.communityFeatureFlags, flags)
        .navigationDestination(item: $openedPost) { opened in
            CommunityPostDetailView(
                apiClient: apiClient, post: opened.post, access: access,
                onChanged: { feedReloadToken += 1 }
            )
                .environment(\.communityFeatureFlags, flags)
        }
        .navigationDestination(item: $hubLink) { link in
            hubLinkDestination(link)
        }
    }

    private var standaloneBody: some View {
        NavigationStack {
            V5Viewport {
                V5Header(title: CommunityFeedText.feedTitle.text, back: onBack != nil, onBack: onBack)
                feedView(embedded: false)
                    .frame(width: V5P.W, height: 398)
                    .position(x: V5P.W / 2, y: 54 + 398 / 2)
                V5BottomBar(selected: $tabSelection)
            }
            .toolbar(.hidden, for: .navigationBar)
            .environment(\.communityFeatureFlags, flags)
            .navigationDestination(item: $openedPost) { opened in
                CommunityPostDetailView(
                apiClient: apiClient, post: opened.post, access: access,
                onChanged: { feedReloadToken += 1 }
            )
                    .environment(\.communityFeatureFlags, flags)
            }
            .navigationDestination(item: $headerRoute) { route in
                headerDestination(route)
            }
            .navigationDestination(item: $hubLink) { link in
                hubLinkDestination(link)
            }
        }
    }

    private func feedView(embedded: Bool) -> some View {
        CommunityFeedView(
            apiClient: apiClient,
            access: access,
            onOpenPost: { post in openedPost = CommunityOpenedPost(post: post) },
            onCompose: {
                onCompose?()
                showPostFlow = true
            },
            embedded: embedded,
            onOpenRanking: { hubLink = .ranking },
            onOpenHistory: { hubLink = .history }
        )
        .id(feedReloadToken)
        .fullScreenCover(isPresented: $showPostFlow) {
            CommunityPostFlowView(
                apiClient: apiClient,
                access: access,
                options: CommunityComposeOptions(predictionsEnabled: flags.showsPredictionInput),
                onPosted: { _ in feedReloadToken += 1 },
                onFinished: { _ in showPostFlow = false }
            )
            // 表示名の手順ではフィードが暗く透けて見える(各手順は自前の背景を塗る)。
            .presentationBackground(.clear)
        }
    }

    private var headerActions: some View {
        CommunityHeaderActions(
            unreadCount: notices.unreadCount,
            onBell: { headerRoute = .notices },
            onAvatar: { headerRoute = .myMenu }
        )
    }

    @ViewBuilder
    private func hubLinkDestination(_ link: CommunityHubLink) -> some View {
        switch link {
        case .ranking:
            CommunityRankingView(apiClient: apiClient, tabSelection: $tabSelection)
        case .history:
            CommunityHistoryView(apiClient: apiClient, tabSelection: $tabSelection)
        }
    }

    @ViewBuilder
    private func headerDestination(_ route: CommunityHeaderRoute) -> some View {
        switch route {
        case .notices:
            CommunityNoticeListView(viewModel: notices, tabSelection: $tabSelection)
        case .myMenu:
            CommunityMyMenuView(apiClient: apiClient, tabSelection: $tabSelection, flags: flags)
        }
    }
}
