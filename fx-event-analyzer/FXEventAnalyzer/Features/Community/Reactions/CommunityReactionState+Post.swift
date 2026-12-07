import Foundation

/// 『みんなの分析』穴 4: 投稿(`CommunityPost`)からいいね・保存の初期状態を作る橋渡し。
/// `CommunityReactionModels.swift`(I2)を変えないよう、extension を別ファイルに置く。
/// 件数と自分の状態は Optional(枠だけの投稿では nil)なので、nil は「付いていない・0 件」として扱う。
extension CommunityReactionState {
    init(from post: CommunityPost) {
        self.init(
            liked: post.likedByMe ?? false,
            likeCount: max(0, post.likeCount ?? 0),
            saved: post.savedByMe ?? false,
            saveCount: max(0, post.saveCount ?? 0)
        )
    }
}
