import SwiftUI

@main
struct VAEApp: App {
    /// App Store のスクリーンショットを撮る UI テスト(-VAEScreenshots で起動)。書き出しを小さくして速くする(画面は同じ)
    static let screenshotMode = ProcessInfo.processInfo.arguments.contains("-VAEScreenshots")

    var body: some Scene {
        WindowGroup {
            if ScreenshotHooks.seedPhotoLibrary {
                SeedingGate()
            } else {
                ContentView()
            }
        }
    }
}

/// 画面のレビュー用(-VAEScreenshots -VAESeedPhotoLibrary のときだけ): サンプル動画を「写真」に追加し終えてから、ふつうの画面を出す
private struct SeedingGate: View {
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                ContentView()
            } else {
                ProgressView("サンプル動画を写真に追加しています")
            }
        }
        .task {
            await ScreenshotHooks.seedLibrary()
            ready = true
        }
    }
}
