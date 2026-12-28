import Foundation

/// 見本表示用の架空データ(USD/JPY 風の値)。実際の価格ではない。乱数なし(添字だけで決まる)。
/// 最後の終値(基準価格)から見て、抵抗帯は +18〜+28 pips、支持帯は -22〜-12 pips に置く。
enum PriceBandSampleData {
    static let dataSourceLabel = "見本(架空データ・実際の価格ではありません)"
    static let candleCount = 30
    /// 発表の時刻に当たる足の番号。
    static let releaseIndex = 10
    static let resistanceOffsetPips: (lower: Double, upper: Double) = (18, 28)
    static let supportOffsetPips: (lower: Double, upper: Double) = (-22, -12)

    /// 終値の基準価格からの差(pips)。最後(29 番目)は 0。
    static let closeOffsetsPips: [Double] = [
        -20, -14, -12, -5, -9, 3, 8, 5, 12, 9,
        14, 6, 9, 2, -4, -8, -9, -14, -16, -20,
        -15, -9, -4, 2, -2, 4, 8, 5, 2, 0
    ]

    /// 基準価格(最後の終値)。知らない記号は USDJPY と同じ。
    static func anchorPrice(symbol: String) -> Double {
        switch PriceBandMath.normalizedSymbol(symbol) {
        case "EURUSD": return 1.0852
        case "EURJPY": return 165.52
        default: return 152.52
        }
    }

    static func candles(symbol: String, timeframe: TechnicalTimeframe) -> [TechnicalCandle] {
        let anchor = anchorPrice(symbol: symbol)
        let pip = PriceBandMath.pipSize(symbol: symbol)
        let step = PriceBandMockData.stepSeconds(for: timeframe)
        var result: [TechnicalCandle] = []
        for index in 0..<closeOffsetsPips.count {
            let close = anchor + closeOffsetsPips[index] * pip
            let open = index == 0 ? close - 3 * pip : anchor + closeOffsetsPips[index - 1] * pip
            let upWick = Double(3 + (index * 7) % 4) * pip
            let downWick = Double(3 + (index * 5) % 4) * pip
            result.append(TechnicalCandle(
                time: PriceBandMockData.baseTime.addingTimeInterval(step * Double(index)),
                open: open,
                high: max(open, close) + upWick,
                low: min(open, close) - downWick,
                close: close
            ))
        }
        return result
    }

    static func keyZones(symbol: String, timeframe: TechnicalTimeframe) -> [TechnicalKeyZone] {
        let anchor = anchorPrice(symbol: symbol)
        let pip = PriceBandMath.pipSize(symbol: symbol)
        let step = PriceBandMockData.stepSeconds(for: timeframe)
        let first = PriceBandMockData.baseTime
        let last = first.addingTimeInterval(step * Double(candleCount - 1))
        let resLower = anchor + resistanceOffsetPips.lower * pip
        let resUpper = anchor + resistanceOffsetPips.upper * pip
        let supLower = anchor + supportOffsetPips.lower * pip
        let supUpper = anchor + supportOffsetPips.upper * pip
        // 接触回数は付けない(根拠は既定の 2 行を見せる)。
        return [
            TechnicalKeyZone(kind: "resistance", lower: resLower, upper: resUpper, center: (resLower + resUpper) / 2, touches: nil, highTouches: nil, lowTouches: nil, firstT: first, lastT: last),
            TechnicalKeyZone(kind: "support", lower: supLower, upper: supUpper, center: (supLower + supUpper) / 2, touches: nil, highTouches: nil, lowTouches: nil, firstT: first, lastT: last)
        ]
    }

    /// 発表前後の値動きの見本(発表前 +9 pips、発表後の高値 +30 / 安値 -22 pips。架空)。
    static let reactionPrePips: Double = 9
    static let reactionHighPips: Double = 30
    static let reactionLowPips: Double = -22

    static func eventReaction(symbol: String, timeframe: TechnicalTimeframe) -> PriceBandEventReaction {
        let anchor = anchorPrice(symbol: symbol)
        let pip = PriceBandMath.pipSize(symbol: symbol)
        return PriceBandEventReaction(
            eventId: "sample-event",
            releaseAt: releaseTime(timeframe: timeframe),
            prePrice: anchor + reactionPrePips * pip,
            postHigh: anchor + reactionHighPips * pip,
            postLow: anchor + reactionLowPips * pip,
            rangePips: reactionHighPips - reactionLowPips,
            postHighPips: reactionHighPips - reactionPrePips,
            postLowPips: reactionLowPips - reactionPrePips
        )
    }

    /// 過去の反応履歴の見本(架空。実データはバックエンドの `reaction_history` 対応後)。
    static let reactionHistory: [PriceBandReactionHistoryItem] = [
        PriceBandReactionHistoryItem(date: PriceBandMockData.baseTime.addingTimeInterval(-86_400 * 12), kind: .supportBounce, pips: 42),
        PriceBandReactionHistoryItem(date: PriceBandMockData.baseTime.addingTimeInterval(-86_400 * 19), kind: .resistanceReject, pips: -35),
        PriceBandReactionHistoryItem(date: PriceBandMockData.baseTime.addingTimeInterval(-86_400 * 33), kind: .supportBounce, pips: 28)
    ]

    /// 発表の時刻(印)。
    static func releaseTime(timeframe: TechnicalTimeframe) -> Date {
        PriceBandMockData.baseTime.addingTimeInterval(PriceBandMockData.stepSeconds(for: timeframe) * Double(releaseIndex) + 60)
    }

    static func response(symbol: String, timeframe: TechnicalTimeframe) -> TechnicalResponse {
        let meta = TechnicalMeta(
            timeframe: timeframe.rawValue, convention: nil, barCount: candleCount, requestedLimit: candleCount,
            appliedLimit: candleCount, sourceRowCapHit: false, sourceBarCount: nil, expectedSourceBars: nil,
            hasGaps: false, partialLast: false, dataSource: dataSourceLabel, rightsLedger: nil
        )
        return TechnicalResponse(data: TechnicalData(
            fxPairId: "sample-pair",
            symbol: symbol,
            timeframe: timeframe.rawValue,
            candles: candles(symbol: symbol, timeframe: timeframe),
            indicators: nil,
            keyZones: keyZones(symbol: symbol, timeframe: timeframe),
            meta: meta
        ))
    }
}

/// 見本表示のデータ源(通信しない)。発表の時刻の印つき。
final class SamplePriceBandDataSource: PriceBandDataSource, PriceBandContextProviding {
    let symbol: String
    private(set) var latestContext: PriceBandContext?

    init(symbol: String = "USDJPY") {
        self.symbol = symbol
    }

    func fetchTechnical(timeframe: TechnicalTimeframe) async throws -> TechnicalResponse {
        latestContext = PriceBandContext(
            asOf: nil, method: nil, llmUsed: nil, missingReasons: [],
            events: [PriceBandEventMark(
                eventId: "sample-event", releaseAt: PriceBandSampleData.releaseTime(timeframe: timeframe),
                importance: nil, name: "見本の発表"
            )],
            lastBarTime: nil,
            eventReactions: [PriceBandSampleData.eventReaction(symbol: symbol, timeframe: timeframe)],
            reactionHistory: PriceBandSampleData.reactionHistory
        )
        return PriceBandSampleData.response(symbol: symbol, timeframe: timeframe)
    }
}

extension PriceBandSampleData {
    /// 見本表示だけに入れる利用者の帯(修正・削除を試せるように)。保存しない。
    static func demoUserBands(symbol: String) -> [UserPriceBand] {
        let anchor = anchorPrice(symbol: symbol)
        let pip = PriceBandMath.pipSize(symbol: symbol)
        return [UserPriceBand(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
            lower: anchor - 34 * pip, upper: anchor - 26 * pip,
            createdAt: PriceBandMockData.baseTime, kind: .support
        )]
    }
}
