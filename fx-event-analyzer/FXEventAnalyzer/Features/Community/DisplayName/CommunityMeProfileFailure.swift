import Foundation

/// 表示名の取得・保存の失敗の種類。HTTP とエラーコードを画面の状態に対応づける表はここの 1 か所だけ。
enum CommunityMeProfileFailure: Equatable {
    case notConfigured
    case unauthorized
    /// 作者の行がまだ無い(GET /community/me の 404)。保存すれば作られる。
    case profileNotFound
    /// 422。使えない名前(運営を名乗る・長さ)。理由は明かさない。
    case nameNotAvailable
    /// 429。
    case rateLimited
    /// 通信の失敗(接続できない・タイムアウト)。
    case network
    /// それ以外(5xx・想定外の応答・デコード失敗)。
    case server

    static func from(_ error: Error) -> CommunityMeProfileFailure {
        // community/ の経路で reason があるとき、APIClient は APIErrorWithReason を投げる(reason は使わず code と HTTP で分類する)。
        if let wrapped = error as? APIErrorWithReason {
            return from(wrapped.underlying)
        }
        guard let apiError = error as? APIError else { return .server }
        switch apiError {
        case .notConfigured:
            return .notConfigured
        case .transport:
            return .network
        case .decoding:
            return .server
        case .server(let code, _, let httpStatus):
            switch code {
            case .unauthorized: return .unauthorized
            case .notFound: return .profileNotFound
            case .validationError: return .nameNotAvailable
            case .rateLimited: return .rateLimited
            default: return from(httpStatus: httpStatus)
            }
        case .unexpectedStatus(let status):
            return from(httpStatus: status)
        }
    }

    private static func from(httpStatus: Int) -> CommunityMeProfileFailure {
        switch httpStatus {
        case 401: return .unauthorized
        case 404: return .profileNotFound
        case 422: return .nameNotAvailable
        case 429: return .rateLimited
        default: return .server
        }
    }

    /// 画面に出す文言【仮】。
    var message: String {
        switch self {
        case .notConfigured: return CommunityMeProfileStrings.notConfiguredError
        case .unauthorized: return CommunityMeProfileStrings.unauthorizedError
        case .profileNotFound: return CommunityMeProfileStrings.serverError
        case .nameNotAvailable: return CommunityMeProfileStrings.nameNotAvailableError
        case .rateLimited: return CommunityMeProfileStrings.rateLimitedError
        case .network: return CommunityMeProfileStrings.networkError
        case .server: return CommunityMeProfileStrings.serverError
        }
    }
}
