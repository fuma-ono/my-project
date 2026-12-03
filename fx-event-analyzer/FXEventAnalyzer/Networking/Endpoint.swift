import Foundation

/// Describes a single Backend request against `api-design.md`'s `/api/v1`
/// base path. Deliberately minimal for Phase 1 — no endpoints are called
/// yet (the Backend is Phase 6); this exists so `APIClient` and its
/// consumers (starting with `HomeViewModel`) have a real shape to build
/// against instead of ad-hoc `URLRequest` construction later.
struct Endpoint {
    enum Method: String, Equatable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
        case delete = "DELETE"
        /// 『みんなの分析』(PUT /community/blocks/:user_id など)。末尾に追加(Method を switch で列挙している箇所は無いことを grep で確認済み)。
        case put = "PUT"
    }

    let path: String
    let method: Method
    let queryItems: [URLQueryItem]
    /// JSON request body (e.g. PATCH /settings, api-design.md §24.5).
    /// Already encoded so `Endpoint` stays a plain value type;
    /// `URLSessionAPIClient` sends it with `Content-Type: application/json`.
    let body: Data?

    init(path: String, method: Method = .get, queryItems: [URLQueryItem] = [], body: Data? = nil) {
        self.path = path
        self.method = method
        self.queryItems = queryItems
        self.body = body
    }
}
