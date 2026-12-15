import SwiftUI
import UIKit
import XCTest
@testable import FXEventAnalyzer

private struct PreviewStubProvider: MarketAnalysisProviding {
    let outcome: Result<MarketComparison, Error>

    func loadComparison(pairSymbol: String) async throws -> MarketComparison {
        try outcome.get()
    }
}

/// 画面の見た目を PNG にして書き出すテスト(HQ が CI の成果物から画面を確認するため)。
/// 環境変数 SCREEN_PREVIEW_DIR(xcodebuild では TEST_RUNNER_SCREEN_PREVIEW_DIR)が無いときはスキップする。
/// 本番コードは変更しない。ハブと同じく幅 234 の V5 キャンバスを 393pt の画面幅に拡大して描く。
@MainActor
final class ScreenPreviewRenderTests: XCTestCase {
    private static let screenWidth: CGFloat = 393
    private static let screenHeight: CGFloat = 1500

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["SCREEN_PREVIEW_DIR"], !path.isEmpty else {
            throw XCTSkip("SCREEN_PREVIEW_DIR is not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// 幅 214 の中身を、ハブと同じ拡大率(393/234)で画面に載せて PNG にする。
    private func render<Content: View>(name: String, settle: TimeInterval = 2.0, @ViewBuilder content: () -> Content) throws {
        let directory = try outputDirectory()
        let scale = Self.screenWidth / V5P.W
        let root = ZStack(alignment: .top) {
            V5GlowBackground()
            content()
                .frame(width: 214)
                .padding(.top, 60 / scale)
                .scaleEffect(scale, anchor: .top)
        }
        .frame(width: Self.screenWidth, height: Self.screenHeight, alignment: .top)
        .background(Color(red: 0.004, green: 0.020, blue: 0.055))
        .environment(\.colorScheme, .dark)

        let bounds = CGRect(x: 0, y: 0, width: Self.screenWidth, height: Self.screenHeight)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = UIColor(red: 0.004, green: 0.020, blue: 0.055, alpha: 1)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: bounds)
        window.frame = bounds
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        spin(settle)
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        guard let data = image.pngData() else {
            XCTFail("could not encode PNG for \(name)")
            return
        }
        try data.write(to: directory.appendingPathComponent("\(name).png"))
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRenderPriceBandSample() throws {
        try render(name: "priceband-sample") {
            PriceBandRootView(mode: .sample)
        }
    }

    func testRenderMarketAnalysisUSDJPY() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.usdjpy)
        try render(name: "market-usdjpy") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "USDJPY")
        }
    }

    func testRenderMarketAnalysisEURJPY() throws {
        let result = try MarketFixtures.comparison(MarketFixtures.eurjpy)
        try render(name: "market-eurjpy") {
            MarketAnalysisRootView(service: PreviewStubProvider(outcome: .success(result)), initialPair: "EURJPY")
        }
    }
}
