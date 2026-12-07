import Foundation

/// 『みんなの分析』I3 アクセス判定(s1_23〜s1_26 の案内)の文言テーブル。全て【仮】(ゲートと `CommunityDraftText` は I4 の方式)。
/// ViewModel は案内の種類(`CommunityAccessGuidance`)だけを返し、文言はここで引く。
/// 招待制の案内(閲覧・投票は可で、投稿・コメントだけ案内する)の最終の文言は UX・オーナー・法務の確定待ち(B10 / B11 判断。`CommunityTextGate` に B10 / B11 のゲートが無いため、案内の文言は近い `.c14` を仮に付けている。統合時に確認)。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。停止の理由の詳細・運営の判断の中身は出さない。
enum CommunityAccessText {
    static let notInvited = CommunityDraftText(
        text: "現在、投稿とコメントは招待された方に限られています。閲覧と投票はご利用いただけます。",
        gate: .c14
    )
    static let writesPaused = CommunityDraftText(
        text: "現在、投稿とコメントを一時的に停止しています。閲覧と投票はご利用いただけます。",
        gate: .c14
    )
    static let writeModeUnavailable = CommunityDraftText(
        text: "現在、投稿とコメントの状態を確認できません。しばらくしてからお試しください。",
        gate: .c14
    )
    static let termsNotAccepted = CommunityDraftText(text: "投稿とコメントには、規約への同意が必要です。", gate: .c1)
    static let accountRestricted = CommunityDraftText(text: "現在、このアカウントでは投稿とコメントができません。", gate: .c14)
    static let unavailable = CommunityDraftText(text: "現在、投稿とコメントはできません。", gate: .c14)
    static let loadFailed = CommunityDraftText(text: "状態を読み込めませんでした。もう一度お試しください。", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)

    /// 案内の種類 → 表示の文言。読み込み失敗は再試行できる汎用の文言(失敗の詳細は出さない)。
    static func message(for guidance: CommunityAccessGuidance) -> CommunityDraftText {
        switch guidance {
        case .notInvited: return notInvited
        case .writesPaused: return writesPaused
        case .writeModeUnavailable: return writeModeUnavailable
        case .termsNotAccepted: return termsNotAccepted
        case .accountRestricted: return accountRestricted
        case .unavailable: return unavailable
        case .loadFailed: return loadFailed
        }
    }

    static let all: [CommunityDraftText] = [
        notInvited, writesPaused, writeModeUnavailable, termsNotAccepted, accountRestricted, unavailable,
        loadFailed, retry
    ]
}
