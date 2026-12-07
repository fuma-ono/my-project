import Foundation

/// 『みんなの分析』I1(フィード・投稿の作成・編集・削除)の文言テーブル。全て【仮】(画面の最終文言は未確定。法務確認待ちを含む)。
/// `CommunityDraftText`・`CommunityTextGate` は I4 の定義(CommunityModerationText.swift)をそのまま使う。
/// ViewModel は文言を持たず、失敗の分類(`CommunityPostsFailure`)・入力の不備(`CommunityComposerIssue`)などのキーだけを返す。
/// 画面はキーをこのテーブルで文言にする。
/// ゲートの考え方(I4 に合わせる): 規約・同意に触れる文は c1、通知・異議・運営の判断に触れる文は c14、ボタン名など構造だけの語は ungated。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。投稿の内容に踏み込む助言・保証の語は使わない。
enum CommunityFeedText {
    // MARK: フィード

    static let feedTitle = CommunityDraftText(text: "みんなの分析", gate: .ungated)
    static let emptyTitle = CommunityDraftText(text: "投稿はまだありません", gate: .ungated)
    static let emptyFilteredMessage = CommunityDraftText(text: "条件に合う投稿はありません。条件を変えてみてください。", gate: .ungated)
    static let filterAll = CommunityDraftText(text: "すべて", gate: .ungated)
    static let filterPair = CommunityDraftText(text: "通貨ペア", gate: .ungated)
    static let filterEvent = CommunityDraftText(text: "イベント", gate: .ungated)
    static let filterKind = CommunityDraftText(text: "種類", gate: .ungated)
    static let kindAnalysis = CommunityDraftText(text: "分析", gate: .ungated)
    static let loadMore = CommunityDraftText(text: "さらに表示", gate: .ungated)
    static let loadMoreFailed = CommunityDraftText(text: "続きを読み込めませんでした", gate: .ungated)
    static let reload = CommunityDraftText(text: "再読み込み", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)
    static let loading = CommunityDraftText(text: "読み込み中...", gate: .ungated)
    /// 非表示・削除・確認中の枠(本文は出さない。s1_15 と同じ扱い)。
    static let frameNotice = CommunityDraftText(text: "この投稿は表示できません", gate: .c14)

    // MARK: 作成・編集

    static let composeTitle = CommunityDraftText(text: "投稿する", gate: .ungated)
    static let editTitle = CommunityDraftText(text: "投稿を編集", gate: .ungated)
    static let fieldTitle = CommunityDraftText(text: "タイトル", gate: .ungated)
    static let fieldBody = CommunityDraftText(text: "本文", gate: .ungated)
    static let submit = CommunityDraftText(text: "投稿する", gate: .ungated)
    static let submitting = CommunityDraftText(text: "送信しています...", gate: .ungated)
    static let save = CommunityDraftText(text: "保存する", gate: .ungated)
    static let cancel = CommunityDraftText(text: "キャンセル", gate: .ungated)
    static let published = CommunityDraftText(text: "投稿しました", gate: .ungated)
    static let edited = CommunityDraftText(text: "更新しました", gate: .ungated)
    /// 202(確認中)。公開の時期・結果の通知には触れない。
    static let held = CommunityDraftText(text: "投稿を受け付けました。確認ののち公開されます。", gate: .c14)
    static let editHint = CommunityDraftText(text: "編集できるのは投稿から 15 分以内です。", gate: .c13)
    static let titleEmpty = CommunityDraftText(text: "タイトルを入力してください", gate: .ungated)
    static let bodyEmpty = CommunityDraftText(text: "本文を入力してください", gate: .ungated)

    // MARK: 削除

    static let delete = CommunityDraftText(text: "削除", gate: .ungated)
    static let deleteConfirmTitle = CommunityDraftText(text: "この投稿を削除しますか?", gate: .ungated)
    static let deleteConfirm = CommunityDraftText(text: "削除する", gate: .ungated)
    static let deleted = CommunityDraftText(text: "削除しました", gate: .ungated)

    // MARK: 失敗(理由の詳細・運営の判断の中身は出さない)

    static let errorTitle = CommunityDraftText(text: "読み込めませんでした", gate: .ungated)
    static let errorNetwork = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください。", gate: .ungated)
    static let errorLoginRequired = CommunityDraftText(text: "この操作にはログインが必要です。", gate: .c1)
    static let errorTermsNotAccepted = CommunityDraftText(text: "投稿の前に、規約への同意が必要です。", gate: .c1)
    static let errorAccountRestricted = CommunityDraftText(text: "現在、このアカウントでは投稿できません。", gate: .c14)
    static let errorNotInvited = CommunityDraftText(text: "現在、投稿は招待を受けた方のみ可能です。", gate: .a5)
    static let errorForbidden = CommunityDraftText(text: "現在、この操作はできません。", gate: .c14)
    static let errorWritesPaused = CommunityDraftText(text: "現在、投稿を受け付けていません。", gate: .ungated)
    static let errorCooldown = CommunityDraftText(text: "続けて投稿できません。少し時間をおいてお試しください。", gate: .ungated)
    static let errorDailyLimit = CommunityDraftText(text: "本日の投稿数の上限に達しました。", gate: .ungated)
    static let errorRateLimited = CommunityDraftText(text: "短い時間に続けて操作されています。少し時間をおいてお試しください。", gate: .ungated)
    static let errorFilterContact = CommunityDraftText(text: "連絡先を含む内容は投稿できません。", gate: .c1)
    static let errorFilterUrl = CommunityDraftText(text: "リンクを含む内容は投稿できません。", gate: .c1)
    static let errorFilterContent = CommunityDraftText(text: "この内容は投稿できません。表現を見直してください。", gate: .c1)
    static let errorFilterDuplicate = CommunityDraftText(text: "同じ内容の投稿はできません。", gate: .c1)
    static let errorFilterUnavailable = CommunityDraftText(text: "現在、投稿できません。時間をおいてお試しください。", gate: .ungated)
    static let errorEditWindowExpired = CommunityDraftText(text: "編集できる時間を過ぎました。", gate: .c13)
    static let errorPostNotEditable = CommunityDraftText(text: "この投稿は編集できません。", gate: .ungated)
    static let errorTargetNotFound = CommunityDraftText(text: "選んだ項目が見つかりませんでした。", gate: .ungated)
    static let errorNotFound = CommunityDraftText(text: "対象が見つかりませんでした。", gate: .ungated)
    static let errorGeneric = CommunityDraftText(text: "うまくいきませんでした。もう一度お試しください。", gate: .ungated)

    /// 入力の不備 → 文言。文字数の超過は「n / 上限」の数字を画面が添える(counter)。
    static func message(for issue: CommunityComposerIssue) -> CommunityDraftText {
        switch issue {
        case .titleEmpty: return titleEmpty
        case .bodyEmpty: return bodyEmpty
        case .titleTooLong: return CommunityDraftText(text: "タイトルは \(CommunityComposerLimits.titleMaxLength) 文字以内で入力してください", gate: .ungated)
        case .bodyTooLong: return CommunityDraftText(text: "本文は \(CommunityComposerLimits.bodyMaxLength) 文字以内で入力してください", gate: .ungated)
        }
    }

    /// 「9 / 40」。
    static func counter(count: Int, max: Int) -> String {
        "\(count) / \(max)"
    }

    /// 失敗の分類 → 画面に出す一文。
    static func message(for failure: CommunityPostsFailure) -> CommunityDraftText {
        switch failure {
        case .network, .notConfigured:
            return errorNetwork
        case .loginRequired:
            return errorLoginRequired
        case .termsNotAccepted:
            return errorTermsNotAccepted
        case .accountRestricted:
            return errorAccountRestricted
        case .notInvited:
            return errorNotInvited
        case .forbidden:
            return errorForbidden
        case .writesPaused, .writeModeUnavailable:
            return errorWritesPaused
        case .cooldown:
            return errorCooldown
        case .dailyLimit:
            return errorDailyLimit
        case .rateLimited:
            return errorRateLimited
        case .filterRejected(let reason):
            switch reason {
            case .contact: return errorFilterContact
            case .url: return errorFilterUrl
            case .duplicate: return errorFilterDuplicate
            case .ngWord, .assertion, .other: return errorFilterContent
            }
        case .filterUnavailable:
            return errorFilterUnavailable
        case .editWindowExpired:
            return errorEditWindowExpired
        case .postNotEditable:
            return errorPostNotEditable
        case .pairNotFound, .eventNotFound:
            return errorTargetNotFound
        case .notFound:
            return errorNotFound
        case .predictionsDisabled, .predictionRejected, .conflict, .invalid, .server:
            return errorGeneric
        }
    }

    /// 全文言(テストで「予告の語を含まない」などを確かめる)。
    static let all: [CommunityDraftText] = [
        feedTitle, emptyTitle, emptyFilteredMessage, filterAll, filterPair, filterEvent, filterKind, kindAnalysis,
        loadMore, loadMoreFailed, reload, retry, loading, frameNotice,
        composeTitle, editTitle, fieldTitle, fieldBody, submit, submitting, save, cancel, published, edited, held,
        editHint, titleEmpty, bodyEmpty,
        delete, deleteConfirmTitle, deleteConfirm, deleted,
        errorTitle, errorNetwork, errorLoginRequired, errorTermsNotAccepted, errorAccountRestricted, errorNotInvited,
        errorForbidden, errorWritesPaused, errorCooldown, errorDailyLimit, errorRateLimited, errorFilterContact,
        errorFilterUrl, errorFilterContent, errorFilterDuplicate, errorFilterUnavailable, errorEditWindowExpired,
        errorPostNotEditable, errorTargetNotFound, errorNotFound, errorGeneric
    ]
}
