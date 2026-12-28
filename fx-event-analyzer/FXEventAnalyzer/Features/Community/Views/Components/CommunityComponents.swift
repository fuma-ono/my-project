import SwiftUI
import UIKit

// 『みんなの分析』View 共通の小さな部品(stages_v7 s1_01・s1_03・s1_05・s1_36 の見た目)。
// 寸法は見本の px を `CommunityMetrics.u(_:)` で V5 単位にして書く。

/// 投稿・コメント枠のカードの背景(角丸 24px・斜めのグラデーション・2px の枠)。
struct CommunityCardBackground: View {
    var border: Color = CommunityPalette.cardBorder
    var cornerRadius: CGFloat = CommunityMetrics.u(24)
    /// 枠の外側の光の広がり(見本の詳細のコメントカードは強めに光る)。
    var glow: CGFloat = 1.5

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(CommunityPalette.postCardGradient)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(border, lineWidth: CommunityMetrics.u(2))
            )
            // 見本の枠の外側のうっすらした光(約 1.5 の幅)。
            .shadow(color: border.opacity(glow > 1.5 ? 0.55 : 0.3), radius: glow)
    }
}

/// フィルタ行のピル(新着 / 通貨ペア別 / イベント別)。選択中は青いグラデーション。
struct CommunityFilterPill: View {
    let title: String
    let isSelected: Bool
    let accessibilityId: String
    /// true のとき、行の幅を等分して広がる(ハブ内の組み込み表示。3 個でも 4 個でも行いっぱいに並ぶ)。
    var fillsWidth: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CommunityFont.text(title, px: 24)
                .foregroundStyle(isSelected ? Color.white : CommunityPalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(fillsWidth ? 0.8 : 1)
                .padding(.horizontal, CommunityMetrics.u(fillsWidth ? 8 : 24))
                .frame(minWidth: CommunityMetrics.u(118), maxWidth: fillsWidth ? .infinity : nil, minHeight: CommunityMetrics.u(66))
                .background(background)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(accessibilityId)
    }

    @ViewBuilder private var background: some View {
        if isSelected {
            Capsule()
                .fill(LinearGradient(
                    colors: [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .shadow(color: Color(red: 0, green: 150 / 255, blue: 1).opacity(0.75), radius: 2.5)
        } else {
            Capsule()
                .fill(CommunityPalette.pillFill)
                .overlay(Capsule().stroke(CommunityPalette.pillBorder, lineWidth: CommunityMetrics.u(2)))
        }
    }
}

/// 条件チップ(「USD/JPY ×」。s1_03)。押すとその条件だけ外す。
struct CommunityConditionChip: View {
    let title: String
    let accessibilityId: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: CommunityMetrics.u(10)) {
                CommunityFont.text(title, px: 22)
                    .foregroundStyle(CommunityPalette.linkLight)
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: CommunityMetrics.u(18), weight: .bold))
                    .foregroundStyle(CommunityPalette.linkLight)
            }
            .padding(.horizontal, CommunityMetrics.u(20))
            .frame(height: CommunityMetrics.u(46))
            .background(
                Capsule()
                    .fill(CommunityPalette.chipFill)
                    .overlay(Capsule().stroke(CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2)))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CommunityViewText.a11yClearChip(title))
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 通貨ペア・イベントのタグ(カードの 2 段目)。
struct CommunityTagChip: View {
    enum Kind {
        case pair
        case event
        /// 予想のタグ(機能フラグ ON のときだけ使う。色は【仮】)。
        case prediction
    }

    let text: String
    let kind: Kind

    private var textColor: Color {
        switch kind {
        case .pair: return CommunityPalette.pairText
        case .event: return CommunityPalette.eventText
        case .prediction: return CommunityPalette.linkLight
        }
    }

    private var fillColor: Color {
        switch kind {
        case .pair: return CommunityPalette.pairFill
        case .event: return CommunityPalette.eventFill
        case .prediction: return CommunityPalette.hex(0x0A2A5C)
        }
    }

    var body: some View {
        CommunityFont.text(text, px: 22)
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, CommunityMetrics.u(20))
            .frame(height: CommunityMetrics.u(41))
            .background(Capsule().fill(fillColor))
    }
}

/// 予想のタグ(見本 s1_01: 緑の「↗ 上昇予想」/ 赤ピンクの「↘ 下落予想」)。
struct CommunityPredictionChipView: View {
    let chip: CommunityPredictionChip

    private var color: Color {
        chip.direction == .up ? CommunityPalette.hex(0x2CE0A4) : CommunityPalette.hex(0xFF4F7E)
    }

    private var fill: Color {
        chip.direction == .up ? CommunityPalette.hex(0x0C4552) : CommunityPalette.hex(0x2B1D45)
    }

    var body: some View {
        HStack(spacing: CommunityMetrics.u(8)) {
            Image(systemName: chip.direction == .up ? "arrow.up.right" : "arrow.down.right")
                .font(.system(size: CommunityMetrics.u(22), weight: .heavy))
            CommunityFont.text(chip.label, px: 22)
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, CommunityMetrics.u(20))
        .frame(height: CommunityMetrics.u(41))
        .background(Capsule().fill(fill))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chip.label)
    }
}

/// 頭文字の丸のアバター(API にアバター画像の項目が無いため。色は名前から決まる)。
struct CommunityAvatar: View {
    let initial: String
    let name: String
    /// 見本の丸の直径(投稿 88px・コメント 56px)。
    var diameterPx: CGFloat = 88
    /// true のとき丸みのある四角(詳細のデザイン画像の写真風アバター)。既定は丸。
    var rounded = false

    var body: some View {
        let side = CommunityMetrics.u(diameterPx)
        AvatarShape(rounded: rounded)
            .fill(Self.color(for: name))
            .frame(width: side, height: side)
            .overlay(
                CommunityFont.text(initial, px: diameterPx * 0.42)
                    .foregroundStyle(Color.white)
            )
            .accessibilityHidden(true)
    }

    private struct AvatarShape: Shape {
        let rounded: Bool
        func path(in rect: CGRect) -> Path {
            if rounded {
                return RoundedRectangle(cornerRadius: rect.width * 0.3, style: .continuous).path(in: rect)
            }
            return Circle().path(in: rect)
        }
    }

    /// 名前の文字から決める(プロセスをまたいで同じ色。`hashValue` は起動ごとに変わるため使わない)。
    static func color(for name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return CommunityPalette.avatarColors[sum % CommunityPalette.avatarColors.count]
    }
}

/// 「・・・」(メニューの入口の見た目)。
struct CommunityDotsLabel: View {
    var body: some View {
        HStack(spacing: CommunityMetrics.u(6)) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(CommunityPalette.textCount)
                    .frame(width: CommunityMetrics.u(8), height: CommunityMetrics.u(8))
            }
        }
        .frame(width: CommunityMetrics.u(60), height: CommunityMetrics.u(50))
        .offset(x: 3.8)
        .contentShape(Rectangle())
    }
}

/// 枠線つきの小さなボタン(「詳しく見る」「条件をクリア」「再試行」など)。
struct CommunityOutlineButton: View {
    let title: String
    var px: CGFloat = 21
    var textColor: Color = CommunityPalette.linkLight
    var minWidth: CGFloat = 165
    var height: CGFloat = 50
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().tint(.white).scaleEffect(0.5)
                } else {
                    CommunityFont.text(title, px: px)
                        .foregroundStyle(textColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, CommunityMetrics.u(24))
            .frame(minWidth: CommunityMetrics.u(minWidth), minHeight: CommunityMetrics.u(height))
            .background(
                Capsule()
                    .fill(CommunityPalette.outlineFill)
                    .overlay(Capsule().stroke(CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2)))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(title)
    }
}

/// 失敗・結果の一言(カードの下に出す細い帯。s1_36 の「いいねできませんでした…」)。
struct CommunityInlineNotice: View {
    let text: String
    var accessibilityId: String = "community.notice"

    var body: some View {
        CommunityFont.text(text, px: 22)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, CommunityMetrics.u(20))
            .padding(.horizontal, CommunityMetrics.u(20))
            .background(
                RoundedRectangle(cornerRadius: CommunityMetrics.u(26), style: .continuous)
                    .fill(CommunityPalette.toastFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: CommunityMetrics.u(26), style: .continuous)
                            .stroke(CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2))
                    )
            )
            .accessibilityIdentifier(accessibilityId)
    }
}

// MARK: - トースト(s1_12 の通報完了・s1_38 の「コメントを削除しました」)

private struct CommunityToastModifier: ViewModifier {
    @Binding var message: String?
    let bottomInset: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    CommunityInlineNotice(text: message, accessibilityId: "community.toast")
                        .padding(.horizontal, CommunityMetrics.u(60))
                        .padding(.bottom, bottomInset)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: message)
            .task(id: message) {
                guard let current = message else { return }
                UIAccessibility.post(notification: .announcement, argument: current)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if !Task.isCancelled {
                    message = nil
                }
            }
    }
}

extension View {
    /// 画面の下に一言のトーストを出す(2.5 秒で消える。出るときに VoiceOver へ読み上げる)。
    func communityToast(_ message: Binding<String?>, bottomInset: CGFloat = CommunityMetrics.u(120)) -> some View {
        modifier(CommunityToastModifier(message: message, bottomInset: bottomInset))
    }
}
