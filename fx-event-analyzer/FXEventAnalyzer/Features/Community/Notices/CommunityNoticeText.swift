import Foundation

/// 『みんなの分析』I3 お知らせ(s1_26)の文言テーブル。全て【仮】(ゲートと `CommunityDraftText` は I4 の方式)。
/// backend は本文を返さず notice_key だけを返すため、キー → 文言の対応はここに置く(対応表は端末側)。
/// 運営の対応の通知・異議の扱いは C-14(C1-Q7)の確定待ちのため、対応の文は `.c14`。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。理由(`post_removed.spam` の `.spam` など)の細かい文言は
/// 最終仕様の後(今は基本のキーの文言だけを出し、理由は出さない)。知らないキーは汎用の文言。
enum CommunityNoticeText {
    static let title = CommunityDraftText(text: "運営からのお知らせ", gate: .ungated)
    static let emptyTitle = CommunityDraftText(text: "お知らせはありません", gate: .ungated)
    static let unreadBadge = CommunityDraftText(text: "未読", gate: .ungated)
    static let markRead = CommunityDraftText(text: "既読にする", gate: .ungated)
    static let loadMore = CommunityDraftText(text: "さらに表示", gate: .ungated)
    static let loadMoreFailed = CommunityDraftText(text: "続きを読み込めませんでした", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)

    static let postHeld = CommunityDraftText(text: "あなたの投稿は確認中です。", gate: .c14)
    static let postHidden = CommunityDraftText(text: "あなたの投稿は非表示になりました。", gate: .c14)
    static let postRestored = CommunityDraftText(text: "あなたの投稿は再び表示されます。", gate: .c14)
    static let postRemoved = CommunityDraftText(text: "あなたの投稿は削除されました。", gate: .c14)
    static let commentHidden = CommunityDraftText(text: "あなたのコメントは非表示になりました。", gate: .c14)
    static let commentRemoved = CommunityDraftText(text: "あなたのコメントは削除されました。", gate: .c14)
    static let userWarned = CommunityDraftText(text: "ガイドラインについて、運営から注意をお知らせします。", gate: .c14)
    static let userSuspended = CommunityDraftText(text: "アカウントの利用が一時的に制限されています。", gate: .c14)
    static let userBanned = CommunityDraftText(text: "アカウントの利用が制限されています。", gate: .c14)
    /// 知らないキー用の汎用の文言。
    static let generic = CommunityDraftText(text: "運営からのお知らせがあります。", gate: .c14)

    static let errorMessage = CommunityDraftText(text: "読み込めませんでした。もう一度お試しください。", gate: .ungated)

    /// notice_key → 表示の文言(基本のキーだけで引く。知らないキーは汎用)。
    static func message(for key: CommunityNoticeKey) -> CommunityDraftText {
        switch key.base {
        case .postHeld: return postHeld
        case .postHidden: return postHidden
        case .postRestored: return postRestored
        case .postRemoved: return postRemoved
        case .commentHidden: return commentHidden
        case .commentRemoved: return commentRemoved
        case .userWarned: return userWarned
        case .userSuspended: return userSuspended
        case .userBanned: return userBanned
        case .unknown: return generic
        }
    }

    /// 失敗の分類 → 画面に出す一文(I4 の失敗の文言に委ねる)。
    static func message(for failure: CommunityModerationFailure) -> CommunityDraftText {
        CommunityModerationText.message(for: failure)
    }

    static let all: [CommunityDraftText] = [
        title, emptyTitle, unreadBadge, markRead, loadMore, loadMoreFailed, retry,
        postHeld, postHidden, postRestored, postRemoved, commentHidden, commentRemoved,
        userWarned, userSuspended, userBanned, generic, errorMessage
    ]
}
