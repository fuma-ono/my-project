import Foundation

/// 表示名の画面の文言。全て【仮】(最終の文言・法務の確認は未了。stages_v7 s1_27・s1_22 の文)。
/// 日本語の文言はここだけに置き、最終版への差し替えをこのファイルだけで済ませる。
/// 【仮】【法務確認中】「運営・公式などを名乗る名前は使えません」の文は法務の確認待ち。
/// 「準備中」「近日公開」などの語は使わない。
enum CommunityMeProfileStrings {
    static let title = "表示名の設定"
    static let lead = "他の人に表示される名前です。"
    static let guideline = "1〜24 文字。本名・メールアドレス・連絡先は入れないでください。"
    static let reservedNote = "運営・公式などを名乗る名前は使えません。"
    static let namePlaceholder = "表示名"
    static let saveButton = "保存して続ける"
    static let keepAutoButton = "自動の名前のままにする"
    static let savedMessage = "表示名を保存しました。"
    static let loadingCaption = "読み込み中..."

    static let bioLabel = "ひとこと(80文字まで)"
    static let bioPlaceholder = "例: 雇用統計とFOMCが得意です"
    static let bioTooLongError = "ひとことは 80 文字以内にしてください。"
    /// ひとことを変えた保存が 422 のとき。理由(NG ワード・URL など)は明かさない。
    static let bioNotAvailableError = "この内容は使えません。表示名またはひとことを変えてお試しください。"

    static let emptyError = "表示名を入力してください。"
    static let tooLongError = "表示名は 24 文字以内にしてください。"
    /// 422。理由(運営を名乗る・フィルタ)は明かさない。
    static let nameNotAvailableError = "この表示名は使えません。別の名前をお試しください。"
    static let unauthorizedError = "ログインが必要です。もう一度ログインしてください。"
    static let rateLimitedError = "短い時間に続けて操作されています。少し時間をおいてからお試しください。"
    static let networkError = "通信に失敗しました。接続を確認して、もう一度お試しください。"
    static let serverError = "保存に失敗しました。時間をおいて再度お試しください。"
    /// API の接続先が未設定のとき(開発用)。
    static let notConfiguredError = "接続先が設定されていないため、保存できません。"

    static func bioCounter(_ count: Int) -> String {
        "\(count) / \(CommunityMeProfileBioValidation.maxLength)"
    }

    static func counter(_ count: Int) -> String {
        "\(count) / \(CommunityMeProfileValidation.maxLength)"
    }
}
