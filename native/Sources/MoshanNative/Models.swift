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
    /// 心跳自检（`/api/dash` 的 heartbeat 段）：口袋自己每 5 分钟跑一遍，
    /// 跟 8774 在不在没关系 —— 巡检服务停了，这一份照常有数。
    var heartbeat: DashHeartbeat?
    var dedupe: DashDedupe?
    var ocr: DashOcr?
    var library: DashLibrary?
    var trends: DashTrends?
    var report: DashReport?
    var worklog: DashWorklog?
    var storm: DashStorm?
    var lifecycle: DashLifecycle?
}

/// 本体启停（`/api/dash` 的 lifecycle 段）：中台自己什么时候开、什么时候关、
/// 换过几次版本。形状以 `rust/moshan-server/src/lifecycle.rs::payload` 为准。
struct DashLifecycle: Decodable {
    var days: Int?
    var ver: String?
    var boots: Int?
    var appOpens: Int?
    var crashes: Int?
    var updates: Int?
    var uptimeAvg: Double?
    var uptimeMax: Double?
    var onlineSecs: Double?
    var running: Running?
    var versions: [String]?
    var daysArr: [Day]?
    var events: [Event]?
    var total: Int?

    // 不需要 CodingKeys：Hub 的解码器开了 `.convertFromSnakeCase`，
    // uptime_avg / days_arr 自动对到 uptimeAvg / daysArr。
    // **别写显式 rawValue** —— 那样反而是拿「已经转过的键」去匹配 "uptime_avg"，
    // 一个都接不上，四个字段全静默变 0（这一版踩过）。

    struct Running: Decodable {
        var since: String?
        var secs: Double?
        var ver: String?
    }
    struct Day: Decodable {
        var d: String?
        var n: Int?
        var mins: Int?
    }
    /// 一段（一次启动到下一次启动之间）。`ok == false` 且 `secs` 有值 = 上一段没善终。
    struct Event: Decodable {
        var t: String?
        var ev: String?
        var ver: String?
        var secs: Double?
        var ok: Bool?
        var end: String?
        var role: String?
    }
}

/// 风暴看门狗（`/api/dash` 的 storm 段）：机器有没有被一堆进程拖住。
struct DashStorm: Decodable {
    var items: [Item]?
    var total: Int?
    var nowMb: Double?
    var baseMb: Double?
    var thresholdMb: Double?
    var at: String?
    var sampled: Bool?
    var host: String?
    /// 一场已结束的风暴。字段照 `stormwatch.py` 写进 `异常.json` 的原样：
    /// 起点 / 收尾 / 峰值（及峰值那一刻）/ 那一刻最占内存的几个进程。
    /// 老模型读的是 `name/mb/at` —— 那是另一个口子的形状，看门狗账本里根本没有，
    /// 所以「过去几场风暴」以前一条都画不出来（错在模型，不是数据）。
    struct Item: Decodable, Identifiable {
        var start: String?
        var end: String?
        var peakMb: Double?
        var peakAt: String?
        var procs: [Proc]?
        var samples: Int?
        var kind: String?
        var id: String { (start ?? "") + (end ?? "") }

        /// `procs` 每项是 `["WezTerm", 812.4]` 这种二元组，不是对象。
        struct Proc: Decodable {
            var name: String
            var mb: Double
            init(from d: Decoder) throws {
                var c = try d.unkeyedContainer()
                name = (try? c.decode(String.self)) ?? "—"
                mb = (try? c.decode(Double.self)) ?? 0
            }
        }
    }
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
    /// 按需服务：关着是常态（网页版画虚线边、空心点，不报红）
    var lazy: Bool?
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
    var unreadList: [ReaderItem]?
}

struct ReaderItem: Decodable, Identifiable {
    var rel: String?
    var title: String
    var topic: String?
    var chars: Int?
    var read: Bool?
    var id: String { rel ?? title }
}

struct DashMedia: Decodable {
    var up: Bool?
    var titles: Int?
    var episodes: Int?
    var bytesH: String?
    var pending: Int?
}

/// `/api/dash` 的 `llmcost` 段（13-算价/out/accuracy.json 的快照，只读不重算）。
///
/// 网页版那张卡是「五行键值 + 冲突清单 + 入口」：最低价 / 回本点 / 核验 / 价格史 / 平台。
/// 原来原生只解了 cheapest / bestPlan 两个字段，所以只能画两行、也说不出「核验过几条」
/// 和「这三个月谁涨谁跌」—— `counts` 与 `history` 这两段就是那次补的。
struct DashLLMCost: Decodable {
    var ready: Bool?
    var up: Bool?
    var at: String?
    var age: Int?
    var nApi: Int?
    var nPlans: Int?
    var nRigs: Int?
    var nSources: Int?
    var obs: Int?
    var cheapest: LLMOffer?
    var cheapestAny: LLMOffer?
    var bestPlan: LLMOffer?
    var counts: Counts?
    var history: History?
    var conflicts: [Conflict]?

    struct Counts: Decodable {
        var conflict: Int?
        var confirmed: Int?
        var unverified: Int?
        var singleSource: Int?
        var incomparable: Int?
    }

    /// 价格史：`from`/`to` 是区间两端，`top` 是这段时间里动得最多的几个模型。
    struct History: Decodable {
        var nDates: Int?
        var nChanged: Int?
        var nModels: Int?
        var nPlatforms: Int?
        var spreadMax: Double?
        var from: String?
        var to: String?
        var top: [Move]?
    }

    struct Move: Decodable {
        var name: String
        var pct: Double?
    }

    /// 同模型在不同平台对不上的一条（`rel` 是跟上游差多少百分比）。
    struct Conflict: Decodable {
        var name: String
        var provider: String?
        var metric: String?
        var rel: Double?
    }
}

struct LLMOffer: Decodable {
    var name: String
    var cny: Double?
    var status: String?
}

struct DashFiles: Decodable {
    var inbox: Int?
    var today: Int?
    var todayH: String?
    var recent: [FileItem]?
}

struct FileItem: Decodable, Identifiable {
    var name: String
    var size: String?
    var rel: String?
    var id: String { rel ?? name }
}

// MARK: - /api/transfer（文件传输助手那张卡）

/// `<数据根>/14-传输/消息.jsonl` 的一页。形状以
/// `rust/moshan-server/src/routes/w4b/transfer.rs` 为准。
///
/// **`items` 是新的在前**（服务端倒序吐），画时间线要自己 reverse ——
/// 网页版也是这么干的（`TFR.items.slice().reverse()`）。
/// 以前这张卡读的是 `/api/dash` 的 `files` 段（存图的待整理清单），
/// 那是另一回事：那边只有文件名、没有「谁发的 / 什么时候 / 什么话」，
/// 所以才画不出微信那样的对话窗。
struct TransferPayload: Decodable {
    var items: [Item]?
    var total: Int?
    var at: String?
    var stats: Stats?
    var push: Push?

    struct Item: Decodable, Identifiable {
        var id: String
        var at: String?
        /// 谁发的：`wechat` / `xhs` / `web`（本机）……
        var src: String?
        /// text / link / image / file / video / voice
        var kind: String?
        var text: String?
        var name: String?
        /// 人类可读体积（`14.3 MB`），服务端算好的
        var sizeH: String?
        /// kind == link 时服务端抠出来的 URL（可能一条消息里好几个）
        var links: [String]?
    }

    struct Stats: Decodable {
        var total: Int?
        var today: Int?
        var files: Int?
        var images: Int?
        var wechat: Int?
        var bytesH: String?
    }

    /// 推送账本：`failed > 0` 就是「记账成功但本体没到手机」，卡片上要亮出来。
    struct Push: Decodable {
        var hours: Int?
        var total: Int?
        var failed: Int?
        var ok: Int?
        var error: String?
        var names: [String]?
        var ids: [String]?
    }
}

struct DashHealth: Decodable {
    var status: String?
    var anomalyCount: Int?
    var newItems: Int?
    var prevNewItems: Int?
    var ageMinutes: Double?
    var lastRunAt: String?
    var stoppedDays: Int?      // 采集服务停了多久（中台按 latest.json 的 mtime 判）
    var stoppedAt: String?
    var anomalies: [HealthIssue]?
    var qdrantOk: Bool?
    var qdrantPoints: Int?
    /// 抓取源这一轮的账：`failed` 个失败 / `duplicate` 条重复。
    var sources: Sources?
    struct Sources: Decodable {
        var failed: Int?
        var kept: Int?
        var duplicate: Int?
    }
}

/// 心跳自检：`checks` 每条是「一个检查项 + 一句人话」。
/// `level` 只影响没通过时画成红还是橙（critical / warn / info）。
struct DashHeartbeat: Decodable {
    var ok: Bool?
    var at: String?
    var running: Bool?
    var heal: Bool?
    var checks: [Check]?
    struct Check: Decodable, Identifiable {
        var id: String
        var name: String?
        var ok: Bool?
        var level: String?
        var detail: String?
    }
}

/// 去重（8760 那套的账）：多少组重复、释放了多少。
struct DashDedupe: Decodable {
    var at: String?
    var groups: Int?
    var freedH: String?
    var images: Int?
    var running: Bool?
}

/// OCR：转了多少篇、失败几篇、多少字。
struct DashOcr: Decodable {
    var at: String?
    var done: Int?
    var failed: Int?
    var chars: Int?
    var running: Bool?
}

struct HealthIssue: Decodable, Identifiable {
    var id: String
    var category: String?
    var severity: String?
    var summary: String
    var suggestion: String?
}

// MARK: - 日报 / 趋势 / 中台在做的事

struct DashReport: Decodable {
    var count: Int?
    var latest: Latest?
    var updatedAt: String?
    struct Latest: Decodable {
        var key: String?
        var file: String?
        var head: String?
    }
}

struct DashTrends: Decodable {
    var date: String?
    var status: String?
    var stats: Stats?
    var sources: [Source]?
    var failedSources: [String]?
    struct Stats: Decodable {
        var new: Int?
        var dayTotal: Int?
        var news: Int?
        var github: Int?
        var hf: Int?
        var crowd: Int?
    }
    struct Source: Decodable, Identifiable {
        var source: String
        var ok: Bool?
        var items: Int?
        var id: String { source }
    }
}

struct DashWorklog: Decodable {
    var items: [Item]?
    /// 插件筛选条的名单：后端按 `_工作台/plugins.json` 现读，加插件这里自动多一颗。
    /// `n` = 出过多少条活，`fail` = 其中几条挂的。`n == 0` 的也留着 ——
    /// 网页版就是这个口径（装了却找不到入口比「还没有记录」更让人困惑）。
    var plugins: [Plugin]?
    /// 进行中的条数（`items` 里 status == "run" 的）
    var runs: Int?
    /// 这份账的生成时刻（`2026-12-04 21:59:04`），卡头「21:59 更新」用它
    var at: String?
    /// agent 会话流水（网页版「Agent 监控」卡的主视图就是这个）。
    /// 跟 items 不是一回事：items 是中台插件自己记的活，host 是各 AI 客户端
    /// 这一轮在干什么 —— 标题、走了几步、用了哪个模型、烧了多少 token。
    var host: [Host]?
    var clients: [Client]?
    var total: Int?
    var ok: Int?
    var fail: Int?
    var ai: Int?

    struct Plugin: Decodable, Identifiable {
        var id: String
        var name: String?
        var glyph: String?
        var n: Int?
        var fail: Int?
    }

    struct Item: Decodable, Identifiable {
        var id: String
        var plugin: String?
        var task: String?
        var detail: String?
        var status: String?      // run / ok / fail / warn / skip
        var start: String?
        var end: String?
        var secs: Double?
        /// 谁干的：`kind == "ai"` 的那条就是状态栏「AI N」数的东西
        var sources: [Source]?
        /// 同一天同一条任务重复了几次（网页版「收到 · 链接 ×13」）
        var count: Int?

        struct Source: Decodable {
            var kind: String?
            var name: String?
        }
    }

    struct Client: Decodable, Identifiable {
        var name: String?
        var n: Int?
        var id: String { name ?? "?" }
    }

    struct Host: Decodable, Identifiable {
        var id: String
        var sid: String?
        var task: String?
        var detail: String?
        var rest: String?
        var status: String?      // run / ok / fail / warn / skip
        var start: String?
        var end: String?
        var secs: Double?
        /// 进行中那一行的起点（毫秒），前端据此走秒表
        var t0: Double?
        var client: String?
        var sources: [Source]?
        var children: [Child]?
        /// 「项目」那一列：这条会话属于哪个目录/仓库
        var project: String?
        var tokens: Tokens?

        struct Source: Decodable {
            var kind: String?
            var name: String?
        }
        struct Child: Decodable, Identifiable {
            var start: String?
            var detail: String?
            var id: String { (start ?? "") + (detail ?? "") }
        }
        struct Tokens: Decodable {
            var total: Double?
            var `in`: Double?
            var out: Double?
        }
    }
}

// MARK: - /api/ledger

struct LedgerPayload: Decodable {
    var summary: Summary?
    var items: [LedgerItem]?
    struct Summary: Decodable {
        var total: Int?
        var owned: Int?
        var spent: Double?
        var net: Double?
        var pnl: Double?
    }
}

struct LedgerItem: Decodable, Identifiable {
    var id: String
    var name: String
    var platform: String?
    var boughtAt: String?
    var price: Double?
    var category: String?
    var status: String?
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
    var nav: Int?          // >0 表示占底栏一格（网页端按这个排序、改名）
    var shell: String?     // frame=内嵌 iframe / native=本页自己画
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
        // 墨录（记账 + 笔记）。不用 ext 那个下载箭头 —— 它跟 LocalSend 之类的
        // 外部程序撞图，左栏里两条一模一样的图标分不清谁是谁。
        case "molu":     return "square.and.pencil"
        // 三个一级入口各有各的图标。以前只补了 `molu` 一个，`money` / `clip` 全落到
        // 兜底的拼图块 —— 底栏五个入口里四个长一样，认不出谁是谁。
        case "money":    return "yensign.circle"
        case "clip":     return "scissors"
        case "save":     return "tray.and.arrow.down"
        case "nest":     return "hexagon"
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
    var months: [String]?
    var counts: Counts?
    var days: [FlowDay]?

    struct Counts: Decodable {
        var days: Int?
        var items: Int?
        var done: Int?
        var trips: Int?
        /// 「未完成」只数明确标了 `done: false` 的（网页版 `f.open`）
        var open: Int?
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

// MARK: - /api/brief · /api/plan

struct BriefPayload: Decodable {
    var day: String?
    var yest: String?
    var weekday: String?
    var generatedAt: String?
    var sections: [Section]?
    /// 落过盘的日子（新的在前）。服务端把 `10-系统记录/简报/` 下的文件名直接吐出来了 ——
    /// 里面混着 `_推送` 和 `<日期>.sent`，用之前得自己筛一遍（见 `briefDays`）。
    var days: [String]?
    struct Section: Decodable, Identifiable {
        var id: String
        var title: String
        var head: String?
        var badge: String?
        /// 这一段的正文（网页版展开后那几行）。缺字段 = 只有标题那一行。
        var lines: [String]?
        /// 用户勾的「这段发不发微信」（`/api/brief` 的 push 字段）。缺字段 = 发，
        /// 判空必须按 true 走 —— 老服务端/旧缓存里没有这个键。
        var push: Bool?
    }
}

struct PlanPayload: Decodable {
    var ok: Bool?
    var updatedAt: String?
    var projects: [Project]?
    var inbox: [Inbox]?
    var inboxN: Int?
    /// 整份计划的账（卡头那枚 `147/171` 和下面那根 4px 总进度条）
    var stat: Stat?
    struct Stat: Decodable {
        var done: Int?
        var total: Int?
        var doneToday: Int?
        var pct: Int?
    }
    struct Project: Decodable, Identifiable {
        var id: String
        var name: String
        var status: String?
        var tasks: [Task]?
        /// 这个项目自己的完成度（网页版项目行尾的 `11/13`）。不是所有接口都带。
        var stat: Stat?
        /// 这个项目吃掉多少 token（`usage.tok`，网页版行尾那枚 7.19B 的徽章）
        var usage: Usage?
        struct Usage: Decodable {
            var tok: Int?
            var n: Int?
        }
    }
    struct Task: Decodable, Identifiable {
        var id: String
        var t: String
        var done: Bool?
        var due: String?
        /// 已经在 Agent 总线里（网页版那个 ↑ 变主色）
        var a: Bool?
        /// 多级子任务。网页版能折能展开，原生也要，不然「Agent 总线 7/8」点开只有一层。
        var children: [Task]?
    }
    /// 收件箱里那条「想到什么先写」的原文 + 服务端算出来的归位建议。
    struct Inbox: Decodable, Identifiable {
        var id: String
        var t: String
        var agentAt: String?
        var hint: Hint?
        struct Hint: Decodable {
            var proj: String?
            var projName: String?
            var task: String?
            var taskId: String?
            var newTask: Bool?
            var score: Double?
            var why: String?
            var ai: Bool?
        }
    }
}

// MARK: - 工作台卡片目录

/// 卡片 id 沿用网页版那套（data-card），这样两边的板可以一一对上。
enum CardCatalog {
    /// 网页版默认首页的卡片顺序（DEFAULT_COLS 摊平），Swift 版第一块板照它建。
    static let defaultBoardCards = [
        "pocketwork", "hostwork", "moon", "uptime", "brief", "aiplan", "flowlog",
        "transfer", "todo", "event", "diary", "ledger",
        "memo", "collect", "read",
        "ops", "svcgrid", "trends", "media", "llmcost", "apps"
    ]

    /// 已经用 AppKit 重画过的卡
    static let native: Set<String> = [
        "todo", "event", "flowlog", "svcgrid", "collect", "hostwork",
        // 2026-12-02 第二批：板上这一屏不该再有「还在网页版里跑」
        "pocketwork", "transfer", "read", "ops", "trends", "media",
        "llmcost", "apps", "memo", "diary", "ledger", "moon",
        "uptime",
        "brief", "aiplan",
        // 2026-12-02 第三批：巡检页 / Agent 监控页的那批卡（用户报「很多卡片丢了」）
        "hwkpi", "mspec", "diskbrowse", "inspLog", "sysmap", "fdocs", "storm",
        "hwproc", "hwmemday", "lifecyc",
        "hwtask", "hwtok", "hwbill", "hwptok", "hwpsec", "hwagent", "hwprm",
        "hwphr", "hwlink", "hwcal", "hwhod", "hwscreen", "hwtime", "hwhour",
        "hwstrat", "hwindex", "wbtasks"
    ]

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
        "trends": "新闻与磁盘",
        "media": "媒体库",
        "llmcost": "Token 价格追踪",
        "apps": "外部插件",
        "moon": "月相",
        "uptime": "中台使用",
        "brief": "每日简报",
        "aiplan": "AI 工作计划",
        // 巡检页
        "hwkpi": "这台机器",
        "mspec": "机器规格",
        "diskbrowse": "磁盘文件",
        "inspLog": "巡检日志",
        "sysmap": "系统地图",
        "fdocs": "功能文档",
        "storm": "风暴看门狗",
        "hwproc": "进程消耗",
        "hwmemday": "今天内存曲线",
        "lifecyc": "本体启停",
        // Agent 监控页
        "wbtasks": "后台任务",
        "hwtask": "母任务",
        "hwtok": "花费与用量",
        "hwbill": "计费账号",
        "hwptok": "每条 token",
        "hwpsec": "每条耗时",
        "hwagent": "分 agent",
        "hwprm": "提示词",
        "hwphr": "提示词分时",
        "hwlink": "链接与图片",
        "hwcal": "活跃度",
        "hwhod": "分小时",
        "hwscreen": "屏幕时间",
        "hwtime": "时间投入",
        "hwhour": "活跃时段",
        "hwstrat": "知识地层",
        "hwindex": "知识指数"
    ]

    static let icons: [String: String] = [
        "todo": "checklist", "event": "calendar", "diary": "book.closed",
        "ledger": "yensign.circle", "memo": "note.text", "collect": "photo.on.rectangle",
        "read": "text.book.closed", "ops": "stethoscope", "svcgrid": "server.rack",
        "trends": "chart.line.uptrend.xyaxis", "media": "film", "llmcost": "tag",
        "apps": "square.grid.2x2", "flowlog": "list.bullet.rectangle",
        "hostwork": "cpu", "pocketwork": "shippingbox", "transfer": "arrow.left.arrow.right",
        "moon": "moon.stars", "uptime": "clock", "brief": "text.redaction", "aiplan": "target",
        "hwkpi": "desktopcomputer", "mspec": "cpu", "diskbrowse": "internaldrive",
        "inspLog": "doc.text.magnifyingglass", "sysmap": "map", "fdocs": "book",
        "storm": "shield.lefthalf.filled", "hwproc": "chart.bar",
        "hwmemday": "waveform.path.ecg", "lifecyc": "power",
        "wbtasks": "terminal", "hwtask": "point.3.connected.trianglepath.dotted", "hwtok": "yensign.circle",
        "hwbill": "doc.text", "hwptok": "number", "hwpsec": "timer",
        "hwagent": "person.2", "hwprm": "text.bubble", "hwphr": "clock",
        "hwlink": "link", "hwcal": "calendar", "hwhod": "chart.bar.xaxis",
        "hwscreen": "display", "hwtime": "hourglass", "hwhour": "clock.badge.checkmark",
        "hwstrat": "square.3.layers.3d", "hwindex": "chart.line.uptrend.xyaxis"
    ]

    static func title(_ id: String) -> String { titles[id] ?? id }
    static func icon(_ id: String) -> String { icons[id] ?? "square.dashed" }
}
