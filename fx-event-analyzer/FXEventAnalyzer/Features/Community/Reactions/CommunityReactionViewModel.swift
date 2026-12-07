import Combine
import Foundation

/// 1 件の投稿のいいね・保存の状態機械(楽観的更新 + 失敗時のロールバック)。
/// - 押した瞬間に状態と件数を反映(楽観的)し、サーバーの応答で件数を確定する(like_count / save_count は応答の値を使う)。
/// - 失敗したら、押す前の値に戻す(その種類だけ。もう一方の種類の更新中の値は壊さない)。
/// - 連打の防止: いいねと保存はそれぞれ、通信中は追加の操作を無視する(二重の PUT / DELETE や、応答の順序の入れ替わりを避ける)。
/// - 保存の解除の応答は件数を持たない(I4 の unsave)ため、解除後の件数は楽観的な値(1 減、0 未満にしない)のまま。
@MainActor
final class CommunityReactionViewModel: ObservableObject {
    @Published private(set) var state: CommunityReactionState
    @Published private(set) var isLikeInFlight = false
    @Published private(set) var isSaveInFlight = false
    /// 直近の操作の失敗(次の操作の開始か `dismissFailure()` で消える)。
    @Published private(set) var failure: CommunityReactionFailure?

    let postId: String

    private let service: CommunityReactionService

    init(service: CommunityReactionService, postId: String, initial: CommunityReactionState) {
        self.service = service
        self.postId = postId
        self.state = initial
    }

    func dismissFailure() {
        failure = nil
    }

    /// いいねの切り替え(付いていれば外す・無ければ付ける)。通信中は無視する。
    func toggleLike() async {
        guard !isLikeInFlight else { return }
        isLikeInFlight = true
        failure = nil
        let previous = state
        let target = !previous.liked
        state = previous.settingLike(target, count: previous.likeCount + (target ? 1 : -1))
        do {
            let response: CommunityReactionLikeResponse
            if target {
                response = try await service.like(postId: postId)
            } else {
                response = try await service.unlike(postId: postId)
            }
            state = state.settingLike(response.liked, count: response.likeCount)
        } catch {
            state = state.settingLike(previous.liked, count: previous.likeCount)
            failure = CommunityReactionFailure.from(error)
        }
        isLikeInFlight = false
    }

    /// 保存の切り替え(保存済みなら外す・無ければ保存する)。通信中は無視する。
    func toggleSave() async {
        guard !isSaveInFlight else { return }
        isSaveInFlight = true
        failure = nil
        let previous = state
        let target = !previous.saved
        state = previous.settingSave(target, count: previous.saveCount + (target ? 1 : -1))
        do {
            if target {
                let response = try await service.save(postId: postId)
                state = state.settingSave(response.saved, count: response.saveCount)
            } else {
                try await service.unsave(postId: postId)
            }
        } catch {
            state = state.settingSave(previous.saved, count: previous.saveCount)
            failure = CommunityReactionFailure.from(error)
        }
        isSaveInFlight = false
    }
}
