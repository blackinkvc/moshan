// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：桌面壳自己的启停账 —— 打开、关闭各落一行，落在
//       `<runtime_dir>/_本机工作/本体事件.jsonl`，与 Rust 侧 `lifecycle.rs` 同一个文件、
//       同一套字段。两边各写各的 role（server / app），谁也不碰谁的行。
// 不做：不走 HTTP 补记。**必须直写文件**：关闭那一刻服务可能已经没了，
//       POST 出去只会静默丢掉一条；而「关了几次」正是这张账最要紧的部分。

import Foundation

enum Lifecycle {
    /// 同一次「打开」别记两遍：`applicationDidFinishLaunching` 之后窗口会
    /// `makeKeyAndOrderFront`，两条挨着到，看着像开了两次。
    private static var lastOpen: TimeInterval = 0
    private static var lastClose: TimeInterval = 0
    private static let gap: TimeInterval = 3

    private static func logURL() -> URL? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: MoshanConfig.configPath)),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rt = obj["runtime_dir"] as? String, !rt.isEmpty
        else { return nil }
        let root = (rt as NSString).expandingTildeInPath
        return URL(fileURLWithPath: root)
            .appendingPathComponent("_本机工作/本体事件.jsonl")
    }

    private static func fmt(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    /// `ev`：app_open / app_close
    static func note(_ ev: String) {
        let now = Date()
        let t = now.timeIntervalSince1970
        if ev == "app_open" {
            if t - lastOpen < gap { return }
            lastOpen = t
        } else if ev == "app_close" {
            if t - lastClose < gap { return }
            lastClose = t
        }
        guard let url = logURL() else { return }
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                   as? String) ?? ""
        let line = "{\"t\":\"\(fmt(now))\",\"ev\":\"\(ev)\",\"role\":\"app\","
            + "\"ver\":\"\(ver)\",\"pid\":\(ProcessInfo.processInfo.processIdentifier)}\n"
        guard let body = line.data(using: .utf8) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        // O_APPEND 一行一次写完：和 Rust 侧同时写也不会把彼此的行咬断
        // （单行远小于 4KB，APFS 上这一笔是原子的）。
        if let fh = try? FileHandle(forWritingTo: url) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: body)
        } else {
            try? body.write(to: url)
        }
    }
}
