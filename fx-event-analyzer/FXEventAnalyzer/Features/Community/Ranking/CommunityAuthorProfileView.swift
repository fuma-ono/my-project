import SwiftUI

/// 作者の分析(得意な通貨ペア・得意なイベント・継続投稿・分析精度)。ランキングの行から開く。
/// フォロワー数はフォロー機能の準備ができるまで null(表示しない)。分析精度は答え合わせが OFF の間は「準備中」。
struct CommunityAuthorProfileView: View {
    @StateObject private var viewModel: CommunityAuthorProfileViewModel
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss

    init(apiClient: APIClient, authorId: String, tabSelection: Binding<Int>) {
        _viewModel = StateObject(wrappedValue: CommunityAuthorProfileViewModel(
            service: CommunityRankingService(apiClient: apiClient),
            authorId: authorId
        ))
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityRankingText.profileTitle.text, back: true, onBack: { dismiss() })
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
                .accessibilityIdentifier("community.profile.loading")
        case .error(let failure):
            ErrorView(
                title: CommunityModerationText.errorTitle.text,
                message: CommunityModerationText.message(for: failure).text,
                retryTitle: CommunityModerationText.retry.text,
                onRetry: { Task { await viewModel.load() } }
            )
            .accessibilityIdentifier("community.profile.error")
        case .loaded(let profile):
            loaded(profile)
        }
    }

    @ViewBuilder private func loaded(_ profile: CommunityAuthorProfile) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 6) {
                NotoText.text(profile.author.displayName, size: 11)
                    .foregroundStyle(.white)
                    .frame(width: 214, alignment: .leading)
                    .padding(.top, 6)
                if profile.status == .preparing {
                    CommunityRankingStatusCard(
                        systemImage: "hourglass",
                        title: CommunityRankingText.preparingTitle.text,
                        message: CommunityRankingText.preparingMessage(reason: profile.reason).text,
                        accessibilityId: "community.profile.preparing"
                    )
                } else {
                    if let stats = profile.stats {
                        statsSection(stats)
                    }
                    if let strengths = profile.strengths {
                        strengthSection(title: CommunityRankingText.strengthPairs.text, items: strengths.pairs, id: "pairs")
                        strengthSection(title: CommunityRankingText.strengthEvents.text, items: strengths.events, id: "events")
                    }
                    if let accuracy = profile.accuracy {
                        accuracySection(accuracy)
                    }
                }
            }
            .padding(.bottom, 6)
            .frame(width: V5P.W)
        }
        .accessibilityIdentifier("community.profile.content")
    }

    private func statsSection(_ stats: CommunityAuthorStats) -> some View {
        CommunityRankingSection(title: CommunityRankingText.statsTitle.text) {
            NotoText.text(CommunityRankingText.postCountLine(stats), size: 8.5)
                .foregroundStyle(.white)
            NotoText.text(
                "\(stats.streak.currentStreak)週連続(最長 \(stats.streak.longestStreak)週・投稿した週 \(stats.streak.activeWeeks))",
                size: 8
            )
            .foregroundStyle(SettingsCardStyle.subtitleColor)
        }
        .accessibilityIdentifier("community.profile.stats")
    }

    private func strengthSection(title: String, items: [CommunityStrengthItem], id: String) -> some View {
        CommunityRankingSection(title: title) {
            if items.isEmpty {
                NotoText.text(CommunityRankingText.strengthNone.text, size: 8)
                    .foregroundStyle(V5P.muted)
            } else {
                ForEach(items) { item in
                    NotoText.text(CommunityRankingText.strengthLine(item), size: 8.5)
                        .foregroundStyle(.white)
                }
            }
        }
        .accessibilityIdentifier("community.profile.strength.\(id)")
    }

    private func accuracySection(_ accuracy: CommunityAccuracyBlock) -> some View {
        CommunityRankingSection(title: CommunityRankingText.accuracyTitle.text) {
            switch accuracy.status {
            case "PREPARING":
                NotoText.text(CommunityRankingText.preparingMessage(reason: accuracy.reason).text, size: 8)
                    .foregroundStyle(V5P.muted)
                    .fixedSize(horizontal: false, vertical: true)
            case "INSUFFICIENT":
                if let summary = accuracy.summary {
                    NotoText.text(CommunityRankingText.accuracySummaryLine(summary), size: 8.5)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NotoText.text(CommunityRankingText.accuracyInsufficient.text, size: 7.5)
                    .foregroundStyle(V5P.muted)
                    .fixedSize(horizontal: false, vertical: true)
            default:
                if let summary = accuracy.summary {
                    NotoText.text(CommunityRankingText.accuracySummaryLine(summary), size: 8.5)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("community.profile.accuracy")
    }
}
