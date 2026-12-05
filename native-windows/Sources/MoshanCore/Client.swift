import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// 中台 HTTP 客户端。只认一种鉴权：请求头 `x-token`（服务端 `peek()` 口径）。
///
/// 没有用 `URLSession.data(for:)` 的 async 版本：corelibs-foundation（Windows / Linux
/// 上就是它）对 async 扩展的支持比 Darwin 晚，出问题时报的是
/// 「URLSession does not conform to Sendable」这种跟业务无关的错。用 continuation
/// 包一层 `dataTask` 两头都能跑。
public struct HubClient: Sendable {
    public let config: MoshanConfig

    public init(config: MoshanConfig) {
        self.config = config
    }

    public enum Failure: LocalizedError {
        case notConfigured
        case badURL(String)
        case http(Int, String)
        case decode(String)
        case transport(String)

        public var errorDescription: String? {
            switch self {
                case .notConfigured:
                    return "没找到 config.json（中台可能没在这台机器上装过）"
                case .badURL(let p):
                    return "地址拼不出来：\(p)"
                case .http(let code, let body):
                    return "HTTP \(code) \(body.prefix(120))"
                case .decode(let m):
                    return "解不动返回的 JSON：\(m)"
                case .transport(let m):
                    return "连不上：\(m)"
            }
        }
    }

    public func url(_ path: String, query: [String: String] = [:]) throws -> URL {
        var comp = URLComponents()
        comp.scheme = "http"
        comp.host = "127.0.0.1"
        comp.port = config.localPort
        comp.path = path
        if !query.isEmpty {
            comp.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comp.url else { throw Failure.badURL(path) }
        return url
    }

    /// 本地服务有时开着但一个字节都不回（坏盘 / 同步 IO），别无限等。
    public func data(_ path: String, query: [String: String] = [:], timeout: Double = 12) async throws -> Data {
        var request = URLRequest(url: try url(path, query: query))
        request.timeoutInterval = timeout
        if !config.token.isEmpty {
            request.setValue(config.token, forHTTPHeaderField: "x-token")
        }

        let body: Data = try await withCheckedThrowingContinuation { cont in
            let task = Self.session.dataTask(with: request) { data, response, error in
                if let error {
                    cont.resume(throwing: Failure.transport(error.localizedDescription))
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let payload = data ?? Data()
                guard code == 200 else {
                    cont.resume(throwing: Failure.http(code, String(data: payload, encoding: .utf8) ?? ""))
                    return
                }
                cont.resume(returning: payload)
            }
            task.resume()
        }
        return body
    }

    public func get<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type, timeout: Double = 12) async throws -> T {
        let body = try await data(path, query: query, timeout: timeout)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: body)
        } catch {
            throw Failure.decode("\(path): \(error)")
        }
    }

    public func dash() async throws -> DashSnapshot {
        try await get("/api/dash", as: DashSnapshot.self, timeout: 20)
    }

    public func ping() async throws -> Ping {
        try await get("/api/ping", as: Ping.self, timeout: 5)
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 40
        return URLSession(configuration: cfg)
    }()
}
