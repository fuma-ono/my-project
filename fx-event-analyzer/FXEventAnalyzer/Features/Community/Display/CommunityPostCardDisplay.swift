import Foundation

/// 枠だけで出す投稿の種類(stages_v7 s1_15。本文・投稿者・理由は出さない)。
enum CommunityPostFrameKind: Equatable {
    /// 非表示(MODERATED。または不明な状態)。「この投稿は表示できません」。
    case unavailable
    /// 確認中のため表示を制限(UNDER_REVIEW)。
    case underReview
    /// 投稿者が削除(DELETED_BY_AUTHOR)。
    case deleted

    static func kind(for state: CommunityPostState) -> CommunityPostFrameKind? {
        switch state {
        case .published, .held:
            return nil
        case .moderated, .unknown:
            return .unavailable
        case .underReview:
            return .underReview
        case .deletedByAuthor:
            return .deleted
        }
    }

    var text: CommunityDraftText {
        switch self {
        case .unavailable: return CommunityFeedText.frameNotice
        case .underReview: return CommunityViewText.frameUnderReview
        case .deleted: return CommunityViewText.frameDeleted
        }
    }
}

/// 投稿カード・詳細の表示用の値(純粋なロジック。View ではない)。
/// - 件数は素の数字(桁区切りなし・短縮なし。見本のとおり)。nil は 0 件として出す。
/// - 『N件』は出さない(総数を返す API が無い。gap 文書 C6)。
/// - アバターは頭文字の丸(画像項目が API に無い。gap 文書 C7・E-1(9))。
/// - 予想(prediction)のタグは機能フラグ(`CommunityFeatureFlags.predictionsEnabled`。既定 OFF)が ON のときだけ作る。OFF では nil。
struct CommunityPostCardDisplay: Equatable {
    let id: String
    /// nil = 本文のあるカード。値があれば枠だけ。
    let frame: CommunityPostFrameKind?
    /// 自分の確認中(HELD)の投稿。本文は出し、確認中の印を添える。
    let isOwnHeld: Bool
    let authorName: String
    let avatarInitial: String
    let timeText: String
    let isEdited: Bool
    let pairText: String?
    let eventText: String?
    let title: String?
    let body: String?
    /// 本文が長く、カードでは 2 行に省略して「もっと見る」を出すか。
    let isBodyCollapsible: Bool
    let likeCount: Int
    let commentCount: Int
    let saveCount: Int
    /// 予想のタグの文字(フラグ OFF・予想なしは nil)。
    let predictionText: String?
    /// 予想のタグ(矢印つき。上昇・下落のときだけ。それ以外は `predictionText` の文字のタグ)。
    let predictionChip: CommunityPredictionChip?

    /// 本文を省略する目安の文字数(見本の 1 行はおよそ 22 文字で 2 行 = 44 文字)。【仮】
    static let collapsedBodyCharacterLimit = 44

    init(
        post: CommunityPost,
        now: Date,
        timeZone: TimeZone,
        dateFormat: String = "YYYY/MM/DD",
        timeFormat: String = "24H",
        flags: CommunityFeatureFlags = .default
    ) {
        id = post.id
        frame = CommunityPostFrameKind.kind(for: post.state)
        isOwnHeld = post.state == .held && post.isOwn
        let name = post.author?.displayName ?? ""
        authorName = name
        avatarInitial = Self.initial(of: name)
        timeText = CommunityDisplayDate.relative(
            post.createdAt, now: now, timeZone: timeZone, dateFormat: dateFormat, timeFormat: timeFormat
        )
        isEdited = post.editedAt != nil
        pairText = post.fxPair.map { Self.pairLabel($0.symbol) }
        eventText = post.event?.name
        title = post.title
        body = post.body
        isBodyCollapsible = Self.isCollapsible(post.body)
        likeCount = max(0, post.likeCount ?? 0)
        commentCount = max(0, post.commentCount ?? 0)
        saveCount = max(0, post.saveCount ?? 0)
        predictionText = CommunityFlagText.predictionTag(for: post.prediction, flags: flags)
        predictionChip = CommunityFlagText.predictionChip(for: post.prediction, flags: flags)
    }

    /// 通貨ペアの表示。「USDJPY」(英字 6 文字)は見本どおり「USD/JPY」にする。すでに区切りがあれば、そのまま。
    static func pairLabel(_ symbol: String) -> String {
        guard symbol.count == 6, symbol.allSatisfy({ $0.isASCII && $0.isLetter }) else { return symbol }
        return String(symbol.prefix(3)) + "/" + String(symbol.suffix(3))
    }

    /// 頭文字(先頭の 1 文字)。空なら「?」。
    static func initial(of name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    /// 本文を省略して「もっと見る」を出すか(長い、または改行が多い)。
    static func isCollapsible(_ body: String?) -> Bool {
        guard let body else { return false }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false).count
        return trimmed.unicodeScalars.count > collapsedBodyCharacterLimit || lines > 2
    }
}

/// フィルタ行(新着 / 通貨ペア別 / イベント別)の選択状態と条件チップ(stages_v7 s1_01・s1_03)。
/// 予想・投票の区分は第 1 版が OFF のため持たない。
struct CommunityFilterRowDisplay: Equatable {
    let isNewSelected: Bool
    let isPairSelected: Bool
    let isEventSelected: Bool

    init(filter: CommunityFeedFilter) {
        isPairSelected = filter.fxPairId != nil
        isEventSelected = filter.eventId != nil
        isNewSelected = filter.fxPairId == nil && filter.eventId == nil
    }

    /// 「新着」を押したときの絞り込み(通貨ペア・イベントを外す。kind は触らない)。
    static func clearedFilter(from filter: CommunityFeedFilter) -> CommunityFeedFilter {
        CommunityFeedFilter(fxPairId: nil, eventId: nil, kind: filter.kind)
    }

    /// 条件チップの × で通貨ペアだけを外した絞り込み。
    static func removingPair(from filter: CommunityFeedFilter) -> CommunityFeedFilter {
        CommunityFeedFilter(fxPairId: nil, eventId: filter.eventId, kind: filter.kind)
    }

    /// 条件チップの × でイベントだけを外した絞り込み。
    static func removingEvent(from filter: CommunityFeedFilter) -> CommunityFeedFilter {
        CommunityFeedFilter(fxPairId: filter.fxPairId, eventId: nil, kind: filter.kind)
    }
}

/// イベントの絞り込みシートの日付(「2030/01/10」)。API の date は日付だけ("2030-01-08")。
enum CommunityEventFilterDisplay {
    /// 日付文字列(yyyy-MM-dd)→ 表示設定の並びの日付(年つき)。解釈できなければ nil。
    static func dateText(_ raw: String?, dateFormat: String = "YYYY/MM/DD") -> String? {
        guard let raw else { return nil }
        let parts = raw.prefix(10).split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(identifier: "UTC") else { return nil }
        calendar.timeZone = utc
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else {
            return nil
        }
        return AppPreferences.format(
            date, pattern: AppPreferences.datePattern(dateFormat, withYear: true), timeZone: utc
        )
    }
}
