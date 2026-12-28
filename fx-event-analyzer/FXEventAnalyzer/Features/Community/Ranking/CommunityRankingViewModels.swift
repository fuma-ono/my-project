import Combine
import Foundation

/// 読み込み中 / 読み込み済み / エラー(4 つの画面で共通)。
enum CommunityLoadState<Value: Equatable>: Equatable {
    case loading
    case loaded(Value)
    case error(CommunityModerationFailure)
}

/// ランキング画面。種類(人気・継続・精度)を切り替えて読み直す。
/// 種類を切り替えたあとに、前の種類の応答が遅れて届いても画面を上書きしない(選択中の種類だけ反映する)。
@MainActor
final class CommunityRankingViewModel: ObservableObject {
    @Published private(set) var selected: CommunityRankingType
    @Published private(set) var state: CommunityLoadState<CommunityRankingResponse> = .loading

    private let service: CommunityRankingService

    init(service: CommunityRankingService, initialType: CommunityRankingType = .popularity) {
        self.service = service
        self.selected = initialType
    }

    /// 初回だけ読む(詳細から戻ったときに読み直さない)。
    func loadIfNeeded() async {
        if case .loaded = state { return }
        await load()
    }

    func load() async {
        let requested = selected
        state = .loading
        do {
            let response = try await service.fetchRanking(type: requested)
            guard requested == selected else { return }
            state = .loaded(response)
        } catch {
            guard requested == selected else { return }
            state = .error(CommunityModerationFailure.from(error))
        }
    }

    func select(_ type: CommunityRankingType) async {
        guard type != selected else { return }
        selected = type
        await load()
    }
}

/// 作者のプロフィール(得意通貨ペア・得意イベント・継続・精度)。
@MainActor
final class CommunityAuthorProfileViewModel: ObservableObject {
    @Published private(set) var state: CommunityLoadState<CommunityAuthorProfile> = .loading

    let authorId: String
    private let service: CommunityRankingService

    init(service: CommunityRankingService, authorId: String) {
        self.service = service
        self.authorId = authorId
    }

    func load() async {
        state = .loading
        do {
            state = .loaded(try await service.fetchProfile(authorId: authorId))
        } catch {
            state = .error(CommunityModerationFailure.from(error))
        }
    }
}

/// 自分の分析履歴と答え合わせ。
@MainActor
final class CommunityHistoryViewModel: ObservableObject {
    @Published private(set) var state: CommunityLoadState<CommunityHistoryResponse> = .loading

    private let service: CommunityRankingService

    init(service: CommunityRankingService) {
        self.service = service
    }

    func load() async {
        state = .loading
        do {
            state = .loaded(try await service.fetchHistory())
        } catch {
            state = .error(CommunityModerationFailure.from(error))
        }
    }
}

/// 1 件の投稿の、アプリの分析との比較。
@MainActor
final class CommunityComparisonViewModel: ObservableObject {
    @Published private(set) var state: CommunityLoadState<CommunityComparison> = .loading

    let postId: String
    private let service: CommunityRankingService

    init(service: CommunityRankingService, postId: String) {
        self.service = service
        self.postId = postId
    }

    func load() async {
        state = .loading
        do {
            state = .loaded(try await service.fetchComparison(postId: postId))
        } catch {
            state = .error(CommunityModerationFailure.from(error))
        }
    }
}
