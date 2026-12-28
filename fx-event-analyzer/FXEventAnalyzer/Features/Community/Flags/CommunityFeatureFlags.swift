import SwiftUI

/// 『みんなの分析』の機能フラグ(端末側の設定)。予想(prediction)と投票(poll)は別々のフラグ。
/// backend が GET /community/me/access の `features` で返す値を `resolve` で解決し、View へ環境値(`communityFeatureFlags`)で注入する。
/// 安全側の設計(`resolve`): 取得できない・キーが無いときは 予想 OFF・退会の入口 OFF。投票は「最後に取得できた値(端末に保存)」、
/// 一度も取得できていなければ既定(ON)。詳細は feature_flags_design_2026-12-14.txt。
struct CommunityFeatureFlags: Equatable {
    var predictionsEnabled: Bool
    var pollsEnabled: Bool
    /// マイメニューに退会の入口の行を出すか(既定 OFF = 行ごと隠す)。DELETE /account はここでは配線しない。
    var showsWithdrawalEntry: Bool
    /// フォローのボタンと「フォロー中」の切り替えを出すか(既定 OFF。古い backend は follow_enabled が無く、フォローの API も無いため)。
    var followEnabled: Bool
    /// 「おすすめ」の切り替えを出すか(既定 OFF。同じ理由)。
    var recommendedEnabled: Bool
    /// コメントのいいね・人気順を出すか(既定 OFF。古い backend は comment_likes_enabled が無く、いいねの API も無いため)。
    var commentLikesEnabled: Bool

    init(
        predictionsEnabled: Bool = false,
        pollsEnabled: Bool = true,
        showsWithdrawalEntry: Bool = false,
        followEnabled: Bool = false,
        recommendedEnabled: Bool = false,
        commentLikesEnabled: Bool = false
    ) {
        self.predictionsEnabled = predictionsEnabled
        self.pollsEnabled = pollsEnabled
        self.showsWithdrawalEntry = showsWithdrawalEntry
        self.followEnabled = followEnabled
        self.recommendedEnabled = recommendedEnabled
        self.commentLikesEnabled = commentLikesEnabled
    }

    /// 既定: 予想 OFF・投票 ON。
    static let `default` = CommunityFeatureFlags()

    /// backend の応答(`features`)から解決する。`payload` が nil(取得失敗・古い backend)のときは安全側:
    /// 予想 OFF・退会の入口 OFF・投票は `cachedPolls`(最後に取得できた値)、無ければ既定の ON。
    /// 予想・退会の入口は、前回 ON でも失敗時は引き継がない(OFF が安全)。
    static func resolve(payload: CommunityFeaturesPayload?, cachedPolls: Bool?) -> CommunityFeatureFlags {
        let defaults = CommunityFeatureFlags.default
        return CommunityFeatureFlags(
            predictionsEnabled: payload?.predictionsEnabled ?? defaults.predictionsEnabled,
            pollsEnabled: payload?.pollsEnabled ?? cachedPolls ?? defaults.pollsEnabled,
            showsWithdrawalEntry: payload?.withdrawalEntryEnabled ?? defaults.showsWithdrawalEntry,
            followEnabled: payload?.followEnabled ?? defaults.followEnabled,
            recommendedEnabled: payload?.recommendedEnabled ?? defaults.recommendedEnabled,
            commentLikesEnabled: payload?.commentLikesEnabled ?? defaults.commentLikesEnabled
        )
    }

    /// フィルタ行の「予想・投票」ピルの題名。両方 OFF のとき nil(ピルごと隠す)。
    var pollPillTitle: String? {
        if predictionsEnabled && pollsEnabled { return CommunityFlagText.pillPredictionAndPoll.text }
        if pollsEnabled { return CommunityFlagText.pillPoll.text }
        if predictionsEnabled { return CommunityFlagText.pillPrediction.text }
        return nil
    }

    /// 「新着」の中の切り替え(おすすめ / フォロー中)に出す選択肢。どちらも OFF のとき空 = 切り替えの行ごと出さない。
    var feedKindChoices: [CommunityFeedKind] {
        var choices: [CommunityFeedKind] = []
        if recommendedEnabled || followEnabled { choices.append(.latest) }
        if recommendedEnabled { choices.append(.recommended) }
        if followEnabled { choices.append(.following) }
        return choices
    }

    /// 投稿作成で予想の入力欄を出すか。
    var showsPredictionInput: Bool { predictionsEnabled }

    /// カードに予想のタグを出すか。
    var showsPredictionTag: Bool { predictionsEnabled }
}

/// フィルタ行の「予想・投票」ピルの振る舞い(純粋なロジック。View の状態 `pollsOnly` = 投票だけを見せる表示)。
/// - 予想 ON: 押すと kind=prediction で絞る。選択中は filter.kind == .prediction。
/// - 予想 OFF・投票 ON: 押すと投票だけの表示(`pollsOnly`)。フィードの一覧は隠す。
extension CommunityFeatureFlags {
    func isPollPillSelected(filter: CommunityFeedFilter, pollsOnly: Bool) -> Bool {
        guard pollPillTitle != nil else { return false }
        if predictionsEnabled { return filter.kind == .prediction }
        return pollsOnly
    }

    /// 「新着」の選択状態(通貨ペア・イベントが無く、予想・投票のピルも選ばれていない)。
    func isNewPillSelected(filter: CommunityFeedFilter, pollsOnly: Bool) -> Bool {
        filter.fxPairId == nil && filter.eventId == nil
            && !isPollPillSelected(filter: filter, pollsOnly: pollsOnly)
    }

    /// ピルを押したときの絞り込み(通貨ペア・イベントは外す)。
    func filterAfterPollPill(from filter: CommunityFeedFilter) -> CommunityFeedFilter {
        CommunityFeedFilter(fxPairId: nil, eventId: nil, kind: predictionsEnabled ? .prediction : nil)
    }

    /// ピルを押したときの `pollsOnly`(予想 ON のときは使わない)。
    var pollsOnlyAfterPollPill: Bool { !predictionsEnabled && pollsEnabled }

    /// 公式アンケートの帯を出すか(投票 ON、かつ通貨ペア・イベントで絞っていないとき)。
    func showsPollSection(filter: CommunityFeedFilter) -> Bool {
        pollsEnabled && filter.fxPairId == nil && filter.eventId == nil
    }

    /// フィードの一覧(投稿カード)を出すか。投票だけの表示では隠す。
    func showsFeedList(pollsOnly: Bool) -> Bool {
        !(pollsOnly && !predictionsEnabled)
    }
}

/// フラグに関わる文言(【仮】)。
enum CommunityFlagText {
    static let pillPredictionAndPoll = CommunityDraftText(text: "予想・投票", gate: .ungated)
    static let pillPoll = CommunityDraftText(text: "投票", gate: .ungated)
    static let pillPrediction = CommunityDraftText(text: "予想", gate: .ungated)
    static let predictionUp = CommunityDraftText(text: "予想: 上昇", gate: .ungated)
    static let predictionDown = CommunityDraftText(text: "予想: 下落", gate: .ungated)
    static let predictionOther = CommunityDraftText(text: "予想", gate: .ungated)

    /// カードのタグ(見本 s1_01 の「↗ 上昇予想」「↘ 下落予想」)。フラグ OFF・予想なしは nil。方向が上昇・下落以外なら nil
    /// (矢印を決められないため。その場合は `predictionTag` の文字のタグを使う)。
    static func predictionChip(for prediction: CommunityPostPrediction?, flags: CommunityFeatureFlags) -> CommunityPredictionChip? {
        guard flags.showsPredictionTag, let prediction else { return nil }
        switch prediction.direction {
        case "UP": return CommunityPredictionChip(direction: .up, label: "上昇予想")
        case "DOWN": return CommunityPredictionChip(direction: .down, label: "下落予想")
        default: return nil
        }
    }

    /// 予想のタグの文字。フラグ OFF・予想なしは nil(カードに出さない)。
    static func predictionTag(for prediction: CommunityPostPrediction?, flags: CommunityFeatureFlags) -> String? {
        guard flags.showsPredictionTag, let prediction else { return nil }
        let base: String
        switch prediction.direction {
        case "UP": base = predictionUp.text
        case "DOWN": base = predictionDown.text
        default: base = predictionOther.text
        }
        if prediction.windowMinutes > 0 {
            return base + "(\(prediction.windowMinutes)分)"
        }
        return base
    }
}

private struct CommunityFeatureFlagsKey: EnvironmentKey {
    static let defaultValue = CommunityFeatureFlags.default
}

extension EnvironmentValues {
    var communityFeatureFlags: CommunityFeatureFlags {
        get { self[CommunityFeatureFlagsKey.self] }
        set { self[CommunityFeatureFlagsKey.self] = newValue }
    }
}

/// 最後に取得できた「投票」フラグの保存(UserDefaults。注入できる)。予想・退会の入口は保存しない(失敗時は常に OFF)。
struct CommunityFeatureFlagsCache {
    static let pollsKey = "community.features.pollsEnabled"
    var defaults: UserDefaults = .standard

    var cachedPolls: Bool? {
        defaults.object(forKey: Self.pollsKey) as? Bool
    }

    func storePolls(_ value: Bool) {
        defaults.set(value, forKey: Self.pollsKey)
    }
}

/// 予想のタグの方向(矢印の向きと色を決める)。
enum CommunityPredictionDirection: Equatable {
    case up
    case down
}

/// 予想のタグの表示内容(矢印つき)。
struct CommunityPredictionChip: Equatable {
    let direction: CommunityPredictionDirection
    let label: String
}
