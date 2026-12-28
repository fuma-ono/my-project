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

/// 1〜3 位のメダルの色(金・銀・銅)。
struct CommunityRankingMedal {
    let top: Color
    let bottom: Color
    let glow: Color

    static let gold = CommunityRankingMedal(
        top: CommunityPalette.hex(0xFFD86B), bottom: CommunityPalette.hex(0xC98F1E), glow: CommunityPalette.hex(0xFFC94D)
    )
    static let silver = CommunityRankingMedal(
        top: CommunityPalette.hex(0xE8F0FA), bottom: CommunityPalette.hex(0x8D9DB3), glow: CommunityPalette.hex(0xB8CCE6)
    )
    static let bronze = CommunityRankingMedal(
        top: CommunityPalette.hex(0xF0B27A), bottom: CommunityPalette.hex(0x9C5A2B), glow: CommunityPalette.hex(0xD98A4E)
    )

    /// 4 位以降は nil(数字だけ)。
    static func medal(for rank: Int) -> CommunityRankingMedal? {
        switch rank {
        case 1: return .gold
        case 2: return .silver
        case 3: return .bronze
        default: return nil
        }
    }
}

/// 順位の表示。1〜3 位は王冠つきの金・銀・銅のメダル、4 位以降は数字だけ。
struct CommunityRankBadge: View {
    let rank: Int

    var body: some View {
        Group {
            if let medal = CommunityRankingMedal.medal(for: rank) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [medal.top, medal.bottom], startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().stroke(Color.white.opacity(0.55), lineWidth: 0.5))
                        .shadow(color: medal.glow.opacity(0.7), radius: 2.5)
                        .frame(width: 15, height: 15)
                    NotoText.text("\(rank)", size: 8.5)
                        .foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.0))
                    Image(systemName: "crown.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(medal.top)
                        .offset(y: -10)
                }
                .frame(width: 20, height: 22)
            } else {
                NotoText.text("\(rank)", size: 10)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .frame(width: 20, height: 22)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank)位")
        .accessibilityIdentifier("community.ranking.rank.\(rank)")
    }
}

/// ランキングの行の背景(角丸・紺のグラデーション・青い枠と光。1〜3 位は枠と光がメダルの色)。
struct CommunityRankingCardBackground: View {
    let rank: Int

    var body: some View {
        let medal = CommunityRankingMedal.medal(for: rank)
        let border = medal?.glow ?? CommunityPalette.cardBorder
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(CommunityPalette.postCardGradient)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(border.opacity(medal == nil ? 1 : 0.85), lineWidth: 0.7)
            )
            .shadow(color: border.opacity(medal == nil ? 0.35 : 0.55), radius: 3)
    }
}

/// 人気・継続投稿・分析精度の切り替え(3 つ。選択中は青いグラデーションの光るカプセル)。
struct CommunityRankingTypePills: View {
    let selected: CommunityRankingType
    let onSelect: (CommunityRankingType) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CommunityRankingType.allCases, id: \.self) { type in
                let isSelected = type == selected
                Button {
                    onSelect(type)
                } label: {
                    NotoText.text(CommunityRankingText.typeTitle(type).text, size: 8.5)
                        .foregroundStyle(isSelected ? Color.white : CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 21)
                        .background(
                            Capsule().fill(
                                isSelected
                                    ? AnyShapeStyle(LinearGradient(
                                        colors: [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom],
                                        startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(CommunityPalette.pillFill)
                            )
                        )
                        .overlay(
                            Capsule().stroke(isSelected ? CommunityPalette.accent.opacity(0.8) : CommunityPalette.pillBorder, lineWidth: 0.7)
                        )
                        .shadow(color: isSelected ? CommunityPalette.pillSelectedBottom.opacity(0.6) : .clear, radius: 3)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
