import SwiftUI

/// 自分のアバターから開くマイメニュー(保存した投稿・ブロックしたユーザー・表示名の変更・退会の入口)。【仮】
/// 既存の I4 の画面と同じ枠(V5Viewport・V5Header・V5BottomBar)で、保存・ブロックの一覧は既存の画面へ push する。
/// 表示名の変更は既存のシート(`CommunityMeProfileSheetView`)を開く。退会は `flags.showsWithdrawalEntry` が ON のときだけ行を出し、
/// 押せない(DELETE /account はここでは配線しない)。
struct CommunityMyMenuView: View {
    @Binding var tabSelection: Int
    @Environment(\.dismiss) private var dismiss
    @State private var showsDisplayName = false

    private let apiClient: APIClient
    private let flags: CommunityFeatureFlags

    init(apiClient: APIClient, tabSelection: Binding<Int>, flags: CommunityFeatureFlags = .default) {
        self.apiClient = apiClient
        self.flags = flags
        _tabSelection = tabSelection
    }

    var body: some View {
        V5Viewport {
            V5Header(title: CommunityHeaderText.myMenuTitle.text, back: true, onBack: { dismiss() })
            ScrollView(showsIndicators: false) {
                SettingsListSection(title: CommunityHeaderText.myMenuTitle.text) {
                    ForEach(Array(CommunityMyMenuRow.rows(flags: flags).enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            SettingsListSeparator()
                        }
                        rowView(row)
                    }
                }
                .padding(.top, 6)
                .frame(width: V5P.W)
            }
            .frame(width: V5P.W, height: 398)
            .position(x: V5P.W / 2, y: 54 + 398 / 2)
            V5BottomBar(selected: $tabSelection)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsDisplayName) {
            CommunityMeProfileSheetView(apiClient: apiClient)
        }
    }

    @ViewBuilder
    private func rowView(_ row: CommunityMyMenuRow) -> some View {
        switch row {
        case .savedPosts:
            NavigationLink {
                CommunitySavedListView(apiClient: apiClient, tabSelection: $tabSelection)
            } label: {
                entryRow(CommunityHeaderText.savedPosts.text, showsChevron: true, isEnabled: true)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.myMenu.saves")
        case .ranking:
            NavigationLink {
                CommunityRankingView(apiClient: apiClient, tabSelection: $tabSelection, flags: flags)
            } label: {
                entryRow(CommunityHeaderText.ranking.text, showsChevron: true, isEnabled: true)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.myMenu.ranking")
        case .history:
            NavigationLink {
                CommunityHistoryView(apiClient: apiClient, tabSelection: $tabSelection)
            } label: {
                entryRow(CommunityHeaderText.history.text, showsChevron: true, isEnabled: true)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.myMenu.history")
        case .blockedUsers:
            NavigationLink {
                CommunityBlockedListView(apiClient: apiClient, tabSelection: $tabSelection)
            } label: {
                entryRow(CommunityHeaderText.blockedUsers.text, showsChevron: true, isEnabled: true)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.myMenu.blocks")
        case .displayName:
            Button { showsDisplayName = true } label: {
                entryRow(CommunityHeaderText.displayName.text, showsChevron: true, isEnabled: true)
            }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityIdentifier("community.myMenu.displayName")
        case .withdrawal:
            entryRow(
                CommunityHeaderText.withdrawal.text + "(" + CommunityHeaderText.withdrawalUnavailable.text + ")",
                showsChevron: false,
                isEnabled: false
            )
            .accessibilityIdentifier("community.myMenu.withdrawal")
        }
    }

    private func entryRow(_ title: String, showsChevron: Bool, isEnabled: Bool) -> some View {
        HStack(spacing: 6) {
            NotoText.text(title, size: SettingsListLayout.rowTitleSize)
                .foregroundStyle(isEnabled ? Color.white : V5P.muted)
            Spacer(minLength: 4)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(V5P.muted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: SettingsListLayout.rowHeight)
        .contentShape(Rectangle())
    }
}

/// 設定画面の「みんなの分析」行から開くマイメニューの入口。
/// 機能フラグ(退会の入口など)は、みんなの分析の画面と同じ `GET /community/me/access` の `features` から得る
/// (読み込み中・失敗は安全側)。`flags` を渡すとそれを使う(プレビュー・テスト用)。
struct CommunityMyMenuEntryView: View {
    @Binding var tabSelection: Int
    @StateObject private var access: CommunityAccessViewModel
    private let apiClient: APIClient
    private let flagsOverride: CommunityFeatureFlags?

    init(apiClient: APIClient, tabSelection: Binding<Int>, flags: CommunityFeatureFlags? = nil) {
        self.apiClient = apiClient
        self.flagsOverride = flags
        _tabSelection = tabSelection
        _access = StateObject(wrappedValue: CommunityAccessViewModel(
            service: CommunityAccessService(apiClient: apiClient)
        ))
    }

    var body: some View {
        CommunityMyMenuView(apiClient: apiClient, tabSelection: $tabSelection, flags: flagsOverride ?? access.featureFlags)
            .task { await access.load() }
    }
}
