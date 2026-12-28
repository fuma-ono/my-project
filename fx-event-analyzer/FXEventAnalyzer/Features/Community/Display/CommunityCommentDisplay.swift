import Foundation

/// コメント 1 件の表示用の値(純粋なロジック。View ではない。stages_v7 s1_05・s1_15・s1_37・s1_38)。
/// 枠だけの状態(非表示・確認中・削除済み)は本文・投稿者・理由を出さない。
struct CommunityCommentDisplay: Equatable {
    /// 枠で出すコメントの種類(nil = 本文のあるコメント)。
    enum Frame: Equatable {
        /// 非表示・確認中の制限・不明な状態(「このコメントは表示できません」)。
        case unavailable
        /// 投稿者が削除(「このコメントは削除されました」)。
        case deleted

        var text: CommunityDraftText {
            switch self {
            case .unavailable: return CommunityCommentText.frameNotice
            case .deleted: return CommunityViewText.commentFrameDeleted
            }
        }
    }

    let id: String
    let frame: Frame?
    /// 自分の確認中(HELD)のコメント。本文は出し、確認中の印を添える。
    let isOwnHeld: Bool
    let isOwn: Bool
    let authorName: String
    let avatarInitial: String
    let timeText: String
    let body: String?
    /// 通報・ブロックの対象にできる作者(他人の公開中のコメントだけ)。
    let blockableAuthorId: String?
    /// いいね・返信(サーバーが送らないときは nil。nil の項目は画面に出さない)。
    let likeCount: Int?
    let likedByMe: Bool
    let supportsLike: Bool
    let replyCount: Int?
    /// 返信のコメント(親がある)。少し右にずらして出す。
    let isReply: Bool

    init(
        item: CommunityCommentItem,
        now: Date,
        timeZone: TimeZone,
        dateFormat: String = "YYYY/MM/DD",
        timeFormat: String = "24H"
    ) {
        id = item.id
        switch item.state {
        case .published, .held:
            frame = nil
        case .deletedByAuthor:
            frame = .deleted
        case .moderated, .underReview, .unknown:
            frame = .unavailable
        }
        isOwn = item.isOwn
        isOwnHeld = item.state == .held && item.isOwn
        let name = item.author?.displayName ?? ""
        authorName = name
        avatarInitial = CommunityPostCardDisplay.initial(of: name)
        timeText = CommunityDisplayDate.relative(
            item.createdAt, now: now, timeZone: timeZone, dateFormat: dateFormat, timeFormat: timeFormat
        )
        body = item.body
        likeCount = item.likeCount.map { max(0, $0) }
        likedByMe = item.likedByMe ?? false
        supportsLike = item.supportsLike && item.state.showsBody
        replyCount = item.replyCount.map { max(0, $0) }
        isReply = item.parentCommentId != nil
        blockableAuthorId = (!item.isOwn && item.state == .published) ? item.author?.id : nil
    }
}
