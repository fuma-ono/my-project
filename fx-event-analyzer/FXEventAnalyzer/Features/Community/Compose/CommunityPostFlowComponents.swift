import SwiftUI

/// 投稿の流れの画面(同意・表示名・作成・編集)が共有する小さな部品。【仮】見た目は既存の設定系・V5 の色(紺・青・シアン)だけで組む。
/// 最終のデザインが来たら、このファイルと各画面の見た目だけを差し替える(状態・文言は ViewModel と Text 表にある)。

/// 主ボタン(青)。通信中はスピナー。
struct CommunityFlowPrimaryButton: View {
    let title: String
    var isLoading = false
    var isEnabled = true
    var accessibilityId = "community.flow.primary"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.white)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                Capsule()
                    .fill(CommunityPalette.primaryGradient)
                    .overlay(Capsule().stroke(CommunityPalette.primaryBorder, lineWidth: 1.2))
            )
            .opacity(isEnabled || isLoading ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 副ボタン(枠線)。
struct CommunityFlowSecondaryButton: View {
    let title: String
    var isEnabled = true
    var accessibilityId = "community.flow.secondary"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(
                    Capsule()
                        .fill(CommunityPalette.outlineFill)
                        .overlay(Capsule().stroke(CommunityPalette.outlineBorder, lineWidth: 1.2))
                )
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 入力欄の見た目(角丸・紺の塗り・枠)。
struct CommunityFlowFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.white)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(CommunityPalette.optionFill)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(CommunityPalette.outlineBorder, lineWidth: 1))
            )
    }
}

extension View {
    func communityFlowField() -> some View {
        modifier(CommunityFlowFieldStyle())
    }
}

/// エラー・注意の一文(赤)。
struct CommunityFlowErrorText: View {
    let text: String
    var accessibilityId = "community.flow.error"

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(V5P.red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(accessibilityId)
    }
}

/// 補足の一文(淡い青)。
struct CommunityFlowCaption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CommunityPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 投稿の流れの画面の枠(見本 s1_07・s1_20・s1_27 と同じ背景・見出し)。V5 の光の背景に、
/// 左に水色の「‹ 戻る」、中央に題名を置く。戻るは流れの取り消し(キャンセル)と同じ。
struct CommunityFlowChrome<Content: View>: View {
    let title: String
    var isBackEnabled = true
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                NotoText.text(title, size: 20)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .center)
                HStack {
                    Button(action: onBack) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold))
                            NotoText.text("戻る", size: 17)
                        }
                        .foregroundStyle(V5P.cyan)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isBackEnabled)
                    .accessibilityIdentifier("community.postFlow.cancel")
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            ZStack {
                DesignTokens.Colors.backgroundPrimary
                V5GlowBackground()
            }
            .ignoresSafeArea()
        )
    }
}
