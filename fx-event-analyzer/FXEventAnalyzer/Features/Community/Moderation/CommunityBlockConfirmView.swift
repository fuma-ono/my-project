import SwiftUI

/// ブロック確認(stages_v7 s1_13)。構造だけのスケルトン(見た目・最終の文言は UI の最終仕様の後。文言は全て【仮】)。
/// s1_13 は確認ダイアログだが、最終の形が決まるまで既存のシート部品(`SettingsListOptionSheet`)で出す。
/// 呼び出し側が `.sheet` で出す。
struct CommunityBlockConfirmView: View {
    @StateObject private var viewModel: CommunityBlockConfirmViewModel
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, userId: String, displayName: String) {
        _viewModel = StateObject(wrappedValue: CommunityBlockConfirmViewModel(
            service: CommunityModerationService(apiClient: apiClient),
            userId: userId,
            displayName: displayName
        ))
    }

    var body: some View {
        SettingsListOptionSheet(title: CommunityModerationText.blockTitle.text, footer: nil) {
            VStack(alignment: .leading, spacing: 8) {
                Text(viewModel.displayName)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("community.block.name")
                Text(CommunityModerationText.blockEffect.text)
                    .foregroundStyle(.white)
                Text(CommunityModerationText.blockNotNotified.text)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                Text(CommunityModerationText.blockUndoHint.text)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                statusText
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            actionButtons
        }
    }

    @ViewBuilder private var statusText: some View {
        switch viewModel.state {
        case .confirming:
            EmptyView()
        case .blocking:
            Text(CommunityModerationText.blockBlocking.text)
                .foregroundStyle(.white)
                .accessibilityIdentifier("community.block.status")
        case .blocked:
            Text(CommunityModerationText.blockDone.text)
                .foregroundStyle(.white)
                .accessibilityIdentifier("community.block.status")
        case .failed(let failure):
            Text(CommunityModerationText.message(for: failure).text)
                .foregroundStyle(.white)
                .accessibilityIdentifier("community.block.status")
        }
    }

    @ViewBuilder private var actionButtons: some View {
        VStack(spacing: 8) {
            if viewModel.state == .blocked {
                AccountSecondaryButton(title: CommunityModerationText.close.text) { dismiss() }
                    .accessibilityIdentifier("community.block.close")
            } else {
                AccountPrimaryButton(
                    title: CommunityModerationText.blockConfirm.text,
                    isLoading: viewModel.state == .blocking,
                    isEnabled: true,
                    destructive: true
                ) {
                    Task { await viewModel.confirm() }
                }
                .accessibilityIdentifier("community.block.confirm")
                AccountSecondaryButton(title: CommunityModerationText.blockCancel.text) { dismiss() }
                    .accessibilityIdentifier("community.block.cancel")
            }
        }
        .padding(.vertical, 10)
    }
}
