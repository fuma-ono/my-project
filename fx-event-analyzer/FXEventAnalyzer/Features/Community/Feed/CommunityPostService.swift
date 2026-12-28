import Foundation

/// 『みんなの分析』I1: 投稿の一覧・詳細・作成・編集・削除と、絞り込み用の選択肢の取得。
/// `CommunitySavedService` と同じ構成(apiClient を持つ struct の薄いメソッド)。community/ のパスなので、
/// 実クライアントは error.reason があれば `APIErrorWithReason` で投げる(分類は `CommunityPostsFailure.from`)。
/// Endpoint は共有ファイルに足さず、ここで組み立てる。
struct CommunityPostService {
    let apiClient: APIClient

    /// 一覧の既定の件数はサーバー側が 10、上限は 20(limit は 1〜20)。
    static let maxLimit = 20

    /// GET /community/posts。`cursor` は前のページの next_cursor(不透明。そのまま返す)。新しい順。
    func fetchPosts(filter: CommunityFeedFilter = CommunityFeedFilter(), cursor: String? = nil, limit: Int? = nil) async throws -> CommunityPostPage {
        var queryItems: [URLQueryItem] = []
        if let fxPairId = filter.fxPairId {
            queryItems.append(URLQueryItem(name: "fx_pair_id", value: fxPairId))
        }
        if let eventId = filter.eventId {
            queryItems.append(URLQueryItem(name: "event_id", value: eventId))
        }
        if let kind = filter.kind?.queryValue {
            queryItems.append(URLQueryItem(name: "kind", value: kind))
        }
        if let feed = filter.feed.queryValue {
            queryItems.append(URLQueryItem(name: "feed", value: feed))
        }
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await apiClient.send(Endpoint(path: "community/posts", queryItems: queryItems))
    }

    /// GET /community/posts/:id(ブロック済みの作者・他人の確認中の投稿などは 404)。
    func fetchPost(id: String) async throws -> CommunityPost {
        try await apiClient.send(Endpoint(path: "community/posts/\(id)"))
    }

    /// POST /community/posts。公開は 201、確認中(フィルタで保留)は 202 で、どちらも投稿 1 件が返る(state で見分ける)。
    func createPost(_ body: CommunityPostCreateBody) async throws -> CommunityPost {
        let data = try JSONEncoder().encode(body)
        return try await apiClient.send(Endpoint(path: "community/posts", method: .post, body: data))
    }

    /// PATCH /community/posts/:id(本人・投稿から 15 分以内。それ以外は 403 EDIT_WINDOW_EXPIRED など)。
    func editPost(id: String, _ body: CommunityPostEditBody) async throws -> CommunityPost {
        let data = try JSONEncoder().encode(body)
        return try await apiClient.send(Endpoint(path: "community/posts/\(id)", method: .patch, body: data))
    }

    /// DELETE /community/posts/:id(本人の投稿。204 で本文なし。書き込み停止中でも通る)。
    func deletePost(id: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/posts/\(id)", method: .delete))
    }

    /// GET /community/filters/pairs。
    func fetchPairs() async throws -> CommunityPairFilterResponse {
        try await apiClient.send(Endpoint(path: "community/filters/pairs"))
    }

    /// GET /community/filters/events?scope=with_posts。`timezone` は IANA(省略時はサーバーの既定 Asia/Tokyo)。
    func fetchFilterEvents(timezone: String? = nil) async throws -> CommunityEventFilterResponse {
        var queryItems = [URLQueryItem(name: "scope", value: "with_posts")]
        if let timezone {
            queryItems.append(URLQueryItem(name: "timezone", value: timezone))
        }
        return try await apiClient.send(Endpoint(path: "community/filters/events", queryItems: queryItems))
    }

    /// GET /community/predictable-events(予想を作れるイベント。フラグ OFF のため画面では使わない)。
    func fetchPredictableEvents(timezone: String? = nil) async throws -> CommunityEventFilterPredictableResponse {
        var queryItems: [URLQueryItem] = []
        if let timezone {
            queryItems.append(URLQueryItem(name: "timezone", value: timezone))
        }
        return try await apiClient.send(Endpoint(path: "community/predictable-events", queryItems: queryItems))
    }
}
