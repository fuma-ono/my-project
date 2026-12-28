import CoreGraphics
import Foundation

// 価格帯分析の表示用ロジック(純ロジック。View なし)。
// オーナー決定(2026-12): 絶対価格・pips の距離を表示する(従来の「出さない」方針を置き換え)。
// pips はモデル(`PriceBand`・`PriceBandSnapshot`)には持たせず、ここで現在価格と帯の端から計算する。

/// 画面に出す帯 1 本(AI 推定の帯と、利用者の帯をそろえた形)。
struct PriceBandLevel: Equatable, Identifiable {
    enum Source: Equatable {
        case estimated
        case user
    }

    let id: String
    let kind: PriceBandKind
    let lower: Double
    let upper: Double
    let source: Source
    /// 推定の帯の元データ(根拠の表示用)。利用者の帯では nil。
    let band: PriceBand?

    var isUser: Bool { source == .user }

    /// 推定の帯(近い順のまま)→ 利用者の帯の順にそろえる。
    static func levels(bands: [PriceBand], userBands: [UserPriceBand], currentPrice: Double) -> [PriceBandLevel] {
        var result: [PriceBandLevel] = bands.map { band in
            PriceBandLevel(id: band.id, kind: band.kind, lower: band.lower, upper: band.upper, source: .estimated, band: band)
        }
        for user in userBands {
            result.append(PriceBandLevel(
                id: user.id.uuidString, kind: user.effectiveKind(currentPrice: currentPrice),
                lower: user.lower, upper: user.upper, source: .user, band: nil
            ))
        }
        return result
    }
}

enum PriceBandMath {
    /// "USD/JPY" → "USDJPY"。
    static func normalizedSymbol(_ symbol: String) -> String {
        symbol.replacingOccurrences(of: "/", with: "").uppercased()
    }

    /// 1 pip の価格幅(JPY を含むペアは 0.01、それ以外は 0.0001)。
    static func pipSize(symbol: String) -> Double {
        normalizedSymbol(symbol).contains("JPY") ? 0.01 : 0.0001
    }

    /// 価格の小数桁(JPY を含むペアは 2、それ以外は 4)。
    static func priceDecimals(symbol: String) -> Int {
        normalizedSymbol(symbol).contains("JPY") ? 2 : 4
    }

    /// `current` から `price` までの pips(上なら正、下なら負)。
    static func pips(from current: Double, to price: Double, symbol: String) -> Double {
        (price - current) / pipSize(symbol: symbol)
    }

    /// 現在価格から帯までの pips。帯が上=下端まで(正)、帯が下=上端まで(負)、帯の中=0。
    static func signedPips(level: PriceBandLevel, currentPrice: Double, symbol: String) -> Double {
        if level.lower > currentPrice { return pips(from: currentPrice, to: level.lower, symbol: symbol) }
        if level.upper < currentPrice { return pips(from: currentPrice, to: level.upper, symbol: symbol) }
        return 0
    }

    static func formatPrice(_ price: Double, symbol: String) -> String {
        String(format: "%.\(priceDecimals(symbol: symbol))f", price)
    }

    static func formatRange(lower: Double, upper: Double, symbol: String) -> String {
        "\(formatPrice(lower, symbol: symbol))–\(formatPrice(upper, symbol: symbol))"
    }

    /// "+18.0" / "-12.0" / "0.0"(小数 1 桁。丸めて 0 になるときは符号を付けない)。
    static func formatPips(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let rounded = (value * 10).rounded() / 10
        if rounded == 0 { return "0.0" }
        let body = String(format: "%.1f", abs(rounded))
        return rounded > 0 ? "+\(body)" : "-\(body)"
    }
}

/// 現在価格からの距離と、近い帯(ポイント・根拠の元)。
struct PriceBandSummary: Equatable {
    let resistance: PriceBandLevel?
    let support: PriceBandLevel?
    let resistancePips: Double?
    let supportPips: Double?
    /// 抵抗帯・支持帯のうち現在価格に最も近いもの(同じ近さは先に並んでいるもの)。
    let nearest: PriceBandLevel?

    static func make(levels: [PriceBandLevel], currentPrice: Double, symbol: String) -> PriceBandSummary {
        func closest(_ kind: PriceBandKind) -> (PriceBandLevel, Double)? {
            var best: (PriceBandLevel, Double)?
            for level in levels where level.kind == kind {
                let pips = PriceBandMath.signedPips(level: level, currentPrice: currentPrice, symbol: symbol)
                if let current = best, abs(current.1) <= abs(pips) { continue }
                best = (level, pips)
            }
            return best
        }
        let resistance = closest(.resistance)
        let support = closest(.support)
        var nearest: PriceBandLevel? = nil
        if let res = resistance, let sup = support {
            nearest = abs(sup.1) < abs(res.1) ? sup.0 : res.0
        } else {
            nearest = resistance?.0 ?? support?.0
        }
        return PriceBandSummary(
            resistance: resistance?.0, support: support?.0,
            resistancePips: resistance?.1, supportPips: support?.1, nearest: nearest
        )
    }
}

/// 文言の表(すべて仮。オーナー・法務の確認待ち)。助言・方向の予測はしない。
enum PriceBandText {
    static let resistanceName = "抵抗帯"
    static let supportName = "支持帯"
    static let atPriceName = "現在価格の帯"
    static let userBandName = "自分の帯"
    static let reactionTitle = "発表前後の値動き(前後5時間)"
    static let reactionPreLabel = "発表前"
    static let reactionHighLabel = "発表後高値"
    static let reactionLowLabel = "発表後安値"
    static let reactionRangeLabel = "変動幅"
    static let distanceTitle = "現在価格からの距離"
    static let basisTitle = "価格帯の根拠"
    static let overviewTitle = "価格帯の概要"
    static let currentPriceLabel = "現在価格"
    static let historyTitle = "過去の反応履歴"
    static let releaseTimeLabel = "発表時刻"
    static let editTitle = "価格帯の編集"
    static let pointTitle = "ポイント"
    static let resistanceDistanceLabel = "抵抗帯まで"
    static let supportDistanceLabel = "支持帯まで"
    static let defaultBasis = ["過去の反応が多い価格帯", "直近の高値・安値の集中的なエリア"]
    static let noBandPoint = "表示できる価格帯がありません。"
    static let disclaimer = "これは過去の値動きの傾向であり、将来を保証するものではありません。(仮)"
    static let releaseTag = "発表時刻"
    static let userBandNote = "自分の帯は端末内だけに保存され、サーバーには送られません。"
    static let sampleEditNote = "見本表示のため、編集は保存されません。"

    static let legendResistance = "抵抗帯"
    static let legendSupport = "支持帯"
    static let legendUser = "自分の帯"
    static let estimateLimitNote = "推定の帯は、発表の前後2時間以内の値動きだけが対象です。"
    static let userBandHint = "ドラッグで移動・端で幅を変更。数値でも修正できます"

    static func timeframePreparing(_ label: String) -> String { "\(label)は準備中です(データなし)" }

    /// 帯 1 本の読み上げ。種類・価格範囲・現在価格からの距離(pips)。
    static func bandAccessibilityLabel(level: PriceBandLevel, currentPrice: Double, symbol: String) -> String {
        let name = level.isUser ? "\(userBandName)(\(kindName(level.kind)))" : kindName(level.kind)
        let range = PriceBandMath.formatRange(lower: level.lower, upper: level.upper, symbol: symbol)
        let pips = PriceBandMath.signedPips(level: level, currentPrice: currentPrice, symbol: symbol)
        let distance = pips == 0 ? "現在価格を含みます" : "現在価格から\(PriceBandMath.formatPips(pips))pips"
        return "\(name) \(range)、\(distance)"
    }

    /// チャート全体の読み上げ(通貨ペア・時間足・現在価格・帯の数)。
    static func chartAccessibilityLabel(
        symbolName: String, timeframeLabel: String, currentPrice: Double, symbol: String, levels: [PriceBandLevel]
    ) -> String {
        let price = PriceBandMath.formatPrice(currentPrice, symbol: symbol)
        let userCount = levels.filter { $0.isUser }.count
        let estimatedCount = levels.count - userCount
        return "\(symbolName) \(timeframeLabel)のローソク足チャート。現在価格 \(price)。推定の価格帯 \(estimatedCount)本、自分の帯 \(userCount)本"
    }

    static func kindName(_ kind: PriceBandKind) -> String {
        switch kind {
        case .support: return supportName
        case .resistance: return resistanceName
        case .atPrice: return atPriceName
        }
    }

    static func strengthName(_ strength: PriceBandStrength) -> String? {
        switch strength {
        case .unknown: return nil
        case .weak: return "弱"
        case .moderate: return "中"
        case .strong: return "強"
        }
    }

    /// ポイント 1 文(最も近い帯から決める。方向の予測・売買の推奨は書かない)。
    static func pointText(summary: PriceBandSummary, currentPrice: Double, symbol: String) -> String {
        guard let level = summary.nearest else { return noBandPoint }
        let range = PriceBandMath.formatRange(lower: level.lower, upper: level.upper, symbol: symbol)
        let name = (level.isUser ? "自分で引いた" : "") + kindName(level.kind)
        if currentPrice >= level.lower && currentPrice <= level.upper {
            return "現在価格は\(range)の\(name)の中にあり、これまでの反応が多い価格帯です。"
        }
        return "\(range)の\(name)が近く、これまでの反応が多い価格帯です。"
    }

    /// 過去の反応履歴 1 行(「支持帯付近で反発 (+42 pips)」)。種類が不明なら nil。
    static func historyText(_ item: PriceBandReactionHistoryItem) -> String? {
        guard let kind = item.kind else { return nil }
        let name = kind == .supportBounce ? "支持帯付近で反発" : "抵抗帯付近で反落"
        let sign = item.pips > 0 ? "+" : (item.pips < 0 ? "-" : "")
        return "\(name) (\(sign)\(String(format: "%.0f", abs(item.pips))) pips)"
    }

    /// 帯の「価格に最も近い端」の価格(帯の中なら現在価格)。概要カードの括弧書き。
    static func nearEdgePrice(level: PriceBandLevel, currentPrice: Double) -> Double {
        if level.lower > currentPrice { return level.lower }
        if level.upper < currentPrice { return level.upper }
        return currentPrice
    }

    /// 発表時刻の表示用タイムゾーン略称(東京は JST)。
    static func timeZoneAbbreviation(_ zone: TimeZone) -> String {
        if zone.identifier == "Asia/Tokyo" { return "JST" }
        if zone.identifier == "UTC" || zone.identifier == "GMT" { return "UTC" }
        return zone.abbreviation() ?? zone.identifier
    }

    /// 価格帯の根拠(2 行)。接触回数などがあればそれを使い、無ければ既定の 2 行。
    static func basisLines(level: PriceBandLevel?) -> [String] {
        guard let level else { return defaultBasis }
        if level.isUser {
            return ["自分で引いた価格帯です", "端末内だけに保存され、サーバーには送られません"]
        }
        var first = defaultBasis[0]
        var second = defaultBasis[1]
        if let band = level.band {
            if let touches = band.touches {
                first = "過去に\(touches)回反応した価格帯"
                if let high = band.highTouches, let low = band.lowTouches {
                    first += "(高値側\(high)回・安値側\(low)回)"
                }
            }
            if let strength = strengthName(band.strength) {
                second = "反応の多さ: \(strength)(接触回数から判定)"
            }
        }
        return [first, second]
    }
}

/// 価格帯の編集ダイアログの入力の解釈。
enum PriceBandEditInput {
    /// 下限・上限の文字列 → 数値(前後の空白は無視。数値でない・0 以下・非有限は nil)。
    static func parse(lower: String, upper: String) -> (lower: Double, upper: Double)? {
        guard let low = Double(lower.trimmingCharacters(in: .whitespaces)),
              let high = Double(upper.trimmingCharacters(in: .whitespaces)),
              low.isFinite, high.isFinite, low > 0, high > 0 else { return nil }
        return (low, high)
    }
}

/// チャートの縦軸と位置の計算(純ロジック)。
enum PriceBandChartScale {
    /// 縦軸に出す範囲。足の範囲に、近くにある帯の端を含め、前後に余白を足す。
    static func displayRange(
        candles: [PriceBandChartCandle], levels: [PriceBandLevel], paddingRatio: Double = 0.06
    ) -> (low: Double, high: Double)? {
        guard let head = candles.first else { return nil }
        var low = head.low
        var high = head.high
        for candle in candles {
            low = min(low, candle.low)
            high = max(high, candle.high)
        }
        let span = high - low
        let reach = max(span, 0.0000001)
        for level in levels where level.lower.isFinite && level.upper.isFinite {
            // 足の範囲から 1 つぶん以内にある帯だけ範囲に含める(遠い帯で足が潰れないように)。
            if level.upper < low - reach || level.lower > high + reach { continue }
            low = min(low, level.lower)
            high = max(high, level.upper)
        }
        let pad = (high - low) > 0 ? (high - low) * paddingRatio : max(abs(high) * 0.001, 0.0001)
        return (low - pad, high + pad)
    }

    /// 縦軸の目盛り(1・2・5 の区切り。`minStep` 未満にはしない)。
    static func ticks(low: Double, high: Double, targetCount: Int = 4, minStep: Double = 0) -> [Double] {
        guard low.isFinite, high.isFinite, high > low, targetCount > 0 else { return [] }
        let raw = (high - low) / Double(targetCount)
        var step = niceStep(raw)
        if minStep > 0 { step = max(step, minStep) }
        guard step > 0 else { return [] }
        let first = Int((low / step).rounded(.up))
        let last = Int((high / step).rounded(.down))
        guard first <= last, last - first < 50 else { return [] }
        var result: [Double] = []
        for index in first...last { result.append(Double(index) * step) }
        return result
    }

    static func niceStep(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 0 }
        let exponent = floor(log10(raw))
        let base = pow(10.0, exponent)
        let fraction = raw / base
        let nice: Double
        if fraction <= 1 { nice = 1 } else if fraction <= 2 { nice = 2 } else if fraction <= 5 { nice = 5 } else { nice = 10 }
        return nice * base
    }

    /// 発表の時刻に当たる足の番号(足の開始時刻が発表以前で最後のもの)。足の範囲外なら nil。
    static func markerIndex(time: Date, candles: [PriceBandChartCandle]) -> Int? {
        guard let first = candles.first, let last = candles.last else { return nil }
        let interval: TimeInterval = candles.count > 1 ? candles[1].time.timeIntervalSince(first.time) : 900
        guard time >= first.time, time <= last.time.addingTimeInterval(max(interval, 1)) else { return nil }
        return candles.lastIndex(where: { $0.time <= time })
    }
}

/// チャートの座標(価格 → y、足の番号 → x)。
struct PriceBandChartGeometry: Equatable {
    let low: Double
    let high: Double
    let plotTop: CGFloat
    let plotHeight: CGFloat
    let plotWidth: CGFloat
    let candleCount: Int

    var step: CGFloat { (plotWidth - 6) / CGFloat(max(candleCount, 1)) }

    func y(_ price: Double) -> CGFloat {
        guard high > low, price.isFinite else { return plotTop + plotHeight / 2 }
        let ratio = min(max((price - low) / (high - low), 0), 1)
        return plotTop + plotHeight * CGFloat(1 - ratio)
    }

    func x(index: Int) -> CGFloat {
        step * (CGFloat(index) + 0.5)
    }
}
