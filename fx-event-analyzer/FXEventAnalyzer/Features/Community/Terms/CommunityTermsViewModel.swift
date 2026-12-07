import Combine
import Foundation

/// 規約の確認・同意の状態。
enum CommunityTermsState: Equatable {
    case idle
    /// 同意の状況を取得中(GET /community/me)。
    case checking
    case checkFailed(CommunityTermsFailure)
    /// 同意済み(同意は不要)。
    case upToDate
    /// 同意が必要(初回・再同意)。
    case consentRequired(CommunityTermsStatus)
    case accepting
    case acceptFailed(CommunityTermsFailure)
    /// 同意した(応答の me を持つ)。
    case accepted(CommunityMeProfileResponse)
}

/// 規約の同意の状態機械(穴 3): idle --check()--> checking --> upToDate / consentRequired / checkFailed、
/// consentRequired --accept()--> accepting --> accepted / acceptFailed(再試行は accept())。
/// - 同意の状況は GET /community/me(既存の `CommunityMeProfileService`)の terms_version・latest_terms_version から判定する。
///   作者の行がまだ無い(404)場合は「未同意・最新の版は不明」として扱う。
/// - 送る版は最新の版。不明な場合は通信せず `.acceptFailed(.versionUnknown)`(版を推測して送らない)。
/// - `.acceptFailed(.versionMismatch)` は規約が更新された合図。View は `check()` で取り直す。
@MainActor
final class CommunityTermsViewModel: ObservableObject {
    @Published private(set) var state: CommunityTermsState = .idle

    private let service: CommunityTermsService
    private let meService: CommunityMeProfileService
    private var pendingStatus: CommunityTermsStatus?

    init(service: CommunityTermsService, meService: CommunityMeProfileService) {
        self.service = service
        self.meService = meService
    }

    /// 同意の状況を取得して判定する(初回・再確認・再試行)。同意の送信中は何もしない。
    func check() async {
        if case .accepting = state { return }
        state = .checking
        pendingStatus = nil
        do {
            let me = try await meService.fetchMe()
            apply(CommunityTermsStatus.evaluate(me))
        } catch {
            if CommunityMeProfileFailure.from(error) == .profileNotFound {
                apply(CommunityTermsStatus.evaluate(nil))
            } else {
                state = .checkFailed(CommunityTermsFailure.from(error))
            }
        }
    }

    /// 同意する。`.consentRequired` または `.acceptFailed`(再試行)のときだけ動く。成功なら true。
    @discardableResult
    func accept() async -> Bool {
        switch state {
        case .consentRequired, .acceptFailed:
            break
        case .idle, .checking, .checkFailed, .upToDate, .accepting, .accepted:
            return false
        }
        guard let version = pendingStatus?.versionToAccept else {
            state = .acceptFailed(.versionUnknown)
            return false
        }
        state = .accepting
        do {
            let me = try await service.accept(version: version)
            state = .accepted(me)
            return true
        } catch {
            state = .acceptFailed(CommunityTermsFailure.from(error))
            return false
        }
    }

    private func apply(_ status: CommunityTermsStatus) {
        if status.requiresConsent {
            pendingStatus = status
            state = .consentRequired(status)
        } else {
            pendingStatus = nil
            state = .upToDate
        }
    }
}
