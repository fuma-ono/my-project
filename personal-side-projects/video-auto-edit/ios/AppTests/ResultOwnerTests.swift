import AVFoundation
import Photos
import UIKit
import VAECore
import XCTest
@testable import AIVideoEdit

/// できあがりをオーナーの原画(Result-owner-mock-v2.png、2026-12-31)に: 原画の行の働き。
/// 「AIに再編集を依頼」= 同じ解析から別のスタイル、‹ = 作る前の確認へ、ヒントのカード = 今のコマを写真として保存
final class ResultOwnerTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vae-result-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 写真を受け取ったことだけを残す写真ライブラリ(本物の写真には足さない)
    final class RecordingPhotoLibrary: PhotoLibrarySaving, @unchecked Sendable {
        let images = Locked<[Data]>([])
        func authorize() async throws -> PHAuthorizationStatus { .authorized }
        func add(videoAt url: URL) async throws {}
        func add(imageData: Data) async throws { images.value = images.value + [imageData] }
    }

    @MainActor
    func waitFor(timeout: Double, _ what: String, _ ok: @escaping @MainActor () -> Bool) async throws {
        let t0 = Date()
        while !ok() {
            if Date().timeIntervalSince(t0) > timeout { XCTFail("\(what) にならない"); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// 原画の寸法: 6.9 インチ(440pt)で、横の動画のカードは原画の 801.4×428.7 画素(414.9×221.9pt)、縦の動画は高さ 820 画素で 9:16。
    /// iPad では欄が 560pt(ほかの原画の画面と同じ)
    func testCardSizesFollowTheMock() {
        let k = 440.0 / 850
        let land = ResultScreen.videoCardSize(aspect: 16.0 / 9, k: k)
        XCTAssertEqual(land.width, 801.4 * k, accuracy: 0.01)
        XCTAssertEqual(land.height, 428.7 * k, accuracy: 0.01)
        let port = ResultScreen.videoCardSize(aspect: 9.0 / 16, k: k)
        XCTAssertEqual(port.height, 820 * k, accuracy: 0.01)
        XCTAssertEqual(port.width, 820 * k * 9 / 16, accuracy: 0.01)
        XCTAssertEqual(ResultScreen.columnWidth(CGSize(width: 440, height: 956)), 440)
        XCTAssertEqual(ResultScreen.columnWidth(CGSize(width: 1032, height: 1376)), (1376 - 40) * 850 / 1714, accuracy: 0.01, "13 インチの縦: 中身が入る幅")
        XCTAssertEqual(ResultScreen.columnWidth(CGSize(width: 1376, height: 1032)), 560, "横は 560")
        // 原画の縦の並び: カードの下 653.5 → 見出し 700〜764 → 下の文 〜807 → ボタン 848.5〜958.5 → 見出し 1020〜1064 → 行 1077.5
        XCTAssertEqual(ResultLayout.videoTop + ResultLayout.videoHeight + ResultLayout.doneGap, 700, accuracy: 0.05)
        XCTAssertEqual(700 + ResultLayout.doneSlot + ResultLayout.subSlot + ResultLayout.buttonsGap, 848.5, accuracy: 0.05)
        XCTAssertEqual(848.5 + ResultLayout.buttonHeight + ResultLayout.sectionGap + ResultLayout.sectionSlot + ResultLayout.rowsGap,
                       1077.5, accuracy: 0.05)
        XCTAssertEqual(1077.5 + 3 * ResultLayout.rowHeight + 2 * ResultLayout.rowGap + ResultLayout.tipGap, 1556.5, accuracy: 0.05)
        XCTAssertEqual(ResultLayout.buttonsLeft + ResultLayout.saveWidth + ResultLayout.buttonsSpacing + ResultLayout.editWidth,
                       ResultLayout.buttonsRight, accuracy: 0.05)
        // 板は原画と同じ大きさ(切り出しだけ。縮め・広げはしない)
        let plate = UIImage(named: OwnerPlate.result.name)
        XCTAssertEqual(plate?.size.width, 850)
        XCTAssertEqual(plate?.size.height, 1850)
    }

    /// 別のスタイルの識別子(SNS は前からの makeSNS)。2026-12-31 から、別のスタイルのシートは「AIに再編集を依頼」の画面
    /// (ReeditScreen)になった。同じ識別子を引き継ぐ(エネルギッシュも同じ形)
    func testRestyleIdentifiers() {
        XCTAssertEqual(ReeditScreen.identifier("sns"), "makeSNS")
        XCTAssertEqual(ReeditScreen.identifier("vlog"), "remake-vlog")
        XCTAssertEqual(ReeditScreen.identifier("cinema"), "remake-cinema")
        XCTAssertEqual(ReeditScreen.identifier("energetic"), "remake-energetic")
    }

    /// 「AIに再編集を依頼」: Vlog のできあがりから、同じ解析で「ゆったり」を作る。最初のできあがりを親にした別のできあがりになり、
    /// そこからもう一度 Vlog を選ぶと、作り直さずに最初のできあがりに戻る。ゆったりをもう一度選ぶと、作ったものを出す
    @MainActor
    func testRestyleReusesAnalysisAndNavigatesWithinTheFamily() async throws {
        executionTimeAllowance = 480
        let first = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let model = EditorModel()
        model.path = [.prepare]
        let id = model.present(first)
        XCTAssertEqual(model.path, [.prepare, .result(id)])
        model.makeStyleVersion(of: id, style: .cinema)
        XCTAssertTrue(model.isBusy)
        XCTAssertEqual(model.workTitle, "ゆったりで作り直しています")
        try await waitFor(timeout: 300, "書き出しが終わる") { !model.isBusy }
        XCTAssertEqual(model.phase, .done, "\(model.phase)")
        XCTAssertEqual(model.results.count, 2)
        let slow = try XCTUnwrap(model.results.last)
        XCTAssertEqual(slow.styleID, "cinema")
        XCTAssertEqual(slow.plan.style, "cinema")
        XCTAssertEqual(slow.parentID, id)
        XCTAssertGreaterThan(slow.outputSize.width, slow.outputSize.height, "ゆったりは横")
        XCTAssertEqual(slow.context?.clips.map { $0.frames.count }, first.context.clips.map { $0.frames.count }, "解析の結果は同じ")
        XCTAssertEqual(model.path, [.prepare, .result(id), .result(slow.id)])
        XCTAssertEqual(model.version(of: id, style: "cinema"), slow.id)
        XCTAssertEqual(model.version(of: id, style: "vlog"), id)
        XCTAssertNil(model.version(of: id, style: "sns"))
        // ゆったりから Vlog を選ぶ: 作り直さず、最初のできあがりへ戻る
        model.makeStyleVersion(of: slow.id, style: .vlog)
        XCTAssertFalse(model.isBusy)
        XCTAssertEqual(model.path, [.prepare, .result(id)])
        // もう一度ゆったり: 作ったものを出す
        model.makeStyleVersion(of: id, style: .cinema)
        XCTAssertFalse(model.isBusy)
        XCTAssertEqual(model.results.count, 2)
        XCTAssertEqual(model.path, [.prepare, .result(id), .result(slow.id)])
        // ‹(最初のできあがり)= 作る前の確認へ。作った動画は消す
        model.backToPrepare()
        XCTAssertEqual(model.path, [.prepare])
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: slow.outputURL.path), "戻ったのに作った動画が残っている")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.videoURL.path))
    }

    /// ヒントのカード「この動画は、写真としても保存できます」: 今のコマを、動画と同じ大きさの写真(JPEG)にして写真に足す。
    /// 保存した時刻を残し、書き出し直すと消す
    @MainActor
    func testSaveStillFrameAddsAPhotoOfTheVideoSize() async throws {
        executionTimeAllowance = 300
        let out = try await Milestone5Tests.makeVlog(in: dir, audio: false, short: 180, seconds: 4)
        let cg = await StillFrame.image(out.videoURL, at: 1.0)
        XCTAssertEqual(cg?.width, out.render.width)
        XCTAssertEqual(cg?.height, out.render.height)
        let lib = RecordingPhotoLibrary()
        let model = EditorModel()
        model.photoLibrary = lib
        let id = model.present(out)
        model.saveStill(id, at: 1.0)
        try await waitFor(timeout: 30, "写真の保存が終わる") { !model.isSavingStill(id) }
        XCTAssertNil(model.resultMessage)
        XCTAssertEqual(lib.images.value.count, 1)
        let img = try XCTUnwrap(lib.images.value.first.flatMap { UIImage(data: $0) })
        XCTAssertEqual(Int(img.size.width * img.scale), out.render.width)
        XCTAssertEqual(Int(img.size.height * img.scale), out.render.height)
        XCTAssertEqual(try XCTUnwrap(model.result(id)?.stillSavedAt), 1.0, accuracy: 0.001)
        // 動画の外の時刻は、最後のコマの少し前にする
        model.saveStill(id, at: 99)
        try await waitFor(timeout: 30, "2 回目の保存が終わる") { !model.isSavingStill(id) }
        XCTAssertEqual(lib.images.value.count, 2)
        XCTAssertLessThan(try XCTUnwrap(model.result(id)?.stillSavedAt), out.render.duration)
        model.reset()
    }
}
