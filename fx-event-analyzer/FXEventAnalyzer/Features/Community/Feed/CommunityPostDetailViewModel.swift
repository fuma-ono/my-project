import Combine
import Foundation

/// 投稿詳細の本体の状態。
enum CommunityPostDetailState: Equatable {
    /// 初期の投稿が無く、取得中。
    case loading
    case loaded(CommunityPost)
    /// 404(ブロック済みの作者・他人の確認中の投稿・存在しない)。「見つからない」として扱う。
    case notFound
    /// 初期の投稿が無い状態での取得の失敗(再試行は `load()`)。
    case error(CommunityPostsFailure)
}

/// 投稿詳細(投稿 1 件 + コメント一覧 + いいね・保存)の読み込みをまとめる ViewModel(穴 2・4)。
/// - フィードのカードから渡された投稿を `initialPost` にすると、すぐ `.loaded` で表示し、`load()` で再取得して更新する。
///   再取得に失敗しても表示は残し、`refreshFailed` を立てる。404 のときは `.notFound` に変える。
/// - コメント一覧は既存の `CommunityCommentListViewModel`、いいね・保存は既存の `CommunityReactionViewModel` をそのまま使う
///   (状態機械を複製しない)。コメントは本文を出せる状態(公開中・確認中)の投稿でだけ読み込む。
/// - `reaction` は公開中の投稿でだけ作る(いいね・保存は公開中のみ可能。nil なら View はボタンを出さない)。
///   初期値は `CommunityReactionState(from:)`(穴 4)。操作中でなければ、再取得した件数・状態で作り直す。
/// - 編集の保存後は、成功値を `replacePost(_:)` に渡して表示を差し替える(Edit の VM はこの VM を知らない)。
@MainActor
final class CommunityPostDetailViewModel: ObservableObject {
    @Published private(set) var state: CommunityPostDetailState
    /// 再取得中(初期の投稿がある場合の更新を含む)。
    @Published private(set) var isRefreshing = false
    /// 初期の投稿を表示したまま再取得に失敗した。
    @Published private(set) var refreshFailed = false
    @Published private(set) var reaction: CommunityReactionViewModel?

    let postId: String
    let comments: CommunityCommentListViewModel

    private let postService: CommunityPostService
    private let reactionService: CommunityReactionService
    private var generation = 0

    init(
        postService: CommunityPostService,
        commentService: CommunityCommentService,
        reactionService: CommunityReactionService,
        postId: String,
        initialPost: CommunityPost? = nil
    ) {
        self.postService = postService
        self.reactionService = reactionService
        self.postId = postId
        self.comments = CommunityCommentListViewModel(service: commentService, postId: postId)
        if let initialPost {
            self.state = .loaded(initialPost)
            self.reaction = Self.makeReaction(for: initialPost, service: reactionService)
        } else {
            self.state = .loading
        }
    }

    /// 表示中の投稿(`.loaded` のときだけ)。
    var post: CommunityPost? {
        if case .loaded(let post) = state { return post }
        return nil
    }

    /// 投稿を取得し(初回・再読み込み・再試行)、続けてコメント一覧を読み込む。新しい呼び出しがあれば古い応答は捨てる。
    func load() async {
        generation += 1
        let current = generation
        isRefreshing = true
        refreshFailed = false
        let hadPost = post != nil
        if !hadPost {
            state = .loading
        }
        do {
            let fetched = try await postService.fetchPost(id: postId)
            guard current == generation else { return }
            apply(fetched)
        } catch {
            guard current == generation else { return }
            let failure = CommunityPostsFailure.from(error)
            if failure == .notFound {
                state = .notFound
                reaction = nil
            } else if hadPost {
                refreshFailed = true
            } else {
                state = .error(failure)
            }
        }
        isRefreshing = false
        if post?.state.showsBody == true {
            await comments.load()
        }
    }

    /// 編集の成功値などで表示中の投稿を差し替える(別の投稿の値は無視する)。
    func replacePost(_ updated: CommunityPost) {
        guard updated.id == postId else { return }
        apply(updated)
    }

    private func apply(_ fetched: CommunityPost) {
        state = .loaded(fetched)
        guard fetched.state == .published else {
            reaction = nil
            return
        }
        let fresh = CommunityReactionState(from: fetched)
        if let current = reaction {
            // 操作の途中で作り直さない。同じ値なら今の VM のまま。
            if current.isLikeInFlight || current.isSaveInFlight || current.state == fresh { return }
        }
        reaction = Self.makeReaction(for: fetched, service: reactionService)
    }

    private static func makeReaction(for post: CommunityPost, service: CommunityReactionService) -> CommunityReactionViewModel? {
        guard post.state == .published else { return nil }
        return CommunityReactionViewModel(service: service, postId: post.id, initial: CommunityReactionState(from: post))
    }
}
