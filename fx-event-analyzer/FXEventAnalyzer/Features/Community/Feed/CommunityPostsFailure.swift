import Foundation

/// フィルタ(内容チェック)で止められた理由。422 の reason(FILTER_*)から。
enum CommunityPostFilterReason: Equatable {
    /// FILTER_CONTACT(連絡先)。
    case contact
    /// FILTER_URL(許可されていない URL)。
    case url
    /// FILTER_NG_WORD(通常は保留。編集・表示名では拒否)。
    case ngWord
    /// FILTER_ASSERTION(断定的な表現)。
    case assertion
    /// FILTER_DUPLICATE(同じ文章の連続投稿)。
    case duplicate
    /// FILTER_REJECTED など、上のどれでもない FILTER_*。
    case other
}

/// 『みんなの分析』I1(フィード・投稿の作成・編集・削除)で起きうる失敗の分類。
/// reason は backend の実コードで確認した値(authorization/community.ts・communityAllowlist.ts・domain/communityWriteMode.ts・
/// services/communityContentFilter.ts・repositories/communityPostsRepository.ts・routes/communityPosts.ts)。
/// `from(_:reason:)` は先頭で `APIErrorWithReason` を unwrap し、`underlying` と `reason` で分類する(I4 の CommunityModerationFailure.from と同じ)。
/// reason が優先、無ければ APIErrorCode、それも無ければ HTTP ステータス。保留(202 の HELD)は失敗ではなく、成功の応答の state で判断する。
enum CommunityPostsFailure: Equatable {
    /// API_BASE_URL 未設定(APIError.notConfigured)。
    case notConfigured
    /// 401。ログインが必要。
    case loginRequired
    /// 403 + ACCOUNT_RESTRICTED。
    case accountRestricted
    /// 403 + NOT_INVITED(招待制ベータの許可リスト外。書き込みだけが対象)。
    case notInvited
    /// 403 + TERMS_NOT_ACCEPTED(規約の再同意が必要。応答の required_version はここでは読まない)。
    case termsNotAccepted
    /// 403(reason 不明)。
    case forbidden
    /// 503 + WRITES_PAUSED(書き込み停止。読み取りは動く)。
    case writesPaused
    /// 503 + WRITE_MODE_UNAVAILABLE(スイッチ自体の失敗。fail-closed)。
    case writeModeUnavailable
    /// 429 + COOLDOWN(連続投稿。投稿は 60 秒)。
    case cooldown
    /// 429 + DAILY_LIMIT(1 日の投稿数の上限)。
    case dailyLimit
    /// 429(reason なし・上の 2 つ以外)。
    case rateLimited
    /// 422 + FILTER_*(内容チェックで投稿できない)。
    case filterRejected(CommunityPostFilterReason)
    /// 503 + FILTER_UNAVAILABLE(内容チェックが使えない。fail-closed)。
    case filterUnavailable
    /// 403 + EDIT_WINDOW_EXPIRED(編集できるのは投稿から 15 分以内)。
    case editWindowExpired
    /// 403 + POST_NOT_EDITABLE(公開中・確認中以外は編集できない)。
    case postNotEditable
    /// 422 + FX_PAIR_NOT_FOUND。
    case pairNotFound
    /// 422 + EVENT_NOT_FOUND。
    case eventNotFound
    /// 422 + PREDICTIONS_DISABLED(予想の受付が止まっている。フラグ OFF)。
    case predictionsDisabled
    /// reason が PREDICTION_*(予想の受付の拒否・上限・重複)。作成 UI には出ないが分類は用意する。
    case predictionRejected
    /// 404。
    case notFound
    /// 409(reason が PREDICTION_* 以外)。
    case conflict
    /// 422(reason 不明)。入力の形・長さの不備を含む。
    case invalid
    /// 通信エラー(APIError.transport とそれ以外のエラー)。
    case network
    /// 上のどれでもないサーバー側の失敗(5xx・読み取れない応答)。
    case server

    /// 任意のエラー → 分類。`reason` は error.reason(取得できるときだけ)。
    static func from(_ error: Error, reason: String? = nil) -> CommunityPostsFailure {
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
    static func failure(forReason reason: String?) -> CommunityPostsFailure? {
        guard let reason else { return nil }
        switch reason {
        case "NOT_INVITED": return .notInvited
        case "ACCOUNT_RESTRICTED": return .accountRestricted
        case "TERMS_NOT_ACCEPTED": return .termsNotAccepted
        case "WRITES_PAUSED": return .writesPaused
        case "WRITE_MODE_UNAVAILABLE": return .writeModeUnavailable
        case "COOLDOWN": return .cooldown
        case "DAILY_LIMIT": return .dailyLimit
        case "EDIT_WINDOW_EXPIRED": return .editWindowExpired
        case "POST_NOT_EDITABLE": return .postNotEditable
        case "FX_PAIR_NOT_FOUND": return .pairNotFound
        case "EVENT_NOT_FOUND": return .eventNotFound
        case "PREDICTIONS_DISABLED": return .predictionsDisabled
        case "FILTER_CONTACT": return .filterRejected(.contact)
        case "FILTER_URL": return .filterRejected(.url)
        case "FILTER_NG_WORD": return .filterRejected(.ngWord)
        case "FILTER_ASSERTION": return .filterRejected(.assertion)
        case "FILTER_DUPLICATE": return .filterRejected(.duplicate)
        case "FILTER_UNAVAILABLE": return .filterUnavailable
        default:
            if reason.hasPrefix("PREDICTION_") { return .predictionRejected }
            if reason.hasPrefix("FILTER_") { return .filterRejected(.other) }
            return nil
        }
    }

    private static func from(httpStatus: Int, reason: String?) -> CommunityPostsFailure {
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
