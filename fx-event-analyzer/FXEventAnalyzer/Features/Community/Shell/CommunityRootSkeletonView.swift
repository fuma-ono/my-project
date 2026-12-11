import SwiftUI

/// 【骨組み・最終レイアウトは UI の最終仕様の確定待ち】『みんなの分析』の入れ物。
/// I4 の画面(保存一覧・ブロック一覧・通報シート・ブロック確認)を、既存のアプリの枠(V5 のヘッダー・下部タブ)の中の
/// ナビゲーションで開き、スクリーンショットで構造を確認するためだけの最小の置き場。
/// - フィード(I1〜I3)は未承認のため作らない。上の 4 つの区分(新着 / 通貨ペア別 / イベント別 / 予想・投票。stages_v7 の
///   タブ名)は、枠の見た目を示すだけの静的なラベル(押せない・中身なし)。
/// - 4 区分の画面(StrategyAnalysisHubView / StrategyAnalysisView)の「みんなの分析」区分からは、`embedded: true`
///   (ヘッダー・下部タブ・NavigationStack を持たない、中身だけ)で開かれる。CommunityFeedRootView が出来たら、
///   StrategyAnalysisSectionBuilders.standard の 1 か所で置き換える。
/// - 通報シート・ブロック確認の入口は見本の対象(実在しない ID)を使うため DEBUG ビルドだけ。
struct CommunityRootSkeletonView: View {
    @Binding var tabSelection: Int
    @State private var showsReportSheet = false
    @State private var showsBlockSheet = false
    private let apiClient: APIClient
    /// true のとき、外側の画面(4 区分のコンテナ)が枠・ヘッダー・下部タブ・ナビゲーションを持つため、中身(メニュー)だけを出す。
    private let embedded: Bool

    init(apiClient: APIClient, tabSelection: Binding<Int>, embedded: Bool = false) {
        self.apiClient = apiClient
        self.embedded = embedded
        _tabSelection = tabSelection
    }

    private static let title = CommunityDraftText(text: "みんなの分析", gate: .ungated)
    private static let segments: [CommunityDraftText] = [
        CommunityDraftText(text: "新着", gate: .ungated),
        CommunityDraftText(text: "通貨ペア別", gate: .ungated),
        CommunityDraftText(text: "イベント別", gate: .ungated),
        CommunityDraftText(text: "予想・投票", gate: .ungated)
    ]
    private static let menuTitle = CommunityDraftText(text: "メニュー", gate: .ungated)
    private static let sampleReportEntry = CommunityDraftText(text: "通報シートを開く(見本)", gate: .ungated)
    private static let sampleBlockEntry = CommunityDraftText(text: "ブロック確認を開く(見本)", gate: .ungated)

    var body: some View {
        Group {
            if embedded { embeddedBody } else { standaloneBody }
        }
        .sheet(isPresented: $showsReportSheet) {
            CommunityReportSheetView(apiClient: apiClient, targetType: .post, targetId: "sample-post-id")
        }
        .sheet(isPresented: $showsBlockSheet) {
            CommunityBlockConfirmView(apiClient: apiClient, userId: "sample-user-id", displayName: "FXトレーダーK(サンプル)")
        }
    }

    private var embeddedBody: some View {
        VStack(alignment: .leading, spacing: 7) {
            menuSection
        }
        .frame(width: 214)
    }

    private var standaloneBody: some View {
        NavigationStack {
            V5Viewport {
                V5Header(title: Self.title.text, back: false)
                VStack(alignment: .leading, spacing: 7) {
                    segmentBar
                    menuSection
                }
                .frame(width: 214)
                .padding(.top, 6)
                .frame(width: V5P.W, height: 398, alignment: .top)
                .position(x: V5P.W / 2, y: 54 + 398 / 2)
                V5BottomBar(selected: $tabSelection)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var menuSection: some View {
        SettingsListSection(title: Self.menuTitle.text) {
            NavigationLink {
                CommunitySavedListView(apiClient: apiClient, tabSelection: $tabSelection)
            } label: {
                entryRow(CommunitySavedText.title.text)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.root.saves")
            SettingsListSeparator()
            NavigationLink {
                CommunityBlockedListView(apiClient: apiClient, tabSelection: $tabSelection)
            } label: {
                entryRow(CommunityModerationText.blockedListTitle.text)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.root.blocks")
            #if DEBUG
            SettingsListSeparator()
            Button { showsReportSheet = true } label: {
                entryRow(Self.sampleReportEntry.text)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.root.sampleReport")
            SettingsListSeparator()
            Button { showsBlockSheet = true } label: {
                entryRow(Self.sampleBlockEntry.text)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.root.sampleBlock")
            #endif
        }
    }

    private var segmentBar: some View {
        HStack(spacing: 0) {
            ForEach(Self.segments.indices, id: \.self) { index in
                NotoText.text(Self.segments[index].text, size: 8.5)
                    .foregroundStyle(index == 0 ? V5P.cyan : V5P.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: 214, height: 24)
        .accessibilityIdentifier("community.root.segments")
    }

    private func entryRow(_ title: String) -> some View {
        HStack(spacing: 6) {
            NotoText.text(title, size: SettingsListLayout.rowTitleSize)
                .foregroundStyle(.white)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(V5P.muted)
        }
        .padding(.horizontal, 10)
        .frame(height: SettingsListLayout.rowHeight)
        .contentShape(Rectangle())
    }
}
