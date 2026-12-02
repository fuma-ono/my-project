import Foundation

/// 文言が待っているゲート(owner・法務の確定)。確定したら `ungated` に替えるか、文言を差し替える。
/// - k6: K6 通報の運用(通報結果を通知するか。既定は通知しない)
/// - c13: C-13(C8-Q2 時間の約束。「確認します」の書き方)
/// - c14: C-14(C1-Q7 通知・異議)
/// - c1: C-1(規約・ガイドラインの同意)
/// - a5: A5(初回同意の方式)
/// - ungated: 画面の構造を示すだけの語(ボタン名など)。最終の文言では差し替わりうるが、ゲートは無い。
enum CommunityTextGate: String, Equatable {
    case k6 = "K6"
    case c13 = "C-13"
    case c14 = "C-14"
    case c1 = "C-1"
    case a5 = "A5"
    case ungated = "none"
}

/// 【仮】の文言 1 件。どのゲートを待っているかを持つ(文字列の一覧は各 Text 型の `all`)。
struct CommunityDraftText: Equatable {
    let text: String
    let gate: CommunityTextGate
}

/// 『みんなの分析』I4(通報・ブロック・ブロック一覧)の文言テーブル。全て【仮】(stages_v7 s1_12・s1_13・s1_14・
/// s1_16〜s1_19・s1_22・s1_23 の文言を写したもの。最終の文言ではない)。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。ブロックの文に「検索」の語を使わない(X7)。
/// 文言は View に直書きせず、ここに集める。
enum CommunityModerationText {
    // MARK: 通報シート(s1_12)

    static let reportTitle = CommunityDraftText(text: "この投稿を通報する", gate: .c13)
    static let reportPrompt = CommunityDraftText(text: "理由を選んでください(運営が確認します)", gate: .c13)
    static let reasonSpam = CommunityDraftText(text: "スパム・宣伝", gate: .k6)
    static let reasonHarassment = CommunityDraftText(text: "誹謗中傷・嫌がらせ", gate: .k6)
    static let reasonSolicitationFraud = CommunityDraftText(text: "投資の勧誘・詐欺の疑い", gate: .k6)
    static let reasonPersonalInfo = CommunityDraftText(text: "個人情報の掲載", gate: .k6)
    static let reasonInappropriate = CommunityDraftText(text: "不適切な内容", gate: .k6)
    static let reasonOther = CommunityDraftText(text: "その他", gate: .k6)
    static let reportFootnote = CommunityDraftText(
        text: "通報した人は相手に知らされません。通報の結果は個別にはお知らせしません。",
        gate: .k6
    )
    static let reportSubmit = CommunityDraftText(text: "通報する", gate: .ungated)
    static let reportCancel = CommunityDraftText(text: "キャンセル", gate: .ungated)
    static let reportSubmitting = CommunityDraftText(text: "送信しています...", gate: .ungated)
    static let reportDone = CommunityDraftText(text: "通報を受け付けました", gate: .c13)
    static let reportDuplicate = CommunityDraftText(text: "この投稿はすでに通報済みです", gate: .k6)
    static let close = CommunityDraftText(text: "閉じる", gate: .ungated)

    // MARK: ブロック確認(s1_13)

    static let blockTitle = CommunityDraftText(text: "このユーザーをブロックしますか?", gate: .c14)
    static let blockEffect = CommunityDraftText(text: "このユーザーの投稿・コメントが表示されなくなります。", gate: .c14)
    static let blockNotNotified = CommunityDraftText(text: "ブロックは相手に知らされません。", gate: .c14)
    static let blockUndoHint = CommunityDraftText(text: "「ブロックしたユーザー」からいつでも解除できます。", gate: .c14)
    static let blockConfirm = CommunityDraftText(text: "ブロックする", gate: .ungated)
    static let blockCancel = CommunityDraftText(text: "キャンセル", gate: .ungated)
    static let blockBlocking = CommunityDraftText(text: "ブロックしています...", gate: .ungated)
    static let blockDone = CommunityDraftText(text: "ブロックしました", gate: .c14)

    // MARK: ブロックしたユーザー(s1_14・s1_17)

    static let blockedListTitle = CommunityDraftText(text: "ブロックしたユーザー", gate: .ungated)
    static let blockedListEmptyTitle = CommunityDraftText(text: "ブロックしているユーザーはいません", gate: .ungated)
    static let blockedListEmptyMessage = CommunityDraftText(text: "ブロックしたユーザーはここに表示されます。", gate: .ungated)
    static let unblock = CommunityDraftText(text: "ブロック解除", gate: .ungated)
    static let unblockHint = CommunityDraftText(text: "解除すると、そのユーザーの投稿がまた表示されます。", gate: .c14)

    // MARK: 失敗(s1_18・s1_19・s1_22・s1_23。理由の詳細は出さない)

    static let errorTitle = CommunityDraftText(text: "読み込めませんでした", gate: .ungated)
    static let errorMessageNetwork = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください。", gate: .ungated)
    static let errorMessageLoginRequired = CommunityDraftText(text: "この操作にはログインが必要です。", gate: .c1)
    static let errorMessageForbidden = CommunityDraftText(text: "現在、この操作はできません。", gate: .c14)
    static let errorMessageNotFound = CommunityDraftText(text: "対象が見つかりませんでした。", gate: .ungated)
    static let errorMessageRateLimited = CommunityDraftText(text: "短い時間に続けて操作されています。少し時間をおいてお試しください。", gate: .ungated)
    static let errorMessageGeneric = CommunityDraftText(text: "うまくいきませんでした。もう一度お試しください。", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)
    static let loading = CommunityDraftText(text: "読み込み中...", gate: .ungated)

    /// 通報シートの理由 → 表示の文言。
    static func reasonLabel(_ reason: CommunityReportReason) -> CommunityDraftText {
        switch reason {
        case .spam: return reasonSpam
        case .harassment: return reasonHarassment
        case .solicitationFraud: return reasonSolicitationFraud
        case .personalInfo: return reasonPersonalInfo
        case .inappropriate: return reasonInappropriate
        case .other: return reasonOther
        }
    }

    /// 失敗の分類 → 画面に出す一文(理由の詳細・運営の判断の中身は出さない)。
    static func message(for failure: CommunityModerationFailure) -> CommunityDraftText {
        switch failure {
        case .network, .notConfigured:
            return errorMessageNetwork
        case .loginRequired:
            return errorMessageLoginRequired
        case .accountRestricted, .notInvited, .termsNotAccepted, .forbidden, .writesPaused, .writeModeUnavailable:
            return errorMessageForbidden
        case .notFound:
            return errorMessageNotFound
        case .rateLimited:
            return errorMessageRateLimited
        case .conflict, .invalid, .predictionRejected, .server:
            return errorMessageGeneric
        }
    }

    /// 全文言(テストで「予告の語を含まない」「ブロックの文に検索を含まない」などを確かめる)。
    static let all: [CommunityDraftText] = [
        reportTitle, reportPrompt,
        reasonSpam, reasonHarassment, reasonSolicitationFraud, reasonPersonalInfo, reasonInappropriate, reasonOther,
        reportFootnote, reportSubmit, reportCancel, reportSubmitting, reportDone, reportDuplicate, close,
        blockTitle, blockEffect, blockNotNotified, blockUndoHint, blockConfirm, blockCancel, blockBlocking, blockDone,
        blockedListTitle, blockedListEmptyTitle, blockedListEmptyMessage, unblock, unblockHint,
        errorTitle, errorMessageNetwork, errorMessageLoginRequired, errorMessageForbidden, errorMessageNotFound,
        errorMessageRateLimited, errorMessageGeneric, retry, loading
    ]

    /// ブロックの確認・解除の文(「検索」の語を使わない = X7 の確認対象)。
    static let blockTexts: [CommunityDraftText] = [
        blockTitle, blockEffect, blockNotNotified, blockUndoHint, blockConfirm, blockCancel, blockBlocking, blockDone,
        blockedListEmptyTitle, blockedListEmptyMessage, unblock, unblockHint
    ]
}
