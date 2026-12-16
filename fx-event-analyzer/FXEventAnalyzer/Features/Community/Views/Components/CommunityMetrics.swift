import SwiftUI

/// 『みんなの分析』View の寸法・色の置き場。
/// 見本(stages_v7)は 852px 幅の画面で、アプリの固定キャンバス(`V5P.W` = 234)の約 3.64 倍。
/// 見本の HTML の px をそのまま書けるよう、`u(_:)` で V5 の単位に換算する(例: `u(28)` = 28px の文字)。
/// 色は見本の HTML(s1_01・s1_05・s1_09・s1_15)から写した値。
enum CommunityMetrics {
    /// 見本の 1px = V5 の何単位か。
    static let scale: CGFloat = V5P.W / 852

    static func u(_ px: CGFloat) -> CGFloat {
        px * scale
    }

    /// 見本のカードの左右の余白(25px)と幅(802px)。
    static let cardMargin: CGFloat = u(25)
    static let cardWidth: CGFloat = V5P.W - u(25) * 2

    /// フィードの左右の余白。ハブ内の組み込み表示は、他の区分(価格帯分析など)と同じ 214 の列いっぱいに置くため 0。
    static func feedHorizontalInset(embedded: Bool) -> CGFloat {
        embedded ? 0 : cardMargin
    }

    /// 下の投稿の入口(帯)の左右の余白。組み込み表示は 0(カードと同じ左右端)。
    static func composeBarHorizontalInset(embedded: Bool) -> CGFloat {
        embedded ? 0 : u(20)
    }

    /// 絞り込みの行の上下の余白(上, 下)。組み込み表示は上を 0 にして、価格帯分析と同じく区分の帯のすぐ下から始める。
    static func filterRowVerticalInsets(embedded: Bool) -> (top: CGFloat, bottom: CGFloat) {
        embedded ? (0, u(10)) : (u(10), u(10))
    }
}

enum CommunityPalette {
    static func hex(_ value: UInt32, opacity: Double = 1) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: opacity
        )
    }

    // 文字
    static let textSecondary = hex(0xB0C4E4)
    static let textBody = hex(0xC7DBF5)
    static let textCount = hex(0xC4D3EA)
    static let textDisabled = hex(0x5F7CA3)
    static let textPlaceholder = hex(0x6F8FB8)
    static let link = hex(0x0599FC)
    static let linkLight = hex(0x8FD0FF)
    static let accent = hex(0x00E0FF)
    static let liked = hex(0xA58CFF)

    // タグ(通貨ペア・イベント)
    static let pairFill = hex(0x014896)
    static let pairText = hex(0xE6F0FF)
    static let eventFill = hex(0x3E3521)
    static let eventText = hex(0xFFC94D)

    // ピル・ボタン・枠
    static let pillFill = hex(0x012044)
    static let pillBorder = hex(0x09366F)
    static let pillSelectedTop = hex(0x00A8FF)
    static let pillSelectedBottom = hex(0x0A86FF)
    static let chipFill = hex(0x003471)
    static let cardBorder = hex(0x0A5EAE)
    static let frameBorder = hex(0x0A4A80)
    static let outlineBorder = hex(0x0A62B0)
    static let outlineFill = hex(0x002864, opacity: 0.4)
    static let optionFill = hex(0x012044)
    static let optionBorder = hex(0x0A3A78)
    static let disabledButtonFill = hex(0x001E46, opacity: 0.6)
    static let disabledButtonBorder = hex(0x0B3A66)
    static let primaryTop = hex(0x004B9C)
    static let primaryBottom = hex(0x003A82)
    static let primaryBorder = hex(0x0A6FD0)
    static let guidanceBorder = hex(0x0AA6E6)
    static let sheetTop = hex(0x03244C)
    static let sheetBottom = hex(0x011A3A)
    static let toastFill = hex(0x03244C, opacity: 0.96)

    // アンケートの棒(選択肢の順に使う)
    static let pollBars: [Color] = [hex(0x1197FA), hex(0xA5C5FA), hex(0x8B62F6)]
    static let pollTrack = hex(0x192A49)

    /// カード・枠の背景(見本は左上が明るい青、右下へ暗くなる斜めのグラデーション)。
    static let cardGradient = LinearGradient(
        colors: [Color(red: 0, green: 45 / 255, blue: 98 / 255), Color(red: 1 / 255, green: 21 / 255, blue: 47 / 255)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let primaryGradient = LinearGradient(
        colors: [primaryTop, primaryBottom],
        startPoint: .top,
        endPoint: .bottom
    )

    /// アバターの色(名前から決める。見本の丸の色)。
    static let avatarColors: [Color] = [
        hex(0x7B96B8), hex(0x9B8765), hex(0x7A6AA8), hex(0x5D8A78), hex(0xA8736A)
    ]
}

/// 文字は `NotoText` 経由(アプリ内の文字サイズ 0.92 / 1 / 1.1 が効く。端末の Dynamic Type には連動しない)。
/// サイズは見本の px で渡す。
enum CommunityFont {
    static func text(_ string: String, px: CGFloat) -> Text {
        NotoText.text(string, size: CommunityMetrics.u(px))
    }

    /// 入力欄(`TextField`)用のフォント。`NotoText` と同じ書体・同じ倍率(`NotoText.scale`)。
    /// 書体名は `NotoText` の private な定数と同じ「NotoSansJP-SemiBold」(NotoText 側を変えないため、ここに写している)。
    static func font(px: CGFloat) -> Font {
        .custom("NotoSansJP-SemiBold", fixedSize: CommunityMetrics.u(px) * NotoText.scale)
    }
}
