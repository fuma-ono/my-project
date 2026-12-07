import Foundation

/// 『市場分析』の読み込み失敗の分類(既存の `APIError` の上に載せる。`APIError` 自体は変えない)。
enum MarketAnalysisFailure: Equatable {
    case notConfigured
    case unauthorized
    case forbidden
    /// プラン・機能の権限がない(`SUBSCRIPTION_REQUIRED`・`FEATURE_NOT_ENTITLED`・`PLAN_LIMIT_EXCEEDED`)。
    case notEntitled
    /// 価格データの権利が未確認(`DATA_RIGHTS_UNCONFIRMED`)。市場分析第 1 版は価格系 API を使わないが、分類としては持つ。
    case dataRightsUnconfirmed
    case notFound
    case rateLimited
    case validation
    case serverUnavailable
    case transport
    case decoding
    case unexpectedStatus(Int)
    /// 取得をすべて試したが、1 件も成功しなかった(部分的な失敗ではなく全滅)。
    case allFetchesFailed
    case unknown

    /// `APIError`(community の reason つきの包みも含む)から分類する。
    static func classify(_ error: Error) -> MarketAnalysisFailure {
        if let wrapped = error as? APIErrorWithReason {
            return classify(wrapped.underlying)
        }
        guard let apiError = error as? APIError else { return .unknown }
        switch apiError {
        case .notConfigured:
            return .notConfigured
        case .transport:
            return .transport
        case .decoding:
            return .decoding
        case .unexpectedStatus(let status):
            return .unexpectedStatus(status)
        case .server(let code, _, _):
            switch code {
            case .unauthorized: return .unauthorized
            case .forbidden: return .forbidden
            case .subscriptionRequired, .featureNotEntitled, .planLimitExceeded: return .notEntitled
            case .dataRightsUnconfirmed: return .dataRightsUnconfirmed
            case .notFound, .eventNotFound, .indicatorNotFound, .fxPairNotFound, .speechNotFound, .speakerNotFound: return .notFound
            case .rateLimited: return .rateLimited
            case .validationError, .conflict: return .validation
            case .internalError, .serviceUnavailable: return .serverUnavailable
            }
        }
    }

    /// 1 件の取得で起きたら、部分的な欠損として続けず全体を失敗にすべきもの
    /// (認証・権限・設定・レート制限は、他の取得でも同じ理由で失敗するため)。
    var isFatalForPartialResult: Bool {
        switch self {
        case .notConfigured, .unauthorized, .forbidden, .notEntitled, .dataRightsUnconfirmed, .rateLimited:
            return true
        default:
            return false
        }
    }

    /// もう一度試す意味がありそうか(画面の「再試行」を出す目安)。
    var isRetryable: Bool {
        switch self {
        case .transport, .serverUnavailable, .rateLimited, .unexpectedStatus, .allFetchesFailed, .unknown:
            return true
        default:
            return false
        }
    }
}

/// Service 自身が投げるエラー(API のエラーではないもの)。
enum MarketAnalysisServiceError: Error, Equatable {
    /// 米・日・欧の 3 か国の外の通貨を含むペア。
    case unsupportedPair(String)
}
