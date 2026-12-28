import Foundation

/// コメント(B2b: GET/POST /community/posts/:id/comments、DELETE /community/comments/:id)。
/// `CommunitySavedService` と同じ構成(apiClient を持つ struct の薄いメソッド)。Endpoint はこのファイルの中で組み立てる。
struct CommunityCommentService {
    let apiClient: APIClient

    /// 1 ページ分(古い順)。`cursor` は前のページの next_cursor(不透明な文字列。そのまま返す)。
    /// `limit` は 1〜20(省略時はサーバーの既定 10)。
    /// `sort` は nil のとき送らない(サーバーの既定 = 古い順)。
    func fetchComments(postId: String, cursor: String? = nil, limit: Int? = nil, sort: CommunityCommentSort? = nil) async throws -> CommunityCommentPage {
        var queryItems: [URLQueryItem] = []
        if let sort {
            queryItems.append(URLQueryItem(name: "sort", value: sort.rawValue))
        }
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await apiClient.send(Endpoint(path: "community/posts/\(postId)/comments", queryItems: queryItems))
    }

    /// 作成。201(公開)または 202(確認中 = state が HELD)で作ったコメントが返る。
    /// 書き込みモードの停止・規約・フィルタ・上限の対象(STOPPED)。
    /// `parentCommentId` を渡すと返信になる。
    func create(postId: String, body: String, parentCommentId: String? = nil) async throws -> CommunityCommentItem {
        let data = try JSONEncoder().encode(CommunityCommentCreateRequest(body: body, parentCommentId: parentCommentId))
        return try await apiClient.send(Endpoint(path: "community/posts/\(postId)/comments", method: .post, body: data))
    }

    /// 自分のコメントの削除(204。冪等。書き込みモードの停止の対象外)。他人のコメント・存在しない ID は 404。
    func delete(commentId: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/comments/\(commentId)", method: .delete))
    }

    /// 返信の 1 ページ(古い順。`GET /community/comments/:id/replies`)。`sort` は受け付けない(422)。
    /// 親が見えない(親や投稿が見えない・ブロックなど)ときは 404。
    func fetchReplies(commentId: String, cursor: String? = nil, limit: Int? = nil) async throws -> CommunityCommentPage {
        var queryItems: [URLQueryItem] = []
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await apiClient.send(Endpoint(path: "community/comments/\(commentId)/replies", queryItems: queryItems))
    }

    /// コメントにいいねを付ける(PUT。冪等)。応答の { liked, like_count } を返す(サーバーが数えた値を使う)。
    @discardableResult
    func like(commentId: String) async throws -> CommunityCommentLikeResult {
        try await apiClient.send(Endpoint(path: "community/comments/\(commentId)/like", method: .put))
    }

    /// コメントのいいねを外す(DELETE。冪等)。
    @discardableResult
    func unlike(commentId: String) async throws -> CommunityCommentLikeResult {
        try await apiClient.send(Endpoint(path: "community/comments/\(commentId)/like", method: .delete))
    }
}
