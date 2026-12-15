import Foundation
@testable import FXEventAnalyzer

/// 「メソッド + パス」ごとに結果を返すテスト用の API クライアント(画面の見た目の書き出し用)。
/// 同じ「メソッド パス」に複数の結果を並べると順に返し、最後の 1 つは繰り返す。登録の無い組み合わせは notConfigured を投げる。
final class ScriptedAPIClient: APIClient {
    private var scripts: [String: [Result<Any, Error>]] = [:]
    private(set) var calls: [String] = []
    private let lock = NSLock()

    func script(_ method: Endpoint.Method, _ path: String, _ results: [Result<Any, Error>]) {
        scripts["\(method.rawValue) \(path)"] = results
    }

    func script(_ method: Endpoint.Method, _ path: String, value: Any) {
        script(method, path, [.success(value)])
    }

    func send<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let key = "\(endpoint.method.rawValue) \(endpoint.path)"
        lock.lock()
        calls.append(key)
        var queue = scripts[key] ?? []
        var outcome: Result<Any, Error>?
        if queue.count > 1 {
            outcome = queue.removeFirst()
        } else if queue.count == 1 {
            outcome = queue[0]
        }
        scripts[key] = queue
        lock.unlock()
        guard let outcome else { throw APIError.notConfigured }
        switch outcome {
        case .success(let value):
            guard let typed = value as? T else {
                throw APIError.decoding("ScriptedAPIClient: result type mismatch for \(key)")
            }
            return typed
        case .failure(let error):
            throw error
        }
    }
}
// (CI 再実行用の空行)
