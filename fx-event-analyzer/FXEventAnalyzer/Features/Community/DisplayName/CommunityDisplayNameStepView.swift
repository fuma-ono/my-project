import SwiftUI

/// 2. 表示名の設定の画面(初めての投稿の流れの中)。見本 s1_27 の構造: 暗くした画面の下から出る下のシート
/// (自動の名前の入力欄・文字数・案内・「保存して続ける」・「自動の名前のままにする」)。
/// 既存の `CommunityMeProfileSheetView`(設定からの変更用)とは別。こちらは流れの状態機械(`CommunityPostFlowViewModel`)に載り、
/// 保存の失敗(使えない名前・通信・同意の記録の失敗)は入力欄の下にその場で出す(画面は変わらない)。
struct CommunityDisplayNameStepView: View {
    @ObservedObject var flow: CommunityPostFlowViewModel
    @Environment(\.flowUnit) private var k

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            sheet
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .accessibilityIdentifier("community.name")
    }

    private var sheet: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 34 * k, topTrailingRadius: 34 * k)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Capsule()
                    .fill(CommunityPalette.hex(0x2B4A75))
                    .frame(width: 100 * k, height: 8 * k)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14 * k)
                FlowText.text(CommunityPostFlowText.nameTitle.text, px: 30)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 21 * k)
                FlowText.text(CommunityPostFlowText.nameLead.text, px: 22)
                    .foregroundStyle(CommunityPalette.textBody)
                    .padding(.top, 33 * k)

                nameField
                    .padding(.top, 34 * k)

                VStack(alignment: .leading, spacing: 8.5 * k) {
                    CommunityFlowCaption(text: CommunityMeProfileStrings.guideline)
                    CommunityFlowCaption(text: CommunityMeProfileStrings.reservedNote)
                }
                .padding(.top, 28 * k)

                if let message = flow.nameErrorMessage {
                    CommunityFlowErrorText(text: message, accessibilityId: "community.name.error")
                        .padding(.top, 16 * k)
                }

                CommunityFlowPrimaryButton(
                    title: flow.isWorking ? CommunityPostFlowText.nameSaving.text : CommunityPostFlowText.nameSave.text,
                    isLoading: flow.isWorking,
                    isEnabled: flow.canSaveName,
                    accessibilityId: "community.name.save"
                ) {
                    Task { await flow.saveName() }
                }
                .padding(.top, 70 * k)

                if flow.canKeepCurrentName {
                    CommunityFlowSecondaryButton(
                        title: CommunityPostFlowText.nameKeepCurrent.text,
                        accessibilityId: "community.name.keep"
                    ) {
                        Task { await flow.keepCurrentName() }
                    }
                    .padding(.top, 16 * k)
                }
                CommunityFlowCaption(text: CommunityPostFlowText.nameConsentNote.text)
                    .padding(.top, 24 * k)
                Color.clear.frame(height: 60 * k)
            }
            .padding(.horizontal, 60 * k)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(
            shape
                .fill(LinearGradient(colors: [CommunityPalette.sheetTop, CommunityPalette.sheetBottom], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { shape.stroke(CommunityPalette.outlineBorder, lineWidth: 2 * k) }
                .shadow(color: Color(red: 0, green: 100 / 255, blue: 220 / 255).opacity(0.35), radius: 15 * k, y: -5 * k)
        )
        .frame(height: 907 * k)
    }

    private var nameField: some View {
        let hasError = flow.nameErrorMessage != nil
        return HStack(spacing: 0) {
            TextField("", text: $flow.draftName, prompt: Text(CommunityMeProfileStrings.namePlaceholder).foregroundColor(CommunityPalette.textPlaceholder))
                .flowFont(px: 28)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(flow.isWorking)
                .foregroundStyle(Color.white)
                .accessibilityIdentifier("community.name.field")
            FlowText.text(flow.nameCounterText, px: 19)
                .foregroundStyle(CommunityPalette.textSecondary)
                .accessibilityIdentifier("community.name.counter")
        }
        .padding(.horizontal, 30 * k)
        .frame(height: 82 * k)
        .background(
            RoundedRectangle(cornerRadius: 22 * k, style: .continuous)
                .fill(CommunityPalette.optionFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 22 * k, style: .continuous)
                        .stroke(hasError ? V5P.red : CommunityPalette.hex(0x00B4EC), lineWidth: 2 * k)
                )
        )
    }
}
