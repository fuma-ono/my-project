import Combine
import Foundation

/// 投稿の作成の状態。
enum CommunityComposerState: Equatable {
    case editing
    case submitting
    /// 公開された(201)。
    case published(CommunityPost)
    /// 確認中として受け付けられた(202。state が HELD)。公開は運営の確認のあと。
    case held(CommunityPost)
    case failed(CommunityPostsFailure)
}

/// 投稿の作成(POST /community/posts)。入力・検証・送信の状態機械。
/// 種類は ANALYSIS 固定(予想はフラグ OFF のため含めない)。fx_pair_id・event_id は任意のタグ。
/// 失敗の分類: cooldown(429 COOLDOWN)・dailyLimit(429 DAILY_LIMIT)・filterRejected(422 FILTER_*)・
/// termsNotAccepted(403)・writesPaused(503)・notInvited(403) などは `CommunityPostsFailure`。保留は 202(`.held`)。
@MainActor
final class CommunityComposerViewModel: ObservableObject {
    /// 入力が変わると、失敗の表示は消える(送信中・送信済みは変えない)。
    @Published var draftTitle: String = "" {
        didSet { if draftTitle != oldValue { resetFailure() } }
    }
    @Published var draftBody: String = "" {
        didSet { if draftBody != oldValue { resetFailure() } }
    }
    @Published var selectedPairId: String?
    @Published var selectedEventId: String?
    @Published private(set) var state: CommunityComposerState = .editing
    /// COOLDOWN を受けたとき、再び投稿できる見込みの時刻(目安。判断はサーバー)。
    @Published private(set) var cooldownEndsAt: Date?

    private let service: CommunityPostService
    private let now: () -> Date

    init(service: CommunityPostService, now: @escaping () -> Date = { Date() }) {
        self.service = service
        self.now = now
    }

    // MARK: - 派生の値

    /// 入力の不備(title → body の順)。空なら送れる。
    var issues: [CommunityComposerIssue] {
        CommunityComposerLimits.issues(title: draftTitle, body: draftBody)
    }

    var titleCount: Int { CommunityComposerLimits.count(of: CommunityComposerLimits.trimmed(draftTitle)) }
    var bodyCount: Int { CommunityComposerLimits.count(of: CommunityComposerLimits.trimmed(draftBody)) }

    var canSubmit: Bool {
        guard issues.isEmpty else { return false }
        switch state {
        case .editing, .failed: return true
        case .submitting, .published, .held: return false
        }
    }

    /// COOLDOWN の目安の残り秒数(無ければ nil)。
    func cooldownRemainingSeconds() -> Int? {
        guard let end = cooldownEndsAt else { return nil }
        let remaining = Int(end.timeIntervalSince(now()).rounded(.up))
        return remaining > 0 ? remaining : nil
    }

    // MARK: - 操作

    /// 送信する。成功したら投稿を返す(公開・確認中のどちらも)。失敗は state の `.failed`。
    @discardableResult
    func submit() async -> CommunityPost? {
        guard canSubmit else { return nil }
        let body = CommunityPostCreateBody(
            kind: .analysis,
            title: CommunityComposerLimits.trimmed(draftTitle),
            body: CommunityComposerLimits.trimmed(draftBody),
            fxPairId: selectedPairId,
            eventId: selectedEventId
        )
        state = .submitting
        do {
            let post = try await service.createPost(body)
            cooldownEndsAt = nil
            state = post.state == .held ? .held(post) : .published(post)
            return post
        } catch {
            let failure = CommunityPostsFailure.from(error)
            if failure == .cooldown {
                cooldownEndsAt = now().addingTimeInterval(TimeInterval(CommunityComposerLimits.cooldownSeconds))
            }
            state = .failed(failure)
            return nil
        }
    }

    private func resetFailure() {
        if case .failed = state { state = .editing }
    }
}
