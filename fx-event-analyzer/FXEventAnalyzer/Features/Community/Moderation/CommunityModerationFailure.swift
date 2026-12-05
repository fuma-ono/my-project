import Foundation

/// 『みんなの分析』の通報・ブロック・保存一覧で起きうる失敗の分類(画面の状態への対応づけを 1 か所に置く)。
///
/// 既存の `APIError` は `error.code`(APIErrorCode)と HTTP ステータスだけを持つ。サーバーが `error` 直下に足す
/// `reason`(NOT_INVITED / WRITES_PAUSED / WRITE_MODE_UNAVAILABLE / ACCOUNT_RESTRICTED /
/// TERMS_NOT_ACCEPTED / PREDICTION_* など)は、APIClient が community/ の経路でだけ
/// `APIErrorWithReason`(`APIError` を包んで reason を運ぶ)として投げる。
/// `from(_:reason:)` は先頭でそれを unwrap し、`underlying` と `reason` で分類する(`as? APIError` は素通りするため)。
/// I4 の API(通報・ブロック・保存・一覧)は止めない設計(NOT_STOPPED)のため、reason が無くても画面は成立する。
enum CommunityModerationFailure: Equatable {
    /// API_BASE_URL 未設定(既存の APIError.notConfigured)。
    case notConfigured
    /// 401。ログインが必要(s1_19)。
    case loginRequired
    /// 403 + ACCOUNT_RESTRICTED(s1_23)。
    case accountRestricted
    /// 403 + NOT_INVITED(招待制ベータの許可リスト外。書き込みだけが対象)。
    case notInvited
    /// 403 + TERMS_NOT_ACCEPTED。
    case termsNotAccepted
    /// 403(reason 不明)。
    case forbidden
    /// 503 + WRITES_PAUSED(キルスイッチ。書き込みだけが対象)。
    case writesPaused
    /// 503 + WRITE_MODE_UNAVAILABLE(スイッチ自体の失敗。fail-closed)。
    case writeModeUnavailable
    /// 404。
    case notFound
    /// 409(通報なら二重通報)。
    case conflict
    /// 422。
    case invalid
    /// 422 などで reason が PREDICTION_*(予想の作成だけ。I4 の画面には出ないが分類は用意する)。
    case predictionRejected
    /// 429(s1_22)。
    case rateLimited
    /// 通信エラー(APIError.transport とそれ以外のエラー)。
    case network
    /// 上のどれでもないサーバー側の失敗(5xx・読み取れない応答)。
    case server

    /// 任意のエラー → 分類。`reason` は error.reason(取得できるときだけ)。
    static func from(_ error: Error, reason: String? = nil) -> CommunityModerationFailure {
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
            if let byReason = failure(forReason: reason) { return byReason }
            switch code {
            case .unauthorized: return .loginRequired
            case .forbidden: return .forbidden
            case .notFound: return .notFound
            case .conflict: return .conflict
            case .validationError: return .invalid
            case .rateLimited: return .rateLimited
            default: return from(httpStatus: httpStatus, reason: nil)
            }
        }
    }

    /// reason 文字列(サーバーの error.reason)→ 分類。知らない reason は nil。
    static func failure(forReason reason: String?) -> CommunityModerationFailure? {
        guard let reason else { return nil }
        if reason.hasPrefix("PREDICTION_") { return .predictionRejected }
        switch reason {
        case "NOT_INVITED": return .notInvited
        case "ACCOUNT_RESTRICTED": return .accountRestricted
        case "TERMS_NOT_ACCEPTED": return .termsNotAccepted
        case "WRITES_PAUSED": return .writesPaused
        case "WRITE_MODE_UNAVAILABLE": return .writeModeUnavailable
        default: return nil
        }
    }

    private static func from(httpStatus: Int, reason: String?) -> CommunityModerationFailure {
        if let byReason = failure(forReason: reason) { return byReason }
        switch httpStatus {
        case 401: return .loginRequired
        case 403: return .forbidden
        case 404: return .notFound
        case 409: return .conflict
        case 422: return .invalid
        case 429: return .rateLimited
        default: return .server
        }
    }
}
