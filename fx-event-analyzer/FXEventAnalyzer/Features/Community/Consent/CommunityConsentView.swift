import SwiftUI

/// 1. ガイドライン・規約への同意の画面。【仮】文言は法務の確認前のまま(既存の文言を使う)。見本 s1_20 の構造:
/// 暗くした画面の中央に、見出し・要約・全文へのリンク・「上記に同意します」のチェック・「キャンセル」「同意して投稿する」を持つカード。
/// 利用規約・プライバシーポリシーは既存のアプリ内の文書(`LegalDocuments`)をシートで開く。
/// 「同意する」「キャンセル(同意しない)」は `CommunityPostFlowViewModel` に渡すだけ(同意しない = 閲覧専用で閉じる)。
struct CommunityConsentView: View {
    @ObservedObject var flow: CommunityPostFlowViewModel
    @Environment(\.flowUnit) private var k
    @State private var legalDocument: LegalDocument?
    @State private var isChecked = false

    var body: some View {
        ScrollView {
            card
                .padding(.horizontal, 60 * k)
                .padding(.top, (380 - 181) * k)
                .padding(.bottom, 24 * k)
        }
        .sheet(item: $legalDocument) { document in
            LegalDocumentSheet(document: document)
        }
        .accessibilityIdentifier("community.consent")
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 36 * k, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            FlowText.text(CommunityPostFlowText.consentTitle.text, px: 33)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.top, 45 * k)
            FlowText.text(leadText, px: 26)
                .foregroundStyle(CommunityPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 14 * k)

            VStack(alignment: .leading, spacing: 23 * k) {
                ForEach(CommunityPostFlowText.guidelineItems.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 0) {
                        FlowText.text("・", px: 31)
                        FlowText.text(CommunityPostFlowText.guidelineItems[index].text, px: 31)
                            .lineSpacing(0)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(CommunityPalette.textBody)
                }
            }
            .padding(.top, 44 * k)

            VStack(alignment: .leading, spacing: 10 * k) {
                linkButton(CommunityPostFlowText.termsLink.text, id: "community.consent.terms") {
                    legalDocument = LegalDocuments.terms
                }
                linkButton(CommunityPostFlowText.privacyLink.text, id: "community.consent.privacy") {
                    legalDocument = LegalDocuments.privacy
                }
            }
            .padding(.top, 30 * k)

            Button {
                isChecked.toggle()
            } label: {
                HStack(spacing: 20 * k) {
                    RoundedRectangle(cornerRadius: 8 * k)
                        .stroke(CommunityPalette.accent, lineWidth: 2 * k)
                        .background(RoundedRectangle(cornerRadius: 8 * k).fill(CommunityPalette.accent.opacity(isChecked ? 0.12 : 0)))
                        .frame(width: 46 * k, height: 46 * k)
                        .overlay {
                            if isChecked {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 28 * k, weight: .bold))
                                    .foregroundStyle(CommunityPalette.accent)
                            }
                        }
                    FlowText.text(CommunityPostFlowText.consentCheckbox.text, px: 31)
                        .foregroundStyle(Color.white)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(flow.isWorking)
            .padding(.top, 38 * k)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("community.consent.check")

            if let message = flow.consentErrorMessage {
                CommunityFlowErrorText(text: message, accessibilityId: "community.consent.error")
                    .padding(.top, 20 * k)
            }

            HStack(spacing: 20 * k) {
                CommunityFlowSecondaryButton(
                    title: CommunityPostFlowText.decline.text,
                    isEnabled: !flow.isWorking,
                    accessibilityId: "community.consent.decline",
                    labelPx: 29
                ) {
                    flow.decline()
                }
                .frame(width: 270 * k)
                CommunityFlowPrimaryButton(
                    title: flow.isReconsent ? CommunityPostFlowText.agreeReconsent.text : CommunityPostFlowText.agree.text,
                    isLoading: flow.isWorking,
                    isEnabled: isChecked,
                    accessibilityId: "community.consent.agree",
                    labelPx: 30
                ) {
                    Task { await flow.agree() }
                }
            }
            .padding(.top, 60 * k)

            FlowText.text(CommunityPostFlowText.declineNote.text, px: 26)
                .foregroundStyle(CommunityPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 36 * k)
        }
        .padding(.horizontal, 40 * k)
        .padding(.bottom, 62 * k)
        .background(
            shape
                .fill(LinearGradient(colors: [CommunityPalette.sheetTop, CommunityPalette.sheetBottom], startPoint: .top, endPoint: .bottom))
                .overlay(shape.stroke(CommunityPalette.outlineBorder, lineWidth: 2 * k))
                .shadow(color: Color(red: 0, green: 100 / 255, blue: 220 / 255).opacity(0.4), radius: 20 * k)
        )
    }

    private var leadText: String {
        flow.isReconsent ? CommunityPostFlowText.reconsentLead.text : CommunityPostFlowText.consentLead.text
    }

    private func linkButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6 * k) {
                FlowText.text(title, px: 29)
                    .foregroundStyle(CommunityPalette.link)
                Image(systemName: "chevron.right")
                    .font(.system(size: 22 * k, weight: .semibold))
                    .foregroundStyle(CommunityPalette.link)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
