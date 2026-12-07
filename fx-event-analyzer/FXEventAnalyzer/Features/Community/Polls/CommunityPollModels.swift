import Foundation

// 『みんなの分析』Phase 1 I3(アンケート): API の値と DTO。
// backend(fx-event-analyzer-backend/src/routes/communityPolls.ts の PollResponse、domain/communityPolls.ts の
// PollResults、schemas/communityPolls.ts)を読み取りで確認した形。実 API との decode は未確認(コンパイラ無し・CI 前)。
// JSONDecoder の既定(キー変換なし)に合わせ、snake_case は CodingKeys で明示する。日付は APIClient のデコーダー(BackendDate)。
// 未知のフィールドは JSONDecoder が無視する。未知の enum 値は `.unknown` に倒す(将来の追加で全体が壊れないように)。

/// アンケートの公開状態。backend は `open`(投票を受け付ける)/ `closed` だけを返す(draft・hidden・開始前は返さない)。
enum CommunityPollStatus: String, Decodable, Equatable {
    case open
    case closed
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityPollStatus(rawValue: raw) ?? .unknown
    }
}

/// GET /community/polls の `status` クエリ(backend の schema: `open` / `closed`、既定 open)。
enum CommunityPollListStatus: String, Equatable {
    case open
    case closed
}

/// 選択肢 1 件(`options` の要素)。position は表示順(0 始まり)。
struct CommunityPollOption: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let position: Int
}

/// 選択肢ごとの結果。percentage は小標本(総票数が 10 未満)・0 票のとき null(票数だけを出す。小数 1 桁)。
struct CommunityPollResultOption: Decodable, Equatable {
    let optionId: String
    let votes: Int
    let percentage: Double?

    enum CodingKeys: String, CodingKey {
        case optionId = "option_id"
        case votes
        case percentage
    }
}

/// 結果(`results`)。backend は `results_visible` が true のときだけ付ける。投票者の一覧は含まれない。
struct CommunityPollResults: Decodable, Equatable {
    let totalVotes: Int
    /// 総票数が少ない(割合は出さない)。
    let smallSample: Bool
    let options: [CommunityPollResultOption]

    enum CodingKeys: String, CodingKey {
        case totalVotes = "total_votes"
        case smallSample = "small_sample"
        case options
    }
}

/// アンケート 1 件(一覧の要素・詳細・投票の応答は同じ形)。
/// - results: results_visible が false のときキー自体が無い(nil)。
/// - myOptionId: 自分が投票した選択肢の ID(未投票は null)。
struct CommunityPoll: Decodable, Equatable, Identifiable {
    let id: String
    /// アンケートの種類(backend は文字列のまま。値の列挙は未確定のため String で受ける)。
    let kind: String
    let question: String
    let status: CommunityPollStatus
    let eventId: String?
    let opensAt: Date
    let closesAt: Date
    let options: [CommunityPollOption]
    let resultsVisible: Bool
    let myOptionId: String?
    let results: CommunityPollResults?

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case question
        case status
        case eventId = "event_id"
        case opensAt = "opens_at"
        case closesAt = "closes_at"
        case options
        case resultsVisible = "results_visible"
        case myOptionId = "my_option_id"
        case results
    }

    /// 自分が投票済みか。
    var hasVoted: Bool { myOptionId != nil }

    /// 投票できる状態か(受付中かつ未投票。backend は 1 人 1 票)。
    var canVote: Bool { status == .open && myOptionId == nil }

    /// 投票を楽観的に反映した写し(自分の選択だけ変える。票数・割合は推測せず、サーバーの応答で置き換える)。
    func withMyOption(_ optionId: String?) -> CommunityPoll {
        CommunityPoll(
            id: id, kind: kind, question: question, status: status, eventId: eventId, opensAt: opensAt,
            closesAt: closesAt, options: options, resultsVisible: resultsVisible, myOptionId: optionId,
            results: results
        )
    }

    /// 締切後の状態に替えた写し(投票が 409 POLL_CLOSED で拒まれたとき、再取得までの間の表示用)。
    func markedClosed() -> CommunityPoll {
        CommunityPoll(
            id: id, kind: kind, question: question, status: .closed, eventId: eventId, opensAt: opensAt,
            closesAt: closesAt, options: options, resultsVisible: resultsVisible, myOptionId: myOptionId,
            results: results
        )
    }
}

/// GET /community/polls の応答: { data: [Poll] }(ページ送りなし。backend の上限件数まで)。
struct CommunityPollListResponse: Decodable, Equatable {
    let data: [CommunityPoll]
}

/// POST /community/polls/:id/vote の body: { option_id }。余計なキーは backend が 422 にする(.strict)。
struct CommunityPollVoteRequest: Encodable, Equatable {
    let optionId: String

    enum CodingKeys: String, CodingKey {
        case optionId = "option_id"
    }
}
