import CoreGraphics
import XCTest
import VAECore
@testable import AIVideoEdit

/// サンプルの景色(コードで作った絵 + 手持ちのカメラのように動かす描き方)
final class SampleScenesTests: XCTestCase {
    /// 同梱の絵がそろっていて、大きさが決まりどおり。アプリが大きくなりすぎない(全部で 2 MB 未満)
    func testSampleArtIsBundled() throws {
        let art = SampleArt.shared
        for (name, img) in [("sea", art.sea), ("park", art.park), ("night", art.night)] {
            let i = try XCTUnwrap(img, "\(name) の絵が無い")
            XCTAssertEqual(i.width, 1600, name)
            XCTAssertEqual(i.height, 1000, name)
        }
        XCTAssertEqual(art.seaWater.count, 3)
        for w in art.seaWater {
            XCTAssertEqual(w.width, 1600)
            XCTAssertEqual(Double(w.height), SampleVideoMaker.seaRows.upperBound - SampleVideoMaker.seaRows.lowerBound, accuracy: 0.5)
        }
        let foam = try XCTUnwrap(art.seaFoam)
        XCTAssertEqual(foam.width, 1600)
        let leaves = try XCTUnwrap(art.parkLeaves)
        XCTAssertEqual(leaves.width, 800)
        XCTAssertEqual(leaves.height, 500)
        XCTAssertEqual(art.grain.count, 4)
        XCTAssertNotNil(art.bokehWhite)
        XCTAssertNotNil(art.bokehRed)
        let names = ["sample-sea.jpg", "sample-sea-water-0.jpg", "sample-sea-water-1.jpg", "sample-sea-water-2.jpg",
                     "sample-sea-foam.png", "sample-park.jpg", "sample-park-leaves.png", "sample-night.jpg"]
        var total = 0
        for n in names {
            let parts = n.split(separator: ".")
            let url = try XCTUnwrap(Bundle(for: SampleArt.self).url(forResource: String(parts[0]), withExtension: String(parts[1])), n)
            total += (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        print("VAE-TEST sample art: \(total) bytes")
        XCTAssertLessThan(total, 2_000_000)
    }

    /// 解析の大きさ(640×360)で描いたコマが、解析の物差しで「使える」範囲にある:
    /// 明るさ(暗すぎ・白飛びでない)、鮮明さ(ぼけ・手ぶれと見なされない)、0.5 秒の間の変化(動いているが、振り回しではない)。
    /// 平らな絵ではない(細かいざらつき・明るさの幅がある)
    func testSampleFramesAreUsableFootage() throws {
        for scene in SampleVideoMaker.Scene.allCases {
            let a = try XCTUnwrap(Self.render(scene, w: 640, h: 360, t: 1.0))
            let b = try XCTUnwrap(Self.render(scene, w: 640, h: 360, t: 1.5))
            let ga = GrayImage.fromRGBA(a, width: 640, height: 360).gray
            let gb = GrayImage.fromRGBA(b, width: 640, height: 360).gray
            let bright = ImageMetrics.mean(ga), sharp = ImageMetrics.laplacianVariance(ga), motion = ImageMetrics.motion(ga, gb)
            let sorted = ga.pixels.sorted()
            let p5 = Double(sorted[sorted.count / 20]), p95 = Double(sorted[sorted.count * 19 / 20])
            // となりの画素との差(ざらつき): 平らな色の絵なら 0 に近い
            var rough = 0.0
            for i in stride(from: 1, to: ga.pixels.count, by: 7) { rough += abs(Double(ga.pixels[i]) - Double(ga.pixels[i - 1])) }
            rough /= Double(ga.pixels.count / 7)
            print("VAE-TEST sample scene \(scene.name): bright \(bright), sharp \(sharp), motion \(motion), p5 \(p5), p95 \(p95), rough \(rough)")
            XCTAssertGreaterThan(bright, Scoring.dark + 10, scene.name)
            XCTAssertLessThan(bright, Scoring.blown - 30, scene.name)
            XCTAssertGreaterThan(sharp, Scoring.blurSharp * 4, scene.name)
            XCTAssertGreaterThan(motion, 0.3, "\(scene.name): 動いていない")
            XCTAssertLessThan(motion, 20, "\(scene.name): 動きすぎ(手ぶれ・振り回しと見なされる)")
            XCTAssertGreaterThan(p95 - p5, 60, "\(scene.name): 明るさの幅が狭い")
            XCTAssertGreaterThan(rough, 1.0, "\(scene.name): ざらつきが無い(平らな絵)")
        }
    }

    /// 3 つの場面は見た目(色と配置の特徴)がはっきり違う(ほぼ同じ場面として 1 本にまとめられない)
    func testScenesAreDistinct() throws {
        var sigs: [[Double]] = []
        for scene in SampleVideoMaker.Scene.allCases {
            let px = try XCTUnwrap(Self.render(scene, w: 320, h: 180, t: 2.0))
            sigs.append(ImageMetrics.signature(rgba: px, width: 320, height: 180))
        }
        for i in 0..<sigs.count {
            for j in (i + 1)..<sigs.count {
                XCTAssertLessThan(dot(sigs[i], sigs[j]), Planner.dupSim, "\(i) と \(j) が似すぎ")
            }
        }
    }

    /// MovieWriter と同じ向き(左上が原点)の描き先に 1 コマ描いて、RGBA の画素を返す
    static func render(_ scene: SampleVideoMaker.Scene, w: Int, h: Int, t: Double) -> [UInt8]? {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            SampleVideoMaker.draw(scene, ctx, w: Double(w), h: Double(h), t: t)
            return true
        }
        return ok ? px : nil
    }
}
