import Foundation

/// 『みんなの分析』のアクセス判定(B10b)。`CommunitySavedService` と同じ構成。
struct CommunityAccessService {
    let apiClient: APIClient

    /// GET /community/me/access。許可リストを読めないときは 500(「許可」とは返さない)。
    func fetchAccess() async throws -> CommunityAccessResponse {
        try await apiClient.send(Endpoint(path: "community/me/access"))
    }
}
