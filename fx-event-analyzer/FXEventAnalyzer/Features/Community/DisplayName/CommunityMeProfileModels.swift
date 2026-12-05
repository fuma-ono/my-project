import Foundation

/// 『みんなの分析』自分のプロフィール(`GET /api/v1/community/me`・`PUT /api/v1/community/me` の応答)。
/// バックエンド(src/routes/communityPosts.ts の toMeResponse)の形そのまま。
/// 【仮】フェーズ1・I7。表示名の画面だけが使う(型名は I4 など他のタスクと重ならないよう CommunityMeProfile で始める)。
struct CommunityMeProfileResponse: Decodable, Equatable {
    let id: String
    /// フェーズ1では未使用(null)。
    let handle: String?
    let displayName: String
    /// 作者の状態(文字列のまま持つ。値の一覧は画面側で使わない)。
    let status: String
    /// 同意済みの規約の版。未同意は nil。
    let termsVersion: Int?
    let termsAcceptedAt: Date?
    /// 最新の規約の版。規約がまだ無いときは nil。
    let latestTermsVersion: Int?

    enum CodingKeys: String, CodingKey {
        case id, handle, status
        case displayName = "display_name"
        case termsVersion = "terms_version"
        case termsAcceptedAt = "terms_accepted_at"
        case latestTermsVersion = "latest_terms_version"
    }
}

/// `PUT /api/v1/community/me` の要求。フェーズ1で変更できるのは表示名だけ(handle・bio は送らない)。
/// バックエンドは `.strict()` なので、これ以外の項目を足してはいけない。
struct CommunityMeProfileUpdate: Encodable, Equatable {
    let displayName: String

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
    }
}
