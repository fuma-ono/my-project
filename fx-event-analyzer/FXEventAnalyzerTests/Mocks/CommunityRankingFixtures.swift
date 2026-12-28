import Foundation
@testable import FXEventAnalyzer

/// ランキング・分析履歴・アプリの分析との比較(api-design.md 44 章の応答の形)の架空のデータ。
/// 表示名は「ユーザー+番号」などの架空のもの。数値は見た目の確認用で、実在の成績ではない。
enum CommunityRankingFixtures {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        // swiftlint:disable:next force_try
        try! decoder().decode(T.self, from: Data(json.utf8))
    }

    static let authorK = #"{ "id": "aaaaaaaa-0000-4000-8000-000000000412", "handle": null, "display_name": "FXトレーダーK", "bio": "米指標の発表後の値動きを中心に分析しています。", "followed_by_me": false }"#
    static let authorMe = #"{ "id": "aaaaaaaa-0000-4000-8000-000000000001", "handle": null, "display_name": "為替の森" }"#
    static let author233 = #"{ "id": "aaaaaaaa-0000-4000-8000-000000000233", "handle": null, "display_name": "ユーザー0233", "bio": "ドル円とクロス円を日足で見ています。", "followed_by_me": true }"#

    // MARK: ランキング

    static var popularity: String { """
    {
      "type": "popularity", "status": "READY", "reason": null, "min_graded": null, "follower_data": "PREPARING",
      "items": [
        { "rank": 1, "author": \(authorK), "is_me": false,
          "metrics": { "score": 342, "like_total": 342, "follower_count": 0, "post_count": 18 } },
        { "rank": 2, "author": \(authorMe), "is_me": true,
          "metrics": { "score": 210, "like_total": 210, "follower_count": 0, "post_count": 9 } },
        { "rank": 3, "author": \(author233), "is_me": false,
          "metrics": { "score": 27, "like_total": 27, "follower_count": 0, "post_count": 4 } }
      ]
    }
    """ }


    /// デザイン画像と同じ 5 行(いいね数・一言・フォロー状態つき)。見た目の確認用。
    static var popularityDesign: String {
        let authors = [
            ("FXトレーダーK", "テクニカルとファンダメンタルズの両方から分析するのが得意です。", "false", 2842),
            ("為替の森", "経済指標を中心に分析しています。", "false", 2120),
            ("ユーザー0233", "チャート分析が得意です。", "false", 1870),
            ("Market Master", "長期的な視点で分析しています。", "false", 1523),
            ("FX好きネコ", "初心者にも分かりやすい分析を心がけています。", "true", 1210)
        ]
        let rows = authors.enumerated().map { index, a in
            """
            { "rank": \(index + 1), "author": { "id": "aaaaaaaa-0000-4000-8000-00000000060\(index)", "handle": null, "display_name": "\(a.0)", "bio": "\(a.1)", "followed_by_me": \(a.2) }, "is_me": false,
              "metrics": { "score": \(a.3), "like_total": \(a.3), "follower_count": 0, "post_count": 9 } }
            """
        }.joined(separator: ",\n")
        return """
        { "type": "popularity", "status": "READY", "reason": null, "min_graded": null, "follower_data": "PREPARING", "items": [\(rows)] }
        """
    }

    static var streak: String { """
    {
      "type": "streak", "status": "READY", "reason": null, "min_graded": null, "follower_data": null,
      "items": [
        { "rank": 1, "author": \(authorMe), "is_me": true,
          "metrics": { "current_streak": 12, "longest_streak": 12, "active_weeks": 14 } },
        { "rank": 2, "author": \(authorK), "is_me": false,
          "metrics": { "current_streak": 5, "longest_streak": 9, "active_weeks": 20 } }
      ]
    }
    """ }

    static var accuracyPreparing: String { """
    { "type": "accuracy", "status": "PREPARING", "reason": "PREDICTIONS_OFF", "min_graded": 5, "follower_data": null, "items": [] }
    """ }

    static var accuracyReady: String { """
    {
      "type": "accuracy", "status": "READY", "reason": null, "min_graded": 5, "follower_data": null,
      "items": [
        { "rank": 1, "author": \(authorK), "is_me": false,
          "metrics": { "hit_rate": 83.3, "graded": 6, "hits": 5, "misses": 1, "draws": 2 } },
        { "rank": 2, "author": \(authorMe), "is_me": true,
          "metrics": { "hit_rate": 60, "graded": 5, "hits": 3, "misses": 2, "draws": 0 } }
      ]
    }
    """ }

    static var rankingEmpty: String { """
    { "type": "popularity", "status": "EMPTY", "reason": null, "min_graded": null, "follower_data": "AVAILABLE", "items": [] }
    """ }

    // MARK: 作者のプロフィール

    static var profile: String { """
    {
      "author": \(authorK), "is_me": false, "status": "READY", "reason": null,
      "stats": { "post_count": 18, "follower_count": null,
                 "streak": { "current_streak": 5, "longest_streak": 9, "active_weeks": 20 } },
      "strengths": {
        "pairs": [ { "key": "p1", "label": "USDJPY", "post_count": 11 }, { "key": "p2", "label": "EURUSD", "post_count": 4 } ],
        "events": [ { "key": "米CPI", "label": "米CPI", "post_count": 8 }, { "key": "米雇用統計", "label": "米雇用統計", "post_count": 5 } ]
      },
      "accuracy": { "status": "PREPARING", "reason": "PREDICTIONS_OFF", "summary": null }
    }
    """ }

    static var profileInsufficient: String { """
    {
      "author": \(authorK), "is_me": false, "status": "READY", "reason": null,
      "stats": { "post_count": 3, "follower_count": 12,
                 "streak": { "current_streak": 1, "longest_streak": 1, "active_weeks": 1 } },
      "strengths": { "pairs": [], "events": [] },
      "accuracy": { "status": "INSUFFICIENT", "reason": null, "min_graded": 5,
                    "summary": { "hits": 2, "misses": 1, "draws": 0, "graded": 3, "hit_rate": null } }
    }
    """ }

    // MARK: 分析履歴・答え合わせ

    private static func historyItem(id: String, title: String, direction: String, label: String, window: Int, release: String, status: String, message: String?) -> String {
        let messageJSON = message.map { "\"\($0)\"" } ?? "null"
        return """
        { "post_id": "\(id)", "title": "\(title)", "post_status": "published", "fx_pair": "USDJPY", "event_name": "米CPI",
          "release_datetime": "\(release)", "direction": "\(direction)", "direction_label": "\(label)", "window_minutes": \(window),
          "predicted_at": "2026-12-01T00:00:00Z", "graded_at": null,
          "result": { "status": "\(status)", "message": \(messageJSON) } }
        """
    }

    static var history: String { """
    {
      "status": "READY", "reason": null, "min_graded": 5,
      "summary": { "hits": 3, "misses": 1, "draws": 1, "graded": 4, "hit_rate": null },
      "items": [
        \(historyItem(id: "h1", title: "米CPI後は上方向を想定", direction: "UP", label: "上昇", window: 15, release: "2026-12-16T13:30:00Z", status: "PENDING", message: nil)),
        \(historyItem(id: "h2", title: "雇用統計は下落と予想", direction: "DOWN", label: "下落", window: 30, release: "2026-12-05T13:30:00Z", status: "UNAVAILABLE", message: "判定できません(価格データ準備中)")),
        \(historyItem(id: "h3", title: "FOMC後は上昇を想定", direction: "UP", label: "上昇", window: 60, release: "2026-12-11T04:00:00Z", status: "HIT", message: nil)),
        \(historyItem(id: "h4", title: "日銀会合は円高と予想", direction: "DOWN", label: "下落", window: 15, release: "2026-11-19T03:00:00Z", status: "MISS", message: nil)),
        \(historyItem(id: "h5", title: "英CPIは変わらずと見る", direction: "UP", label: "上昇", window: 15, release: "2026-11-12T07:00:00Z", status: "DRAW", message: nil))
      ]
    }
    """ }

    static var historyPreparing: String { """
    {
      "status": "PREPARING", "reason": "PREDICTIONS_OFF", "min_graded": 5, "summary": null,
      "items": [
        \(historyItem(id: "h1", title: "米CPI後は上方向を想定", direction: "UP", label: "上昇", window: 15, release: "2026-12-16T13:30:00Z", status: "PREPARING", message: "答え合わせは準備中です"))
      ]
    }
    """ }

    static var historyEmpty: String { """
    { "status": "PREPARING", "reason": "PREDICTIONS_OFF", "min_graded": 5, "summary": null, "items": [] }
    """ }

    // MARK: アプリの分析との比較

    static let comparisonNote = "過去の同じ指標の発表後の値動き(保存済みの記録)を数えたルールベースの分析です。AIではありません。売買の推奨ではありません。"

    static var comparisonMatch: String { """
    {
      "status": "READY", "reason": null, "label": "アプリの分析", "note": "\(comparisonNote)", "message": null,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI", "release_datetime": "2026-12-16T13:30:00Z" },
      "user": { "direction": "UP", "direction_label": "上昇", "window_minutes": 15,
                "grounds": "インフレ指標が市場予想を上回った場合の過去の値動きを見て、上方向を想定しています。" },
      "app": { "status": "READY", "direction": "UP", "direction_label": "上昇", "samples": 5, "up": 4, "down": 1, "flat": 0,
               "window_minutes": 15,
               "grounds": "米CPIの直近5回の発表では、発表の15分後にUSDJPYは上昇4回・下落1回・変化なし0回でした。上昇に偏っています。" },
      "agreement": "MATCH",
      "points": [
        { "key": "fx_pair", "label": "通貨ペア", "user": "USDJPY", "app": "USDJPY", "result": "MATCH" },
        { "key": "event", "label": "イベント", "user": "米CPI", "app": "米CPI", "result": "MATCH" },
        { "key": "direction", "label": "15分後の方向", "user": "上昇", "app": "上昇", "result": "MATCH" }
      ],
      "result": { "status": "PREPARING", "message": "答え合わせは準備中です" }
    }
    """ }

    static var comparisonDiffer: String { """
    {
      "status": "READY", "reason": null, "label": "アプリの分析", "note": "\(comparisonNote)", "message": null,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI", "release_datetime": "2026-12-16T13:30:00Z" },
      "user": { "direction": "DOWN", "direction_label": "下落", "window_minutes": 15, "grounds": "発表前に上昇が続いたため、反落を想定しています。" },
      "app": { "status": "MIXED", "direction": null, "direction_label": null, "samples": 5, "up": 2, "down": 3, "flat": 0,
               "window_minutes": 15,
               "grounds": "米CPIの直近5回の発表では、発表の15分後にUSDJPYは上昇2回・下落3回・変化なし0回でした。どちらかに偏っていないため、方向は示していません。" },
      "agreement": "UNKNOWN",
      "points": [
        { "key": "fx_pair", "label": "通貨ペア", "user": "USDJPY", "app": "USDJPY", "result": "MATCH" },
        { "key": "event", "label": "イベント", "user": "米CPI", "app": "米CPI", "result": "MATCH" },
        { "key": "direction", "label": "15分後の方向", "user": "下落", "app": null, "result": "UNKNOWN" }
      ],
      "result": { "status": "UNAVAILABLE", "message": "判定できません(価格データ準備中)" }
    }
    """ }

    static var comparisonPreparing: String { """
    {
      "status": "PREPARING", "reason": "PRICE_DATA_NOT_READY", "label": "アプリの分析", "note": "\(comparisonNote)", "message": null,
      "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY" },
      "event": { "id": "eeeeeeee-0000-4000-8000-000000000101", "name": "米CPI", "release_datetime": "2026-12-16T13:30:00Z" },
      "user": { "direction": "UP", "direction_label": "上昇", "window_minutes": 15, "grounds": "上方向を想定しています。" },
      "app": null, "agreement": "UNKNOWN",
      "points": [
        { "key": "fx_pair", "label": "通貨ペア", "user": "USDJPY", "app": "USDJPY", "result": "MATCH" },
        { "key": "event", "label": "イベント", "user": "米CPI", "app": "米CPI", "result": "MATCH" },
        { "key": "direction", "label": "15分後の方向", "user": "上昇", "app": null, "result": "UNKNOWN" }
      ],
      "result": { "status": "PREPARING", "message": "答え合わせは準備中です" }
    }
    """ }

    static var comparisonNoOutlook: String { """
    {
      "status": "NO_USER_OUTLOOK", "reason": null, "label": "アプリの分析", "note": "\(comparisonNote)",
      "message": "この投稿には見通し(上昇・下落の予想)が設定されていないため、比較できません。"
    }
    """ }

    static var comparisonFeatureOff: String { """
    { "status": "PREPARING", "reason": "FEATURE_OFF", "label": "アプリの分析", "note": "\(comparisonNote)" }
    """ }
}
