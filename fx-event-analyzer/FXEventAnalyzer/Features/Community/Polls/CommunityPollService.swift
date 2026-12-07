import Foundation

/// 『みんなの分析』のアンケート(B3)。`CommunitySavedService` と同じ構成(apiClient を持つ struct の薄いメソッド)。
/// 投票は暫定案 A(規約同意を要求しない・書き込みモードの停止の対象外 = NOT_STOPPED)。
struct CommunityPollService {
    let apiClient: APIClient

    /// GET /community/polls?status=open|closed。応答は { data: [Poll] }(ページ送りなし)。
    func fetchPolls(status: CommunityPollListStatus = .open) async throws -> [CommunityPoll] {
        let query = [URLQueryItem(name: "status", value: status.rawValue)]
        let response: CommunityPollListResponse = try await apiClient.send(Endpoint(path: "community/polls", queryItems: query))
        return response.data
    }

    /// GET /community/polls/:id。存在しない・開始前・下書き・非公開は 404。
    func fetchPoll(id: String) async throws -> CommunityPoll {
        try await apiClient.send(Endpoint(path: "community/polls/\(id)"))
    }

    /// POST /community/polls/:id/vote { option_id }。成功は 201 + 投票後のアンケート(結果つき)。
    /// 重複は 409 ALREADY_VOTED、締切後は 409 POLL_CLOSED、停止中・BAN のアカウントは 403 ACCOUNT_RESTRICTED、
    /// 存在しない選択肢は 404。
    func vote(pollId: String, optionId: String) async throws -> CommunityPoll {
        let body = try JSONEncoder().encode(CommunityPollVoteRequest(optionId: optionId))
        return try await apiClient.send(Endpoint(path: "community/polls/\(pollId)/vote", method: .post, body: body))
    }
}
