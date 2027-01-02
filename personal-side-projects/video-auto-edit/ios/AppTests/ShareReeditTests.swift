import AVFoundation
import CoreImage
import Photos
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// オーナーの原画の「シェアする」(EditB-owner-mock.jpeg)と「AIに再編集を依頼」(Reedit-owner-mock.png)、2026-12-31。
/// 行き先の決め方(アプリが自分で投稿しない)・写真の目印・原画の寸法・依頼の効き目
final class ShareReeditTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 動画を足すと決まった目印を返す写真ライブラリ(本物の写真には足さない)
    final class IdentifyingPhotoLibrary: PhotoLibrarySaving, @unchecked Sendable {
        let added = Locked<Int>(0)
        func authorize() async throws -> PHAuthorizationStatus { .authorized }
        func add(videoAt url: URL) async throws { added.value += 1 }
        func addVideoReturningIdentifier(at url: URL) async throws -> String? {
            added.value += 1
            return "6F1E7C2A-0B1D-4E2F-9C3A-1234567890AB/L0/001"
        }
    }

    @MainActor
    func waitFor(timeout: Double, _ what: String, _ ok: @escaping @MainActor () -> Bool) async throws {
        let t0 = Date()
        while !ok() {
            if Date().timeIntervalSince(t0) > timeout { XCTFail("\(what) にならない"); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    // MARK: シェアする

    /// Instagram だけ公開された口で開く(写真の目印があり、入っているとき)。TikTok・YouTube は共有の画面(公開された口が無い)
    func testSocialPlans() throws {
        let id = "ABC/L0/001"
        let url = try XCTUnwrap(SocialShare.instagramURL(localID: id))
        XCTAssertEqual(url.scheme, "instagram")
        XCTAssertEqual(url.host, "library")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.name, "LocalIdentifier")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, id)
        XCTAssertEqual(SocialShare.plan(.instagram, localID: id) { _ in true }, .openApp(url))
        XCTAssertEqual(SocialShare.plan(.instagram, localID: id) { _ in false }, .shareSheet, "入っていない")
        XCTAssertEqual(SocialShare.plan(.instagram, localID: nil) { _ in true }, .shareSheet, "写真に保存できなかった")
        XCTAssertEqual(SocialShare.plan(.tiktok, localID: id) { _ in true }, .shareSheet)
        XCTAssertEqual(SocialShare.plan(.youtube, localID: id) { _ in true }, .shareSheet)
        XCTAssertEqual(SocialShare.note(.instagram, plan: .openApp(url), saved: true), "写真に保存しました。Instagramを開きます")
        XCTAssertEqual(SocialShare.note(.tiktok, plan: .shareSheet, saved: true), "写真に保存しました。共有の画面で「TikTok」を選んでください")
        XCTAssertTrue(SocialShare.note(.instagram, plan: .shareSheet, saved: true).contains("Instagramが見つかりません"))
        XCTAssertTrue(SocialShare.note(.youtube, plan: .shareSheet, saved: false).hasPrefix("写真に保存できなかったので"))
        // 原画の行の文
        XCTAssertEqual(SocialTarget.allCases.map(\.name), ["Instagram", "TikTok", "YouTube"])
        XCTAssertEqual(SocialTarget.allCases.map(\.detail), ["写真やリールで投稿できます", "短い動画として投稿できます", "動画として投稿できます"])
        for t in SocialTarget.allCases { XCTAssertNotNil(UIImage(named: t.logo), "\(t.logo) が無い") }
    }

    /// 入っているかを確かめる口は Instagram だけ(Info.plist の LSApplicationQueriesSchemes)
    func testQuerySchemesInInfoPlist() {
        let schemes = Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String]
        XCTAssertEqual(schemes, SocialShare.querySchemes)
        XCTAssertEqual(schemes, ["instagram"])
    }

    /// 写真に保存すると、写真の中の目印を残す(Instagram に渡す)。書き出し直すと消す
    @MainActor
    func testSaveKeepsPhotosIdentifier() async throws {
        executionTimeAllowance = 300
        let out = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let lib = IdentifyingPhotoLibrary()
        let model = EditorModel()
        model.photoLibrary = lib
        let id = model.present(out)
        let ok = await model.save(id)
        XCTAssertTrue(ok)
        XCTAssertEqual(lib.added.value, 1)
        XCTAssertEqual(model.result(id)?.photosLocalID, "6F1E7C2A-0B1D-4E2F-9C3A-1234567890AB/L0/001")
        XCTAssertTrue(model.result(id)?.savedToPhotos == true)
        model.rerender(id, .music(false))
        try await waitFor(timeout: 200, "書き出し直しが終わる") { !model.isBusy }
        XCTAssertNil(model.result(id)?.photosLocalID, "書き出し直した動画はまだ写真に無い")
        XCTAssertFalse(model.result(id)?.savedToPhotos ?? true)
        model.reset()
    }

    /// 原画の縦の並び(画素)と、印の大きさ
    func testShareLayoutFollowsTheMock() {
        typealias L = ShareLayout
        XCTAssertEqual(L.videoTop + L.videoHeight + L.doneGap, 452, accuracy: 0.05)
        XCTAssertEqual(452 + L.doneSlot + L.subSlot + L.saveGap, 553.5, accuracy: 0.05)
        XCTAssertEqual(553.5 + L.saveHeight + L.sectionGap + L.sectionSlot + L.rowsGap, 700, accuracy: 0.05)
        XCTAssertEqual(700 + 4 * L.rowHeight + 3 * L.rowGap + L.homeGap, 1095.5, accuracy: 0.05)
        XCTAssertEqual(L.textX.count, 4)
        XCTAssertEqual(ShareScreen.logoSize(.instagram), CGSize(width: 59, height: 59))
        XCTAssertEqual(UIImage(named: "OwnerSharePlate")?.size, CGSize(width: 644, height: 1193))
    }

    // MARK: AIに再編集を依頼

    func testReeditLayoutAndOptions() {
        typealias L = ReeditLayout
        XCTAssertEqual(L.videoTop + L.videoHeight + L.infoGap, 657.5, accuracy: 0.05)
        XCTAssertEqual(657.5 + L.infoHeight + L.section1Gap + L.sectionSlot + L.cardsGap, 855.5, accuracy: 0.05)
        XCTAssertEqual(1185 + L.sectionSlot + L.boxGap, 1244.5, accuracy: 0.05)
        XCTAssertEqual(1244.5 + L.boxHeight + L.counterGap + L.counterSlot + L.buttonGap, 1528.5, accuracy: 0.05)
        XCTAssertEqual(UIImage(named: "OwnerReeditPlate")?.size, CGSize(width: 851, height: 1847))
        // カード: ゆったり(= cinema。原画は「シネマ風」、2027-01-01 に直した)・ナチュラル(= vlog)・エネルギッシュ(= energetic)
        XCTAssertEqual(ReeditOption.all.map(\.name), ["ゆったり", "ナチュラル", "エネルギッシュ"])
        XCTAssertEqual(ReeditOption.all.map(\.style.id), ["cinema", "vlog", "energetic"])
        for o in ReeditOption.all { XCTAssertNotNil(UIImage(named: o.art), "\(o.art) が無い") }
        // Vlog の動画では、原画どおり左のゆったりを選んでおく。ゆったりの動画ではナチュラル
        XCTAssertEqual(ReeditOption.initial(current: "vlog").name, "ゆったり")
        XCTAssertEqual(ReeditOption.initial(current: "cinema").name, "ナチュラル")
        XCTAssertEqual(ReeditOption.initial(current: "sns").name, "ゆったり")
        XCTAssertEqual(ReeditScreen.placeholder, "例：もう少し明るくしてください\nテロップを追加してください　など")
        XCTAssertEqual(EditStyle.energetic.cardName, "エネルギッシュ")
    }

    /// 色の仕上げ: standard は前と同じ(彩度 1.08・コントラスト 1.03)。明るさの依頼は画を明るく、鮮やかの依頼は彩度を上げる
    func testGradeChangesPixels() throws {
        let ctx = CIContext(options: [.useSoftwareRenderer: true])
        func pixel(_ g: ColorGrade, _ c: CIColor) -> (Double, Double, Double) {
            let img = VAECompositor.graded(CIImage(color: c).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)), g)
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Double(px[0]), Double(px[1]), Double(px[2]))
        }
        let gray = CIColor(red: 0.4, green: 0.4, blue: 0.4)
        let base = pixel(.standard, gray)
        let bright = pixel(ReeditRequest.parse("明るくして").grade(.standard), gray)
        let dark = pixel(ReeditRequest.parse("暗くして").grade(.standard), gray)
        XCTAssertGreaterThan(bright.0, base.0 + 6)
        XCTAssertLessThan(dark.0, base.0 - 6)
        let color = CIColor(red: 0.6, green: 0.4, blue: 0.3)
        func spread(_ p: (Double, Double, Double)) -> Double { max(p.0, p.1, p.2) - min(p.0, p.1, p.2) }
        XCTAssertGreaterThan(spread(pixel(ReeditRequest.parse("鮮やかに").grade(.standard), color)), spread(pixel(.standard, color)) + 3)
        XCTAssertGreaterThan(spread(pixel(.energetic, color)), spread(pixel(.standard, color)) + 3, "エネルギッシュは鮮やか")
    }

    /// 依頼すると、同じ解析から別の動画を作る(元の動画は残す)。エネルギッシュ・音楽なし・字幕なし・明るさ +。
    /// 同じスタイルでも、文の依頼があれば別の動画を作る。明るさの依頼で、同じ場面の画が明るくなる
    @MainActor
    func testReeditMakesANewVersionWithTheRequest() async throws {
        executionTimeAllowance = 600
        let first = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let model = EditorModel()
        model.path = [.prepare]
        let id = model.present(first)
        let req = ReeditRequest.parse("明るくして、音楽なし、字幕なし")
        model.makeReeditVersion(of: id, style: .energetic, request: req, name: "エネルギッシュ")
        XCTAssertEqual(model.workTitle, "エネルギッシュで作り直しています")
        try await waitFor(timeout: 300, "書き出しが終わる") { !model.isBusy }
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        XCTAssertEqual(model.results.count, 2, "元の動画は残す")
        let e = try XCTUnwrap(model.results.last)
        XCTAssertEqual(e.styleID, "energetic")
        XCTAssertEqual(e.plan.style, "energetic")
        XCTAssertEqual(e.parentID, id)
        XCTAssertEqual(e.reeditName, "エネルギッシュ")
        XCTAssertEqual(e.reeditApplied, ["明るさ +", "字幕なし", "音楽なし"])
        let ctx = try XCTUnwrap(e.context)
        XCTAssertFalse(ctx.music)
        XCTAssertFalse(ctx.text.subtitles)
        XCTAssertEqual(ctx.spec.grade.exposure, ColorGrade.exposureStep, accuracy: 1e-9)
        XCTAssertEqual(ctx.spec.grade.saturation, ColorGrade.energetic.saturation, accuracy: 1e-9)
        XCTAssertTrue(ctx.spec.tails.allSatisfy { $0 == 0 }, "エネルギッシュはディゾルブなし")
        XCTAssertGreaterThan(e.outputSize.width, e.outputSize.height)
        XCTAssertEqual(model.path, [.prepare, .result(id), .result(e.id)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.videoURL.path), "元の動画が消えた")

        // ナチュラル(Vlog = 元と同じスタイル)+ 明るく: 同じ場面で、画が明るい
        model.makeReeditVersion(of: id, style: .vlog, request: ReeditRequest.parse("明るくして"), name: "ナチュラル")
        try await waitFor(timeout: 300, "2 本目の書き出しが終わる") { !model.isBusy }
        XCTAssertEqual(model.results.count, 3)
        let b = try XCTUnwrap(model.results.last)
        XCTAssertEqual(b.styleID, "vlog")
        XCTAssertEqual(b.plan.segments.map(\.start), first.plan.segments.map(\.start), "依頼に長さ・テンポが無ければ同じ場面")
        let t = min(1.5, first.render.duration / 2)
        let before = try await Milestone5Tests.meanLuma(first.videoURL, at: t)
        let after = try await Milestone5Tests.meanLuma(b.outputURL, at: t)
        XCTAssertGreaterThan(after, before + 2, "明るさ + で明るくならない(\(before) → \(after))")
        // 依頼が空で、作ってあるスタイル(エネルギッシュは依頼つきで作った)は作り直す。依頼の無いものは出すだけ
        model.makeReeditVersion(of: id, style: .vlog, request: ReeditRequest())
        XCTAssertFalse(model.isBusy, "依頼の無い Vlog は最初のできあがり(作り直さない)")
        XCTAssertEqual(model.path, [.prepare, .result(id)])
        model.reset()
    }

    /// 反映できない所: 会話の無い動画で「字幕を付けて」、縦の動画で「日付を入れて」
    @MainActor
    func testNotApplicableForThisVideo() async throws {
        executionTimeAllowance = 300
        let out = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let model = EditorModel()
        let id = model.present(out)
        let req = ReeditRequest.parse("字幕を付けて、日付を入れて、縦にして")
        let na = model.reeditNotApplicable(req, for: id, style: .cinema)
        XCTAssertEqual(na.count, 2, "\(na)")
        XCTAssertEqual(req.resolvedStyle(.cinema), .sns)
        model.reset()
    }
}
