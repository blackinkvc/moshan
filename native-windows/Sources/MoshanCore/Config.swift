import Foundation

/// 跟中台服务端读同一份 `config.json`（口径见 `rust/moshan-server/src/paths.rs::state_dir`）：
///
/// 1. `MOSHAN_HOME/state/config.json`（服务端优先认这个）
/// 2. Windows：`%APPDATA%\Moshan\config.json`
/// 3. macOS：`~/Library/Application Support/Moshan/config.json`
/// 4. Linux：`$XDG_STATE_HOME/moshan/config.json`（缺省 `~/.local/state/moshan`）
///
/// 找不到就退回默认端口 8325 + 空 token —— 界面会显示「没连上」而不是崩掉。
public struct MoshanConfig: Sendable {
    public let token: String
    public let localPort: Int
    public let tlsPort: Int
    /// 实际读到的文件路径；空串表示没找到、用的默认值。设置页要显示这一行，
    /// 不然「连不上」只能靠猜。
    public let sourcePath: String
    /// 数据根（`library_dir` / `runtime_dir` 的上一层），仅用于界面展示。
    public let libraryDir: String

    public init(token: String, localPort: Int, tlsPort: Int, sourcePath: String, libraryDir: String) {
        self.token = token
        self.localPort = localPort
        self.tlsPort = tlsPort
        self.sourcePath = sourcePath
        self.libraryDir = libraryDir
    }

    public static let fallback = MoshanConfig(
        token: "",
        localPort: 8325,
        tlsPort: 8327,
        sourcePath: "",
        libraryDir: ""
    )

    #if os(Windows)
        static let separator = "\\"
    #else
        static let separator = "/"
    #endif

    static func join(_ base: String, _ parts: String...) -> String {
        var path = base
        for part in parts {
            if !path.hasSuffix(separator) { path += separator }
            path += part
        }
        return path
    }

    /// 候选路径，按服务端的优先顺序。第一个存在的那个说了算。
    public static func candidates() -> [String] {
        var paths: [String] = []
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        if let root = env["MOSHAN_HOME"], !root.isEmpty {
            paths.append(join(root, "state", "config.json"))
        }

        #if os(Windows)
            let appData = (env["APPDATA"].flatMap { $0.isEmpty ? nil : $0 })
                ?? join(home, "AppData", "Roaming")
            paths.append(join(appData, "Moshan", "config.json"))
        #elseif os(macOS)
            paths.append(join(home, "Library", "Application Support", "Moshan", "config.json"))
        #else
            let stateHome = (env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 })
                ?? join(home, ".local", "state")
            paths.append(join(stateHome, "moshan", "config.json"))
        #endif

        return paths
    }

    public static func load() -> MoshanConfig {
        for path in candidates() {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { continue }

            return MoshanConfig(
                token: obj["token"] as? String ?? "",
                localPort: intValue(obj["local_port"]) ?? 8325,
                tlsPort: intValue(obj["port"]) ?? 8327,
                sourcePath: path,
                libraryDir: expandUser(obj["library_dir"] as? String ?? "", home: FileManager.default.homeDirectoryForCurrentUser.path)
            )
        }
        return fallback
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func expandUser(_ path: String, home: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed == "~" { return home }
        if trimmed.hasPrefix("~/") || trimmed.hasPrefix("~\\") {
            return home + String(trimmed.dropFirst(1))
        }
        return trimmed
    }

    public var baseURL: URL? {
        var c = URLComponents()
        c.scheme = "http"
        c.host = "127.0.0.1"
        c.port = localPort
        return c.url
    }

    /// 网页版的地址（`/dash?k=token`）—— 插件页「用浏览器打开」用它。
    public var dashURL: URL? {
        guard var c = URLComponents(string: "http://127.0.0.1:\(localPort)/dash") else { return nil }
        if !token.isEmpty { c.queryItems = [URLQueryItem(name: "k", value: token)] }
        return c.url
    }

    /// 某个插件服务的网页地址（services 里带 `href` 的那些）。
    public func pluginURL(_ href: String) -> URL? {
        guard var c = URLComponents(string: href) else { return nil }
        if !token.isEmpty {
            var items = c.queryItems ?? []
            if !items.contains(where: { $0.name == "k" }) {
                items.append(URLQueryItem(name: "k", value: token))
            }
            c.queryItems = items
        }
        return c.url
    }
}
