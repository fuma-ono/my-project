import Foundation

// 『みんなの分析』ランキング・アプリの分析との比較・答え合わせの DTO。
// backend: fx-event-analyzer-backend/src/routes/communityRankings.ts(api-design.md 44 章)を読み取りで確認した形。
// どの応答にも価格・pips は無い。スイッチ OFF・migration 未適用のときは status = PREPARING で返る(200)。
// 知らない値は `.unknown` に倒す(将来の追加で壊れないように)。

/// 応答の status。READY = 中身あり / EMPTY = 該当なし / PREPARING = 機能が OFF か準備中。
enum CommunityRankingStatus: String, Decodable, Equatable {
    case ready = "READY"
    case empty = "EMPTY"
    case preparing = "PREPARING"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityRankingStatus(rawValue: raw) ?? .unknown
    }
}

/// ランキングの種類(GET /community/rankings?type=)。
enum CommunityRankingType: String, CaseIterable, Equatable {
    case popularity
    case streak
    case accuracy
}

struct CommunityRankingAuthor: Decodable, Equatable {
    let id: String
    let handle: String?
    let displayName: String
    /// 一言の自己紹介(API が送るときだけ。無ければ出さない)。
    var bio: String? = nil
    /// 自分がフォロー中か(API が送るときだけ。無ければ未フォロー扱い)。
    var followedByMe: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case handle
        case displayName = "display_name"
        case bio
        case followedByMe = "followed_by_me"
    }
}

/// ランキングの 1 行の数値。種類によって入っている項目が違う(人気: score 以下 / 継続: streak 系 / 精度: hitRate 系)。
struct CommunityRankingMetrics: Decodable, Equatable {
    let score: Int?
    let likeTotal: Int?
    let followerCount: Int?
    let postCount: Int?
    let currentStreak: Int?
    let longestStreak: Int?
    let activeWeeks: Int?
    let hitRate: Double?
    let graded: Int?
    let hits: Int?
    let misses: Int?
    let draws: Int?

    enum CodingKeys: String, CodingKey {
        case score
        case likeTotal = "like_total"
        case followerCount = "follower_count"
        case postCount = "post_count"
        case currentStreak = "current_streak"
        case longestStreak = "longest_streak"
        case activeWeeks = "active_weeks"
        case hitRate = "hit_rate"
        case graded
        case hits
        case misses
        case draws
    }
}

struct CommunityRankingItem: Decodable, Equatable, Identifiable {
    let rank: Int
    let author: CommunityRankingAuthor
    let isMe: Bool
    let metrics: CommunityRankingMetrics

    var id: String { author.id }

    enum CodingKeys: String, CodingKey {
        case rank
        case author
        case isMe = "is_me"
        case metrics
    }
}

/// GET /community/rankings の応答。
struct CommunityRankingResponse: Decodable, Equatable {
    let type: String
    let status: CommunityRankingStatus
    /// PREPARING の理由(FEATURE_OFF / PREDICTIONS_OFF / GRADING_OFF / DATA_NOT_READY)。
    let reason: String?
    /// 精度ランキングに載る最低の判定済み件数。
    let minGraded: Int?
    /// 人気ランキングのフォロワー数の状態(AVAILABLE / PREPARING)。PREPARING の間は いいねだけで集計している。
    let followerData: String?
    let items: [CommunityRankingItem]

    enum CodingKeys: String, CodingKey {
        case type
        case status
        case reason
        case minGraded = "min_graded"
        case followerData = "follower_data"
        case items
    }
}

// MARK: - 作者のプロフィール(得意通貨ペア・得意イベント)

struct CommunityStrengthItem: Decodable, Equatable, Identifiable {
    let key: String
    let label: String
    let postCount: Int

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key
        case label
        case postCount = "post_count"
    }
}

struct CommunityStreakStats: Decodable, Equatable {
    let currentStreak: Int
    let longestStreak: Int
    let activeWeeks: Int

    enum CodingKeys: String, CodingKey {
        case currentStreak = "current_streak"
        case longestStreak = "longest_streak"
        case activeWeeks = "active_weeks"
    }
}

struct CommunityAuthorStats: Decodable, Equatable {
    let postCount: Int
    /// フォロー機能の view が読めないときは null。
    let followerCount: Int?
    let streak: CommunityStreakStats

    enum CodingKeys: String, CodingKey {
        case postCount = "post_count"
        case followerCount = "follower_count"
        case streak
    }
}

struct CommunityAuthorStrengths: Decodable, Equatable {
    let pairs: [CommunityStrengthItem]
    let events: [CommunityStrengthItem]
}

/// 判定結果の件数。hitRate は判定済みが最低件数に届くまで null(件数だけ出す)。
struct CommunityAccuracySummary: Decodable, Equatable {
    let hits: Int
    let misses: Int
    let draws: Int
    let graded: Int
    let hitRate: Double?

    enum CodingKeys: String, CodingKey {
        case hits
        case misses
        case draws
        case graded
        case hitRate = "hit_rate"
    }
}

struct CommunityAccuracyBlock: Decodable, Equatable {
    /// READY / INSUFFICIENT(件数が足りない)/ PREPARING(予想または答え合わせが OFF)。
    let status: String
    let reason: String?
    let minGraded: Int?
    let summary: CommunityAccuracySummary?

    enum CodingKeys: String, CodingKey {
        case status
        case reason
        case minGraded = "min_graded"
        case summary
    }
}

/// GET /community/authors/:id/profile の応答。status が PREPARING のときは stats 以降が無い。
struct CommunityAuthorProfile: Decodable, Equatable {
    let author: CommunityRankingAuthor
    let isMe: Bool
    let status: CommunityRankingStatus
    let reason: String?
    let stats: CommunityAuthorStats?
    let strengths: CommunityAuthorStrengths?
    let accuracy: CommunityAccuracyBlock?

    enum CodingKeys: String, CodingKey {
        case author
        case isMe = "is_me"
        case status
        case reason
        case stats
        case strengths
        case accuracy
    }
}

// MARK: - 答え合わせ・分析履歴

/// 予想の結果。status = HIT / MISS / DRAW / PENDING(窓の終了待ち)/ UNAVAILABLE(価格データ準備中で判定できない)/ PREPARING(答え合わせが OFF)。
struct CommunityResultBlock: Decodable, Equatable {
    let status: String
    let message: String?
}

struct CommunityHistoryItem: Decodable, Equatable, Identifiable {
    let postId: String
    let title: String
    let postStatus: String?
    let fxPair: String?
    let eventName: String?
    let releaseDatetime: Date?
    let direction: String
    let directionLabel: String
    let windowMinutes: Int
    let predictedAt: Date
    let gradedAt: Date?
    let result: CommunityResultBlock

    var id: String { postId }

    enum CodingKeys: String, CodingKey {
        case postId = "post_id"
        case title
        case postStatus = "post_status"
        case fxPair = "fx_pair"
        case eventName = "event_name"
        case releaseDatetime = "release_datetime"
        case direction
        case directionLabel = "direction_label"
        case windowMinutes = "window_minutes"
        case predictedAt = "predicted_at"
        case gradedAt = "graded_at"
        case result
    }
}

/// GET /community/me/history の応答。
struct CommunityHistoryResponse: Decodable, Equatable {
    let status: CommunityRankingStatus
    let reason: String?
    let minGraded: Int?
    let summary: CommunityAccuracySummary?
    let items: [CommunityHistoryItem]

    enum CodingKeys: String, CodingKey {
        case status
        case reason
        case minGraded = "min_graded"
        case summary
        case items
    }
}

// MARK: - アプリの分析との比較

struct CommunityComparisonUser: Decodable, Equatable {
    let direction: String
    let directionLabel: String
    let windowMinutes: Int
    let grounds: String

    enum CodingKeys: String, CodingKey {
        case direction
        case directionLabel = "direction_label"
        case windowMinutes = "window_minutes"
        case grounds
    }
}

/// アプリの分析(ルールベース。AI ではない)。direction が null = 方向を示していない(MIXED / INSUFFICIENT)。
struct CommunityComparisonApp: Decodable, Equatable {
    let status: String
    let direction: String?
    let directionLabel: String?
    let samples: Int
    let up: Int
    let down: Int
    let flat: Int
    let windowMinutes: Int
    let grounds: String

    enum CodingKeys: String, CodingKey {
        case status
        case direction
        case directionLabel = "direction_label"
        case samples
        case up
        case down
        case flat
        case windowMinutes = "window_minutes"
        case grounds
    }
}

struct CommunityComparisonPoint: Decodable, Equatable, Identifiable {
    let key: String
    let label: String
    let user: String
    let app: String?
    /// MATCH / DIFFER / UNKNOWN
    let result: String

    var id: String { key }
}

struct CommunityComparisonPair: Decodable, Equatable {
    let id: String
    let symbol: String
}

struct CommunityComparisonEvent: Decodable, Equatable {
    let id: String
    let name: String
    let releaseDatetime: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case releaseDatetime = "release_datetime"
    }
}

/// GET /community/posts/:id/comparison の応答。status = READY / PREPARING(機能 OFF・価格データ準備中)/ NO_USER_OUTLOOK(予想の無い投稿)。
/// PREPARING・NO_USER_OUTLOOK のときは user 以降が無いことがある。
struct CommunityComparison: Decodable, Equatable {
    let status: String
    let reason: String?
    let label: String
    let note: String
    let message: String?
    let fxPair: CommunityComparisonPair?
    let event: CommunityComparisonEvent?
    let user: CommunityComparisonUser?
    let app: CommunityComparisonApp?
    /// MATCH / DIFFER / UNKNOWN
    let agreement: String?
    let points: [CommunityComparisonPoint]?
    let result: CommunityResultBlock?

    enum CodingKeys: String, CodingKey {
        case status
        case reason
        case label
        case note
        case message
        case fxPair = "fx_pair"
        case event
        case user
        case app
        case agreement
        case points
        case result
    }
}
