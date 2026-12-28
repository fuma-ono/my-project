import Foundation
@testable import FXEventAnalyzer

/// 画面の見た目の書き出し(ScreenPreviewRenderTests)用の、架空のフィード・コメント・お知らせ・アンケート。
/// 実在の人物名は使わない(表示名は「ユーザー+番号」)。
enum CommunityPreviewFixtures {
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        // swiftlint:disable:next force_try
        try! CommunityFeedFixtures.decoder().decode(T.self, from: Data(json.utf8))
    }

    /// 現在から相対の時刻(「2時間前」「残り 2日」が実行日に依らず同じになる)。
    static func iso(hoursFromNow hours: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(hours * 3600))
    }

    static let postIdCPI = "bbbbbbbb-0000-4000-8000-000000000101"
    static let postIdOwn = "bbbbbbbb-0000-4000-8000-000000000102"
    static let postIdHeld = "bbbbbbbb-0000-4000-8000-000000000103"
    static let postIdNFP = "bbbbbbbb-0000-4000-8000-000000000104"

    static var postCPI: String { """
    {
      "id": "\(postIdCPI)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "米CPI発表後の値動きについて\\n15分後の方向を上と予想します",
      "body": "インフレ指標が市場予想を上回った場合の\\n過去の値動きを見て、上方向を想定しています。\\n根拠: 直近3回の同じ指標の発表後の値動き。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000412", "handle": null, "display_name": "FXトレーダーK", "follower_count": 128, "following_count": 12, "followed_by_me": false },
      "is_mine": false,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI", "release_date": "2026-12-16T13:30:00Z" },
      "prediction": { "direction": "UP", "window_minutes": 15, "status": null },
      "like_count": 342, "comment_count": 48, "save_count": 5,
      "liked_by_me": false, "saved_by_me": false,
      "created_at": "\(iso(hoursFromNow: -2))", "edited_at": null,
      "attachments": [ { "thumbnail_url": "" } ],
      "focus_price_band": { "low": "149.5", "high": "150" }
    }
    """ }

    static var postOwn: String { """
    {
      "id": "\(postIdOwn)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "欧州の景気指標と発表後の動きの見方",
      "body": "ドイツの製造業PMIが予想を下回りました。\\n発表後は下方向に動く場面を想定しています。\\n根拠: 直近の発表後の値動き。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "為替の森", "follower_count": 64, "following_count": 30, "followed_by_me": true },
      "is_mine": false,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000002", "symbol": "EURUSD" },
      "event": null,
      "prediction": { "direction": "DOWN", "window_minutes": 15, "status": null },
      "like_count": 210, "comment_count": 35, "save_count": 2,
      "liked_by_me": false, "saved_by_me": false,
      "created_at": "\(iso(hoursFromNow: -3))", "edited_at": null, "attachments": []
    }
    """ }

    static var postHeld: String { """
    {
      "id": "\(postIdHeld)", "state": "HELD", "kind": "ANALYSIS",
      "title": "日銀会合前のポジション整理について",
      "body": "来週の日銀会合を前に、円ショートの巻き戻しが出やすい時間帯をまとめました。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
      "is_mine": true,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": null,
      "prediction": null,
      "like_count": 0, "comment_count": 0, "save_count": 0,
      "liked_by_me": false, "saved_by_me": false,
      "created_at": "\(iso(hoursFromNow: -1))", "edited_at": null, "attachments": []
    }
    """ }

    static var postNFP: String { """
    {
      "id": "\(postIdNFP)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "米雇用統計の振り返りとGBP/JPYへの波及",
      "body": "雇用統計は非農業部門雇用者数が予想を上回り、ドル買いが先行。クロス円ではGBP/JPYが発表直後に一時100pips近く上昇しましたが、その後は上げ幅の大半を戻しました。発表直後の一方向の動きを追うよりも、5分足で押し目を待つ方が無難だったように思います。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユーザー0233", "follower_count": 5, "following_count": 8, "followed_by_me": false },
      "is_mine": false,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000003", "symbol": "GBPJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000103", "name": "米雇用統計", "release_date": "2026-12-05T13:30:00Z" },
      "prediction": null,
      "like_count": 27, "comment_count": 8, "save_count": 11,
      "liked_by_me": false, "saved_by_me": true,
      "created_at": "\(iso(hoursFromNow: -26))", "edited_at": "\(iso(hoursFromNow: -25))", "attachments": []
    }
    """ }

    static var feedPage: CommunityPostPage {
        decode(CommunityPostPage.self, "{ \"items\": [\(postCPI), \(postOwn), \(postHeld), \(postNFP)], \"next_cursor\": null }")
    }

    static let emptyFeedPage = CommunityPostPage(items: [], nextCursor: nil)

    static var pollList: String { """
    { "data": [
      {
        "id": "c0000000-0000-4000-8000-000000000101", "kind": "official",
        "question": "次回FOMCはどうなる?",
        "status": "open", "event_id": null,
        "opens_at": "\(iso(hoursFromNow: -24))", "closes_at": "\(iso(hoursFromNow: 49))",
        "options": [
          { "id": "d0000000-0000-4000-8000-000000000101", "label": "利下げ", "position": 0 },
          { "id": "d0000000-0000-4000-8000-000000000102", "label": "据え置き", "position": 1 },
          { "id": "d0000000-0000-4000-8000-000000000103", "label": "利上げ", "position": 2 }
        ],
        "results_visible": false, "my_option_id": null
      }
    ] }
    """ }

    static var pollResponse: CommunityPollListResponse { decode(CommunityPollListResponse.self, pollList) }

    static var commentPage: String { """
    { "items": [
      {
        "id": "c0000000-0000-4000-8000-000000000201", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "同じ見方です。発表後2分の動きを確認してから考えます。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユキ" },
        "is_mine": false, "created_at": "\(iso(hoursFromNow: -1))",
        "like_count": 12, "liked_by_me": false, "reply_count": 2, "parent_comment_id": null
      },
      {
        "id": "c0000000-0000-4000-8000-000000000202", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "利下げ回数の見通しは分かれていますね。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000518", "handle": null, "display_name": "ポンド太郎" },
        "is_mine": false, "created_at": "\(iso(hoursFromNow: -1))",
        "like_count": 5, "liked_by_me": true, "reply_count": 0, "parent_comment_id": null
      }
    ], "next_cursor": null }
    """ }

    /// 返信(古い順)。親は commentPage の 1 件目(reply_count 2)。
    static var replyPage: String { """
    { "items": [
      {
        "id": "c0000000-0000-4000-8000-000000000211", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "発表直後は値が飛ぶので、私も少し待ちます。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000518", "handle": null, "display_name": "ポンド太郎", "bio": "雇用統計が得意" },
        "is_mine": false, "created_at": "\(iso(hoursFromNow: -0.8))",
        "parent_comment_id": "c0000000-0000-4000-8000-000000000201", "like_count": 3, "liked_by_me": false
      },
      {
        "id": "c0000000-0000-4000-8000-000000000212", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "なるほど、参考になります。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユキ" },
        "is_mine": false, "created_at": "\(iso(hoursFromNow: -0.5))",
        "parent_comment_id": "c0000000-0000-4000-8000-000000000201", "like_count": 0, "liked_by_me": false
      }
    ], "next_cursor": null }
    """ }

    static let pairs = """
    { "items": [
      { "fx_pair_id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY", "base_currency": "USD", "quote_currency": "JPY" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000002", "symbol": "EURUSD", "base_currency": "EUR", "quote_currency": "USD" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000003", "symbol": "GBPJPY", "base_currency": "GBP", "quote_currency": "JPY" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000004", "symbol": "EURJPY", "base_currency": "EUR", "quote_currency": "JPY" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000005", "symbol": "GBPUSD", "base_currency": "GBP", "quote_currency": "USD" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000006", "symbol": "AUDUSD", "base_currency": "AUD", "quote_currency": "USD" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000007", "symbol": "USDCAD", "base_currency": "USD", "quote_currency": "CAD" }
    ] }
    """

    static let filterEvents = """
    { "scope": "with_posts", "items": [
      { "event_id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI(消費者物価指数)", "country_code": "US", "currency_code": "USD", "date": "2026-12-16", "post_count": 6 },
      { "event_id": "eeeeeeee-0000-4000-8000-000000000103", "name": "米雇用統計", "country_code": "US", "currency_code": "USD", "date": "2026-12-05", "post_count": 9 }
    ] }
    """

    /// フィード・投稿詳細・アンケート・お知らせ(未読 2 件)・投稿の選択肢まで登録した、投稿できる状態の利用者のクライアント。
    static func client(feed: Result<Any, Error> = .success(feedPage), canPost: Bool = true) -> ScriptedAPIClient {
        let client = ScriptedAPIClient()
        client.script(.get, "community/posts", [feed])
        client.script(.get, "community/polls", value: pollResponse)
        client.script(.get, "community/me/access", value: CommunityPollFixtures.access(
            canPost: canPost, canComment: canPost, reason: canPost ? nil : .termsNotAccepted
        ))
        client.script(.get, "community/me/notices", value: CommunityPollFixtures.noticePage(
            ["00000000-0000-4000-8000-000000000011", "00000000-0000-4000-8000-000000000012"], unread: 2, nextOffset: nil
        ))
        client.script(.get, "community/filters/pairs", value: decode(CommunityPairFilterResponse.self, pairs))
        client.script(.get, "community/filters/events", value: decode(CommunityEventFilterResponse.self, filterEvents))
        client.script(.get, "community/posts/\(postIdCPI)", value: decode(CommunityPost.self, postCPI))
        client.script(.get, "community/posts/\(postIdCPI)/comments", value: decode(CommunityCommentPage.self, commentPage))
        client.script(.get, "community/comments/c0000000-0000-4000-8000-000000000201/replies", value: decode(CommunityCommentPage.self, replyPage))
        return client
    }

    /// 初めての利用者(作者の行が無く、規約も未同意)。
    static func newUserClient() -> ScriptedAPIClient {
        let client = client(canPost: false)
        client.script(.get, "community/me", [.failure(APIError.server(code: .notFound, message: "m", httpStatus: 404))])
        client.script(.put, "community/me", value: CommunityMeProfileResponse(
            id: "11111111-1111-4111-8111-111111111111", handle: nil, displayName: "為替ウォッチャー", status: "active",
            termsVersion: nil, termsAcceptedAt: nil, latestTermsVersion: 2
        ))
        return client
    }
}
