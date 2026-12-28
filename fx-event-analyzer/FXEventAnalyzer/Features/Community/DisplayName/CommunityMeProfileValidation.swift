import Foundation

/// 表示名の入力チェック(クライアント側)。バックエンドの `putMeBodySchema` と同じ規則:
/// 前後の空白を除き、1文字以上、24文字(Unicode のコードポイント数)以内。
/// 運営を名乗る名前(admin・official・運営・公式 など)はサーバーが 422 で拒否する。
/// 一覧が変わると食い違うため、クライアントでは複製せず、422 を受けて文言を出す。
enum CommunityMeProfileValidation: Equatable {
    /// 保存できる名前(前後の空白を除いたもの)。
    case valid(String)
    case empty
    case tooLong(count: Int)

    /// COMMUNITY_DISPLAY_NAME_MAX_CHARS(backend src/domain/communityPosts.ts)と同じ。
    static let maxLength = 24

    /// 文字数。バックエンドの charLength と同じく、コードポイント(unicodeScalars)の数で数える。検証・カウンター表示・テストは全てこの単位。
    static func count(of name: String) -> Int {
        name.unicodeScalars.count
    }

    static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validate(_ raw: String) -> CommunityMeProfileValidation {
        let name = trimmed(raw)
        let length = count(of: name)
        if length == 0 { return .empty }
        if length > maxLength { return .tooLong(count: length) }
        return .valid(name)
    }

    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}

/// ひとこと(自己紹介)の入力チェック。backend の `bio` と同じ規則(api-design 32.6): 前後の空白を除き、80 文字(コードポイント)以内。
/// 空は「ひとことなし」(保存すると削除)。NG ワード・URL などはサーバーが 422 で拒否する。
enum CommunityMeProfileBioValidation: Equatable {
    /// 保存できるひとこと(前後の空白を除いたもの。空文字もよい)。
    case valid(String)
    case tooLong(count: Int)

    static let maxLength = 80

    static func validate(_ raw: String) -> CommunityMeProfileBioValidation {
        let bio = CommunityMeProfileValidation.trimmed(raw)
        let length = CommunityMeProfileValidation.count(of: bio)
        return length > maxLength ? .tooLong(count: length) : .valid(bio)
    }

    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}
