import Foundation
@testable import FXEventAnalyzer

/// 『みんなの分析』I2(コメント・いいね・保存の追加)のテスト用 JSON と値のつくり。
/// コメントの JSON は backend の routes/communityComments.ts と domain/communityPosts.ts の toCommunityCommentItem を読み取りで確認した形
/// (統合ブランチ f332ff53。日付は小数秒なしの Z 付き)。いいね・保存の JSON は routes/communityReactions.ts の counts の形。
/// ios_api_contract_samples.txt にはコメントの実応答が無いため、コメントの JSON は実コードからの組み立て(実 API との decode は未確認)。
enum CommunityCommentFixtures {
    /// アプリの本番のデコーダーと同じ日付の読み方(BackendDate)。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    /// 2026-12-02T01:02:03Z。
    static let sampleDate = Date(timeIntervalSince1970: 1_796_173_323)

    // MARK: コメント一覧

    static let pagePublishedHeldAndFrame = """
    {
      "items": [
        {
          "id": "c0000000-0000-4000-8000-000000000001",
          "post_id": "bbbbbbbb-0000-4000-8000-000000000001",
          "state": "PUBLISHED",
          "body": "参考になります。(サンプル)",
          "author": { "id": "aaaaaaaa-0000-4000-8000-000000000002", "handle": null, "display_name": "ユーザー0002" },
          "is_mine": false,
          "created_at": "2026-12-02T01:02:03Z"
        },
        {
          "id": "c0000000-0000-4000-8000-000000000002",
          "post_id": "bbbbbbbb-0000-4000-8000-000000000001",
          "state": "HELD",
          "body": "確認中のコメント(サンプル)",
          "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": "taro", "display_name": "ユーザー0001" },
          "is_mine": true,
          "created_at": "2026-12-02T01:03:00Z"
        },
        {
          "id": "c0000000-0000-4000-8000-000000000003",
          "state": "MODERATED",
          "created_at": "2026-12-02T01:04:00Z"
        }
      ],
      "next_cursor": "CURSOR-2"
    }
    """

    /// 未知のフィールド・null の作者・未知の state。
    static let pageUnknownFieldsNullsAndUnknownState = """
    {
      "items": [
        {
          "id": "c0000000-0000-4000-8000-000000000011",
          "post_id": "bbbbbbbb-0000-4000-8000-000000000001",
          "state": "PUBLISHED",
          "body": "作者が null のコメント",
          "author": null,
          "is_mine": false,
          "created_at": "2026-12-02T01:02:03Z",
          "future_field": { "x": 1 }
        },
        { "id": "c0000000-0000-4000-8000-000000000012", "state": "SOME_FUTURE_STATE", "created_at": "2026-12-02T01:02:03Z" }
      ],
      "next_cursor": null,
      "future_top_level": true
    }
    """

    static let pageEmptyWithCursor = """
    { "items": [], "next_cursor": "CURSOR-SKIP" }
    """

    static let pageEmptyLast = """
    { "items": [], "next_cursor": null }
    """

    // MARK: コメントの作成(201 / 202)

    static let created201 = """
    {
      "id": "c0000000-0000-4000-8000-000000000021",
      "post_id": "bbbbbbbb-0000-4000-8000-000000000001",
      "state": "PUBLISHED",
      "body": "はじめてのコメント",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
      "is_mine": true,
      "created_at": "2026-12-02T01:02:03Z"
    }
    """

    static let created202Held = """
    {
      "id": "c0000000-0000-4000-8000-000000000022",
      "post_id": "bbbbbbbb-0000-4000-8000-000000000001",
      "state": "HELD",
      "body": "確認中になるコメント",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
      "is_mine": true,
      "created_at": "2026-12-02T01:02:03Z"
    }
    """

    // MARK: いいね・保存の追加

    static let likeAdded = """
    { "liked": true, "like_count": 3 }
    """

    static let likeRemoved = """
    { "liked": false, "like_count": 2 }
    """

    static let saveAdded = """
    { "saved": true, "save_count": 5 }
    """

    // MARK: エラー本文(実クライアント経由のテスト用)

    static let errorCooldown = #"{"error":{"code":"RATE_LIMITED","message":"Too many requests. Please try again later.","reason":"COOLDOWN"}}"#
    static let errorNotFound = #"{"error":{"code":"NOT_FOUND","message":"Post not found."}}"#

    // MARK: 値のつくり

    static func comment(
        _ id: String,
        state: CommunityCommentItemState = .published,
        body: String? = "本文",
        isMine: Bool? = false
    ) -> CommunityCommentItem {
        CommunityCommentItem(
            id: id, postId: "p1", state: state, body: body,
            author: CommunityCommentAuthor(id: "a1", handle: nil, displayName: "ユーザー"),
            isMine: isMine, createdAt: sampleDate
        )
    }

    static func page(_ ids: [String], nextCursor: String?) -> CommunityCommentPage {
        CommunityCommentPage(items: ids.map { comment($0) }, nextCursor: nextCursor)
    }

    static func wrapped(
        _ code: APIErrorCode, status: Int, reason: String, message: String = "m"
    ) -> APIErrorWithReason {
        APIErrorWithReason(
            underlying: .server(code: code, message: message, httpStatus: status), reason: reason, writeMode: nil
        )
    }
}
