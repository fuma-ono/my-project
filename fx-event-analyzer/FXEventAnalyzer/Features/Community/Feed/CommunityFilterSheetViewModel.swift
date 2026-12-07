import Combine
import Foundation

/// 絞り込みの選択肢(通貨ペア・イベント)の読み込み状態。
enum CommunityFilterOptionsState<Item: Equatable>: Equatable {
    case idle
    case loading
    case loaded([Item])
    /// 0 件。
    case empty
    case error(CommunityPostsFailure)
}

/// 通貨ペア・イベントの絞り込みシートの ViewModel(穴 1)。
/// 選択肢は `CommunityPostService.fetchPairs()` / `fetchFilterEvents(timezone:)` で読む(Service は I1 のもの)。
/// 選択は「下書き」として持ち、確定は `draftFilter` を `CommunityFeedViewModel.applyFilter(_:)` に渡す
/// (この VM はフィード VM を知らない)。`kind` はこのシートでは変えないので、元の絞り込みの値を保つ。
/// 通貨ペアとイベントは別々に読み込む(片方が失敗してももう片方は使える)。
@MainActor
final class CommunityFilterSheetViewModel: ObservableObject {
    @Published private(set) var pairsState: CommunityFilterOptionsState<CommunityPairFilterItem> = .idle
    @Published private(set) var eventsState: CommunityFilterOptionsState<CommunityEventFilterItem> = .idle
    @Published var selectedPairId: String?
    @Published var selectedEventId: String?

    /// シートを開いた時点の絞り込み(変更の有無の比較と、kind の引き継ぎに使う)。
    let baseFilter: CommunityFeedFilter

    private let service: CommunityPostService
    private let timezone: String?
    private var pairsGeneration = 0
    private var eventsGeneration = 0

    init(service: CommunityPostService, filter: CommunityFeedFilter = CommunityFeedFilter(), timezone: String? = nil) {
        self.service = service
        self.baseFilter = filter
        self.timezone = timezone
        self.selectedPairId = filter.fxPairId
        self.selectedEventId = filter.eventId
    }

    /// 今の選択から作る絞り込み。
    var draftFilter: CommunityFeedFilter {
        CommunityFeedFilter(fxPairId: selectedPairId, eventId: selectedEventId, kind: baseFilter.kind)
    }

    /// 元の絞り込みから変わっているか(「適用」ボタンの有効・無効に使える)。
    var hasChanges: Bool { draftFilter != baseFilter }

    /// 通貨ペアかイベントが選ばれているか(「クリア」の表示に使える)。
    var hasSelection: Bool { selectedPairId != nil || selectedEventId != nil }

    func clearPair() { selectedPairId = nil }

    func clearEvent() { selectedEventId = nil }

    func clearAll() {
        selectedPairId = nil
        selectedEventId = nil
    }

    func loadPairs() async {
        pairsGeneration += 1
        let current = pairsGeneration
        pairsState = .loading
        do {
            let response = try await service.fetchPairs()
            guard current == pairsGeneration else { return }
            pairsState = response.items.isEmpty ? .empty : .loaded(response.items)
        } catch {
            guard current == pairsGeneration else { return }
            pairsState = .error(CommunityPostsFailure.from(error))
        }
    }

    func loadEvents() async {
        eventsGeneration += 1
        let current = eventsGeneration
        eventsState = .loading
        do {
            let response = try await service.fetchFilterEvents(timezone: timezone)
            guard current == eventsGeneration else { return }
            eventsState = response.items.isEmpty ? .empty : .loaded(response.items)
        } catch {
            guard current == eventsGeneration else { return }
            eventsState = .error(CommunityPostsFailure.from(error))
        }
    }
}
