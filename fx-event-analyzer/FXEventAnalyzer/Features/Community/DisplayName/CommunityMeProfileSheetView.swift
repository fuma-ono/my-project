import SwiftUI

/// アクセシビリティ ID(UI テスト・スクリーンショット用)。見た目の変更に影響されない。
enum CommunityMeProfileAccessibility {
    static let sheet = "community.displayName.sheet"
    static let field = "community.displayName.field"
    static let counter = "community.displayName.counter"
    static let bioField = "community.displayName.bioField"
    static let bioCounter = "community.displayName.bioCounter"
    static let save = "community.displayName.save"
    static let keepAuto = "community.displayName.keepAuto"
    static let error = "community.displayName.error"
    static let loading = "community.displayName.loading"
    static let loadError = "community.displayName.loadError"
}

/// 表示名の設定シート(構造だけの骨組み)。【仮】
/// 最終のレイアウト・配色・文言・アニメーションは UI の確定待ち(stages_v7 s1_27)。既存の部品
/// (LoadingView・ErrorView・NotoText・DesignTokens)だけで組み、独自の値は置かない。
/// 【ゲート】この画面を出す入口(設定から・はじめての投稿の前。s1_20 の同意との順序)は未配線。
/// 配線は UI の確定・同意方式(A5・法務)の決定後に別のコミットで行う。
struct CommunityMeProfileSheetView: View {
    @StateObject private var viewModel: CommunityMeProfileViewModel
    private let onSaved: (CommunityMeProfileResponse) -> Void
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, onSaved: @escaping (CommunityMeProfileResponse) -> Void = { _ in }) {
        _viewModel = StateObject(wrappedValue: CommunityMeProfileViewModel(apiClient: apiClient))
        self.onSaved = onSaved
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(DesignTokens.Colors.backgroundPrimary)
            .accessibilityIdentifier(CommunityMeProfileAccessibility.sheet)
            .task {
                if viewModel.loadState == .idle {
                    await viewModel.load()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.loadState {
        case .idle, .loading:
            LoadingView(caption: CommunityMeProfileStrings.loadingCaption)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.loading)
        case .failed(let failure):
            ErrorView(title: CommunityMeProfileStrings.title, message: failure.message, onRetry: {
                Task { await viewModel.retryLoad() }
            })
            .accessibilityIdentifier(CommunityMeProfileAccessibility.loadError)
        case .loaded, .noProfileYet:
            ScrollView { form }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            Text(CommunityMeProfileStrings.title)
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            NotoText.text(CommunityMeProfileStrings.lead, size: 13)
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            TextField(CommunityMeProfileStrings.namePlaceholder, text: $viewModel.draftName)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(!viewModel.isEditable)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.field)

            Text(viewModel.counterText)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.counter)

            NotoText.text(CommunityMeProfileStrings.bioLabel, size: 13)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            TextField(CommunityMeProfileStrings.bioPlaceholder, text: $viewModel.draftBio, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .disabled(!viewModel.isEditable)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.bioField)

            Text(viewModel.bioCounterText)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.bioCounter)

            NotoText.text(CommunityMeProfileStrings.guideline, size: 12)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            NotoText.text(CommunityMeProfileStrings.reservedNote, size: 12)
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            if let message = viewModel.errorMessage {
                Text(message)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.statusError)
                    .accessibilityIdentifier(CommunityMeProfileAccessibility.error)
            }

            Button {
                Task {
                    if let updated = await viewModel.save() {
                        onSaved(updated)
                    }
                    if viewModel.saveState == .saved {
                        dismiss()
                    }
                }
            } label: {
                Text(CommunityMeProfileStrings.saveButton)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignTokens.Colors.accentPrimary)
            .disabled(!viewModel.canSave)
            .accessibilityIdentifier(CommunityMeProfileAccessibility.save)

            if viewModel.canKeepAutoName {
                Button {
                    dismiss()
                } label: {
                    Text(CommunityMeProfileStrings.keepAutoButton)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(CommunityMeProfileAccessibility.keepAuto)
            }
        }
        .padding(DesignTokens.Spacing.md)
    }
}
