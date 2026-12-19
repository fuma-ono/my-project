import AVFoundation
import Foundation

/// 利用者に見せるエラー(日本語)
enum VAEError: LocalizedError, Equatable {
    case noVideosSelected
    case loadFailed(String)
    case noVideoTrack(String)
    case unreadableVideo(String)
    case noUsableScenes
    case renderFailed(String)
    case exportFailed(String)
    case cancelled
    case photoAccessDenied
    case saveFailed(String)
    /// アプリが裏に回ったので止めた(画面の自動ロック・ほかのアプリへの切り替え)
    case backgrounded
    /// 電話・ほかのアプリなどで、映像・音声の処理が中断された(AVFoundation の中断のエラー)
    case interrupted
    /// 端末の空き容量が足りない
    case diskFull

    var errorDescription: String? {
        switch self {
        case .noVideosSelected:
            return "動画が選ばれていません。「動画を選ぶ」から 1 本以上選んでください。"
        case .loadFailed(let name):
            return "動画「\(name)」を読み込めませんでした。iCloud にある動画は、写真アプリで一度開いてダウンロードしてから選び直してください。"
        case .noVideoTrack(let name):
            return "「\(name)」には映像が入っていません。別の動画を選んでください。"
        case .unreadableVideo(let name):
            return "「\(name)」の映像を読み取れませんでした。対応していない形式の可能性があります。"
        case .noUsableScenes:
            return "使える場面が見つかりませんでした。もう少し長い動画や、明るい場所で撮った動画を選んでください。"
        case .renderFailed(let detail):
            return "動画の組み立てに失敗しました(\(detail))。もう一度お試しください。"
        case .exportFailed(let detail):
            return "動画の書き出しに失敗しました(\(detail))。端末の空き容量を確認して、もう一度お試しください。"
        case .cancelled:
            return "処理を中止しました。"
        case .photoAccessDenied:
            return "写真への保存が許可されていません。設定アプリ →「\(AppInfo.displayName)」→「写真」で「追加のみ」を許可してください。"
        case .saveFailed(let detail):
            return "写真への保存に失敗しました(\(detail))。"
        case .backgrounded:
            return "処理中はアプリを開いたままにしてください。ほかのアプリに切り替えたか画面がロックされたため、編集を止めました。「もう一度作る」でやり直せます。"
        case .interrupted:
            return "電話やほかのアプリのために処理が中断されました。アプリを開いたまま「もう一度作る」でやり直してください。"
        case .diskFull:
            return "端末の空き容量が足りません。写真や不要なアプリを整理して空きを作ってから、もう一度お試しください。"
        }
    }

    /// AVFoundation の中断のエラー(電話・ほかのアプリ・裏に回った・メディアの処理の再起動)か。下のエラー(NSUnderlyingError)もたどる
    static func isInterruption(_ error: Error) -> Bool {
        let codes: Set<Int> = [AVError.Code.operationInterrupted.rawValue, AVError.Code.mediaServicesWereReset.rawValue,
                               AVError.Code.decoderTemporarilyUnavailable.rawValue, AVError.Code.encoderTemporarilyUnavailable.rawValue]
        return walk(error) { $0.domain == AVFoundationErrorDomain && codes.contains($0.code) }
    }

    static func isDiskFull(_ error: Error) -> Bool {
        walk(error) {
            ($0.domain == AVFoundationErrorDomain && $0.code == AVError.Code.diskFull.rawValue)
                || ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
                || ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOSPC))
        }
    }

    private static func walk(_ error: Error, _ test: (NSError) -> Bool) -> Bool {
        var e: NSError? = error as NSError
        for _ in 0..<5 {
            guard let x = e else { return false }
            if test(x) { return true }
            e = x.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// 利用者に見せる形にする(中断・空き容量はわかる言葉に。ほかはそのまま)
    static func from(_ error: Error) -> Error {
        if error is CancellationError { return VAEError.cancelled }
        if let e = error as? VAEError { return e }
        if isInterruption(error) { return VAEError.interrupted }
        if isDiskFull(error) { return VAEError.diskFull }
        return error
    }
}
