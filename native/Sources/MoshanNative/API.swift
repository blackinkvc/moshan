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
        session(timeout: 12)
    }

    /// 超时可调：本地 4B 第一次推理要加载模型，二三十秒很正常；
    /// 图片上传也走这条（默认 12 秒对 3MB 的截图偶尔不够）。
    private func session(timeout: Double) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = max(timeout * 2, 20)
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
    func post(_ path: String, json: Any, timeout: Double = 12) async throws -> Data {
        var req = URLRequest(url: try url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (body, resp) = try await session(timeout: timeout).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure.http(code, String(data: body, encoding: .utf8) ?? "")
        }
        return body
    }

    /// 单文件 multipart 上传（`/molu/api/money/upload` 那种）。
    /// 手拼 body 而不是用 URLSession 的上传任务：这里只有几十 KB 到几 MB，
    /// 拼两个边界就够了，比引第三方省事。
    @discardableResult
    func upload(
        _ path: String,
        field: String = "file",
        fileName: String,
        mime: String,
        data: Data,
        fields: [String: String] = [:],
        timeout: Double = 60
    ) async throws -> Data {
        let boundary = "----MoshanBoundary\(UInt32.random(in: 0..<UInt32.max))"
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }

        for (k, v) in fields {
            add("--\(boundary)\r\n")
            add("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n")
            add("\(v)\r\n")
        }
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(fileName)\"\r\n")
        add("Content-Type: \(mime)\r\n\r\n")
        body.append(data)
        add("\r\n--\(boundary)--\r\n")

        var req = URLRequest(url: try url(path))
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        req.httpBody = body
        let (res, resp) = try await session(timeout: timeout).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure.http(code, String(data: res, encoding: .utf8) ?? "")
        }
        return res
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
