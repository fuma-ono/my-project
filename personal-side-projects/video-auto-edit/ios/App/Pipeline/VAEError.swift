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
            return "写真への保存が許可されていません。設定アプリ →「AI動画自動編集」→「写真」で「追加のみ」を許可してください。"
        case .saveFailed(let detail):
            return "写真への保存に失敗しました(\(detail))。"
        }
    }
}
