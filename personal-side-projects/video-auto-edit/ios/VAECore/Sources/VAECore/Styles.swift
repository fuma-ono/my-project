import Foundation

/// 目的別の編集スタイル。数値は Python の `vae/highlight/styles.py` と同じ(Owner の A/B で校正済みのもの)
public struct EditStyle: Sendable, Equatable {
    public enum Dissolve: String, Sendable { case chapter, clip, none }
    public enum Orientation: String, Sendable { case auto, portrait }
    public enum Fill: String, Sendable { case blur, crop }

    public let id: String
    public let label: String
    /// 完成の長さ = clip(a + b × 良い素材の秒数, 下限, 上限)
    public let target: (a: Double, b: Double, lo: Double, hi: Double)
    public let secPerCut: Double?
    public let maxCut: Double?
    public let candMax: Double?
    public let fillMin: Double?
    public let weakSec: Double?
    public let boost: [String: Double]
    public let faceBoost: Double
    public let mood: String?
    public let dissolve: Dissolve
    public let xfade: Double
    public let orientation: Orientation
    public let fill: Fill
    /// 画面に出す短い説明(向きと編集の仕方。長さは素材で変わるので、数字は書かない)
    public let summary: String
    /// 色の仕上げ(書き出しの彩度・コントラスト・明るさ)。前からの 3 つは前と同じ(彩度 1.08・コントラスト 1.03)
    public var grade: ColorGrade = .standard

    public static func == (l: EditStyle, r: EditStyle) -> Bool { l.id == r.id }

    public static let vlog = EditStyle(
        id: "vlog", label: "Vlog", target: (10.0, 0.3, 15.0, 75.0), secPerCut: nil, maxCut: nil, candMax: nil,
        fillMin: nil, weakSec: nil, boost: [:], faceBoost: 0.0, mood: nil, dissolve: .chapter, xfade: 0.5,
        orientation: .auto, fill: .blur, summary: "横・撮った順に良い場面をつなぐ")

    public static let sns = EditStyle(
        id: "sns", label: "SNS", target: (8.0, 0.15, 15.0, 30.0), secPerCut: 2.0, maxCut: 3.0, candMax: nil,
        fillMin: 1.0, weakSec: 2.0, boost: [:], faceBoost: 0.2, mood: "bright", dissolve: .none, xfade: 0.0,
        orientation: .portrait, fill: .crop, summary: "縦・短くテンポよく切り替える")

    public static let cinema = EditStyle(
        id: "cinema", label: "ゆったり", target: (15.0, 0.4, 30.0, 90.0), secPerCut: 4.5, maxCut: nil, candMax: 8.0,
        fillMin: nil, weakSec: 3.0, boost: ["scenery": 0.5, "night": 0.5, "water": 0.4, "nature": 0.4], faceBoost: 0.0,
        mood: "emotional", dissolve: .clip, xfade: 0.8, orientation: .auto, fill: .blur,
        summary: "横・長めの場面をふんわりつなぐ")

    /// エネルギッシュ(2026-12-31、オーナーの「AIに再編集を依頼」の原画の 3 つ目のスタイル「より鮮やかで印象的に」)。アプリだけのスタイル:
    /// Python の engine には無い(styles.py に足していない。ENGINE_PORTING_SPEC の「アプリだけのスタイル」・パリティのテストの対象外)。
    /// Vlog を元に、短いカット(1 カット 2.5 秒・最長 3.5 秒)・切り替えはディゾルブなし・BGM は明るい曲(bright)・
    /// 彩度とコントラストを少し強く(1.20・1.08)。横・向きは素材のまま(Vlog と同じ)
    public static let energetic = EditStyle(
        id: "energetic", label: "エネルギッシュ", target: (8.0, 0.25, 15.0, 45.0), secPerCut: 2.5, maxCut: 3.5, candMax: nil,
        fillMin: nil, weakSec: 2.0, boost: [:], faceBoost: 0.1, mood: "bright", dissolve: .none, xfade: 0.0,
        orientation: .auto, fill: .blur, summary: "横・短いカットで鮮やかにつなぐ", grade: .energetic)

    /// 作る前の確認で選べる 3 つ(パリティのテストもこの 3 つ)
    public static let all: [EditStyle] = [.vlog, .sns, .cinema]
    /// できあがりから作り直すときだけ選べるスタイル(作る前の確認には出さない)
    public static let remakeOnly: [EditStyle] = [.energetic]
    public static let defaultStyle = EditStyle.vlog

    /// 名前からスタイル。知らない名前は既定(Vlog)
    public static func named(_ id: String?) -> EditStyle {
        (all + remakeOnly).first { $0.id == id } ?? defaultStyle
    }

    /// カットのテンポを変えたスタイル(再編集の依頼「ゆっくり」「テンポよく」)。tempo > 0 でカットを短く(1 カットの秒数・最長を
    /// 0.7 倍)、< 0 で長く(1.4 倍)。中の名前(id)は同じ(書き出しの向き・ディゾルブ・塗り方は元のスタイルのまま)
    public func withTempo(_ tempo: Int) -> EditStyle {
        guard tempo != 0 else { return self }
        let f = tempo > 0 ? 0.7 : 1.4
        let base = secPerCut ?? Planner.minSecPerCut
        let cut = max(1.5, min(8.0, base * f))
        let mc: Double? = tempo > 0 ? max(2.0, (maxCut ?? max(base * 1.6, 3.5)) * f) : maxCut.map { $0 * f }
        let cm: Double? = tempo < 0 ? max(candMax ?? 5.0, cut * 1.6) : candMax
        return EditStyle(id: id, label: label, target: target, secPerCut: cut, maxCut: mc, candMax: cm, fillMin: fillMin,
                         weakSec: weakSec, boost: boost, faceBoost: faceBoost, mood: mood, dissolve: dissolve, xfade: xfade,
                         orientation: orientation, fill: fill, summary: summary, grade: grade)
    }
}

/// 書き出しの色の仕上げ(Core Image の CIColorControls の彩度・コントラストと、CIExposureAdjust の EV)。
/// standard は前からの値(彩度 1.08・コントラスト 1.03・明るさ 0)
public struct ColorGrade: Sendable, Equatable, Codable {
    public var saturation: Double
    public var contrast: Double
    /// 明るさ(露出の EV。+0.35 で約 1.27 倍の光)
    public var exposure: Double

    public init(saturation: Double, contrast: Double, exposure: Double = 0) {
        self.saturation = saturation
        self.contrast = contrast
        self.exposure = exposure
    }

    public static let standard = ColorGrade(saturation: 1.08, contrast: 1.03)
    public static let energetic = ColorGrade(saturation: 1.20, contrast: 1.08)

    /// 依頼の「明るく / 暗く」(brightness: +1 / -1)・「鮮やかに / 落ち着いた色に」(vivid: +1 / -1)を足す
    public func adjusted(brightness: Int, vivid: Int) -> ColorGrade {
        var g = self
        if brightness != 0 { g.exposure += brightness > 0 ? Self.exposureStep : -Self.exposureStep }
        if vivid > 0 { g.saturation *= Self.vividUp }
        if vivid < 0 { g.saturation *= Self.vividDown; g.contrast = max(1.0, g.contrast - 0.02) }
        return g
    }

    public static let exposureStep = 0.35
    public static let vividUp = 1.15
    public static let vividDown = 0.80
}

/// 場面の種類(Python の analyze.CATEGORIES の鍵と日本語名)
public enum SceneCategory {
    public static let names: [(key: String, ja: String)] = [
        ("scenery", "景色"), ("food", "食事"), ("people", "人物"), ("city", "街"), ("night", "夜景"), ("nature", "自然"),
        ("water", "海・水辺"), ("transport", "移動"), ("indoor", "室内"), ("animal", "動物"), ("sports", "スポーツ"),
        ("event", "イベント・ライブ"),
    ]
    /// 種類が分からないとき
    public static let unknown = "other"

    public static func ja(_ key: String) -> String {
        names.first { $0.key == key }?.ja ?? "その他"
    }

    /// planner.CAT_WEIGHT と同じ
    public static let weight: [String: Double] = [
        "scenery": 1.0, "night": 1.0, "food": 0.9, "people": 0.9, "water": 0.9, "animal": 0.9,
        "nature": 0.8, "city": 0.75, "transport": 0.55, "indoor": 0.5, "sports": 1.0, "event": 0.95,
    ]
    public static let ending: Set<String> = ["scenery", "night", "water", "nature"]

    /// 確率が最も高い種類(同じ値なら names の順で先のもの)。何も無ければ unknown
    public static func top(_ cat: [String: Double]) -> String {
        var best = unknown, bestV = -Double.infinity
        for (key, _) in names {
            if let v = cat[key], v > bestV {
                best = key
                bestV = v
            }
        }
        return best
    }
}
