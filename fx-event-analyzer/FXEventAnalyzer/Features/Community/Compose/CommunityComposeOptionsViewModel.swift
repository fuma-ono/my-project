import Combine
import Foundation

/// 投稿の作成画面のタグ(通貨ペア・イベント)の候補。既存の `GET /community/filters/pairs`・`filters/events?scope=with_posts` を使う
/// (`CommunityPostService`。絞り込みシートと同じ読み方・同じ状態型)。候補が読めなくても投稿はできる(タグは任意)。
/// 【仮】イベントの候補は「公開中の投稿があるイベント」だけ(分析の投稿にタグを付ける専用の API が無いため)。
@MainActor
final class CommunityComposeOptionsViewModel: ObservableObject {
    @Published private(set) var pairsState: CommunityFilterOptionsState<CommunityPairFilterItem> = .idle
    @Published private(set) var eventsState: CommunityFilterOptionsState<CommunityEventFilterItem> = .idle

    private let service: CommunityPostService
    private let timezone: String?

    init(service: CommunityPostService, timezone: String? = nil) {
        self.service = service
        self.timezone = timezone
    }

    /// どちらかの候補の読み込みに失敗しているか(再試行の表示に使う)。
    var hasLoadError: Bool {
        if case .error = pairsState { return true }
        if case .error = eventsState { return true }
        return false
    }

    var pairs: [CommunityPairFilterItem] {
        if case .loaded(let items) = pairsState { return items }
        return []
    }

    var events: [CommunityEventFilterItem] {
        if case .loaded(let items) = eventsState { return items }
        return []
    }

    func load() async {
        pairsState = .loading
        eventsState = .loading
        do {
            let response = try await service.fetchPairs()
            pairsState = response.items.isEmpty ? .empty : .loaded(response.items)
        } catch {
            pairsState = .error(CommunityPostsFailure.from(error))
        }
        do {
            let response = try await service.fetchFilterEvents(timezone: timezone)
            eventsState = response.items.isEmpty ? .empty : .loaded(response.items)
        } catch {
            eventsState = .error(CommunityPostsFailure.from(error))
        }
    }

    func symbol(forPairId id: String?) -> String? {
        guard let id else { return nil }
        return pairs.first(where: { $0.fxPairId == id })?.symbol
    }

    func eventName(forEventId id: String?) -> String? {
        guard let id else { return nil }
        return events.first(where: { $0.eventId == id })?.name
    }
}
