import Foundation

// 『みんなの分析』Phase 1 I3(お知らせ): API の値と DTO。
// backend(routes/communityNotices.ts、domain/communityNotices.ts、schemas/communityNotices.ts)を読み取りで確認した形。
// 本文は返らない(定型文のキー notice_key だけ。文言は端末側 = CommunityNoticeText)。実 API との decode は未確認。
// ページ送りは cursor ではなく limit / offset(応答の has_more・next_offset)。
// JSONDecoder の既定(キー変換なし)に合わせ、snake_case は CodingKeys で明示する。

/// お知らせの対象の種類(`target_type`。null あり)。未知の値は `.unknown`。
enum CommunityNoticeTargetType: String, Decodable, Equatable {
    case post
    case comment
    case user
    case poll
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityNoticeTargetType(rawValue: raw) ?? .unknown
    }
}

/// 定型文のキーの「対応の種類」(基本のキー)。backend の NOTICE_BASE_KEYS と同じ並び。
/// 知らないキーは `.unknown`(端末は汎用の文言にする)。
enum CommunityNoticeBaseKey: String, CaseIterable, Equatable {
    case postHeld = "post_held"
    case postHidden = "post_hidden"
    case postRestored = "post_restored"
    case postRemoved = "post_removed"
    case commentHidden = "comment_hidden"
    case commentRemoved = "comment_removed"
    case userWarned = "user_warned"
    case userSuspended = "user_suspended"
    case userBanned = "user_banned"
    case unknown
}

/// `notice_key`。形は「対応の種類」または「対応の種類.理由」(例 `post_removed.spam`。小文字・数字・_ と . が 1 つまで)。
/// 文字列は `raw` に残し、基本のキーと理由に分けて持つ。未知のキーでも decode は失敗しない(`base == .unknown`)。
struct CommunityNoticeKey: Decodable, Equatable {
    let raw: String
    let base: CommunityNoticeBaseKey
    /// `.` の後ろ(理由)。無いとき nil。理由の文言の対応は最終仕様の後(B5 と端末で合わせる)ため、今は文言に使わない。
    let reason: String?

    init(raw: String) {
        self.raw = raw
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let baseString = parts.first.map { String($0) } ?? raw
        self.base = CommunityNoticeBaseKey(rawValue: baseString) ?? .unknown
        if parts.count > 1 {
            self.reason = String(parts[1])
        } else {
            self.reason = nil
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(raw: raw)
    }
}

/// お知らせ 1 件。`readAt` が nil なら未読。
struct CommunityNoticeItem: Decodable, Equatable, Identifiable {
    let id: String
    let noticeKey: CommunityNoticeKey
    let targetType: CommunityNoticeTargetType?
    let targetId: String?
    let createdAt: Date
    let readAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case noticeKey = "notice_key"
        case targetType = "target_type"
        case targetId = "target_id"
        case createdAt = "created_at"
        case readAt = "read_at"
    }

    var isUnread: Bool { readAt == nil }

    /// 既読にした写し(PUT の応答の read_at を反映する)。
    func withReadAt(_ date: Date) -> CommunityNoticeItem {
        CommunityNoticeItem(
            id: id, noticeKey: noticeKey, targetType: targetType, targetId: targetId, createdAt: createdAt,
            readAt: date
        )
    }
}

/// GET /community/me/notices の応答: { items, unread_count, has_more, next_offset }(新しい順)。
/// unread_count は一覧の絞り込みに関係なく本人の未読の総数。next_offset は has_more が false のとき null。
struct CommunityNoticePage: Decodable, Equatable {
    let items: [CommunityNoticeItem]
    let unreadCount: Int
    let hasMore: Bool
    let nextOffset: Int?

    enum CodingKeys: String, CodingKey {
        case items
        case unreadCount = "unread_count"
        case hasMore = "has_more"
        case nextOffset = "next_offset"
    }
}

/// PUT /community/me/notices/:id/read の応答: { id, read_at }(冪等。すでに既読なら最初の read_at のまま)。
struct CommunityNoticeReadResponse: Decodable, Equatable {
    let id: String
    let readAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case readAt = "read_at"
    }
}
