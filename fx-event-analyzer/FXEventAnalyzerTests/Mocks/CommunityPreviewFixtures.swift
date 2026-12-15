import Foundation
@testable import FXEventAnalyzer

/// 画面の見た目の書き出し(ScreenPreviewRenderTests)用の、架空のフィード・コメント・お知らせ・アンケート。
/// 実在の人物名は使わない(表示名は「ユーザー+番号」)。
enum CommunityPreviewFixtures {
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        // swiftlint:disable:next force_try
        try! CommunityFeedFixtures.decoder().decode(T.self, from: Data(json.utf8))
    }

    static let postIdCPI = "bbbbbbbb-0000-4000-8000-000000000101"
    static let postIdOwn = "bbbbbbbb-0000-4000-8000-000000000102"
    static let postIdHeld = "bbbbbbbb-0000-4000-8000-000000000103"
    static let postIdNFP = "bbbbbbbb-0000-4000-8000-000000000104"

    static let postCPI = """
    {
      "id": "\(postIdCPI)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "米CPI発表前のUSD/JPY、155円台の攻防",
      "body": "米CPI発表を控えて155円台前半でもみ合い。過去の同イベントでは発表後30分で上下0.6円ほど動くことが多く、事前のポジション調整による振れに注意したい。上値は155.80、下値は154.60を目安に見ています。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000412", "handle": null, "display_name": "ユーザー0412" },
      "is_mine": false,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI(消費者物価指数)", "release_date": "2026-12-16T13:30:00Z" },
      "prediction": null,
      "like_count": 12, "comment_count": 3, "save_count": 5,
      "liked_by_me": true, "saved_by_me": false,
      "created_at": "2026-12-15T01:10:00Z", "edited_at": null, "attachments": []
    }
    """

    static let postOwn = """
    {
      "id": "\(postIdOwn)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "ECB会合後のEUR/USD、戻り売りが優勢か",
      "body": "ECB理事会後に発言がハト派寄りと受け止められ、EUR/USDは1.08台後半から軟化。日足では20日線が上値を抑えており、戻りは限定的とみています。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
      "is_mine": true,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000002", "symbol": "EURUSD" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000102", "name": "ECB政策金利", "release_date": "2026-12-12T13:15:00Z" },
      "prediction": null,
      "like_count": 4, "comment_count": 1, "save_count": 2,
      "liked_by_me": false, "saved_by_me": false,
      "created_at": "2026-12-14T08:20:00Z", "edited_at": null, "attachments": []
    }
    """

    static let postHeld = """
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
      "created_at": "2026-12-15T02:00:00Z", "edited_at": null, "attachments": []
    }
    """

    static let postNFP = """
    {
      "id": "\(postIdNFP)", "state": "PUBLISHED", "kind": "ANALYSIS",
      "title": "米雇用統計の振り返りとGBP/JPYへの波及",
      "body": "雇用統計は非農業部門雇用者数が予想を上回り、ドル買いが先行。クロス円ではGBP/JPYが発表直後に一時100pips近く上昇しましたが、その後は上げ幅の大半を戻しました。発表直後の一方向の動きを追うよりも、5分足で押し目を待つ方が無難だったように思います。",
      "author": { "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユーザー0233" },
      "is_mine": false,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000003", "symbol": "GBPJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000103", "name": "米雇用統計", "release_date": "2026-12-05T13:30:00Z" },
      "prediction": null,
      "like_count": 27, "comment_count": 8, "save_count": 11,
      "liked_by_me": false, "saved_by_me": true,
      "created_at": "2026-12-13T05:45:00Z", "edited_at": "2026-12-13T06:00:00Z", "attachments": []
    }
    """

    static var feedPage: CommunityPostPage {
        decode(CommunityPostPage.self, "{ \"items\": [\(postCPI), \(postOwn), \(postHeld), \(postNFP)], \"next_cursor\": null }")
    }

    static let emptyFeedPage = CommunityPostPage(items: [], nextCursor: nil)

    static let pollList = """
    { "data": [
      {
        "id": "c0000000-0000-4000-8000-000000000101", "kind": "official",
        "question": "今夜の米CPI、市場予想に対する結果はどうなると思いますか?",
        "status": "open", "event_id": null,
        "opens_at": "2026-12-14T00:00:00Z", "closes_at": "2026-12-16T13:00:00Z",
        "options": [
          { "id": "d0000000-0000-4000-8000-000000000101", "label": "予想より上振れ", "position": 0 },
          { "id": "d0000000-0000-4000-8000-000000000102", "label": "予想どおり", "position": 1 },
          { "id": "d0000000-0000-4000-8000-000000000103", "label": "予想より下振れ", "position": 2 }
        ],
        "results_visible": false, "my_option_id": null
      }
    ] }
    """

    static var pollResponse: CommunityPollListResponse { decode(CommunityPollListResponse.self, pollList) }

    static let commentPage = """
    { "items": [
      {
        "id": "c0000000-0000-4000-8000-000000000201", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "155.80は直近の戻り高値ですね。発表直後は私もスプレッドが広がるので様子見にします。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユーザー0233" },
        "is_mine": false, "created_at": "2026-12-15T01:40:00Z"
      },
      {
        "id": "c0000000-0000-4000-8000-000000000202", "post_id": "\(postIdCPI)", "state": "PUBLISHED",
        "body": "過去の発表後30分の値幅、とても参考になります。保存しました。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000518", "handle": null, "display_name": "ユーザー0518" },
        "is_mine": false, "created_at": "2026-12-15T02:05:00Z"
      },
      {
        "id": "c0000000-0000-4000-8000-000000000203", "post_id": "\(postIdCPI)", "state": "HELD",
        "body": "私は下値154.60を割れたら様子を見ます。",
        "author": { "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "ユーザー0001" },
        "is_mine": true, "created_at": "2026-12-15T02:30:00Z"
      }
    ], "next_cursor": null }
    """

    static let pairs = """
    { "items": [
      { "fx_pair_id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY", "base_currency": "USD", "quote_currency": "JPY" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000002", "symbol": "EURUSD", "base_currency": "EUR", "quote_currency": "USD" },
      { "fx_pair_id": "20000000-0000-0000-0000-000000000003", "symbol": "GBPJPY", "base_currency": "GBP", "quote_currency": "JPY" }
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
