import SwiftUI

/// ヘッダー右側の操作(ベル + 自分のアバター)。ベルには未読の点。見た目は【仮】(V5 の色だけを使う)。
struct CommunityHeaderActions: View {
    let unreadCount: Int
    let onBell: () -> Void
    let onAvatar: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBell) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(V5P.cyan)
                        .frame(width: 20, height: 20)
                    if CommunityHeaderDisplay.showsUnreadDot(unreadCount: unreadCount) {
                        Circle()
                            .fill(V5P.red)
                            .frame(width: 5, height: 5)
                            .accessibilityIdentifier("community.header.unreadDot")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(CommunityHeaderDisplay.bellAccessibilityLabel(unreadCount: unreadCount))
            .accessibilityIdentifier("community.header.bell")
            Button(action: onAvatar) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(V5P.cyan)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(CommunityHeaderText.avatarLabel.text)
            .accessibilityIdentifier("community.header.avatar")
        }
    }
}
