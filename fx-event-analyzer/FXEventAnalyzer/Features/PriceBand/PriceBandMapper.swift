import Foundation

enum PriceBandMapResult: Equatable {
    case snapshot(PriceBandSnapshot)
    case insufficient(PriceBandInsufficientReason)
}

/// 既存の `TechnicalResponse`(key_zones・candles・meta)から価格帯モデルへの変換層(純ロジック)。
/// pips は計算しない・持たない。距離は現在価格に近い順の順位と位置関係だけにする。
enum PriceBandMapper {
    /// 検証に通った足の最低本数(仮。未決)。
    static let minimumCandles = 5

    static func map(
        _ response: TechnicalResponse,
        timeframe: PriceBandTimeframe,
        maxChartCandles: Int = PriceBandChartShaper.defaultMaxCandles
    ) -> PriceBandMapResult {
        let data = response.data
        if data.candles.isEmpty { return .insufficient(.noCandles) }

        let chart = PriceBandChartShaper.shape(data.candles, maxCandles: maxChartCandles)
        guard let current = chart.lastClose, chart.validCount > 0 else {
            return .insufficient(.noValidCandles)
        }
        guard chart.validCount >= minimumCandles else {
            return .insufficient(.tooFewCandles(have: chart.validCount, need: minimumCandles))
        }

        let converted = convertZones(data.keyZones, timeframe: timeframe, currentPrice: current)
        return .snapshot(PriceBandSnapshot(
            symbol: data.symbol,
            timeframe: timeframe,
            currentPrice: current,
            bands: converted.bands,
            chart: chart,
            skippedBandCount: converted.skipped,
            hasGaps: data.meta?.hasGaps == true,
            partialLast: data.meta?.partialLast == true,
            attribution: TechnicalText.attribution(data.meta),
            notes: TechnicalText.notes(data.meta)
        ))
    }

    static func position(lower: Double, upper: Double, currentPrice: Double) -> PriceBandPosition {
        if lower > currentPrice { return .above }
        if upper < currentPrice { return .below }
        return .containsCurrent
    }

    /// 現在価格から帯までの価格差の大きさ(順位づけ専用。外へ出さない)。帯の中なら 0。
    private static func gap(lower: Double, upper: Double, currentPrice: Double) -> Double {
        if lower > currentPrice { return lower - currentPrice }
        if upper < currentPrice { return currentPrice - upper }
        return 0
    }

    private struct ZoneDraft {
        let kind: PriceBandKind
        let zone: TechnicalKeyZone
        let gap: Double
    }

    /// 不正な帯(知らない kind・非有限・価格が 0 以下・上下逆)は捨てて数える。同じ kind・上下の重複は最初の 1 本だけ。
    private static func convertZones(
        _ zones: [TechnicalKeyZone]?,
        timeframe: PriceBandTimeframe,
        currentPrice: Double
    ) -> (bands: [PriceBand], skipped: Int) {
        var drafts: [ZoneDraft] = []
        var skipped = 0
        var seen: Set<String> = []
        for zone in zones ?? [] {
            guard let kind = PriceBandKind(apiValue: zone.kind),
                  zone.lower.isFinite, zone.upper.isFinite,
                  zone.lower > 0, zone.upper >= zone.lower else {
                skipped += 1
                continue
            }
            let key = "\(zone.kind)|\(zone.lower)|\(zone.upper)"
            if seen.contains(key) {
                skipped += 1
                continue
            }
            seen.insert(key)
            drafts.append(ZoneDraft(
                kind: kind, zone: zone,
                gap: gap(lower: zone.lower, upper: zone.upper, currentPrice: currentPrice)
            ))
        }
        // 近い順(同じ近さは下端の低い順で固定)。
        drafts.sort { lhs, rhs in
            if lhs.gap != rhs.gap { return lhs.gap < rhs.gap }
            return lhs.zone.lower < rhs.zone.lower
        }
        var bands: [PriceBand] = []
        for (rank, draft) in drafts.enumerated() {
            let zone = draft.zone
            let touches: Int? = (zone.touches ?? -1) >= 0 ? zone.touches : nil
            bands.append(PriceBand(
                kind: draft.kind,
                lower: zone.lower,
                upper: zone.upper,
                touches: touches,
                highTouches: (zone.highTouches ?? -1) >= 0 ? zone.highTouches : nil,
                lowTouches: (zone.lowTouches ?? -1) >= 0 ? zone.lowTouches : nil,
                strength: PriceBandStrength(touches: touches),
                timeframe: timeframe,
                firstTime: zone.firstT,
                lastTime: zone.lastT,
                position: position(lower: zone.lower, upper: zone.upper, currentPrice: currentPrice),
                proximityRank: rank
            ))
        }
        return (bands, skipped)
    }
}
