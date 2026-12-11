#if DEBUG
import SwiftUI

// 『みんなの分析』View 1 巡目の #Preview(DEBUG のみ)。見本(stages_v7)の主要な状態を、固定の見本データで並べる。
// ViewModel の状態は `private(set)` のため、通信する ViewModel を状態ごとに作る代わりに、
// 状態の見た目を持つ部品(カード・アンケートの 6 状態・状態ビュー・枠・案内・入力欄)を直接並べる。
// 名前・数値・投稿の内容はすべて見本のサンプル。

/// 通信しない APIClient(プレビュー用。呼ばれたら「未設定」で失敗する)。
private struct CommunityPreviewAPIClient: APIClient {
    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        throw APIError.notConfigured
    }
}

@MainActor
private enum CommunityPreviewData {
    static let now = Date()

    static func post(
        id: String = "p1",
        state: CommunityPostState = .published,
        title: String? = "米CPI発表後の値動きについて\n15分後の方向を上と予想します",
        body: String? = "インフレ指標が市場予想を上回った場合の過去の値動きを見て、上方向を想定しています。",
        author: String = "FXトレーダーK",
        isMine: Bool = false,
        pair: String? = "USD/JPY",
        event: String? = "米CPI",
        likes: Int = 342,
        comments: Int = 48,
        liked: Bool = false,
        saved: Bool = false
    ) -> CommunityPost {
        CommunityPost(
            id: id,
            state: state,
            kind: .analysis,
            title: title,
            body: body,
            author: CommunityPostAuthor(id: "u-\(id)", handle: nil, displayName: author),
            isMine: isMine,
            fxPair: pair.map { CommunityPostPair(id: "pair", symbol: $0) },
            event: event.map { CommunityPostEvent(id: "event", name: $0, releaseDate: nil) },
            prediction: nil,
            likeCount: likes,
            commentCount: comments,
            saveCount: 12,
            likedByMe: liked,
            savedByMe: saved,
            createdAt: now.addingTimeInterval(-2 * 3600),
            editedAt: nil,
            attachments: nil
        )
    }

    static func poll(
        status: CommunityPollStatus = .open,
        myOptionId: String? = nil,
        showsResults: Bool = false
    ) -> CommunityPoll {
        let options = [
            CommunityPollOption(id: "o1", label: "利下げ", position: 0),
            CommunityPollOption(id: "o2", label: "据え置き", position: 1),
            CommunityPollOption(id: "o3", label: "利上げ", position: 2)
        ]
        let results = CommunityPollResults(
            totalVotes: 12_458,
            smallSample: false,
            options: [
                CommunityPollResultOption(optionId: "o1", votes: 8_471, percentage: 68),
                CommunityPollResultOption(optionId: "o2", votes: 2_990, percentage: 24),
                CommunityPollResultOption(optionId: "o3", votes: 997, percentage: 8)
            ]
        )
        return CommunityPoll(
            id: "poll1",
            kind: "OFFICIAL",
            question: "次回FOMCはどうなる?",
            status: status,
            eventId: nil,
            opensAt: now.addingTimeInterval(-86_400),
            closesAt: now.addingTimeInterval(2 * 86_400 + 600),
            options: options,
            resultsVisible: showsResults,
            myOptionId: myOptionId,
            results: showsResults ? results : nil
        )
    }

    static func comment(
        id: String,
        state: CommunityCommentItemState = .published,
        author: String,
        body: String?,
        isMine: Bool = false
    ) -> CommunityCommentItem {
        CommunityCommentItem(
            id: id,
            postId: "p1",
            state: state,
            body: body,
            author: CommunityCommentAuthor(id: "u-\(id)", handle: nil, displayName: author),
            isMine: isMine,
            createdAt: now.addingTimeInterval(-3600)
        )
    }

    static func reaction(_ post: CommunityPost) -> CommunityReactionViewModel {
        CommunityReactionViewModel(
            service: CommunityReactionService(apiClient: CommunityPreviewAPIClient()),
            postId: post.id,
            initial: CommunityReactionState(from: post)
        )
    }
}

/// 見本と同じ枠(ヘッダー + 中身)に部品を並べるプレビュー用の台。
private struct CommunityPreviewCanvas<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        V5Viewport {
            V5Header(title: title, back: true)
            ScrollView(showsIndicators: false) {
                VStack(spacing: CommunityMetrics.u(28)) {
                    content()
                }
                .padding(.horizontal, CommunityMetrics.cardMargin)
                .padding(.vertical, CommunityMetrics.u(16))
            }
            .frame(width: V5P.W, height: V5P.H - 54)
            .position(x: V5P.W / 2, y: 54 + (V5P.H - 54) / 2)
        }
    }
}

// MARK: - フィード(s1_01・s1_03)

#Preview("フィード: フィルタ行 + アンケート + カード(s1_01)") {
    CommunityPreviewCanvas(title: CommunityFeedText.feedTitle.text) {
        HStack(spacing: CommunityMetrics.u(13)) {
            CommunityFilterPill(title: CommunityViewText.pillNew.text, isSelected: true, accessibilityId: "p1") {}
            CommunityFilterPill(title: CommunityViewText.pillPair.text, isSelected: false, accessibilityId: "p2") {}
            CommunityFilterPill(title: CommunityViewText.pillEvent.text, isSelected: false, accessibilityId: "p3") {}
            Spacer(minLength: 0)
        }
        CommunityPollCardView(
            display: CommunityPollCardDisplay(poll: CommunityPreviewData.poll(), now: CommunityPreviewData.now),
            selectedOptionId: .constant(nil),
            isVoting: false,
            failureText: nil,
            onVote: { _ in }
        )
        let first = CommunityPreviewData.post()
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: first, now: CommunityPreviewData.now),
            reaction: CommunityPreviewData.reaction(first),
            onOpenDetail: {},
            onReport: {},
            onBlock: {}
        )
        let second = CommunityPreviewData.post(
            id: "p2", title: "欧州の景気指標と発表後の動きの見方",
            body: "ドイツの製造業PMIが予想を下回りました。", author: "為替の森", pair: "EUR/USD", event: nil, likes: 210, comments: 35
        )
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: second, now: CommunityPreviewData.now),
            reaction: CommunityPreviewData.reaction(second),
            onOpenDetail: {}
        )
        CommunityComposeEntry(
            title: CommunityViewText.composeBarTitle.text,
            subtitle: CommunityViewText.composeBarSubtitle.text,
            isEnabled: true
        ) {}
    }
}

#Preview("フィード: 絞り込み中(条件チップ。s1_03)") {
    CommunityPreviewCanvas(title: CommunityFeedText.feedTitle.text) {
        HStack(spacing: CommunityMetrics.u(13)) {
            CommunityFilterPill(title: CommunityViewText.pillNew.text, isSelected: false, accessibilityId: "p1") {}
            CommunityFilterPill(title: CommunityViewText.pillPair.text, isSelected: true, accessibilityId: "p2") {}
            CommunityFilterPill(title: CommunityViewText.pillEvent.text, isSelected: false, accessibilityId: "p3") {}
            Spacer(minLength: 0)
        }
        HStack {
            CommunityConditionChip(title: "USD/JPY", accessibilityId: "chip") {}
            Spacer(minLength: 0)
        }
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: CommunityPreviewData.post(), now: CommunityPreviewData.now),
            reaction: nil,
            onOpenDetail: {}
        )
    }
}

#Preview("状態: 読み込み中・空・エラー(s1_16〜s1_18)") {
    CommunityPreviewCanvas(title: CommunityFeedText.feedTitle.text) {
        CommunityFeedSkeleton()
        CommunityStatusView(
            title: CommunityFeedText.emptyTitle.text,
            message: CommunityFeedText.emptyFilteredMessage.text,
            actionTitle: CommunityViewText.clearCondition.text,
            accessibilityId: "empty",
            onAction: {}
        )
        CommunityStatusView(
            systemImage: "exclamationmark.triangle",
            title: CommunityFeedText.errorTitle.text,
            message: CommunityFeedText.errorNetwork.text,
            actionTitle: CommunityFeedText.retry.text,
            emphasizesAction: true,
            accessibilityId: "error",
            onAction: {}
        )
    }
}

#Preview("枠: 非表示・確認中・削除済み・コメント(s1_15)") {
    CommunityPreviewCanvas(title: CommunityFeedText.feedTitle.text) {
        ForEach([CommunityPostState.moderated, .underReview, .deletedByAuthor], id: \.rawValue) { state in
            CommunityPostCardView(
                display: CommunityPostCardDisplay.make(post: CommunityPreviewData.post(state: state), now: CommunityPreviewData.now),
                reaction: nil
            )
        }
        CommunityCommentRowView(
            display: CommunityCommentDisplay.make(
                item: CommunityPreviewData.comment(id: "c9", state: .moderated, author: "", body: nil),
                now: CommunityPreviewData.now
            )
        )
    }
}

#Preview("案内: 招待外・読み込み失敗・投稿の入口(s1_23・s1_24)") {
    CommunityPreviewCanvas(title: CommunityFeedText.feedTitle.text) {
        CommunityGuidanceBar(text: CommunityAccessText.notInvited.text)
        CommunityGuidanceBar(
            text: CommunityAccessText.loadFailed.text,
            retryTitle: CommunityAccessText.retry.text,
            onRetry: {}
        )
        CommunityComposeEntry(
            title: CommunityViewText.composeBarTitle.text,
            subtitle: CommunityViewText.composeBarSubtitle.text,
            isEnabled: false
        ) {}
    }
}

// MARK: - 公式アンケート 6 状態(s1_09)

#Preview("アンケート 6 状態(s1_09)") {
    CommunityPreviewCanvas(title: CommunityViewText.pollHeader.text) {
        // 1 open(選択中)
        CommunityPollCardView(
            display: CommunityPollCardDisplay(poll: CommunityPreviewData.poll(), now: CommunityPreviewData.now),
            selectedOptionId: .constant("o1"),
            isVoting: false,
            failureText: nil,
            onVote: { _ in }
        )
        // 2 voted
        CommunityPollCardView(
            display: CommunityPollCardDisplay(
                poll: CommunityPreviewData.poll(myOptionId: "o1", showsResults: true), now: CommunityPreviewData.now
            ),
            selectedOptionId: .constant(nil),
            isVoting: false,
            failureText: nil,
            onVote: { _ in }
        )
        // 3 closed
        CommunityPollCardView(
            display: CommunityPollCardDisplay(
                poll: CommunityPreviewData.poll(status: .closed, showsResults: true), now: CommunityPreviewData.now
            ),
            selectedOptionId: .constant(nil),
            isVoting: false,
            failureText: nil,
            onVote: { _ in }
        )
        // 4 loading / 5 empty / 6 error
        CommunityPollPlaceholderCard(kind: .loading)
        CommunityPollPlaceholderCard(kind: .empty)
        CommunityPollPlaceholderCard(kind: .error(message: CommunityViewText.pollErrorMessage.text), onRetry: {})
    }
}

// MARK: - 投稿詳細・コメント(s1_05・s1_36〜s1_38)

#Preview("投稿詳細とコメント(s1_05・s1_38)") {
    CommunityPreviewCanvas(title: CommunityViewText.detailTitle.text) {
        let post = CommunityPreviewData.post(
            body: "インフレ指標が市場予想を上回った場合の過去の値動きを見て、上方向を想定しています。\n根拠: 直近3回の同じ指標の発表後の値動き。"
        )
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: post, now: CommunityPreviewData.now),
            reaction: CommunityPreviewData.reaction(post),
            isDetail: true,
            onReport: {},
            onBlock: {}
        )
        VStack(alignment: .leading, spacing: CommunityMetrics.u(30)) {
            CommunityFont.text(CommunityViewText.commentsHeading.text, px: 26)
                .foregroundStyle(Color.white)
            CommunityCommentRowView(
                display: CommunityCommentDisplay.make(
                    item: CommunityPreviewData.comment(id: "c1", author: "ユキ", body: "同じ見方です。発表後2分の動きを確認してから考えます。"),
                    now: CommunityPreviewData.now
                ),
                onReport: {},
                onBlock: {}
            )
            CommunityCommentRowView(
                display: CommunityCommentDisplay.make(
                    item: CommunityPreviewData.comment(id: "c2", author: "あなた", body: "私も同じ見方です。", isMine: true),
                    now: CommunityPreviewData.now
                ),
                onDelete: {}
            )
            CommunityCommentRowView(
                display: CommunityCommentDisplay.make(
                    item: CommunityPreviewData.comment(id: "c3", state: .deletedByAuthor, author: "", body: nil),
                    now: CommunityPreviewData.now
                )
            )
        }
    }
}

// MARK: - いいね・保存(s1_36)

#Preview("いいね・保存の状態(s1_36)") {
    CommunityPreviewCanvas(title: CommunityViewText.detailTitle.text) {
        let plain = CommunityPreviewData.post()
        let marked = CommunityPreviewData.post(id: "p2", likes: 343, liked: true, saved: true)
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: plain, now: CommunityPreviewData.now),
            reaction: CommunityPreviewData.reaction(plain)
        )
        CommunityPostCardView(
            display: CommunityPostCardDisplay.make(post: marked, now: CommunityPreviewData.now),
            reaction: CommunityPreviewData.reaction(marked)
        )
        CommunityInlineNotice(text: CommunityReactionText.errorMessageGeneric.text)
    }
}

// MARK: - 絞り込みシート(s1_02・s1_04)

#Preview("通貨ペアのシート(s1_02。通信しないので失敗の表示)") {
    Color.black.sheet(isPresented: .constant(true)) {
        CommunityFilterSheetView(
            kind: .pair,
            viewModel: CommunityFilterSheetViewModel(
                service: CommunityPostService(apiClient: CommunityPreviewAPIClient())
            ),
            onApply: { _, _, _ in }
        )
    }
}

#Preview("最小の入力欄(コメント。書き込み不可の案内)") {
    CommunityPreviewCanvas(title: CommunityViewText.detailTitle.text) {
        CommunityGuidanceBar(text: CommunityAccessText.writesPaused.text)
    }
}
#endif
