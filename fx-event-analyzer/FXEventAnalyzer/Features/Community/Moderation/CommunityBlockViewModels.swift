import Combine
import Foundation

/// ブロック確認(s1_13)の状態。
enum CommunityBlockConfirmState: Equatable {
    /// 確認のダイアログを出している。
    case confirming
    case blocking
    case blocked
    case failed(CommunityModerationFailure)
}

/// ブロック確認の状態機械: 確認 → 実行中 → 完了 / 失敗(失敗後は再実行できる)。
/// 「キャンセル」は View が閉じるだけ(状態を持たない)。
@MainActor
final class CommunityBlockConfirmViewModel: ObservableObject {
    @Published private(set) var state: CommunityBlockConfirmState = .confirming

    let userId: String
    let displayName: String

    private let service: CommunityModerationService

    init(service: CommunityModerationService, userId: String, displayName: String) {
        self.service = service
        self.userId = userId
        self.displayName = displayName
    }

    func confirm() async {
        switch state {
        case .blocking, .blocked:
            return
        case .confirming, .failed:
            break
        }
        state = .blocking
        do {
            try await service.block(userId: userId)
            state = .blocked
        } catch {
            state = .failed(CommunityModerationFailure.from(error))
        }
    }
}

/// ブロック一覧(s1_14・設定から開く)の状態。
enum CommunityBlockedListState: Equatable {
    case loading
    case loaded([CommunityBlockedUser])
    /// 0 件(「ブロックしているユーザーはいません」)。
    case empty
    case error(CommunityModerationFailure)
}

/// ブロック一覧の状態機械: 読み込み中 / 一覧 / 空 / エラー + 解除の実行中・失敗。
@MainActor
final class CommunityBlockedListViewModel: ObservableObject {
    @Published private(set) var state: CommunityBlockedListState = .loading
    /// 解除を実行中のユーザー ID(二重タップの防止と、行の無効化に使う)。
    @Published private(set) var unblockingUserIds: Set<String> = []
    /// 直近の解除の失敗(一覧は残す)。次の解除の開始・再読み込みで消える。
    @Published private(set) var unblockFailure: CommunityModerationFailure?

    private let service: CommunityModerationService
    private var users: [CommunityBlockedUser] = []

    init(service: CommunityModerationService) {
        self.service = service
    }

    func load() async {
        state = .loading
        unblockFailure = nil
        do {
            let response = try await service.fetchBlockedUsers()
            users = response.items
            state = Self.state(for: users)
        } catch {
            users = []
            state = .error(CommunityModerationFailure.from(error))
        }
    }

    func unblock(userId: String) async {
        guard !unblockingUserIds.contains(userId) else { return }
        unblockingUserIds.insert(userId)
        unblockFailure = nil
        do {
            try await service.unblock(userId: userId)
            users = users.filter { $0.userId != userId }
            state = Self.state(for: users)
        } catch {
            unblockFailure = CommunityModerationFailure.from(error)
        }
        unblockingUserIds.remove(userId)
    }

    nonisolated static func state(for users: [CommunityBlockedUser]) -> CommunityBlockedListState {
        users.isEmpty ? .empty : .loaded(users)
    }
}
