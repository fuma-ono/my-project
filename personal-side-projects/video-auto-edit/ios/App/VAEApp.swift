import SwiftUI

@main
struct VAEApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Color.accentColor)
                .modifier(ScreenshotAppearance())
        }
    }
}

/// 画面のレビュー用のスクリーンショット(Debug のビルドで -VAEScreenshots のときだけ): ダークモード・とても大きな文字で撮る。
/// Release のビルドでは何もしない
private struct ScreenshotAppearance: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if DEBUG
        if ScreenshotHooks.largeText {
            content
                .preferredColorScheme(ScreenshotHooks.darkMode ? .dark : nil)
                .dynamicTypeSize(.accessibility3)
        } else {
            content
                .preferredColorScheme(ScreenshotHooks.darkMode ? .dark : nil)
        }
        #else
        content
        #endif
    }
}
