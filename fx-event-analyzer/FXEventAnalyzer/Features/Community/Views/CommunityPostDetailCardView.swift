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
            if let title = display.title, !title.isEmpty {
                CommunityFont.text(title, px: 36)
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, CommunityMetrics.u(20))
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
        HStack(alignment: .top, spacing: CommunityMetrics.u(20)) {
            CommunityAvatar(initial: display.avatarInitial, name: display.authorName, diameterPx: 108, rounded: true)
            VStack(alignment: .leading, spacing: CommunityMetrics.u(14)) {
                HStack(alignment: .center, spacing: CommunityMetrics.u(14)) {
                    HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(14)) {
                        CommunityFont.text(display.authorName, px: 30)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        CommunityFont.text(display.timeText, px: 23)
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
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CommunityViewText.a11yAuthorLine(author: display.authorName, time: display.timeText))
                    Spacer(minLength: CommunityMetrics.u(4))
                    if let follow {
                        CommunityFollowButton(viewModel: follow, authorName: display.authorName, cyanOutline: true)
                    }
                    menu
                }
                tags
            }
        }
    }

    private var tags: some View {
        HStack(spacing: CommunityMetrics.u(12)) {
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
                VStack(alignment: .leading, spacing: CommunityMetrics.u(8)) {
                    if let band = focusPriceBand {
                        VStack(alignment: .leading, spacing: CommunityMetrics.u(4)) {
                            CommunityFont.text(CommunityViewText.focusPriceBand.text, px: 23)
                                .foregroundStyle(CommunityPalette.textSecondary)
                                .lineLimit(1)
                            CommunityFont.text(band.text(pairSymbol: pairSymbol), px: 40)
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("community.detail.focusPriceBand")
                    }
                    if let text = display.body, !text.isEmpty {
                        CommunityFont.text(text, px: 21)
                            .foregroundStyle(CommunityPalette.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, CommunityMetrics.u(4))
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
        .frame(width: CommunityMetrics.u(340), height: CommunityMetrics.u(190))
        .clipShape(RoundedRectangle(cornerRadius: CommunityMetrics.u(16), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CommunityMetrics.u(16), style: .continuous)
                .stroke(CommunityPalette.pillBorder, lineWidth: CommunityMetrics.u(2))
        )
        .accessibilityHidden(true)
        .accessibilityIdentifier("community.detail.thumbnail")
    }

    /// 画像が無いときの絵(ローソク足と上向きの矢印。見本のサムネイル)。
    private var placeholder: some View {
        CommunityCandleChartArt()
    }
}

/// ローソク足と上向きの矢印の絵(サムネイルの代わり。データではなく飾り)。
struct CommunityCandleChartArt: View {
    /// (始値, 終値, 高値, 安値) を 0...1 で。右上がりの並び。
    private static let candles: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (0.30, 0.22, 0.34, 0.18), (0.24, 0.32, 0.36, 0.20), (0.32, 0.26, 0.37, 0.22), (0.27, 0.38, 0.41, 0.24),
        (0.38, 0.33, 0.43, 0.30), (0.34, 0.46, 0.49, 0.31), (0.46, 0.41, 0.50, 0.38), (0.42, 0.54, 0.57, 0.40),
        (0.54, 0.49, 0.58, 0.46), (0.50, 0.62, 0.65, 0.48), (0.62, 0.58, 0.67, 0.55), (0.59, 0.72, 0.75, 0.57),
        (0.72, 0.68, 0.77, 0.65), (0.69, 0.80, 0.84, 0.67)
    ]

    var body: some View {
        Canvas { context, size in
            // 背景の格子
            let grid = Color(red: 0.1, green: 0.25, blue: 0.4).opacity(0.5)
            for i in 1..<5 {
                var h = Path()
                let y = size.height * CGFloat(i) / 5
                h.move(to: CGPoint(x: 0, y: y)); h.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(h, with: .color(grid), lineWidth: 0.4)
            }
            for i in 1..<7 {
                var v = Path()
                let x = size.width * CGFloat(i) / 7
                v.move(to: CGPoint(x: x, y: 0)); v.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(v, with: .color(grid), lineWidth: 0.4)
            }
            let n = CGFloat(Self.candles.count)
            let padX = size.width * 0.06
            let step = (size.width - padX * 2) / n
            let bodyW = step * 0.5
            func yPos(_ v: CGFloat) -> CGFloat { size.height * (0.92 - v * 0.82) }
            for (i, c) in Self.candles.enumerated() {
                let x = padX + step * (CGFloat(i) + 0.5)
                let up = c.1 >= c.0
                let color = up ? Color(red: 0.2, green: 0.8, blue: 0.6) : Color(red: 1.0, green: 0.35, blue: 0.45)
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: yPos(c.2))); wick.addLine(to: CGPoint(x: x, y: yPos(c.3)))
                context.stroke(wick, with: .color(color), lineWidth: 0.6)
                let top = yPos(max(c.0, c.1)), bottom = yPos(min(c.0, c.1))
                context.fill(Path(CGRect(x: x - bodyW / 2, y: top, width: bodyW, height: max(1, bottom - top))), with: .color(color))
            }
            // 上向きの矢印
            let start = CGPoint(x: size.width * 0.08, y: size.height * 0.80)
            let end = CGPoint(x: size.width * 0.90, y: size.height * 0.16)
            var arrow = Path()
            arrow.move(to: start)
            arrow.addQuadCurve(to: end, control: CGPoint(x: size.width * 0.55, y: size.height * 0.78))
            let blue = Color(red: 0.1, green: 0.6, blue: 1.0)
            context.stroke(arrow, with: .color(blue), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            var head = Path()
            head.move(to: end)
            head.addLine(to: CGPoint(x: end.x - 8, y: end.y + 1.5))
            head.addLine(to: CGPoint(x: end.x - 2.5, y: end.y + 8))
            head.closeSubpath()
            context.fill(head, with: .color(blue))
        }
        .padding(CommunityMetrics.u(8))
        .background(Color(red: 0, green: 0.07, blue: 0.16))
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
                Image(systemName: "hand.thumbsup.fill")
                    .font(.system(size: CommunityMetrics.u(30), weight: .semibold))
                CommunityFont.text(CommunityViewText.likeButton.text, px: 26)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, CommunityMetrics.u(30))
            .frame(minHeight: CommunityMetrics.u(66))
            .background(
                Capsule()
                    .fill(LinearGradient(
                        colors: liked
                            ? [CommunityPalette.pillSelectedTop, CommunityPalette.pillSelectedBottom]
                            : [CommunityPalette.hex(0x03337A), CommunityPalette.hex(0x022A66)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .overlay(Capsule().stroke(CommunityPalette.hex(0x2F8BFF), lineWidth: CommunityMetrics.u(2.5)))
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
