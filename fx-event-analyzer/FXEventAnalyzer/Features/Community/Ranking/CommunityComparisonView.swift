import SwiftUI

/// アプリの分析との比較(投稿の見通し vs アプリの分析)。予想つきの投稿の詳細から開く。
/// 「アプリの分析」はルールベース(同じ指標の過去の発表後の値動きを数えたもの)で、AI ではない。売買の推奨はしない。
/// 価格データの準備ができるまで、アプリの分析は「準備中」と出す(偽の方向は出さない)。
struct CommunityComparisonView: View {
    @StateObject private var viewModel: CommunityComparisonViewModel
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, postId: String) {
        _viewModel = StateObject(wrappedValue: CommunityComparisonViewModel(
            service: CommunityRankingService(apiClient: apiClient),
            postId: postId
        ))
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityRankingText.comparisonTitle.text, back: true, onBack: { dismiss() })
            content
                .frame(width: V5P.W, height: V5P.H - 54, alignment: .top)
                .position(x: V5P.W / 2, y: 54 + (V5P.H - 54) / 2)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await viewModel.load() }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            LoadingView(caption: CommunityModerationText.loading.text)
                .accessibilityIdentifier("community.comparison.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.comparison.error")
        case .loaded(let comparison):
            loaded(comparison)
        }
    }

    @ViewBuilder private func loaded(_ comparison: CommunityComparison) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 6) {
                if comparison.status == "NO_USER_OUTLOOK" {
                    CommunityRankingStatusCard(
                        systemImage: "arrow.left.arrow.right",
                        title: CommunityRankingText.comparisonTitle.text,
                        message: comparison.message ?? CommunityRankingText.compareNoOutlook.text,
                        accessibilityId: "community.comparison.noOutlook"
                    )
                    .padding(.top, 6)
                } else if comparison.user == nil {
                    CommunityRankingStatusCard(
                        systemImage: "hourglass",
                        title: CommunityRankingText.preparingTitle.text,
                        message: CommunityRankingText.preparingMessage(reason: comparison.reason).text,
                        accessibilityId: "community.comparison.preparing"
                    )
                    .padding(.top, 6)
                } else {
                    comparisonBody(comparison)
                }
                NotoText.text(CommunityRankingText.compareNotAI.text, size: 7)
                    .foregroundStyle(V5P.muted)
                    .frame(width: 214, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("community.comparison.note")
            }
            .padding(.bottom, 10)
            .frame(width: V5P.W)
        }
        .accessibilityIdentifier("community.comparison.content")
    }

    @ViewBuilder private func comparisonBody(_ comparison: CommunityComparison) -> some View {
        VStack(spacing: 6) {
            if let pair = comparison.fxPair, let event = comparison.event {
                NotoText.text(CommunityRankingDisplay.headline(pair: pair.symbol, event: event.name), size: 9)
                    .foregroundStyle(.white)
                    .frame(width: 214, alignment: .leading)
            }
            agreementBadge(comparison.agreement)
            if let user = comparison.user {
                CommunityRankingSection(title: CommunityRankingText.compareUserOther.text) {
                    NotoText.text("\(user.directionLabel)(\(user.windowMinutes)分後)", size: 9.5)
                        .foregroundStyle(.white)
                    groundsText(user.grounds)
                }
                .accessibilityIdentifier("community.comparison.user")
            }
            appSection(comparison)
            if let points = comparison.points, !points.isEmpty {
                CommunityRankingSection(title: CommunityRankingText.comparePoints.text) {
                    ForEach(points) { point in
                        pointRow(point)
                    }
                }
                .accessibilityIdentifier("community.comparison.points")
            }
            if let result = comparison.result {
                CommunityRankingSection(title: CommunityRankingText.compareResult.text) {
                    CommunityResultTag(result: result)
                }
                .accessibilityIdentifier("community.comparison.result")
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder private func appSection(_ comparison: CommunityComparison) -> some View {
        CommunityRankingSection(title: CommunityRankingText.compareApp.text) {
            if let app = comparison.app {
                NotoText.text(app.directionLabel.map { "\($0)(\(app.windowMinutes)分後)" } ?? CommunityRankingText.compareUnknown.text, size: 9.5)
                    .foregroundStyle(.white)
                NotoText.text(CommunityRankingText.sampleLine(app), size: 7.5)
                    .foregroundStyle(SettingsCardStyle.subtitleColor)
                    .fixedSize(horizontal: false, vertical: true)
                groundsText(app.grounds)
                if let note = CommunityRankingText.appStatusNote(app.status) {
                    NotoText.text(note, size: 7.5)
                        .foregroundStyle(V5P.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                NotoText.text(CommunityRankingText.preparingMessage(reason: comparison.reason).text, size: 8)
                    .foregroundStyle(V5P.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("community.comparison.app")
    }

    private func groundsText(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            NotoText.text(CommunityRankingText.compareGrounds.text, size: 7)
                .foregroundStyle(V5P.muted)
            NotoText.text(text, size: 8)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func agreementBadge(_ agreement: String?) -> some View {
        NotoText.text(CommunityRankingText.agreementTitle(agreement).text, size: 10)
            .foregroundStyle(agreementColor(agreement))
            .frame(width: 214, height: 22)
            .background(AccountCardBackground())
            .accessibilityIdentifier("community.comparison.agreement")
    }

    private func agreementColor(_ agreement: String?) -> Color {
        switch agreement {
        case "MATCH": return V5P.green
        case "DIFFER": return V5P.red
        default: return V5P.muted
        }
    }

    private func pointRow(_ point: CommunityComparisonPoint) -> some View {
        HStack(alignment: .top, spacing: 4) {
            NotoText.text(point.label, size: 8)
                .foregroundStyle(V5P.muted)
                .frame(width: 56, alignment: .leading)
            NotoText.text("\(point.user) / \(point.app ?? "-")", size: 8)
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 2)
            NotoText.text(CommunityRankingText.agreementTitle(point.result).text, size: 7.5)
                .foregroundStyle(agreementColor(point.result))
        }
    }
}
