import Foundation

/// View が表示用の値を作るときの、表示設定(タイムゾーン・日付の並び・12/24 時間)の取り込み口。
/// 純粋なロジックは `CommunityPostCardDisplay` などが持ち(テストあり)、設定の読み取りだけをここに集める。
extension CommunityPostCardDisplay {
    @MainActor
    static func make(
        post: CommunityPost,
        now: Date = Date(),
        flags: CommunityFeatureFlags = .default
    ) -> CommunityPostCardDisplay {
        let preferences = AppPreferences.shared
        return CommunityPostCardDisplay(
            post: post,
            now: now,
            timeZone: preferences.timeZone,
            dateFormat: preferences.display.dateFormat,
            timeFormat: preferences.display.timeFormat,
            flags: flags
        )
    }
}

extension CommunityCommentDisplay {
    @MainActor
    static func make(item: CommunityCommentItem, now: Date = Date()) -> CommunityCommentDisplay {
        let preferences = AppPreferences.shared
        return CommunityCommentDisplay(
            item: item,
            now: now,
            timeZone: preferences.timeZone,
            dateFormat: preferences.display.dateFormat,
            timeFormat: preferences.display.timeFormat
        )
    }
}
