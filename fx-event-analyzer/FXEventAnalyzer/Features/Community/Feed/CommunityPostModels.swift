import Foundation

// 『みんなの分析』I1(フィード・投稿)の DTO。
// 形の根拠(統合ブランチ f332ff53 の backend を読み取りで確認):
//   - 投稿 1 件: domain/communityPosts.ts の toCommunityPostItem(公開・確認中は全項目、非表示・削除済みなどは枠 = id・state・created_at だけ)
//   - 一覧: routes/communityPosts.ts の GET /community/posts → { items, next_cursor }
//   - 作成・編集の本文: schemas/communityPosts.ts の createPostBodySchema・editPostBodySchema(strict。未知のキーは 422)
//   - 絞り込み: routes/communityFilters.ts(pairs / events / predictable-events)
//   - 実応答の例: ios_api_contract_samples.txt(No.29・34・37〜40)
// 注意: 応答にあるのは liked_by_me / saved_by_me / edited_at / event.release_date で、updated_at・your_reaction は存在しない。
// 実 API との decode は未確認(CI と DEV での確認待ち)のため、画面の最終仕様まで【仮】。
// 予想(prediction)はフラグ OFF のため、受け取るだけ(作成の本文には含めない)。

/// 投稿の種類。知らない値は `.unknown`。
/// 作成の本文では大文字(ANALYSIS / PREDICTION)、一覧の絞り込みのクエリでは小文字(analysis / prediction)と、サーバーの入力の形が違う。
enum CommunityPostKind: String, Codable, Equatable {
    case analysis = "ANALYSIS"
    case prediction = "PREDICTION"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityPostKind(rawValue: raw) ?? .unknown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// GET /community/posts の `kind` クエリの値(listPostsQuerySchema は小文字)。`.unknown` は送らない。
    var queryValue: String? {
        switch self {
        case .analysis: return "analysis"
        case .prediction: return "prediction"
        case .unknown: return nil
        }
    }
}

/// 投稿の表示状態。知らない値は `.unknown`。
enum CommunityPostState: String, Decodable, Equatable {
    case published = "PUBLISHED"
    case held = "HELD"
    case moderated = "MODERATED"
    case underReview = "UNDER_REVIEW"
    case deletedByAuthor = "DELETED_BY_AUTHOR"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityPostState(rawValue: raw) ?? .unknown
    }

    /// 本文を出してよい状態(枠だけの状態は false)。
    var showsBody: Bool {
        self == .published || self == .held
    }
}

struct CommunityPostAuthor: Decodable, Equatable {
    let id: String
    let handle: String?
    let displayName: String
    /// ひとこと(作者の自己紹介。api-design 32.6。無ければ nil)。
    var bio: String? = nil
    /// フォロー機能(COMMUNITY_FOLLOW_ENABLED。20261229000001_community_follows.sql)が ON のときだけ付く。無ければ nil(省略可能として読む)。
    var followerCount: Int? = nil
    var followingCount: Int? = nil
    var followedByMe: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case handle
        case displayName = "display_name"
        case bio
        case followerCount = "follower_count"
        case followingCount = "following_count"
        case followedByMe = "followed_by_me"
    }
}

struct CommunityPostPair: Decodable, Equatable {
    let id: String
    let symbol: String
}

struct CommunityPostEvent: Decodable, Equatable {
    let id: String
    let name: String?
    /// 応答のキーは release_date だが、値は日時(例: 2026-12-05T13:30:00Z)。
    let releaseDate: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case releaseDate = "release_date"
    }
}

/// 予想(フラグ OFF のため受け取るだけ)。"UP" / "DOWN"、status は常に "UNVERIFIED"。値はサーバーのまま。
struct CommunityPostPrediction: Decodable, Equatable {
    let direction: String
    let windowMinutes: Int
    let status: String?

    enum CodingKeys: String, CodingKey {
        case direction
        case windowMinutes = "window_minutes"
        case status
    }
}

/// 添付。フェーズ 1 では常に空配列。画像(チャートのサムネイル)が付く場合のため、画像の場所だけを任意で読む
/// (形が違っても失敗しない。読めない項目は nil)。
struct CommunityPostAttachment: Decodable, Equatable {
    var url: String? = nil
    var thumbnailUrl: String? = nil

    enum CodingKeys: String, CodingKey {
        case url
        case thumbnailUrl = "thumbnail_url"
    }

    init(url: String? = nil, thumbnailUrl: String? = nil) {
        self.url = url
        self.thumbnailUrl = thumbnailUrl
    }

    init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        url = (try? container?.decodeIfPresent(String.self, forKey: .url)) ?? nil
        thumbnailUrl = (try? container?.decodeIfPresent(String.self, forKey: .thumbnailUrl)) ?? nil
    }
}

/// 注目価格帯(`focus_price_band: { low, high }`。10 進数の文字列。古いサーバーには無い)。
struct CommunityPostPriceBand: Decodable, Equatable {
    let low: String
    let high: String

    /// 「149.50 – 150.00」(通貨ペアが分からないときは小数 2 桁以上)。
    var text: String { text(pairSymbol: nil) }

    /// 表示用の文字列。API は末尾の 0 を除いた形("149.5")で返すので、表示では桁をそろえる:
    /// シンボルが JPY で終わるペアは小数 2 桁、それ以外は 4 桁(5 桁の値はそのまま 5 桁)。足りない桁は 0 で埋め、あるものは切り捨てない。
    func text(pairSymbol: String?) -> String {
        let minimum = CommunityPostPriceBand.minimumDecimals(pairSymbol: pairSymbol)
        return "\(CommunityPostPriceBand.format(low, minimumDecimals: minimum)) – \(CommunityPostPriceBand.format(high, minimumDecimals: minimum))"
    }

    static func minimumDecimals(pairSymbol: String?) -> Int {
        guard let pairSymbol else { return 2 }
        return pairSymbol.uppercased().hasSuffix("JPY") ? 2 : 4
    }

    /// 10 進数の文字列の小数部を `minimumDecimals` 桁まで 0 で埋める(数値型を通さないので丸めない)。
    static func format(_ value: String, minimumDecimals: Int) -> String {
        let parts = value.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = parts.first.map(String.init) ?? value
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        if fraction.count < minimumDecimals {
            fraction += String(repeating: "0", count: minimumDecimals - fraction.count)
        }
        return fraction.isEmpty ? integer : "\(integer).\(fraction)"
    }
}

/// 投稿 1 件。枠だけの状態(非表示・削除済みなど)では kind 以降が全て nil。
/// title は予想つき投稿で null のことがある(実応答の例 No.29)。
struct CommunityPost: Decodable, Equatable, Identifiable {
    let id: String
    let state: CommunityPostState
    let kind: CommunityPostKind?
    let title: String?
    let body: String?
    let author: CommunityPostAuthor?
    let isMine: Bool?
    let fxPair: CommunityPostPair?
    let event: CommunityPostEvent?
    let prediction: CommunityPostPrediction?
    let likeCount: Int?
    let commentCount: Int?
    let saveCount: Int?
    let likedByMe: Bool?
    let savedByMe: Bool?
    let createdAt: Date
    let editedAt: Date?
    let attachments: [CommunityPostAttachment]?
    /// 注目価格帯(無ければ詳細に出さない)。
    var focusPriceBand: CommunityPostPriceBand? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case state
        case kind
        case title
        case body
        case author
        case isMine = "is_mine"
        case fxPair = "fx_pair"
        case event
        case prediction
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case saveCount = "save_count"
        case likedByMe = "liked_by_me"
        case savedByMe = "saved_by_me"
        case createdAt = "created_at"
        case editedAt = "edited_at"
        case attachments
        case focusPriceBand = "focus_price_band"
    }

    /// 自分の投稿か(枠では is_mine が無いので false)。
    var isOwn: Bool { isMine == true }
}

/// GET /community/posts の応答: { items, next_cursor }。next_cursor が null なら最後のページ。
/// ブロックした作者の投稿などがサーバー側で除かれると、items が空のまま next_cursor だけが返ることがある。
struct CommunityPostPage: Decodable, Equatable {
    let items: [CommunityPost]
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}

// MARK: - 作成・編集の本文

/// POST /community/posts の本文。予想(prediction)は含めない(フラグ OFF)。
/// kind は省略可(省略 = ANALYSIS)。fx_pair_id・event_id は任意のタグ。nil のキーは送らない(サーバーは strict)。
struct CommunityPostCreateBody: Encodable, Equatable {
    let kind: CommunityPostKind?
    let title: String
    let body: String
    let fxPairId: String?
    let eventId: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case title
        case body
        case fxPairId = "fx_pair_id"
        case eventId = "event_id"
    }
}

/// PATCH /community/posts/:id の本文。変えるのは title・body だけ(どちらか一方は必須)。nil のキーは送らない。
struct CommunityPostEditBody: Encodable, Equatable {
    let title: String?
    let body: String?
}

// MARK: - 絞り込み・選択肢

/// 通貨ペアの絞り込みの 1 件(GET /community/filters/pairs)。
struct CommunityPairFilterItem: Decodable, Equatable, Identifiable {
    let fxPairId: String
    let symbol: String
    let baseCurrency: String?
    let quoteCurrency: String?

    var id: String { fxPairId }

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
        case baseCurrency = "base_currency"
        case quoteCurrency = "quote_currency"
    }
}

struct CommunityPairFilterResponse: Decodable, Equatable {
    let items: [CommunityPairFilterItem]
}

/// 公開中の投稿があるイベント 1 件(GET /community/filters/events?scope=with_posts)。date は日付だけ("2030-01-08")。
struct CommunityEventFilterItem: Decodable, Equatable, Identifiable {
    let eventId: String
    let name: String
    let countryCode: String?
    let currencyCode: String?
    let date: String?
    let postCount: Int?

    var id: String { eventId }

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case name
        case countryCode = "country_code"
        case currencyCode = "currency_code"
        case date
        case postCount = "post_count"
    }
}

struct CommunityEventFilterResponse: Decodable, Equatable {
    let scope: String?
    let items: [CommunityEventFilterItem]
}

/// 予想できるイベントの使えるペア(predictable-events の fx_pairs)。
struct CommunityEventFilterPredictablePair: Decodable, Equatable {
    let fxPairId: String
    let symbol: String

    enum CodingKeys: String, CodingKey {
        case fxPairId = "fx_pair_id"
        case symbol
    }
}

/// 予想を作れるイベント 1 件(GET /community/predictable-events)。フラグ OFF のため画面では使わない(受け取るだけ)。
struct CommunityEventFilterPredictableItem: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let countryCode: String?
    let currencyCode: String?
    let date: String?
    let fxPairs: [CommunityEventFilterPredictablePair]
    let windowMinutes: [Int]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case countryCode = "country_code"
        case currencyCode = "currency_code"
        case date
        case fxPairs = "fx_pairs"
        case windowMinutes = "window_minutes"
    }
}

struct CommunityEventFilterPredictableResponse: Decodable, Equatable {
    let predictionDeadlineMinutes: Int?
    let items: [CommunityEventFilterPredictableItem]

    enum CodingKeys: String, CodingKey {
        case predictionDeadlineMinutes = "prediction_deadline_minutes"
        case items
    }
}

// MARK: - フィードの絞り込み条件

/// 新着の中の並び・範囲(GET /community/posts の `feed`)。新着順(省略時の既定)・おすすめ・フォロー中のユーザー。
/// 画面ではフィルタ行(4 つのピル)には足さず、「新着」の中の小さな切り替えの行で選ぶ。
enum CommunityFeedKind: String, Equatable, CaseIterable {
    case latest
    case recommended
    case following

    /// `feed` クエリの値。新着順(既定)は送らない(古い backend との互換)。
    var queryValue: String? {
        self == .latest ? nil : rawValue
    }
}

/// GET /community/posts の絞り込み(fx_pair_id・event_id・kind・feed)。tab は new だけ(省略時の既定)なので持たない。
struct CommunityFeedFilter: Equatable {
    var fxPairId: String?
    var eventId: String?
    var kind: CommunityPostKind?
    var feed: CommunityFeedKind

    init(fxPairId: String? = nil, eventId: String? = nil, kind: CommunityPostKind? = nil, feed: CommunityFeedKind = .latest) {
        self.fxPairId = fxPairId
        self.eventId = eventId
        self.kind = kind
        self.feed = feed
    }

    /// 何も絞っていない(`feed` は絞り込みではなく並び・範囲なので含めない)。
    var isEmpty: Bool {
        fxPairId == nil && eventId == nil && kind?.queryValue == nil
    }
}
