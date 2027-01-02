import AVFoundation
import Foundation
import SwiftUI
import UIKit
import VAECore

#if DEBUG
/// 画面のレビュー用のスクリーンショット(UI テスト `ScreenshotTests`)のためだけの仕掛け。**Debug のビルドだけに入る**
/// (Release = App Store のビルドには入らない。CI の Release のビルドで、実行ファイルにこの名前と起動の引数が無いことを確かめる)。
/// `-VAEScreenshots` で起動したときだけ働き、ふだんの起動では何もしない(下の引数は `-VAEScreenshots` と一緒のときだけ読む)。
/// 使う映像はアプリが描いたサンプル動画だけ(人の写らない、第三者の素材を使わないもの)。アプリから外への通信はしない
enum ScreenshotHooks {
    /// App Store・画面のレビューのスクリーンショットを撮る UI テストで起動した
    static let enabled = ProcessInfo.processInfo.arguments.contains("-VAEScreenshots")

    private static func flag(_ name: String) -> Bool {
        enabled && ProcessInfo.processInfo.arguments.contains(name)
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
    /// ダークモードで撮る
    static let darkMode = flag("-VAEDarkMode")
    /// 文字をとても大きく(アクセシビリティのサイズ)して撮る
    static let largeText = flag("-VAELargeText")
    /// 文字の大きさ(`-VAETypeSize xxxLarge` / `ax3` など。小さな iPhone・大きな文字の並び方の UI テスト DeviceLayoutTests)。無ければ nil
    static let typeSize: DynamicTypeSize? = {
        let args = ProcessInfo.processInfo.arguments
        guard enabled, let i = args.firstIndex(of: "-VAETypeSize"), i + 1 < args.count else { return nil }
        switch args[i + 1].lowercased() {
        case "large": return .large
        case "xlarge": return .xLarge
        case "xxlarge": return .xxLarge
        case "xxxlarge": return .xxxLarge
        case "ax1": return .accessibility1
        case "ax2": return .accessibility2
        case "ax3": return .accessibility3
        case "ax4": return .accessibility4
        case "ax5": return .accessibility5
        default: return nil
        }
    }()
    /// サンプル動画を、写真から選んだ動画と同じに扱う(作る前の確認・処理中の「自分の動画」の画面を撮るため。写真の中身は使わない)
    static let samplesAsPicked = flag("-VAESamplesAsPicked")
    /// 「AIに再編集を依頼」の文の欄を押したとき、空なら見本の依頼を入れる(UI テストで日本語を打たずに、読み替えた内容を撮るため)
    static let reeditDemoText: String? = flag("-VAEReeditDemoText")
        ? "もう少し明るくして、テロップを追加して。BGMは静かな曲に、犬をもっと映して" : nil

    /// 見本の字幕(完成動画の中の時刻。1 行 16 文字以内)
    static let demoSubtitleEvents: [SubtitleEvent] = [
        SubtitleEvent(s: 3.8, e: 6.2, lines: ["ここ、すごくいい景色だね"]),
        SubtitleEvent(s: 7.2, e: 9.6, lines: ["ちょっと休んでいこうか"]),
        SubtitleEvent(s: 10.6, e: 13.2, lines: ["このあと駅のほうも", "歩いてみようか"]),
    ]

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
#endif
