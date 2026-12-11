import Foundation

/// フィードのカードごとの `CommunityReactionViewModel` を、投稿 ID で 1 つずつ保つ。
/// 一覧のスクロールでカードが作り直されても、いいね・保存の状態(通信中・失敗)を失わないため。
/// 公開中でない投稿(確認中・枠)には作らない(いいね・保存は公開中のみ可能)。
/// 一覧を読み直すとき(再読み込み・絞り込みの変更)は `reset()` で破棄し、新しい件数・状態で作り直す。
@MainActor
final class CommunityReactionRegistry: ObservableObject {
    private let service: CommunityReactionService
    private var models: [String: CommunityReactionViewModel] = [:]

    init(service: CommunityReactionService) {
        self.service = service
    }

    func viewModel(for post: CommunityPost) -> CommunityReactionViewModel? {
        guard post.state == .published else { return nil }
        if let existing = models[post.id] {
            return existing
        }
        let model = CommunityReactionViewModel(
            service: service,
            postId: post.id,
            initial: CommunityReactionState(from: post)
        )
        models[post.id] = model
        return model
    }

    func reset() {
        models = [:]
    }
}
