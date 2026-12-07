import Foundation

/// コメント本文の入力チェック(クライアント側)。backend の `createCommentBodySchema`(communityText(200))と同じ規則:
/// 前後の空白を除き、1 文字以上、200 文字(Unicode のコードポイント数)以内。
/// 禁止語・URL・連絡先などのフィルタはサーバーが 422(FILTER_*)で判断する。クライアントでは複製しない。
enum CommunityCommentValidation: Equatable {
    /// 送れる本文(前後の空白を除いたもの)。
    case valid(String)
    case empty
    case tooLong(count: Int)

    /// COMMUNITY_COMMENT_MAX_CHARS(backend src/domain/communityPosts.ts)と同じ。
    static let maxLength = 200

    /// 文字数。バックエンドの charLength と同じく、コードポイント(unicodeScalars)の数で数える。
    static func count(of text: String) -> Int {
        text.unicodeScalars.count
    }

    static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validate(_ raw: String) -> CommunityCommentValidation {
        let text = trimmed(raw)
        let length = count(of: text)
        if length == 0 { return .empty }
        if length > maxLength { return .tooLong(count: length) }
        return .valid(text)
    }

    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}
