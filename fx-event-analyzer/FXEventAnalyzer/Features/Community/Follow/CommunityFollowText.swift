import Foundation

/// 『みんなの分析』フォロー・おすすめの文言テーブル。全て【仮】。方式は `CommunityReactionText` と同じ。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。失敗の一文は `CommunityReactionText.message(for:)` を使う(同じ分類)。
enum CommunityFollowText {
    static let follow = CommunityDraftText(text: "フォロー", gate: .ungated)
    static let following = CommunityDraftText(text: "フォロー中", gate: .ungated)
    static let followerCount = CommunityDraftText(text: "フォロワー", gate: .ungated)

    /// 「新着」の中の切り替え(フィルタ行の 4 つのピルには足さない)。
    static let feedLatest = CommunityDraftText(text: "新着順", gate: .ungated)
    static let feedRecommended = CommunityDraftText(text: "おすすめ", gate: .ungated)
    static let feedFollowing = CommunityDraftText(text: "フォロー中", gate: .ungated)

    static let emptyFollowingTitle = CommunityDraftText(text: "フォロー中のユーザーの投稿はまだありません", gate: .ungated)
    static let emptyFollowingMessage = CommunityDraftText(text: "気になるユーザーの投稿カードから「フォロー」すると、ここに並びます。", gate: .ungated)

    static func feedTitle(_ kind: CommunityFeedKind) -> CommunityDraftText {
        switch kind {
        case .latest: return feedLatest
        case .recommended: return feedRecommended
        case .following: return feedFollowing
        }
    }

    static func a11yFollowButton(following: Bool, name: String) -> String {
        following ? "\(name)のフォローを外す" : "\(name)をフォローする"
    }

    static func a11yFollowerCount(_ count: Int) -> String {
        "\(followerCount.text) \(count)"
    }

    static let all: [CommunityDraftText] = [
        follow, following, followerCount, feedLatest, feedRecommended, feedFollowing,
        emptyFollowingTitle, emptyFollowingMessage
    ]
}
