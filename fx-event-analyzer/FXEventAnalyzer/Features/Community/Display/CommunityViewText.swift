import Foundation

/// 『みんなの分析』View 1 巡目(stages_v7 の s1_01〜s1_05・s1_09・s1_12・s1_13・s1_15〜s1_18・s1_36〜s1_38)で、
/// 既存の Text 表(CommunityFeedText ほか)に無かった文言。見本の文字を転記した【仮】。
/// 方式は既存と同じ(`CommunityDraftText`。文言 + 待っているゲート)。画面は直書きせず、ここから引く。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。見本の「(サンプル)」「【仮・法務確認中】」は画面に出さない。
/// 予想(prediction)に関する文言は第 1 版が OFF のため置かない。
enum CommunityViewText {
    // MARK: フィルタ行・条件チップ(s1_01〜s1_04)

    static let pillNew = CommunityDraftText(text: "新着", gate: .ungated)
    static let pillPair = CommunityDraftText(text: "通貨ペア別", gate: .ungated)
    static let pillEvent = CommunityDraftText(text: "イベント別", gate: .ungated)
    static let clearCondition = CommunityDraftText(text: "条件をクリア", gate: .ungated)
    static let pairSheetTitle = CommunityDraftText(text: "通貨ペアで絞り込む", gate: .ungated)
    static let eventSheetTitle = CommunityDraftText(text: "イベントで絞り込む", gate: .ungated)
    static let allPairs = CommunityDraftText(text: "すべての通貨ペア", gate: .ungated)
    static let allEvents = CommunityDraftText(text: "すべてのイベント", gate: .ungated)
    static let applyFilter = CommunityDraftText(text: "この条件で表示する", gate: .ungated)
    static let filterOptionsEmpty = CommunityDraftText(text: "選べる項目がありません", gate: .ungated)

    // MARK: カード・詳細(s1_01・s1_05・s1_10)

    static let seeMore = CommunityDraftText(text: "もっと見る", gate: .ungated)
    static let seeLess = CommunityDraftText(text: "閉じる", gate: .ungated)
    static let seeDetail = CommunityDraftText(text: "詳しく見る", gate: .ungated)
    static let edited = CommunityDraftText(text: "編集済み", gate: .ungated)
    static let menuTitle = CommunityDraftText(text: "メニュー", gate: .ungated)
    static let menuEdit = CommunityDraftText(text: "編集", gate: .ungated)
    static let menuEditExpired = CommunityDraftText(text: "編集(投稿から 15 分を過ぎました)", gate: .c13)
    static let menuDelete = CommunityDraftText(text: "削除", gate: .ungated)
    static let detailTitle = CommunityDraftText(text: "投稿", gate: .ungated)
    static let commentsHeading = CommunityDraftText(text: "コメント", gate: .ungated)
    static let focusPriceBand = CommunityDraftText(text: "注目価格帯", gate: .ungated)
    static let likeButton = CommunityDraftText(text: "いいね", gate: .ungated)
    static let likedButton = CommunityDraftText(text: "いいね済み", gate: .ungated)
    static let commentReply = CommunityDraftText(text: "返信", gate: .ungated)
    static let commentSortLatest = CommunityDraftText(text: "最新", gate: .ungated)
    static let commentSortPopular = CommunityDraftText(text: "人気", gate: .ungated)
    static let commentSortLatestTitle = CommunityDraftText(text: "最新のコメント", gate: .ungated)
    static let commentSortPopularTitle = CommunityDraftText(text: "人気のコメント", gate: .ungated)
    static let replyingTo = CommunityDraftText(text: "に返信", gate: .ungated)
    static let commentCountLabel = CommunityDraftText(text: "コメント", gate: .ungated)
    static let savedLabel = CommunityDraftText(text: "保存済み", gate: .ungated)
    static let accessDeniedTitle = CommunityDraftText(text: "アクセスできません", gate: .ungated)
    static let postNotFoundTitle = CommunityDraftText(text: "この投稿は表示できません", gate: .c14)
    static let backToFeed = CommunityDraftText(text: "戻る", gate: .ungated)

    // MARK: 投稿作成の入口(s1_01 の下部バー。予想の語は除いた)

    static let composeBarTitle = CommunityDraftText(text: "分析を投稿する", gate: .ungated)
    static let composeBarSubtitle = CommunityDraftText(text: "あなたの見通しをみんなにシェアしよう", gate: .ungated)

    // MARK: 枠(s1_15・s1_38)。本文・投稿者・理由は出さない

    static let frameUnderReview = CommunityDraftText(text: "この投稿は確認中のため表示を制限しています", gate: .c14)
    static let frameDeleted = CommunityDraftText(text: "この投稿は削除されました", gate: .c14)
    static let commentFrameDeleted = CommunityDraftText(text: "このコメントは削除されました", gate: .c14)

    // MARK: コメントの削除(s1_37・s1_38)。見本の確認文は【仮・法務確認中】

    static let commentDeleteBodyIrreversible = CommunityDraftText(text: "削除すると元に戻せません。", gate: .c14)
    static let commentDeleteBodyOthers = CommunityDraftText(text: "他の人には「削除されました」と表示されます。", gate: .c14)
    static let commentDeleted = CommunityDraftText(text: "コメントを削除しました", gate: .ungated)
    static let cancel = CommunityDraftText(text: "キャンセル", gate: .ungated)

    // MARK: 公式アンケート(s1_09)。見本の 6 状態の文字

    static let pollHeader = CommunityDraftText(text: "公式アンケート", gate: .ungated)
    static let pollCallout = CommunityDraftText(text: "みんなで投票しよう!", gate: .ungated)
    static let pollClosedCallout = CommunityDraftText(text: "終了しました", gate: .ungated)
    static let pollResultsAfterVote = CommunityDraftText(text: "結果は投票後", gate: .ungated)
    static let pollFinalResults = CommunityDraftText(text: "最終結果", gate: .ungated)
    static let pollVoteClosedButton = CommunityDraftText(text: "受付終了", gate: .ungated)
    static let pollEmptyTitle = CommunityDraftText(text: "現在、実施中のアンケートはありません", gate: .ungated)
    static let pollEmptyMessage = CommunityDraftText(text: "新しいアンケートが始まると、ここに表示されます", gate: .ungated)
    static let pollLoading = CommunityDraftText(text: "読み込み中…", gate: .ungated)
    static let pollErrorTitle = CommunityDraftText(text: "読み込めませんでした", gate: .ungated)
    static let pollErrorMessage = CommunityDraftText(text: "通信の状態をご確認のうえ、もう一度お試しください", gate: .ungated)

    /// 「あなたの回答: 利下げ」(s1_09 の 2。投票済み)。
    static func pollMyAnswer(_ label: String) -> String {
        "あなたの回答: \(label)"
    }

    /// 「12,458人が投票」(s1_09 の 2・3)。
    static func pollVoterCount(_ groupedCount: String) -> String {
        "\(groupedCount)人が投票"
    }

    // MARK: VoiceOver(最小限。設計資料にラベルの規則は無い=【仮】)

    /// 「コメント (48)」。
    static func commentsHeadingWithCount(_ count: Int) -> String {
        "\(commentsHeading.text) (\(count))"
    }

    static func sortTitle(_ sort: CommunityCommentSort) -> String {
        switch sort {
        case .latest: return commentSortLatestTitle.text
        case .popular: return commentSortPopularTitle.text
        }
    }

    static func sortChoice(_ sort: CommunityCommentSort) -> String {
        switch sort {
        case .latest: return commentSortLatest.text
        case .popular: return commentSortPopular.text
        }
    }

    static func a11yLikeButton(liked: Bool) -> String {
        liked ? CommunityReactionText.unlike.text : CommunityReactionText.like.text
    }

    static func a11yCount(_ label: String, _ count: Int) -> String {
        "\(label) \(count)件"
    }

    static func a11yClearChip(_ label: String) -> String {
        "\(label)の絞り込みを解除"
    }

    static func a11yAuthorLine(author: String, time: String) -> String {
        "\(author)、\(time)"
    }

    static let a11yComposeDisabled = CommunityDraftText(text: "投稿ボタン(現在は使えません)", gate: .ungated)
    static let a11yComposeButton = CommunityDraftText(text: "投稿を作成する", gate: .ungated)
    static let a11yLoading = CommunityDraftText(text: "読み込み中", gate: .ungated)
    static let a11yPollOptionHint = CommunityDraftText(text: "選択して投票する", gate: .ungated)

    static let all: [CommunityDraftText] = [
        pillNew, pillPair, pillEvent, clearCondition, pairSheetTitle, eventSheetTitle, allPairs, allEvents,
        applyFilter, filterOptionsEmpty,
        seeMore, seeLess, seeDetail, edited, menuTitle, menuEdit, menuEditExpired, menuDelete, detailTitle, commentsHeading, focusPriceBand, likeButton, likedButton, commentReply, commentSortLatest, commentSortPopular,
        commentSortLatestTitle, commentSortPopularTitle, replyingTo, commentCountLabel, savedLabel,
        accessDeniedTitle, postNotFoundTitle, backToFeed,
        composeBarTitle, composeBarSubtitle,
        frameUnderReview, frameDeleted, commentFrameDeleted,
        commentDeleteBodyIrreversible, commentDeleteBodyOthers, commentDeleted, cancel,
        pollHeader, pollCallout, pollClosedCallout, pollResultsAfterVote, pollFinalResults, pollVoteClosedButton,
        pollEmptyTitle, pollEmptyMessage, pollLoading, pollErrorTitle, pollErrorMessage,
        a11yComposeDisabled, a11yComposeButton, a11yLoading, a11yPollOptionHint
    ]
}
