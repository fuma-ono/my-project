import Foundation

/// フォロー・解除(PUT / DELETE /community/follows/:author_id)。どちらも冪等で、書き込みモードの停止の対象外(NOT_STOPPED)。
/// 解除は機能 OFF・ブロック中でも通る。Endpoint はこのファイルの中で組み立てる。
struct CommunityFollowService {
    let apiClient: APIClient

    /// フォローする(PUT。停止中の利用者は 403 ACCOUNT_RESTRICTED、機能 OFF は 403 FOLLOW_DISABLED、ブロック関係・退会済みは 404、上限は 429)。
    func follow(authorId: String) async throws -> CommunityFollowResponse {
        try await apiClient.send(Endpoint(path: "community/follows/\(authorId)", method: .put))
    }

    /// フォローを外す(DELETE)。
    func unfollow(authorId: String) async throws -> CommunityFollowResponse {
        try await apiClient.send(Endpoint(path: "community/follows/\(authorId)", method: .delete))
    }
}
