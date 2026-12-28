import AVFoundation
import CoreMedia
import Foundation
import SoundAnalysis
import Speech
import VAECore

/// 動画の中の会話を、端末の中だけで見つけて文字にする。
/// 1. 音の分類(SoundAnalysis の内蔵の分類器。許可は不要)で「会話」らしい区間を見つける
/// 2. 日本語の音声認識(SFSpeechRecognizer)を **端末内だけ** で使い(requiresOnDeviceRecognition = true)、語と時刻を得る。
///    端末に日本語の端末内モデルが無い・許可されていないときは使わない(音声を Apple のサーバーに送らない)
final class SpeechDetector {
    struct Result: Sendable {
        var speech: [[Double]] = []
        var words: [TranscriptWord] = []
        var sentences: [[Double]] = []
        var recognized = false
        var classified = false
        /// 音声認識を使えなかった理由(画面に出す)
        var note: String?
    }

    static let locale = Locale(identifier: "ja-JP")
    /// これより長い動画は、音声認識をせず、音の分類だけにする(時間がかかりすぎるため)
    static let maxRecognizeSeconds = 600.0
    /// 「会話」の確からしさの下限(音の分類)。実機の素材で未校正
    static let speechConfidence = 0.6

    /// 端末内の日本語の音声認識が使えるか(許可は別)
    static var onDeviceAvailable: Bool {
        guard let r = SFSpeechRecognizer(locale: locale) else { return false }
        return r.supportsOnDeviceRecognition
    }

    static var authorized: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }

    /// 音声認識の許可を求める(利用者が字幕を選んで「AI で編集する」を押したときだけ呼ぶ)
    static func requestAuthorization() async -> Bool {
        if authorized { return true }
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return false }
        return await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    /// 音声認識が使えない理由。使えるなら nil
    static func unavailableReason() -> String? {
        if !onDeviceAvailable { return "この端末では日本語の音声認識（端末内）が使えないため、字幕は付けていません" }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return nil
        case .notDetermined: return "音声認識が許可されていないため、字幕は付けていません"
        default: return "音声認識が許可されていないため、字幕は付けていません（設定アプリで許可できます）"
        }
    }

    var recognize = true

    func analyze(asset: AVAsset, duration: Double, workDir: URL) async -> Result {
        var out = Result()
        let audioURL = workDir.appendingPathComponent("speech-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let perf = PerfStats.shared
        let exportTok = perf.begin("analyze.speech.exportMono")
        do {
            guard try await MediaIO.exportMono(asset: asset, sampleRate: 16000, to: audioURL) else { return out }
        } catch {
            return out
        }
        perf.end(exportTok)
        var voiced: [[Double]] = []
        let classifyTok = perf.begin("analyze.speech.classify")
        if let v = Self.classify(url: audioURL) {
            voiced = v
            out.classified = true
        }
        perf.end(classifyTok)
        if recognize {
            if let reason = Self.unavailableReason() {
                out.note = reason
            } else if duration > Self.maxRecognizeSeconds {
                out.note = "10分を超える動画には、字幕を付けていません"
            } else {
                let recTok = perf.begin("analyze.speech.recognize")
                do {
                    out.words = try await Self.transcribe(url: audioURL, timeout: max(60, duration * 3))
                    out.recognized = true
                } catch {
                    out.note = "音声認識に失敗したため、字幕は付けていません"
                }
                perf.end(recTok)
            }
        }
        out.sentences = SpeechIntervals.sentences(out.words)
        out.speech = SpeechIntervals.combine(words: out.words, voiced: voiced)
        return out
    }

    // MARK: - 音の分類(会話らしい区間)

    private final class Collector: NSObject, SNResultsObserving {
        var spans: [[Double]] = []
        let threshold: Double
        init(threshold: Double) { self.threshold = threshold }
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult,
                  let c = r.classification(forIdentifier: "speech"), c.confidence >= threshold else { return }
            let a = r.timeRange.start.seconds, b = (r.timeRange.start + r.timeRange.duration).seconds
            if a.isFinite && b.isFinite && b > a { spans.append([a, b]) }
        }
        func request(_ request: SNRequest, didFailWithError error: Error) {}
        func requestDidComplete(_ request: SNRequest) {}
    }

    /// 会話らしい区間。使えなければ nil
    static func classify(url: URL) -> [[Double]]? {
        do {
            let analyzer = try SNAudioFileAnalyzer(url: url)
            let req = try SNClassifySoundRequest(classifierIdentifier: .version1)
            // 窓の長さの既定は約 3 秒で、会話の前後の無音まで会話に含めてしまう(CI で確認)。1 秒に近い長さにする
            let want = CMTime(seconds: 1.0, preferredTimescale: 1000)
            switch req.windowDurationConstraint {
            case .durationRange(let range):
                req.windowDuration = CMTimeClampToRange(want, range: range)
            case .enumeratedDurations(let all):
                var best: CMTime?
                for d in all where d.isValid && d.seconds > 0 {
                    if best == nil || abs(d.seconds - 1.0) < abs(best!.seconds - 1.0) { best = d }
                }
                if let best { req.windowDuration = best }
            @unknown default:
                break
            }
            req.overlapFactor = 0.5
            let obs = Collector(threshold: speechConfidence)
            try analyzer.add(req, withObserver: obs)
            analyzer.analyze()
            // 分類の窓(約 1 秒)の端は会話の外のことがあるので、つなげてから両端を少し内側に寄せる
            return SpeechIntervals.merge(obs.spans, gap: 0.3, minLen: 0.6).map { [$0[0] + 0.15, $0[1] - 0.15] }
        } catch {
            return nil
        }
    }

    // MARK: - 音声認識(端末内だけ)

    /// 1 回だけ結果を返すための印と、止めるための認識の処理(別々のキューから触る)
    final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var task: SFSpeechRecognitionTask?
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
        func set(_ t: SFSpeechRecognitionTask) {
            lock.lock()
            task = t
            lock.unlock()
        }
        func cancel() {
            lock.lock()
            let t = task
            lock.unlock()
            t?.cancel()
        }
    }

    static func transcribe(url: URL, timeout: Double) async throws -> [TranscriptWord] {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw VAEError.renderFailed("音声認識が使えません")
        }
        recognizer.queue = OperationQueue()
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.requiresOnDeviceRecognition = true                 // 音声を端末の外に送らない(リリースの方針)
        req.shouldReportPartialResults = false
        req.taskHint = .dictation
        req.addsPunctuation = true
        let pending = Pending()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<[TranscriptWord], Error>) in
                let t = recognizer.recognitionTask(with: req) { result, error in
                    if let result, result.isFinal {
                        if pending.claim() { c.resume(returning: SpeechDetector.words(from: result.bestTranscription)) }
                    } else if let error {
                        let ns = error as NSError
                        if pending.claim() {
                            // 「音声が見つからない」は失敗ではなく、会話が無いだけ
                            if ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 203) {
                                c.resume(returning: [])
                            } else {
                                c.resume(throwing: error)
                            }
                        }
                    }
                }
                pending.set(t)
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if pending.claim() {
                        pending.cancel()
                        c.resume(throwing: VAEError.renderFailed("音声認識が時間内に終わりませんでした"))
                    }
                }
            }
        } onCancel: {
            pending.cancel()
        }
    }

    /// 認識結果の区切り(segments)を語にする。句読点は書式つきの文字列(formattedString)の、区切りの間にあるものを語の後ろに付ける
    static func words(from t: SFTranscription) -> [TranscriptWord] {
        let full = t.formattedString as NSString
        let segs = t.segments
        var out: [TranscriptWord] = []
        for (i, s) in segs.enumerated() {
            var text = s.substring
            let end = s.substringRange.location + s.substringRange.length
            let next = i + 1 < segs.count ? segs[i + 1].substringRange.location : full.length
            if next > end, end >= 0, next <= full.length {
                let between = full.substring(with: NSRange(location: end, length: next - end))
                let marks = between.filter { "、。？！?!,.".contains($0) }
                text += marks.replacingOccurrences(of: ",", with: "、").replacingOccurrences(of: ".", with: "。")
            }
            let conf = Double(s.confidence)
            out.append(TranscriptWord(s: s.timestamp, e: s.timestamp + max(0.05, s.duration), w: text, p: conf > 0 ? conf : nil))
        }
        return out
    }
}
