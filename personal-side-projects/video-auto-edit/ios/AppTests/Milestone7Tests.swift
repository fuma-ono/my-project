import SwiftUI
import UIKit
import XCTest
@testable import AIVideoEdit

/// できあがりの画面の「写真に保存」「共有」の並べ方(2026-12-24): ViewThatFits をやめ、ボタンを 1 つずつだけ作る並べ方
/// (`SideBySideOrStacked`)にした。広ければ横に同じ幅で、いちばん広いボタンが半分に入らなければ縦に積む
final class Milestone7Tests: XCTestCase {
    /// 決まった大きさの子(ideal の幅 w、高さ 40)を 2 つ並べたときの大きさ
    @MainActor
    private func size(width: CGFloat, childWidth w: CGFloat) -> CGSize {
        let view = SideBySideOrStacked {
            Color.red.frame(idealWidth: w, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
            Color.blue.frame(idealWidth: w, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
        }
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// 半分(= (幅 − 12) / 2)に入れば横に 1 行、入らなければ縦に 2 段(40 + 10 + 40)
    @MainActor
    func testSideBySideWhenHalfFitsOtherwiseStacked() {
        XCTAssertEqual(size(width: 400, childWidth: 150).height, 40, accuracy: 0.5)       // 半分 194 に 150 が入る
        XCTAssertEqual(size(width: 400, childWidth: 194).height, 40, accuracy: 0.5)       // ちょうど入る
        XCTAssertEqual(size(width: 400, childWidth: 230).height, 90, accuracy: 0.5)       // 入らない → 縦
        XCTAssertEqual(size(width: 280, childWidth: 150).height, 90, accuracy: 0.5)       // 狭い画面(半分 134)→ 縦
        XCTAssertEqual(size(width: 400, childWidth: 150).width, 400, accuracy: 0.5)       // 横幅いっぱい
    }

    /// 横・縦のどちらでも、子は 2 つのまま(候補ごとに作らない)。横では同じ幅で並び、縦では幅いっぱい
    @MainActor
    func testPlacesEachChildOnce() {
        let frames = FrameBox()
        let view = SideBySideOrStacked {
            Color.red.frame(idealWidth: 150, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
                .background(GeometryReader { g in Color.clear.onAppear { frames.add(g.frame(in: .global)) } })
            Color.blue.frame(idealWidth: 150, maxWidth: .infinity, minHeight: 40, maxHeight: 40)
                .background(GeometryReader { g in Color.clear.onAppear { frames.add(g.frame(in: .global)) } })
        }
        .frame(width: 400)
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(frames.items.count, 2, "子が 2 つ以外: \(frames.items)")
        if frames.items.count == 2 {
            let sorted = frames.items.sorted { $0.minX < $1.minX }       // 出た順(onAppear)は左から とは限らない
            let (a, b) = (sorted[0], sorted[1])
            XCTAssertEqual(a.width, 194, accuracy: 0.5)
            XCTAssertEqual(b.width, 194, accuracy: 0.5)
            XCTAssertEqual(a.minY, b.minY, accuracy: 0.5, "横に並んでいない")
            XCTAssertEqual(b.minX - a.maxX, 12, accuracy: 0.5, "間が 12 でない: \(sorted)")
        }
        window.isHidden = true
    }
}

@MainActor
private final class FrameBox {
    var items: [CGRect] = []
    func add(_ r: CGRect) { items.append(r) }
}
