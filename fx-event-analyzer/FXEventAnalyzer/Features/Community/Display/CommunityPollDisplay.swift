import Foundation

/// 公式アンケートカードの状態(stages_v7 s1_09 の 6 状態のうち、アンケート 1 件に属する 3 つ)。
/// 残りの 3 つ(loading・empty・error)は一覧の状態(`CommunityPollListState`)に対応する。
enum CommunityPollCardStatus: Equatable {
    /// 1. open: 投票できる(結果は投票後)。
    case open
    /// 2. voted: 投票済み(あなたの回答と結果)。
    case voted
    /// 3. closed: 終了(最終結果)。
    case closed
}

/// 選択肢 1 行の表示。
struct CommunityPollOptionDisplay: Equatable, Identifiable {
    let id: String
    let label: String
    /// 棒・ドーナツの割合(0〜1)。割合を出せない(結果なし・小標本・0 票)ときは nil。
    let fraction: Double?
    /// 「68%」。割合を出せないときは nil(クライアントで割合を推測しない)。
    let percentText: String?
    /// 割合が出せない結果のとき、代わりに出す票数(「12票」)。
    let votesText: String?
    let isMine: Bool
}

/// 公式アンケート 1 件の表示用の値(純粋なロジック。View ではない)。
/// 規則の出どころ: stages_v7 s1_09(6 状態)・impl_prep 1.3(判定の対応)。
/// - 結果(割合・人数)は `poll.results` があるときだけ(results_visible。受付中・未投票は選択肢だけ。DC-12)。
/// - 割合はサーバーの値(`percentage`)をそのまま整数に丸めて出す(見本は「68%」)。小標本・0 票は割合なし。
/// - 「残り 2日」の整形規則は設計資料に無い。日数 → 時間 → 分の順で、切り捨てで出す【仮】。
struct CommunityPollCardDisplay: Equatable, Identifiable {
    let id: String
    let question: String
    let status: CommunityPollCardStatus
    /// 「残り 2日」。受付中で締切が未来のときだけ。
    let remainingText: String?
    let options: [CommunityPollOptionDisplay]
    /// 結果を出すか(`results` がある)。
    let showsResults: Bool
    /// 小標本のため割合を出さない(`CommunityPollText.smallSample` を添える)。
    let isSmallSample: Bool
    /// 「12,458人が投票」。結果があるときだけ。
    let voterCountText: String?
    /// 「あなたの回答: 利下げ」。投票済みのときだけ。
    let myAnswerText: String?
    /// ドーナツの中央に出す、いちばん票の多い選択肢の割合(「68%」)。割合を出せないときは nil。
    let centerPercentText: String?

    init(poll: CommunityPoll, now: Date) {
        id = poll.id
        question = poll.question
        if poll.status == .closed {
            status = .closed
        } else if poll.hasVoted {
            status = .voted
        } else {
            status = .open
        }
        remainingText = poll.status == .open ? Self.remainingText(closesAt: poll.closesAt, now: now) : nil

        let results = poll.results
        let sorted = poll.options.sorted { $0.position < $1.position }
        var rows: [CommunityPollOptionDisplay] = []
        for option in sorted {
            let result = results?.options.first(where: { $0.optionId == option.id })
            let percentage: Double? = (results == nil || results?.smallSample == true) ? nil : result?.percentage
            rows.append(CommunityPollOptionDisplay(
                id: option.id,
                label: option.label,
                fraction: percentage.map { min(max($0 / 100, 0), 1) },
                percentText: percentage.map { Self.percentText($0) },
                votesText: (results != nil && percentage == nil && result != nil)
                    ? result.map { CommunityPollText.voteCount($0.votes) }
                    : nil,
                isMine: option.id == poll.myOptionId
            ))
        }
        options = rows
        showsResults = results != nil
        isSmallSample = results?.smallSample == true
        voterCountText = results.map { CommunityViewText.pollVoterCount(Self.groupedNumber($0.totalVotes)) }
        myAnswerText = poll.myOptionId
            .flatMap { mine in sorted.first(where: { $0.id == mine })?.label }
            .map { CommunityViewText.pollMyAnswer($0) }
        if let results, !results.smallSample,
           let top = results.options.filter({ $0.percentage != nil }).max(by: { ($0.percentage ?? 0) < ($1.percentage ?? 0) }),
           let percentage = top.percentage {
            centerPercentText = Self.percentText(percentage)
        } else {
            centerPercentText = nil
        }
    }

    /// 投票ボタンを押せる選択肢か(受付中かつ未投票)。
    var canVote: Bool { status == .open }

    // MARK: 整形

    /// 「残り 2日」「残り 5時間」「残り 12分」。締切を過ぎたら nil。【仮】
    static func remainingText(closesAt: Date, now: Date) -> String? {
        let remaining = closesAt.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        if remaining >= 86_400 {
            return "残り \(Int(remaining / 86_400))日"
        }
        if remaining >= 3_600 {
            return "残り \(Int(remaining / 3_600))時間"
        }
        return "残り \(max(1, Int(remaining / 60)))分"
    }

    /// 「68%」(見本は整数。サーバーの値は小数 1 桁なので四捨五入)。
    static func percentText(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    /// 3 桁区切り(「12,458」)。ロケールに依存させない。
    static func groupedNumber(_ value: Int) -> String {
        let digits = String(abs(value))
        var result = ""
        for (index, character) in digits.reversed().enumerated() {
            if index > 0, index % 3 == 0 {
                result.append(",")
            }
            result.append(character)
        }
        let body = String(result.reversed())
        return value < 0 ? "-" + body : body
    }
}

/// 一覧の状態 → 見本の 6 状態の名前(View の分岐とテストで共有する分類)。
enum CommunityPollSectionKind: Equatable {
    case loading
    case empty
    case error
    case polls
}

extension CommunityPollListState {
    var sectionKind: CommunityPollSectionKind {
        switch self {
        case .loading: return .loading
        case .empty: return .empty
        case .error: return .error
        case .loaded: return .polls
        }
    }
}
