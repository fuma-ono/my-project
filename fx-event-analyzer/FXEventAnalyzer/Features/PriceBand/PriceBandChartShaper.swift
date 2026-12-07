import Foundation

/// チャート用に整えたローソク足 1 本(元の足を束ねた場合は、始値=最初・終値=最後・高値=最大・安値=最小)。
struct PriceBandChartCandle: Equatable {
    let time: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    /// 束ねた元の足の数(束ねていなければ 1)。
    let sourceCount: Int
}

/// 縦軸の範囲(安値の最小〜高値の最大と、前後の余白つきの範囲)。
struct PriceBandPriceRange: Equatable {
    let low: Double
    let high: Double
    let paddedLow: Double
    let paddedHigh: Double

    /// 余白つきの範囲で 0...1 に正規化(範囲外は 0 / 1 に切り詰める)。
    func normalize(_ price: Double) -> Double {
        let span: Double = paddedHigh - paddedLow
        guard span > 0, price.isFinite else { return 0.5 }
        let value: Double = (price - paddedLow) / span
        return min(max(value, 0), 1)
    }
}

/// 正規化した(0...1)価格帯。範囲に重なる部分だけを切り詰めたもの。
struct PriceBandNormalizedBand: Equatable {
    let id: String
    let kind: PriceBandKind
    let lower: Double
    let upper: Double
}

/// 整形後のチャートデータ。
struct PriceBandChartData: Equatable {
    /// 昇順・重複なし・間引き後。
    let candles: [PriceBandChartCandle]
    /// 間引き前の最後の足の終値(足が無ければ nil)。
    let lastClose: Double?
    let range: PriceBandPriceRange?
    /// 入力の本数。
    let inputCount: Int
    /// 検証で捨てた足の数(非有限・高安の矛盾・価格が 0 以下)。補正はしない。
    let droppedInvalidCount: Int
    /// 同じ時刻の重複で捨てた足の数(入力の後ろにあるものを採用)。
    let droppedDuplicateCount: Int
    /// 入力の順序が時刻の昇順でなかった(並べ替えた)。
    let wasReordered: Bool
    /// 検証・重複除去後、間引き前の本数。
    let validCount: Int
    var wasDecimated: Bool { candles.count < validCount }

    static let empty = PriceBandChartData(
        candles: [], lastClose: nil, range: nil, inputCount: 0,
        droppedInvalidCount: 0, droppedDuplicateCount: 0, wasReordered: false, validCount: 0
    )

    /// 価格帯を縦軸の範囲に重なる分だけ切り詰めて 0...1 にする(範囲外の帯は含めない)。
    func visibleBands(_ bands: [PriceBand]) -> [PriceBandNormalizedBand] {
        guard let range else { return [] }
        var result: [PriceBandNormalizedBand] = []
        for band in bands {
            if band.upper < range.paddedLow || band.lower > range.paddedHigh { continue }
            let lower: Double = range.normalize(max(band.lower, range.paddedLow))
            let upper: Double = range.normalize(min(band.upper, range.paddedHigh))
            result.append(PriceBandNormalizedBand(id: band.id, kind: band.kind, lower: lower, upper: upper))
        }
        return result
    }

    /// 価格帯の期間(first_t〜last_t)に当たる足の番号の範囲。時刻が欠けている・帯が全足より後なら nil。
    /// 間引き後の足は束の開始時刻を持つので、「その時刻以前で最後の足」を含む束とみなす。
    func candleIndexRange(for band: PriceBand) -> ClosedRange<Int>? {
        guard let first = band.firstTime, let last = band.lastTime, last >= first, !candles.isEmpty else { return nil }
        guard let endIndex = candles.lastIndex(where: { $0.time <= last }) else { return nil }
        let startIndex: Int = candles.lastIndex(where: { $0.time <= first }) ?? 0
        guard startIndex <= endIndex else { return nil }
        return startIndex...endIndex
    }
}

/// ローソク足の整形(純ロジック)。
/// 入力の扱い: 検証に通らない足は捨てる(補正・0 埋めはしない)→ 時刻の昇順に並べ替え(同時刻は入力順を保つ)
/// → 同じ時刻は後ろのものを採用 → 本数が上限を超えたら、最新の足を含む束を揃えて間引く。
enum PriceBandChartShaper {
    /// 画面に出す足の上限の既定(既存の取得本数の既定に合わせる)。
    static let defaultMaxCandles = TechnicalSeries.defaultLimit
    /// 縦軸の余白の割合(範囲の前後に足す)。
    static let paddingRatio: Double = 0.05

    static func isValid(_ candle: TechnicalCandle) -> Bool {
        let values: [Double] = [candle.open, candle.high, candle.low, candle.close]
        for value in values where !value.isFinite || value <= 0 { return false }
        if candle.high < candle.low { return false }
        if candle.open > candle.high || candle.open < candle.low { return false }
        if candle.close > candle.high || candle.close < candle.low { return false }
        return true
    }

    static func shape(_ input: [TechnicalCandle], maxCandles: Int = defaultMaxCandles) -> PriceBandChartData {
        var valid: [(index: Int, candle: TechnicalCandle)] = []
        var invalid = 0
        for (index, candle) in input.enumerated() {
            if isValid(candle) {
                valid.append((index, candle))
            } else {
                invalid += 1
            }
        }

        var reordered = false
        if valid.count > 1 {
            for position in 1..<valid.count where valid[position].candle.time < valid[position - 1].candle.time {
                reordered = true
                break
            }
        }
        valid.sort { lhs, rhs in
            if lhs.candle.time != rhs.candle.time { return lhs.candle.time < rhs.candle.time }
            return lhs.index < rhs.index
        }

        var unique: [TechnicalCandle] = []
        var duplicates = 0
        for entry in valid {
            if let last = unique.last, last.time == entry.candle.time {
                unique[unique.count - 1] = entry.candle
                duplicates += 1
            } else {
                unique.append(entry.candle)
            }
        }

        let chartCandles: [PriceBandChartCandle] = decimate(unique, maxCandles: maxCandles)
        return PriceBandChartData(
            candles: chartCandles,
            lastClose: unique.last?.close,
            range: priceRange(chartCandles),
            inputCount: input.count,
            droppedInvalidCount: invalid,
            droppedDuplicateCount: duplicates,
            wasReordered: reordered,
            validCount: unique.count
        )
    }

    /// 昇順・重複なしの足を `maxCandles` 本以下に束ねる。束の大きさは一定で、端数は最も古い束に出す(最新の束が安定する)。
    static func decimate(_ candles: [TechnicalCandle], maxCandles: Int) -> [PriceBandChartCandle] {
        let limit: Int = max(maxCandles, 1)
        let count: Int = candles.count
        guard count > 0 else { return [] }
        let bucketSize: Int = count > limit ? (count + limit - 1) / limit : 1
        let remainder: Int = count % bucketSize
        var result: [PriceBandChartCandle] = []
        var start = 0
        while start < count {
            let size: Int = (start == 0 && remainder > 0) ? remainder : bucketSize
            let end: Int = min(start + size, count)
            result.append(merge(candles[start..<end]))
            start = end
        }
        return result
    }

    private static func merge(_ slice: ArraySlice<TechnicalCandle>) -> PriceBandChartCandle {
        let first = slice[slice.startIndex]
        let last = slice[slice.endIndex - 1]
        var high = first.high
        var low = first.low
        for candle in slice {
            if candle.high > high { high = candle.high }
            if candle.low < low { low = candle.low }
        }
        return PriceBandChartCandle(
            time: first.time, open: first.open, high: high, low: low, close: last.close, sourceCount: slice.count
        )
    }

    static func priceRange(_ candles: [PriceBandChartCandle]) -> PriceBandPriceRange? {
        guard let head = candles.first else { return nil }
        var low = head.low
        var high = head.high
        for candle in candles {
            if candle.low < low { low = candle.low }
            if candle.high > high { high = candle.high }
        }
        let span: Double = high - low
        let pad: Double = span > 0 ? span * paddingRatio : max(abs(high) * 0.01, 0.01)
        return PriceBandPriceRange(low: low, high: high, paddedLow: low - pad, paddedHigh: high + pad)
    }
}
