import SwiftUI

/// 2. 表示名の設定の画面(初めての投稿の流れの中)。【仮】構造だけ。
/// 既存の `CommunityMeProfileSheetView`(設定からの変更用)とは別。こちらは流れの状態機械(`CommunityPostFlowViewModel`)に載り、
/// 保存の失敗(使えない名前・通信・同意の記録の失敗)はこの画面にその場で出す(画面は変わらない)。
struct CommunityDisplayNameStepView: View {
    @ObservedObject var flow: CommunityPostFlowViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(CommunityPostFlowText.nameTitle.text)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.white)
                CommunityFlowCaption(text: CommunityPostFlowText.nameLead.text)

                TextField(CommunityMeProfileStrings.namePlaceholder, text: $flow.draftName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .disabled(flow.isWorking)
                    .communityFlowField()
                    .accessibilityIdentifier("community.name.field")

                Text(flow.nameCounterText)
                    .font(.caption)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("community.name.counter")

                CommunityFlowCaption(text: CommunityMeProfileStrings.guideline)
                CommunityFlowCaption(text: CommunityMeProfileStrings.reservedNote)

                if let message = flow.nameErrorMessage {
                    CommunityFlowErrorText(text: message, accessibilityId: "community.name.error")
                }

                CommunityFlowPrimaryButton(
                    title: flow.isWorking ? CommunityPostFlowText.nameSaving.text : CommunityPostFlowText.nameSave.text,
                    isLoading: flow.isWorking,
                    isEnabled: flow.canSaveName,
                    accessibilityId: "community.name.save"
                ) {
                    Task { await flow.saveName() }
                }

                if flow.canKeepCurrentName {
                    CommunityFlowSecondaryButton(
                        title: CommunityPostFlowText.nameKeepCurrent.text,
                        accessibilityId: "community.name.keep"
                    ) {
                        Task { await flow.keepCurrentName() }
                    }
                }
                CommunityFlowCaption(text: CommunityPostFlowText.nameConsentNote.text)
            }
            .padding(20)
        }
        .accessibilityIdentifier("community.name")
    }
}
