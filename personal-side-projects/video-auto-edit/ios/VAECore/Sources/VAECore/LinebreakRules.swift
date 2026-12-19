import Foundation

/// 字幕の改行で分けてはいけない位置の規則(Q-32)。エンジン(Python の vae/subtitles.py)と同じファイル
/// `linebreak_rules.json` をバンドルから読む(手で書き写さない)。使い方は ENGINE_PORTING_SPEC.md §9
public struct LinebreakRules {
    /// バンドルの規則ファイルの SHA-256(エンジンの vae/rules/linebreak_rules.json と同じ。エンジン側が変わったらファイルごと差し替えて、ここも変える)
    public static let expectedSHA256 = "e8bec5010bef48cf507712bf8b0ee4770813dbf99226b8a643a97ccf56662d90"

    public let version: Int
    /// 行の頭に来ない文字(小さい仮名・ー・ん)
    public let noLineStart: Set<Character>
    /// 1 文字だけの文節なら前の文節に付ける助詞
    public let singleKanaAttachPrevious: Set<Character>
    /// 内側で分けない語・語幹(NSRegularExpression でそのまま使う)
    public let words: [NSRegularExpression]

    struct Raw: Decodable {
        let version: Int
        let no_line_start: String
        let single_kana_attach_previous: String
        let words: [String]
    }

    public static var resourceURL: URL? { Bundle.module.url(forResource: "linebreak_rules", withExtension: "json") }

    public static func load(_ data: Data) throws -> LinebreakRules {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        return LinebreakRules(version: raw.version, noLineStart: Set(raw.no_line_start),
                              singleKanaAttachPrevious: Set(raw.single_kana_attach_previous),
                              words: try raw.words.map { try NSRegularExpression(pattern: $0) })
    }

    /// バンドルの規則。読めなかったときは規則なし(テスト testRuleFileIsBundledAndLoads が読めることを確かめる)
    public static let shared: LinebreakRules = {
        if let url = resourceURL, let data = try? Data(contentsOf: url), let r = try? load(data) { return r }
        assertionFailure("linebreak_rules.json を読めない")
        return LinebreakRules(version: 0, noLineStart: [], singleKanaAttachPrevious: [], words: [])
    }()
}
