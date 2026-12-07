import Foundation

// 『みんなの分析』I2(いいね・保存の追加): API の値と DTO。
// backend の routes/communityReactions.ts の add / remove / counts を読み取りで確認した形(統合ブランチ f332ff53):
//   PUT    /community/posts/:id/like -> { liked: true,  like_count }
//   DELETE /community/posts/:id/like -> { liked: false, like_count }
//   PUT    /community/posts/:id/save -> { saved: true,  save_count }
// 保存の解除(DELETE .../save)と保存一覧は I4 の `CommunitySavedService` が持つ。ここでは持たない。
// 件数はサーバーの値(DB のカウンタ)。実 API との decode は未確認(コンパイラ無し・DEV 未接続)。

/// PUT / DELETE /community/posts/:id/like の応答。
struct CommunityReactionLikeResponse: Decodable, Equatable {
    let liked: Bool
    let likeCount: Int

    enum CodingKeys: String, CodingKey {
        case liked
        case likeCount = "like_count"
    }
}

/// PUT /community/posts/:id/save の応答(追加だけ。解除の応答は使わない)。
struct CommunityReactionSaveResponse: Decodable, Equatable {
    let saved: Bool
    let saveCount: Int

    enum CodingKeys: String, CodingKey {
        case saved
        case saveCount = "save_count"
    }
}

/// 1 件の投稿に対する、自分のいいね・保存の状態と件数(カードの表示の元)。
struct CommunityReactionState: Equatable {
    var liked: Bool
    var likeCount: Int
    var saved: Bool
    var saveCount: Int

    /// いいねだけを差し替える(件数は 0 未満にしない)。
    func settingLike(_ liked: Bool, count: Int) -> CommunityReactionState {
        CommunityReactionState(liked: liked, likeCount: max(0, count), saved: saved, saveCount: saveCount)
    }

    /// 保存だけを差し替える(件数は 0 未満にしない)。
    func settingSave(_ saved: Bool, count: Int) -> CommunityReactionState {
        CommunityReactionState(liked: liked, likeCount: likeCount, saved: saved, saveCount: max(0, count))
    }
}
