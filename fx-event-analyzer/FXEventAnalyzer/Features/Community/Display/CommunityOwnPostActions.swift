import Foundation

/// 自分の投稿の「・・・」メニューの出し分け(純粋なロジック。View ではない)。【仮】
/// - 自分の投稿(`isOwn`)で、本文を出せる状態(公開中・確認中)のときだけ編集・削除を出す。枠だけの投稿(削除済みなど)には出さない。
/// - 編集は投稿から 15 分以内だけ押せる。過ぎたら押せない表示にして理由を添える(最終の判断はサーバー)。
/// - 削除は期限なし(確認ダイアログを挟む)。
struct CommunityOwnPostActions: Equatable {
    let showsEdit: Bool
    let isEditEnabled: Bool
    let showsDelete: Bool

    init(post: CommunityPost, now: Date) {
        let eligible = post.isOwn && post.state.showsBody
        showsEdit = eligible
        showsDelete = eligible
        isEditEnabled = eligible && CommunityDisplayDate.editRemainingText(postCreatedAt: post.createdAt, now: now) != nil
    }

    var isAvailable: Bool { showsEdit || showsDelete }

    /// 編集のメニュー項目の文字(押せないときは理由つき)。
    var editTitle: String {
        isEditEnabled ? CommunityViewText.menuEdit.text : CommunityViewText.menuEditExpired.text
    }
}
