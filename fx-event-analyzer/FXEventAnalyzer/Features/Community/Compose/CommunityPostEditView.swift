import SwiftUI

/// 自分の投稿の編集画面(sheet で出す)。【仮】構造だけ。
/// 保存・検証・失敗の分類は既存の `CommunityPostEditViewModel`(変えた項目だけ PATCH)を使う。
/// 編集できるのは投稿から 15 分以内(超えると 403 EDIT_WINDOW_EXPIRED。判断はサーバー。ここは注意書きと、失敗の文言・ダイアログ)。
/// 保存に成功したら `onSaved` を呼び、「更新しました」を少し見せてから閉じる。
struct CommunityPostEditView: View {
    @StateObject private var viewModel: CommunityPostEditViewModel
    @State private var dialogMessage: String?
    @Environment(\.dismiss) private var dismiss

    private let onSaved: (CommunityPost) -> Void

    init(apiClient: APIClient, post: CommunityPost, onSaved: @escaping (CommunityPost) -> Void) {
        _viewModel = StateObject(wrappedValue: CommunityPostEditViewModel(
            service: CommunityPostService(apiClient: apiClient),
            post: post
        ))
        self.onSaved = onSaved
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(CommunityFeedText.cancel.text) { dismiss() }
                    .foregroundStyle(V5P.cyan)
                    .accessibilityIdentifier("community.edit.cancel")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            form
        }
        .background(SettingsCardStyle.cardFill.ignoresSafeArea())
        .onChange(of: viewModel.state) { _, newState in
            handle(newState)
        }
        .alert(
            CommunityPostFlowText.dialogTitle.text,
            isPresented: Binding(
                get: { dialogMessage != nil },
                set: { if !$0 { dialogMessage = nil } }
            ),
            actions: {
                Button(CommunityPostFlowText.ok.text, role: .cancel) {}
            },
            message: {
                Text(dialogMessage ?? "")
            }
        )
        .accessibilityIdentifier("community.edit")
    }

    private var isSaving: Bool { viewModel.state == .saving }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(CommunityFeedText.editTitle.text)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.white)
                CommunityFlowCaption(text: CommunityPostFlowText.editWindowNote.text)

                TextField(CommunityPostFlowText.titlePlaceholder.text, text: $viewModel.draftTitle)
                    .disabled(isSaving)
                    .communityFlowField()
                    .accessibilityIdentifier("community.edit.title")

                TextEditor(text: $viewModel.draftBody)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 160)
                    .disabled(isSaving)
                    .communityFlowField()
                    .accessibilityIdentifier("community.edit.body")

                if let message = issueMessage {
                    CommunityFlowErrorText(text: message, accessibilityId: "community.edit.issue")
                }
                if case .failed(let failure) = viewModel.state {
                    CommunityFlowErrorText(text: CommunityFeedText.message(for: failure).text, accessibilityId: "community.edit.failure")
                }
                if case .saved = viewModel.state {
                    CommunityFlowCaption(text: CommunityFeedText.edited.text)
                        .accessibilityIdentifier("community.edit.saved")
                }

                CommunityFlowPrimaryButton(
                    title: isSaving ? CommunityFeedText.submitting.text : CommunityFeedText.save.text,
                    isLoading: isSaving,
                    isEnabled: viewModel.canSave,
                    accessibilityId: "community.edit.save"
                ) {
                    Task { _ = await viewModel.save() }
                }
            }
            .padding(20)
        }
    }

    /// 入力の不備(長さの超過だけ。空欄は保存ボタンが押せないだけで文は出さない)。
    private var issueMessage: String? {
        for issue in viewModel.issues {
            switch issue {
            case .titleTooLong, .bodyTooLong:
                return CommunityFeedText.message(for: issue).text
            case .titleEmpty, .bodyEmpty:
                continue
            }
        }
        return nil
    }

    private func handle(_ state: CommunityPostEditState) {
        switch state {
        case .saved(let updated):
            onSaved(updated)
            Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                dismiss()
            }
        case .failed(let failure):
            if CommunityPostFlowText.presentation(for: failure) == .dialog {
                dialogMessage = CommunityFeedText.message(for: failure).text
            }
        case .editing, .saving:
            break
        }
    }
}
