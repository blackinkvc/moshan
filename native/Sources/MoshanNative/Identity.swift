import AppKit

/// 「这是谁」的颜色 —— 一个客户端 / agent / 模型 / 应用一条身份色。
///
/// 为什么要有这张表：Agent 监控、分 agent、进程消耗、屏幕时间这几张卡都是
/// **一排名字 + 一根条**，条原来全用同一个 `T.pri`，名字全是灰字 —— 用户扫一眼
/// 分不出哪行是 WorkBuddy、哪行是 TRAE，只能逐行读名字。网页版有 `ID_SW`
/// 这张品牌色表（`dash.html` 11835 行起），原生这边此前一份都没有，于是
/// 「颜色区分没做」。这里补上，并且**原生与网页认同一套色**。
///
/// 三条规矩：
///  1. 品牌色照官方 logo 采，不自己发明（WorkBuddy 绿、Claude 陶土橙、VS Code 蓝…）。
///     表里没有的才走兜底环 —— 兜底也是**固定**的，同一个名字每次都是同一个色。
///  2. 系统噪音（kernel_task / WindowServer / com.apple.*）一律中性灰：
///     它们不是「谁」，给它们上色只会让真正的实体更难认。
///  3. 浅色主题要给足对比度（压暗），深色主题要提亮 —— 两套值各写一份，
///     不在运行时算 HSL，免得跟 `T.isDarkNow` 的求值时机打架。
enum Who {
    /// 一组浅/深值。名字用 `contains` 匹配（deepseek-v4.1-flash 也算 DeepSeek）。
    private struct Ink {
        let l: UInt32
        let d: UInt32
    }

    /// 顺序即优先级：先命中的赢。所以 `claude code` 必须排在 `code` 之类的
    /// 泛词前面 —— 这是网页版那张表踩过的坑。
    private static let table: [([String], Ink)] = [
        (["workbuddy"],              Ink(l: 0x1a9450, d: 0x4ed184)),
        (["trae"],                   Ink(l: 0x3d4553, d: 0xb9c3d3)),   // 黑白标，用墨色
        (["claude"],                 Ink(l: 0xbf5b3a, d: 0xe89b80)),   // Anthropic 陶土橙
        (["cherry"],                 Ink(l: 0xd0454a, d: 0xff8b8b)),
        (["cursor"],                 Ink(l: 0x3d4553, d: 0xb9c3d3)),
        (["vs code", "vscode", "visual studio code"], Ink(l: 0x0070b8, d: 0x59b0f2)),
        (["zed"],                    Ink(l: 0x3d4553, d: 0xb9c3d3)),
        (["obsidian"],               Ink(l: 0x7752c4, d: 0xb197fc)),
        (["iterm", "terminal", "终端"], Ink(l: 0x3d4553, d: 0xb9c3d3)),
        (["safari"],                 Ink(l: 0x1b7fdd, d: 0x74b9ff)),
        (["chrome"],                 Ink(l: 0x1a6fd4, d: 0x74a9ff)),
        (["sublime"],                Ink(l: 0xb06a10, d: 0xe0a33a)),
        (["xcode"],                  Ink(l: 0x1573c4, d: 0x5fb0f0)),
        (["pocket", "口袋"],          Ink(l: 0x0d8a70, d: 0x3fd3ac)),
        (["notes", "备忘录", "手记"],   Ink(l: 0xa8761c, d: 0xe8b45c)),   // 人自己写的，暖色
        // ---- 中台插件（工作流水 / 分组统计里的标签色）----
        (["看图", "gallery"],         Ink(l: 0x1b7fdd, d: 0x74b9ff)),
        (["阅读", "reader"],          Ink(l: 0x7752c4, d: 0xb197fc)),
        (["影音", "media"],           Ink(l: 0xa8761c, d: 0xe8b45c)),
        (["巡检", "inspect"],         Ink(l: 0x2f6f4e, d: 0x74c69d)),
        (["设备", "devices"],         Ink(l: 0x4a72a8, d: 0x8fb4e0)),
        (["虫巢", "nest"],            Ink(l: 0xbf4a6b, d: 0xf58fab)),
        (["评审", "review"],          Ink(l: 0x4a54c8, d: 0x9aa0f5)),
        (["算价", "llmcost"],         Ink(l: 0x0e7c86, d: 0x5fd6de)),
        (["趋势", "trends"],          Ink(l: 0xb0642a, d: 0xe89b62)),
        (["关注", "follow"],          Ink(l: 0x8a5a3c, d: 0xd3a184)),
        (["传输", "transfer"],        Ink(l: 0x0d7f9c, d: 0x5cc8e8)),
        (["墨山", "moshan"],          Ink(l: 0x4f46e5, d: 0xa49dfb)),
        // ---- 模型 ----
        (["deepseek", "ds-"],        Ink(l: 0x3a5bd0, d: 0x8aa0ff)),
        (["qwen", "通义"],            Ink(l: 0x6741d9, d: 0xa78bfa)),
        (["hunyuan", "混元"],         Ink(l: 0x0b7285, d: 0x4dd0e1)),
        (["glm", "智谱", "chatglm"],   Ink(l: 0x2f6f4e, d: 0x74c69d)),
        (["kimi", "moonshot"],       Ink(l: 0x5f3dc4, d: 0xb197fc)),
        (["gpt", "openai"],          Ink(l: 0x0f766e, d: 0x5eead4)),
        (["gemini", "gemma", "google"], Ink(l: 0x1a6fd4, d: 0x74c0fc)),
        (["doubao", "豆包"],          Ink(l: 0x1c6fa8, d: 0x6ec3f0)),
        (["mistral", "llama"],       Ink(l: 0xb06010, d: 0xe0a33a)),
        (["explore", "general-purpose", "sheet-agent", "code-review"],
                                     Ink(l: 0x4a72a8, d: 0x8fb4e0)),   // 子代理
    ]

    /// 表里没有的名字走这个环：十二个色相，两两隔得开。
    /// 八个不够用 —— 分 agent 那张卡一行七条，撞一次就是两条一模一样的紫，
    /// 看着跟没配色一样。
    private static let ring: [Ink] = [
        Ink(l: 0x4a54c8, d: 0x9aa0f5),   // 靛
        Ink(l: 0x0d8a70, d: 0x3fd3ac),   // 青
        Ink(l: 0xa8761c, d: 0xe8b45c),   // 琥珀
        Ink(l: 0xbf4a6b, d: 0xf58fab),   // 玫
        Ink(l: 0x7752c4, d: 0xb197fc),   // 紫
        Ink(l: 0x1b7fdd, d: 0x74b9ff),   // 蓝
        Ink(l: 0x5c7a2a, d: 0x9dc46a),   // 橄榄
        Ink(l: 0x8a5a3c, d: 0xd3a184),   // 棕
        Ink(l: 0x0e7c86, d: 0x5fd6de),   // 蓝绿
        Ink(l: 0x9c3f9e, d: 0xdf8fe0),   // 品红
        Ink(l: 0x4c6178, d: 0x9db3cc),   // 石板
        Ink(l: 0xa33f2e, d: 0xef8b76),   // 砖
    ]

    /// 系统噪音：这些不是「谁在干活」，给它们上色只会稀释真正的实体。
    /// 精确匹配 —— 用前缀会把 sharepoint / shellcheck 这类真应用一起吞掉。
    private static let noise: Set<String> = [
        "kernel_task", "windowserver", "launchd", "loginwindow", "mds", "mds_stores",
        "mdworker", "syslogd", "configd", "coreaudiod", "distnoted", "cfprefsd",
        "runningboardd", "powerd", "backupd", "notifyd", "opendirectoryd",
        "diskarbitrationd", "logd", "sh", "bash", "zsh", "fish",
    ]
    /// 解释器带版本号（python3.11 / node20），按前缀算。
    private static let noisePrefix: [String] = [
        "python", "node", "ruby", "perl", "php", "java", "com.apple.",
    ]

    /// 品牌色。命中表才有值 —— 调用方想「只用认识的牌子」时用这个。
    static func ink(_ raw: String) -> NSColor? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        for (keys, c) in table where keys.contains(where: { key.contains($0) }) {
            return pick(c)
        }
        return nil
    }

    /// 身份色：认识的给品牌色，不认识的按名字稳定散列进兜底环，系统噪音给中性灰。
    static func color(_ raw: String) -> NSColor {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return T.text3 }
        if key.hasPrefix("com.apple.") { return T.text3 }
        if let c = ink(key) { return c }
        if noise.contains(key) || noisePrefix.contains(where: { key.hasPrefix($0) }) {
            return T.text3
        }
        return pick(ring[abs(hash(key)) % ring.count])
    }

    /// 名字本身要上色时用这个：把身份色往正文字色混 42%，
    /// 保证浅色压得够暗、深色提得够亮，字号再小也读得清。
    static func text(_ raw: String) -> NSColor {
        let c = color(raw)
        return blend(c, T.text, 0.42)
    }

    /// 徽标上的两三个字。网页版 `idBadge` 是「品牌首字」：WorkBuddy 给 WB、
    /// TRAE 给 TRA、pocket 给 pk、手记给「手」—— 原生照同一套，
    /// 这样同一行左右两边的头像看起来才是同一个东西。
    static func initials(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "?" }
        let low = s.lowercased()
        if low.contains("workbuddy") { return "WB" }
        if low.contains("trae") { return "TR" }
        if low.contains("cherry") { return "CH" }
        if low.contains("cursor") { return "CU" }
        if low.contains("claude") { return "CL" }
        if low.contains("pocket") || s.contains("口袋") { return "pk" }
        if s.contains("手记") { return "手" }
        if low.contains("deepseek") { return "DS" }
        if low.contains("qwen") || s.contains("通义") { return "QW" }
        if low.contains("glm") || s.contains("智谱") { return "GL" }
        if low.contains("hunyuan") || s.contains("混元") { return "HY" }
        if low.contains("kimi") { return "KM" }
        if low.contains("gpt") || low.contains("openai") { return "GP" }
        // 中文取首字，英文取前两个字母（大写）
        if let first = s.first, first.unicodeScalars.first.map({ $0.value > 0x2E80 }) == true {
            return String(first)
        }
        let letters = s.prefix(2).uppercased()
        return letters.isEmpty ? "?" : letters
    }

    /// 模型短名（网页版 `whShortModel`）：`DeepSeek-V4.1-Flash` → `DS-4.1`。
    /// 半宽卡里 126pt 装不下全名，短名 + 悬停看全名（原生这边用 toolTip）。
    static func shortModel(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let low = s.lowercased()
        func num(_ pattern: String) -> String {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return "" }
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges > 1 else { return "" }
            return ns.substring(with: m.range(at: 1))
        }
        if low.contains("deepseek") {
            let v = num("(\\d+(?:\\.\\d+)?)")
            return "DS" + (v.isEmpty ? "" : "-" + v)
        }
        if low.contains("hunyuan") || low.hasPrefix("hy") {
            let v = num("(\\d+)")
            let tail = low.contains("free") ? " Free" : (low.contains("flash") ? " Flash" : "")
            return "HY" + v + tail
        }
        if low.hasPrefix("glm") {
            let v = num("(\\d+(?:\\.\\d+)?)")
            return "GLM" + (v.isEmpty ? "" : " " + v) + (low.contains("flash") ? " Flash" : "")
        }
        if low.hasPrefix("claude") {
            let v = num("(\\d+(?:\\.\\d+)?)")
            return "Claude" + (v.isEmpty ? "" : " " + v)
        }
        if low.hasPrefix("qwen") || low.contains("qwen") {
            let v = num("qwen[^0-9]*(\\d+(?:\\.\\d+)?)")
            return "QW" + (v.isEmpty ? "" : "-" + v)
        }
        return s.count > 12 ? String(s.prefix(11)) + "…" : s
    }

    private static func pick(_ i: Ink) -> NSColor {
        T.hex(UInt32(i.l), UInt32(i.d))
    }

    /// FNV-1a：不加盐、不依赖随机数，同一个名字跨进程跨版本都是同一个色。
    private static func hash(_ s: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return Int(h % 1_000_000)
    }

    private static func blend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let x = a.usingColorSpace(.sRGB) ?? a
        let y = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: x.redComponent * (1 - t) + y.redComponent * t,
                       green: x.greenComponent * (1 - t) + y.greenComponent * t,
                       blue: x.blueComponent * (1 - t) + y.blueComponent * t,
                       alpha: 1)
    }
}
