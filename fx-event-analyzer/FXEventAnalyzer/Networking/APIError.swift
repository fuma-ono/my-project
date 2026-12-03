import Foundation

/// Error codes mirrored from `docs/projects/fx-event-analyzer/api-design.md`
/// §4 (Error Response). These are the codes the Backend is specified to
/// return in `error.code`; the client must not invent its own vocabulary
/// for the same failure modes.
enum APIErrorCode: String, Decodable, Equatable {
    case unauthorized = "UNAUTHORIZED"
    case forbidden = "FORBIDDEN"
    case notFound = "NOT_FOUND"
    case validationError = "VALIDATION_ERROR"
    case conflict = "CONFLICT"
    case rateLimited = "RATE_LIMITED"
    case internalError = "INTERNAL_ERROR"
    case serviceUnavailable = "SERVICE_UNAVAILABLE"
    case eventNotFound = "EVENT_NOT_FOUND"
    case indicatorNotFound = "INDICATOR_NOT_FOUND"
    case fxPairNotFound = "FX_PAIR_NOT_FOUND"
    /// api-design.md §14.5(v1.6) — `GET /speeches/{speech_id}`。
    case speechNotFound = "SPEECH_NOT_FOUND"
    /// api-design v1.28 — `GET /speakers/{speaker_id}/comparison`。
    case speakerNotFound = "SPEAKER_NOT_FOUND"
    case subscriptionRequired = "SUBSCRIPTION_REQUIRED"
    case featureNotEntitled = "FEATURE_NOT_ENTITLED"
    /// 無料プランの上限(api-design v1.15 §28)。v1.33からは、無料プランで隠された
    /// 過去の発表の`/revisions`・`/history`・`/reaction`・`/reaction/chart`もこれ。
    case planLimitExceeded = "PLAN_LIMIT_EXCEEDED"
    /// `GET /fx-pairs/{id}/technical`: 価格データの権利が確認できていない(`error.missing`に不足の権利)。
    case dataRightsUnconfirmed = "DATA_RIGHTS_UNCONFIRMED"
}

/// Decodes `docs/projects/fx-event-analyzer/api-design.md` §4's Error
/// Response body: `{ "error": { "code": "...", "message": "..." } }`.
struct APIErrorBody: Decodable {
    struct Detail: Decodable {
        let code: String
        let message: String
    }
    let error: Detail
}

/// Client-side representation of anything that can go wrong calling the
/// Backend. `notConfigured` and `transport` are client-only states (no
/// Backend exists to reach yet in Phase 1 — see `APIClient.swift`); every
/// other case maps 1:1 to an `APIErrorCode` returned by the Backend.
///
/// Per api-design.md §7, "data not ready yet" states (DATA_PENDING /
/// DATA_UNAVAILABLE / NOT_ANALYZABLE) are never HTTP errors — they arrive
/// as HTTP 200 + a status field, so they are intentionally absent here.
/// ViewModels that consume such a response decode the status field
/// themselves; it is not part of this error type.
enum APIError: Error, Equatable {
    /// No Backend base URL is configured yet (expected in Phase 1 — the
    /// Backend is built in Phase 6). Callers must present this distinctly
    /// from a real network failure, never as a generic crash.
    case notConfigured
    case transport(String)
    case decoding(String)
    case server(code: APIErrorCode, message: String, httpStatus: Int)
    case unexpectedStatus(Int)

    var isNotConfigured: Bool {
        if case .notConfigured = self { return true }
        return false
    }
}

/// 『みんなの分析』: `error.reason`(error 直下)を運ぶ本文。`APIErrorBody` は変えず、
/// community/ の経路で reason があるときだけ 2 回目のデコードで読む。
/// サーバーは `{ "error": { "code", "message", "reason", "write_mode", ... } }` の形で返す。
struct APIErrorReasonBody: Decodable {
    struct Detail: Decodable {
        let reason: String?
        let writeMode: String?

        enum CodingKeys: String, CodingKey {
            case reason
            case writeMode = "write_mode"
        }
    }
    let error: Detail
}

/// 『みんなの分析』: reason つきのサーバーエラー。`APIError` 自体は変えず、
/// community/ の経路で reason があるときだけ `APIError.server` を包んで投げる。
/// 受け側は `error as? APIError` では取れないため、community の失敗の分類は
/// 必ず各 Failure の mapper(先頭で `underlying` に unwrap する)を通すこと。
struct APIErrorWithReason: Error, Equatable {
    let underlying: APIError
    let reason: String
    let writeMode: String?
}
