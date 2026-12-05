import Foundation

/// 『みんなの分析』I4 保存一覧(s1_08・s1_17)の文言テーブル。全て【仮】。
/// ゲート: カードの表示(予想のラベル・免責)は K4・C-3 の判断(s1_44)に影響するため、カード内の文言はここに置かない
/// (このスケルトンでは、予想の向きは API の値をそのまま出す = 最終ではない)。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。
enum CommunitySavedText {
    static let title = CommunityDraftText(text: "保存した投稿", gate: .ungated)
    static let emptyTitle = CommunityDraftText(text: "保存した投稿はありません", gate: .ungated)
    static let emptyMessage = CommunityDraftText(text: "保存した投稿はここに表示されます。", gate: .ungated)
    static let unsave = CommunityDraftText(text: "保存を外す", gate: .ungated)
    static let loadMore = CommunityDraftText(text: "さらに表示", gate: .ungated)
    static let loadMoreFailed = CommunityDraftText(text: "続きを読み込めませんでした", gate: .ungated)
    /// 非表示・削除・確認中の投稿(枠だけが返る。s1_15 と同じ扱い)。本文は出さない。
    static let frameNotice = CommunityDraftText(text: "この投稿は表示できません", gate: .c14)
    static let heldNotice = CommunityDraftText(text: "確認中の投稿です", gate: .c14)

    static let all: [CommunityDraftText] = [
        title, emptyTitle, emptyMessage, unsave, loadMore, loadMoreFailed, frameNotice, heldNotice
    ]
}
