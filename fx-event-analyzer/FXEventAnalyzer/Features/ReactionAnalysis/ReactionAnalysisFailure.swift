import Foundation

/// Y1(`GET /events/{id}/reaction-analysis`)の失敗の分類。既存の `APIError` / `APIErrorCode` の上に載せる純ロジック
/// (APIClient・APIError・Endpoint は変更しない)。
///
/// ゲート順(backend の reactionAnalysis.ts):
///  401 UNAUTHORIZED → 404 NOT_FOUND(価格機能フラグ OFF) → 403 DATA_RIGHTS_UNCONFIRMED(権利台帳が未確認)
///  → 403 FEATURE_NOT_ENTITLED(VIEW_BASIC_EVENT なし) → 200 available:false(VIEW_ADVANCED_STATS なし。エラーではない)
///  → 422 VALIDATION_ERROR → 404 EVENT_NOT_FOUND → 404 FX_PAIR_NOT_FOUND。
enum ReactionAnalysisFailure: Equatable {
    /// API の base URL が未設定(クライアント側の状態)。
    case notConfigured
    /// 401。ログイン切れなど。
    case unauthorized
    /// 403 DATA_RIGHTS_UNCONFIRMED。データの権利が未確認。数値は一切返らない(現在の全環境の既定)。
    case dataRightsUnconfirmed
    /// 403 FEATURE_NOT_ENTITLED。プランの権限(VIEW_BASIC_EVENT)が無い。
    case notEntitled
    /// 404 NOT_FOUND。価格機能フラグ OFF(この API は存在しない扱い)。
    case featureUnavailable
    /// 404 EVENT_NOT_FOUND。
    case eventNotFound
    /// 404 FX_PAIR_NOT_FOUND。
    case fxPairNotFound
    /// 422 VALIDATION_ERROR。
    case invalidRequest
    /// 通信そのものの失敗(オフライン・タイムアウトなど)。
    case transport
    /// 200 だが本文を読めなかった。
    case decoding
    /// 上のどれにも当たらないサーバー応答(HTTP ステータスのみ保持。推測で分類しない)。
    case unexpected(httpStatus: Int?)

    /// 任意の `Error` を分類する。community 用の `APIErrorWithReason` が来ても中身(`underlying`)で分類する。
    static func classify(_ error: Error) -> ReactionAnalysisFailure {
        if let wrapped = error as? APIErrorWithReason {
            return classify(wrapped.underlying)
        }
        guard let apiError = error as? APIError else {
            return .unexpected(httpStatus: nil)
        }
        switch apiError {
        case .notConfigured:
            return .notConfigured
        case .transport:
            return .transport
        case .decoding:
            return .decoding
        case .unexpectedStatus(let status):
            // 本文を APIErrorCode として読めなかった応答。401 だけは状態から確実に言える。
            return status == 401 ? .unauthorized : .unexpected(httpStatus: status)
        case .server(let code, _, let httpStatus):
            switch code {
            case .unauthorized:
                return .unauthorized
            case .dataRightsUnconfirmed:
                return .dataRightsUnconfirmed
            case .featureNotEntitled:
                return .notEntitled
            case .notFound:
                return .featureUnavailable
            case .eventNotFound:
                return .eventNotFound
            case .fxPairNotFound:
                return .fxPairNotFound
            case .validationError:
                return .invalidRequest
            default:
                return .unexpected(httpStatus: httpStatus)
            }
        }
    }
}
