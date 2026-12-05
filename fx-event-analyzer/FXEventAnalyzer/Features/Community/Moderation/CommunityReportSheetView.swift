import SwiftUI

/// 通報シート(stages_v7 s1_12)。構造だけのスケルトン(見た目・最終の文言は UI の最終仕様の後。文言は全て【仮】)。
/// 既存の `SettingsListOptionSheet`・`SettingsListOptionRow`・`AccountPrimaryButton` だけで組む。独自の色・余白は置かない。
/// 呼び出し側が `.sheet` で出す。対象の種類・ID は呼び出し側が渡す(他人の投稿・コメントの「…」→「通報」)。
struct CommunityReportSheetView: View {
    @StateObject private var viewModel: CommunityReportViewModel
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, targetType: CommunityReportTargetType, targetId: String) {
        _viewModel = StateObject(wrappedValue: CommunityReportViewModel(
            service: CommunityModerationService(apiClient: apiClient),
            targetType: targetType,
            targetId: targetId
        ))
    }

    var body: some View {
        SettingsListOptionSheet(
            title: CommunityModerationText.reportTitle.text,
            footer: CommunityModerationText.reportFootnote.text
        ) {
            Text(CommunityModerationText.reportPrompt.text)
                .font(.footnote)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            ForEach(CommunityReportReason.allCases, id: \.self) { reason in
                SettingsListOptionRow(
                    label: CommunityModerationText.reasonLabel(reason).text,
                    isSelected: viewModel.selectedReason == reason
                ) {
                    viewModel.select(reason)
                }
                .accessibilityIdentifier("community.report.reason.\(reason.rawValue)")
            }
            statusText
            actionButtons
        }
    }

    private var isFinished: Bool {
        viewModel.state == .submitted || viewModel.state == .duplicate
    }

    @ViewBuilder private var statusText: some View {
        switch viewModel.state {
        case .idle:
            EmptyView()
        case .submitting:
            statusLabel(CommunityModerationText.reportSubmitting.text)
        case .submitted:
            statusLabel(CommunityModerationText.reportDone.text)
        case .duplicate:
            statusLabel(CommunityModerationText.reportDuplicate.text)
        case .failed(let failure):
            statusLabel(CommunityModerationText.message(for: failure).text)
        }
    }

    private func statusLabel(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityIdentifier("community.report.status")
    }

    @ViewBuilder private var actionButtons: some View {
        VStack(spacing: 8) {
            if isFinished {
                AccountSecondaryButton(title: CommunityModerationText.close.text) { dismiss() }
                    .accessibilityIdentifier("community.report.close")
            } else {
                AccountPrimaryButton(
                    title: CommunityModerationText.reportSubmit.text,
                    isLoading: viewModel.state == .submitting,
                    isEnabled: viewModel.canSubmit
                ) {
                    Task { await viewModel.submit() }
                }
                .accessibilityIdentifier("community.report.submit")
                AccountSecondaryButton(title: CommunityModerationText.reportCancel.text) { dismiss() }
                    .accessibilityIdentifier("community.report.cancel")
            }
        }
        .padding(.vertical, 10)
    }
}
