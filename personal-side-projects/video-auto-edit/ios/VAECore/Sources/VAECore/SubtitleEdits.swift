import Foundation

/// できあがった動画の字幕を、利用者が後から直す(文字の修正・1 行ごとの削除)。
/// 時刻は変えない(声に合わせた時刻のまま)。直した字幕で書き出し直すだけで、動画の解析・場面の選び直しはしない
public struct SubtitleEditList: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        /// 元の字幕の番号(書き出したときの順番)
        public let id: Int
        public let start: Double
        public let end: Double
        /// 書き出したときの行
        public let originalLines: [String]
        /// 今の文字(行の区切りは改行)。空にすると、その字幕は出さない
        public var text: String
        /// 消した(元に戻せる)
        public var removed = false

        public var originalText: String { originalLines.joined(separator: "\n") }
        /// 文字を直した(改行の位置だけの違い・前後の空白は直したことにしない)
        public var isEdited: Bool { SubtitleEditList.normalized(text) != SubtitleEditList.normalized(originalText) }
        /// 書き出しで出さない(消した・文字を空にした)
        public var isHidden: Bool { removed || SubtitleEditList.normalized(text).isEmpty }
    }

    /// 1 回の表示に入れられる文字数(1 行 16 文字 × 2 行。句読点を除く)
    public static let maxChars = Captions.lineChars * 2
    public static let maxLines = 2

    public private(set) var items: [Item]

    public init(events: [SubtitleEvent]) {
        items = events.enumerated().map { i, e in
            Item(id: i, start: e.s, end: e.e, originalLines: e.lines, text: e.lines.joined(separator: "\n"))
        }
    }

    public var hasChanges: Bool { items.contains { $0.isEdited || $0.isHidden } }
    public var editedCount: Int { items.filter { $0.isEdited && !$0.isHidden }.count }
    public var removedCount: Int { items.filter { $0.isHidden }.count }

    public mutating func setText(_ text: String, for id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].text = text
        if !Self.normalized(text).isEmpty { items[i].removed = false }
    }

    public mutating func remove(_ id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].removed = true
    }

    /// 消した字幕を戻す(文字は消す前のまま。空にしていたら元の文字に戻す)
    public mutating func restore(_ id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].removed = false
        if Self.normalized(items[i].text).isEmpty { items[i].text = items[i].originalText }
    }

    /// 文字も消したかどうかも、書き出したときの状態に戻す
    public mutating func revert(_ id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].removed = false
        items[i].text = items[i].originalText
    }

    public mutating func revertAll() {
        for i in items.indices {
            items[i].removed = false
            items[i].text = items[i].originalText
        }
    }

    /// 行ごとに前後の空白を取り、空の行を除き、行の中の連続する空白を 1 つにする。改行の種類をそろえる
    public static func userLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { line in
                line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{3000}" }).joined(separator: " ")
            }
            .filter { !$0.isEmpty }
    }

    /// 比べるための形(改行・空白の違いを無視する)
    public static func normalized(_ text: String) -> String {
        userLines(text).joined().filter { !$0.isWhitespace }
    }

    /// 直した文字を、表示する行に分ける。利用者の改行が 2 行以内で幅に収まればそのまま、
    /// そうでなければ、つなげてから自動の改行(字幕の作成と同じ候補)。それでも収まらなければ、幅いっぱいで折り返す
    public static func lines(for text: String, layout: SubtitleLayout) -> [String] {
        let user = userLines(text)
        guard !user.isEmpty else { return [] }
        if user.count <= maxLines && user.allSatisfy(layout.fits) { return user }
        let joined = user.joined()
        if let l = layout.splitLines(joined) { return l }
        return hardWrap(joined, layout: layout)
    }

    /// 幅に収まる所で順に折り返す(自動の改行で収まらないときだけ。行の数は制限しない)
    static func hardWrap(_ text: String, layout: SubtitleLayout) -> [String] {
        var out: [String] = []
        var cur = ""
        for ch in text {
            let next = cur + String(ch)
            if !cur.isEmpty && !layout.fits(next) {
                out.append(cur)
                cur = String(ch)
            } else {
                cur = next
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// 直した文字が書き出せるか。問題があれば、画面に出す日本語の理由(無ければ nil)
    public static func problem(_ text: String, layout: SubtitleLayout) -> String? {
        let user = userLines(text)
        guard !user.isEmpty else { return nil }                    // 空 = この字幕を出さない
        if user.count > maxLines { return "字幕は 2 行までです" }
        let n = Captions.chars([user.joined()])
        if n > maxChars { return "\(maxChars) 文字までにしてください(今は \(n) 文字)" }
        if lines(for: text, layout: layout).count > maxLines { return "画面の幅に 2 行で収まりません。少し短くしてください" }
        return nil
    }

    /// 書き出しに使う字幕。消した・空の字幕は除き、直した字幕は行を分け直す。時刻・区間は元のまま
    public func apply(to events: [SubtitleEvent], layout: SubtitleLayout) -> [SubtitleEvent] {
        var out: [SubtitleEvent] = []
        for (i, e) in events.enumerated() {
            guard i < items.count else {
                out.append(e)
                continue
            }
            let item = items[i]
            if item.isHidden { continue }
            if !item.isEdited {
                out.append(e)
                continue
            }
            var x = e
            x.lines = Self.lines(for: item.text, layout: layout)
            x.overflow = !x.lines.allSatisfy(layout.fits)
            out.append(x)
        }
        return out
    }

    /// すべての字幕が書き出せるか(画面の「書き出し直す」を押せるか)
    public func firstProblem(layout: SubtitleLayout) -> (id: Int, message: String)? {
        for item in items where !item.isHidden && item.isEdited {
            if let m = Self.problem(item.text, layout: layout) { return (item.id, m) }
        }
        return nil
    }
}
