import Foundation

// GET /community/me/saves の応答(B2: fx-event-analyzer-backend/src/routes/communityReactions.ts と
// domain/communityPosts.ts の toCommunityPostItem を読み取りで確認した形)。
// 公開・確認中の投稿は全項目、非表示・削除済みは枠(id・state・created_at)だけが返る。
// 価格・チャートの項目は存在しない(attachments は常に空配列。ここでは読まない)。
// 注意: B2 の応答は統合ブランチ(backend の W2)に反映済み。W7 の準備で backend の応答の形と突き合わせた(w7_prep_plan.txt)。実 API との decode は未確認のため、画面の最終仕様まで【仮】。

/// 投稿の表示状態。知らない値は `.unknown`(将来の追加で壊れないように)。
enum CommunitySavedItemState: String, Decodable, Equatable {
    case published = "PUBLISHED"
    case held = "HELD"
    case moderated = "MODERATED"
    case underReview = "UNDER_REVIEW"
    case deletedByAuthor = "DELETED_BY_AUTHOR"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunitySavedItemState(rawValue: raw) ?? .unknown
    }

    /// 本文を出してよい状態(枠だけの状態は false)。
    var showsBody: Bool {
        self == .published || self == .held
    }
}

struct CommunitySavedAuthor: Decodable, Equatable {
    let id: String
    let handle: String?
    let displayName: String
    var bio: String? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case handle
        case displayName = "display_name"
        case bio
    }
}

struct CommunitySavedFxPair: Decodable, Equatable {
    let id: String
    let symbol: String
}

struct CommunitySavedEvent: Decodable, Equatable {
    let id: String
    let name: String?
}

struct CommunitySavedPrediction: Decodable, Equatable {
    /// "UP" / "DOWN"(B2 の値のまま。表示の文言は最終仕様の後)。
    let direction: String
    let windowMinutes: Int

    enum CodingKeys: String, CodingKey {
        case direction
        case windowMinutes = "window_minutes"
    }
}

/// 保存一覧の 1 件。枠だけの状態では title 以降が全て nil。
struct CommunitySavedItem: Decodable, Equatable, Identifiable {
    let id: String
    let state: CommunitySavedItemState
    let kind: String?
    let title: String?
    let body: String?
    let author: CommunitySavedAuthor?
    let fxPair: CommunitySavedFxPair?
    let event: CommunitySavedEvent?
    let prediction: CommunitySavedPrediction?
    let likeCount: Int?
    let commentCount: Int?
    let saveCount: Int?
    let savedByMe: Bool?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case state
        case kind
        case title
        case body
        case author
        case fxPair = "fx_pair"
        case event
        case prediction
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case saveCount = "save_count"
        case savedByMe = "saved_by_me"
        case createdAt = "created_at"
    }
}

/// GET /community/me/saves の応答: { items, next_cursor }。next_cursor が null なら最後のページ。
struct CommunitySavedPage: Decodable, Equatable {
    let items: [CommunitySavedItem]
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}
