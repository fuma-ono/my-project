import Foundation

// 『みんなの分析』Phase 1 I3(アクセス判定): GET /community/me/access の DTO。
// backend(routes/communityAccess.ts。combined 版)を読み取りで確認した形: { mode, can_post, can_comment, reason, write_mode }。
// 3 つの独立した門(書き込みモード = キルスイッチ・アカウント・招待制の許可リスト)を合わせた結果で、書き込み(投稿・コメント)だけが対象。
// reason の優先順は backend のとおり: WRITES_PAUSED / WRITE_MODE_UNAVAILABLE > TERMS_NOT_ACCEPTED / ACCOUNT_RESTRICTED > NOT_INVITED。
// 成功応答(200)の本文の値であり、エラーではない(APIClient の失敗枝を通らない)。実 API との decode は未確認。
// 未知の enum 値は `.unknown` に倒す。

/// 許可リストの mode。`open` = 誰でも書き込める(出荷時の既定)、`invite_only` = 許可リストの利用者だけ。
enum CommunityAccessMode: String, Decodable, Equatable {
    case open
    case inviteOnly = "invite_only"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityAccessMode(rawValue: raw) ?? .unknown
    }
}

/// 書き込みモード(キルスイッチ)。スイッチを読めないとき(fail-closed)は write_mode 自体が null。
enum CommunityAccessWriteMode: String, Decodable, Equatable {
    case open
    case pausedPosts = "paused_posts"
    case pausedComments = "paused_comments"
    case pausedAll = "paused_all"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityAccessWriteMode(rawValue: raw) ?? .unknown
    }
}

/// 書き込みできない理由(`reason`。書き込める = null)。未知の文字列は `.unknown`。
enum CommunityAccessReason: String, Decodable, Equatable {
    case writesPaused = "WRITES_PAUSED"
    case writeModeUnavailable = "WRITE_MODE_UNAVAILABLE"
    case termsNotAccepted = "TERMS_NOT_ACCEPTED"
    case accountRestricted = "ACCOUNT_RESTRICTED"
    case notInvited = "NOT_INVITED"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityAccessReason(rawValue: raw) ?? .unknown
    }
}

/// GET /community/me/access の応答。can_post = 投稿の作成、can_comment = コメントの作成(閲覧・投票・いいね・保存・通報・ブロックは対象外)。
struct CommunityAccessResponse: Decodable, Equatable {
    let mode: CommunityAccessMode
    let canPost: Bool
    let canComment: Bool
    let reason: CommunityAccessReason?
    let writeMode: CommunityAccessWriteMode?

    enum CodingKeys: String, CodingKey {
        case mode
        case canPost = "can_post"
        case canComment = "can_comment"
        case reason
        case writeMode = "write_mode"
    }
}
