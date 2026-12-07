import Combine
import Foundation

/// 投稿の編集の状態。
enum CommunityPostEditState: Equatable {
    case editing
    case saving
    case saved(CommunityPost)
    case failed(CommunityPostsFailure)
}

/// 投稿の編集(PATCH /community/posts/:id)。変えられるのは title・body だけ(種類・ペア・イベント・予想は変えられない)。
/// 編集できるのは本人の公開中・確認中の投稿で、投稿から 15 分以内(超えると 403 EDIT_WINDOW_EXPIRED)。
/// 15 分の判断はサーバーの時計。ここの `isWithinEditWindow` は画面の目安だけで、送信は止めない。
@MainActor
final class CommunityPostEditViewModel: ObservableObject {
    @Published var draftTitle: String {
        didSet { if draftTitle != oldValue { resetFailure() } }
    }
    @Published var draftBody: String {
        didSet { if draftBody != oldValue { resetFailure() } }
    }
    @Published private(set) var state: CommunityPostEditState = .editing
    /// 編集の対象(保存に成功したら新しい投稿に置き換わる)。
    @Published private(set) var post: CommunityPost

    private let service: CommunityPostService
    private let now: () -> Date

    init(service: CommunityPostService, post: CommunityPost, now: @escaping () -> Date = { Date() }) {
        self.service = service
        self.post = post
        self.draftTitle = post.title ?? ""
        self.draftBody = post.body ?? ""
        self.now = now
    }

    // MARK: - 派生の値

    /// 編集の入口を出せる投稿か(本人・公開中か確認中・本文あり)。
    var isEditableByState: Bool {
        post.isOwn && (post.state == .published || post.state == .held)
    }

    /// 投稿から 15 分以内か(目安)。
    func isWithinEditWindow() -> Bool {
        now().timeIntervalSince(post.createdAt) <= TimeInterval(CommunityComposerLimits.editWindowMinutes * 60)
    }

    /// 入力の不備。title が元から無い投稿(予想つき)で title が空のままのときは不備にしない(送らない)。
    var issues: [CommunityComposerIssue] {
        var result: [CommunityComposerIssue] = []
        if titleChanged || post.title != nil, let issue = CommunityComposerLimits.titleIssue(draftTitle) {
            result.append(issue)
        }
        if let issue = CommunityComposerLimits.bodyIssue(draftBody) {
            result.append(issue)
        }
        return result
    }

    private var titleChanged: Bool {
        CommunityComposerLimits.trimmed(draftTitle) != (post.title ?? "")
    }

    private var bodyChanged: Bool {
        CommunityComposerLimits.trimmed(draftBody) != (post.body ?? "")
    }

    /// 変更があるか。
    var hasChanges: Bool { titleChanged || bodyChanged }

    var canSave: Bool {
        guard isEditableByState, hasChanges, issues.isEmpty else { return false }
        switch state {
        case .editing, .failed: return true
        case .saving, .saved: return false
        }
    }

    // MARK: - 操作

    /// 保存する。変えた項目だけを送る。成功したら更新後の投稿を返す。
    @discardableResult
    func save() async -> CommunityPost? {
        guard canSave else { return nil }
        let body = CommunityPostEditBody(
            title: titleChanged ? CommunityComposerLimits.trimmed(draftTitle) : nil,
            body: bodyChanged ? CommunityComposerLimits.trimmed(draftBody) : nil
        )
        state = .saving
        do {
            let updated = try await service.editPost(id: post.id, body)
            post = updated
            draftTitle = updated.title ?? ""
            draftBody = updated.body ?? ""
            state = .saved(updated)
            return updated
        } catch {
            state = .failed(CommunityPostsFailure.from(error))
            return nil
        }
    }

    private func resetFailure() {
        if case .failed = state { state = .editing }
    }
}
