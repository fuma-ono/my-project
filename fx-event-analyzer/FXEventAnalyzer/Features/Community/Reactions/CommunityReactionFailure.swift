import Foundation

/// 『みんなの分析』のいいね・保存で起きうる失敗の分類。
/// いいね・保存は書き込みモードの停止・規約・許可リストの対象外(NOT_STOPPED。backend の communityRouteClasses)のため、
/// WRITES_PAUSED / NOT_INVITED / TERMS_NOT_ACCEPTED は返らない設計。万一 reason つきの 403 / 503 が来ても、
/// 一般の forbidden / server に畳む(画面は「できませんでした」+ 元に戻すだけ)。
/// community/ の経路で reason があるとき、APIClient は `APIErrorWithReason` を投げるため、先頭で unwrap する。
enum CommunityReactionFailure: Equatable {
    case notConfigured
    /// 401。
    case loginRequired
    /// 403(reason の有無によらない)。
    case forbidden
    /// 404(投稿が無い・非公開・ブロックの関係)。
    case notFound
    /// 422(ID の形式不正など)。
    case invalid
    /// 429。
    case rateLimited
    /// 通信エラー(APIError.transport とそれ以外のエラー)。
    case network
    /// 上のどれでもないサーバー側の失敗(5xx・読み取れない応答)。
    case server

    static func from(_ error: Error) -> CommunityReactionFailure {
        if let wrapped = error as? APIErrorWithReason {
            return from(wrapped.underlying)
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
            return from(httpStatus: status)
        case .server(let code, _, let httpStatus):
            switch code {
            case .unauthorized: return .loginRequired
            case .forbidden: return .forbidden
            case .notFound: return .notFound
            case .validationError: return .invalid
            case .rateLimited: return .rateLimited
            default: return from(httpStatus: httpStatus)
            }
        }
    }

    private static func from(httpStatus: Int) -> CommunityReactionFailure {
        switch httpStatus {
        case 401: return .loginRequired
        case 403: return .forbidden
        case 404: return .notFound
        case 422: return .invalid
        case 429: return .rateLimited
        default: return .server
        }
    }
}
