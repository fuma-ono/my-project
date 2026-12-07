import Foundation

/// コメント(B2b: GET/POST /community/posts/:id/comments、DELETE /community/comments/:id)。
/// `CommunitySavedService` と同じ構成(apiClient を持つ struct の薄いメソッド)。Endpoint はこのファイルの中で組み立てる。
struct CommunityCommentService {
    let apiClient: APIClient

    /// 1 ページ分(古い順)。`cursor` は前のページの next_cursor(不透明な文字列。そのまま返す)。
    /// `limit` は 1〜20(省略時はサーバーの既定 10)。
    func fetchComments(postId: String, cursor: String? = nil, limit: Int? = nil) async throws -> CommunityCommentPage {
        var queryItems: [URLQueryItem] = []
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
    func create(postId: String, body: String) async throws -> CommunityCommentItem {
        let data = try JSONEncoder().encode(CommunityCommentCreateRequest(body: body))
        return try await apiClient.send(Endpoint(path: "community/posts/\(postId)/comments", method: .post, body: data))
    }

    /// 自分のコメントの削除(204。冪等。書き込みモードの停止の対象外)。他人のコメント・存在しない ID は 404。
    func delete(commentId: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/comments/\(commentId)", method: .delete))
    }
}
