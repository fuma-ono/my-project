import Foundation

/// いいね・保存の追加(B2c: PUT/DELETE /community/posts/:id/like、PUT /community/posts/:id/save)。
/// 4 つとも冪等で、書き込みモードの停止の対象外(NOT_STOPPED)。Endpoint はこのファイルの中で組み立てる。
/// 保存の解除(DELETE .../save)の経路は I4 の `CommunitySavedService.unsave` が持つため、ここでは重複させず委譲する
/// (応答の件数は I4 側で使わない = 解除後の件数は ViewModel の楽観的な値のまま)。
struct CommunityReactionService {
    let apiClient: APIClient

    /// いいねを付ける(PUT。公開中の投稿だけ。ブロック関係・非公開は 404)。
    func like(postId: String) async throws -> CommunityReactionLikeResponse {
        try await apiClient.send(Endpoint(path: "community/posts/\(postId)/like", method: .put))
    }

    /// いいねを外す(DELETE。投稿の状態によらず可能。投稿が無ければ 404)。
    func unlike(postId: String) async throws -> CommunityReactionLikeResponse {
        try await apiClient.send(Endpoint(path: "community/posts/\(postId)/like", method: .delete))
    }

    /// 保存する(PUT。公開中の投稿だけ。ブロック関係・非公開は 404)。
    func save(postId: String) async throws -> CommunityReactionSaveResponse {
        try await apiClient.send(Endpoint(path: "community/posts/\(postId)/save", method: .put))
    }

    /// 保存を外す(I4 の `CommunitySavedService.unsave` に委譲。応答の件数は使わない)。
    func unsave(postId: String) async throws {
        try await CommunitySavedService(apiClient: apiClient).unsave(postId: postId)
    }
}
