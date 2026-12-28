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

/// 順位の表示。1〜3 位は王冠つきの月桂冠の金・銀・銅メダル、4 位以降は白い数字だけ。
struct CommunityRankBadge: View {
    let rank: Int

    var body: some View {
        Group {
            if let medal = CommunityRankingMedal.medal(for: rank) {
                let gradient = LinearGradient(colors: [medal.top, medal.bottom], startPoint: .top, endPoint: .bottom)
                ZStack {
                    HStack(spacing: CommunityMetrics.u(14)) {
                        Image(systemName: "laurel.leading").resizable().scaledToFit()
                        Image(systemName: "laurel.trailing").resizable().scaledToFit()
                    }
                    .foregroundStyle(gradient)
                    .frame(width: CommunityMetrics.u(120), height: CommunityMetrics.u(84))
                    .offset(y: CommunityMetrics.u(8))
                    NotoText.text("\(rank)", size: CommunityMetrics.u(58))
                        .foregroundStyle(gradient)
                        .offset(y: CommunityMetrics.u(6))
                    Image(systemName: "crown.fill")
                        .font(.system(size: CommunityMetrics.u(26)))
                        .foregroundStyle(gradient)
                        .offset(y: CommunityMetrics.u(-40))
                }
                .shadow(color: medal.glow.opacity(0.55), radius: 2.5)
                .frame(width: CommunityMetrics.u(110), height: CommunityMetrics.u(110))
            } else {
                NotoText.text("\(rank)", size: CommunityMetrics.u(52))
                    .foregroundStyle(Color.white)
                    .frame(width: CommunityMetrics.u(110), height: CommunityMetrics.u(110))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank)位")
        .accessibilityIdentifier("community.ranking.rank.\(rank)")
    }
}

/// ランキングの行の背景(角丸・紺のグラデーション・水色の枠と光。1〜3 位は光が強い)。
struct CommunityRankingCardBackground: View {
    let rank: Int

    var body: some View {
        let top = rank <= 3
        let glow = CommunityPalette.accent
        RoundedRectangle(cornerRadius: CommunityMetrics.u(34), style: .continuous)
            .fill(CommunityPalette.postCardGradient)
            .overlay(
                RoundedRectangle(cornerRadius: CommunityMetrics.u(34), style: .continuous)
                    .stroke(glow.opacity(top ? (rank == 1 ? 0.95 : 0.75) : 0.5), lineWidth: top ? 1 : 0.8)
            )
            .shadow(color: glow.opacity(top ? (rank == 1 ? 0.6 : 0.4) : 0.22), radius: top ? 5 : 3)
    }
}

/// 人気・継続投稿・分析精度の切り替え(3 つ。選択中は水色〜青の光るカプセル、他は枠だけ)。
struct CommunityRankingTypePills: View {
    let selected: CommunityRankingType
    let onSelect: (CommunityRankingType) -> Void

    var body: some View {
        HStack(spacing: CommunityMetrics.u(16)) {
            ForEach(CommunityRankingType.allCases, id: \.self) { type in
                let isSelected = type == selected
                Button {
                    onSelect(type)
                } label: {
                    NotoText.text(CommunityRankingText.typeTitle(type).text, size: CommunityMetrics.u(32))
                        .foregroundStyle(isSelected ? Color.white : CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: CommunityMetrics.u(70))
                        .background(
                            Capsule().fill(
                                isSelected
                                    ? AnyShapeStyle(LinearGradient(
                                        colors: [CommunityPalette.accent.opacity(0.9), CommunityPalette.pillSelectedBottom],
                                        startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(CommunityPalette.pillFill)
                            )
                        )
                        .overlay(
                            Capsule().stroke(isSelected ? CommunityPalette.accent : CommunityPalette.outlineBorder, lineWidth: 0.8)
                        )
                        .shadow(color: isSelected ? CommunityPalette.accent.opacity(0.7) : .clear, radius: 4)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("community.ranking.type.\(type.rawValue)")
            }
        }
        .frame(width: CommunityMetrics.u(782))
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
