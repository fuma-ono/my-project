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

/// 最上位のコメントの返信(1 階層)の読み込み状態。`GET /community/comments/:id/replies`(古い順、`{ items, next_cursor }`)。
struct CommunityReplyThread: Equatable {
    var items: [CommunityCommentItem] = []
    var nextCursor: String?
    /// 「返信 N件を表示」で開いている。
    var isExpanded = false
    /// 1 ページ目を読み終えた(読み込み中・失敗は false)。
    var hasLoaded = false
    var isLoading = false
    var loadFailed = false

    var hasMore: Bool { nextCursor != nil }
}

/// コメント一覧の状態機械: 読み込み中 / 一覧 / 空 / エラー + 次のページ + 自分のコメントの削除 + 並び + いいね + 返信。
/// 一覧は最上位のコメントだけ(api-design 32.6)。返信は `threads` に親ごとに遅延読み込み(開いたときに取得)。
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
    /// いいねの失敗(画面が一言出す。404 など)。次の操作で上書きされる。
    @Published private(set) var likeFailure: CommunityCommentFailure?
    /// 並び(既定は「最新」= `sort=latest`)。並びを変えるとカーソルは捨てて先頭から読み直す(カーソルは並びごとに別物)。
    @Published private(set) var sort: CommunityCommentSort = .latest
    /// 並びの切り替えを出せるか。サーバーが `sort` を受け付けない(古いサーバー)と分かったら false にして、並びを送らず古い順で読む。
    @Published private(set) var supportsExtras = true
    /// サーバーが人気順を断った(いいねが OFF。422 SORT_DISABLED)。人気の選択肢を隠す。
    @Published private(set) var popularDisabled = false
    /// サーバーがコメントのいいねを断った(403 COMMENT_LIKES_DISABLED)。いいねのボタンを隠す。
    @Published private(set) var likesDisabledByServer = false
    /// 返信(親のコメント ID → 読み込み状態)。
    @Published private(set) var threads: [String: CommunityReplyThread] = [:]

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

    /// 送る `sort`。サーバーが並びに対応していないと分かったら nil(古い順)。
    private var requestedSort: CommunityCommentSort? {
        supportsExtras ? sort : nil
    }

    /// 並びを切り替えて読み直す(カーソルは `load()` で捨てる)。
    func select(sort newSort: CommunityCommentSort) async {
        guard newSort != sort else { return }
        if newSort == .popular && popularDisabled { return }
        sort = newSort
        await load()
    }

    /// 先頭ページの取得。並びを断られたら、黙って別の並びに戻して取り直す(人気 → 最新 → 並びなし)。
    /// 並びの指定の失敗は 422(`SORT_DISABLED` またはキーを知らない古いサーバーの 422)。
    private func fetchFirstPage() async throws -> CommunityCommentPage {
        while true {
            do {
                return try await service.fetchComments(postId: postId, cursor: nil, sort: requestedSort)
            } catch {
                let failure = CommunityCommentFailure.from(error)
                guard requestedSort != nil, failure == .sortDisabled || failure == .invalid else { throw error }
                if sort == .popular {
                    popularDisabled = true
                    sort = .latest
                } else {
                    supportsExtras = false
                }
            }
        }
    }

    // MARK: いいね・返信の探索と置き換え

    /// コメント ID → (コメント、返信なら親の ID)。
    private func locate(_ id: String) -> (item: CommunityCommentItem, parentId: String?)? {
        if let item = items.first(where: { $0.id == id }) { return (item, nil) }
        for (parentId, thread) in threads {
            if let item = thread.items.first(where: { $0.id == id }) { return (item, parentId) }
        }
        return nil
    }

    private func replaceAnywhere(_ item: CommunityCommentItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
            state = Self.state(for: items)
            return
        }
        for (parentId, var thread) in threads {
            if let index = thread.items.firstIndex(where: { $0.id == item.id }) {
                thread.items[index] = item
                threads[parentId] = thread
                return
            }
        }
    }

    private func adjustReplyCount(parentId: String, by delta: Int) {
        guard let index = items.firstIndex(where: { $0.id == parentId }) else { return }
        items[index].replyCount = max(0, (items[index].replyCount ?? 0) + delta)
        state = Self.state(for: items)
    }

    // MARK: 返信

    /// 「返信 N件を表示」/「返信を閉じる」。初めて開くときだけ読み込む。
    func toggleReplies(parentId: String) async {
        var thread = threads[parentId] ?? CommunityReplyThread()
        if thread.isExpanded {
            thread.isExpanded = false
            threads[parentId] = thread
            return
        }
        thread.isExpanded = true
        threads[parentId] = thread
        if !thread.hasLoaded {
            await loadReplies(parentId: parentId)
        }
    }

    /// 返信の先頭ページ(または失敗後の再試行)。
    func loadReplies(parentId: String) async {
        var thread = threads[parentId] ?? CommunityReplyThread()
        guard !thread.isLoading else { return }
        thread.isLoading = true
        thread.loadFailed = false
        threads[parentId] = thread
        do {
            let page = try await service.fetchReplies(commentId: parentId, cursor: nil)
            var updated = threads[parentId] ?? CommunityReplyThread()
            // 先に足した自分の返信と重ならないように ID で除く。
            let known = Set(updated.items.map { $0.id })
            updated.items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            updated.nextCursor = page.nextCursor
            updated.hasLoaded = true
            updated.isLoading = false
            threads[parentId] = updated
        } catch {
            var updated = threads[parentId] ?? CommunityReplyThread()
            updated.isLoading = false
            updated.loadFailed = true
            threads[parentId] = updated
        }
    }

    /// 返信の次のページ。
    func loadMoreReplies(parentId: String) async {
        guard var thread = threads[parentId], let cursor = thread.nextCursor, !thread.isLoading else { return }
        thread.isLoading = true
        thread.loadFailed = false
        threads[parentId] = thread
        do {
            let page = try await service.fetchReplies(commentId: parentId, cursor: cursor)
            var updated = threads[parentId] ?? thread
            let known = Set(updated.items.map { $0.id })
            updated.items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            updated.nextCursor = page.nextCursor
            updated.isLoading = false
            threads[parentId] = updated
        } catch {
            var updated = threads[parentId] ?? thread
            updated.isLoading = false
            updated.loadFailed = true
            threads[parentId] = updated
        }
    }

    /// コメントのいいねの切り替え(楽観的に反映し、サーバーが返した `like_count` で確定。失敗したら戻す)。
    /// 送らないサーバー(`supportsLike` が false)・枠だけのコメントは何もしない。最上位・返信のどちらも対象。
    func toggleLike(commentId: String) async {
        guard !likingIds.contains(commentId), !likesDisabledByServer,
              let found = locate(commentId),
              found.item.supportsLike, found.item.state.showsBody else { return }
        likingIds.insert(commentId)
        likeFailure = nil
        let previous = found.item
        let target = !(previous.likedByMe ?? false)
        var updated = previous
        updated.likedByMe = target
        updated.likeCount = max(0, (previous.likeCount ?? 0) + (target ? 1 : -1))
        replaceAnywhere(updated)
        do {
            let result: CommunityCommentLikeResult
            if target {
                result = try await service.like(commentId: commentId)
            } else {
                result = try await service.unlike(commentId: commentId)
            }
            if let current = locate(commentId)?.item {
                var confirmed = current
                confirmed.likedByMe = result.liked
                confirmed.likeCount = max(0, result.likeCount)
                replaceAnywhere(confirmed)
            }
        } catch {
            replaceAnywhere(previous)
            let failure = CommunityCommentFailure.from(error)
            likeFailure = failure
            if failure == .commentLikesDisabled { likesDisabledByServer = true }
        }
        likingIds.remove(commentId)
    }

    func load() async {
        state = .loading
        loadMoreFailed = false
        deleteFailure = nil
        likeFailure = nil
        items = []
        nextCursor = nil
        threads = [:]
        do {
            var skips = 0
            var page = try await fetchFirstPage()
            items = page.items
            nextCursor = page.nextCursor
            while items.isEmpty, let cursor = nextCursor, skips < Self.maxEmptyPageSkips {
                skips += 1
                page = try await service.fetchComments(postId: postId, cursor: cursor, sort: requestedSort)
                items = page.items
                nextCursor = page.nextCursor
            }
            state = Self.state(for: items)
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
        } catch {
            loadMoreFailed = true
        }
        isLoadingMore = false
    }

    /// 自分が作ったコメント(201 / 202)を足す。すでにあれば何もしない。読み込み中・エラー中は足さない(次の load で取得される)。
    /// - 返信(`parent_comment_id` あり): 親の `reply_count` を 1 増やし、返信を読み込み済みなら末尾(古い順)に足す。
    /// - 最上位: 「最新」の並びなら先頭、それ以外(古い順・人気)なら末尾。
    func appendCreated(_ item: CommunityCommentItem) {
        switch state {
        case .loading, .error:
            return
        case .loaded, .empty:
            break
        }
        if let parentId = item.parentCommentId {
            appendCreatedReply(item, parentId: parentId)
            return
        }
        guard !items.contains(where: { $0.id == item.id }) else { return }
        if supportsExtras && sort == .latest {
            items.insert(item, at: 0)
        } else {
            items.append(item)
        }
        state = Self.state(for: items)
    }

    private func appendCreatedReply(_ item: CommunityCommentItem, parentId: String) {
        var thread = threads[parentId] ?? CommunityReplyThread()
        if thread.items.contains(where: { $0.id == item.id }) { return }
        adjustReplyCount(parentId: parentId, by: 1)
        // 未読み込みの返信は、開いたときに取得される(自分の返信もそこに含まれる)。
        guard thread.hasLoaded else { return }
        thread.items.append(item)
        threads[parentId] = thread
    }

    /// 自分のコメントを削除する(冪等。成功したら一覧から外す)。返信なら親の `reply_count` を 1 減らす。
    func delete(commentId: String) async {
        guard !deletingIds.contains(commentId) else { return }
        deletingIds.insert(commentId)
        deleteFailure = nil
        do {
            try await service.delete(commentId: commentId)
            if let found = locate(commentId), let parentId = found.parentId {
                threads[parentId]?.items.removeAll { $0.id == commentId }
                adjustReplyCount(parentId: parentId, by: -1)
            } else {
                items = items.filter { $0.id != commentId }
                threads[commentId] = nil
                state = Self.state(for: items)
            }
        } catch {
            deleteFailure = CommunityCommentFailure.from(error)
        }
        deletingIds.remove(commentId)
    }

    nonisolated static func state(for items: [CommunityCommentItem]) -> CommunityCommentListState {
        items.isEmpty ? .empty : .loaded(items)
    }
}
