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
    /// 画面に出す短い説明
    public let summary: String

    public static func == (l: EditStyle, r: EditStyle) -> Bool { l.id == r.id }

    public static let vlog = EditStyle(
        id: "vlog", label: "Vlog(思い出)", target: (10.0, 0.3, 15.0, 75.0), secPerCut: nil, maxCut: nil, candMax: nil,
        fillMin: nil, weakSec: nil, boost: [:], faceBoost: 0.0, mood: nil, dissolve: .chapter, xfade: 0.5,
        orientation: .auto, fill: .blur, summary: "撮った順に、良い場面をつないだ 15〜75 秒の思い出の動画")

    public static let sns = EditStyle(
        id: "sns", label: "SNS(短く・テンポよく)", target: (8.0, 0.15, 15.0, 30.0), secPerCut: 2.0, maxCut: 3.0, candMax: nil,
        fillMin: 1.0, weakSec: 2.0, boost: [:], faceBoost: 0.2, mood: "bright", dissolve: .none, xfade: 0.0,
        orientation: .portrait, fill: .crop, summary: "縦 9:16・約 15 秒。1 カット 3 秒までのテンポのよい動画")

    public static let cinema = EditStyle(
        id: "cinema", label: "シネマ(ゆったり)", target: (15.0, 0.4, 30.0, 90.0), secPerCut: 4.5, maxCut: nil, candMax: 8.0,
        fillMin: nil, weakSec: 3.0, boost: ["scenery": 0.5, "night": 0.5, "water": 0.4, "nature": 0.4], faceBoost: 0.0,
        mood: "emotional", dissolve: .clip, xfade: 0.8, orientation: .auto, fill: .blur,
        summary: "長めの場面をディゾルブでつなぐ、ゆったりした動画")

    public static let all: [EditStyle] = [.vlog, .sns, .cinema]
    public static let defaultStyle = EditStyle.vlog

    /// 名前からスタイル。知らない名前は既定(Vlog)
    public static func named(_ id: String?) -> EditStyle {
        all.first { $0.id == id } ?? defaultStyle
    }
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
