import Foundation

/// 『みんなの分析』ランキング・分析履歴・アプリの分析との比較の文言表(【仮】)。文言は View に直書きせずここに集める。
/// オーナー指示(2026-12-28): 予想が OFF の間などは、偽の数値を出さず、正直に「準備中」と出す(他の community 画面の「準備中は使わない」規則の例外)。
/// アプリの分析は「アプリの分析」と呼ぶ(ルールベース。AI ではない)。売買の推奨はしない。
enum CommunityRankingText {
    // MARK: 画面の題名・入口
    static let rankingTitle = CommunityDraftText(text: "ランキング", gate: .ungated)
    static let historyTitle = CommunityDraftText(text: "分析履歴", gate: .ungated)
    static let profileTitle = CommunityDraftText(text: "ユーザーの分析", gate: .ungated)
    static let comparisonTitle = CommunityDraftText(text: "アプリの分析と比較", gate: .ungated)
    static let comparisonEntry = CommunityDraftText(text: "アプリの分析と比べる", gate: .ungated)

    // MARK: ランキングの種類
    static let typePopularity = CommunityDraftText(text: "人気", gate: .ungated)
    static let typeStreak = CommunityDraftText(text: "継続投稿", gate: .ungated)
    static let typeAccuracy = CommunityDraftText(text: "分析精度", gate: .ungated)

    static func typeTitle(_ type: CommunityRankingType) -> CommunityDraftText {
        switch type {
        case .popularity: return typePopularity
        case .streak: return typeStreak
        case .accuracy: return typeAccuracy
        }
    }

    // MARK: 状態
    static let preparingTitle = CommunityDraftText(text: "準備中です", gate: .ungated)
    static let preparingFeatureOff = CommunityDraftText(text: "この機能は現在お使いいただけません。", gate: .ungated)
    static let preparingPredictionsOff = CommunityDraftText(text: "予想の機能が始まると、分析精度のランキングが表示されます。", gate: .ungated)
    static let preparingGradingOff = CommunityDraftText(text: "答え合わせが始まると、分析精度のランキングが表示されます。", gate: .ungated)
    static let preparingDataNotReady = CommunityDraftText(text: "データの準備ができていません。しばらくしてからお試しください。", gate: .ungated)
    static let preparingPriceData = CommunityDraftText(text: "価格データの準備ができるまで、アプリの分析は表示できません。", gate: .ungated)
    static let emptyTitle = CommunityDraftText(text: "まだランキングがありません", gate: .ungated)
    static let emptyPopularity = CommunityDraftText(text: "投稿といいねが集まると、ここに表示されます。", gate: .ungated)
    static let emptyStreak = CommunityDraftText(text: "毎週投稿を続けるユーザーがここに表示されます。", gate: .ungated)
    static let emptyAccuracy = CommunityDraftText(text: "判定済みの予想が集まると、ここに表示されます。", gate: .ungated)
    static let followerPreparing = CommunityDraftText(text: "フォロワー数は準備中のため、いいねだけで集計しています。", gate: .ungated)
    static let me = CommunityDraftText(text: "あなた", gate: .ungated)

    static func preparingMessage(reason: String?) -> CommunityDraftText {
        switch reason {
        case "PREDICTIONS_OFF": return preparingPredictionsOff
        case "GRADING_OFF": return preparingGradingOff
        case "DATA_NOT_READY": return preparingDataNotReady
        case "PRICE_DATA_NOT_READY": return preparingPriceData
        default: return preparingFeatureOff
        }
    }

    static func emptyMessage(type: CommunityRankingType) -> CommunityDraftText {
        switch type {
        case .popularity: return emptyPopularity
        case .streak: return emptyStreak
        case .accuracy: return emptyAccuracy
        }
    }

    // MARK: 指標
    static func popularityLine(_ metrics: CommunityRankingMetrics) -> String {
        "スコア \(metrics.score ?? 0)(いいね \(metrics.likeTotal ?? 0)・フォロワー \(metrics.followerCount ?? 0))"
    }

    /// ランキングの行の「いいね 342・フォロワー 0」。
    static func popularityShortLine(_ metrics: CommunityRankingMetrics) -> String {
        "いいね \(metrics.likeTotal ?? 0)・フォロワー \(metrics.followerCount ?? 0)"
    }

    /// カード用の 1 行(水色)。人気は「いいね 2,842 ・ フォロワー 0」。数の意味は一覧の詳しい行と同じ。
    static func cardMetricLine(type: CommunityRankingType, metrics: CommunityRankingMetrics) -> String {
        switch type {
        case .popularity:
            return "いいね \(grouped(metrics.likeTotal ?? 0)) ・ フォロワー \(grouped(metrics.followerCount ?? 0))"
        case .streak:
            return "連続 \(metrics.currentStreak ?? 0)週 ・ 最長 \(metrics.longestStreak ?? 0)週"
        case .accuracy:
            let rate = metrics.hitRate.map { CommunityRankingDisplay.percent($0) } ?? "-"
            return "的中率 \(rate) ・ 判定 \(grouped(metrics.graded ?? 0))件"
        }
    }

    static func grouped(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }

    static func streakLine(_ metrics: CommunityRankingMetrics) -> String {
        "\(metrics.currentStreak ?? 0)週連続(最長 \(metrics.longestStreak ?? 0)週・投稿した週 \(metrics.activeWeeks ?? 0))"
    }

    static func accuracyLine(_ metrics: CommunityRankingMetrics) -> String {
        let rate = metrics.hitRate.map { CommunityRankingDisplay.percent($0) } ?? "-"
        return "的中率 \(rate)(判定 \(metrics.graded ?? 0)件)"
    }

    static func metricLine(type: CommunityRankingType, metrics: CommunityRankingMetrics) -> String {
        switch type {
        case .popularity: return popularityLine(metrics)
        case .streak: return streakLine(metrics)
        case .accuracy: return accuracyLine(metrics)
        }
    }

    // MARK: プロフィール
    static let strengthPairs = CommunityDraftText(text: "得意な通貨ペア", gate: .ungated)
    static let strengthEvents = CommunityDraftText(text: "得意なイベント", gate: .ungated)
    static let strengthNone = CommunityDraftText(text: "まだ集計できる投稿がありません", gate: .ungated)
    static let statsTitle = CommunityDraftText(text: "投稿の状況", gate: .ungated)
    static let accuracyTitle = CommunityDraftText(text: "分析精度(的中率)", gate: .ungated)
    static let accuracyInsufficient = CommunityDraftText(text: "判定済みの予想が少ないため、的中率はまだ表示しません。", gate: .ungated)

    static func strengthLine(_ item: CommunityStrengthItem) -> String {
        "\(item.label)(投稿 \(item.postCount)件)"
    }

    static func postCountLine(_ stats: CommunityAuthorStats) -> String {
        var line = "投稿 \(stats.postCount)件"
        if let followers = stats.followerCount {
            line += "・フォロワー \(followers)"
        }
        return line
    }

    static func accuracySummaryLine(_ summary: CommunityAccuracySummary) -> String {
        let rate = summary.hitRate.map { CommunityRankingDisplay.percent($0) } ?? "-"
        return "的中率 \(rate)(的中 \(summary.hits)・外れ \(summary.misses)・変化なし \(summary.draws))"
    }

    // MARK: 答え合わせ
    static let resultHit = CommunityDraftText(text: "的中", gate: .ungated)
    static let resultMiss = CommunityDraftText(text: "外れ", gate: .ungated)
    static let resultDraw = CommunityDraftText(text: "変化なし", gate: .ungated)
    static let resultPending = CommunityDraftText(text: "結果待ち", gate: .ungated)
    static let resultUnavailable = CommunityDraftText(text: "判定できません(価格データ準備中)", gate: .ungated)
    static let resultPreparing = CommunityDraftText(text: "答え合わせは準備中です", gate: .ungated)
    static let historyEmptyTitle = CommunityDraftText(text: "予想の履歴がありません", gate: .ungated)
    static let historyEmptyMessage = CommunityDraftText(text: "予想を投稿すると、投稿時点の予想と答え合わせがここに残ります。", gate: .ungated)
    static let historyNote = CommunityDraftText(text: "投稿時点の予想は書き換えられません。結果は発表後の値動きの記録から判定します。", gate: .ungated)

    // MARK: 比較
    static let compareUser = CommunityDraftText(text: "あなたの分析", gate: .ungated)
    static let compareUserOther = CommunityDraftText(text: "投稿者の分析", gate: .ungated)
    static let compareApp = CommunityDraftText(text: "アプリの分析", gate: .ungated)
    static let compareMatch = CommunityDraftText(text: "一致", gate: .ungated)
    static let compareDiffer = CommunityDraftText(text: "異なる", gate: .ungated)
    static let compareUnknown = CommunityDraftText(text: "判断できません", gate: .ungated)
    static let compareGrounds = CommunityDraftText(text: "根拠", gate: .ungated)
    static let comparePoints = CommunityDraftText(text: "一致する部分・異なる部分", gate: .ungated)
    static let compareResult = CommunityDraftText(text: "答え合わせ", gate: .ungated)
    static let compareNoOutlook = CommunityDraftText(text: "この投稿には見通し(上昇・下落の予想)が設定されていないため、比較できません。", gate: .ungated)
    static let compareNotAI = CommunityDraftText(text: "アプリの分析は、過去の発表後の値動きを数えたルールベースの分析です。AIではありません。売買の推奨ではありません。", gate: .ungated)

    static func agreementTitle(_ agreement: String?) -> CommunityDraftText {
        switch agreement {
        case "MATCH": return compareMatch
        case "DIFFER": return compareDiffer
        default: return compareUnknown
        }
    }

    static func appStatusNote(_ status: String) -> String? {
        switch status {
        case "MIXED": return "過去の値動きが上下に分かれているため、アプリは方向を示していません。"
        case "INSUFFICIENT": return "過去の発表の数が少ないため、アプリは方向を示していません。"
        default: return nil
        }
    }

    static func sampleLine(_ app: CommunityComparisonApp) -> String {
        "\(app.windowMinutes)分後: 上昇\(app.up)回・下落\(app.down)回・変化なし\(app.flat)回(直近\(app.samples)回)"
    }

    static let all: [CommunityDraftText] = [
        rankingTitle, historyTitle, profileTitle, comparisonTitle, comparisonEntry,
        typePopularity, typeStreak, typeAccuracy,
        preparingTitle, preparingFeatureOff, preparingPredictionsOff, preparingGradingOff, preparingDataNotReady,
        preparingPriceData, emptyTitle, emptyPopularity, emptyStreak, emptyAccuracy, followerPreparing, me,
        strengthPairs, strengthEvents, strengthNone, statsTitle, accuracyTitle, accuracyInsufficient,
        resultHit, resultMiss, resultDraw, resultPending, resultUnavailable, resultPreparing,
        historyEmptyTitle, historyEmptyMessage, historyNote,
        compareUser, compareUserOther, compareApp, compareMatch, compareDiffer, compareUnknown, compareGrounds,
        comparePoints, compareResult, compareNoOutlook, compareNotAI
    ]
}

/// 表示用の小さな純粋ロジック(View ではない)。
enum CommunityRankingDisplay {
    /// 結果の区分。
    enum ResultKind: Equatable {
        case hit
        case miss
        case draw
        case pending
        case unavailable
        case preparing
        case unknown
    }

    static func resultKind(_ status: String) -> ResultKind {
        switch status {
        case "HIT": return .hit
        case "MISS": return .miss
        case "DRAW": return .draw
        case "PENDING": return .pending
        case "UNAVAILABLE": return .unavailable
        case "PREPARING": return .preparing
        default: return .unknown
        }
    }

    /// 結果の文言。サーバーが message を返したもの(判定できません…)はそのまま使う。
    static func resultLabel(_ result: CommunityResultBlock) -> String {
        switch resultKind(result.status) {
        case .hit: return CommunityRankingText.resultHit.text
        case .miss: return CommunityRankingText.resultMiss.text
        case .draw: return CommunityRankingText.resultDraw.text
        case .pending: return CommunityRankingText.resultPending.text
        case .unavailable: return result.message ?? CommunityRankingText.resultUnavailable.text
        case .preparing: return result.message ?? CommunityRankingText.resultPreparing.text
        case .unknown: return result.message ?? CommunityRankingText.resultPending.text
        }
    }

    /// 的中率(%)。整数なら「80%」、小数があれば「83.3%」。
    static func percent(_ value: Double) -> String {
        if value == value.rounded() {
            return "\(Int(value))%"
        }
        return String(format: "%.1f%%", value)
    }

    /// 通貨ペア・イベント・発表時刻をまとめた 1 行(無い項目は省く)。
    static func headline(pair: String?, event: String?) -> String {
        [pair, event].compactMap { $0 }.joined(separator: "・")
    }

    /// 日時(「12/05 22:30」。日本時間)。
    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.dateFormat = "M/d H:mm"
        return formatter.string(from: date)
    }
}
