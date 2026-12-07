import Foundation

/// アンケートの失敗の分類。投票だけが持つ 2 つの 409(ALREADY_VOTED・POLL_CLOSED)を区別し、
/// それ以外は `CommunityModerationFailure` の分類(HTTP・code・reason)にそのまま委ねる。
///
/// APIClient は community/ の経路で reason があるとき `APIErrorWithReason`(`APIError` を包む)を投げるため、
/// `from(_:reason:)` は先頭でそれを unwrap する(`as? APIError` は素通りするため)。
enum CommunityPollFailure: Equatable {
    /// 409 + ALREADY_VOTED(1 人 1 票。すでに投票済み)。
    case alreadyVoted
    /// 409 + POLL_CLOSED(締切後)。
    case pollClosed
    /// 上記以外(401・403 ACCOUNT_RESTRICTED・404・422・429・通信エラーなど)。
    case general(CommunityModerationFailure)

    static func from(_ error: Error, reason: String? = nil) -> CommunityPollFailure {
        if let wrapped = error as? APIErrorWithReason {
            return from(wrapped.underlying, reason: wrapped.reason)
        }
        if let apiError = error as? APIError, case .server(let code, _, _) = apiError, code == .conflict {
            if reason == "ALREADY_VOTED" { return .alreadyVoted }
            if reason == "POLL_CLOSED" { return .pollClosed }
        }
        return .general(CommunityModerationFailure.from(error, reason: reason))
    }
}
