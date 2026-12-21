import Foundation

/// ViewModel が依存する窓口(テストではモックに差し替える)。
protocol ReactionAnalysisServicing {
    /// `fxPairId` が nil のときはサーバーが既定のペアを選ぶ。
    func fetch(eventId: String, fxPairId: String?) async throws -> ReactionAnalysisResponse
}

/// `GET /api/v1/events/{event_id}/reaction-analysis?fx_pair_id=` を呼ぶだけの薄い層(既存の `APIClient` の上)。
/// 失敗は `APIError` のまま投げる(分類は `ReactionAnalysisFailure.classify`)。
struct ReactionAnalysisService: ReactionAnalysisServicing {
    let apiClient: APIClient

    static func endpoint(eventId: String, fxPairId: String?) -> Endpoint {
        Endpoint(
            path: "events/\(eventId)/reaction-analysis",
            queryItems: fxPairId.map { [URLQueryItem(name: "fx_pair_id", value: $0)] } ?? []
        )
    }

    func fetch(eventId: String, fxPairId: String? = nil) async throws -> ReactionAnalysisResponse {
        try await apiClient.send(Self.endpoint(eventId: eventId, fxPairId: fxPairId))
    }
}
