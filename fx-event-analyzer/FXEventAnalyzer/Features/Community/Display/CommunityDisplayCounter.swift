import Foundation

/// 入力欄の文字数カウンターの表示ロジック(純粋なロジック。View ではない。見た目は決めない)。
///
/// 規則の出どころ:
/// - 数え方・トリム・上限は I1・I2・I7 の検証と同じ(コードポイント = unicodeScalars。前後の空白・改行を除いて数える)。
///   上限は各検証の定数を参照し、ここに数値を複製しない。
/// - 強調の開始: 「上限の 80% から強調」(stages_v7 s1_06。カウンター例「27 / 200」)。
/// - 「27 / 200」の形は表示名の画面(`CommunityMeProfileStrings.counter`)と同じ。
struct CommunityDisplayCounter: Equatable {
    enum Level: Equatable {
        case normal
        /// 上限の 80% 以上(上限ちょうどを含む)。
        case emphasized
        /// 上限を超えている(送信・保存は検証が止める)。
        case over
    }

    /// 強調を始める割合 = 4/5(80%)。整数だけで比べる(浮動小数の誤差を避ける)。
    static let emphasisNumerator = 4
    static let emphasisDenominator = 5

    let count: Int
    let limit: Int

    init(count: Int, limit: Int) {
        self.count = max(count, 0)
        self.limit = max(limit, 0)
    }

    /// 入力そのもの(未トリム)から作る。前後の空白・改行は数えない。
    init(text: String, limit: Int) {
        self.init(
            count: CommunityComposerLimits.count(of: CommunityComposerLimits.trimmed(text)),
            limit: limit
        )
    }

    // MARK: 入力欄ごとの作り方(上限は各検証の定数)

    static func title(_ text: String) -> CommunityDisplayCounter {
        CommunityDisplayCounter(text: text, limit: CommunityComposerLimits.titleMaxLength)
    }

    static func body(_ text: String) -> CommunityDisplayCounter {
        CommunityDisplayCounter(text: text, limit: CommunityComposerLimits.bodyMaxLength)
    }

    static func comment(_ text: String) -> CommunityDisplayCounter {
        CommunityDisplayCounter(text: text, limit: CommunityCommentValidation.maxLength)
    }

    static func displayName(_ text: String) -> CommunityDisplayCounter {
        CommunityDisplayCounter(text: text, limit: CommunityMeProfileValidation.maxLength)
    }

    // MARK: 表示

    /// 「27 / 200」。書式は既存の `CommunityFeedText.counter(count:max:)` を使う(同じ形の関数が I1・I7 にもあり、複製しない)。
    var text: String { CommunityFeedText.counter(count: count, max: limit) }

    /// 上限までの残り(超えていれば負)。
    var remaining: Int { limit - count }

    var isOver: Bool { count > limit }

    var level: Level {
        if isOver { return .over }
        if limit > 0, count * Self.emphasisDenominator >= limit * Self.emphasisNumerator { return .emphasized }
        return .normal
    }

    /// VoiceOver で読ませる値【仮。文言は未決。設計資料にラベルの規則は無い】。
    /// 「27 / 200」を読み上げさせないための補助(スラッシュ表記が読みづらいため)。
    var accessibilityValue: String {
        if isOver {
            return "上限を \(count - limit) 文字超えています。"
        }
        return "\(count) 文字。上限は \(limit) 文字です。"
    }
}
