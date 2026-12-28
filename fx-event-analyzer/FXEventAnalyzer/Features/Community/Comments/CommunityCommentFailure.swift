import Foundation

/// 『みんなの分析』のコメント(一覧・作成・削除)で起きうる失敗の分類(画面の状態への対応づけを 1 か所に置く)。
///
/// community/ の経路で reason があるとき、APIClient は `APIErrorWithReason`(`APIError` を包んで reason を運ぶ)を投げる。
/// `from(_:reason:)` は先頭でそれを unwrap し、`underlying` と `reason` で分類する(`as? APIError` は素通りするため)。
/// reason の出どころ(backend の実コード、統合ブランチ f332ff53):
/// - 403 TERMS_NOT_ACCEPTED / ACCOUNT_RESTRICTED(authorization/community.ts の requireCommunityWriter)
/// - 403 NOT_INVITED(authorization/communityAllowlist.ts)
/// - 503 WRITES_PAUSED / WRITE_MODE_UNAVAILABLE(domain/communityWriteMode.ts)
/// - 429 COOLDOWN / DAILY_LIMIT / MINUTE_LIMIT(community_insert_comment の hint。コメントは 15 秒・1 分 10 件・1 日 30 件)
/// - 422 FILTER_CONTACT / FILTER_URL / FILTER_DUPLICATE(services/communityContentFilter.ts。NG 語・断定は 422 でなく 202 の保留)
/// - 503 FILTER_UNAVAILABLE(フィルタの語彙が読めない。fail-closed)
enum CommunityCommentFailure: Equatable {
    /// API_BASE_URL 未設定(既存の APIError.notConfigured)。
    case notConfigured
    /// 401。ログインが必要。
    case loginRequired
    /// 403 + ACCOUNT_RESTRICTED。
    case accountRestricted
    /// 403 + NOT_INVITED(招待制ベータの許可リスト外。書き込みだけが対象)。
    case notInvited
    /// 403 + TERMS_NOT_ACCEPTED(未同意・規約の更新後の再同意)。
    case termsNotAccepted
    /// 403(reason 不明)。
    case forbidden
    /// 503 + WRITES_PAUSED(キルスイッチ)。
    case writesPaused
    /// 503 + WRITE_MODE_UNAVAILABLE(スイッチ自体の失敗。fail-closed)。
    case writeModeUnavailable
    /// 404(投稿が無い・非公開・ブロックの関係、または削除対象が無い)。
    case notFound
    /// 429 + COOLDOWN(直前のコメントから 15 秒以内)。
    case cooldown
    /// 429 + DAILY_LIMIT(1 日の上限)。
    case dailyLimit
    /// 429 + MINUTE_LIMIT(1 分あたりの上限)。
    case minuteLimit
    /// 429(reason なし・不明)。
    case rateLimited
    /// 422 + FILTER_*(連絡先・URL・同文の再投稿)。詳細(どの語か)は出さない。
    case filterRejected
    /// 503 + FILTER_UNAVAILABLE(フィルタが使えないため受け付けられない)。
    case filterUnavailable
    /// 422(reason なし。本文の長さ・空など)。
    case invalid
    /// 422 + INVALID_PARENT_COMMENT(返信先が別の投稿・公開中でない)。
    case invalidParent
    /// 422 + PARENT_IS_REPLY(返信への返信はできない)。
    case parentIsReply
    /// 422 + SORT_DISABLED(いいねが OFF のとき人気順は使えない)。画面には出さず、並びを戻す。
    case sortDisabled
    /// 403 + COMMENT_LIKES_DISABLED(コメントのいいねが OFF)。
    case commentLikesDisabled
    /// 409。
    case conflict
    /// 通信エラー(APIError.transport とそれ以外のエラー)。
    case network
    /// 上のどれでもないサーバー側の失敗(5xx・読み取れない応答)。
    case server

    /// 任意のエラー → 分類。`reason` は error.reason(取得できるときだけ)。
    static func from(_ error: Error, reason: String? = nil) -> CommunityCommentFailure {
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
    static func failure(forReason reason: String?) -> CommunityCommentFailure? {
        guard let reason else { return nil }
        switch reason {
        case "NOT_INVITED": return .notInvited
        case "ACCOUNT_RESTRICTED": return .accountRestricted
        case "TERMS_NOT_ACCEPTED": return .termsNotAccepted
        case "WRITES_PAUSED": return .writesPaused
        case "WRITE_MODE_UNAVAILABLE": return .writeModeUnavailable
        case "COOLDOWN": return .cooldown
        case "DAILY_LIMIT": return .dailyLimit
        case "MINUTE_LIMIT": return .minuteLimit
        case "FILTER_UNAVAILABLE": return .filterUnavailable
        case "INVALID_PARENT_COMMENT": return .invalidParent
        case "PARENT_IS_REPLY": return .parentIsReply
        case "SORT_DISABLED": return .sortDisabled
        case "COMMENT_LIKES_DISABLED": return .commentLikesDisabled
        default:
            if reason.hasPrefix("FILTER_") { return .filterRejected }
            return nil
        }
    }

    private static func from(httpStatus: Int, reason: String?) -> CommunityCommentFailure {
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
