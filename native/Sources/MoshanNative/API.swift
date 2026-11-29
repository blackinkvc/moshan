import Foundation

/// 中台 HTTP 客户端。只认一种鉴权：请求头 `x-token`（服务端 peek() 口径）。
/// 端口从 config.json 读（local_port，明文回环）。
struct HubAPI {
    let cfg: MoshanConfig

    enum Failure: LocalizedError {
        case badURL(String)
        case http(Int, String)
        case decode(String)

        var errorDescription: String? {
            switch self {
            case .badURL(let p): return "地址拼不出来：\(p)"
            case .http(let code, let body): return "HTTP \(code) \(body.prefix(120))"
            case .decode(let m): return "解不动返回的 JSON：\(m)"
            }
        }
    }

    private var session: URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }

    func url(_ path: String, query: [String: String] = [:]) throws -> URL {
        guard var comp = URLComponents(string: "http://127.0.0.1:\(cfg.localPort)") else {
            throw Failure.badURL(path)
        }
        comp.path = path
        if !query.isEmpty {
            comp.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comp.url else { throw Failure.badURL(path) }
        return url
    }

    func data(_ path: String, query: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: try url(path, query: query))
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        let (body, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure.http(code, String(data: body, encoding: .utf8) ?? "")
        }
        return body
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type) async throws -> T {
        let body = try await data(path, query: query)
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        do { return try dec.decode(T.self, from: body) }
        catch { throw Failure.decode("\(path): \(error)") }
    }

    @discardableResult
    func post(_ path: String, json: Any) async throws -> Data {
        var req = URLRequest(url: try url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (body, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure.http(code, String(data: body, encoding: .utf8) ?? "")
        }
        return body
    }

    /// 探活：/api/ping 带 k=，跟旧壳同一口径，后端不用改。
    func ping() async -> Bool {
        guard let url = cfg.pingURL else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }
}
