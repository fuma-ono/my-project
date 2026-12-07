import Combine
import Foundation

/// アンケート一覧の状態。
enum CommunityPollListState: Equatable {
    case loading
    case loaded([CommunityPoll])
    /// 0 件。
    case empty
    case error(CommunityModerationFailure)
}

/// アンケート一覧(受付中 / 締切済み)の状態機械: 読み込み中 / 一覧 / 空 / エラー + 投票。
/// 投票は楽観的に反映する(自分の選択をすぐ出す)。成功したらサーバーの応答(結果つき)で置き換え、
/// 失敗したら元に戻す。重複(409 ALREADY_VOTED)・締切(409 POLL_CLOSED)はサーバーの現在の状態を取り直して合わせる。
/// 票数・割合はクライアントで推測しない(小標本の隠し方はサーバーが決める)。
@MainActor
final class CommunityPollViewModel: ObservableObject {
    @Published private(set) var state: CommunityPollListState = .loading
    @Published private(set) var listStatus: CommunityPollListStatus = .open
    /// 投票を送信中のアンケート ID(二重タップの防止と、行の無効化に使う)。
    @Published private(set) var votingPollIds: Set<String> = []
    /// 直近の投票の失敗(アンケート ID ごと。次の投票・再読み込み・`clearVoteFailure` で消える)。
    @Published private(set) var voteFailures: [String: CommunityPollFailure] = [:]

    private let service: CommunityPollService

    init(service: CommunityPollService) {
        self.service = service
    }

    /// 一覧を読む。`status` を渡すと受付中 / 締切済みを切り替える(省略時は直前の指定のまま)。
    func load(status: CommunityPollListStatus? = nil) async {
        if let status {
            listStatus = status
        }
        state = .loading
        voteFailures = [:]
        do {
            let polls = try await service.fetchPolls(status: listStatus)
            state = Self.state(for: polls)
        } catch {
            state = .error(CommunityModerationFailure.from(error))
        }
    }

    func clearVoteFailure(pollId: String) {
        voteFailures.removeValue(forKey: pollId)
    }

    func vote(pollId: String, optionId: String) async {
        guard !votingPollIds.contains(pollId), let current = poll(id: pollId) else { return }
        guard current.options.contains(where: { $0.id == optionId }) else {
            voteFailures[pollId] = .general(.invalid)
            return
        }
        if current.hasVoted {
            voteFailures[pollId] = .alreadyVoted
            return
        }
        if current.status != .open {
            voteFailures[pollId] = .pollClosed
            return
        }

        votingPollIds.insert(pollId)
        voteFailures.removeValue(forKey: pollId)
        replace(current.withMyOption(optionId))
        do {
            let updated = try await service.vote(pollId: pollId, optionId: optionId)
            replace(updated)
        } catch {
            let failure = CommunityPollFailure.from(error)
            switch failure {
            case .alreadyVoted, .pollClosed:
                // サーバーの実際の状態(自分の投票・締切・結果)に合わせる。取り直せなければ元の表示に戻す。
                if let fresh = try? await service.fetchPoll(id: pollId) {
                    replace(fresh)
                } else {
                    replace(failure == .pollClosed ? current.markedClosed() : current)
                }
            case .general:
                replace(current)
            }
            voteFailures[pollId] = failure
        }
        votingPollIds.remove(pollId)
    }

    private func poll(id: String) -> CommunityPoll? {
        guard case .loaded(let polls) = state else { return nil }
        return polls.first(where: { $0.id == id })
    }

    private func replace(_ poll: CommunityPoll) {
        guard case .loaded(let polls) = state else { return }
        state = .loaded(polls.map { $0.id == poll.id ? poll : $0 })
    }

    nonisolated static func state(for polls: [CommunityPoll]) -> CommunityPollListState {
        polls.isEmpty ? .empty : .loaded(polls)
    }
}
