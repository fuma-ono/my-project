import Foundation
@testable import FXEventAnalyzer

/// 『みんなの分析』I3(アンケート・お知らせ・アクセス判定・予想の型)のテスト用 JSON と値のつくり。
/// JSON は backend の実コード(routes/communityPolls.ts・communityNotices.ts・communityAccess.ts、
/// domain/communityPosts.ts の toCommunityPostItem)と route のテストの形を読み取りで確認したもの。
/// 日付は秒の小数なし・Z 付き(backend の formatIsoSeconds)。名前・文言は全て【仮】のサンプル。
enum CommunityPollFixtures {
    /// アプリの本番のデコーダーと同じ日付の読み方(BackendDate)。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    static let pollA = "c0000000-0000-4000-8000-000000000001"
    static let pollB = "c0000000-0000-4000-8000-000000000002"
    static let optionUp = "d0000000-0000-4000-8000-000000000001"
    static let optionDown = "d0000000-0000-4000-8000-000000000002"

    // MARK: アンケート

    /// 受付中・未投票(results_visible = false なので results のキーが無い)。
    static let pollOpenUnvoted = """
    {
      "id": "c0000000-0000-4000-8000-000000000001",
      "kind": "official",
      "question": "米CPIの結果はどうなると思いますか?(サンプル)",
      "status": "open",
      "event_id": null,
      "opens_at": "2026-12-01T00:00:00Z",
      "closes_at": "2026-12-20T09:00:00Z",
      "options": [
        { "id": "d0000000-0000-4000-8000-000000000001", "label": "上振れ(サンプル)", "position": 0 },
        { "id": "d0000000-0000-4000-8000-000000000002", "label": "下振れ(サンプル)", "position": 1 }
      ],
      "results_visible": false,
      "my_option_id": null
    }
    """

    /// 投票後(201 の応答と同じ形)。総票数 4 の小標本: 票数だけで percentage は null。
    static let pollVotedSmallSample = """
    {
      "id": "c0000000-0000-4000-8000-000000000001",
      "kind": "official",
      "question": "米CPIの結果はどうなると思いますか?(サンプル)",
      "status": "open",
      "event_id": "e0000000-0000-4000-8000-000000000001",
      "opens_at": "2026-12-01T00:00:00Z",
      "closes_at": "2026-12-20T09:00:00Z",
      "options": [
        { "id": "d0000000-0000-4000-8000-000000000001", "label": "上振れ(サンプル)", "position": 0 },
        { "id": "d0000000-0000-4000-8000-000000000002", "label": "下振れ(サンプル)", "position": 1 }
      ],
      "results_visible": true,
      "my_option_id": "d0000000-0000-4000-8000-000000000001",
      "results": {
        "total_votes": 4,
        "small_sample": true,
        "options": [
          { "option_id": "d0000000-0000-4000-8000-000000000001", "votes": 3, "percentage": null },
          { "option_id": "d0000000-0000-4000-8000-000000000002", "votes": 1, "percentage": null }
        ]
      }
    }
    """

    /// 締切済み・未投票でも結果が見える(総票数 11 = 十分な標本。小数 1 桁の割合)。
    static let pollClosedWithPercentages = """
    {
      "id": "c0000000-0000-4000-8000-000000000002",
      "kind": "official",
      "question": "先月の雇用統計は予想より強かったですか?(サンプル)",
      "status": "closed",
      "event_id": null,
      "opens_at": "2026-11-01T00:00:00Z",
      "closes_at": "2026-11-10T00:00:00Z",
      "options": [
        { "id": "d0000000-0000-4000-8000-000000000001", "label": "はい(サンプル)", "position": 0 },
        { "id": "d0000000-0000-4000-8000-000000000002", "label": "いいえ(サンプル)", "position": 1 }
      ],
      "results_visible": true,
      "my_option_id": null,
      "results": {
        "total_votes": 11,
        "small_sample": false,
        "options": [
          { "option_id": "d0000000-0000-4000-8000-000000000001", "votes": 8, "percentage": 72.7 },
          { "option_id": "d0000000-0000-4000-8000-000000000002", "votes": 3, "percentage": 27.3 }
        ]
      }
    }
    """

    /// 未知の status・未知のフィールド・空の options・結果の option の未知のキー(全て読み飛ばす / .unknown)。
    static let pollUnknownsAndExtras = """
    {
      "id": "c0000000-0000-4000-8000-000000000003",
      "kind": "future_kind",
      "question": "未来の形(サンプル)",
      "status": "scheduled",
      "event_id": null,
      "opens_at": "2026-12-01T00:00:00Z",
      "closes_at": "2026-12-02T00:00:00Z",
      "options": [],
      "results_visible": false,
      "my_option_id": null,
      "some_new_field": { "a": 1 }
    }
    """

    static let pollListTwo = "{ \"data\": [" + pollOpenUnvoted + ", " + pollClosedWithPercentages + "] }"

    static let pollListEmpty = """
    { "data": [] }
    """

    // MARK: お知らせ

    static let noticePageTwoWithMore = """
    {
      "items": [
        {
          "id": "00000000-0000-4000-8000-000000000003",
          "notice_key": "post_removed.spam",
          "target_type": "post",
          "target_id": "33333333-3333-4333-8333-333333333333",
          "created_at": "2026-12-01T00:03:00Z",
          "read_at": "2026-12-01T01:00:00Z"
        },
        {
          "id": "00000000-0000-4000-8000-000000000001",
          "notice_key": "user_warned",
          "target_type": null,
          "target_id": null,
          "created_at": "2026-12-01T00:01:00Z",
          "read_at": null
        }
      ],
      "unread_count": 1,
      "has_more": true,
      "next_offset": 2
    }
    """

    static let noticePageLast = """
    {
      "items": [
        {
          "id": "00000000-0000-4000-8000-000000000009",
          "notice_key": "brand_new_action.some_reason",
          "target_type": "future_target",
          "target_id": null,
          "created_at": "2026-11-30T00:00:00Z",
          "read_at": null,
          "extra": true
        }
      ],
      "unread_count": 2,
      "has_more": false,
      "next_offset": null
    }
    """

    static let noticePageEmpty = """
    { "items": [], "unread_count": 0, "has_more": false, "next_offset": null }
    """

    static let noticeReadResponse = """
    { "id": "00000000-0000-4000-8000-000000000001", "read_at": "2026-12-03T10:00:00Z" }
    """

    // MARK: アクセス判定

    static let accessOpenAllowed = """
    { "mode": "open", "can_post": true, "can_comment": true, "reason": null, "write_mode": "open" }
    """

    static let accessNotInvited = """
    { "mode": "invite_only", "can_post": false, "can_comment": false, "reason": "NOT_INVITED", "write_mode": "open" }
    """

    static let accessWritesPausedPostsOnly = """
    { "mode": "open", "can_post": false, "can_comment": true, "reason": "WRITES_PAUSED", "write_mode": "paused_posts" }
    """

    static let accessWriteModeUnavailable = """
    { "mode": "open", "can_post": false, "can_comment": false, "reason": "WRITE_MODE_UNAVAILABLE", "write_mode": null }
    """

    static let accessTermsNotAccepted = """
    { "mode": "open", "can_post": false, "can_comment": false, "reason": "TERMS_NOT_ACCEPTED", "write_mode": "open" }
    """

    static let accessAccountRestricted = """
    { "mode": "open", "can_post": false, "can_comment": false, "reason": "ACCOUNT_RESTRICTED", "write_mode": "open" }
    """

    /// 未知の mode・write_mode・reason(将来の追加)でも decode は失敗しない。
    static let accessUnknownValues = """
    { "mode": "waitlist", "can_post": false, "can_comment": false, "reason": "SOMETHING_NEW", "write_mode": "paused_some", "extra": 1 }
    """

    // MARK: 予想(投稿の中の prediction)

    static let predictionUp30 = """
    { "direction": "UP", "window_minutes": 30, "status": "UNVERIFIED" }
    """

    // MARK: 値のつくり

    static func option(_ id: String, _ label: String, position: Int) -> CommunityPollOption {
        CommunityPollOption(id: id, label: label, position: position)
    }

    static func poll(
        _ id: String,
        status: CommunityPollStatus = .open,
        myOptionId: String? = nil,
        results: CommunityPollResults? = nil
    ) -> CommunityPoll {
        CommunityPoll(
            id: id, kind: "official", question: "質問(サンプル)", status: status, eventId: nil,
            opensAt: Date(timeIntervalSince1970: 1_764_000_000), closesAt: Date(timeIntervalSince1970: 1_765_000_000),
            options: [option(optionUp, "上", position: 0), option(optionDown, "下", position: 1)],
            resultsVisible: myOptionId != nil || status == .closed, myOptionId: myOptionId, results: results
        )
    }

    static func notice(_ id: String, read: Bool = false, key: String = "post_hidden") -> CommunityNoticeItem {
        CommunityNoticeItem(
            id: id, noticeKey: CommunityNoticeKey(raw: key), targetType: .post, targetId: nil,
            createdAt: Date(timeIntervalSince1970: 1_764_000_000),
            readAt: read ? Date(timeIntervalSince1970: 1_764_000_500) : nil
        )
    }

    static func noticePage(_ ids: [String], unread: Int, nextOffset: Int?) -> CommunityNoticePage {
        CommunityNoticePage(
            items: ids.map { notice($0) }, unreadCount: unread, hasMore: nextOffset != nil, nextOffset: nextOffset
        )
    }

    static func access(
        mode: CommunityAccessMode = .open,
        canPost: Bool,
        canComment: Bool,
        reason: CommunityAccessReason?,
        writeMode: CommunityAccessWriteMode? = .open,
        features: CommunityFeaturesPayload? = nil
    ) -> CommunityAccessResponse {
        CommunityAccessResponse(mode: mode, canPost: canPost, canComment: canComment, reason: reason, writeMode: writeMode, features: features)
    }

    /// アプリの本番の API エラーの形(reason つき)。
    static func wrapped(_ code: APIErrorCode, _ status: Int, reason: String) -> APIErrorWithReason {
        APIErrorWithReason(
            underlying: .server(code: code, message: "m", httpStatus: status), reason: reason, writeMode: nil
        )
    }
}

/// 送信の直前に呼ばれる処理(@MainActor)を差し込める API クライアント。楽観的更新の途中の状態を観測するために使う。
final class CommunityPollObservingAPIClient: APIClient {
    var onSend: (@MainActor () -> Void)?
    var result: Any

    init(result: Any) {
        self.result = result
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        if let onSend {
            await onSend()
        }
        if let error = result as? Error {
            throw error
        }
        guard let typed = result as? T else {
            throw APIError.decoding("CommunityPollObservingAPIClient: result does not match requested type \(T.self)")
        }
        return typed
    }
}
