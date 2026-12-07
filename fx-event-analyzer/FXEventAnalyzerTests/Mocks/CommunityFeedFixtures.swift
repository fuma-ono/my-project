import Foundation
@testable import FXEventAnalyzer

/// 『みんなの分析』I1(フィード・投稿)のテスト用 JSON と値のつくり。
/// JSON は統合ブランチ f332ff53 の backend の実応答の例(ios_api_contract_samples.txt の No.29・34・37〜40 と、
/// routes/communityFilters.ts のテストの形)を写したもの(架空データ。日付は小数秒なしの Z 付き)。
enum CommunityFeedFixtures {
    /// アプリの本番のデコーダーと同じ日付の読み方(BackendDate)。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    // MARK: 投稿

    /// 実応答 No.29 の 3 件(予想つき公開・非表示の枠・削除済みの枠)+ next_cursor。
    static let pageWithFrames = """
    {
      "items": [
        {
          "id": "bbbbbbbb-0000-4000-8000-000000000001",
          "state": "PUBLISHED",
          "kind": "PREDICTION",
          "title": null,
          "body": "本文",
          "author": { "id": "aaaaaaaa-0000-4000-8000-000000000002", "handle": null, "display_name": "ユーザー0002" },
          "is_mine": false,
          "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
          "event": { "id": "eeeeeeee-0000-4000-8000-000000000001", "name": "米雇用統計", "release_date": "2026-12-05T13:30:00Z" },
          "prediction": { "direction": "UP", "window_minutes": 30, "status": "UNVERIFIED" },
          "like_count": 2,
          "comment_count": 1,
          "save_count": 0,
          "liked_by_me": false,
          "saved_by_me": false,
          "created_at": "2026-12-02T01:02:03Z",
          "edited_at": null,
          "attachments": []
        },
        { "id": "bbbbbbbb-0000-4000-8000-000000000002", "state": "MODERATED", "created_at": "2026-12-02T01:02:03Z" },
        { "id": "bbbbbbbb-0000-4000-8000-000000000003", "state": "DELETED_BY_AUTHOR", "created_at": "2026-12-02T01:02:03Z" }
      ],
      "next_cursor": "CURSOR-2"
    }
    """

    /// 実応答 No.34(author・fx_pair・event・prediction が null の分析の投稿)。
    static let pageWithNulls = """
    {
      "items": [
        {
          "id": "bbbbbbbb-0000-4000-8000-000000000001",
          "state": "PUBLISHED",
          "kind": "ANALYSIS",
          "title": "タイトル",
          "body": "本文",
          "author": null,
          "is_mine": false,
          "fx_pair": null,
          "event": null,
          "prediction": null,
          "like_count": 2,
          "comment_count": 1,
          "save_count": 0,
          "liked_by_me": false,
          "saved_by_me": false,
          "created_at": "2026-12-02T01:02:03Z",
          "edited_at": null,
          "attachments": []
        }
      ],
      "next_cursor": null
    }
    """

    /// 実応答 No.31 と同じ形(items が空で next_cursor だけがある)。
    static let pageEmptyWithCursor = """
    { "items": [], "next_cursor": "CURSOR-SKIP" }
    """

    static let pageEmptyLast = """
    { "items": [], "next_cursor": null }
    """

    /// 自分の確認中の投稿(POST の 202 の応答。edited_at あり、未知のフィールド・未知の kind・未知の state を含む別の項目つき)。
    static let heldOwnPost = """
    {
      "id": "bbbbbbbb-0000-4000-8000-0000000000aa",
      "state": "HELD",
      "kind": "ANALYSIS",
      "title": "確認中のタイトル",
      "body": "確認中の本文",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
      "is_mine": true,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000001", "name": null, "release_date": "2026-12-05T13:30:00Z" },
      "prediction": null,
      "like_count": 0,
      "comment_count": 0,
      "save_count": 0,
      "liked_by_me": false,
      "saved_by_me": false,
      "created_at": "2026-12-02T01:02:03Z",
      "edited_at": "2026-12-02T01:05:00Z",
      "attachments": [],
      "some_future_field": { "a": 1 }
    }
    """

    static let futureValuesPost = """
    {
      "id": "bbbbbbbb-0000-4000-8000-0000000000bb",
      "state": "SOME_FUTURE_STATE",
      "kind": "SOME_FUTURE_KIND",
      "created_at": "2026-12-02T01:02:03.123456+00:00"
    }
    """

    // MARK: 絞り込み

    static let pairs = """
    {
      "items": [
        { "fx_pair_id": "p1", "symbol": "EURUSD", "base_currency": "EUR", "quote_currency": "USD" },
        { "fx_pair_id": "p2", "symbol": "USDJPY", "base_currency": "USD", "quote_currency": "JPY" }
      ]
    }
    """

    static let filterEvents = """
    {
      "scope": "with_posts",
      "items": [
        { "event_id": "e2", "name": "US NFP", "country_code": "US", "currency_code": "USD", "date": "2030-01-08", "post_count": 5 }
      ]
    }
    """

    static let predictableEvents = """
    {
      "prediction_deadline_minutes": 15,
      "items": [
        {
          "id": "ok2",
          "name": "US CPI",
          "country_code": "US",
          "currency_code": "USD",
          "date": "2030-01-10",
          "fx_pairs": [ { "fx_pair_id": "p2", "symbol": "USDJPY" } ],
          "window_minutes": [15, 30, 60]
        }
      ]
    }
    """

    // MARK: 値のつくり

    static let sampleDate = Date(timeIntervalSince1970: 1_764_000_000)

    static func post(
        _ id: String,
        state: CommunityPostState = .published,
        title: String? = "タイトル",
        body: String? = "本文",
        isMine: Bool? = false,
        createdAt: Date = sampleDate
    ) -> CommunityPost {
        CommunityPost(
            id: id, state: state, kind: .analysis, title: title, body: body, author: nil, isMine: isMine,
            fxPair: nil, event: nil, prediction: nil, likeCount: 0, commentCount: 0, saveCount: 0,
            likedByMe: false, savedByMe: false, createdAt: createdAt, editedAt: nil, attachments: []
        )
    }

    static func page(_ ids: [String], nextCursor: String?) -> CommunityPostPage {
        CommunityPostPage(items: ids.map { post($0) }, nextCursor: nextCursor)
    }

    /// APIErrorWithReason を作る(community/ の経路で reason があるときに実クライアントが投げる形)。
    static func wrapped(code: APIErrorCode, status: Int, reason: String, writeMode: String? = nil) -> APIErrorWithReason {
        APIErrorWithReason(
            underlying: .server(code: code, message: "m", httpStatus: status),
            reason: reason,
            writeMode: writeMode
        )
    }
}
