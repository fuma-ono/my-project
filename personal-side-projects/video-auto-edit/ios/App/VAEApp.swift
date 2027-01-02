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
                .tint(OwnerArt.orange)   // 原画の強調の柿色 #FA7A0E(シートの上の帯のボタン・確認の画面・切り替え)
                .modifier(ScreenshotAppearance())
        }
    }
}

/// 画面のレビュー用のスクリーンショット(Debug のビルドで -VAEScreenshots のときだけ): ダークモード・とても大きな文字で撮る。
/// Release のビルドでは何もしない
struct ScreenshotAppearance: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if DEBUG
        // アプリはいつもダーク(RootView)。-VAEDarkMode は前からの撮り方の名前のまま残す(同じ見た目になる)
        if let size = ScreenshotHooks.typeSize {
            content
                .dynamicTypeSize(size)
        } else if ScreenshotHooks.largeText {
            content
                .dynamicTypeSize(.accessibility3)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// 画面のレビュー用の文字の大きさ(Debug の -VAEScreenshots のときだけ)を、シート・全画面の中にも効かせる
    /// (.dynamicTypeSize はアプリの上の段から、シート・fullScreenCover の中に届かなかったため)。Release では何もしない
    func screenshotAppearance() -> some View { modifier(ScreenshotAppearance()) }
}
