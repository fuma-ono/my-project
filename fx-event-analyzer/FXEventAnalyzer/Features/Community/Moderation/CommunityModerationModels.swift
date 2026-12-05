import Foundation

// 『みんなの分析』Phase 1 I4(通報・ブロック): API の値と DTO。
// B5(fx-community-p1-b5 の routes/communityModeration.ts・schemas/communityModeration.ts)の実装を読み取りで確認した形。
// B5 の route・スキーマは統合ブランチ(backend の W4)に反映済み。W7 の準備で backend の応答の形と突き合わせた(w7_prep_plan.txt)。実 API との decode は未確認。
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

/// 通報の対象の種類(B5 の REPORT_TARGET_TYPES: post / comment / user。poll は 422 になるため持たない)。
enum CommunityReportTargetType: String, Codable, Equatable {
    case post
    case comment
    case user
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

/// GET /community/me/blocks の 1 件(B5: routes/communityModeration.ts の { id, display_name, blocked_at })。
/// id は作者の公開 ID(community_authors.id)。PUT/DELETE /community/blocks/:user_id の :user_id にこの値を渡す
/// (B5 の resolveBlockTarget が作者 ID をユーザー ID に解決する)。
struct CommunityBlockedUser: Decodable, Equatable, Identifiable {
    let id: String
    let displayName: String
    let blockedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case blockedAt = "blocked_at"
    }
}

/// GET /community/me/blocks の応答: { items }。B5 は next_cursor を返さない(ページ送りなし。全件)。
struct CommunityBlockedUsersResponse: Decodable, Equatable {
    let items: [CommunityBlockedUser]
}
