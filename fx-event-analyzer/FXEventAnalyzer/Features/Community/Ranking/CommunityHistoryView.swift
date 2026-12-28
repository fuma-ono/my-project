import SwiftUI

/// 分析履歴・答え合わせ(自分の予想の一覧と、イベント後の結果・的中率)。マイメニューから開く。
/// 投稿時点の予想(方向・通貨ペア・イベント・時間枠)は書き換えられない。結果は発表後の値動きの記録から判定し、
/// 記録が無いときは「判定できません(価格データ準備中)」と出す(推測しない)。答え合わせが OFF の間は「準備中」。
struct CommunityHistoryView: View {
    @StateObject private var viewModel: CommunityHistoryViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, tabSelection: Binding<Int>) {
        _viewModel = StateObject(wrappedValue: CommunityHistoryViewModel(
            service: CommunityRankingService(apiClient: apiClient)
        ))
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityRankingText.historyTitle.text, back: true, onBack: { dismiss() })
            content
                .frame(width: V5P.W, height: 398, alignment: .top)
                .position(x: V5P.W / 2, y: 54 + 398 / 2)
            V5BottomBar(selected: $tabSelection)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await viewModel.load() }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            LoadingView(caption: CommunityModerationText.loading.text)
                .accessibilityIdentifier("community.history.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.history.error")
        case .loaded(let response):
            loaded(response)
        }
    }

    @ViewBuilder private func loaded(_ response: CommunityHistoryResponse) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 5) {
                if response.status == .preparing {
                    CommunityRankingStatusCard(
                        systemImage: "hourglass",
                        title: CommunityRankingText.preparingTitle.text,
                        message: CommunityRankingText.preparingMessage(reason: response.reason).text,
                        accessibilityId: "community.history.preparing"
                    )
                    .padding(.top, 6)
                } else if let summary = response.summary {
                    summaryCard(summary)
                        .padding(.top, 6)
                }
                if response.items.isEmpty && response.status != .preparing {
                    CommunityRankingStatusCard(
                        systemImage: "clock.arrow.circlepath",
                        title: CommunityRankingText.historyEmptyTitle.text,
                        message: CommunityRankingText.historyEmptyMessage.text,
                        accessibilityId: "community.history.empty"
                    )
                }
                ForEach(response.items) { item in
                    row(item)
                }
                if !response.items.isEmpty {
                    NotoText.text(CommunityRankingText.historyNote.text, size: 7)
                        .foregroundStyle(V5P.muted)
                        .frame(width: 214, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 6)
            .frame(width: V5P.W)
        }
        .accessibilityIdentifier("community.history.list")
    }

    private func summaryCard(_ summary: CommunityAccuracySummary) -> some View {
        CommunityRankingSection(title: CommunityRankingText.accuracyTitle.text) {
            NotoText.text(CommunityRankingText.accuracySummaryLine(summary), size: 8.5)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if summary.hitRate == nil {
                NotoText.text(CommunityRankingText.accuracyInsufficient.text, size: 7.5)
                    .foregroundStyle(V5P.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("community.history.summary")
    }

    private func row(_ item: CommunityHistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            NotoText.text(item.title, size: 9)
                .foregroundStyle(.white)
                .lineLimit(2)
            NotoText.text(CommunityRankingDisplay.headline(pair: item.fxPair, event: item.eventName), size: 7.5)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
                .lineLimit(1)
            HStack(alignment: .top, spacing: 4) {
                NotoText.text("予想: \(item.directionLabel)(\(item.windowMinutes)分後)", size: 8)
                    .foregroundStyle(V5P.cyan)
                Spacer(minLength: 4)
                CommunityResultTag(result: item.result)
            }
            if let release = item.releaseDatetime {
                NotoText.text("発表 \(CommunityRankingDisplay.dateTime(release))・予想 \(CommunityRankingDisplay.dateTime(item.predictedAt))", size: 7)
                    .foregroundStyle(V5P.muted)
            }
        }
        .padding(10)
        .frame(width: 214, alignment: .leading)
        .background(AccountCardBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.history.row.\(item.postId)")
    }
}
