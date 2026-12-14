import Foundation

/// 『市場分析』の読み込み口。ViewModel はこのプロトコルだけを知る。
protocol MarketAnalysisProviding {
    func loadComparison(pairSymbol: String) async throws -> MarketComparison
}

/// 既存の `APIClient` 上の薄い層。`GET /market-analysis/pairs/{symbol}` を 1 回呼ぶだけ(2 か国の政策金利・会合・経済指標・出所が 1 応答)。
/// 価格系の API は使わない。部分的な欠損は応答の項目ごとの `MISSING`(理由つき)で届くので、ここでは補わない。
struct MarketAnalysisService: MarketAnalysisProviding {
    let apiClient: APIClient

    static func path(for symbol: String) -> String { "market-analysis/pairs/\(symbol)" }

    func loadComparison(pairSymbol: String) async throws -> MarketComparison {
        guard let pair = MarketPair(symbol: pairSymbol) else {
            throw MarketAnalysisServiceError.unsupportedPair(pairSymbol)
        }
        let response: MarketAnalysisResponse = try await apiClient.send(Endpoint(path: Self.path(for: pair.symbol)))
        return response.data
    }
}
