import Foundation

/// 保存一覧(B2c: GET /community/me/saves、DELETE /community/posts/:id/save)。
struct CommunitySavedService {
    let apiClient: APIClient

    /// 1 ページ分(新しく保存した順)。`cursor` は前のページの next_cursor(不透明な文字列。そのまま返す)。
    /// `limit` は 1〜20(省略時はサーバーの既定 10)。
    func fetchSaves(cursor: String? = nil, limit: Int? = nil) async throws -> CommunitySavedPage {
        var queryItems: [URLQueryItem] = []
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await apiClient.send(Endpoint(path: "community/me/saves", queryItems: queryItems))
    }

    /// 保存を外す(冪等。投稿が消えていても 404 以外は成功)。応答の件数は使わない。
    func unsave(postId: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/posts/\(postId)/save", method: .delete))
    }
}
