import Foundation

/// 投稿の入力の不備。
enum CommunityComposerIssue: Equatable {
    case titleEmpty
    case titleTooLong(count: Int)
    case bodyEmpty
    case bodyTooLong(count: Int)
}

/// 投稿の入力チェック(クライアント側)。バックエンドの createPostBodySchema・editPostBodySchema と同じ規則:
/// 前後の空白を除き、1 文字以上、title 40 文字・body 400 文字(Unicode のコードポイント数)以内。
/// 上限の根拠: backend src/domain/communityPosts.ts の COMMUNITY_TITLE_MAX_CHARS = 40 / COMMUNITY_BODY_MAX_CHARS = 400
/// (コメントの 200 は I2 の担当。表示名の 24 は DisplayName)。DB の CHECK と一致させる定数。
enum CommunityComposerLimits {
    static let titleMaxLength = 40
    static let bodyMaxLength = 400
    /// 投稿の連続投稿の間隔(秒)。backend の COMMUNITY_POST_LIMITS.cooldownSeconds。表示の目安であり、判断はサーバー(429 COOLDOWN)。
    static let cooldownSeconds = 60
    /// 編集できる時間(分)。backend の COMMUNITY_EDIT_WINDOW_MINUTES。表示の目安であり、判断はサーバー(403 EDIT_WINDOW_EXPIRED)。
    static let editWindowMinutes = 15

    /// 文字数。バックエンドの charLength と同じく、コードポイント(unicodeScalars)の数で数える。
    static func count(of text: String) -> Int {
        text.unicodeScalars.count
    }

    static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func titleIssue(_ raw: String) -> CommunityComposerIssue? {
        let length = count(of: trimmed(raw))
        if length == 0 { return .titleEmpty }
        if length > titleMaxLength { return .titleTooLong(count: length) }
        return nil
    }

    static func bodyIssue(_ raw: String) -> CommunityComposerIssue? {
        let length = count(of: trimmed(raw))
        if length == 0 { return .bodyEmpty }
        if length > bodyMaxLength { return .bodyTooLong(count: length) }
        return nil
    }

    /// 作成の入力の不備(title → body の順。無ければ空)。
    static func issues(title: String, body: String) -> [CommunityComposerIssue] {
        [titleIssue(title), bodyIssue(body)].compactMap { $0 }
    }
}
