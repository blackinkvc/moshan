import AppKit

// 前台应用归类 + 按周并账（2026-12-03）
//
// 「知识地层 / 知识指数」的 AI / 全部 / 非AI 三档里，非AI 那两档看的是系统
// 「屏幕使用时间」里的前台应用；「全部」档要把人机两条账叠在一起。要叠，
// 先得回答一个问题：**哪些应用本身就是在跟 AI 干活**。否则 WorkBuddy 的 8 小时
// 会被算成「我在本地应用里待了 8 小时」，同一段时间数两遍。

enum AppClass {
    /// 名字包含即算 AI 应用。这份名单宁可短：多列一个浏览器，「人」的时间就被
    /// 记成 AI 的了，而模型算力那侧的 token 账本来就有单独一份，不需要这里凑。
    static let aiNames = [
        "WorkBuddy", "TRAE", "ChatGPT", "Claude", "Cursor", "Codex", "Copilot",
        "Windsurf", "Kimi", "Cherry", "Chatbox", "Msty", "Perplexity",
        "豆包", "通义", "元宝", "DeepSeek", "文心",
    ]

    static func isAI(_ name: String) -> Bool {
        aiNames.contains { name.localizedCaseInsensitiveContains($0) }
    }

    /// 系统壳子，不是「我在用的应用」。
    /// `loginwindow` 尤其要命：锁屏期间它一直在前台，一天的 12 小时能被记成
    /// 「loginwindow 用了 12 小时」，把非AI 档整张图吃成一根灰柱。
    static let noise = ["loginwindow", "UserNotificationCenter", "Notification Center",
                        "Dock", "ControlCenter", "SystemUIServer", "WindowServer",
                        "ScreenSaverEngine", "Spotlight", "WallpaperAgent",
                        "System Events", "Universal Control", "CoreServicesUIAgent"]

    static func isNoise(_ name: String) -> Bool {
        noise.contains { name.localizedCaseInsensitiveContains($0) }
    }

    /// 显示名收一收：「Visual Studio Code.app」→「Visual Studio Code」
    static func tidy(_ name: String) -> String {
        var s = name
        if s.hasSuffix(".app") { s = String(s.dropLast(4)) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// 系统库里的键是 bundle id（`com.demonotes.desktop`），本机采样器写的是显示名
    /// （`Demonotes`）。同一段时间被记成两个键，加起来就比前台合计还多 —— 所以
    /// 读进来先统一成显示名，再按天去重。
    static let bundleFix: [String: String] = [
        "com.tencent.workbuddy.mac": "WorkBuddy",
        "cn.trae.app": "TRAE",
        "md.obsidian": "Obsidian",
        "com.apple.Safari": "Safari",
        "com.apple.Terminal": "Terminal",
        "com.apple.finder": "访达",
        "com.apple.dt.Xcode": "Xcode",
        "com.tencent.xinWeChat": "微信",
        "com.tencent.qq": "QQ",
        "com.netease.uuremote": "UU 远程",
        "com.kingsoft.wpsoffice.mac": "WPS Office",
        "com.demonotes.desktop": "Demonotes",
    ]

    private static let vendorPrefix: Set<String> = ["com", "cn", "org", "net", "io",
                                                    "md", "me", "dev", "cc", "co"]
    private static let bundleTail: Set<String> = ["app", "mac", "desktop", "ios",
                                                  "helper", "agent", "client"]

    /// bundle id → 显示名。查不到就按「去掉厂商前缀和尾巴、首字母大写」猜一个：
    /// `com.demonotes.desktop` → `Demonotes`。猜错了也只是名字难看，不影响时长。
    static func display(_ raw: String) -> String {
        let s = tidy(raw)
        if let hit = bundleFix[s] { return hit }
        // 不是 bundle id（有空格 / 没有点 / 全大写缩写）就别动它
        guard s.contains("."), !s.contains(" ") else { return s }
        var parts = s.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return s }
        while let last = parts.last, bundleTail.contains(last.lowercased()), parts.count > 1 {
            parts.removeLast()
        }
        guard let last = parts.last, !last.isEmpty else { return s }
        if vendorPrefix.contains(last.lowercased()) { return s }
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

/// 把「2026-12-03」折到那一周的周一，用来对齐 `/api/pulse` 的 `weeks[].w`
/// （服务端给的就是周一，两边必须同一把尺子，否则按周聚合会错位一整周）。
enum WeekKey {
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        return f
    }()

    static func monday(_ ymd: String) -> String {
        guard let d = fmt.date(from: ymd) else { return ymd }
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: d)?.start ?? d
        return fmt.string(from: start)
    }
}

/// 一行前台应用账：某天某应用在前台的秒数
struct AppDay {
    var day: String
    var name: String
    var secs: Double
}

extension Hub {
    /// 把 `/api/workstat?apps=1` 的 rows 摊平成（天 × 应用）。
    /// 缺 `apps` 字段的行直接跳过 —— 那是 11-25 以前没有前台样本的日子。
    var appDays: [AppDay] {
        // 同一个应用可能以两个键出现（bundle id + 显示名），秒数是同一段墙钟时间。
        // 相加会凭空多出几小时（12-02 那天 Demonotes 被记了两遍），所以取 max 不取和。
        var acc: [String: [String: Double]] = [:]
        for r in cjA(workstatRaw["rows"]) {
            let d = cjS(r, "d")
            guard !d.isEmpty else { continue }
            for (name, v) in cjD(r["apps"]) {
                let secs = (v as? NSNumber)?.doubleValue ?? 0
                let nm = AppClass.display(name)
                guard secs > 0, !AppClass.isNoise(nm) else { continue }
                acc[d, default: [:]][nm] = max(acc[d]?[nm] ?? 0, secs)
            }
        }
        var out: [AppDay] = []
        for (d, m) in acc {
            for (nm, secs) in m { out.append(AppDay(day: d, name: nm, secs: secs)) }
        }
        return out
    }

    /// 有前台账的日子有几个 —— 卡片脚注要说清楚「非AI 那侧只有几天」，
    /// 不然用户会以为 90 天窗口里空着是画错了。只有系统壳子的日子不算。
    var screenDayCount: Int {
        var s: Set<String> = []
        for r in cjA(workstatRaw["rows"]) {
            let d = cjS(r, "d")
            guard !d.isEmpty else { continue }
            if cjD(r["apps"]).keys.contains(where: { !AppClass.isNoise($0) }) { s.insert(d) }
        }
        return s.count
    }
}
