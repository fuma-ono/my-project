import Foundation

/// 『みんなの分析』I3 アンケートの文言テーブル。全て【仮】(ゲートと `CommunityDraftText` は I4 の方式。
/// `CommunityModerationText.swift` で定義)。ViewModel は失敗の種類(enum)だけを返し、文言はここで引く。
/// 規則: 「準備中」「近日公開」など予告・待機の語は使わない。
/// ゲート: 投票に規約同意を求めるか(暫定案 A)は法務の回答待ちのため、同意に触れる文言はここに置かない。
enum CommunityPollText {
    static let title = CommunityDraftText(text: "アンケート", gate: .ungated)
    static let segmentOpen = CommunityDraftText(text: "受付中", gate: .ungated)
    static let segmentClosed = CommunityDraftText(text: "締切済み", gate: .ungated)
    static let emptyOpenTitle = CommunityDraftText(text: "受付中のアンケートはありません", gate: .ungated)
    static let emptyClosedTitle = CommunityDraftText(text: "締切済みのアンケートはありません", gate: .ungated)
    static let vote = CommunityDraftText(text: "投票する", gate: .ungated)
    static let voting = CommunityDraftText(text: "送信しています...", gate: .ungated)
    static let voted = CommunityDraftText(text: "投票済み", gate: .ungated)
    static let closedBadge = CommunityDraftText(text: "締切", gate: .ungated)
    static let myChoice = CommunityDraftText(text: "あなたの選択", gate: .ungated)
    static let resultsAfterVote = CommunityDraftText(text: "投票すると結果が表示されます。", gate: .ungated)
    static let smallSample = CommunityDraftText(text: "投票数が少ないため、割合は表示していません。", gate: .ungated)
    static let alreadyVoted = CommunityDraftText(text: "このアンケートにはすでに投票しています", gate: .ungated)
    static let pollClosed = CommunityDraftText(text: "このアンケートは締め切られました", gate: .ungated)
    static let retry = CommunityDraftText(text: "再試行", gate: .ungated)

    /// 失敗の分類 → 画面に出す一文。重複・締切以外は I4 の失敗の文言に委ねる(理由の詳細は出さない)。
    static func message(for failure: CommunityPollFailure) -> CommunityDraftText {
        switch failure {
        case .alreadyVoted: return alreadyVoted
        case .pollClosed: return pollClosed
        case .general(let general): return CommunityModerationText.message(for: general)
        }
    }

    /// 票数の表示(「12票」)。
    static func voteCount(_ votes: Int) -> String {
        "\(votes)票"
    }

    /// 割合の表示(「72.7%」)。小標本(percentage が nil)は nil を返し、票数だけを出す。
    static func percentage(_ value: Double?) -> String? {
        guard let value else { return nil }
        return String(format: "%.1f%%", value)
    }

    static let all: [CommunityDraftText] = [
        title, segmentOpen, segmentClosed, emptyOpenTitle, emptyClosedTitle, vote, voting, voted, closedBadge,
        myChoice, resultsAfterVote, smallSample, alreadyVoted, pollClosed, retry
    ]
}
