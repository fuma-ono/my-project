import Foundation
@testable import FXEventAnalyzer

/// 『みんなの分析』I4 のテスト用 JSON と、デコード・順番に答えるモックの置き場。
/// 注意: ブロック一覧(GET /community/me/blocks)の JSON は B5 の実装が未統合のため【仮】の形。
/// 保存一覧(GET /community/me/saves)は B2 のブランチの実装(routes/communityReactions.ts、
/// domain/communityPosts.ts の toCommunityPostItem)を読み取りで確認した形。
enum CommunityModerationFixtures {
    /// アプリの本番のデコーダーと同じ日付の読み方(BackendDate)。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(BackendDate.decode)
        return decoder
    }

    static func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    // MARK: ブロック一覧(【仮】)

    static let blockedUsersTwo = """
    {
      "items": [
        { "user_id": "70000000-0000-0000-0000-000000000001", "display_name": "スパム太郎(サンプル)", "created_at": "2026-12-01T09:30:00.123456+00:00" },
        { "user_id": "70000000-0000-0000-0000-000000000002", "display_name": "宣伝アカウント(サンプル)", "created_at": "2026-12-02T01:00:00Z" }
      ],
      "next_cursor": null
    }
    """

    static let blockedUsersEmpty = """
    { "items": [], "next_cursor": null }
    """

    // MARK: 保存一覧(B2 の形)

    static let savedPagePublishedAndFrame = """
    {
      "items": [
        {
          "id": "80000000-0000-0000-0000-000000000001",
          "state": "PUBLISHED",
          "kind": "PREDICTION",
          "title": "米CPI発表後の値動きについて(サンプル)",
          "body": "過去の値動きを見て、上方向を想定しています。(サンプル)",
          "author": { "id": "90000000-0000-0000-0000-000000000001", "handle": null, "display_name": "FXトレーダーK(サンプル)" },
          "is_mine": false,
          "fx_pair": { "id": "20000000-0000-0000-0000-000000000001", "symbol": "USD/JPY" },
          "event": { "id": "30000000-0000-0000-0000-000000000001", "name": "米CPI", "release_date": "2026-12-10T13:30:00Z" },
          "prediction": { "direction": "UP", "window_minutes": 15, "status": "UNVERIFIED" },
          "like_count": 342,
          "comment_count": 12,
          "save_count": 48,
          "liked_by_me": false,
          "saved_by_me": true,
          "created_at": "2026-12-02T01:00:00.000000+00:00",
          "edited_at": null,
          "attachments": []
        },
        {
          "id": "80000000-0000-0000-0000-000000000002",
          "state": "MODERATED",
          "created_at": "2026-12-01T01:00:00Z"
        }
      ],
      "next_cursor": "CURSOR-2"
    }
    """

    static let savedPageEmptyWithCursor = """
    { "items": [], "next_cursor": "CURSOR-SKIP" }
    """

    static let savedPageEmptyLast = """
    { "items": [], "next_cursor": null }
    """

    static let savedPageUnknownState = """
    {
      "items": [
        { "id": "80000000-0000-0000-0000-000000000009", "state": "SOME_FUTURE_STATE", "created_at": "2026-12-01T01:00:00Z" }
      ],
      "next_cursor": null
    }
    """

    // MARK: 値のつくり

    static func blockedUser(_ id: String, name: String = "サンプル") -> CommunityBlockedUser {
        CommunityBlockedUser(userId: id, displayName: name, blockedAt: nil)
    }

    static func savedFrame(_ id: String, state: CommunitySavedItemState = .moderated) -> CommunitySavedItem {
        CommunitySavedItem(
            id: id, state: state, kind: nil, title: nil, body: nil, author: nil, fxPair: nil, event: nil,
            prediction: nil, likeCount: nil, commentCount: nil, saveCount: nil, savedByMe: nil,
            createdAt: Date(timeIntervalSince1970: 1_764_000_000)
        )
    }

    static func savedPage(_ ids: [String], nextCursor: String?) -> CommunitySavedPage {
        CommunitySavedPage(items: ids.map { savedFrame($0, state: .published) }, nextCursor: nextCursor)
    }
}

/// 呼ばれた順に用意した結果(値 or エラー)を返す。MockAPIClient はパスごとに 1 つの結果しか持てず、
/// ページ送り(同じパスに別のカーソル)を確かめられないため。
final class SequentialMockAPIClient: APIClient {
    private var queue: [Any]
    private(set) var endpoints: [Endpoint] = []

    init(_ queue: [Any]) {
        self.queue = queue
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        endpoints.append(endpoint)
        guard !queue.isEmpty else {
            throw APIError.decoding("SequentialMockAPIClient: no result left")
        }
        let next = queue.removeFirst()
        if let error = next as? Error {
            throw error
        }
        guard let typed = next as? T else {
            throw APIError.decoding("SequentialMockAPIClient: result does not match requested type \(T.self)")
        }
        return typed
    }
}
