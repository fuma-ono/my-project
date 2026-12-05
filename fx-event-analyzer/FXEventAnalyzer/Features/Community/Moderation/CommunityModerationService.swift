import Foundation

/// 『みんなの分析』の通報・ブロック(B5)。`SettingsService` と同じ構成(apiClient を持つ struct の薄いメソッド)。
/// 応答の本文は使わない(成功 = 例外なし)ため `EmptyResponse` で受ける(B5 の応答の形に依存しない)。
/// 通報・ブロックは書き込みモードの停止の対象外(NOT_STOPPED。B5 の仕様)。
struct CommunityModerationService {
    let apiClient: APIClient

    /// POST /community/reports。二重通報は 409 CONFLICT(APIError.server)。
    func report(_ request: CommunityReportRequest) async throws {
        let body = try JSONEncoder().encode(request)
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/reports", method: .post, body: body))
    }

    /// PUT /community/blocks/:user_id(冪等)。
    func block(userId: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/blocks/\(userId)", method: .put))
    }

    /// DELETE /community/blocks/:user_id(冪等)。
    func unblock(userId: String) async throws {
        let _: EmptyResponse = try await apiClient.send(Endpoint(path: "community/blocks/\(userId)", method: .delete))
    }

    /// GET /community/me/blocks。
    func fetchBlockedUsers() async throws -> CommunityBlockedUsersResponse {
        try await apiClient.send(Endpoint(path: "community/me/blocks"))
    }
}
