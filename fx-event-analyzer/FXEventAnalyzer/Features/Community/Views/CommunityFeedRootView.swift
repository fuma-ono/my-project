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
/// - アクセス判定(`CommunityAccessViewModel`)は画面が開いたときに 1 回読み、フィードと詳細で共有する。
struct CommunityFeedRootView: View {
    @Binding var tabSelection: Int
    @StateObject private var access: CommunityAccessViewModel
    @State private var openedPost: CommunityOpenedPost?

    private let apiClient: APIClient
    private let onBack: (() -> Void)?
    private let onCompose: (() -> Void)?
    private let embedded: Bool

    init(
        apiClient: APIClient,
        tabSelection: Binding<Int>,
        onBack: (() -> Void)? = nil,
        onCompose: (() -> Void)? = nil,
        embedded: Bool = false
    ) {
        self.embedded = embedded
        self.apiClient = apiClient
        self.onBack = onBack
        self.onCompose = onCompose
        _tabSelection = tabSelection
        _access = StateObject(wrappedValue: CommunityAccessViewModel(
            service: CommunityAccessService(apiClient: apiClient)
        ))
    }

    var body: some View {
        if embedded { embeddedBody } else { standaloneBody }
    }

    /// 4 区分のハブの中に置く形。ヘッダー・下部タブ・NavigationStack はハブ側のものを使う。
    private var embeddedBody: some View {
        CommunityFeedView(
            apiClient: apiClient,
            access: access,
            onOpenPost: { post in openedPost = CommunityOpenedPost(post: post) },
            onCompose: onCompose
        )
        .frame(width: 214, height: 340)
        .navigationDestination(item: $openedPost) { opened in
            CommunityPostDetailView(apiClient: apiClient, post: opened.post, access: access)
        }
    }

    private var standaloneBody: some View {
        NavigationStack {
            V5Viewport {
                V5Header(title: CommunityFeedText.feedTitle.text, back: onBack != nil, onBack: onBack)
                CommunityFeedView(
                    apiClient: apiClient,
                    access: access,
                    onOpenPost: { post in openedPost = CommunityOpenedPost(post: post) },
                    onCompose: onCompose
                )
                .frame(width: V5P.W, height: 398)
                .position(x: V5P.W / 2, y: 54 + 398 / 2)
                V5BottomBar(selected: $tabSelection)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $openedPost) { opened in
                CommunityPostDetailView(apiClient: apiClient, post: opened.post, access: access)
            }
        }
    }
}
