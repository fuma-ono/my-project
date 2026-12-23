import Foundation

/// 『みんなの分析』投稿の流れ(同意 → 表示名 → 作成 → 投稿。2 巡目)の文言テーブル。全て【仮】(最終の文言・法務の確認は未了)。
/// 方式は既存の Text 表と同じ(`CommunityDraftText` = 文言 + 待っているゲート)。画面は直書きせず、ここから引く。
/// 投稿・編集・削除の失敗の文言は既存の `CommunityFeedText.message(for:)` を使い、ここには足りない分だけを置く。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。投資の助言・保証の語は使わない。
enum CommunityPostFlowText {
    // MARK: 共通

    static let checkingCaption = CommunityDraftText(text: "確認しています...", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)
    static let close = CommunityDraftText(text: "閉じる", gate: .ungated)
    static let ok = CommunityDraftText(text: "OK", gate: .ungated)
    static let dialogTitle = CommunityDraftText(text: "投稿できませんでした", gate: .ungated)
    static let checkFailed = CommunityDraftText(text: "状態を確認できませんでした。もう一度お試しください。", gate: .ungated)

    // MARK: 1. ガイドラインと規約への同意(s1_20 の方式。最終は法務確認のあと)

    static let consentTitle = CommunityDraftText(text: "投稿の前に", gate: .c1)
    static let consentLead = CommunityDraftText(text: "みんなの分析に投稿するには、次の内容への同意が必要です。", gate: .c1)
    static let guidelineHeading = CommunityDraftText(text: "投稿のガイドライン(要約)", gate: .c1)
    static let guidelineItems: [CommunityDraftText] = [
        CommunityDraftText(text: "ご自身の見通しや考えを、根拠とともに書いてください。", gate: .c1),
        CommunityDraftText(text: "連絡先・外部リンク・勧誘や宣伝は書かないでください。", gate: .c1),
        CommunityDraftText(text: "他の人を傷つける表現や、断定的に利益を約束する表現は避けてください。", gate: .c1),
        CommunityDraftText(text: "投稿の内容は、投資の助言ではなく、個人の見解として扱われます。", gate: .c1)
    ]
    static let termsLink = CommunityDraftText(text: "利用規約を読む", gate: .c1)
    static let privacyLink = CommunityDraftText(text: "プライバシーポリシーを読む", gate: .c1)
    static let agree = CommunityDraftText(text: "同意して投稿する", gate: .c1)
    static let agreeReconsent = CommunityDraftText(text: "同意する", gate: .c1)
    static let consentCheckbox = CommunityDraftText(text: "上記に同意します", gate: .c1)
    static let agreeing = CommunityDraftText(text: "送信しています...", gate: .ungated)
    static let decline = CommunityDraftText(text: "キャンセル", gate: .c1)
    static let declineNote = CommunityDraftText(text: "同意しない場合も、投稿の閲覧はご利用いただけます。", gate: .c1)
    static let reconsentLead = CommunityDraftText(text: "規約が更新されました。投稿を続けるには、あらためての同意が必要です。", gate: .c1)

    // MARK: 2. 表示名

    static let nameTitle = CommunityDraftText(text: "表示名の設定", gate: .ungated)
    static let nameLead = CommunityDraftText(text: "投稿に表示される名前です。あとから変更できます。", gate: .ungated)
    static let nameSave = CommunityDraftText(text: "保存して続ける", gate: .ungated)
    static let nameSaving = CommunityDraftText(text: "保存しています...", gate: .ungated)
    static let nameKeepCurrent = CommunityDraftText(text: "自動の名前のままにする", gate: .ungated)
    static let nameConsentNote = CommunityDraftText(text: "保存すると、先ほどの同意が記録されます。", gate: .c1)

    // MARK: 3. 作成

    static let composeTitle = CommunityDraftText(text: "分析を投稿する", gate: .ungated)
    static let titlePlaceholder = CommunityDraftText(text: "タイトル(40 文字まで)", gate: .ungated)
    static let bodyPlaceholder = CommunityDraftText(text: "あなたの分析を書いてください(400 文字まで)", gate: .ungated)
    static let tagsHeading = CommunityDraftText(text: "タグ(任意)", gate: .ungated)
    static let pairLabel = CommunityDraftText(text: "通貨ペア (任意)", gate: .ungated)
    static let eventLabel = CommunityDraftText(text: "イベント (任意)", gate: .ungated)
    static let tagNone = CommunityDraftText(text: "選択しない", gate: .ungated)
    /// 作成画面(新デザイン)の入力欄の案内。編集画面は従来の `titlePlaceholder` / `bodyPlaceholder` のまま。
    static let composeTitlePlaceholder = CommunityDraftText(text: "タイトルを入力してください", gate: .ungated)
    static let composeBodyPlaceholder = CommunityDraftText(text: "あなたの分析を書いてください(400文字まで)", gate: .ungated)
    static let pairOther = CommunityDraftText(text: "その他", gate: .ungated)
    static let pairOtherEmpty = CommunityDraftText(text: "選べる候補がありません", gate: .ungated)
    static let helpButtonLabel = CommunityDraftText(text: "投稿のガイドライン", gate: .ungated)
    static let tagsLoading = CommunityDraftText(text: "候補を読み込んでいます...", gate: .ungated)
    static let tagsLoadFailed = CommunityDraftText(text: "候補を読み込めませんでした。タグなしでも投稿できます。", gate: .ungated)
    static let tagsEmpty = CommunityDraftText(text: "選べる候補がありません", gate: .ungated)
    /// 予想の入力欄(フラグ ON のときだけ出る枠)。第 1 版は OFF のため出ない。
    /// 作成画面の注意の枠。文言は同意画面の要約(既存・法務確認前)の最後の項目と同じ。
    static var composeNotice: String { guidelineItems[guidelineItems.count - 1].text }
    static let predictionSlot = CommunityDraftText(text: "予想の入力", gate: .ungated)
    static let publishedTitle = CommunityDraftText(text: "投稿しました", gate: .ungated)
    static let heldTitle = CommunityDraftText(text: "投稿を受け付けました", gate: .c14)
    static let consentRequiredButton = CommunityDraftText(text: "規約を確認する", gate: .c1)

    /// 連続投稿の待ち時間(目安。判断はサーバー)。
    static func cooldownRemaining(seconds: Int) -> CommunityDraftText {
        CommunityDraftText(text: "あと約 \(seconds) 秒たってから、もう一度お試しください。", gate: .ungated)
    }

    // MARK: 編集・削除

    static let editWindowNote = CommunityDraftText(text: "編集できるのは投稿から \(CommunityComposerLimits.editWindowMinutes) 分以内です。", gate: .c13)
    static let deleteNote = CommunityDraftText(text: "削除した投稿は元に戻せません。", gate: .ungated)

    // MARK: コメント入力

    static let commentPosted = CommunityDraftText(text: "コメントを投稿しました", gate: .ungated)

    // MARK: 規約の同意の失敗(CommunityTermsFailure → 文言)

    static let termsErrorNetwork = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください。", gate: .ungated)
    static let termsErrorLogin = CommunityDraftText(text: "この操作にはログインが必要です。", gate: .c1)
    static let termsErrorMismatch = CommunityDraftText(text: "規約が更新されました。内容をご確認のうえ、あらためて同意してください。", gate: .c1)
    static let termsErrorUnknownVersion = CommunityDraftText(text: "同意を記録できませんでした。時間をおいてお試しください。", gate: .c1)
    static let termsErrorForbidden = CommunityDraftText(text: "現在、同意の操作はできません。", gate: .c14)
    static let termsErrorRateLimited = CommunityDraftText(text: "短い時間に続けて操作されています。少し時間をおいてお試しください。", gate: .ungated)
    static let termsErrorGeneric = CommunityDraftText(text: "うまくいきませんでした。もう一度お試しください。", gate: .ungated)

    static func message(for failure: CommunityTermsFailure) -> CommunityDraftText {
        switch failure {
        case .network, .notConfigured:
            return termsErrorNetwork
        case .loginRequired:
            return termsErrorLogin
        case .versionMismatch:
            return termsErrorMismatch
        case .versionUnknown:
            return termsErrorUnknownVersion
        case .forbidden:
            return termsErrorForbidden
        case .rateLimited:
            return termsErrorRateLimited
        case .invalid, .server:
            return termsErrorGeneric
        }
    }

    /// 投稿の失敗 → 画面の出し方。
    /// 再試行しても変わらないもの(上限・停止・招待外・制限)はダイアログ、同意が要るものは同意への導線、それ以外は入力欄のそばの一文。
    static func presentation(for failure: CommunityPostsFailure) -> CommunityPostFailurePresentation {
        switch failure {
        case .termsNotAccepted:
            return .needsConsent
        case .accountRestricted, .notInvited, .writesPaused, .writeModeUnavailable, .dailyLimit, .loginRequired,
             .editWindowExpired, .postNotEditable:
            return .dialog
        case .notConfigured, .forbidden, .cooldown, .rateLimited, .filterRejected, .filterUnavailable, .pairNotFound,
             .eventNotFound, .predictionsDisabled, .predictionRejected, .notFound, .conflict, .invalid, .network, .server:
            return .inline
        }
    }

    static let all: [CommunityDraftText] = [
        checkingCaption, retry, close, ok, dialogTitle, checkFailed,
        consentTitle, consentLead, guidelineHeading, termsLink, privacyLink, agree, agreeReconsent, agreeing, decline, consentCheckbox,
        declineNote, reconsentLead,
        nameTitle, nameLead, nameSave, nameSaving, nameKeepCurrent, nameConsentNote,
        composeTitle, titlePlaceholder, bodyPlaceholder, tagsHeading, pairLabel, eventLabel, tagNone, composeTitlePlaceholder, composeBodyPlaceholder, pairOther, pairOtherEmpty, helpButtonLabel, tagsLoading,
        tagsLoadFailed, tagsEmpty, predictionSlot, publishedTitle, heldTitle, consentRequiredButton,
        editWindowNote, deleteNote, commentPosted,
        termsErrorNetwork, termsErrorLogin, termsErrorMismatch, termsErrorUnknownVersion, termsErrorForbidden,
        termsErrorRateLimited, termsErrorGeneric
    ] + guidelineItems
}

/// 投稿の失敗の出し方。
enum CommunityPostFailurePresentation: Equatable {
    /// 入力欄のそばに一文(直して再送できる)。
    case inline
    /// ダイアログ(再試行しても変わらない)。一文も残す。
    case dialog
    /// 規約への同意が必要(同意の画面への導線を出す)。
    case needsConsent
}

/// 投稿の作成画面に渡す機能の選択肢。別担当の `CommunityFeatureFlags` が入るまでの最小の注入口。
/// 予想(prediction)と投票(poll)は別のフラグ。ここは予想の入力欄の出し分けだけ(既定 OFF = 分析の投稿だけ)。
struct CommunityComposeOptions: Equatable {
    var predictionsEnabled: Bool = false
}
