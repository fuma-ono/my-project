import Foundation

// 『みんなの分析』Phase 1 I3(アクセス判定): GET /community/me/access の DTO。
// backend(routes/communityAccess.ts。combined 版)を読み取りで確認した形: { mode, can_post, can_comment, reason, write_mode, features }(features は後から足した追加キー)。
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
    /// 機能フラグ(`features`)。古い backend(キー無し)では nil → `CommunityFeatureFlags.resolve` が安全側の既定にする。
    var features: CommunityFeaturesPayload? = nil

    enum CodingKeys: String, CodingKey {
        case mode
        case canPost = "can_post"
        case canComment = "can_comment"
        case reason
        case writeMode = "write_mode"
        case features
    }
}

/// `features` の本文。キーが欠けた・型が違うフラグは nil(= 安全側の既定に倒す。decode 全体は失敗させない)。
struct CommunityFeaturesPayload: Decodable, Equatable {
    var predictionsEnabled: Bool?
    var pollsEnabled: Bool?
    var withdrawalEntryEnabled: Bool?
    var followEnabled: Bool?
    var recommendedEnabled: Bool?
    /// コメントのいいね(`comment_likes_enabled`。古いサーバーには無い → nil = OFF)。
    var commentLikesEnabled: Bool?

    enum CodingKeys: String, CodingKey {
        case predictionsEnabled = "predictions_enabled"
        case pollsEnabled = "polls_enabled"
        case withdrawalEntryEnabled = "withdrawal_entry_enabled"
        case followEnabled = "follow_enabled"
        case recommendedEnabled = "recommended_enabled"
        case commentLikesEnabled = "comment_likes_enabled"
    }

    init(
        predictionsEnabled: Bool? = nil,
        pollsEnabled: Bool? = nil,
        withdrawalEntryEnabled: Bool? = nil,
        followEnabled: Bool? = nil,
        recommendedEnabled: Bool? = nil,
        commentLikesEnabled: Bool? = nil
    ) {
        self.predictionsEnabled = predictionsEnabled
        self.pollsEnabled = pollsEnabled
        self.withdrawalEntryEnabled = withdrawalEntryEnabled
        self.followEnabled = followEnabled
        self.recommendedEnabled = recommendedEnabled
        self.commentLikesEnabled = commentLikesEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        predictionsEnabled = try? c.decode(Bool.self, forKey: .predictionsEnabled)
        pollsEnabled = try? c.decode(Bool.self, forKey: .pollsEnabled)
        withdrawalEntryEnabled = try? c.decode(Bool.self, forKey: .withdrawalEntryEnabled)
        followEnabled = try? c.decode(Bool.self, forKey: .followEnabled)
        recommendedEnabled = try? c.decode(Bool.self, forKey: .recommendedEnabled)
        commentLikesEnabled = try? c.decode(Bool.self, forKey: .commentLikesEnabled)
    }
}
