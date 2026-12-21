import Foundation

/// 通貨ペア(例 `USDJPY`)→ 2 通貨 → 2 か国・地域の対応表(画面側の事前確認用。実際の比較は backend が返す)。
/// 対象は米・日・欧・英・豪・加の 6 か国・地域(英・豪・加は、登録済みの経済指標がある項目だけ。政策金利は準備中)。
/// 未決(記録のみ): EUR を「ユーロ圏」1 つとして扱ってよいか(ドイツ等の国別指標は扱わない)。
/// 画面が選ばせるペアは `MarketAnalysisRootView.pairOptions`。backend が対応しないペアは 404 → 準備中になる。
/// 範囲外の通貨を含むペアは `MarketPair(symbol:)` が nil を返す(= 準備中。架空の対応を作らない)。
struct MarketPair: Equatable {
    let symbol: String
    let base: MarketRegion
    let quote: MarketRegion

    init?(symbol: String) {
        let normalized = symbol.uppercased()
        guard normalized.count == 6, normalized.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let baseCode = String(normalized.prefix(3))
        let quoteCode = String(normalized.suffix(3))
        guard
            let base = MarketRegion.region(forCurrency: baseCode),
            let quote = MarketRegion.region(forCurrency: quoteCode),
            base != quote
        else { return nil }
        self.symbol = normalized
        self.base = base
        self.quote = quote
    }
}
