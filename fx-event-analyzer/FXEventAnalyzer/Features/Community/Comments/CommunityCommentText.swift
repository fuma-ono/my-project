import Foundation

/// 『みんなの分析』I2 コメントの文言テーブル。全て【仮】(最終の文言ではない)。
/// 方式は I4 の `CommunityModerationText` と同じ: `CommunityDraftText`(文言 + 待っているゲート)の static な表で、
/// ViewModel は失敗の分類(enum)だけを返し、文言はここで引く(View に直書きしない)。
/// ゲートの型 `CommunityTextGate` は I4 の定義を使う(新しいゲートは足さない)。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。失敗の理由の詳細(どの語に当たったか等)は出さない。
enum CommunityCommentText {
    // MARK: 一覧・入力

    static let title = CommunityDraftText(text: "コメント", gate: .ungated)
    static let emptyTitle = CommunityDraftText(text: "コメントはまだありません", gate: .ungated)
    static let inputPlaceholder = CommunityDraftText(text: "コメントを入力…", gate: .ungated)
    static let send = CommunityDraftText(text: "送信", gate: .ungated)
    static let sending = CommunityDraftText(text: "送信しています...", gate: .ungated)
    static let delete = CommunityDraftText(text: "削除", gate: .ungated)
    static let deleteConfirmTitle = CommunityDraftText(text: "このコメントを削除しますか?", gate: .ungated)
    static let loadMore = CommunityDraftText(text: "さらに表示", gate: .ungated)
    static let loadMoreFailed = CommunityDraftText(text: "続きを読み込めませんでした", gate: .ungated)
    static let errorTitle = CommunityDraftText(text: "読み込めませんでした", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)
    static let loading = CommunityDraftText(text: "読み込み中...", gate: .ungated)

    // MARK: 返信(1 階層)

    static func showReplies(count: Int) -> String { "返信 \(count)件を表示" }
    static let hideReplies = CommunityDraftText(text: "返信を閉じる", gate: .ungated)
    static let loadMoreReplies = CommunityDraftText(text: "さらに返信を表示", gate: .ungated)
    static let repliesLoadFailed = CommunityDraftText(text: "返信を読み込めませんでした", gate: .ungated)

    // MARK: 枠・確認中(s1_15 と同じ扱い。本文は出さない)

    static let frameNotice = CommunityDraftText(text: "このコメントは表示できません", gate: .c14)
    static let heldNotice = CommunityDraftText(text: "確認中のコメントです", gate: .c14)
    /// 送信の結果が 202(確認中)だったとき。
    static let submittedHeld = CommunityDraftText(text: "コメントを受け付けました。確認ができるまで、ほかの人には表示されません。", gate: .c13)

    // MARK: 入力の検証

    static let validationEmpty = CommunityDraftText(text: "コメントを入力してください", gate: .ungated)
    static let validationTooLong = CommunityDraftText(text: "コメントは200文字以内で入力してください", gate: .ungated)

    // MARK: 失敗(理由の詳細は出さない)

    static let errorMessageNetwork = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください。", gate: .ungated)
    static let errorMessageLoginRequired = CommunityDraftText(text: "この操作にはログインが必要です。", gate: .c1)
    static let errorMessageForbidden = CommunityDraftText(text: "現在、この操作はできません。", gate: .c14)
    static let errorMessageTermsNotAccepted = CommunityDraftText(text: "コメントするには、最新の規約への同意が必要です。", gate: .a5)
    static let errorMessageNotInvited = CommunityDraftText(text: "現在、コメントは招待されたユーザーのみご利用いただけます。", gate: .c14)
    static let errorMessageWritesPaused = CommunityDraftText(text: "現在、コメントの受け付けを一時的に止めています。", gate: .c14)
    static let errorMessageNotFound = CommunityDraftText(text: "対象が見つかりませんでした。", gate: .ungated)
    static let errorMessageCooldown = CommunityDraftText(text: "続けてコメントしています。少し時間をおいてお試しください。", gate: .ungated)
    static let errorMessageDailyLimit = CommunityDraftText(text: "本日のコメントの上限に達しました。明日またお試しください。", gate: .ungated)
    static let errorMessageRateLimited = CommunityDraftText(text: "短い時間に続けて操作されています。少し時間をおいてお試しください。", gate: .ungated)
    static let errorMessageFilterRejected = CommunityDraftText(text: "この内容は投稿できません。内容をご確認ください。", gate: .c14)
    static let errorMessageFilterUnavailable = CommunityDraftText(text: "現在、コメントを受け付けられません。時間をおいてお試しください。", gate: .ungated)
    static let errorMessageInvalidParent = CommunityDraftText(text: "返信先のコメントが見つからないため、返信できません。", gate: .ungated)
    static let errorMessageParentIsReply = CommunityDraftText(text: "返信には返信できません。元のコメントに返信してください。", gate: .ungated)
    static let errorMessageLikesDisabled = CommunityDraftText(text: "現在、コメントへのいいねはできません。", gate: .ungated)
    static let errorMessageGeneric = CommunityDraftText(text: "うまくいきませんでした。もう一度お試しください。", gate: .ungated)

    /// 入力の検証の結果 → 画面に出す一文(有効なときは nil)。
    static func message(for validation: CommunityCommentValidation) -> CommunityDraftText? {
        switch validation {
        case .valid: return nil
        case .empty: return validationEmpty
        case .tooLong: return validationTooLong
        }
    }

    /// 失敗の分類 → 画面に出す一文。
    static func message(for failure: CommunityCommentFailure) -> CommunityDraftText {
        switch failure {
        case .network, .notConfigured:
            return errorMessageNetwork
        case .loginRequired:
            return errorMessageLoginRequired
        case .termsNotAccepted:
            return errorMessageTermsNotAccepted
        case .notInvited:
            return errorMessageNotInvited
        case .writesPaused, .writeModeUnavailable:
            return errorMessageWritesPaused
        case .accountRestricted, .forbidden:
            return errorMessageForbidden
        case .notFound:
            return errorMessageNotFound
        case .cooldown:
            return errorMessageCooldown
        case .dailyLimit:
            return errorMessageDailyLimit
        case .minuteLimit, .rateLimited:
            return errorMessageRateLimited
        case .filterRejected:
            return errorMessageFilterRejected
        case .filterUnavailable:
            return errorMessageFilterUnavailable
        case .invalidParent:
            return errorMessageInvalidParent
        case .parentIsReply:
            return errorMessageParentIsReply
        case .commentLikesDisabled:
            return errorMessageLikesDisabled
        case .invalid, .conflict, .server, .sortDisabled:
            return errorMessageGeneric
        }
    }

    /// 全文言(テストで「予告の語を含まない」などを確かめる)。
    static let all: [CommunityDraftText] = [
        title, emptyTitle, inputPlaceholder, send, sending, delete, deleteConfirmTitle, loadMore, loadMoreFailed,
        errorTitle, retry, loading,
        frameNotice, heldNotice, submittedHeld,
        validationEmpty, validationTooLong,
        errorMessageNetwork, errorMessageLoginRequired, errorMessageForbidden, errorMessageTermsNotAccepted,
        errorMessageNotInvited, errorMessageWritesPaused, errorMessageNotFound, errorMessageCooldown,
        errorMessageDailyLimit, errorMessageRateLimited, errorMessageFilterRejected, errorMessageFilterUnavailable,
        errorMessageInvalidParent, errorMessageParentIsReply, errorMessageLikesDisabled,
        hideReplies, loadMoreReplies, repliesLoadFailed,
        errorMessageGeneric
    ]
}
