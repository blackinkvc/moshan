import Foundation

/// 中台配置：只读 `~/Library/Application Support/Moshan/config.json`。
/// 端口口径与 Rust 服务端一致：local_port 明文回环，port 是 TLS。
struct MoshanConfig {
    let token: String
    let localPort: Int
    let tlsPort: Int

    static let configPath = ("~/Library/Application Support/Moshan/config.json" as NSString)
        .expandingTildeInPath

    static func load() -> MoshanConfig {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return MoshanConfig(token: "", localPort: 8325, tlsPort: 8327)
        }
        return MoshanConfig(
            token: obj["token"] as? String ?? "",
            localPort: intValue(obj["local_port"]) ?? 8325,
            tlsPort: intValue(obj["port"]) ?? 8327
        )
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    var baseURL: URL? {
        var c = URLComponents()
        c.scheme = "http"
        c.host = "127.0.0.1"
        c.port = localPort
        return c.url
    }

    var dashURL: URL? {
        guard !token.isEmpty else { return nil }
        var c = URLComponents()
        c.scheme = "http"
        c.host = "127.0.0.1"
        c.port = localPort
        c.path = "/dash"
        c.queryItems = [URLQueryItem(name: "k", value: token)]
        return c.url
    }

    var pingURL: URL? {
        guard var c = URLComponents(url: baseURL ?? URL(string: "http://127.0.0.1:8325")!,
                                    resolvingAgainstBaseURL: false) else { return nil }
        c.path = "/api/ping"
        if !token.isEmpty {
            c.queryItems = [URLQueryItem(name: "k", value: token)]
        }
        return c.url
    }
}
