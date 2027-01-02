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

    /// 会話の検出・文字起こし(nil なら行わない)。workDir は一時ファイルの置き場
    var speechDetector: SpeechDetector?
    var workDir: URL = FileManager.default.temporaryDirectory
    /// 同時に Vision で調べるフレームの数(端末の速さとメモリの釣り合い)
    var parallel = 3
    /// 会話の検出の結果(画面とテストで確かめる)
    private(set) var speechNotes: [String] = []
    private(set) var speechRecognizedClips = 0
    private(set) var speechClassifiedClips = 0
    /// Vision の特徴量を使えたか
    private(set) var featuresUsed = false

    /// 端末で使えなかった判定を覚えておく(別々のタスクから触る)。
    /// 1 回の失敗では止めない(メモリが一時的に足りない・裏に回ったなどで失敗することがある)。続けて maxFailures 回失敗したら止める
    final class Flags: @unchecked Sendable {
        static let maxFailures = 3
        private let lock = NSLock()
        private var off: Set<String> = []
        private var failures: [String: Int] = [:]
        private var used: Set<String> = []
        func isOn(_ k: String) -> Bool { lock.lock(); defer { lock.unlock() }; return !off.contains(k) }
        /// この端末では使えないと分かったもの(以降は試さない)
        func disable(_ k: String) { lock.lock(); off.insert(k); lock.unlock() }
        /// 失敗を数える。続けて maxFailures 回になったら止める
        func fail(_ k: String) {
            lock.lock()
            failures[k, default: 0] += 1
            if failures[k]! >= Self.maxFailures { off.insert(k) }
            lock.unlock()
        }
        func markUsed(_ k: String) { lock.lock(); used.insert(k); failures[k] = 0; lock.unlock() }
        func failureCount(_ k: String) -> Int { lock.lock(); defer { lock.unlock() }; return failures[k] ?? 0 }
        var usedSet: Set<String> { lock.lock(); defer { lock.unlock() }; return used }
    }
    let flags = Flags()

    /// 1 フレームの Vision の結果
    struct VisionOut: Sendable {
        var faces: [FaceBox] = []
        var cat: [String: Double] = [:]
        var appeal: (Double, Double)?
        var feature: [Double]?
    }

    /// これより短い動画は使わない(秒)。画面では「短すぎる動画（1秒未満）は使えません」
    static let minDuration = 1.0

    func analyze(url: URL, idx: Int, name: String, fallbackCreated: Double,
                 progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ClipAnalysis {
        let perf = PerfStats.shared
        let openTok = perf.begin("analyze.open")
        let asset = AVURLAsset(url: url)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw VAEError.loadFailed(name)
        }
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else { throw VAEError.noVideoTrack(name) }
        let (natural, transform, trackRange) = try await vt.load(.naturalSize, .preferredTransform, .timeRange)
        let shown = natural.applying(transform)
        let width = Int(abs(shown.width).rounded()), height = Int(abs(shown.height).rounded())
        // 長さは映像の終わりまで(音声の方が長い動画では、動画全体の長さを使うと、映像の無い所を区間に選んでしまう)
        let trackEnd = trackRange.end.seconds
        let dur = trackEnd.isFinite && trackEnd > 0 ? min(trackEnd, duration.seconds.isFinite ? duration.seconds : trackEnd) : duration.seconds
        guard dur.isFinite, dur > 0, width > 0, height > 0 else { throw VAEError.unreadableVideo(name) }
        guard dur >= Self.minDuration else { throw VAEError.tooShort(name) }
        let hasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        var created = fallbackCreated
        var createdSource = "order"
        var utc: Date?
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
            created = date.timeIntervalSince1970
            createdSource = "metadata"
            utc = date
        }
        let captureDate = TitlePlanner.captureDay(quickTime: await Self.quickTimeCreationDate(asset), utc: utc)?.iso

        perf.end(openTok)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let scale = Double(shortSide) / Double(min(width, height))
        let longSide = (Double(max(width, height)) * min(1.0, scale)).rounded()
        gen.maximumSize = CGSize(width: longSide, height: longSide)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)

        let n = max(1, Int(ceil(dur * fps - 1e-6)))
        let times = (0..<n).map { i in CMTime(seconds: min(Double(i) / fps, max(0, dur - 0.05)), preferredTimescale: 600) }

        var frames: [FrameStats] = []
        var emb: [[Double]] = []
        var feats: [[Double]] = []
        frames.reserveCapacity(n)
        var prevGray: GrayImage?
        var lastAppeal = 0.0, lastText = -1.0
        var lastFeature: [Double]?
        var decoded = 0                                                 // 取り出せたコマの数
        let semantics = useSemantics
        let flags = self.flags
        let overlap = overlapDecode

        // まとめて取り出したフレームを、順番どおりに処理する(Vision は数枚ずつ並行に)
        func process(_ batch: [(Int, CGImage?)]) async throws {
            let items = batch.compactMap { b in b.1.map { (b.0, $0) } }
            var visions: [Int: VisionOut]
            var appeals: [Int: (Double, Double)?]
            if overlap {
                // 顔・分類(Vision の同期の処理)と美しさの評価(async の API)は互いに関係ないので、同時に進める(結果は同じ)
                let visionTok = perf.begin("analyze.vision")
                async let v = Self.visionBatch(items, semantics: semantics, flags: flags)
                let aesTok = perf.begin("analyze.aesthetics")
                appeals = await Self.aestheticsBatch(items, semantics: semantics, flags: flags)
                perf.end(aesTok)
                visions = await v
                perf.end(visionTok)
            } else {
                let visionTok = perf.begin("analyze.vision")
                visions = await Self.visionBatch(items, semantics: semantics, flags: flags)
                perf.end(visionTok)
                let aesTok = perf.begin("analyze.aesthetics")
                appeals = await Self.aestheticsBatch(items, semantics: semantics, flags: flags)
                perf.end(aesTok)
            }
            // iOS 18 の美しさの評価は、1 秒に 1 回(偶数のコマ)
            for (i, a) in appeals { visions[i, default: VisionOut()].appeal = a }
            let metricsTok = perf.begin("analyze.metrics")
            defer { perf.end(metricsTok) }
            for (i, cg0) in batch {
                try Task.checkCancellation()
                guard let cg = cg0, let px = MediaIO.rgba(cg) else {
                    // 読めないコマ(動画の終わりの端など)は、前のコマと同じとして扱う
                    if decoded > 0, var last = frames.last, let e = emb.last {
                        last.t = Double(i) / fps
                        last.motion = 0
                        frames.append(last)
                        emb.append(e)
                        if let f = feats.last { feats.append(f) }
                    } else {
                        // 最初のコマが取り出せない(映像が少し遅れて始まる動画など): 前は動画ごと「読み取れません」にしていた。
                        // 黒いコマとして扱う(書き出しでも黒く映るので、使えない映像として選ばれない)。1 コマも読めなければ下で投げる
                        if frames.count >= Self.maxLeadingBlankFrames { throw VAEError.unreadableVideo(name) }   // 壊れた動画を最後まで試さない
                        let blank = Self.blankFrame(t: Double(i) / fps)
                        frames.append(blank.stats)
                        emb.append(blank.signature)
                    }
                    continue
                }
                decoded += 1
                let (gray, sat) = GrayImage.fromRGBA(px.bytes, width: px.width, height: px.height)
                let motion = prevGray.map { ImageMetrics.motion($0, gray) } ?? 0
                prevGray = gray
                let v = visions[i] ?? VisionOut()
                if let a = v.appeal { (lastAppeal, lastText) = a }
                if let f = v.feature { lastFeature = f }
                frames.append(FrameStats(
                    t: Double(i) / fps, sharp: ImageMetrics.laplacianVariance(gray), bright: ImageMetrics.mean(gray), sat: sat,
                    motion: motion, faces: v.faces.count, faceArea: v.faces.reduce(0) { $0 + $1.area }, faceBoxes: v.faces,
                    appeal: lastAppeal, textMargin: lastText, cat: v.cat, brightGrid: ImageMetrics.brightGrid(gray)))
                emb.append(ImageMetrics.signature(rgba: px.bytes, width: px.width, height: px.height))
                if let f = lastFeature { feats.append(f) }               // 1 秒に 1 回求め、間のコマは前の値(同じ配列を共有するのでメモリは増えない)
                progress(Double(frames.count) / Double(n) * 0.75)
            }
        }

        // コマは 1 枚ずつ取り出し(images(for:) の非同期の列は、CI のシミュレーターで終わらないことがあったため使わない)、
        // Vision の処理だけを数枚まとめて並行に行う
        let size = max(1, parallel)
        let chunks: [[(Int, CMTime)]] = stride(from: 0, to: times.count, by: size).map { s in
            (s..<min(times.count, s + size)).map { ($0, times[$0]) }
        }
        let generator = ImageGeneratorRef(generator: gen)
        if overlapDecode {
            // 次のまとまりのコマを取り出す間に、今のまとまりを調べる(取り出す順番・時刻は同じなので、結果も同じ)
            var next: Task<[(Int, CGImage?)], Never>? = chunks.first.map { c in Task { await Self.decode(c, generator) } }
            defer { next?.cancel() }
            for k in chunks.indices {
                try Task.checkCancellation()
                guard let current = next else { break }
                let batch = await current.value
                next = k + 1 < chunks.count ? Task { [c = chunks[k + 1]] in await Self.decode(c, generator) } : nil
                try await process(batch)
            }
        } else {
            for c in chunks {
                try Task.checkCancellation()
                try await process(await Self.decode(c, generator))
            }
        }
        if frames.isEmpty || decoded == 0 { throw VAEError.unreadableVideo(name) }
        if feats.count != frames.count { feats = [] } else { featuresUsed = true }

        // 音の大きさ(0.5 秒ごとの dBFS)。長い動画でも全体をメモリに載せないよう、少しずつ読む
        let loudTok = perf.begin("analyze.loudness")
        if hasAudio, let loud = try? await MediaIO.loudness(asset: asset, hop: 1.0 / fps, count: frames.count) {
            for i in frames.indices where i < loud.count { frames[i].loud = loud[i] }
        }
        perf.end(loudTok)
        progress(0.8)
        // 会話(端末の中だけ)
        var speech = SpeechDetector.Result()
        if hasAudio, let det = speechDetector {
            speech = await det.analyze(asset: asset, duration: dur, workDir: workDir)
            if speech.recognized { speechRecognizedClips += 1 }
            if speech.classified { speechClassifiedClips += 1 }
            if let note = speech.note, !speechNotes.contains(note) { speechNotes.append(note) }
        }
        progress(1.0)
        let shotTok = perf.begin("analyze.shots")
        let shots = ShotDetector.shots(emb: emb, stats: frames)
        let cuts = ShotDetector.hardCuts(emb: emb, duration: dur)
        perf.end(shotTok)
        semanticsUsed = semanticsUsed.union(flags.usedSet)
        return ClipAnalysis(idx: idx, name: name, duration: dur, width: width, height: height, hasAudio: hasAudio,
                            created: created, createdSource: createdSource, frames: frames, emb: emb, shots: shots, cuts: cuts,
                            speech: speech.speech, words: speech.words, tsegments: speech.sentences, captureDate: captureDate,
                            features: feats)
    }

    /// 最初からこの数のコマ(2 fps で 5 秒)が続けて取り出せなければ、読めない動画とする
    static let maxLeadingBlankFrames = 10

    /// 取り出せない最初のコマの代わり: 真っ黒のコマの指標と色の特徴
    static func blankFrame(t: Double) -> (stats: FrameStats, signature: [Double]) {
        let w = 64, h = 36
        let bytes = [UInt8](repeating: 0, count: w * h * 4)
        let (gray, sat) = GrayImage.fromRGBA(bytes, width: w, height: h)
        let stats = FrameStats(t: t, sharp: ImageMetrics.laplacianVariance(gray), bright: ImageMetrics.mean(gray), sat: sat,
                               motion: 0, brightGrid: ImageMetrics.brightGrid(gray))
        return (stats, ImageMetrics.signature(rgba: bytes, width: w, height: h))
    }

    /// 解析のコマを、次のまとまりを先に取り出しながら調べ、顔・分類と美しさの評価を同時に進める
    /// (false = 1 つずつ順番に、前の形。結果は同じ。速さのテストで比べる)
    var overlapDecode = true

    /// コマの取り出し(AVAssetImageGenerator は Sendable ではない)を別のタスクに渡す入れ物。
    /// 安全な理由: 取り出しは 1 度に 1 つのタスクだけが行い(前のまとまりを待ってから次を始める)、image(at:) はどのスレッドから呼んでもよい
    struct ImageGeneratorRef: @unchecked Sendable {
        let generator: AVAssetImageGenerator
    }

    /// iOS 18 の美しさの評価を、1 秒に 1 回(偶数のコマ)、順番に。値は (見どころ, 文字だけの画面への近さ)、使えなければ nil
    static func aestheticsBatch(_ items: [(Int, CGImage)], semantics: Bool, flags: Flags) async -> [Int: (Double, Double)?] {
        var out: [Int: (Double, Double)?] = [:]
        for (i, cg) in items where i % 2 == 0 && semantics && flags.isOn("aesthetics") {
            out[i] = await aesthetics(cg, flags: flags)
        }
        return out
    }

    /// 時刻の順にコマを取り出す(取り出せないコマは nil)
    static func decode(_ chunk: [(Int, CMTime)], _ g: ImageGeneratorRef) async -> [(Int, CGImage?)] {
        var out: [(Int, CGImage?)] = []
        out.reserveCapacity(chunk.count)
        for (i, t) in chunk {
            if Task.isCancelled { break }
            let tok = PerfStats.shared.begin("analyze.decodeFrames")
            let cg = try? await g.generator.image(at: t).image
            PerfStats.shared.end(tok)
            out.append((i, cg))
        }
        return out
    }

    /// iPhone の動画の撮影日時(撮った場所の時差つきの文字列、com.apple.quicktime.creationdate)
    static func quickTimeCreationDate(_ asset: AVAsset) async -> String? {
        guard let items = try? await asset.loadMetadata(for: .quickTimeMetadata) else { return nil }
        for it in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .quickTimeMetadataCreationDate) {
            if let s = try? await it.load(.stringValue) { return s }
        }
        return nil
    }

    // MARK: - Vision

    /// Vision の同期の処理(顔・分類・特徴量)は、Swift の並行処理のスレッドではなく専用のキューで行う。
    /// 同期の perform で並行処理のスレッドをふさぐと、スレッドの少ない端末(CI の仮想マシンなど)で止まることがあるため
    static let visionQueue = DispatchQueue(label: "vae.vision", qos: .userInitiated)

    final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var v: [Int: VisionOut] = [:]
        func set(_ i: Int, _ x: VisionOut) { lock.lock(); v[i] = x; lock.unlock() }
        var value: [Int: VisionOut] { lock.lock(); defer { lock.unlock() }; return v }
    }

    static func visionBatch(_ items: [(Int, CGImage)], semantics: Bool, flags: Flags) async -> [Int: VisionOut] {
        guard !items.isEmpty else { return [:] }
        return await withCheckedContinuation { (c: CheckedContinuation<[Int: VisionOut], Never>) in
            visionQueue.async {
                let out = Results()
                DispatchQueue.concurrentPerform(iterations: items.count) { k in
                    let (i, cg) = items[k]
                    out.set(i, vision(cg, index: i, semantics: semantics, flags: flags))
                }
                c.resume(returning: out.value)
            }
        }
    }

    static func vision(_ cg: CGImage, index i: Int, semantics: Bool, flags: Flags) -> VisionOut {
        var v = VisionOut()
        v.faces = detectFaces(cg)
        if semantics && flags.isOn("classify") { v.cat = classify(cg, flags: flags) }
        if i % 2 == 0 && flags.isOn("featurePrint") { v.feature = featurePrint(cg, flags: flags) }   // 1 秒に 1 回(重いので)
        return v
    }

    static func detectFaces(_ cg: CGImage) -> [FaceBox] {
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

    static func classify(_ cg: CGImage, flags: Flags) -> [String: Double] {
        let req = VNClassifyImageRequest()
        #if targetEnvironment(simulator)
        req.usesCPUOnly = true
        #endif
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        } catch {
            flags.fail("classify")                   // 続けて何度も失敗したら、この端末では使えないとみなして止める
            return [:]
        }
        flags.markUsed("classify")
        let obs = (req.results ?? []).prefix(30).map { ($0.identifier, $0.confidence) }
        return categories(from: obs)
    }

    /// 場面の見た目の特徴量(Vision。長さ 1 にそろえる)。使えなければ nil
    static func featurePrint(_ cg: CGImage, flags: Flags) -> [Double]? {
        guard featurePrintDistinguishes else {
            flags.disable("featurePrint")            // 画像の違いを表さない端末(CI のシミュレーター): 使わない
            return nil
        }
        guard let v = rawFeaturePrint(cg) else {
            flags.fail("featurePrint")
            return nil
        }
        flags.markUsed("featurePrint")
        return v
    }

    static func rawFeaturePrint(_ cg: CGImage) -> [Double]? {
        let req = VNGenerateImageFeaturePrintRequest()
        req.imageCropAndScaleOption = .scaleFill
        #if targetEnvironment(simulator)
        req.usesCPUOnly = true
        #endif
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        } catch {
            return nil
        }
        guard let obs = req.results?.first else { return nil }
        return featureVector(obs)
    }

    /// 特徴量が画像の違いを表しているかを、はっきり違う 2 枚の絵で 1 回だけ確かめる。
    /// CI のシミュレーターでは、どの画像にも同じ値が返った(近さ 1.0)。そのような端末では特徴量を使わず、色の特徴にする
    static let featurePrintDistinguishes: Bool = {
        guard let a = checkImage(0), let b = checkImage(1),
              let fa = rawFeaturePrint(a), let fb = rawFeaturePrint(b), fa.count == fb.count else { return false }
        let cos = zip(fa, fb).reduce(0) { $0 + $1.0 * $1.1 }
        return cos < 0.995
    }()

    static func checkImage(_ kind: Int) -> CGImage? {
        let w = 160, h = 120
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if kind == 0 {
            // 青い空と緑の地面、黄色い丸
            ctx.setFillColor(CGColor(red: 0.35, green: 0.6, blue: 0.95, alpha: 1)); ctx.fill(CGRect(x: 0, y: 50, width: w, height: 70))
            ctx.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.2, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: 50))
            ctx.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 100, y: 75, width: 30, height: 30))
        } else {
            // 暗い背景に赤と白の縞
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for i in stride(from: 0, to: w, by: 20) {
                ctx.setFillColor(i % 40 == 0 ? CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: i, y: 20, width: 10, height: 80))
            }
        }
        return ctx.makeImage()
    }

    static func featureVector(_ obs: VNFeaturePrintObservation) -> [Double]? {
        let n = obs.elementCount
        guard n > 0 else { return nil }
        var v: [Double]
        switch obs.elementType {
        case .float:
            v = obs.data.withUnsafeBytes { raw in Array(raw.bindMemory(to: Float.self).prefix(n)).map { Double($0) } }
        case .double:
            v = obs.data.withUnsafeBytes { raw in Array(raw.bindMemory(to: Double.self).prefix(n)) }
        default:
            return nil
        }
        let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
        guard norm > 1e-9, norm.isFinite else { return nil }
        return v.map { $0 / norm }
    }

    /// iOS 18 の美しさの評価。戻り値: (見どころ -1〜1, 文字だけの画面への近さ)。使えなければ nil
    static func aesthetics(_ cg: CGImage, flags: Flags) async -> (Double, Double)? {
        if #available(iOS 18.0, *) {
            do {
                let obs = try await CalculateImageAestheticsScoresRequest().perform(on: cg)
                flags.markUsed("aesthetics")
                // 「実用の画像」(書類・画面写真など)は、撮った場面ではないので題字と同じく下げる(Q-18 の代わり)
                return (Double(obs.overallScore), obs.isUtility ? 0.12 : -1.0)
            } catch {
                flags.fail("aesthetics")
                return nil
            }
        }
        flags.disable("aesthetics")
        return nil
    }
}
