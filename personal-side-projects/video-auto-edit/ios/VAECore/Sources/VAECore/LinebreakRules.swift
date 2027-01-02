import Foundation

/// 字幕の改行で分けてはいけない位置の規則(Q-32)と、改行の位置の好み・重み(Q-33)。エンジン(Python の vae/subtitles.py)と同じファイル
/// `linebreak_rules.json` をバンドルから読む(手で書き写さない)。使い方は ENGINE_PORTING_SPEC.md §9
public struct LinebreakRules {
    /// バンドルの規則ファイルの SHA-256(エンジンの vae/rules/linebreak_rules.json と同じ。エンジン側が変わったらファイルごと差し替えて、ここも変える)
    public static let expectedSHA256 = "b5512f90dfbf6171137aaab3abd3793a11a458f23b38b9880e7dd1bd2c6e73c2"

    public let version: Int
    /// 行の頭に来ない文字(小さい仮名・ー・ん)
    public let noLineStart: Set<Character>
    /// 1 文字だけの文節なら前の文節に付ける助詞
    public let singleKanaAttachPrevious: Set<Character>
    /// 内側で分けない語・語幹(NSRegularExpression でそのまま使う)
    public let words: [NSRegularExpression]
    /// 改行の位置の好み(Q-33、`preferred_break_after`)。前の組ほど好む(particle > te > sentence_end)
    public let preferredBreakAfter: [BreakPreference]
    /// 位置の重み(Q-33、`break_penalty`)。ファイルに無ければすべて 0(= Q-32 までの選び方)
    public let breakPenalty: BreakPenalty

    /// 位置 p が当たる条件: `before` が p の前の文字列の中に見つかり(`$` で終わる)、`after` が p の後ろの文字列の頭に当たる(`^` で始まる)
    public struct BreakPattern {
        public let before: NSRegularExpression
        public let after: NSRegularExpression
    }

    public struct BreakPreference {
        public let name: String
        public let patterns: [BreakPattern]
    }

    public struct BreakPenalty: Sendable {
        /// `preferred_break_after` の組の順の重み
        public let preferred: [Int]
        /// 文節の境目で好みに当たらない位置
        public let boundary: Int
        /// 長い文節の中の Q-28 の候補で好みに当たらない位置
        public let inner: Int
        /// 候補が無いときの任意の位置
        public let any: Int
        /// 表示の分け方(splitUnits)で読点の直後と同じに数える組の名前(`sentence_end`)
        public let unitLikeComma: Set<String>

        public static let zero = BreakPenalty(preferred: [], boundary: 0, inner: 0, any: 0, unitLikeComma: [])
    }

    struct Raw: Decodable {
        let version: Int
        let no_line_start: String
        let single_kana_attach_previous: String
        let words: [String]
        let preferred_break_after: [RawGroup]?
        let break_penalty: RawPenalty?
    }

    struct RawPattern: Decodable {
        let before: String
        let after: String
    }

    struct RawGroup: Decodable {
        let name: String
        let patterns: [RawPattern]
    }

    struct RawPenalty: Decodable {
        let preferred: [Int]
        let boundary: Int
        let inner: Int
        let any: Int
        let unit_like_comma: [String]?
    }

    public enum LoadError: Error {
        /// `break_penalty.preferred` の数が `preferred_break_after` の組の数より少ない
        case penaltyCountMismatch
    }

    public init(version: Int, noLineStart: Set<Character>, singleKanaAttachPrevious: Set<Character>, words: [NSRegularExpression],
                preferredBreakAfter: [BreakPreference] = [], breakPenalty: BreakPenalty = .zero) {
        self.version = version
        self.noLineStart = noLineStart
        self.singleKanaAttachPrevious = singleKanaAttachPrevious
        self.words = words
        self.preferredBreakAfter = preferredBreakAfter
        self.breakPenalty = breakPenalty
    }

    public static var resourceURL: URL? { Bundle.module.url(forResource: "linebreak_rules", withExtension: "json") }

    public static func load(_ data: Data) throws -> LinebreakRules {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        let groups = try (raw.preferred_break_after ?? []).map { g in
            BreakPreference(name: g.name, patterns: try g.patterns.map {
                BreakPattern(before: try NSRegularExpression(pattern: $0.before), after: try NSRegularExpression(pattern: $0.after))
            })
        }
        let pen = raw.break_penalty.map {
            BreakPenalty(preferred: $0.preferred, boundary: $0.boundary, inner: $0.inner, any: $0.any, unitLikeComma: Set($0.unit_like_comma ?? []))
        } ?? .zero
        guard pen.preferred.count >= groups.count else { throw LoadError.penaltyCountMismatch }
        return LinebreakRules(version: raw.version, noLineStart: Set(raw.no_line_start),
                              singleKanaAttachPrevious: Set(raw.single_kana_attach_previous),
                              words: try raw.words.map { try NSRegularExpression(pattern: $0) },
                              preferredBreakAfter: groups, breakPenalty: pen)
    }

    /// バンドルの規則。読めなかったときは規則なし(テスト testRuleFileIsBundledAndLoads が読めることを確かめる)
    public static let shared: LinebreakRules = {
        if let url = resourceURL, let data = try? Data(contentsOf: url), let r = try? load(data) { return r }
        assertionFailure("linebreak_rules.json を読めない")
        return LinebreakRules(version: 0, noLineStart: [], singleKanaAttachPrevious: [], words: [])
    }()
}
