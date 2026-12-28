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
    /// 作者のフォロー(他人の公開中の投稿で、フォロー機能が ON のときだけ渡す。nil なら出さない)。
    var follow: CommunityFollowViewModel?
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
            VStack(alignment: .leading, spacing: 0) {
                header
                if display.isOwnHeld {
                    heldBadge.padding(.top, CommunityMetrics.u(10))
                }
                if let title = display.title, !title.isEmpty {
                    CommunityFont.text(title, px: 28)
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, CommunityMetrics.u(12) + 1.7)
                        .accessibilityAddTraits(.isHeader)
                }
                bodyBlock
                    .padding(.top, CommunityMetrics.u((display.title ?? "").isEmpty ? 12 : 6) - ((display.title ?? "").isEmpty ? 0 : 0.8))
                actionRow
                    .padding(.top, CommunityMetrics.u(2) + 2.1)
            }
            .padding(.horizontal, CommunityMetrics.u(28))
            .padding(.top, CommunityMetrics.u(18))
            .padding(.bottom, CommunityMetrics.u(8) - 1.0)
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
                    if let follow {
                        CommunityFollowButton(viewModel: follow, authorName: display.authorName)
                    }
                }
                if isDetail, let follow {
                    CommunityFollowerCountText(viewModel: follow)
                }
                if display.pairText != nil || display.eventText != nil || display.predictionText != nil || display.predictionChip != nil {
                    HStack(spacing: CommunityMetrics.u(22)) {
                        if let pair = display.pairText {
                            CommunityTagChip(text: pair, kind: .pair)
                        }
                        // 見本 s1_01 の順: 通貨ペア → 予想 → イベント。
                        if let chip = display.predictionChip {
                            CommunityPredictionChipView(chip: chip)
                        } else if let prediction = display.predictionText {
                            CommunityTagChip(text: prediction, kind: .prediction)
                        }
                        if let event = display.eventText {
                            CommunityTagChip(text: event, kind: .event)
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

    /// 本文。省略時は 2 行に収め、末尾に「もっと見る」を同じ行へ続ける(見本 s1_01)。展開時は全文の末尾に「閉じる」。
    @ViewBuilder private var bodyBlock: some View {
        if let text = display.body, !text.isEmpty {
            let collapsible = !isDetail && display.isBodyCollapsible
            if collapsible {
                Button {
                    isExpanded.toggle()
                } label: {
                    inlineBody(text: isExpanded ? text : CommunityBodyPreview.collapsed(text),
                               linkTitle: isExpanded ? CommunityViewText.seeLess.text : CommunityViewText.seeMore.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.post.expand.\(display.id)")
            } else {
                CommunityFont.text(text, px: 22.5)
                    .foregroundStyle(CommunityPalette.textBody)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func inlineBody(text: String, linkTitle: String) -> some View {
        (CommunityFont.text(text, px: 22.5).foregroundColor(CommunityPalette.textBody)
            + CommunityFont.text("  " + linkTitle, px: 22.5).foregroundColor(CommunityPalette.link))
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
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

/// 一覧で本文を 2 行に収める(末尾に「もっと見る」を続ける余地を残す)。1 行あたりの文字数は見本の幅からの目安。
enum CommunityBodyPreview {
    static func collapsed(_ body: String, charsPerLine: Int = 30, maxLines: Int = 2, reserve: Int = 7) -> String {
        let lines = body.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        var result: [String] = []
        var used = 0
        for line in lines {
            let needed = max(1, (line.count + charsPerLine - 1) / charsPerLine)
            if used + needed <= maxLines {
                let lastFill = line.count - (needed - 1) * charsPerLine
                if used + needed == maxLines && lastFill > charsPerLine - reserve {
                    let keep = (needed - 1) * charsPerLine + charsPerLine - reserve
                    result.append(String(line.prefix(max(0, keep))) + "…")
                    return result.joined(separator: "\n")
                }
                result.append(line)
                used += needed
                if used == maxLines { return result.joined(separator: "\n") }
            } else {
                let keep = (maxLines - used) * charsPerLine - reserve
                result.append(String(line.prefix(max(0, keep))) + "…")
                return result.joined(separator: "\n")
            }
        }
        return result.joined(separator: "\n")
    }
}
