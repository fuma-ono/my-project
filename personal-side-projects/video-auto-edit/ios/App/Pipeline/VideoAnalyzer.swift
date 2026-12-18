import AVFoundation
import CoreGraphics
import Foundation
import VAECore
import Vision

/// 1 本の動画を端末の中で解析する(Python の analyze.Analyzer.clip_file に相当)。
/// 2 fps で縮小したコマを取り出し、鮮明さ・明るさ・動き・顔(Vision)・場面の種類(Vision の画像分類)・見どころ
/// (iOS 18 の美しさの評価)・音の大きさを求める。CLIP の代わりに、色と配置の特徴(signature)で場面の切れ目を決める
final class VideoAnalyzer {
    /// 解析用の縮小(短辺の画素数。Python と同じ 360。鮮明さの基準値がこの大きさで決めてあるため)
    var shortSide = 360
    var fps = analysisFPS
    /// 場面の種類・見どころの判定を使うか(シミュレーターでは使えないことがある。失敗したら自動で止める)
    var useSemantics = true
    private var classifyAvailable = true
    private var aestheticsAvailable = true
    /// 使えた判定(画面とテストで確かめる)
    private(set) var semanticsUsed: Set<String> = []

    /// Vision の画像分類の名前 → Python の場面の種類(名前に含まれる語で決める。対応表は実機の分類結果で未確認)
    static let categoryKeywords: [String: [String]] = [
        "scenery": ["sky", "mountain", "sunset", "sunrise", "landscape", "horizon", "cliff", "canyon", "valley", "hill", "desert", "cloud"],
        "food": ["food", "meal", "dish", "dessert", "drink", "cake", "bread", "fruit", "coffee", "sushi", "pizza", "noodle", "salad",
                 "beverage", "wine", "beer", "ramen", "breakfast", "lunch", "dinner"],
        "people": ["people", "person", "adult", "child", "baby", "crowd", "portrait", "selfie", "teen", "girl", "boy", "woman", "man"],
        "city": ["city", "street", "building", "skyscraper", "architecture", "town", "urban", "bridge", "shop", "tower", "temple", "shrine"],
        "night": ["night", "fireworks", "illumination", "neon"],
        "nature": ["tree", "forest", "flower", "plant", "garden", "grass", "leaf", "park", "jungle", "blossom"],
        "water": ["water", "sea", "ocean", "beach", "lake", "river", "pool", "shore", "wave", "boat", "waterfall"],
        "transport": ["car", "train", "vehicle", "airplane", "aircraft", "airport", "station", "bus", "bicycle", "motorcycle", "road"],
        "indoor": ["interior", "room", "indoor", "furniture", "hallway", "office", "kitchen", "bedroom", "museum", "hotel"],
        "animal": ["animal", "dog", "cat", "bird", "fish", "pet", "horse", "mammal", "canine", "feline", "puppy", "kitten"],
        "sports": ["sport", "ball", "golf", "soccer", "tennis", "ski", "surf", "athlete", "stadium", "skate", "baseball", "basketball"],
        "event": ["concert", "stage", "festival", "performance", "party", "celebration", "musician"],
    ]

    static func categories(from observations: [(String, Float)]) -> [String: Double] {
        var cat: [String: Double] = [:]
        for (ident, conf) in observations where conf > 0.1 {
            // 名前を語に分けて、語ごとに比べる(「cat」が「catamaran」に当たらないように)。複数形も同じ語とみなす
            let words = Set(ident.lowercased().split { !$0.isLetter }.map(String.init))
            for (key, kws) in categoryKeywords where kws.contains(where: { words.contains($0) || words.contains($0 + "s") || words.contains($0 + "es") }) {
                cat[key, default: 0] += Double(conf)
            }
        }
        let sum = cat.values.reduce(0, +)
        return sum > 0 ? cat.mapValues { $0 / sum } : [:]
    }

    func analyze(url: URL, idx: Int, name: String, fallbackCreated: Double,
                 progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ClipAnalysis {
        let asset = AVURLAsset(url: url)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw VAEError.loadFailed(name)
        }
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else { throw VAEError.noVideoTrack(name) }
        let (natural, transform) = try await vt.load(.naturalSize, .preferredTransform)
        let shown = natural.applying(transform)
        let width = Int(abs(shown.width).rounded()), height = Int(abs(shown.height).rounded())
        let dur = duration.seconds
        guard dur.isFinite, dur > 0.2, width > 0, height > 0 else { throw VAEError.unreadableVideo(name) }
        let hasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        var created = fallbackCreated
        var createdSource = "order"
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
            created = date.timeIntervalSince1970
            createdSource = "metadata"
        }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let scale = Double(shortSide) / Double(min(width, height))
        let longSide = (Double(max(width, height)) * min(1.0, scale)).rounded()
        gen.maximumSize = CGSize(width: longSide, height: longSide)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)

        let n = max(1, Int(ceil(dur * fps - 1e-6)))
        var frames: [FrameStats] = []
        var emb: [[Double]] = []
        frames.reserveCapacity(n)
        var prevGray: GrayImage?
        var lastAppeal = 0.0, lastText = -1.0
        for i in 0..<n {
            try Task.checkCancellation()
            let t = min(Double(i) / fps, max(0, dur - 0.05))
            let cg: CGImage
            do {
                cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            } catch {
                if i == 0 { throw VAEError.unreadableVideo(name) }
                // 読めないコマ(動画の終わりの端など)は、前のコマと同じとして扱う
                if var last = frames.last, let e = emb.last {
                    last.t = Double(i) / fps
                    last.motion = 0
                    frames.append(last)
                    emb.append(e)
                }
                continue
            }
            guard let px = MediaIO.rgba(cg) else { throw VAEError.unreadableVideo(name) }
            let (gray, sat) = GrayImage.fromRGBA(px.bytes, width: px.width, height: px.height)
            let motion = prevGray.map { ImageMetrics.motion($0, gray) } ?? 0
            prevGray = gray
            let faces = detectFaces(cg)
            var cat: [String: Double] = [:]
            if useSemantics && classifyAvailable { cat = classify(cg) }
            if useSemantics && aestheticsAvailable && i % 2 == 0 {
                (lastAppeal, lastText) = await aesthetics(cg)               // 1 秒に 1 回(重いので)。間のコマは前の値
            }
            frames.append(FrameStats(
                t: Double(i) / fps, sharp: ImageMetrics.laplacianVariance(gray), bright: ImageMetrics.mean(gray), sat: sat,
                motion: motion, faces: faces.count, faceArea: faces.reduce(0) { $0 + $1.area }, faceBoxes: faces,
                appeal: lastAppeal, textMargin: lastText, cat: cat))
            emb.append(ImageMetrics.signature(rgba: px.bytes, width: px.width, height: px.height))
            progress(Double(i + 1) / Double(n) * 0.9)
        }
        // 音の大きさ(0.5 秒ごとの dBFS)
        if hasAudio, let a = try? await MediaIO.readPCM(asset: asset, start: 0, duration: nil, sampleRate: 8000, channels: 1) {
            let hop = Int(8000 / fps)
            for i in frames.indices {
                let lo = min(a.count, i * hop), hi = min(a.count, (i + 1) * hop)
                frames[i].loud = hi > lo ? Loudness.rmsDB(a[lo..<hi]) : -60
            }
        }
        progress(1.0)
        let shots = ShotDetector.shots(emb: emb, stats: frames)
        let cuts = ShotDetector.hardCuts(emb: emb, duration: dur)
        return ClipAnalysis(idx: idx, name: name, duration: dur, width: width, height: height, hasAudio: hasAudio,
                            created: created, createdSource: createdSource, frames: frames, emb: emb, shots: shots, cuts: cuts)
    }

    // MARK: - Vision

    private func detectFaces(_ cg: CGImage) -> [FaceBox] {
        let req = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        req.usesCPUOnly = true
        #endif
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        } catch {
            return []
        }
        return (req.results ?? []).map { o in
            let b = o.boundingBox
            return FaceBox(x0: Double(b.minX), x1: Double(b.maxX), area: Double(b.width * b.height))
        }
    }

    private func classify(_ cg: CGImage) -> [String: Double] {
        let req = VNClassifyImageRequest()
        #if targetEnvironment(simulator)
        req.usesCPUOnly = true
        #endif
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        } catch {
            classifyAvailable = false                // この端末では使えない: 以降は試さない
            return [:]
        }
        semanticsUsed.insert("classify")
        let obs = (req.results ?? []).prefix(30).map { ($0.identifier, $0.confidence) }
        return Self.categories(from: obs)
    }

    /// iOS 18 の美しさの評価。戻り値: (見どころ -1〜1, 文字だけの画面への近さ)。使えなければ (0, -1)
    private func aesthetics(_ cg: CGImage) async -> (Double, Double) {
        if #available(iOS 18.0, *) {
            do {
                let obs = try await CalculateImageAestheticsScoresRequest().perform(on: cg)
                semanticsUsed.insert("aesthetics")
                // 「実用の画像」(書類・画面写真など)は、撮った場面ではないので題字と同じく下げる(Q-18 の代わり)
                return (Double(obs.overallScore), obs.isUtility ? 0.12 : -1.0)
            } catch {
                aestheticsAvailable = false
                return (0, -1)
            }
        }
        aestheticsAvailable = false
        return (0, -1)
    }
}
