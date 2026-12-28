// swift-tools-version:5.9
// VAECore: 動画自動編集の判断ロジック(採点・構成・書き出しの判断・BGM の生成・音量の測定)。
// UIKit / AVFoundation に依存しない(Foundation だけ)。macOS の `swift test` でも iOS アプリでも同じコードを使う。
import PackageDescription

let package = Package(
    name: "VAECore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "VAECore", targets: ["VAECore"])],
    targets: [
        // 字幕の改行の規則(Q-32)。エンジン(Python)の vae/rules/linebreak_rules.json をそのままコピーしたもの(バイト単位で同じ。
        // エンジン側が変わったら差し替える。LinebreakRulesTests が SHA-256 を確かめる)
        .target(name: "VAECore", resources: [.copy("Resources/linebreak_rules.json")]),
        // Fixtures/parity: Python 版との判断の突き合わせ(Q-38)の黄金の入出力。エンジンの tools/parity_fixtures.py export が作る
        .testTarget(name: "VAECoreTests", dependencies: ["VAECore"], resources: [.copy("Fixtures")]),
    ]
)
