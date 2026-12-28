import Foundation

/// `GET/PUT /api/v1/community/me`(表示名の取得・変更)。
/// `PUT` は作者の行が無ければバックエンドが自動生成の名前(「ユーザー」+4桁)で作ってから名前を変える。
/// `GET` は作者の行がまだ無いと 404 NOT_FOUND を返す。
struct CommunityMeProfileService {
    let apiClient: APIClient

    func fetchMe() async throws -> CommunityMeProfileResponse {
        try await apiClient.send(Endpoint(path: "community/me"))
    }

    func updateDisplayName(_ displayName: String) async throws -> CommunityMeProfileResponse {
        try await update(CommunityMeProfileUpdate(displayName: displayName))
    }

    /// 表示名・ひとことのうち、変えるものだけを送る(`bio` は空文字で削除)。
    func update(_ update: CommunityMeProfileUpdate) async throws -> CommunityMeProfileResponse {
        let body = try JSONEncoder().encode(update)
        return try await apiClient.send(Endpoint(path: "community/me", method: .put, body: body))
    }
}
