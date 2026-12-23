import AVFoundation
import Foundation
import Photos
import UIKit
import VAECore

/// 画面のレビュー用のスクリーンショット(UI テスト `ScreenshotTests`)のためだけの仕掛け。
/// `-VAEScreenshots` で起動したときだけ働き、ふだんの起動では何もしない(下の引数は `-VAEScreenshots` と一緒のときだけ読む)。
/// 使う映像はアプリが描いたサンプル動画だけ(人の写らない、第三者の素材を使わないもの)。アプリから外への通信はしない
enum ScreenshotHooks {
    private static func flag(_ name: String) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-VAEScreenshots") && args.contains(name)
    }

    /// サンプル動画に、見本の字幕を入れる(サンプル動画には会話が無く、シミュレーターには端末内の日本語音声認識も無いので、
    /// 字幕の見た目と「字幕を直す」画面を撮るため)。文字起こしからは作らず、決まった字幕をそのまま焼き込む
    static let demoSubtitles = flag("-VAEDemoSubtitles")
    /// サンプル動画を 0.15 秒にする(短すぎて使えない動画だけを選んだときの、本当のエラーの画面を撮るため)
    static let tooShortSamples = flag("-VAETooShortSamples")
    /// 書き出しを短辺 1080(ふだんと同じ)にする。字幕の字の大きさ(短辺の 5%、最小 36)がふだんと同じ見た目になる
    static let fullResolution = flag("-VAEFullResolution")
    /// できあがった動画から数コマを PNG にして、アプリの書類フォルダ(Documents/vae-frames)に書く(CI が取り出す)
    static let exportFrames = flag("-VAEExportFrames")
    /// 起動したときに、サンプル動画 3 本を「写真」に追加する(動画を選ぶ画面に動画が並ぶように。追加の許可は CI が先に与える)
    static let seedPhotoLibrary = flag("-VAESeedPhotoLibrary")

    /// 見本の字幕(完成動画の中の時刻。1 行 16 文字以内)
    static let demoSubtitleEvents: [SubtitleEvent] = [
        SubtitleEvent(s: 3.8, e: 6.2, lines: ["夕日がすごくきれいだね"]),
        SubtitleEvent(s: 7.2, e: 9.6, lines: ["鳥の声が聞こえる"]),
        SubtitleEvent(s: 10.6, e: 13.2, lines: ["このあと駅のほうも", "歩いてみようか"]),
    ]

    /// サンプル動画 3 本を作って「写真」に追加する(-VAESeedPhotoLibrary)
    static func seedLibrary() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("seed-samples", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            let made = try await SampleVideoMaker.make(in: dir)
            for (url, _) in made {
                try await PhotoSaver.save(videoAt: url)
            }
            print("VAE-HOOK seeded \(made.count) videos")
        } catch {
            print("VAE-HOOK seed failed: \(error)")
        }
    }

    /// できあがった動画から、撮影日のタイトルが出ているコマ・字幕が出ているコマ(無ければ真ん中)を PNG にする
    static func exportFrames(of url: URL, style: String, hasTitle: Bool, subtitles: [SubtitleEvent], duration: Double) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("vae-frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var times: [(String, Double)] = []
        if hasTitle { times.append(("title", min(2.0, duration * 0.3))) }
        let mid = duration / 2
        if let sub = subtitles.min(by: { abs(($0.s + $0.e) / 2 - mid) < abs(($1.s + $1.e) / 2 - mid) }) {
            times.append(("subtitle", (sub.s + sub.e) / 2))
        }
        times.append(("middle", mid))
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        for (name, t) in times {
            do {
                let (img, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let file = dir.appendingPathComponent("frame_\(style)_\(name).png")
                try UIImage(cgImage: img).pngData()?.write(to: file)
                print("VAE-HOOK frame \(file.lastPathComponent) t=\(String(format: "%.2f", t)) \(img.width)x\(img.height)")
            } catch {
                print("VAE-HOOK frame \(name) failed: \(error)")
            }
        }
    }
}
