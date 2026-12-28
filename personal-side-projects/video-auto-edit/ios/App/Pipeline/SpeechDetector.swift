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
        reason(onDevice: onDeviceAvailable, status: SFSpeechRecognizer.authorizationStatus())
    }

    /// 音声認識が使えない理由(端末内の認識が使えるか・許可の状態から)。使えるなら nil。
    /// 「制限」(スクリーンタイム・管理された端末)は設定アプリの許可では変えられないので、許可を勧めない
    static func reason(onDevice: Bool, status: SFSpeechRecognizerAuthorizationStatus) -> String? {
        if !onDevice { return "この端末では日本語の音声認識（端末内）が使えないため、字幕は付けていません" }
        switch status {
        case .authorized: return nil
        case .notDetermined: return "音声認識が許可されていないため、字幕は付けていません"
        case .restricted: return "この端末では音声認識が制限されているため、字幕は付けていません"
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
                    let r = try await Self.transcribeInChunks(url: audioURL, duration: duration, voiced: voiced, workDir: workDir)
                    out.words = r.words
                    out.recognized = true
                    if r.failedChunks > 0 { out.note = Self.partialFailureNote }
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

    // MARK: - 長い音声を分けて認識する

    /// 端末内の音声認識に 1 度に渡す長さの上限(秒)。長い音声は会話の切れ目で分けて、順に認識する。
    /// (1 度に長い音声を渡すと、途中で止まる・失敗すると全体の字幕が無くなる・時間切れまでの待ちが長い。実機で確かめる)
    static let chunkMax = 55.0
    /// 上限の前のこの秒数の中で、会話の切れ目を探す(無ければ上限で切る)
    static let chunkSearch = 20.0
    static let partialFailureNote = "音声認識に失敗した部分があり、その部分には字幕を付けていません"

    /// 音声を認識する区間(秒)に分ける。会話らしい区間(voiced)の外で切る。外が無ければ上限で切る
    static func chunks(duration: Double, voiced: [[Double]], maxLen: Double = chunkMax,
                       search: Double = chunkSearch) -> [(start: Double, end: Double)] {
        guard duration.isFinite, duration > 0 else { return [] }
        let len = max(1, maxLen)
        let back = min(max(0, search), len * 0.8)
        func inside(_ t: Double) -> [Double]? { voiced.first { $0.count >= 2 && $0[0] < t && t < $0[1] } }
        var out: [(start: Double, end: Double)] = []
        var start = 0.0
        while duration - start > len {
            let limit = start + len
            let earliest = limit - back
            var cut = limit
            var t = limit
            // limit が会話の中なら、その会話の始まりまで戻る(重なる会話はたどる)。探す範囲の外に出たら上限で切る
            while let span = inside(t) {
                t = span[0]
                if t <= earliest { break }
            }
            if t > earliest && inside(t) == nil { cut = t }
            out.append((start, cut))
            start = cut
        }
        out.append((start, duration))
        return out
    }

    /// 音声ファイルの一部(秒)を別のファイルに写す(同じ形式)
    static func extract(from url: URL, start: Double, end: Double, to dst: URL) throws {
        try? FileManager.default.removeItem(at: dst)
        let src = try AVAudioFile(forReading: url)
        let format = src.processingFormat
        let sr = format.sampleRate
        let a = max(0, min(src.length, AVAudioFramePosition((start * sr).rounded())))
        let b = max(a, min(src.length, AVAudioFramePosition((end * sr).rounded())))
        src.framePosition = a
        let out = try AVAudioFile(forWriting: dst, settings: src.fileFormat.settings, commonFormat: format.commonFormat,
                                  interleaved: format.isInterleaved)
        let cap: AVAudioFrameCount = 32768
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { throw VAEError.renderFailed("音声の準備に失敗") }
        var left = b - a
        while left > 0 {
            try src.read(into: buf, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(cap), left)))
            if buf.frameLength == 0 { break }
            try out.write(from: buf)
            left -= AVAudioFramePosition(buf.frameLength)
        }
    }

    /// 認識した区間の語の時刻を、元の音声の中の時刻にする
    static func offset(_ words: [TranscriptWord], by start: Double) -> [TranscriptWord] {
        words.map { w in
            var x = w
            x.s += start
            x.e += start
            return x
        }
    }

    /// 長い音声を区間に分けて認識する。1 つの区間が失敗しても、ほかの区間の字幕は残す(すべて失敗したら投げる)。
    /// 短い音声(1 区間)は、前と同じく 1 度に認識する
    static func transcribeInChunks(url: URL, duration: Double, voiced: [[Double]],
                                   workDir: URL) async throws -> (words: [TranscriptWord], failedChunks: Int) {
        let parts = chunks(duration: duration, voiced: voiced)
        if parts.count <= 1 {
            let w = try await transcribe(url: url, timeout: max(60, duration * 3))
            return (w, 0)
        }
        var words: [TranscriptWord] = []
        var failed = 0
        var lastError: Error?
        for (k, p) in parts.enumerated() {
            try Task.checkCancellation()
            let part = workDir.appendingPathComponent("speech-part-\(UUID().uuidString)-\(k).caf")
            defer { try? FileManager.default.removeItem(at: part) }
            do {
                try extract(from: url, start: p.start, end: p.end, to: part)
                let w = try await transcribe(url: part, timeout: max(60, (p.end - p.start) * 3))
                words += offset(w, by: p.start)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                failed += 1
                lastError = error
            }
        }
        if failed == parts.count, let lastError { throw lastError }
        return (words, failed)
    }

    // MARK: - 音声認識(端末内だけ)

    /// 1 回だけ結果を返すための印と、止めるための認識の処理(別々のキューから触る)。
    /// 止めたのが認識の処理を渡す前でも、渡したときに止める(前は、その間に止めると、時間切れまで待ち続けた)
    final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var cancelled = false
        private var task: SpeechRecognitionCancelling?
        private var continuation: CheckedContinuation<[TranscriptWord], Error>?
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        /// 結果を返す先(止めたときに、認識の知らせを待たずに返す)
        func attach(_ c: CheckedContinuation<[TranscriptWord], Error>) {
            lock.lock()
            continuation = c
            lock.unlock()
        }
        func set(_ t: SpeechRecognitionCancelling) {
            lock.lock()
            if cancelled {
                lock.unlock()
                t.cancel()
                return
            }
            task = t
            lock.unlock()
        }
        func cancel() {
            lock.lock()
            cancelled = true
            let t = task
            let c = continuation
            lock.unlock()
            t?.cancel()
            // 止めた後に認識の知らせが来ないことがあっても、時間切れまで待たせない
            if let c, claim() { c.resume(throwing: CancellationError()) }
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
                pending.attach(c)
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
                if pending.isCancelled, pending.claim() {
                    // 認識を始める前・始めた直後に止めた: 認識の知らせを待たずに、すぐ返す
                    c.resume(throwing: CancellationError())
                }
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
}

/// 認識の処理を止める口(テストでは代わりのものを渡す)
protocol SpeechRecognitionCancelling: AnyObject {
    func cancel()
}

extension SFSpeechRecognitionTask: SpeechRecognitionCancelling {}

extension SpeechDetector {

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
