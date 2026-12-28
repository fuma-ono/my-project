import Foundation

// 『みんなの分析』I2(コメント): API の値と DTO。
// backend の routes/communityComments.ts と domain/communityPosts.ts の toCommunityCommentItem を読み取りで確認した形
// (統合ブランチ f332ff53)。公開・確認中のコメントは全項目、非表示・削除済み・制限中は枠(id・state・created_at)だけが返る。
// 日付は toIso(小数秒なしの Z 付き)。実 API との decode は未確認(コンパイラ無し・DEV 未接続)。
// JSONDecoder の既定(キー変換なし)に合わせ、snake_case は CodingKeys で明示する。

/// コメントの表示状態。知らない値は `.unknown`(将来の追加で壊れないように)。
enum CommunityCommentItemState: String, Decodable, Equatable {
    case published = "PUBLISHED"
    case held = "HELD"
    case moderated = "MODERATED"
    case underReview = "UNDER_REVIEW"
    case deletedByAuthor = "DELETED_BY_AUTHOR"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityCommentItemState(rawValue: raw) ?? .unknown
    }

    /// 本文を出してよい状態(枠だけの状態は false)。
    var showsBody: Bool {
        self == .published || self == .held
    }
}

/// コメントの作者の要約(backend の CommunityAuthorSummary: { id, handle, display_name })。
struct CommunityCommentAuthor: Decodable, Equatable {
    let id: String
    let handle: String?
    let displayName: String
    /// ひとこと(作者の自己紹介。api-design 32.6。無ければ nil)。
    var bio: String? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case handle
        case displayName = "display_name"
        case bio
    }
}

/// コメント 1 件。枠だけの状態では postId 以降が全て nil。
struct CommunityCommentItem: Decodable, Equatable, Identifiable {
    let id: String
    let postId: String?
    let state: CommunityCommentItemState
    let body: String?
    let author: CommunityCommentAuthor?
    let isMine: Bool?
    let createdAt: Date
    /// コメントのいいね・返信(古いサーバーには無い。無ければ画面にいいね・返信を出さない)。
    var likeCount: Int? = nil
    var likedByMe: Bool? = nil
    var replyCount: Int? = nil
    var parentCommentId: String? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case postId = "post_id"
        case state
        case body
        case author
        case isMine = "is_mine"
        case createdAt = "created_at"
        case likeCount = "like_count"
        case likedByMe = "liked_by_me"
        case replyCount = "reply_count"
        case parentCommentId = "parent_comment_id"
    }

    /// いいねの数と状態をサーバーが送ってきたか(送らない古いサーバーではいいねのボタンを出さない)。
    var supportsLike: Bool { likeCount != nil || likedByMe != nil }

    /// 自分のコメントか(枠・不明は false)。削除ボタンの出し分けに使う。
    var isOwn: Bool { isMine == true }
}

/// GET /community/posts/:id/comments の応答: { items, next_cursor }(古い順)。next_cursor が null なら最後のページ。
struct CommunityCommentPage: Decodable, Equatable {
    let items: [CommunityCommentItem]
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}

/// PUT / DELETE /community/comments/:id/like の応答: { liked, like_count }(サーバーが数えた値)。
struct CommunityCommentLikeResult: Decodable, Equatable {
    let liked: Bool
    let likeCount: Int

    enum CodingKeys: String, CodingKey {
        case liked
        case likeCount = "like_count"
    }
}

/// POST /community/posts/:id/comments の body: { body }。backend は .strict() のため、他のキーは送らない。
struct CommunityCommentCreateRequest: Encodable, Equatable {
    let body: String
    /// 返信のときだけ送る(nil のキーは送らない)。
    var parentCommentId: String? = nil

    enum CodingKeys: String, CodingKey {
        case body
        case parentCommentId = "parent_comment_id"
    }
}

/// コメント一覧の並び(`?sort=latest|popular`)。sort を送らないと古い順(サーバーの従来の並び)。
/// カーソルは並びごとに別物(並びを変えたらカーソルは捨てる)。
enum CommunityCommentSort: String, CaseIterable, Equatable {
    case latest
    case popular
}
