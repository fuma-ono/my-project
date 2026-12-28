import Foundation

/// 『みんなの分析』ヘッダー(ベル・自分のアバター)とマイメニューの文言表(【仮】。見た目を差し替えやすいよう集約)。
enum CommunityHeaderText {
    static let bellLabel = CommunityDraftText(text: "お知らせ", gate: .ungated)
    static let bellLabelUnread = CommunityDraftText(text: "お知らせ(未読あり)", gate: .ungated)
    static let avatarLabel = CommunityDraftText(text: "マイメニュー", gate: .ungated)

    static let myMenuTitle = CommunityDraftText(text: "マイメニュー", gate: .ungated)
    static let savedPosts = CommunityDraftText(text: "保存した投稿", gate: .ungated)
    static let ranking = CommunityDraftText(text: "ランキング", gate: .ungated)
    static let history = CommunityDraftText(text: "分析履歴", gate: .ungated)
    static let blockedUsers = CommunityDraftText(text: "ブロックしたユーザー", gate: .ungated)
    static let displayName = CommunityDraftText(text: "表示名の変更", gate: .ungated)
    static let notices = CommunityDraftText(text: "運営からのお知らせ", gate: .ungated)
    static let withdrawal = CommunityDraftText(text: "退会", gate: .ungated)
    static let withdrawalUnavailable = CommunityDraftText(text: "この機能は準備中です", gate: .ungated)
}

/// ヘッダーの表示用の値(純粋なロジック)。
enum CommunityHeaderDisplay {
    /// ベルの未読の点を出すか(未読が 1 件以上)。
    static func showsUnreadDot(unreadCount: Int) -> Bool {
        unreadCount > 0
    }

    static func bellAccessibilityLabel(unreadCount: Int) -> String {
        showsUnreadDot(unreadCount: unreadCount)
            ? CommunityHeaderText.bellLabelUnread.text
            : CommunityHeaderText.bellLabel.text
    }
}

/// マイメニューの行(並びは表のとおり。退会はフラグが ON のときだけ入る)。
enum CommunityMyMenuRow: Equatable {
    case savedPosts
    /// ランキング(人気・継続投稿・分析精度)。
    case ranking
    /// 分析履歴。
    case history
    case blockedUsers
    case displayName
    case withdrawal

    static func rows(flags: CommunityFeatureFlags) -> [CommunityMyMenuRow] {
        var result: [CommunityMyMenuRow] = [.savedPosts, .ranking, .history, .blockedUsers, .displayName]
        if flags.showsWithdrawalEntry {
            result.append(.withdrawal)
        }
        return result
    }
}

/// ヘッダーから開く画面。
enum CommunityHeaderRoute: Hashable {
    case notices
    case myMenu
}

/// みんなの分析のハブ(フィード)の「ランキング ›」「分析履歴 ›」から開く画面。
enum CommunityHubLink: Hashable {
    case ranking
    case history
}
