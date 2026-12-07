import Combine
import Foundation

/// お知らせ一覧の状態。
enum CommunityNoticeListState: Equatable {
    case loading
    case loaded([CommunityNoticeItem])
    /// 0 件。
    case empty
    case error(CommunityModerationFailure)
}

/// お知らせ一覧の状態機械: 読み込み中 / 一覧 / 空 / エラー + 次のページ(offset)+ 既読。
/// 既読は送信が成功してから反映する(未読数が実際とずれないように)。失敗しても一覧は残す。
@MainActor
final class CommunityNoticeViewModel: ObservableObject {
    @Published private(set) var state: CommunityNoticeListState = .loading
    /// サーバーが返した未読の総数(既読にすると 1 減らす)。
    @Published private(set) var unreadCount = 0
    @Published private(set) var isLoadingMore = false
    /// 次のページの読み込みに失敗した(一覧は残す。`loadMore` で再試行できる)。
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var markingReadIds: Set<String> = []
    @Published private(set) var markReadFailure: CommunityModerationFailure?

    private let service: CommunityNoticeService
    private var items: [CommunityNoticeItem] = []
    private var nextOffset: Int?

    init(service: CommunityNoticeService) {
        self.service = service
    }

    var hasMore: Bool { nextOffset != nil }

    func load() async {
        state = .loading
        loadMoreFailed = false
        markReadFailure = nil
        items = []
        nextOffset = nil
        do {
            let page = try await service.fetchNotices()
            items = page.items
            nextOffset = page.hasMore ? page.nextOffset : nil
            unreadCount = page.unreadCount
            state = Self.state(for: items)
        } catch {
            unreadCount = 0
            state = .error(CommunityModerationFailure.from(error))
        }
    }

    func loadMore() async {
        guard let offset = nextOffset, !isLoadingMore else { return }
        switch state {
        case .loaded:
            break
        case .loading, .empty, .error:
            return
        }
        isLoadingMore = true
        loadMoreFailed = false
        do {
            let page = try await service.fetchNotices(offset: offset)
            // 新しいお知らせが増えて offset がずれると同じ行が来うる。ID で重複を除く。
            let known = Set(items.map { $0.id })
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            nextOffset = page.hasMore ? page.nextOffset : nil
            unreadCount = page.unreadCount
            state = Self.state(for: items)
        } catch {
            loadMoreFailed = true
        }
        isLoadingMore = false
    }

    func markRead(id: String) async {
        guard !markingReadIds.contains(id),
              let target = items.first(where: { $0.id == id }),
              target.isUnread else { return }
        markingReadIds.insert(id)
        markReadFailure = nil
        do {
            let response = try await service.markRead(id: id)
            items = items.map { $0.id == id ? $0.withReadAt(response.readAt) : $0 }
            unreadCount = max(0, unreadCount - 1)
            state = Self.state(for: items)
        } catch {
            markReadFailure = CommunityModerationFailure.from(error)
        }
        markingReadIds.remove(id)
    }

    nonisolated static func state(for items: [CommunityNoticeItem]) -> CommunityNoticeListState {
        items.isEmpty ? .empty : .loaded(items)
    }
}
