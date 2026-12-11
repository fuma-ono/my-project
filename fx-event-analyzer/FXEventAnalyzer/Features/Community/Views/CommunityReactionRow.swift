import SwiftUI
import UIKit

/// いいね・コメント数・保存の下段(stages_v7 s1_36。♡ 342 / 吹き出し 48 / しおり 保存)。
/// 表示だけの部品(`CommunityReactionState` と操作のクロージャを受ける)。状態の更新・失敗のロールバックは
/// `CommunityReactionViewModel` が行い、`CommunityReactionRowHost` が両者をつなぐ。
/// 件数は素の数字(桁区切りなし・短縮なし)。クロージャが nil の側は押せない(確認中の投稿など)。
struct CommunityReactionRow<Trailing: View>: View {
    let state: CommunityReactionState
    let commentCount: Int
    var isLikeInFlight = false
    var isSaveInFlight = false
    var onToggleLike: (() -> Void)?
    var onToggleSave: (() -> Void)?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: CommunityMetrics.u(34)) {
            likeButton
            commentCountView
            saveButton
            Spacer(minLength: CommunityMetrics.u(8))
            trailing()
        }
        .accessibilityElement(children: .contain)
    }

    private var likeButton: some View {
        Button {
            onToggleLike?()
        } label: {
            HStack(spacing: CommunityMetrics.u(14)) {
                Image(systemName: state.liked ? "heart.fill" : "heart")
                    .font(.system(size: CommunityMetrics.u(34), weight: .regular))
                    .foregroundStyle(state.liked ? CommunityPalette.liked : CommunityPalette.textCount)
                CommunityFont.text("\(state.likeCount)", px: 26)
                    .foregroundStyle(CommunityPalette.textCount)
            }
            .frame(minHeight: CommunityMetrics.u(60))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onToggleLike == nil || isLikeInFlight)
        .accessibilityLabel(CommunityViewText.a11yLikeButton(liked: state.liked))
        .accessibilityValue(CommunityViewText.a11yCount(CommunityReactionText.like.text, state.likeCount))
        .accessibilityAddTraits(state.liked ? .isSelected : [])
        .accessibilityIdentifier("community.reaction.like")
    }

    private var commentCountView: some View {
        HStack(spacing: CommunityMetrics.u(14)) {
            Image(systemName: "bubble.left")
                .font(.system(size: CommunityMetrics.u(34), weight: .regular))
                .foregroundStyle(CommunityPalette.textCount)
            CommunityFont.text("\(commentCount)", px: 26)
                .foregroundStyle(CommunityPalette.textCount)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CommunityViewText.a11yCount(CommunityViewText.commentCountLabel.text, commentCount))
    }

    private var saveButton: some View {
        Button {
            onToggleSave?()
        } label: {
            HStack(spacing: CommunityMetrics.u(12)) {
                Image(systemName: state.saved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: CommunityMetrics.u(34), weight: .regular))
                    .foregroundStyle(state.saved ? CommunityPalette.accent : CommunityPalette.textCount)
                CommunityFont.text(
                    state.saved ? CommunityViewText.savedLabel.text : CommunityReactionText.save.text,
                    px: 26
                )
                .foregroundStyle(state.saved ? CommunityPalette.accent : CommunityPalette.textCount)
                .lineLimit(1)
            }
            .frame(minHeight: CommunityMetrics.u(60))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onToggleSave == nil || isSaveInFlight)
        .accessibilityLabel(state.saved ? CommunityReactionText.unsave.text : CommunityReactionText.save.text)
        .accessibilityAddTraits(state.saved ? .isSelected : [])
        .accessibilityIdentifier("community.reaction.save")
    }
}

extension CommunityReactionRow where Trailing == EmptyView {
    init(
        state: CommunityReactionState,
        commentCount: Int,
        isLikeInFlight: Bool = false,
        isSaveInFlight: Bool = false,
        onToggleLike: (() -> Void)? = nil,
        onToggleSave: (() -> Void)? = nil
    ) {
        self.init(
            state: state,
            commentCount: commentCount,
            isLikeInFlight: isLikeInFlight,
            isSaveInFlight: isSaveInFlight,
            onToggleLike: onToggleLike,
            onToggleSave: onToggleSave,
            trailing: { EmptyView() }
        )
    }
}

/// `CommunityReactionViewModel` を観測して `CommunityReactionRow` に渡す。失敗したら押した操作は元に戻り(ViewModel)、
/// カードの下に一言を出す(s1_36 の 3。3 秒で消す)。
struct CommunityReactionRowHost<Trailing: View>: View {
    @ObservedObject var viewModel: CommunityReactionViewModel
    let commentCount: Int
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        CommunityReactionRow(
            state: viewModel.state,
            commentCount: commentCount,
            isLikeInFlight: viewModel.isLikeInFlight,
            isSaveInFlight: viewModel.isSaveInFlight,
            onToggleLike: { Task { await viewModel.toggleLike() } },
            onToggleSave: { Task { await viewModel.toggleSave() } },
            trailing: trailing
        )
    }
}

/// 反応の失敗の一言(カードの下)。表示から 3 秒で消える。
struct CommunityReactionFailureNotice: View {
    @ObservedObject var viewModel: CommunityReactionViewModel

    var body: some View {
        Group {
            if let failure = viewModel.failure {
                CommunityInlineNotice(
                    text: CommunityReactionText.message(for: failure).text,
                    accessibilityId: "community.reaction.failure"
                )
                .task(id: failure) {
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: CommunityReactionText.message(for: failure).text
                    )
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if !Task.isCancelled {
                        viewModel.dismissFailure()
                    }
                }
            }
        }
    }
}
