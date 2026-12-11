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
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(V5P.blue, in: RoundedRectangle(cornerRadius: 12))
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
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(SettingsCardStyle.cardFill)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SettingsCardStyle.cardBorder, lineWidth: 1))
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
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(SettingsCardStyle.cardBorder, lineWidth: 1))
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
            .foregroundStyle(SettingsCardStyle.subtitleColor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
