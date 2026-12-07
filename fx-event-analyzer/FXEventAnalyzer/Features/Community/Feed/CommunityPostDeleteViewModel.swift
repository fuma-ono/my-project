import Combine
import Foundation

/// 投稿の削除の状態。
enum CommunityPostDeleteState: Equatable {
    case idle
    case deleting
    case deleted
    case failed(CommunityPostsFailure)
}

/// 自分の投稿の削除(DELETE /community/posts/:id。204)。書き込み停止中でも通る(サーバーの NOT_STOPPED)。
/// 404(見つからない・本人のものでない)は失敗として返す(成功扱いにしない)。
@MainActor
final class CommunityPostDeleteViewModel: ObservableObject {
    @Published private(set) var state: CommunityPostDeleteState = .idle

    private let service: CommunityPostService
    let postId: String

    init(service: CommunityPostService, postId: String) {
        self.service = service
        self.postId = postId
    }

    /// 削除する。成功なら true。
    @discardableResult
    func delete() async -> Bool {
        switch state {
        case .deleting, .deleted: return false
        case .idle, .failed: break
        }
        state = .deleting
        do {
            try await service.deletePost(id: postId)
            state = .deleted
            return true
        } catch {
            state = .failed(CommunityPostsFailure.from(error))
            return false
        }
    }
}
