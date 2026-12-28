import Combine
import Foundation

/// 1 人の作者のフォローの状態機械(楽観的更新 + 失敗時のロールバック)。いいね・保存の `CommunityReactionViewModel` と同じ方式。
/// - 押した瞬間に状態を反映し、応答の following / follower_count で確定する。失敗したら押す前の値に戻す。
/// - 通信中の連打は無視する(二重の PUT / DELETE や、応答の順序の入れ替わりを避ける)。
/// - 同じ作者のカードが一覧に複数あっても、ViewModel は作者 ID ごとに 1 つ(`CommunityFollowRegistry`)なので、どのカードも同じ状態になる。
@MainActor
final class CommunityFollowViewModel: ObservableObject {
    @Published private(set) var state: CommunityFollowState
    @Published private(set) var isInFlight = false
    /// 直近の操作の失敗(次の操作の開始か `dismissFailure()` で消える)。いいね・保存と同じ分類と文言を使う。
    @Published private(set) var failure: CommunityReactionFailure?

    let authorId: String

    private let service: CommunityFollowService

    init(service: CommunityFollowService, authorId: String, initial: CommunityFollowState) {
        self.service = service
        self.authorId = authorId
        self.state = initial
    }

    func dismissFailure() {
        failure = nil
    }

    /// フォロー / 解除の切り替え。
    func toggle() async {
        guard !isInFlight else { return }
        isInFlight = true
        failure = nil
        let previous = state
        let target = !previous.following
        state = CommunityFollowState(
            following: target,
            followerCount: previous.followerCount.map { $0 + (target ? 1 : -1) }
        )
        do {
            let response = target
                ? try await service.follow(authorId: authorId)
                : try await service.unfollow(authorId: authorId)
            state = CommunityFollowState(following: response.following, followerCount: response.followerCount)
        } catch {
            state = previous
            failure = CommunityReactionFailure.from(error)
        }
        isInFlight = false
    }
}

/// 一覧・詳細の作者ごとの `CommunityFollowViewModel` を、作者 ID で 1 つずつ保つ(`CommunityReactionRegistry` と同じ理由)。
/// 一覧を読み直すとき(再読み込み・絞り込みの変更)は `reset()` で破棄し、新しい状態で作り直す。
@MainActor
final class CommunityFollowRegistry: ObservableObject {
    private let service: CommunityFollowService
    private var models: [String: CommunityFollowViewModel] = [:]

    init(service: CommunityFollowService) {
        self.service = service
    }

    /// 他人の公開中の投稿の作者にだけ作る(自分・枠だけの投稿・作者なしには nil)。
    func viewModel(for post: CommunityPost) -> CommunityFollowViewModel? {
        guard post.state == .published, !post.isOwn, let author = post.author else { return nil }
        if let existing = models[author.id] {
            return existing
        }
        let model = CommunityFollowViewModel(
            service: service,
            authorId: author.id,
            initial: CommunityFollowState(author: author)
        )
        models[author.id] = model
        return model
    }

    /// 作者 ID だけで作る(ランキングの行など。投稿が無い画面)。初期の状態は最初の 1 回だけ使う。
    func viewModel(authorId: String, initial: CommunityFollowState) -> CommunityFollowViewModel {
        if let existing = models[authorId] {
            return existing
        }
        let model = CommunityFollowViewModel(service: service, authorId: authorId, initial: initial)
        models[authorId] = model
        return model
    }

    func reset() {
        models = [:]
    }
}
