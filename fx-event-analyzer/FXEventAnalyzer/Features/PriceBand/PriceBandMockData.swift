import Foundation

/// 価格帯分析のモックデータ(固定の架空の値)。実在の価格に見える数値は使わない。
/// 価格は 1000 前後の架空の単位、時刻は 2000 年の架空の日付、銘柄名・提供元名は「架空」と分かる文字列。
/// 実価格の取得・保存のコードはここに無い。
enum PriceBandMockData {
    static let symbol = "MOCK/DUMMY"
    static let dataSourceLabel = "MOCK(架空データ・実際の価格ではありません)"
    /// 2000-01-03 00:00:00 UTC(架空の起点)。
    static let baseTime = Date(timeIntervalSince1970: 946_857_600)

    static func stepSeconds(for timeframe: TechnicalTimeframe) -> TimeInterval {
        switch timeframe {
        case .m5: return 300
        case .m15: return 900
        case .m30: return 1_800
        case .h1: return 3_600
        case .h4: return 14_400
        case .d1: return 86_400
        }
    }

    /// 三角波+緩やかな上昇の架空の足。`closePrice(at:)` は添字だけで決まる(乱数なし)。
    static func closePrice(at index: Int) -> Double {
        let phase = index % 20
        let wave = phase < 10 ? phase : 20 - phase
        return 1000 + Double(wave) * 5 + Double(index) * 0.5
    }

    static func candles(count: Int, timeframe: TechnicalTimeframe = .d1) -> [TechnicalCandle] {
        let step = stepSeconds(for: timeframe)
        var result: [TechnicalCandle] = []
        for index in 0..<max(count, 0) {
            let open: Double = index == 0 ? 1000 : closePrice(at: index - 1)
            let close: Double = closePrice(at: index)
            result.append(TechnicalCandle(
                time: baseTime.addingTimeInterval(step * Double(index)),
                open: open,
                high: max(open, close) + 2,
                low: min(open, close) - 2,
                close: close
            ))
        }
        return result
    }

    /// 60 本の足の最後の終値(1034.5)に対して、support / at_price / resistance が 1 本ずつ。
    static func keyZones(timeframe: TechnicalTimeframe = .d1, candleCount: Int = 60) -> [TechnicalKeyZone] {
        let step = stepSeconds(for: timeframe)
        let first = baseTime
        let last = baseTime.addingTimeInterval(step * Double(max(candleCount - 1, 0)))
        return [
            TechnicalKeyZone(kind: "resistance", lower: 1060, upper: 1070, center: 1065, touches: 6, highTouches: 6, lowTouches: 0, firstT: first, lastT: last),
            TechnicalKeyZone(kind: "support", lower: 1000, upper: 1010, center: 1005, touches: 4, highTouches: 0, lowTouches: 4, firstT: first, lastT: last),
            TechnicalKeyZone(kind: "at_price", lower: 1030, upper: 1040, center: 1035, touches: 3, highTouches: 1, lowTouches: 2, firstT: first, lastT: last)
        ]
    }

    static func meta(timeframe: TechnicalTimeframe, candleCount: Int) -> TechnicalMeta {
        TechnicalMeta(
            timeframe: timeframe.rawValue, convention: nil, barCount: candleCount, requestedLimit: candleCount,
            appliedLimit: candleCount, sourceRowCapHit: false, sourceBarCount: nil, expectedSourceBars: nil,
            hasGaps: false, partialLast: false, dataSource: dataSourceLabel, rightsLedger: nil
        )
    }

    /// 通常の成功応答(価格帯 3 本)。
    static func response(timeframe: TechnicalTimeframe = .d1, candleCount: Int = 60, includeBands: Bool = true) -> TechnicalResponse {
        TechnicalResponse(data: TechnicalData(
            fxPairId: "mock-pair",
            symbol: symbol,
            timeframe: timeframe.rawValue,
            candles: candles(count: candleCount, timeframe: timeframe),
            indicators: nil,
            keyZones: includeBands ? keyZones(timeframe: timeframe, candleCount: candleCount) : [],
            meta: meta(timeframe: timeframe, candleCount: candleCount)
        ))
    }

    /// 足が 0 本の応答。
    static func emptyResponse(timeframe: TechnicalTimeframe = .d1) -> TechnicalResponse {
        response(timeframe: timeframe, candleCount: 0, includeBands: false)
    }
}

/// モックのデータ源。時間足ごとの結果(成功・失敗)を差し替えられる。通信はしない。
final class MockPriceBandDataSource: PriceBandDataSource {
    /// 時間足ごとの上書き。無ければ `PriceBandMockData.response`。
    var results: [TechnicalTimeframe: Result<TechnicalResponse, Error>] = [:]
    private(set) var requested: [TechnicalTimeframe] = []

    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse {
        requested.append(timeframe)
        if let override = results[timeframe] {
            return try override.get()
        }
        return PriceBandMockData.response(timeframe: timeframe)
    }
}
