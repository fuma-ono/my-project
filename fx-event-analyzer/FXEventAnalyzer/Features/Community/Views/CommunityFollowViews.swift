import SwiftUI

/// カードの見出しに置く小さなフォローのボタン(「フォロー」/ 押した後は「フォロー中」)。
/// 他の部品と同じ小さなカプセル(高さ 46px 相当)。カード・フィルタ行の幅や並びは変えない。
struct CommunityFollowButton: View {
    @ObservedObject var viewModel: CommunityFollowViewModel
    let authorName: String
    /// true のとき、フォロー中を水色の枠・水色の文字にする(詳細のデザイン画像)。
    var cyanOutline = false
    /// ランキング用の見た目(水色の枠だけのカプセル)。振る舞いは同じ。
    var outlined: Bool = false

    var body: some View {
        let following = viewModel.state.following
        Button {
            Task { await viewModel.toggle() }
        } label: {
            CommunityFont.text(
                following ? CommunityFollowText.following.text : CommunityFollowText.follow.text,
                px: outlined ? 26 : 20
            )
            .foregroundStyle(outlined ? (following ? CommunityPalette.linkLight : CommunityPalette.accent)
                                      : (following ? (cyanOutline ? CommunityPalette.accent : CommunityPalette.linkLight) : Color.white))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, CommunityMetrics.u(outlined ? 22 : 18))
            .frame(minHeight: CommunityMetrics.u(outlined ? 52 : 46))
            .background(background(following: following))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isInFlight)
        .accessibilityLabel(CommunityFollowText.a11yFollowButton(following: following, name: authorName))
        .accessibilityAddTraits(following ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("community.follow.button.\(viewModel.authorId)")
    }

    @ViewBuilder private func background(following: Bool) -> some View {
        if outlined {
            Capsule()
                .fill(CommunityPalette.hex(0x001E46, opacity: 0.55))
                .overlay(Capsule().stroke(
                    following ? CommunityPalette.outlineBorder : CommunityPalette.accent.opacity(0.85),
                    lineWidth: CommunityMetrics.u(2.5)))
                .shadow(color: CommunityPalette.accent.opacity(following ? 0 : 0.35), radius: 2)
        } else if following {
            Capsule()
                .fill(CommunityPalette.outlineFill)
                .overlay(Capsule().stroke(cyanOutline ? CommunityPalette.accent : CommunityPalette.outlineBorder, lineWidth: CommunityMetrics.u(2)))
        } else {
            Capsule()
                .fill(LinearGradient(
                    colors: [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ))
        }
    }
}

/// 詳細の作者の行に出すフォロワー数(分かるときだけ)。
struct CommunityFollowerCountText: View {
    @ObservedObject var viewModel: CommunityFollowViewModel

    var body: some View {
        if let count = viewModel.state.followerCount {
            CommunityFont.text("\(CommunityFollowText.followerCount.text) \(count)", px: 20)
                .foregroundStyle(CommunityPalette.textSecondary)
                .lineLimit(1)
                .accessibilityLabel(CommunityFollowText.a11yFollowerCount(count))
                .accessibilityIdentifier("community.follow.followers.\(viewModel.authorId)")
        }
    }
}

/// フォローの失敗の一言(カードの下)。表示から 3 秒で消える。文言は いいね・保存と同じ。
struct CommunityFollowFailureNotice: View {
    @ObservedObject var viewModel: CommunityFollowViewModel

    var body: some View {
        Group {
            if let failure = viewModel.failure {
                CommunityInlineNotice(
                    text: CommunityReactionText.message(for: failure).text,
                    accessibilityId: "community.follow.failure"
                )
                .task(id: failure) {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if !Task.isCancelled {
                        viewModel.dismissFailure()
                    }
                }
            }
        }
    }
}

/// 「新着」の中の切り替えの行(新着順 / おすすめ / フォロー中)。フィルタ行(4 つのピル)の下、一覧の上に置く小さなカプセル。
/// 選べるものは機能フラグ(`CommunityFeatureFlags.feedKindChoices`)で決まる。選択中は青いグラデーション。
struct CommunityFeedKindRow: View {
    let choices: [CommunityFeedKind]
    let selected: CommunityFeedKind
    let onSelect: (CommunityFeedKind) -> Void

    var body: some View {
        HStack(spacing: CommunityMetrics.u(14)) {
            ForEach(choices, id: \.self) { kind in
                let isSelected = kind == selected
                Button {
                    onSelect(kind)
                } label: {
                    CommunityFont.text(CommunityFollowText.feedTitle(kind).text, px: 21)
                        .foregroundStyle(isSelected ? Color.white : CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, CommunityMetrics.u(22))
                        .frame(minHeight: CommunityMetrics.u(46))
                        .background(background(isSelected: isSelected))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CommunityFollowText.feedTitle(kind).text)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("community.feed.kind.\(kind.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.feed.kindRow")
    }

    @ViewBuilder private func background(isSelected: Bool) -> some View {
        if isSelected {
            Capsule().fill(LinearGradient(
                colors: [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom],
                startPoint: .top,
                endPoint: .bottom
            ))
        } else {
            Capsule()
                .fill(CommunityPalette.pillFill)
                .overlay(Capsule().stroke(CommunityPalette.pillBorder, lineWidth: CommunityMetrics.u(2)))
        }
    }
}
