import SwiftUI

@main
struct VAEApp: App {
    /// App Store のスクリーンショットを撮る UI テスト(-VAEScreenshots で起動)。書き出しを小さくして速くする(画面は同じ)
    static let screenshotMode = ProcessInfo.processInfo.arguments.contains("-VAEScreenshots")

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
