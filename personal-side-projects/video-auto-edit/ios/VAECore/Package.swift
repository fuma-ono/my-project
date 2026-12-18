// swift-tools-version:5.9
// VAECore: 動画自動編集の判断ロジック(採点・構成・書き出しの判断・BGM の生成・音量の測定)。
// UIKit / AVFoundation に依存しない(Foundation だけ)。macOS の `swift test` でも iOS アプリでも同じコードを使う。
import PackageDescription

let package = Package(
    name: "VAECore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "VAECore", targets: ["VAECore"])],
    targets: [
        .target(name: "VAECore"),
        .testTarget(name: "VAECoreTests", dependencies: ["VAECore"]),
    ]
)
