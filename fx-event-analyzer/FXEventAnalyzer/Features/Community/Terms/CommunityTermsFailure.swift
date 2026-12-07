import Foundation

/// 規約の確認・同意で起きうる失敗の分類。reason があればそれを優先し、無ければ APIErrorCode、HTTP ステータスの順。
/// community/ の経路で reason があるとき、APIClient は `APIErrorWithReason` を投げるので、先頭で unwrap する。
enum CommunityTermsFailure: Equatable {
    /// API_BASE_URL 未設定。
    case notConfigured
    /// 401。ログインが必要。
    case loginRequired
    /// 422 + TERMS_VERSION_MISMATCH(規約が更新された。確認し直す)。
    case versionMismatch
    /// 送る版が分からない(最新の版を取得できていない)。通信はしていない。
    case versionUnknown
    /// 403。
    case forbidden
    /// 422(reason 不明)。
    case invalid
    /// 429。
    case rateLimited
    /// 通信エラー(APIError.transport とそれ以外のエラー)。
    case network
    /// 上のどれでもないサーバー側の失敗(5xx・読み取れない応答)。
    case server

    static func from(_ error: Error, reason: String? = nil) -> CommunityTermsFailure {
        if let wrapped = error as? APIErrorWithReason {
            return from(wrapped.underlying, reason: wrapped.reason)
        }
        guard let apiError = error as? APIError else { return .network }
        switch apiError {
        case .notConfigured:
            return .notConfigured
        case .transport:
            return .network
        case .decoding:
            return .server
        case .unexpectedStatus(let status):
            return from(httpStatus: status, reason: reason)
        case .server(let code, _, let httpStatus):
            if reason == "TERMS_VERSION_MISMATCH" { return .versionMismatch }
            switch code {
            case .unauthorized: return .loginRequired
            case .forbidden: return .forbidden
            case .validationError: return .invalid
            case .rateLimited: return .rateLimited
            default: return from(httpStatus: httpStatus, reason: nil)
            }
        }
    }

    private static func from(httpStatus: Int, reason: String?) -> CommunityTermsFailure {
        if reason == "TERMS_VERSION_MISMATCH" { return .versionMismatch }
        switch httpStatus {
        case 401: return .loginRequired
        case 403: return .forbidden
        case 422: return .invalid
        case 429: return .rateLimited
        default: return .server
        }
    }
}
