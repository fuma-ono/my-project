import Foundation

/// ランキング・作者プロフィール・分析履歴・アプリの分析との比較(すべて GET。書き込みは無い)。
struct CommunityRankingService {
    let apiClient: APIClient

    /// GET /community/rankings?type=&limit=
    func fetchRanking(type: CommunityRankingType, limit: Int? = nil) async throws -> CommunityRankingResponse {
        var queryItems = [URLQueryItem(name: "type", value: type.rawValue)]
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await apiClient.send(Endpoint(path: "community/rankings", queryItems: queryItems))
    }

    /// GET /community/authors/:id/profile
    func fetchProfile(authorId: String) async throws -> CommunityAuthorProfile {
        try await apiClient.send(Endpoint(path: "community/authors/\(authorId)/profile"))
    }

    /// GET /community/me/history
    func fetchHistory() async throws -> CommunityHistoryResponse {
        try await apiClient.send(Endpoint(path: "community/me/history"))
    }

    /// GET /community/posts/:id/comparison
    func fetchComparison(postId: String) async throws -> CommunityComparison {
        try await apiClient.send(Endpoint(path: "community/posts/\(postId)/comparison"))
    }
}
