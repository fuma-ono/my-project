import Combine
import Foundation

/// 保存一覧(s1_08)の状態。
enum CommunitySavedListState: Equatable {
    case loading
    case loaded([CommunitySavedItem])
    /// 0 件(「保存した投稿はありません」)。
    case empty
    case error(CommunityModerationFailure)
}

/// 保存一覧の状態機械: 読み込み中 / 一覧 / 空 / エラー + 次のページ + 保存を外す。
/// B2 の仕様: ブロック済みの作者の投稿はサーバー側で除かれるため、1 ページが全部除かれて空のまま
/// next_cursor だけが返ることがある。その間は(上限つきで)続きを自動で読む。
@MainActor
final class CommunitySavedViewModel: ObservableObject {
    @Published private(set) var state: CommunitySavedListState = .loading
    @Published private(set) var isLoadingMore = false
    /// 次のページの読み込みに失敗した(一覧は残す。「さらに表示」で再試行できる)。
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var unsavingIds: Set<String> = []
    @Published private(set) var unsaveFailure: CommunityModerationFailure?

    /// 空のページが続いても自動で読み進める最大回数(無限ループの防止)。
    static let maxEmptyPageSkips = 5

    private let service: CommunitySavedService
    private var items: [CommunitySavedItem] = []
    private var nextCursor: String?

    init(service: CommunitySavedService) {
        self.service = service
    }

    var hasMore: Bool { nextCursor != nil }

    func load() async {
        state = .loading
        loadMoreFailed = false
        unsaveFailure = nil
        items = []
        nextCursor = nil
        do {
            var skips = 0
            var page = try await service.fetchSaves(cursor: nil)
            items = page.items
            nextCursor = page.nextCursor
            while items.isEmpty, let cursor = nextCursor, skips < Self.maxEmptyPageSkips {
                skips += 1
                page = try await service.fetchSaves(cursor: cursor)
                items = page.items
                nextCursor = page.nextCursor
            }
            state = Self.state(for: items)
        } catch {
            items = []
            nextCursor = nil
            state = .error(CommunityModerationFailure.from(error))
        }
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        // .loaded のほか、空ページの読み飛ばしが上限に達して .empty のまま next_cursor が残った場合も続きを読める。
        switch state {
        case .loaded, .empty:
            break
        case .loading, .error:
            return
        }
        isLoadingMore = true
        loadMoreFailed = false
        do {
            let page = try await service.fetchSaves(cursor: cursor)
            items.append(contentsOf: page.items)
            nextCursor = page.nextCursor
            state = Self.state(for: items)
        } catch {
            loadMoreFailed = true
        }
        isLoadingMore = false
    }

    func unsave(postId: String) async {
        guard !unsavingIds.contains(postId) else { return }
        unsavingIds.insert(postId)
        unsaveFailure = nil
        do {
            try await service.unsave(postId: postId)
            items = items.filter { $0.id != postId }
            state = Self.state(for: items)
        } catch {
            unsaveFailure = CommunityModerationFailure.from(error)
        }
        unsavingIds.remove(postId)
    }

    nonisolated static func state(for items: [CommunitySavedItem]) -> CommunitySavedListState {
        items.isEmpty ? .empty : .loaded(items)
    }
}
