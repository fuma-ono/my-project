import SwiftUI

/// 投稿カード(stages_v7 s1_01・s1_05・s1_36)。フィードのカードと、投稿詳細の本体で共有する。
/// - 構成: アバター(頭文字の丸)・名前・時刻・編集済み・「・・・」/ 通貨ペアとイベントのタグ / タイトル / 本文 / 下段(いいね・コメント数・保存)。
/// - 予想(prediction)のタグは機能フラグ ON のときだけ出す(OFF では投稿に予想が付いていても出さない。`display.predictionText`)。
/// - 枠だけの投稿(非表示・確認中・削除済み)は枠の表示に切り替える(s1_15。本文・投稿者・理由は出さない)。
/// - 一覧では本文を 2 行に省略し「もっと見る」でカード内に全文を展開、「詳しく見る」で詳細へ(`isDetail` なら省略しない)。
/// - 「・・・」は他人の投稿の通報・ブロック、自分の投稿の編集・削除の入口。出す項目が無ければ「・・・」ごと出さない。
struct CommunityPostCardView: View {
    let display: CommunityPostCardDisplay
    /// いいね・保存の ViewModel(公開中の投稿だけ。nil のときは数だけを出し、押せない)。
    let reaction: CommunityReactionViewModel?
    var isDetail = false
    var onOpenDetail: (() -> Void)?
    var onReport: (() -> Void)?
    var onBlock: (() -> Void)?
    /// 自分の投稿の編集・削除(`ownActions` が出すときだけ。nil なら出さない)。
    var ownActions: CommunityOwnPostActions?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?

    @State private var isExpanded = false

    var body: some View {
        if let frame = display.frame {
            CommunityFrameNoticeView(
                text: frame.text.text,
                accessibilityId: "community.post.frame.\(display.id)"
            )
        } else {
            VStack(alignment: .leading, spacing: CommunityMetrics.u(18)) {
                header
                if display.isOwnHeld {
                    heldBadge
                }
                if let title = display.title, !title.isEmpty {
                    CommunityFont.text(title, px: 28)
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
                bodyBlock
                actionRow
            }
            .padding(.horizontal, CommunityMetrics.u(28))
            .padding(.vertical, CommunityMetrics.u(26))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CommunityCardBackground())
            .contentShape(Rectangle())
            .onTapGesture {
                if !isDetail { onOpenDetail?() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("community.post.card.\(display.id)")
        }
    }

    // MARK: 部品

    private var header: some View {
        HStack(alignment: .top, spacing: CommunityMetrics.u(28)) {
            CommunityAvatar(initial: display.avatarInitial, name: display.authorName)
            VStack(alignment: .leading, spacing: CommunityMetrics.u(14)) {
                HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(14)) {
                    CommunityFont.text(display.authorName, px: 25)
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    CommunityFont.text(display.timeText, px: 21)
                        .foregroundStyle(CommunityPalette.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                    if display.isEdited {
                        CommunityFont.text(CommunityViewText.edited.text, px: 19)
                            .foregroundStyle(CommunityPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CommunityViewText.a11yAuthorLine(author: display.authorName, time: display.timeText))
                if display.pairText != nil || display.eventText != nil || display.predictionText != nil {
                    HStack(spacing: CommunityMetrics.u(22)) {
                        if let pair = display.pairText {
                            CommunityTagChip(text: pair, kind: .pair)
                        }
                        if let event = display.eventText {
                            CommunityTagChip(text: event, kind: .event)
                        }
                        if let prediction = display.predictionText {
                            CommunityTagChip(text: prediction, kind: .prediction)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            menu
        }
    }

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

    private var heldBadge: some View {
        CommunityFont.text(CommunitySavedText.heldNotice.text, px: 21)
            .foregroundStyle(CommunityPalette.eventText)
            .padding(.horizontal, CommunityMetrics.u(20))
            .frame(height: CommunityMetrics.u(41))
            .background(Capsule().fill(CommunityPalette.eventFill))
            .accessibilityIdentifier("community.post.held.\(display.id)")
    }

    @ViewBuilder private var bodyBlock: some View {
        if let text = display.body, !text.isEmpty {
            let collapsed = !isDetail && display.isBodyCollapsible && !isExpanded
            VStack(alignment: .leading, spacing: CommunityMetrics.u(8)) {
                CommunityFont.text(text, px: 22.5)
                    .foregroundStyle(CommunityPalette.textBody)
                    .lineLimit(collapsed ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isDetail && display.isBodyCollapsible {
                    Button {
                        isExpanded.toggle()
                    } label: {
                        CommunityFont.text(
                            isExpanded ? CommunityViewText.seeLess.text : CommunityViewText.seeMore.text,
                            px: 22.5
                        )
                        .foregroundStyle(CommunityPalette.link)
                        .frame(minHeight: CommunityMetrics.u(44), alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("community.post.expand.\(display.id)")
                }
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        if let reaction {
            CommunityReactionRowHost(viewModel: reaction, commentCount: display.commentCount) {
                detailButton
            }
        } else {
            CommunityReactionRow(
                state: CommunityReactionState(
                    liked: false, likeCount: display.likeCount, saved: false, saveCount: display.saveCount
                ),
                commentCount: display.commentCount,
                trailing: { detailButton }
            )
        }
    }

    @ViewBuilder private var detailButton: some View {
        if !isDetail, let onOpenDetail {
            CommunityOutlineButton(title: CommunityViewText.seeDetail.text, action: onOpenDetail)
                .accessibilityIdentifier("community.post.detail.\(display.id)")
        }
    }
}
