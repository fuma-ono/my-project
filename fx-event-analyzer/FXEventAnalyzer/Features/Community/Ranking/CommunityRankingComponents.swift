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
        top: CommunityPalette.hex(0xFFE27A), bottom: CommunityPalette.hex(0xE4A21A), glow: CommunityPalette.hex(0xFFC94D)
    )
    static let silver = CommunityRankingMedal(
        top: CommunityPalette.hex(0xEAF1FF), bottom: CommunityPalette.hex(0x9DB2D6), glow: CommunityPalette.hex(0xB8CCE6)
    )
    static let bronze = CommunityRankingMedal(
        top: CommunityPalette.hex(0xFFB584), bottom: CommunityPalette.hex(0xD8663A), glow: CommunityPalette.hex(0xD98A4E)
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

/// 月桂冠の枝 1 本(葉を弧に沿って並べる)。座標は 90x100(見本のピクセル)の枠。右の枝。左は左右反転して使う。
struct CommunityLaurelBranch: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 90
        let sy = rect.height / 100
        var path = Path()
        let center = CGPoint(x: 45, y: 60)
        let rx: CGFloat = 37
        let ry: CGFloat = 32.5
        let count = 8
        // 下(φ=168°)から上(φ=22°)へ。φ は真上から時計回りの角度。
        for index in 0..<count {
            let fraction = CGFloat(index) / CGFloat(count - 1)
            let phi = (168 - 146 * fraction) * .pi / 180
            let px = center.x + rx * sin(phi)
            let py = center.y - ry * cos(phi)
            // 進行方向(下から上へ)の接線。
            let tx = -rx * cos(phi)
            let ty = -ry * sin(phi)
            let tangent = atan2(ty, tx)
            let size = 12.5 - 1.5 * (1 - fraction)
            for side in [-1.0, 1.0] {
                let spread = CGFloat(side) * 0.62
                let angle = tangent + spread
                let nx = -sin(tangent) * CGFloat(side) * 3.5
                let ny = cos(tangent) * CGFloat(side) * 3.5
                let leafCenter = CGPoint(x: px + nx + cos(angle) * size * 0.45, y: py + ny + sin(angle) * size * 0.45)
                var leaf = Path(ellipseIn: CGRect(x: -size / 2, y: -size * 0.21, width: size, height: size * 0.42))
                leaf = leaf.applying(CGAffineTransform(rotationAngle: angle))
                leaf = leaf.applying(CGAffineTransform(translationX: leafCenter.x, y: leafCenter.y))
                path.addPath(leaf.applying(CGAffineTransform(scaleX: sx, y: sy)))
            }
        }
        return path
    }
}

/// 王冠(見本のとおり 3 つの山)。28x22 の枠。
struct CommunityCrownShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 0, y: h * 0.92))
        path.addLine(to: CGPoint(x: w * 0.04, y: h * 0.22))
        path.addLine(to: CGPoint(x: w * 0.28, y: h * 0.52))
        path.addLine(to: CGPoint(x: w * 0.5, y: 0))
        path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.52))
        path.addLine(to: CGPoint(x: w * 0.96, y: h * 0.22))
        path.addLine(to: CGPoint(x: w, y: h * 0.92))
        path.closeSubpath()
        path.addRoundedRect(in: CGRect(x: 0, y: h * 0.84, width: w, height: h * 0.16), cornerSize: CGSize(width: 1, height: 1))
        return path
    }
}

/// 順位の表示。1〜3 位は王冠つきの月桂冠メダル(自前で描画)、4 位以降は白い大きな数字だけ。
/// 見本(852px 幅)の寸法: メダルは幅 90・高さ 98(王冠の上端〜月桂冠の下端)、数字の中心は枠の上から 53。
struct CommunityRankBadge: View {
    let rank: Int

    var body: some View {
        let u = CommunityMetrics.u
        Group {
            if let medal = CommunityRankingMedal.medal(for: rank) {
                let gradient = LinearGradient(colors: [medal.top, medal.bottom], startPoint: .top, endPoint: .bottom)
                ZStack(alignment: .topLeading) {
                    CommunityLaurelBranch()
                        .fill(gradient)
                        .frame(width: u(90), height: u(100))
                    CommunityLaurelBranch()
                        .fill(gradient)
                        .frame(width: u(90), height: u(100))
                        .scaleEffect(x: -1, y: 1)
                    CommunityCrownShape()
                        .fill(gradient)
                        .frame(width: u(28), height: u(22))
                        .offset(x: u(31), y: 0)
                    NotoText.text("\(rank)", size: u(58))
                        .foregroundStyle(gradient)
                        .frame(width: u(90), height: u(60))
                        .offset(y: u(23))
                }
                .shadow(color: medal.glow.opacity(0.35), radius: 1)
                .frame(width: u(90), height: u(100), alignment: .topLeading)
            } else {
                NotoText.text("\(rank)", size: u(54))
                    .foregroundStyle(Color.white)
                    .frame(width: u(90), height: u(60))
                    .offset(y: u(23))
                    .frame(width: u(90), height: u(100), alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank)位")
        .accessibilityIdentifier("community.ranking.rank.\(rank)")
    }
}

/// ランキングの行の背景。見本の計測値: 角丸 30、枠 1.7(1〜3 位は明るい青、4 位以降は少し暗い)、
/// 内側は上 (1,42,95) から下 (1,29,68) の紺、枠の内側に幅 15 ほどの青い光、外側に弱い青い光。
struct CommunityRankingCardBackground: View {
    let rank: Int

    var body: some View {
        let u = CommunityMetrics.u
        let radius = u(30)
        let top = rank <= 3
        let border = top ? CommunityPalette.hex(0x0A94F5) : CommunityPalette.hex(0x0A6CC4)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(LinearGradient(
                colors: [CommunityPalette.hex(0x012A5F), CommunityPalette.hex(0x011D44)],
                startPoint: .top, endPoint: .bottom))
            .overlay(
                shape
                    .stroke(border.opacity(top ? 0.85 : 0.6), lineWidth: u(22))
                    .blur(radius: u(8))
                    .clipShape(shape)
            )
            .overlay(shape.stroke(border, lineWidth: u(1.8)))
            .shadow(color: CommunityPalette.hex(0x0A7FE8).opacity(top ? 0.5 : 0.28), radius: u(14))
    }
}

/// 人気・継続投稿・分析精度の切り替え。見本の計測値(852px 幅): 左端 35、幅 255 / 242 / 255、間隔 16 / 15、高さ 71、文字 28.5。
struct CommunityRankingTypePills: View {
    let selected: CommunityRankingType
    let onSelect: (CommunityRankingType) -> Void

    private func width(_ type: CommunityRankingType) -> CGFloat {
        CommunityMetrics.u(type == .streak ? 242 : 255)
    }

    var body: some View {
        let u = CommunityMetrics.u
        HStack(spacing: u(15.5)) {
            ForEach(CommunityRankingType.allCases, id: \.self) { type in
                let isSelected = type == selected
                Button {
                    onSelect(type)
                } label: {
                    NotoText.text(CommunityRankingText.typeTitle(type).text, size: u(28.5))
                        .foregroundStyle(isSelected ? Color.white : CommunityPalette.hex(0xC7DBF5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: width(type), height: u(71))
                        .background(
                            Capsule().fill(
                                isSelected
                                    ? AnyShapeStyle(LinearGradient(
                                        colors: [CommunityPalette.hex(0x0CA6FC), CommunityPalette.hex(0x098FFE)],
                                        startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(CommunityPalette.hex(0x012A5F, opacity: 0.8))
                            )
                        )
                        .overlay(
                            Capsule().stroke(
                                isSelected ? CommunityPalette.hex(0x16D0FE) : CommunityPalette.hex(0x0A5CB4),
                                lineWidth: u(2))
                        )
                        .shadow(color: isSelected ? CommunityPalette.hex(0x0AA0FF).opacity(0.9) : .clear, radius: u(12))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("community.ranking.type.\(type.rawValue)")
            }
        }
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
