import SwiftUI

/// 1. ガイドライン・規約への同意の画面。【仮】構造だけ(最終の文言・見た目・法務の確認は未了)。
/// 利用規約・プライバシーポリシーは既存のアプリ内の文書(`LegalDocuments`)をシートで開く。
/// 「同意する」「同意しない」は `CommunityPostFlowViewModel` に渡すだけ(同意しない = 閲覧専用で閉じる)。
struct CommunityConsentView: View {
    @ObservedObject var flow: CommunityPostFlowViewModel
    @State private var legalDocument: LegalDocument?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(CommunityPostFlowText.consentTitle.text)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.white)
                CommunityFlowCaption(text: leadText)

                VStack(alignment: .leading, spacing: 10) {
                    Text(CommunityPostFlowText.guidelineHeading.text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(V5P.cyan)
                    ForEach(CommunityPostFlowText.guidelineItems.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 8) {
                            Text("・").foregroundStyle(V5P.cyan)
                            Text(CommunityPostFlowText.guidelineItems[index].text)
                                .font(.footnote)
                                .foregroundStyle(Color.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AccountCardBackground())

                VStack(alignment: .leading, spacing: 8) {
                    linkButton(CommunityPostFlowText.termsLink.text, id: "community.consent.terms") {
                        legalDocument = LegalDocuments.terms
                    }
                    linkButton(CommunityPostFlowText.privacyLink.text, id: "community.consent.privacy") {
                        legalDocument = LegalDocuments.privacy
                    }
                }

                if let message = flow.consentErrorMessage {
                    CommunityFlowErrorText(text: message, accessibilityId: "community.consent.error")
                }

                CommunityFlowPrimaryButton(
                    title: flow.isReconsent ? CommunityPostFlowText.agreeReconsent.text : CommunityPostFlowText.agree.text,
                    isLoading: flow.isWorking,
                    accessibilityId: "community.consent.agree"
                ) {
                    Task { await flow.agree() }
                }
                CommunityFlowSecondaryButton(
                    title: CommunityPostFlowText.decline.text,
                    isEnabled: !flow.isWorking,
                    accessibilityId: "community.consent.decline"
                ) {
                    flow.decline()
                }
                CommunityFlowCaption(text: CommunityPostFlowText.declineNote.text)
            }
            .padding(20)
        }
        .sheet(item: $legalDocument) { document in
            LegalDocumentSheet(document: document)
        }
        .accessibilityIdentifier("community.consent")
    }

    private var leadText: String {
        flow.isReconsent ? CommunityPostFlowText.reconsentLead.text : CommunityPostFlowText.consentLead.text
    }

    private func linkButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(V5P.cyan)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundStyle(SettingsCardStyle.chevronColor)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
