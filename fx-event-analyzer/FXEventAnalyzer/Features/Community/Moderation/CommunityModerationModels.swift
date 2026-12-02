import Foundation

// 『みんなの分析』Phase 1 I4(通報・ブロック): API の値と DTO。
// 【仮】= B5(通報・ブロックの API)がまだ統合されていないため、応答の項目名は設計書と B2 の実装(読み取り)から
// 推定した仮置き。B5 の応答が確定したら突き合わせて直す(小さな修正)。
// JSONDecoder の既定(キー変換なし)に合わせ、snake_case は CodingKeys で明示する。

/// 通報の理由 6 種。raw value は API の値(POST /community/reports の reason。B5 の DoD)。
/// 宣言順 = 画面の並び順(stages_v7 s1_12)。
enum CommunityReportReason: String, Codable, CaseIterable, Equatable {
    case spam = "SPAM"
    case harassment = "HARASSMENT"
    case solicitationFraud = "SOLICITATION_FRAUD"
    case personalInfo = "PERSONAL_INFO"
    case inappropriate = "INAPPROPRIATE"
    case other = "OTHER"
}

/// 通報の対象の種類(reports.target_type の CHECK 制約: post / comment / user / poll)。
enum CommunityReportTargetType: String, Codable, Equatable {
    case post
    case comment
    case user
    case poll
}

/// POST /community/reports の body: { target_type, target_id, reason, note? }。
/// note は省略可(最大 300 文字。DB 側の制約)。nil のときは JSON に出さない。
struct CommunityReportRequest: Encodable, Equatable {
    let targetType: CommunityReportTargetType
    let targetId: String
    let reason: CommunityReportReason
    let note: String?

    enum CodingKeys: String, CodingKey {
        case targetType = "target_type"
        case targetId = "target_id"
        case reason
        case note
    }
}

/// GET /community/me/blocks の 1 件。【仮】項目名(user_id・display_name・created_at)。
/// user_id は PUT/DELETE /community/blocks/:user_id に渡す値(blocks.blocked_id = ユーザー ID)。
struct CommunityBlockedUser: Decodable, Equatable, Identifiable {
    let userId: String
    let displayName: String
    let blockedAt: Date?

    var id: String { userId }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case displayName = "display_name"
        case blockedAt = "created_at"
    }
}

/// GET /community/me/blocks の応答。【仮】{ items, next_cursor }(B2 の他の一覧と同じ形)。
struct CommunityBlockedUsersResponse: Decodable, Equatable {
    let items: [CommunityBlockedUser]
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}
