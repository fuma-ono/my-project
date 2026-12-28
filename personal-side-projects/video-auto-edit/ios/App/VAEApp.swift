import SwiftUI

@main
struct VAEApp: App {
    init() {
        PlaybackAudio.configure()                                      // 消音のスイッチを入れていても、できあがりの動画の音を出す
        EditorModel.clearLeftovers()                                   // 前の起動で残った写し・作業フォルダを消す
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Palette.accent)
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
