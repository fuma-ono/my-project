import AVFoundation
import Foundation

/// 利用者に見せるエラー(日本語)
enum VAEError: LocalizedError, Equatable {
    case noVideosSelected
    case loadFailed(String)
    case noVideoTrack(String)
    case unreadableVideo(String)
    /// 1 秒未満の動画
    case tooShort(String)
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
    /// 選んだ動画(2 本以上)をどれも読み込めなかった(iCloud から取れない・対応していない形式など)
    case noneLoaded
    /// サンプル動画を用意できなかった
    case sampleFailed

    /// 画面の文言の決まり(2026-12-23): 数字・英字と日本語の間に半角スペースを入れない。かっこは全角（）
    var errorDescription: String? {
        switch self {
        case .noVideosSelected:
            return "動画が選ばれていません。「動画を選ぶ」から1本以上選んでください。"
        case .loadFailed(let name):
            return "「\(name)」を読み込めませんでした。iCloudにある動画は、写真アプリで一度開いてから選び直してください。"
        case .noVideoTrack(let name):
            return "「\(name)」には映像が入っていません。"
        case .unreadableVideo(let name):
            return "「\(name)」の映像を読み取れませんでした。対応していない形式かもしれません。"
        case .tooShort:
            return "短すぎる動画（1秒未満）は使えません。"
        case .noUsableScenes:
            return "使える場面が見つかりませんでした。明るい場所で撮った動画を選んでください。"
        case .renderFailed(let detail):
            return "動画をまとめる途中で問題が起きました（\(detail)）。"
        case .exportFailed(let detail):
            return "動画の書き出しに失敗しました（\(detail)）。端末の空き容量を確かめてください。"
        case .cancelled:
            return "作るのを中止しました。"
        case .photoAccessDenied:
            return "写真への保存が許可されていません。設定アプリ →「\(AppInfo.displayName)」→「写真」で「追加のみ」を許可してください。"
        case .saveFailed(let detail):
            return "写真に保存できませんでした（\(detail)）。"
        case .backgrounded:
            return "アプリを離れたので止めました。もう一度作りますか？"
        case .interrupted:
            return "電話やほかのアプリのために止まりました。もう一度作りますか？"
        case .diskFull:
            return "端末の空き容量が足りません。写真や使わないアプリを整理してから、もう一度作ってください。"
        case .noneLoaded:
            return "選んだ動画をどれも読み込めませんでした。iCloudにある動画は、写真アプリで一度開いてから選び直してください。"
        case .sampleFailed:
            return "サンプル動画を用意できませんでした。端末の空き容量を確かめて、もう一度試してください。"
        }
    }

    /// もう一度同じ動画で作れば、うまくいくかもしれない失敗(「もう一度作る」を出す)。動画そのものが原因の失敗は false
    var isTransient: Bool {
        switch self {
        case .renderFailed, .exportFailed, .cancelled, .backgrounded, .interrupted, .diskFull, .saveFailed: return true
        default: return false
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
            // 空き容量を先に確かめて投げた VAEError.diskFull(写真から受け取るときなど、ほかのエラーに包まれて届くことがある)
            (($0 as Error) as? VAEError) == .diskFull
                || ($0.domain == AVFoundationErrorDomain && $0.code == AVError.Code.diskFull.rawValue)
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
