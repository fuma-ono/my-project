import SwiftUI

// 『みんなの分析』の状態の表示(読み込み中・空・エラー・枠・案内)。stages_v7 s1_15〜s1_18・s1_23・s1_24 の見た目。
// 文言は呼び出し側が Text 表から渡す(ここには直書きしない)。

/// 空・エラーの共通ビュー(題名・説明・アクションの 3 点。s1_17・s1_18)。
struct CommunityStatusView: View {
    var systemImage: String?
    let title: String
    let message: String
    var actionTitle: String?
    /// 再試行のような主な操作は白文字、「条件をクリア」は薄い青(見本の色)。
    var emphasizesAction = false
    var accessibilityId: String
    var onAction: (() -> Void)?

    var body: some View {
        VStack(spacing: CommunityMetrics.u(18)) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: CommunityMetrics.u(56), weight: .regular))
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .accessibilityHidden(true)
            }
            CommunityFont.text(title, px: 32)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !message.isEmpty {
                CommunityFont.text(message, px: 22)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let onAction {
                CommunityOutlineButton(
                    title: actionTitle,
                    px: emphasizesAction ? 26 : 24,
                    textColor: emphasizesAction ? Color.white : CommunityPalette.linkLight,
                    minWidth: 300,
                    height: 70,
                    action: onAction
                )
                .padding(.top, CommunityMetrics.u(14))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CommunityMetrics.u(40))
        .padding(.vertical, CommunityMetrics.u(80))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 枠だけの投稿・コメント(s1_15。本文・投稿者・理由は出さない)。
struct CommunityFrameNoticeView: View {
    let text: String
    /// 投稿の枠は丸の禁止アイコンつき。コメントの枠は文字だけ。
    var showsIcon = true
    var accessibilityId: String

    var body: some View {
        HStack(spacing: CommunityMetrics.u(36)) {
            if showsIcon {
                Image(systemName: "nosign")
                    .font(.system(size: CommunityMetrics.u(56), weight: .regular))
                    .foregroundStyle(CommunityPalette.hex(0x7B96B8))
                    .accessibilityHidden(true)
            }
            CommunityFont.text(text, px: showsIcon ? 27 : 24)
                .foregroundStyle(showsIcon ? Color.white : CommunityPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, CommunityMetrics.u(showsIcon ? 40 : 60))
        .padding(.vertical, CommunityMetrics.u(showsIcon ? 34 : 30))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommunityCardBackground(border: CommunityPalette.frameBorder))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 読み込み中のスケルトン(カードの形。s1_16)。「読み込み中」の文字は出さず、VoiceOver にだけ 1 回伝える。
struct CommunityPostSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(22)) {
            HStack(spacing: CommunityMetrics.u(24)) {
                Circle().fill(Self.fill).frame(width: CommunityMetrics.u(88), height: CommunityMetrics.u(88))
                VStack(alignment: .leading, spacing: CommunityMetrics.u(14)) {
                    bar(width: 270, height: 30)
                    bar(width: 190, height: 36)
                }
            }
            bar(width: 560, height: 32)
            bar(width: 700, height: 24)
            bar(width: 620, height: 24)
            HStack(spacing: CommunityMetrics.u(40)) {
                bar(width: 100, height: 30)
                bar(width: 100, height: 30)
                bar(width: 100, height: 30)
                Spacer(minLength: 0)
            }
        }
        .padding(CommunityMetrics.u(28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommunityCardBackground())
        .accessibilityHidden(true)
    }

    private static let fill = Color(red: 80 / 255, green: 130 / 255, blue: 200 / 255).opacity(0.22)

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: CommunityMetrics.u(height / 2), style: .continuous)
            .fill(Self.fill)
            .frame(width: CommunityMetrics.u(width), height: CommunityMetrics.u(height))
    }
}

/// フィード全体の読み込み中(スケルトン 2 枚)。
struct CommunityFeedSkeleton: View {
    @ObservedObject private var wake = ServerWakeStatus.shared

    var body: some View {
        VStack(spacing: CommunityMetrics.u(32)) {
            if wake.isWaking {
                Text(ServerWakeStatus.message)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            CommunityPostSkeletonCard()
            CommunityPostSkeletonCard()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CommunityViewText.a11yLoading.text)
        .accessibilityIdentifier("community.feed.loading")
    }
}

/// 書き込みの案内の帯(招待外・停止中・アカウント制限など。s1_23・s1_24)。入力欄・投稿ボタンの置き換えに使う。
struct CommunityGuidanceBar: View {
    let text: String
    var retryTitle: String?
    var onRetry: (() -> Void)?
    var accessibilityId = "community.guidance"

    var body: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(14)) {
            CommunityFont.text(text, px: 22)
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retryTitle, let onRetry {
                CommunityOutlineButton(title: retryTitle, px: 22, minWidth: 140, height: 46, action: onRetry)
            }
        }
        .padding(.horizontal, CommunityMetrics.u(36))
        .padding(.vertical, CommunityMetrics.u(28))
        .background(
            RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
                .fill(CommunityPalette.cardGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
                        .stroke(CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2))
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityId)
    }
}

/// 下部の投稿の入口(「分析を投稿する」の帯 + 右下の丸い +)。s1_01。
/// `isEnabled` が false(投稿できない・判定を読み込み中)のときは灰色にして、隠さない(s1_23)。
struct CommunityComposeEntry: View {
    let title: String
    let subtitle: String
    let isEnabled: Bool
    /// 右下の丸い + を出すか(出さない既定)。帯と同じ操作なので出さない(2026-12-16 オーナー指示で一本化)。
    var showsFab: Bool = false
    let action: () -> Void

    /// 丸い + を出す規則(組み込みでも単体でも常に出す)。
    static func showsFab(embedded: Bool) -> Bool { false }

    /// 一覧の末尾に空ける余白(見本の px)。帯(103)+ 丸い +(上端は帯の下端から 63+94)+ 下の余白 10 を覆い、
    /// 最後のカードの「詳しく見る」が丸い + に隠れないようにする。
    static let reservedBottomPx: CGFloat = 103 + 10 + 18

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: action) {
                HStack(spacing: CommunityMetrics.u(26)) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: CommunityMetrics.u(58), weight: .regular))
                        .foregroundStyle(isEnabled ? CommunityPalette.accent : CommunityPalette.textDisabled)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: CommunityMetrics.u(8)) {
                        CommunityFont.text(title, px: 26)
                            .foregroundStyle(isEnabled ? Color.white : CommunityPalette.textSecondary)
                            .lineLimit(1)
                        CommunityFont.text(subtitle, px: 22)
                            .foregroundStyle(CommunityPalette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: CommunityMetrics.u(34), weight: .semibold))
                        .foregroundStyle(isEnabled ? CommunityPalette.accent : CommunityPalette.textDisabled)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, CommunityMetrics.u(40))
                .frame(height: CommunityMetrics.u(103))
                .background(
                    RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
                        .fill(CommunityPalette.cardGradient)
                        .overlay(
                            RoundedRectangle(cornerRadius: CommunityMetrics.u(30), style: .continuous)
                                .stroke(
                                    isEnabled ? CommunityPalette.guidanceBorder : CommunityPalette.frameBorder,
                                    lineWidth: CommunityMetrics.u(2)
                                )
                        )
                )
                .opacity(isEnabled ? 1 : 0.6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityLabel(isEnabled ? CommunityViewText.a11yComposeButton.text : CommunityViewText.a11yComposeDisabled.text)
            .accessibilityIdentifier("community.feed.composeBar")

            if showsFab {
            Button(action: action) {
                Circle()
                    .fill(
                        isEnabled
                            ? LinearGradient(
                                colors: [CommunityPalette.hex(0x5B87FD), CommunityPalette.hex(0x8C6DF8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : LinearGradient(
                                colors: [CommunityPalette.hex(0x3A4A66), CommunityPalette.hex(0x2E3B54)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                    )
                    .frame(width: CommunityMetrics.u(94), height: CommunityMetrics.u(94))
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: CommunityMetrics.u(50), weight: .regular))
                            .foregroundStyle(isEnabled ? Color.white : CommunityPalette.textSecondary)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .offset(y: -CommunityMetrics.u(63))
            // 同じ操作の二重の入口。VoiceOver には帯のほうだけを読ませる。
            .accessibilityHidden(true)
            .accessibilityIdentifier("community.feed.fab")
            }
        }
    }
}
