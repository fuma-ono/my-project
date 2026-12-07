import Combine
import Foundation

/// フィードの状態。
enum CommunityFeedState: Equatable {
    /// まだ読み込んでいない。
    case idle
    case loading
    case loaded([CommunityPost])
    /// 0 件。
    case empty
    case error(CommunityPostsFailure)
}

/// フィード(GET /community/posts)の状態機械: 読み込み / ページ送り / 絞り込みの切り替え / 再読み込み。
/// ブロック済みの作者の投稿などはサーバー側で除かれるため、1 ページが全部除かれて空のまま next_cursor だけが
/// 返ることがある。その間は(上限つきで)続きを自動で読む(I4 の CommunitySavedViewModel と同じ方式)。
/// 絞り込みを切り替えたあと、古い条件の応答が遅れて届いても反映しない(世代番号で捨てる)。
@MainActor
final class CommunityFeedViewModel: ObservableObject {
    @Published private(set) var state: CommunityFeedState = .idle
    @Published private(set) var filter: CommunityFeedFilter
    @Published private(set) var isLoadingMore = false
    /// 次のページの読み込みに失敗した(一覧は残す。「さらに表示」で再試行できる)。
    @Published private(set) var loadMoreFailed = false

    /// 空のページが続いても自動で読み進める最大回数(無限ループの防止)。
    static let maxEmptyPageSkips = 5

    private let service: CommunityPostService
    private let pageSize: Int?
    private var items: [CommunityPost] = []
    private var nextCursor: String?
    private var generation = 0

    /// `pageSize` は 1〜20(nil はサーバーの既定 10)。
    init(service: CommunityPostService, filter: CommunityFeedFilter = CommunityFeedFilter(), pageSize: Int? = nil) {
        self.service = service
        self.filter = filter
        self.pageSize = pageSize
    }

    var hasMore: Bool { nextCursor != nil }

    /// 先頭から読み込む(初回・再読み込み・再試行)。進行中の読み込みは捨てる。
    func load() async {
        generation += 1
        let current = generation
        let requestFilter = filter
        state = .loading
        isLoadingMore = false
        loadMoreFailed = false
        items = []
        nextCursor = nil
        do {
            var skips = 0
            var page = try await service.fetchPosts(filter: requestFilter, cursor: nil, limit: pageSize)
            guard current == generation else { return }
            items = page.items
            nextCursor = page.nextCursor
            while items.isEmpty, let cursor = nextCursor, skips < Self.maxEmptyPageSkips {
                skips += 1
                page = try await service.fetchPosts(filter: requestFilter, cursor: cursor, limit: pageSize)
                guard current == generation else { return }
                items = page.items
                nextCursor = page.nextCursor
            }
            state = Self.state(for: items)
        } catch {
            guard current == generation else { return }
            items = []
            nextCursor = nil
            state = .error(CommunityPostsFailure.from(error))
        }
    }

    func reload() async {
        await load()
    }

    /// 次のページを足す。失敗しても一覧は残す(`loadMoreFailed`)。
    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        // .loaded のほか、空ページの読み飛ばしが上限に達して .empty のまま next_cursor が残った場合も続きを読める。
        switch state {
        case .loaded, .empty:
            break
        case .idle, .loading, .error:
            return
        }
        let current = generation
        isLoadingMore = true
        loadMoreFailed = false
        do {
            let page = try await service.fetchPosts(filter: filter, cursor: cursor, limit: pageSize)
            guard current == generation else { return }
            items.append(contentsOf: page.items)
            nextCursor = page.nextCursor
            state = Self.state(for: items)
        } catch {
            guard current == generation else { return }
            loadMoreFailed = true
        }
        isLoadingMore = false
    }

    /// 絞り込みを替えて、先頭から読み直す。同じ条件なら何もしない。
    func applyFilter(_ newFilter: CommunityFeedFilter) async {
        guard newFilter != filter else { return }
        filter = newFilter
        await load()
    }

    /// 自分の投稿を削除したあとなど、一覧から 1 件だけ外す(通信しない)。
    func removePost(id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        items = items.filter { $0.id != id }
        if case .loaded = state {
            state = Self.state(for: items)
        } else if case .empty = state {
            state = Self.state(for: items)
        }
    }

    /// 編集した投稿で差し替える(通信しない)。一覧に無ければ何もしない。
    func replacePost(_ post: CommunityPost) {
        guard let index = items.firstIndex(where: { $0.id == post.id }) else { return }
        items[index] = post
        state = Self.state(for: items)
    }

    /// 投稿した直後に先頭へ足す(公開のときだけ。条件に合うかは呼ぶ側が決める)。通信しない。
    func prependPost(_ post: CommunityPost) {
        guard !items.contains(where: { $0.id == post.id }) else { return }
        switch state {
        case .loaded, .empty:
            items.insert(post, at: 0)
            state = Self.state(for: items)
        case .idle, .loading, .error:
            break
        }
    }

    nonisolated static func state(for items: [CommunityPost]) -> CommunityFeedState {
        items.isEmpty ? .empty : .loaded(items)
    }
}
