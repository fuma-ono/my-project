import CoreGraphics
import Foundation

// チャート上で利用者の帯を直接動かす操作の計算(純ロジック。View なし)。
// 数値入力のシート(`PriceBandEditSheet`)は、ドラッグが使えない人のための代替として残す。

enum PriceBandDragHandle: Equatable {
    /// 上端だけを動かす(広げる・狭める)。
    case upperEdge
    /// 下端だけを動かす。
    case lowerEdge
    /// 帯ぜんたいを幅を保って動かす。
    case body
}

/// 他の帯(利用者の帯どうしは重ねない=ドラッグでは乗り越えない)。
struct PriceBandSpan: Equatable {
    let lower: Double
    let upper: Double
}

enum PriceBandDragMath {
    /// 帯の最小幅は 1 pip(0.01 / 0.0001)。
    static func minWidth(symbol: String) -> Double { PriceBandMath.pipSize(symbol: symbol) }

    /// 価格を 1 pip 単位(JPY を含むペアは 0.01、それ以外は 0.0001)に丸める。浮動小数の誤差は桁で落とす。
    static func snap(_ price: Double, symbol: String) -> Double {
        guard price.isFinite else { return price }
        let pip = PriceBandMath.pipSize(symbol: symbol)
        let snapped = (price / pip).rounded() * pip
        let scale = pow(10.0, Double(PriceBandMath.priceDecimals(symbol: symbol)))
        return (snapped * scale).rounded() / scale
    }

    /// 1 pip 単位に切り下げ / 切り上げ(限界の位置を、動かせる刻みの内側に収める)。
    static func roundDown(_ price: Double, symbol: String) -> Double {
        let pip = PriceBandMath.pipSize(symbol: symbol)
        return snap((price / pip + 1e-9).rounded(.down) * pip, symbol: symbol)
    }

    static func roundUp(_ price: Double, symbol: String) -> Double {
        let pip = PriceBandMath.pipSize(symbol: symbol)
        return snap((price / pip - 1e-9).rounded(.up) * pip, symbol: symbol)
    }

    /// 縦方向のドラッグ量(画面の点。下向きが正)を価格差にする。上へ動かすと価格は上がる。
    static func priceDelta(translationY: Double, plotHeight: Double, low: Double, high: Double) -> Double {
        guard plotHeight > 0, high > low, translationY.isFinite else { return 0 }
        return -translationY / plotHeight * (high - low)
    }

    /// ドラッグ開始時の帯 `start` に `deltaPrice` を当てた結果。
    /// - 1 pip 単位に丸める。端は反対側の端を越えない(最小幅 1 pip で止まる=上下は逆転しない)。
    /// - `bounds`(チャートの表示範囲)の外には出ない。
    /// - `others`(他の利用者の帯)には、開始時に重なっていなければ重ならない(接するところまで)。
    static func apply(
        handle: PriceBandDragHandle, start: PriceBandSpan, deltaPrice: Double, symbol: String,
        bounds: PriceBandSpan, others: [PriceBandSpan] = []
    ) -> PriceBandSpan {
        guard deltaPrice.isFinite, start.lower.isFinite, start.upper.isFinite else { return start }
        let width = minWidth(symbol: symbol)
        // 他の帯との境(上方向の限界・下方向の限界)。開始時に重なっている帯は無視する。
        var ceiling = bounds.upper
        var lowerLimit = bounds.lower
        for other in others {
            if other.lower >= start.upper { ceiling = min(ceiling, other.lower) }
            if other.upper <= start.lower { lowerLimit = max(lowerLimit, other.upper) }
        }
        switch handle {
        case .upperEdge:
            let raw = snap(start.upper + deltaPrice, symbol: symbol)
            let lowest = snap(start.lower + width, symbol: symbol)
            let top = max(roundDown(ceiling, symbol: symbol), lowest)
            let value = min(max(raw, lowest), top)
            return PriceBandSpan(lower: start.lower, upper: value)
        case .lowerEdge:
            let raw = snap(start.lower + deltaPrice, symbol: symbol)
            let highest = snap(start.upper - width, symbol: symbol)
            let bottom = min(roundUp(lowerLimit, symbol: symbol), highest)
            let value = max(min(raw, highest), bottom)
            return PriceBandSpan(lower: value, upper: start.upper)
        case .body:
            let span = start.upper - start.lower
            var delta = snap(deltaPrice, symbol: symbol)
            let maxUp = roundDown(ceiling - start.upper, symbol: symbol)
            let maxDown = roundUp(lowerLimit - start.lower, symbol: symbol)
            if maxUp >= 0 { delta = min(delta, maxUp) }
            if maxDown <= 0 { delta = max(delta, maxDown) }
            let lower = snap(start.lower + delta, symbol: symbol)
            return PriceBandSpan(lower: lower, upper: snap(lower + span, symbol: symbol))
        }
    }

    /// 2 つの帯が重なるか(端が接するだけは重ならない)。
    static func overlaps(_ a: PriceBandSpan, _ b: PriceBandSpan) -> Bool {
        a.lower < b.upper && b.lower < a.upper
    }

    /// 画面の y 座標から、帯のどの部分をつかんだか。端の近く(`edgeTolerance` 以内)は端を優先し、帯の外は nil。
    /// 帯が低くて両端が届くときは、中心より上=上端、下=下端。
    static func handle(
        atY y: CGFloat, bandTopY: CGFloat, bandBottomY: CGFloat, edgeTolerance: CGFloat = 6
    ) -> PriceBandDragHandle? {
        let top = min(bandTopY, bandBottomY)
        let bottom = max(bandTopY, bandBottomY)
        guard y >= top - edgeTolerance, y <= bottom + edgeTolerance else { return nil }
        let nearTop = abs(y - top) <= edgeTolerance
        let nearBottom = abs(y - bottom) <= edgeTolerance
        if nearTop && nearBottom { return y <= (top + bottom) / 2 ? .upperEdge : .lowerEdge }
        if nearTop { return .upperEdge }
        if nearBottom { return .lowerEdge }
        return .body
    }
}
