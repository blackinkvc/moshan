import Foundation

// 中台 `/api/dash` 的形状以 `rust/moshan-server` 为准（跟 mac 原生版
// `native/Sources/MoshanNative/Models.swift` 是同一份数据的两个裁剪版）。
//
// 规矩照抄 mac 版：
// - 缺字段一律 optional —— 后端加字段不该把客户端打挂；
// - 解码器开 `.convertFromSnakeCase`，所以**不要**写显式 CodingKeys，
//   写了就是拿「已经转过的键」去匹配 `used_pct`，一个都接不上、静默变 0。

public struct DashSnapshot: Decodable, Sendable {
    public var now: String?
    public var today: String?
    public var weekday: String?
    public var root: String?
    public var services: [Service]?
    public var disk: Disk?
    public var gallery: Gallery?
    public var reader: Reader?
    public var media: Media?
    public var health: Health?
    public var worklog: Worklog?
    public var report: Report?
    public var files: Files?
    public var library: Library?
    public var lifecycle: Lifecycle?
    public var llmcost: LLMCost?
    public var trends: Trends?
}

/// 一个插件 / 本体服务的在线状态（`services` 数组）。
public struct Service: Decodable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var port: Int?
    public var href: String?
    public var up: Bool?
    public var lazy: Bool?
    public var installed: Bool?
    public var why: String?
}

public struct Disk: Decodable, Sendable {
    public var usedPct: Double?
    public var freeH: String?
    public var totalH: String?
    public var usedH: String?
}

public struct Gallery: Decodable, Sendable {
    public var articles: Int?
    public var images: Int?
    public var bytesH: String?
    public var live: Int?
    public var video: Int?
    public var gif: Int?
    public var todayNew: Int?
    public var favs: Int?
    public var indexAt: String?
}

public struct Reader: Decodable, Sendable {
    public var total: Int?
    public var read: Int?
    public var unread: Int?
    public var pct: Double?
    public var chars: Int?
    public var charsH: String?
    public var favs: Int?
}

public struct Media: Decodable, Sendable {
    public var up: Bool?
    public var titles: Int?
    public var episodes: Int?
    public var bytesH: String?
    public var pending: Int?
    public var lastAt: String?
}

public struct Health: Decodable, Sendable {
    public var status: String?
    public var at: String?
    public var anomalyCount: Int?
    public var ageMinutes: Double?
    public var overdue: Bool?
    public var lastRunAt: String?
    public var lastStatus: String?
}

public struct Worklog: Decodable, Sendable {
    public var total: Int?
    public var runs: Int?
    public var ok: Int?
    public var fail: Int?
    public var skip: Int?
    public var host: String?
    public var at: String?
    public var items: [Item]?

    public struct Item: Decodable, Identifiable, Sendable {
        public var id: String?
        public var task: String?
        public var detail: String?
        public var status: String?
        public var start: String?
        public var plugin: String?
    }
}

public struct Report: Decodable, Sendable {
    public var count: Int?
    public var updatedAt: String?
    public var latest: Latest?

    public struct Latest: Decodable, Sendable {
        public var key: String?
        public var file: String?
        public var head: String?
    }
}

public struct Files: Decodable, Sendable {
    public var inbox: Int?
    public var today: Int?
    public var todayH: String?
}

public struct Library: Decodable, Sendable {
    public var state: String?
    public var blocked: Bool?
    public var dir: String?
    public var hint: String?
}

public struct Lifecycle: Decodable, Sendable {
    public var days: Int?
    public var ver: String?
    public var boots: Int?
    public var appOpens: Int?
    public var crashes: Int?
    public var uptimeAvg: Double?
    public var uptimeMax: Double?
    public var running: Running?

    public struct Running: Decodable, Sendable {
        public var since: String?
        public var secs: Double?
        public var ver: String?
    }
}

public struct LLMCost: Decodable, Sendable {
    public var ready: Bool?
    public var up: Bool?
    public var at: String?
    public var nApi: Int?
    public var obs: Int?
    public var nSources: Int?
}

public struct Trends: Decodable, Sendable {
    public var date: String?
    public var status: String?
    public var stats: Stats?

    public struct Stats: Decodable, Sendable {
        public var new: Int?
        public var dayTotal: Int?
        public var news: Int?
        public var github: Int?
        public var hf: Int?
        public var crowd: Int?
    }
}

/// `/api/ping` 的返回（只用来点亮顶栏那颗状态点）。
public struct Ping: Decodable, Sendable {
    public var ok: Bool?
    public var ver: String?
    public var now: String?
}
