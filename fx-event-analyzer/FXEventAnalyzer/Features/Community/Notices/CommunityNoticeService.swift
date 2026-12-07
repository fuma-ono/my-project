import Foundation

/// 運営からのお知らせ(B8: GET /community/me/notices、PUT /community/me/notices/:id/read)。本人の分だけ。
struct CommunityNoticeService {
    let apiClient: APIClient

    /// 1 ページ分(新しい順)。`offset` は前のページの next_offset。`limit` は 1〜50(省略時はサーバーの既定 20)。
    /// `unreadOnly` が true のときだけ unread_only=true を付ける。
    func fetchNotices(offset: Int? = nil, limit: Int? = nil, unreadOnly: Bool = false) async throws -> CommunityNoticePage {
        var queryItems: [URLQueryItem] = []
        if let offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if unreadOnly {
            queryItems.append(URLQueryItem(name: "unread_only", value: "true"))
        }
        return try await apiClient.send(Endpoint(path: "community/me/notices", queryItems: queryItems))
    }

    /// 既読にする(冪等)。他人の ID・存在しない ID は区別せず 404。
    func markRead(id: String) async throws -> CommunityNoticeReadResponse {
        try await apiClient.send(Endpoint(path: "community/me/notices/\(id)/read", method: .put))
    }
}
