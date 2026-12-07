import Foundation

// 『みんなの分析』Phase 1 I3(予想の型。受け取りだけ): 投稿の中の `prediction` オブジェクト。
// 最初のベータは予想 OFF(オーナー判断 D2)のため、作成のロジック・ViewModel は作らない。
// backend の実際の形(domain/communityPosts.ts の toCommunityPostItem):
//   prediction: { direction: "UP" | "DOWN", window_minutes: 15 | 30 | 60, status: "UNVERIFIED" } | null
// event_id・fx_pair_id・締切(deadline)・検証の値は prediction の中には無い(投稿の event / fx_pair が持つ)。
// 型名の衝突を避けるため `CommunityPredictionInfo*` とし、I1 の投稿 DTO への結合は HQ の統合時に行う(I1 の型は参照しない)。

/// 予想の向き。未知の値は `.unknown`。
enum CommunityPredictionInfoDirection: String, Decodable, Equatable {
    case up = "UP"
    case down = "DOWN"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityPredictionInfoDirection(rawValue: raw) ?? .unknown
    }
}

/// 評価の窓(分)。backend の DB の CHECK は 15 / 30 / 60 だけ。未知の値は `.unknown`(minutes は nil)。
enum CommunityPredictionInfoWindow: Equatable, CaseIterable {
    case minutes15
    case minutes30
    case minutes60
    case unknown

    init(minutes: Int) {
        switch minutes {
        case 15: self = .minutes15
        case 30: self = .minutes30
        case 60: self = .minutes60
        default: self = .unknown
        }
    }

    var minutes: Int? {
        switch self {
        case .minutes15: return 15
        case .minutes30: return 30
        case .minutes60: return 60
        case .unknown: return nil
        }
    }
}

/// 予想の検証状態。Phase 1 は常に UNVERIFIED。未知の値は `.unknown`。
enum CommunityPredictionInfoStatus: String, Decodable, Equatable {
    case unverified = "UNVERIFIED"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommunityPredictionInfoStatus(rawValue: raw) ?? .unknown
    }
}

/// 投稿の `prediction`(null のときは予想なしの投稿。その判断は投稿 DTO 側の Optional)。
struct CommunityPredictionInfo: Decodable, Equatable {
    let direction: CommunityPredictionInfoDirection
    let window: CommunityPredictionInfoWindow
    /// 古い backend が status を返さない場合に備えて Optional。
    let status: CommunityPredictionInfoStatus?

    init(
        direction: CommunityPredictionInfoDirection,
        window: CommunityPredictionInfoWindow,
        status: CommunityPredictionInfoStatus?
    ) {
        self.direction = direction
        self.window = window
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case direction
        case windowMinutes = "window_minutes"
        case status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        direction = try container.decode(CommunityPredictionInfoDirection.self, forKey: .direction)
        let minutes = try container.decode(Int.self, forKey: .windowMinutes)
        window = CommunityPredictionInfoWindow(minutes: minutes)
        status = try container.decodeIfPresent(CommunityPredictionInfoStatus.self, forKey: .status)
    }
}
