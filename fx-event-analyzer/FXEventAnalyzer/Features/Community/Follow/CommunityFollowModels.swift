import Foundation

// 『みんなの分析』フォロー(PUT / DELETE /community/follows/:author_id)の DTO と状態。
// 形の根拠: backend routes/communityFollows.ts → { following, follower_count }。
// :author_id は投稿の author.id(community_authors.id。ブロックの user_id と同じ)。

/// PUT / DELETE の応答。
struct CommunityFollowResponse: Decodable, Equatable {
    let following: Bool
    let followerCount: Int

    enum CodingKeys: String, CodingKey {
        case following
        case followerCount = "follower_count"
    }
}

/// 1 人の作者に対するフォローの状態(画面の表示用)。
struct CommunityFollowState: Equatable {
    var following: Bool
    /// 分かるときだけ(投稿の author.follower_count か、直近の応答)。
    var followerCount: Int?

    init(following: Bool, followerCount: Int? = nil) {
        self.following = following
        self.followerCount = followerCount.map { max(0, $0) }
    }

    /// 投稿の作者の情報から。フォロー機能が OFF の backend では followed_by_me が無く、未フォロー扱い(ボタンも出さない)。
    init(author: CommunityPostAuthor) {
        self.init(following: author.followedByMe ?? false, followerCount: author.followerCount)
    }
}
