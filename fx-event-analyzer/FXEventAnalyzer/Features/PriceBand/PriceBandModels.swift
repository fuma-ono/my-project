import Foundation

// 『価格帯分析』のドメインモデル(モックデータ限定の先行実装。View・入口は含まない)。
//
// 権利ゲート(L17、2026-11-30)の方針:
// - 価格帯の pips(現在価格からの距離を含む)は、このモデルに持たない・公開しない。
//   「ラベルは出して数値だけ隠す」状態も作らない(距離は数値でない順位 `proximityRank` と位置関係 `position` だけ)。
// - 値が欠けたとき 0 で埋めない(`PriceBandStrength.unknown` など、欠けは欠けのまま表す)。
// - このモデルが作られるのは、サーバーが 200 を返したときだけ(403/404 では作られない)。

/// 価格帯の種類。サーバーの `key_zones[].kind`("support" / "resistance" / "at_price")に対応。
enum PriceBandKind: Equatable, Codable {
    case support
    case resistance
    /// 現在価格を含む帯。
    case atPrice

    /// 知らない値は nil(呼び出し側で捨てて数える)。
    init?(apiValue: String) {
        switch apiValue {
        case "support": self = .support
        case "resistance": self = .resistance
        case "at_price": self = .atPrice
        default: return nil
        }
    }
}

/// 価格帯の強さ(接触回数から決める)。接触回数が無いときは `unknown`(0 回扱いにしない)。
/// しきい値は仮(未決。オーナー決定とデザインの確定待ち)。
enum PriceBandStrength: Int, Equatable, Comparable {
    case unknown = 0
    case weak = 1
    case moderate = 2
    case strong = 3

    /// 仮のしきい値(未決): 3 回以下=weak、4〜5 回=moderate、6 回以上=strong。
    static let moderateMinTouches = 4
    static let strongMinTouches = 6

    init(touches: Int?) {
        guard let touches, touches >= 0 else {
            self = .unknown
            return
        }
        if touches >= PriceBandStrength.strongMinTouches {
            self = .strong
        } else if touches >= PriceBandStrength.moderateMinTouches {
            self = .moderate
        } else {
            self = .weak
        }
    }

    static func < (lhs: PriceBandStrength, rhs: PriceBandStrength) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 現在価格との位置関係(数値を持たない。pips ではない)。
enum PriceBandPosition: Equatable {
    /// 帯の下端が現在価格より上。
    case above
    /// 帯の上端が現在価格より下。
    case below
    /// 現在価格が帯の中(端を含む)。
    case containsCurrent
}

/// 価格帯分析の時間足。範囲は『価格帯分析』設計準備(2026-12-07)の候補「日足/週足/15 分足」。
/// 時間足の範囲の確定(P-3 / D-13)は未決。ここでは候補をそのまま選択肢にするだけで、確定ではない。
enum PriceBandTimeframe: String, CaseIterable, Equatable {
    /// 表示は 日足/週足/分足 の 3 つ(2026-12-22 オーナー指示。`allCases` の順がそのままチップの順)。
    /// 1 時間足(h1)は選択肢に出さない(API の時間足の対応表のために case だけ残す)。
    case m15
    case h1
    case daily
    case weekly

    /// 画面(`PriceBandRootView`)は 15 分足から始める。ここは ViewModel の既定(従来どおり日足)。
    static let initial: PriceBandTimeframe = .daily

    static let allCases: [PriceBandTimeframe] = [.daily, .weekly, .m15]

    var label: String {
        switch self {
        case .daily: return "日足"
        case .weekly: return "週足"
        case .m15: return "分足"
        case .h1: return "1時間"
        }
    }

    /// 既存 API の時間足への対応。週足は backend に無い(1w の resample 未実装)ので nil。
    var apiTimeframe: TechnicalTimeframe? {
        switch self {
        case .daily: return .d1
        case .weekly: return nil
        case .m15: return .m15
        case .h1: return .h1
        }
    }

    var isSupportedByServer: Bool { apiTimeframe != nil }
}

/// 価格帯 1 本。pips を持たない。
struct PriceBand: Equatable, Identifiable {
    let kind: PriceBandKind
    let lower: Double
    let upper: Double
    /// 接触回数(欠けているときは nil。0 で埋めない)。
    let touches: Int?
    /// 高値側・安値側の接触回数(根拠の表示用。欠けているときは nil)。
    let highTouches: Int?
    let lowTouches: Int?
    let strength: PriceBandStrength
    let timeframe: PriceBandTimeframe
    let firstTime: Date?
    let lastTime: Date?
    let position: PriceBandPosition
    /// 現在価格に近い順の順位(0 が最も近い)。距離の数値は持たない。
    let proximityRank: Int

    var id: String { "\(timeframe.rawValue)-\(lower)-\(upper)" }
}

/// データ不足の理由。
enum PriceBandInsufficientReason: Equatable {
    /// 応答の足が 0 本。
    case noCandles
    /// 足はあるが、検証に通ったものが 0 本。
    case noValidCandles
    /// 検証に通った足が必要本数に満たない。
    case tooFewCandles(have: Int, need: Int)
}

/// 画面が受け取る 1 回分の結果(成功。価格帯が 0 件でも成功)。
struct PriceBandSnapshot: Equatable {
    let symbol: String?
    let timeframe: PriceBandTimeframe
    /// 現在価格(整形後の最後の足の終値)。画面に出すかは別の判断(絶対価格は別ゲート)。
    let currentPrice: Double
    /// 現在価格に近い順。0 件もありうる。
    let bands: [PriceBand]
    let chart: PriceBandChartData
    /// 不正で捨てた価格帯の数(知らない kind・上下逆・非有限など)。
    let skippedBandCount: Int
    let hasGaps: Bool
    let partialLast: Bool
    /// `meta.data_source` の出典(無ければ nil)。
    let attribution: String?
    /// 欠損・未確定足などの注記(既存の文言を再利用)。
    let notes: [String]

    var hasBands: Bool { !bands.isEmpty }
}
