import Foundation

/// 起動直後にAPIサーバーの`/health`へGETを投げ(200が返るまで数回繰り返す)、Renderの無料枠のコールドスタートを
/// 先に始めさせる。認証ヘッダ・本文・ユーザーの情報は一切付けず、結果とエラーは無視する。
enum ServerWarmUp {
    /// `API_BASE_URL`(例 `https://host/api/v1`)のホストのルートにある`/health`。
    static func healthURL(from baseURL: URL?) -> URL? {
        guard let baseURL else { return nil }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        guard components.scheme != nil, let host = components.host, !host.isEmpty else { return nil }
        components.path = "/health"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    /// `/health`が200を返すまで、間を空けて(5秒→10秒→…最大15秒)繰り返す。合計の上限は`maxSeconds`。
    /// 認証ヘッダ・本文は付けず、結果は呼び出し元へ返さない。`ping`と`sleep`はテスト用に差し替えられる。
    static func warmUp(
        url: URL,
        maxSeconds: TimeInterval = 90,
        ping: (URL) async -> Bool,
        sleep: (TimeInterval) async -> Void
    ) async -> Bool {
        var elapsed: TimeInterval = 0
        var delay: TimeInterval = 5
        while true {
            if await ping(url) { return true }
            if Task.isCancelled || elapsed + delay > maxSeconds { return false }
            await sleep(delay)
            elapsed += delay
            delay = min(delay + 5, 15)
        }
    }

    static func fire(baseURL: URL? = URLSessionAPIClient.defaultBaseURLProvider(), session: URLSession = .shared) {
        guard let url = healthURL(from: baseURL) else { return }
        Task.detached(priority: .utility) {
            _ = await warmUp(
                url: url,
                ping: { url in
                    var request = URLRequest(url: url)
                    request.httpMethod = "GET"
                    request.timeoutInterval = 90
                    guard let (_, response) = try? await session.data(for: request) else { return false }
                    return (response as? HTTPURLResponse)?.statusCode == 200
                },
                sleep: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
            )
        }
    }
}
