import Foundation

// 中台 JSON 的形状以 `rust/moshan-server` 为准（见 routes/w1.rs、w4b、w6a）。
// 这里只解 Swift 界面真正要用到的字段：缺字段一律 optional，
// 多出来的字段不管 —— 后端加字段不该把客户端打挂。

// MARK: - /api/dash

struct DashSnapshot: Decodable {
    var now: String?
    var today: String?
    var weekday: String?
    var root: String?
    var services: [DashService]?
    var disk: DashDisk?
    var gallery: DashGallery?
    var reader: DashReader?
    var media: DashMedia?
    var llmcost: DashLLMCost?
    var files: DashFiles?
    var health: DashHealth?
    var library: DashLibrary?
}

/// 资料库（`library_dir`）这一轮能不能读。
/// 读不到时 gallery / reader 会**静默**变 0 —— 界面得自己说明白，
/// 不然用户只看到「数据没了」（2026-11-30 就是这么误判成「存图挂了」的）。
struct DashLibrary: Decodable {
    var state: String?
    var blocked: Bool?
    var dir: String?
    var hint: String?
}

struct DashService: Decodable, Identifiable {
    var id: String
    var name: String
    var port: Int?
    var up: Bool?
    var soon: Bool?
    var installed: Bool?
    var why: String?
}

struct DashDisk: Decodable {
    var usedPct: Double?
    var freeH: String?
    var totalH: String?
    var usedH: String?
}

struct DashGallery: Decodable {
    var articles: Int?
    var images: Int?
    var bytesH: String?
    var live: Int?
    var video: Int?
    var todayNew: Int?
}

struct DashReader: Decodable {
    var total: Int?
    var read: Int?
    var unread: Int?
    var pct: Double?
    var charsH: String?
    var weekNew: Int?
}

struct DashMedia: Decodable {
    var up: Bool?
    var titles: Int?
    var episodes: Int?
    var bytesH: String?
    var pending: Int?
}

struct DashLLMCost: Decodable {
    var ready: Bool?
    var up: Bool?
    var age: Int?
    var nApi: Int?
    var nPlans: Int?
    var nSources: Int?
    var obs: Int?
}

struct DashFiles: Decodable {
    var inbox: Int?
    var today: Int?
    var todayH: String?
}

struct DashHealth: Decodable {
    var status: String?
    var anomalyCount: Int?
    var newItems: Int?
}

// MARK: - /api/apps

struct AppsPayload: Decodable {
    var builtin: [AppEntry]?
    var custom: [AppEntry]?
}

struct AppEntry: Decodable, Identifiable {
    var id: String
    var name: String
    var note: String?
    var url: String?
    var port: Int?
    var host: String?
    var scope: String?
    var group: String?
    var soon: Bool?
    var kind: String?
    var glyph: String?
    var up: Bool?          // 服务端有时带上运行态
    var ext: String?       // 第三方程序：非空表示这条是「外部应用」（值是 exe / app 名）
    var installed: Bool?   // 第三方程序装没装
}

/// 插件图标：网页版有一张 `GLYPH` 表（每个插件一个 24×24 线性 SVG）。
/// 原生这边对应到 SF Symbol —— 同一套语义、同一种线性风格，比 emoji 规整得多。
/// 键就是 `/api/apps` 返回的 `glyph` 字段；认不出来的一律给拼图（网页版的 plugin 兜底）。
enum Glyph {
    static func symbol(_ g: String?) -> String {
        switch g ?? "" {
        case "pocket":   return "tray.full"
        case "gallery":  return "photo"
        case "reader":   return "book"
        case "media":    return "film"
        case "inspect":  return "checkmark.shield"
        case "follow":   return "dot.radiowaves.left.and.right"
        case "review":   return "magnifyingglass.circle"
        case "hostwork": return "waveform.path.ecg"
        case "llmcost":  return "yensign"
        case "ledger":   return "receipt"
        case "flow":     return "line.3.horizontal"
        case "devices":  return "power"
        case "games":    return "gamecontroller"
        case "url":      return "globe"
        case "github":   return "arrow.triangle.branch"
        case "equity":   return "chart.bar.xaxis"
        case "brief":    return "doc.text"
        case "ext":      return "arrow.down.square"
        case "plus":     return "plus"
        default:         return "puzzlepiece"
        }
    }
}

// MARK: - /api/overview

struct OverviewPayload: Decodable {
    var now: String?
    var machine: OverviewMachine?
    var apps: [OverviewApp]?
    var spec: OverviewSpec?

    struct OverviewMachine: Decodable {
        var cpuPct: Double?
        var mem: Mem?
        var disk: Disk?
        var load: [Double]?
        var cpus: Int?
        var uptimeH: Double?
        var power: Power?
        var gpu: GPU?

        struct Mem: Decodable { var memPct: Double?; var memGb: Double?; var memTotalGb: Double? }
        struct Disk: Decodable { var diskPct: Double?; var freeGb: Double?; var totalGb: Double?; var usedGb: Double? }
        struct Power: Decodable { var watts: Double?; var hasBattery: Bool?; var batteryPct: Double? }
        struct GPU: Decodable { var usedGb: Double?; var utilPct: Double? }
    }

    struct OverviewApp: Decodable, Identifiable {
        var name: String
        var cpu: Double?
        var mem: Double?
        var id: String { name }
    }

    struct OverviewSpec: Decodable {
        var model: M?
        var chip: C?
        var os: O?
        struct M: Decodable { var name: String?; var id: String? }
        struct C: Decodable { var name: String? }
        struct O: Decodable { var name: String?; var ver: String? }
    }
}

// MARK: - /api/flow

struct FlowPayload: Decodable {
    var month: String?
    var counts: Counts?
    var days: [FlowDay]?

    struct Counts: Decodable {
        var days: Int?
        var items: Int?
        var done: Int?
        var trips: Int?
    }

    struct FlowDay: Decodable, Identifiable {
        var date: String
        var title: String?
        var items: [FlowItem]?
        var id: String { date }
    }

    struct FlowItem: Decodable, Identifiable {
        var id: String
        var text: String
        var cat: String?
        var kind: String?
        var level: Int?
        var done: Bool?
    }
}

// MARK: - 待办 / 行程（/api/notes，保原始字典，写入时原样送回）

struct TodoItem: Identifiable {
    let id: String
    var text: String
    var done: Bool
    var due: String?
}

struct EventItem: Identifiable {
    let id: String
    var title: String
    var date: String
    var time: String?
    var place: String?
    var done: Bool
}

// MARK: - 工作台卡片目录

/// 卡片 id 沿用网页版那套（data-card），这样两边的板可以一一对上。
enum CardCatalog {
    /// 网页版默认首页的卡片顺序（DEFAULT_COLS 摊平），Swift 版第一块板照它建。
    static let defaultBoardCards = [
        "pocketwork", "hostwork", "flowlog",
        "transfer", "todo", "event", "diary", "ledger",
        "memo", "collect", "read",
        "ops", "svcgrid", "trends", "media", "llmcost", "apps"
    ]

    /// 已经用 SwiftUI 重画过的卡（P1-a 先做这几张）
    static let native: Set<String> = ["todo", "event", "flowlog", "svcgrid", "collect", "hostwork"]

    static let titles: [String: String] = [
        "pocketwork": "中台在做的事",
        "hostwork": "Agent 监控",
        "flowlog": "工作流水",
        "transfer": "文件传输助手",
        "todo": "待办",
        "event": "行程",
        "diary": "日记",
        "ledger": "记账",
        "memo": "备忘",
        "collect": "看图与阅读",
        "read": "阅读进度",
        "ops": "系统巡检",
        "svcgrid": "服务与磁盘",
        "trends": "趋势",
        "media": "媒体库",
        "llmcost": "Token 价格追踪",
        "apps": "我的应用",
        "moon": "月相",
        "brief": "每日简报",
        "aiplan": "AI 工作计划"
    ]

    static let icons: [String: String] = [
        "todo": "checklist", "event": "calendar", "diary": "book.closed",
        "ledger": "yensign.circle", "memo": "note.text", "collect": "photo.on.rectangle",
        "read": "text.book.closed", "ops": "stethoscope", "svcgrid": "server.rack",
        "trends": "chart.line.uptrend.xyaxis", "media": "film", "llmcost": "tag",
        "apps": "square.grid.2x2", "flowlog": "list.bullet.rectangle",
        "hostwork": "cpu", "pocketwork": "shippingbox", "transfer": "arrow.left.arrow.right",
        "moon": "moon.stars", "brief": "text.redaction", "aiplan": "target"
    ]

    static func title(_ id: String) -> String { titles[id] ?? id }
    static func icon(_ id: String) -> String { icons[id] ?? "square.dashed" }
}
