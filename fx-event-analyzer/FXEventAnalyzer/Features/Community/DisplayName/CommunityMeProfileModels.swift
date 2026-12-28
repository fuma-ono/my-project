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
    /// ひとこと(自己紹介。80 文字以下。無い・古いサーバーでは nil)。
    var bio: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, handle, status, bio
        case displayName = "display_name"
        case termsVersion = "terms_version"
        case termsAcceptedAt = "terms_accepted_at"
        case latestTermsVersion = "latest_terms_version"
    }
}

/// `PUT /api/v1/community/me` の要求(api-design 32.6)。`display_name` と `bio` の少なくとも一方を送る。
/// 変えない項目はキーごと送らない。`bio` は空文字で削除。バックエンドは `.strict()` なので、これ以外の項目を足してはいけない。
struct CommunityMeProfileUpdate: Encodable, Equatable {
    var displayName: String?
    var bio: String?

    init(displayName: String? = nil, bio: String? = nil) {
        self.displayName = displayName
        self.bio = bio
    }

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case bio
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(displayName, forKey: .displayName)
        try container.encodeIfPresent(bio, forKey: .bio)
    }
}
