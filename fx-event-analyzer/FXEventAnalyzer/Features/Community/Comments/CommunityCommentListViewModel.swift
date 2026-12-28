import Combine
import Foundation

/// コメント一覧の状態。
enum CommunityCommentListState: Equatable {
    case loading
    case loaded([CommunityCommentItem])
    /// 0 件(「コメントはまだありません」)。
    case empty
    case error(CommunityCommentFailure)
}

/// コメント一覧(古い順)の状態機械: 読み込み中 / 一覧 / 空 / エラー + 次のページ + 自分のコメントの削除。
/// backend の仕様: ブロック済みの作者・他人の確認中のコメントはサーバー側で除かれるため、1 ページが全部除かれて
/// 空のまま next_cursor だけが返ることがある。その間は(上限つきで)続きを自動で読む。
@MainActor
final class CommunityCommentListViewModel: ObservableObject {
    @Published private(set) var state: CommunityCommentListState = .loading
    @Published private(set) var isLoadingMore = false
    /// 次のページの読み込みに失敗した(一覧は残す。「さらに表示」で再試行できる)。
    @Published private(set) var loadMoreFailed = false
    /// 削除を実行中のコメント ID(二重タップの防止と、行の無効化に使う)。
    @Published private(set) var deletingIds: Set<String> = []
    private var likingIds: Set<String> = []
    @Published private(set) var deleteFailure: CommunityCommentFailure?
    /// 並び。サーバーが並びの指定(いいね・返信の項目)に対応していないときは変えられない(`supportsSort`)。
    @Published private(set) var sort: CommunityCommentSort = .latest
    /// コメントのいいね・並びの切り替えに対応したサーバーか(いいね・返信の項目が 1 件でも届いたら true)。
    @Published private(set) var supportsExtras = false

    /// 空のページが続いても自動で読み進める最大回数(無限ループの防止)。
    static let maxEmptyPageSkips = 5

    let postId: String

    private let service: CommunityCommentService
    private var items: [CommunityCommentItem] = []
    private var nextCursor: String?

    init(service: CommunityCommentService, postId: String) {
        self.service = service
        self.postId = postId
    }

    var hasMore: Bool { nextCursor != nil }

    /// 並びを切り替えたときだけ送る(初期の「最新」は何も送らず、古いサーバーと同じ要求のまま)。
    private var requestedSort: CommunityCommentSort? {
        supportsExtras || sort != .latest ? sort : nil
    }

    private func updateSupport() {
        if items.contains(where: { $0.supportsLike }) { supportsExtras = true }
    }

    /// 並びを切り替えて読み直す。
    func select(sort newSort: CommunityCommentSort) async {
        guard newSort != sort else { return }
        sort = newSort
        await load()
    }

    /// コメントのいいねの切り替え(楽観的に反映し、失敗したら戻す)。送らないサーバー(`supportsLike` が false)・枠だけのコメントは何もしない。
    func toggleLike(commentId: String) async {
        guard !likingIds.contains(commentId),
              let index = items.firstIndex(where: { $0.id == commentId }),
              items[index].supportsLike, items[index].state.showsBody else { return }
        likingIds.insert(commentId)
        let previous = items[index]
        let target = !(previous.likedByMe ?? false)
        var updated = previous
        updated.likedByMe = target
        updated.likeCount = max(0, (previous.likeCount ?? 0) + (target ? 1 : -1))
        replace(updated)
        do {
            if target {
                try await service.like(commentId: commentId)
            } else {
                try await service.unlike(commentId: commentId)
            }
        } catch {
            replace(previous)
        }
        likingIds.remove(commentId)
    }

    private func replace(_ item: CommunityCommentItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        state = Self.state(for: items)
    }

    func load() async {
        state = .loading
        loadMoreFailed = false
        deleteFailure = nil
        items = []
        nextCursor = nil
        do {
            var skips = 0
            var page = try await service.fetchComments(postId: postId, cursor: nil, sort: requestedSort)
            items = page.items
            nextCursor = page.nextCursor
            while items.isEmpty, let cursor = nextCursor, skips < Self.maxEmptyPageSkips {
                skips += 1
                page = try await service.fetchComments(postId: postId, cursor: cursor, sort: requestedSort)
                items = page.items
                nextCursor = page.nextCursor
            }
            state = Self.state(for: items)
            updateSupport()
        } catch {
            items = []
            nextCursor = nil
            state = .error(CommunityCommentFailure.from(error))
        }
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        // .loaded のほか、空ページの読み飛ばしが上限に達して .empty のまま next_cursor が残った場合も続きを読める。
        switch state {
        case .loaded, .empty:
            break
        case .loading, .error:
            return
        }
        isLoadingMore = true
        loadMoreFailed = false
        do {
            let page = try await service.fetchComments(postId: postId, cursor: cursor, sort: requestedSort)
            // 自分が作ったコメント(appendCreated で先に足したもの)が後のページにも載ることがあるため、ID で重複を除く。
            let known = Set(items.map { $0.id })
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            nextCursor = page.nextCursor
            state = Self.state(for: items)
            updateSupport()
        } catch {
            loadMoreFailed = true
        }
        isLoadingMore = false
    }

    /// 自分が作ったコメント(201 / 202)を末尾に足す(古い順の一覧なので末尾)。すでにあれば何もしない。
    /// 読み込み中・エラー中は足さない(次の load で取得される)。
    func appendCreated(_ item: CommunityCommentItem) {
        switch state {
        case .loading, .error:
            return
        case .loaded, .empty:
            break
        }
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
        state = Self.state(for: items)
    }

    /// 自分のコメントを削除する(冪等。成功したら一覧から外す)。
    func delete(commentId: String) async {
        guard !deletingIds.contains(commentId) else { return }
        deletingIds.insert(commentId)
        deleteFailure = nil
        do {
            try await service.delete(commentId: commentId)
            items = items.filter { $0.id != commentId }
            state = Self.state(for: items)
        } catch {
            deleteFailure = CommunityCommentFailure.from(error)
        }
        deletingIds.remove(commentId)
    }

    nonisolated static func state(for items: [CommunityCommentItem]) -> CommunityCommentListState {
        items.isEmpty ? .empty : .loaded(items)
    }
}
