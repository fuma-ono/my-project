import SwiftUI

/// 自分の投稿の削除の確認ダイアログ(`.communityPostDeleteDialog`)。【仮】
/// 投稿を `pendingPost` に入れるとダイアログが出る(「…」メニューの「削除」から)。「削除する」で DELETE して、
/// 成功なら `onDeleted`(フィードから外す・詳細を閉じる)、失敗なら `onFailed`(トーストに出す一文)を呼ぶ。
/// 削除は書き込み停止中でも通る(サーバー側)。404 は失敗として扱う(成功扱いにしない)。
private struct CommunityPostDeleteDialogModifier: ViewModifier {
    @Binding var pendingPost: CommunityPost?
    let apiClient: APIClient
    let onDeleted: (CommunityPost) -> Void
    let onFailed: (String) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            CommunityFeedText.deleteConfirmTitle.text,
            isPresented: Binding(
                get: { pendingPost != nil },
                set: { if !$0 { pendingPost = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingPost
        ) { target in
            Button(CommunityFeedText.deleteConfirm.text, role: .destructive) {
                Task { await perform(target) }
            }
            Button(CommunityFeedText.cancel.text, role: .cancel) {}
        } message: { _ in
            Text(CommunityPostFlowText.deleteNote.text)
        }
    }

    @MainActor
    private func perform(_ target: CommunityPost) async {
        let viewModel = CommunityPostDeleteViewModel(
            service: CommunityPostService(apiClient: apiClient),
            postId: target.id
        )
        if await viewModel.delete() {
            onDeleted(target)
        } else if case .failed(let failure) = viewModel.state {
            onFailed(CommunityFeedText.message(for: failure).text)
        }
    }
}

extension View {
    /// 投稿の削除の確認ダイアログを付ける。`pendingPost` に削除したい自分の投稿を入れると出る。
    func communityPostDeleteDialog(
        pendingPost: Binding<CommunityPost?>,
        apiClient: APIClient,
        onDeleted: @escaping (CommunityPost) -> Void,
        onFailed: @escaping (String) -> Void
    ) -> some View {
        modifier(CommunityPostDeleteDialogModifier(
            pendingPost: pendingPost,
            apiClient: apiClient,
            onDeleted: onDeleted,
            onFailed: onFailed
        ))
    }
}
