import Foundation

/// 規約への同意(POST /community/terms/accept)。書き込みモードの停止の対象外(NOT_STOPPED)。
/// 既存の `Endpoint`(path・method・body)だけで足りるため、共有コードは変えない。
/// 応答は GET /community/me と同じ形なので `CommunityMeProfileResponse` を再利用する。
struct CommunityTermsService {
    let apiClient: APIClient

    /// 指定した版に同意する。最新の版と違うと 422 + TERMS_VERSION_MISMATCH。
    func accept(version: Int) async throws -> CommunityMeProfileResponse {
        let data = try JSONEncoder().encode(CommunityTermsAcceptBody(version: version))
        return try await apiClient.send(Endpoint(path: "community/terms/accept", method: .post, body: data))
    }
}
