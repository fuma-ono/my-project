import SwiftUI

/// 投稿詳細の本体のカード(オーナーのデザイン画像のとおり)。フィードのカード(`CommunityPostCardView`)は変えず、詳細だけが使う。
/// 並び: アバター・名前・時刻・フォロー(右)・「・・・」/ タグ(通貨ペア・予想・イベント)/ タイトル /
/// 左にチャートのサムネイル + 右に「注目価格帯」と本文 / 下段(いいね数・コメント数・保存 + 右に「いいね」ボタン)。
/// - サムネイルは `attachments` があるときだけ、注目価格帯は `focus_price_band` があるときだけ出す(無ければその部分を詰める)。
/// - 枠だけの状態(非表示・確認中・削除済み)は呼び出し側が `CommunityPostCardView` を使う。
struct CommunityPostDetailCardView: View {
    let display: CommunityPostCardDisplay
    let attachments: [CommunityPostAttachment]
    let focusPriceBand: CommunityPostPriceBand?
    /// 注目価格帯の桁を決める通貨ペアのシンボル(JPY ペアは小数 2 桁、他は 4 桁)。
    var pairSymbol: String? = nil
    let reaction: CommunityReactionViewModel?
    var follow: CommunityFollowViewModel?
    var onReport: (() -> Void)?
    var onBlock: (() -> Void)?
    var ownActions: CommunityOwnPostActions?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if display.isOwnHeld {
                CommunityFont.text(CommunitySavedText.heldNotice.text, px: 21)
                    .foregroundStyle(CommunityPalette.eventText)
                    .padding(.horizontal, CommunityMetrics.u(20))
                    .frame(height: CommunityMetrics.u(41))
                    .background(Capsule().fill(CommunityPalette.eventFill))
                    .padding(.top, CommunityMetrics.u(12))
                    .accessibilityIdentifier("community.post.held.\(display.id)")
            }
            tags
                .padding(.top, CommunityMetrics.u(18))
            if let title = display.title, !title.isEmpty {
                CommunityFont.text(title, px: 30)
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, CommunityMetrics.u(18))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("community.detail.title")
            }
            detailRow
                .padding(.top, CommunityMetrics.u(16))
            actionRow
                .padding(.top, CommunityMetrics.u(12))
        }
        .padding(.horizontal, CommunityMetrics.u(28))
        .padding(.top, CommunityMetrics.u(22))
        .padding(.bottom, CommunityMetrics.u(14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommunityCardBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.post.card.\(display.id)")
    }

    // MARK: 作者の行

    private var header: some View {
        HStack(alignment: .center, spacing: CommunityMetrics.u(22)) {
            CommunityAvatar(initial: display.avatarInitial, name: display.authorName, diameterPx: 96)
            VStack(alignment: .leading, spacing: CommunityMetrics.u(6)) {
                CommunityFont.text(display.authorName, px: 28)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                HStack(spacing: CommunityMetrics.u(12)) {
                    CommunityFont.text(display.timeText, px: 22)
                        .foregroundStyle(CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                    if display.isEdited {
                        CommunityFont.text(CommunityViewText.edited.text, px: 20)
                            .foregroundStyle(CommunityPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CommunityViewText.a11yAuthorLine(author: display.authorName, time: display.timeText))
            Spacer(minLength: CommunityMetrics.u(8))
            if let follow {
                CommunityFollowButton(viewModel: follow, authorName: display.authorName)
            }
            menu
        }
    }

    private var tags: some View {
        HStack(spacing: CommunityMetrics.u(18)) {
            if let pair = display.pairText {
                CommunityTagChip(text: pair, kind: .pair)
            }
            if let chip = display.predictionChip {
                CommunityPredictionChipView(chip: chip)
            } else if let prediction = display.predictionText {
                CommunityTagChip(text: prediction, kind: .prediction)
            }
            if let event = display.eventText {
                CommunityTagChip(text: event, kind: .event)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: サムネイル・注目価格帯・本文

    @ViewBuilder private var detailRow: some View {
        let hasBody = !(display.body ?? "").isEmpty
        if attachments.first != nil || focusPriceBand != nil || hasBody {
            HStack(alignment: .top, spacing: CommunityMetrics.u(22)) {
                if let attachment = attachments.first {
                    CommunityPostThumbnailView(attachment: attachment)
                }
                VStack(alignment: .leading, spacing: CommunityMetrics.u(10)) {
                    if let band = focusPriceBand {
                        HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(14)) {
                            CommunityFont.text(CommunityViewText.focusPriceBand.text, px: 22)
                                .foregroundStyle(CommunityPalette.textSecondary)
                                .lineLimit(1)
                            CommunityFont.text(band.text(pairSymbol: pairSymbol), px: 28)
                                .foregroundStyle(CommunityPalette.eventText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("community.detail.focusPriceBand")
                    }
                    if let text = display.body, !text.isEmpty {
                        CommunityFont.text(text, px: 22.5)
                            .foregroundStyle(CommunityPalette.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("community.detail.body")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 下段

    @ViewBuilder private var actionRow: some View {
        if let reaction {
            CommunityReactionRowHost(viewModel: reaction, commentCount: display.commentCount) {
                CommunityDetailLikeButton(viewModel: reaction)
            }
        } else {
            CommunityReactionRow(
                state: CommunityReactionState(
                    liked: false, likeCount: display.likeCount, saved: false, saveCount: display.saveCount
                ),
                commentCount: display.commentCount
            )
        }
    }

    // MARK: 「・・・」

    @ViewBuilder private var menu: some View {
        if onReport != nil || onBlock != nil || showsOwnMenu {
            Menu {
                if let ownActions, showsOwnMenu {
                    if ownActions.showsEdit, let onEdit {
                        Button(ownActions.editTitle) { onEdit() }
                            .disabled(!ownActions.isEditEnabled)
                            .accessibilityIdentifier("community.post.menu.edit.\(display.id)")
                    }
                    if ownActions.showsDelete, let onDelete {
                        Button(CommunityViewText.menuDelete.text, role: .destructive) { onDelete() }
                            .accessibilityIdentifier("community.post.menu.delete.\(display.id)")
                    }
                }
                if let onReport {
                    Button(CommunityModerationText.reportSubmit.text) { onReport() }
                }
                if let onBlock {
                    Button(CommunityModerationText.blockConfirm.text) { onBlock() }
                }
            } label: {
                CommunityDotsLabel()
            }
            .accessibilityLabel(CommunityViewText.menuTitle.text)
            .accessibilityIdentifier("community.post.menu.\(display.id)")
        }
    }

    private var showsOwnMenu: Bool {
        guard let ownActions, ownActions.isAvailable else { return false }
        return onEdit != nil || onDelete != nil
    }
}

/// チャートのサムネイル(`attachments` の先頭)。画像の場所が無い・読めないときは、チャートの印の枠を出す。
struct CommunityPostThumbnailView: View {
    let attachment: CommunityPostAttachment

    private var imageURL: URL? {
        let raw = attachment.thumbnailUrl ?? attachment.url
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: CommunityMetrics.u(16), style: .continuous)
                .fill(CommunityPalette.pillFill)
            if let url = imageURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: CommunityMetrics.u(250), height: CommunityMetrics.u(170))
        .clipShape(RoundedRectangle(cornerRadius: CommunityMetrics.u(16), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CommunityMetrics.u(16), style: .continuous)
                .stroke(CommunityPalette.pillBorder, lineWidth: CommunityMetrics.u(2))
        )
        .accessibilityHidden(true)
        .accessibilityIdentifier("community.detail.thumbnail")
    }

    private var placeholder: some View {
        Image(systemName: "chart.xyaxis.line")
            .font(.system(size: CommunityMetrics.u(56), weight: .regular))
            .foregroundStyle(CommunityPalette.accent.opacity(0.8))
    }
}

/// 詳細の下段の右の「いいね」ボタン(いいね済みなら塗りの青)。反応の ViewModel を観測して、♡ と同じ操作をする。
struct CommunityDetailLikeButton: View {
    @ObservedObject var viewModel: CommunityReactionViewModel

    var body: some View {
        let liked = viewModel.state.liked
        Button {
            Task { await viewModel.toggleLike() }
        } label: {
            HStack(spacing: CommunityMetrics.u(10)) {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: CommunityMetrics.u(28), weight: .semibold))
                CommunityFont.text(CommunityViewText.likeButton.text, px: 24)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, CommunityMetrics.u(28))
            .frame(minHeight: CommunityMetrics.u(60))
            .background(
                Capsule()
                    .fill(LinearGradient(
                        colors: liked
                            ? [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom]
                            : [CommunityPalette.primaryTop, CommunityPalette.primaryBottom],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .overlay(Capsule().stroke(CommunityPalette.primaryBorder, lineWidth: CommunityMetrics.u(2)))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isLikeInFlight)
        .accessibilityLabel(CommunityViewText.a11yLikeButton(liked: liked))
        .accessibilityAddTraits(liked ? .isSelected : [])
        .accessibilityIdentifier("community.detail.likeButton")
    }
}
