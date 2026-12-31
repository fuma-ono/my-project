import CoreTransferable
import Foundation
import Photos
import UniformTypeIdentifiers

/// PhotosPicker で選んだ動画を、アプリの一時フォルダに写して受け取る(元の写真ライブラリの動画は読むだけ・変更しない)。
/// PhotosPicker には `preferredItemEncoding: .current` を渡すので、動画は変換されず(HEVC・HDR のまま)、撮影日時のメタデータも残る
struct PickedMovie: Transferable {
    let url: URL

    /// 写した動画を置くフォルダ(編集を始めるたびに空にし、編集が終わったら写したものを消す)
    static var copiesDir: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("picked", isDirectory: true)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            try copyIn(received.file)
        }
    }

    /// 受け取ったファイルを一時フォルダに写す(受け取ったファイルは、この呼び出しの後に消されるため)。
    /// 写す分の空きが無ければ、写し始める前に VAEError.diskFull を投げる(途中まで写した大きなファイルを残さない)
    static func copyIn(_ file: URL, space: DiskSpace = .shared) throws -> PickedMovie {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard space.hasRoom(for: size + DiskSpace.importMargin) else { throw VAEError.diskFull }
        let dir = copiesDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "mov" : file.pathExtension
        let dst = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: file, to: dst)
        } catch {
            try? FileManager.default.removeItem(at: dst)                 // 途中まで写したものを残さない(空き容量の不足など)
            throw error
        }
        return PickedMovie(url: dst)
    }

    /// 前の編集で写した動画が残っていれば消す(アプリが途中で終了したときなど。元の写真の動画は消さない)
    static func clearCopies() {
        try? FileManager.default.removeItem(at: copiesDir)
    }
}

/// 写真への保存の口(テストでは、保存の途中の状態を作るために差し替える)
protocol PhotoLibrarySaving: Sendable {
    func authorize() async throws -> PHAuthorizationStatus
    func add(videoAt url: URL) async throws
    /// 写真(JPEG など)を足す(できあがりの今のコマ)
    func add(imageData: Data) async throws
}

extension PhotoLibrarySaving {
    func add(imageData: Data) async throws { try await PhotoSaver.add(imageData: imageData) }
}

/// 本物の写真ライブラリ
struct SystemPhotoLibrary: PhotoLibrarySaving {
    func authorize() async throws -> PHAuthorizationStatus { try await PhotoSaver.authorize() }
    func add(videoAt url: URL) async throws { try await PhotoSaver.add(videoAt: url) }
}

/// 写真への保存(追加のみの許可)
enum PhotoSaver {
    /// 追加のみの許可を確かめる(まだ決めていなければ、ここで許可を求める)。許可が無ければ投げる
    static func authorize() async throws -> PHAuthorizationStatus {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw VAEError.photoAccessDenied }
        return status
    }

    /// 動画を写真に足す。ファイルが無い・写真が受け付けないときは投げる(黙って終わらない)
    static func add(videoAt url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw VAEError.saveFailed("動画のファイルが見つかりません")
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        } catch {
            throw VAEError.saveFailed(error.localizedDescription)
        }
    }

    /// 写真(JPEG)を写真に足す
    static func add(imageData data: Data) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
        } catch {
            throw VAEError.saveFailed(error.localizedDescription)
        }
    }

    static func save(videoAt url: URL) async throws {
        _ = try await authorize()
        try await add(videoAt: url)
    }
}
