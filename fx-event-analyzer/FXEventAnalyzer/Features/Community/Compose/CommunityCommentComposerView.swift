import SwiftUI

/// コメント入力(投稿の詳細に埋め込む部品)。`CommunityCommentComposerViewModel`(送信・検証・失敗・確認中 202)を自分で持ち、
/// 見た目は既存の `CommunityCommentInputView`(入力欄・カウンター・結果の一文・書き込めないときの案内帯)をそのまま使う。
/// - 成功(201): 入力が空になり、`onSubmitted` に作ったコメントを渡す(一覧の `appendCreated` へ。トーストは呼び出し側で
///   `CommunityPostFlowText.commentPosted` を使える)。確認中(202): 入力欄の上に確認中の一文が出る(`onSubmitted` も呼ぶ)。
/// - 失敗: 入力欄の上に一文(入力は残る。再送できる)。
/// 詳細の画面は既に `CommunityCommentInputView` を直接持っている。この型は、詳細が自前で ViewModel を持たずに済ませたいとき用の薄い包み。
struct CommunityCommentComposerView: View {
    @StateObject private var composer: CommunityCommentComposerViewModel
    @ObservedObject private var access: CommunityAccessViewModel

    private let onSubmitted: (CommunityCommentItem) -> Void

    init(
        apiClient: APIClient,
        postId: String,
        access: CommunityAccessViewModel,
        onSubmitted: @escaping (CommunityCommentItem) -> Void = { _ in }
    ) {
        _composer = StateObject(wrappedValue: CommunityCommentComposerViewModel(
            service: CommunityCommentService(apiClient: apiClient),
            postId: postId
        ))
        self.access = access
        self.onSubmitted = onSubmitted
    }

    var body: some View {
        CommunityCommentInputView(composer: composer, access: access, onSubmitted: onSubmitted)
    }
}
