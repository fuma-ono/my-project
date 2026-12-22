import Foundation

/// Render無料枠のコールドスタート(30〜60秒)や一時的な通信失敗で、読み込みが
/// いきなりエラーにならないよう、冪等なGETだけを間隔を空けて自動で再試行する。
struct ColdStartRetryPolicy: Equatable {
    /// 失敗のあとに待つ秒数。要素数が再試行の回数(既定は3回、合計45秒)。
    var delays: [TimeInterval]

    static let standard = ColdStartRetryPolicy(delays: [5, 15, 25])
    static let none = ColdStartRetryPolicy(delays: [])

    /// 一時的な通信の失敗か(タイムアウト・接続断・接続できない)。
    static func isTransient(urlError code: URLError.Code) -> Bool {
        switch code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    /// 起こしている最中のサーバーが返しうる応答か。
    /// 502/503/504(Render・Cloudflareの待機ページを含む)と、JSONのAPIエラーでない429。
    /// 401/403と、その他のJSONのAPIエラー(4xx)は再試行しない。
    static func isTransient(_ error: APIError) -> Bool {
        switch error {
        case .unexpectedStatus(let status):
            return [502, 503, 504, 429].contains(status)
        case .server(_, _, let status):
            return [502, 503, 504].contains(status)
        case .notConfigured, .transport, .decoding:
            return false
        }
    }
}

/// 通信層が内部で投げる、「再試行してよい失敗」の目印。外には出さず、
/// 再試行を使い切ったら`underlying`をそのまま投げ直す。
struct TransientAPIFailure: Error {
    let underlying: Error
}

/// 再試行中(サーバー起動待ち)かどうか。読み込み表示が文言を差し替えるために読む。
@MainActor
final class ServerWakeStatus: ObservableObject {
    static let shared = ServerWakeStatus()
    static let message = "サーバーを起動しています…(最大1分ほどかかります)"

    @Published private(set) var retryingCount = 0
    var isWaking: Bool { retryingCount > 0 }

    func begin() { retryingCount += 1 }
    func end() { retryingCount = max(0, retryingCount - 1) }

    /// 起動待ちなら説明文、そうでなければ通常の文言。
    func caption(_ normal: String) -> String { isWaking ? Self.message : normal }
}

extension URLSessionAPIClient {
    /// 冪等なGETだけ、一時的な失敗を`policy`の間隔で再試行する。待機は`sleep`(テストでは即時)。
    func sendWithColdStartRetry<T: Decodable>(
        _ endpoint: Endpoint,
        policy: ColdStartRetryPolicy,
        sleep: (TimeInterval) async throws -> Void,
        attempt: () async throws -> T
    ) async throws -> T {
        let retries = endpoint.method == .get ? policy.delays : []
        var announced = false
        var index = 0
        do {
            while true {
                do {
                    let value = try await attempt()
                    if announced { await ServerWakeStatus.shared.end() }
                    return value
                } catch let failure as TransientAPIFailure {
                    guard index < retries.count else { throw failure.underlying }
                    if !announced {
                        announced = true
                        await ServerWakeStatus.shared.begin()
                    }
                    try await sleep(retries[index])
                    index += 1
                }
            }
        } catch {
            if announced { await ServerWakeStatus.shared.end() }
            throw error
        }
    }
}
