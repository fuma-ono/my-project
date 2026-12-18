import AVFoundation
import CoreGraphics
import Foundation

/// 音声の読み書きと画像の画素の取り出し(AVFoundation に依存する小さな部品)
enum MediaIO {
    /// 音声を Float(チャンネルが交互)で読む。音声が無ければ nil。足りない分は 0 で埋めて、ちょうど duration 秒にする
    static func readPCM(asset: AVAsset, start: Double, duration: Double?, sampleRate: Int, channels: Int) async throws -> [Float]? {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        let s = CMTime(seconds: max(0, start), preferredTimescale: 48000)
        if let duration {
            reader.timeRange = CMTimeRange(start: s, duration: CMTime(seconds: max(0.01, duration), preferredTimescale: 48000))
        } else {
            reader.timeRange = CMTimeRange(start: s, duration: .positiveInfinity)
        }
        guard reader.startReading() else { throw reader.error ?? VAEError.renderFailed("音声を読めません") }
        var samples: [Float] = []
        if let duration { samples.reserveCapacity(Int(duration * Double(sampleRate)) * channels + 1024) }
        while let sb = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            guard len > 0 else { continue }
            var chunk = [Float](repeating: 0, count: len / MemoryLayout<Float>.size)
            let st = chunk.withUnsafeMutableBytes { buf in
                CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: buf.count, destination: buf.baseAddress!)
            }
            if st == kCMBlockBufferNoErr { samples += chunk }
        }
        if reader.status == .failed { throw reader.error ?? VAEError.renderFailed("音声を読めません") }
        if let duration {
            let want = Int((duration * Double(sampleRate)).rounded()) * channels
            if samples.count < want { samples += [Float](repeating: 0, count: want - samples.count) }
            if samples.count > want { samples.removeLast(samples.count - want) }
        }
        return samples
    }

    /// 48 kHz ステレオ(交互)の Float を、無圧縮の CAF に書く(書き出しのときに AAC にする)
    static func writeCAF(_ interleaved: [Float], sampleRate: Int, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 2, interleaved: false) else {
            throw VAEError.renderFailed("音声の形式を作れません")
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = interleaved.count / 2
        let chunk = 65536
        var pos = 0
        while pos < frames {
            let n = min(chunk, frames - pos)
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
                  let ch = buf.floatChannelData else { throw VAEError.renderFailed("音声の準備に失敗") }
            for i in 0..<n {
                ch[0][i] = interleaved[2 * (pos + i)]
                ch[1][i] = interleaved[2 * (pos + i) + 1]
            }
            buf.frameLength = AVAudioFrameCount(n)
            try file.write(from: buf)
            pos += n
        }
    }

    /// CGImage を RGBA(8 bit)の画素にする
    static func rgba(_ image: CGImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (bytes, w, h) : nil
    }
}
