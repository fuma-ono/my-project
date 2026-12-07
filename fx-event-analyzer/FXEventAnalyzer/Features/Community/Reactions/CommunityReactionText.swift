import Foundation

/// 『みんなの分析』I2 いいね・保存の文言テーブル。全て【仮】。方式は I4 の `CommunityModerationText` と同じ
/// (`CommunityDraftText` の static な表。ViewModel は失敗の分類 enum だけを返し、文言はここで引く)。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。
enum CommunityReactionText {
    static let like = CommunityDraftText(text: "いいね", gate: .ungated)
    static let unlike = CommunityDraftText(text: "いいねを外す", gate: .ungated)
    static let save = CommunityDraftText(text: "保存", gate: .ungated)
    static let unsave = CommunityDraftText(text: "保存を外す", gate: .ungated)

    static let errorMessageNetwork = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください。", gate: .ungated)
    static let errorMessageLoginRequired = CommunityDraftText(text: "この操作にはログインが必要です。", gate: .c1)
    static let errorMessageForbidden = CommunityDraftText(text: "現在、この操作はできません。", gate: .c14)
    static let errorMessageNotFound = CommunityDraftText(text: "この投稿は操作できません。", gate: .c14)
    static let errorMessageRateLimited = CommunityDraftText(text: "短い時間に続けて操作されています。少し時間をおいてお試しください。", gate: .ungated)
    static let errorMessageGeneric = CommunityDraftText(text: "うまくいきませんでした。もう一度お試しください。", gate: .ungated)

    /// 失敗の分類 → 画面に出す一文。
    static func message(for failure: CommunityReactionFailure) -> CommunityDraftText {
        switch failure {
        case .network, .notConfigured:
            return errorMessageNetwork
        case .loginRequired:
            return errorMessageLoginRequired
        case .forbidden:
            return errorMessageForbidden
        case .notFound:
            return errorMessageNotFound
        case .rateLimited:
            return errorMessageRateLimited
        case .invalid, .server:
            return errorMessageGeneric
        }
    }

    static let all: [CommunityDraftText] = [
        like, unlike, save, unsave,
        errorMessageNetwork, errorMessageLoginRequired, errorMessageForbidden, errorMessageNotFound,
        errorMessageRateLimited, errorMessageGeneric
    ]
}
