import SwiftUI

/// 「最終更新 12/22 09:30」と「更新が遅れています」チップの 1 行(カレンダー・ホーム共通)。
/// `freshness` が nil(サーバーが鮮度を返さない)・表示するものが無いときは何も出さない(架空の時刻は作らない)。
/// 値の作り方は `MarketAnalysisFormat.freshness`(サーバーの `is_stale` か端末の時計で基準時間超)。
struct DataFreshnessLine: View {
    let freshness: MarketAnalysisFormat.Freshness?
    var textColor: Color = SettingsCardStyle.subtitleColor
    /// UI テスト・VoiceOver 用の識別子の接頭辞(`<prefix>LastUpdated` / `<prefix>StaleChip`)。
    let idPrefix: String

    var body: some View {
        if let freshness, freshness.lastUpdatedText != nil || freshness.isStale {
            HStack(spacing: 4) {
                if let text = freshness.lastUpdatedText {
                    NotoText.text(text, size: 6).foregroundStyle(textColor)
                        .lineLimit(1)
                        .accessibilityIdentifier(idPrefix + "LastUpdated")
                }
                if freshness.isStale {
                    NotoText.text("更新が遅れています", size: 6).foregroundStyle(Color.black)
                        .lineLimit(1)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(V5P.yellow))
                        .accessibilityIdentifier(idPrefix + "StaleChip")
                }
            }
        }
    }
}
