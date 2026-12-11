import SwiftUI

/// 『みんなの分析』投稿の流れの入口(フィードの `onCompose` から sheet / fullScreenCover で出す)。
/// 順序: 1) ガイドライン・規約への同意 → 2) 表示名 → 3) 作成 → 4) 投稿(状態機械は `CommunityPostFlowViewModel`)。
/// - 既に投稿できる(同意済み)ときは確認だけで作成へ進む。
/// - 同意しない: `onFinished(.declined)`(閲覧専用のまま)。投稿できない状態(招待外・停止など)は案内を出す。
/// - `onPosted` は投稿が受け付けられた時点(公開・確認中)で呼ぶ。フィードの再読み込みはこちらで行う
///   (結果の画面を閉じる前にシートをスワイプで閉じられても取りこぼさないため)。`onFinished` は閉じるときに 1 回。
/// 【仮】見た目は紺・青・シアンの暫定。最終のデザインで差し替える。
struct CommunityPostFlowView: View {
    @StateObject private var flow: CommunityPostFlowViewModel

    private let apiClient: APIClient
    private let options: CommunityComposeOptions
    private let onPosted: (CommunityPost) -> Void
    private let onFinished: (CommunityPostFlowResult) -> Void

    init(
        apiClient: APIClient,
        access: CommunityAccessViewModel,
        options: CommunityComposeOptions = CommunityComposeOptions(),
        onPosted: @escaping (CommunityPost) -> Void = { _ in },
        onFinished: @escaping (CommunityPostFlowResult) -> Void
    ) {
        _flow = StateObject(wrappedValue: CommunityPostFlowViewModel(access: access, apiClient: apiClient))
        self.apiClient = apiClient
        self.options = options
        self.onPosted = onPosted
        self.onFinished = onFinished
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsCardStyle.cardFill.ignoresSafeArea())
        .task { await flow.startIfNeeded() }
        .onChange(of: flow.step) { _, newStep in
            if newStep == .declined {
                onFinished(.declined)
            }
        }
        .accessibilityIdentifier("community.postFlow")
    }

    private var header: some View {
        HStack {
            Button(CommunityFeedText.cancel.text) {
                onFinished(.cancelled)
            }
            .foregroundStyle(V5P.cyan)
            .disabled(flow.isWorking)
            .accessibilityIdentifier("community.postFlow.cancel")
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var stepContent: some View {
        switch flow.step {
        case .checking, .declined:
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                CommunityFlowCaption(text: CommunityPostFlowText.checkingCaption.text)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .accessibilityIdentifier("community.postFlow.checking")
        case .checkFailed(let failure):
            statusPanel(
                message: CommunityPostFlowText.message(for: failure).text,
                retry: { Task { await flow.start() } },
                id: "community.postFlow.checkFailed"
            )
        case .blocked(let guidance):
            blockedPanel(guidance)
        case .consent:
            CommunityConsentView(flow: flow)
        case .displayName:
            CommunityDisplayNameStepView(flow: flow)
        case .compose:
            CommunityComposeView(
                apiClient: apiClient,
                options: options,
                onPosted: onPosted,
                onClose: onFinished,
                onTermsRequired: { Task { await flow.start() } }
            )
        }
    }

    @ViewBuilder private func blockedPanel(_ guidance: CommunityAccessGuidance) -> some View {
        let message = CommunityAccessText.message(for: guidance).text
        if case .loadFailed = guidance {
            statusPanel(message: message, retry: { Task { await flow.start() } }, id: "community.postFlow.blocked")
        } else {
            statusPanel(message: message, retry: nil, id: "community.postFlow.blocked")
        }
    }

    private func statusPanel(message: String, retry: (() -> Void)?, id: String) -> some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.body)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                CommunityFlowPrimaryButton(title: CommunityPostFlowText.retry.text, accessibilityId: "\(id).retry", action: retry)
            }
            CommunityFlowSecondaryButton(title: CommunityPostFlowText.close.text, accessibilityId: "\(id).close") {
                onFinished(.cancelled)
            }
        }
        .padding(24)
        .accessibilityIdentifier(id)
    }
}
