import SwiftUI

// ランキング系の画面の共通部品。幅 214 の列・V5 の色・NotoText だけで組む(保存一覧と同じ骨組み)。

/// 準備中・該当なしなどの状態カード(アイコン + 題名 + 説明)。
struct CommunityRankingStatusCard: View {
    let systemImage: String
    let title: String
    let message: String
    let accessibilityId: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(V5P.cyan)
            NotoText.text(title, size: 9.5)
                .foregroundStyle(.white)
            NotoText.text(message, size: 8)
                .foregroundStyle(SettingsCardStyle.subtitleColor)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 214)
        .background(AccountCardBackground())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 人気・継続投稿・分析精度の切り替え(3 つのピル)。
struct CommunityRankingTypePills: View {
    let selected: CommunityRankingType
    let onSelect: (CommunityRankingType) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CommunityRankingType.allCases, id: \.self) { type in
                Button {
                    onSelect(type)
                } label: {
                    NotoText.text(CommunityRankingText.typeTitle(type).text, size: 8)
                        .foregroundStyle(type == selected ? Color.white : CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 18)
                        .background(
                            Capsule().fill(type == selected ? CommunityPalette.pillSelectedBottom : CommunityPalette.pillFill)
                        )
                        .overlay(
                            Capsule().stroke(type == selected ? Color.clear : CommunityPalette.pillBorder, lineWidth: 0.6)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(type == selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("community.ranking.type.\(type.rawValue)")
            }
        }
        .frame(width: 214)
    }
}

/// 結果(的中・外れ・変化なし・結果待ち・判定できません)の小さなタグ。
struct CommunityResultTag: View {
    let result: CommunityResultBlock

    var body: some View {
        NotoText.text(CommunityRankingDisplay.resultLabel(result), size: 7.5)
            .foregroundStyle(color)
            .lineLimit(2)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var color: Color {
        switch CommunityRankingDisplay.resultKind(result.status) {
        case .hit: return V5P.green
        case .miss: return V5P.red
        case .draw, .unavailable, .preparing, .unknown: return V5P.muted
        case .pending: return V5P.yellow
        }
    }
}

/// カードの中の小見出し + 本文の組(プロフィール・比較で共通)。
struct CommunityRankingSection<Content: View>: View {
    let title: String
    let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NotoText.text(title, size: 8.5)
                .foregroundStyle(V5P.cyan)
            content()
        }
        .padding(10)
        .frame(width: 214, alignment: .leading)
        .background(AccountCardBackground())
    }
}
