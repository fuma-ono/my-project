import Combine
import Foundation

/// コメント入力・送信の状態。
enum CommunityCommentComposerState: Equatable {
    /// 入力中(送信前)。
    case idle
    case submitting
    /// 公開された(201)。
    case submitted(CommunityCommentItem)
    /// 確認中として受け付けた(202。state が HELD。NG 語・断定の表現などのフィルタによる保留)。
    case held(CommunityCommentItem)
    case failed(CommunityCommentFailure)
}

/// コメント作成の状態機械: 入力中 → 送信中 → 公開 / 確認中 / 失敗。
/// 失敗のあとは入力を残したまま、そのまま再送できる(行き止まりにしない)。成功したら入力を空にする。
/// 入力の検証は backend の zod と同じ(trim 後 1〜200 コードポイント)。cooldown・日次上限・フィルタ・規約・書き込み停止などは
/// サーバーの応答(reason)を `CommunityCommentFailure` に分類して `.failed` に入れる。クライアントでは時間を数えない。
@MainActor
final class CommunityCommentComposerViewModel: ObservableObject {
    @Published var draft: String = ""
    @Published private(set) var state: CommunityCommentComposerState = .idle
    /// 返信の相手(「返信」を押したコメント)。nil なら投稿へのコメント。送信が成功したら外す。
    @Published var replyTarget: CommunityCommentReplyTarget?

    let postId: String

    private let service: CommunityCommentService

    init(service: CommunityCommentService, postId: String) {
        self.service = service
        self.postId = postId
    }

    var validation: CommunityCommentValidation {
        CommunityCommentValidation.validate(draft)
    }

    var characterCount: Int {
        CommunityCommentValidation.count(of: CommunityCommentValidation.trimmed(draft))
    }

    var isSubmitting: Bool {
        if case .submitting = state { return true }
        return false
    }

    /// 送信できる条件: 入力が有効で、送信中ではない。
    var canSubmit: Bool {
        validation.isValid && !isSubmitting
    }

    /// 失敗・結果の表示を消して入力中に戻す(入力は残す)。送信中は何もしない。
    func dismissResult() {
        if isSubmitting { return }
        state = .idle
    }

    /// 送信する。成功(201 / 202)したら作ったコメントを返す(一覧の `appendCreated` に渡す)。失敗・無効な入力は nil。
    @discardableResult
    func submit() async -> CommunityCommentItem? {
        guard canSubmit, case .valid(let text) = validation else { return nil }
        state = .submitting
        do {
            let item = try await service.create(postId: postId, body: text, parentCommentId: replyTarget?.commentId)
            draft = ""
            replyTarget = nil
            if item.state == .held {
                state = .held(item)
            } else {
                state = .submitted(item)
            }
            return item
        } catch {
            state = .failed(CommunityCommentFailure.from(error))
            return nil
        }
    }
}

/// 返信の相手(コメントの ID と、入力欄の上に出す名前)。
struct CommunityCommentReplyTarget: Equatable {
    let commentId: String
    let authorName: String
}
