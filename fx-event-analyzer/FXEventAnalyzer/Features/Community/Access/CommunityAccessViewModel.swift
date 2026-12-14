import Combine
import Foundation

/// アクセス判定の状態。
enum CommunityAccessState: Equatable {
    case loading
    case loaded(CommunityAccessResponse)
    /// 読めなかった(書き込みは出さない = 安全側。下の `CommunityAccessViewModel` の説明)。
    case failed(CommunityModerationFailure)
}

/// 書き込みの入口(投稿・コメント)を出せないときに、画面が出す案内の種類(文言は `CommunityAccessText`)。
enum CommunityAccessGuidance: Equatable {
    /// 招待制ベータの許可リスト外(閲覧・投票は可)。
    case notInvited
    /// 書き込みの一時停止(運営のキルスイッチ)。
    case writesPaused
    /// 書き込みモードを確認できない(サーバー側の fail-closed)。
    case writeModeUnavailable
    /// 規約への同意が必要。
    case termsNotAccepted
    /// アカウントの停止・BAN。
    case accountRestricted
    /// can_post / can_comment が false だが reason が無い・未知(汎用の案内)。
    case unavailable
    /// アクセス判定を読み込めなかった(再試行できる)。
    case loadFailed(CommunityModerationFailure)
}

/// アクセス判定の状態機械: 読み込み中 / 判定 / 失敗。
/// 読み込めないとき(通信失敗・サーバーの 500 など)は、投稿・コメントの入口を出さない(`canPost` / `canComment` = false)。
/// backend も判定を読めないときは「許可」とは返さず(許可リストの読み取り失敗は 500、キルスイッチは fail-closed)、
/// 書き込み系の API 自体が同じ条件で 403 / 503 になるため、端末の既定を「書き込み不可」にしても仕様と整合する(サーバーが最終の判断)。
/// 失敗のあとは `load()` でやり直せる(行き止まりにしない)。
@MainActor
final class CommunityAccessViewModel: ObservableObject {
    @Published private(set) var state: CommunityAccessState = .loading

    private let service: CommunityAccessService
    private let flagsCache: CommunityFeatureFlagsCache

    init(service: CommunityAccessService, flagsCache: CommunityFeatureFlagsCache = CommunityFeatureFlagsCache()) {
        self.service = service
        self.flagsCache = flagsCache
    }

    /// 機能フラグ。取得済みなら backend の値、読み込み中・失敗は安全側(予想 OFF・退会の入口 OFF・投票は最後に取得できた値、無ければ既定)。
    var featureFlags: CommunityFeatureFlags {
        if case .loaded(let access) = state {
            return CommunityFeatureFlags.resolve(payload: access.features, cachedPolls: flagsCache.cachedPolls)
        }
        return CommunityFeatureFlags.resolve(payload: nil, cachedPolls: flagsCache.cachedPolls)
    }

    /// 投稿の入口を出してよいか。読み込み中・失敗は false。
    var canPost: Bool {
        guard case .loaded(let access) = state else { return false }
        return access.canPost
    }

    /// コメントの入口を出してよいか。読み込み中・失敗は false。
    var canComment: Bool {
        guard case .loaded(let access) = state else { return false }
        return access.canComment
    }

    /// 案内の種類。読み込み中、または投稿もコメントもできるときは nil。
    /// 片方だけできるとき(書き込みモード paused_posts / paused_comments)も reason の案内を返す。
    var guidance: CommunityAccessGuidance? {
        switch state {
        case .loading:
            return nil
        case .failed(let failure):
            return .loadFailed(failure)
        case .loaded(let access):
            if access.canPost && access.canComment { return nil }
            return Self.guidance(forReason: access.reason)
        }
    }

    func load() async {
        // 取得済みの判定は読み直しの間も残す(画面のちらつきを避ける)。結果が出た時点で置き換える。
        if case .failed = state {
            state = .loading
        }
        do {
            let access = try await service.fetchAccess()
            if let polls = access.features?.pollsEnabled { flagsCache.storePolls(polls) }
            state = .loaded(access)
        } catch {
            state = .failed(CommunityModerationFailure.from(error))
        }
    }

    nonisolated static func guidance(forReason reason: CommunityAccessReason?) -> CommunityAccessGuidance {
        switch reason {
        case .some(.notInvited): return .notInvited
        case .some(.writesPaused): return .writesPaused
        case .some(.writeModeUnavailable): return .writeModeUnavailable
        case .some(.termsNotAccepted): return .termsNotAccepted
        case .some(.accountRestricted): return .accountRestricted
        case .some(.unknown), .none: return .unavailable
        }
    }
}
