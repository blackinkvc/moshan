import AppKit
import Foundation

/// 一个进程里唯一的数据源。没有 Combine、没有 SwiftUI —— 界面靠 onChange 回调重画。
/// 网络都在 await 里跑，回主线程赋值（@MainActor）。
@MainActor
final class Hub {

    enum Status: Equatable {
        case connecting
        case online
        case offline(String)
        case stuck(Int)
        /// 端口在听，但 HTTP 不回话 —— 十有八九是磁盘权限（TCC）把 open() 卡住了
        case blocked

        var text: String {
            switch self {
            case .connecting: return "连接中"
            case .online: return "在线"
            case .offline(let m): return m
            case .stuck(let code): return "端口通了不回话（HTTP \(code)）"
            case .blocked: return "需要磁盘权限"
            }
        }
        var isOnline: Bool { if case .online = self { return true }; return false }
    }

    /// 任何一次数据变化都调它；界面在里面重建（P1-a 直接整片重画，几十个视图，够快）
    var onChange: (() -> Void)?

    private(set) var status: Status = .connecting { didSet { if status != oldValue { onChange?() } } }
    private(set) var dash: DashSnapshot?
    private(set) var builtin: [AppEntry] = []
    private(set) var custom: [AppEntry] = []
    private(set) var flow: FlowPayload?
    private(set) var overview: OverviewPayload?
    private(set) var notesRaw: [String: Any] = [:]
    /// `/api/uptime`：中台使用时长（按设备）。服务端扫归档 + 快照后缓存 5 分钟，
    /// 这一路跟着 60 秒轮询一起拉，几十毫秒。
    private(set) var uptimeRaw: [String: Any] = [:]
    private(set) var ledger: LedgerPayload?
    private(set) var brief: BriefPayload?
    private(set) var plan: PlanPayload?
    /// 传输助手：`/api/transfer` 的一页（新的在前）。这张卡以前读 `dash.files`，
    /// 那是存图的待整理清单 —— 只有文件名，画不出「谁、什么时候、说了什么」。
    private(set) var transfer: TransferPayload?

    /// 巡检 / Agent 监控那些卡片要的原始字典。
    ///
    /// 这三路（overview / pulse / workstat）字段多得离谱，而且随业务长：
    /// 用 Decodable 一处少写就整页空白。这里留原始字典，卡片按需手取（js/jn/jb），
    /// 接口多一个少一个字段都不至于把卡打没。
    private(set) var overviewRaw: [String: Any] = [:]
    /// `/api/dash` 的原样 JSON —— 强类型模型没覆盖的段（巡检流水等）从这里取。
    private(set) var dashRaw: [String: Any] = [:]
    private(set) var pulseRaw: [String: Any] = [:]
    private(set) var workstatRaw: [String: Any] = [:]
    private(set) var inspectRaw: [String: Any] = [:]
    /// `/api/tasks?range=all`：母任务那张卡要的会话树（空间 → 会话 → 说过的话）。
    /// 一次拉全量，窗口（7 天 / 30 天 / 全部）在前端切片 —— 换范围不再等 0.6 秒的会话库扫描。
    private(set) var tasksRaw: [String: Any] = [:]
    /// `/api/wbtasks`：WorkBuddy「后台任务」卡（运行中 + 最近结束），独立轻量接口。
    private(set) var wbtasksRaw: [String: Any] = [:]
    /// 进插件页时按需拉那几路（工作台日常不拉，省一次 2–5 秒的扫描）
    private(set) var extrasLoaded = false
    private(set) var lastRefresh: Date?
    private(set) var refreshing = false
    /// 刷新途中又被叫了一次（服务刚起来那一下）：这一轮完了立刻再跑一轮，
    /// 不能像以前那样直接 `return` —— 被丢掉的正是最先到的那次唤醒。
    private var queuedRefresh = false
    /// 连续 ping 失败次数。端口在听但 HTTP 不应答要**连续几次**才判「卡在磁盘权限」，
    /// 否则服务刚起、端口刚绑上那一瞬会被误报成「需要磁盘权限」。
    private var pingFails = 0
    var errorText: String?

    let api: HubAPI
    private var poll: Task<Void, Never>?

    init(cfg: MoshanConfig = .load()) {
        self.api = HubAPI(cfg: cfg)
    }

    // MARK: - 生命周期

    func start() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                // 在线 60 秒一轮（省电）；**但清单还是空的就 1 秒一轮** —— 服务刚起来、
                // 或者接口刚回话的那一下，左栏不能空着等一分钟。
                // 掉线 2 秒一轮：之前 5 秒，用户看到的就是「打开后半天没有插件」。
                let wait: UInt64 = (self?.status.isOnline ?? false)
                    ? ((self?.builtin.isEmpty ?? true) ? 1 : 60)
                    : 2
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
    }

    // MARK: - 刷新

    func refresh() async {
        if refreshing { queuedRefresh = true; return }
        refreshing = true
        repeat {
            queuedRefresh = false
            await refreshOnce()
        } while queuedRefresh
        refreshing = false
    }

    private func refreshOnce() async {
        let alive = await api.ping()
        if !alive {
            pingFails += 1
            Self.log("ping 失败：port=\(api.cfg.localPort) token=\(api.cfg.token.isEmpty ? "空" : "有") "
                     + "端口开=\(ServiceHost.portOpen(api.cfg.localPort)) 第 \(pingFails) 次")
        }
        guard alive else {
            // 端口在听却不应答 = 服务进程活着但卡在磁盘 open 上（隐私授权没给）。
            // 这两种情况在界面上必须分开说，不然用户只会看到「中台没起来」，去重启服务也没用。
            // 只失败一次不算：服务刚绑上端口那一瞬也会这样。
            if pingFails >= 3 && ServiceHost.portOpen(api.cfg.localPort) {
                status = .blocked
            } else {
                status = .offline(api.cfg.token.isEmpty
                                  ? "配置里没有 token"
                                  : "中台没起来（\(api.cfg.localPort) 端口没有服务）")
            }
            return
        }
        pingFails = 0
        status = .online

        // 先拿快的四路（合计几十到一两百毫秒），界面立刻就有东西；
        // `/api/overview` 要 2–5 秒（要扫进程、算磁盘），**必须放后面单独补**。
        // 以前五行 async let 一起 await，等于让左栏的插件清单陪着最慢的那一路等 ——
        // 表现就是「窗口出来了，插件半天不出现」。
        // dash 用 raw 拉一次、本地解两份：一份强类型（`dash`），一份原样（`dashRaw`）。
        // 卡片要的 `inspect` 段（40 条巡检流水 + 中断记录 + 心跳）没进强类型模型，
        // 再单独请求一次 /api/dash 就为拿这一块，不值当。
        async let d: Data? = loadRaw("/api/dash")
        async let a: AppsPayload? = load("/api/apps", AppsPayload.self)
        async let f: FlowPayload? = load("/api/flow", FlowPayload.self,
                                        query: Self.flowMonth.isEmpty ? [:] : ["month": Self.flowMonth])
        async let n: Data? = loadRaw("/api/notes")
        async let l: LedgerPayload? = load("/api/ledger", LedgerPayload.self)
        async let b: BriefPayload? = load("/api/brief", BriefPayload.self,
                                          query: Self.briefDay.isEmpty ? [:] : ["day": Self.briefDay])
        async let pl: PlanPayload? = load("/api/plan", PlanPayload.self)
        // 传输助手：只取最近 60 条（网页版 `loadTransfer` 同一个 limit）。
        // 这一路是读 jsonl 尾巴，几十毫秒，跟上面几路并着拉。
        async let tf: TransferPayload? = load("/api/transfer", TransferPayload.self,
                                              query: ["limit": "60"])
        // 中台使用时长：冷启动服务端要扫 16-虫巢思维/history 归档（~0.2s），
        // 跟上面几路并着拉，不挡界面；服务端缓存 5 分钟，平时是毫秒级。
        async let up: Data? = loadRaw("/api/uptime")

        let (dashV, appsV, flowV, notesD, ledgerV, briefV, planV, tfV, upD) =
            await (d, a, f, n, l, b, pl, tf, up)

        if let dashV {
            dashRaw = (try? JSONSerialization.jsonObject(with: dashV)) as? [String: Any] ?? [:]
            let dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
            if let v = try? dec.decode(DashSnapshot.self, from: dashV) { dash = v }
        }
        if let ledgerV { ledger = ledgerV }
        if let tfV { transfer = tfV }
        if let upD,
           let upObj = try? JSONSerialization.jsonObject(with: upD) as? [String: Any] {
            uptimeRaw = upObj
        }
        if let briefV { adoptBrief(briefV) }
        if let planV { adoptPlan(planV) }
        if let appsV {
            builtin = appsV.builtin ?? []
            custom = appsV.custom ?? []
        }
        if let flowV { flow = flowV }
        if let notesD,
           let obj = try? JSONSerialization.jsonObject(with: notesD) as? [String: Any] {
            notesRaw = obj
        }
        lastRefresh = Date()

        if dash == nil && builtin.isEmpty && flow == nil {
            status = .stuck(200)
        }
        onChange?()

        // 慢的那一路：回来了再补一次重画，不挡上面任何东西
        await reloadOverview()
    }

    /// 机器指标卡头上那排时间范围（今天 / 7 天 / 30 天 / 全部）。
    ///
    /// 服务端 `overview(ctx, range_key, …)` 是真吃这个参数的：
    /// `series_days` = 对应的天数，`machine::snapshots` 只吐这么多天的快照点。
    /// 以前这里写死 `range=1d`（不匹配任何 key，服务端落回 7 天），
    /// 所以换范围这件事在原生上一直是「点了没反应」—— 现在存一份，
    /// 用户在卡头上点的档位跨重启也留着。
    private(set) var overviewRange: String =
        UserDefaults.standard.string(forKey: "moshan.ovrange") ?? "7d"

    /// 换范围：存下来 → 只重拉 overview 这一路（2–5 秒，不牵扯别的接口）。
    func setOverviewRange(_ key: String) {
        guard ["today", "7d", "30d", "all"].contains(key), key != overviewRange else { return }
        overviewRange = key
        UserDefaults.standard.set(key, forKey: "moshan.ovrange")
        Task { await reloadOverview() }
    }

    private func reloadOverview() async {
        guard let d = await loadRaw("/api/overview", query: ["range": overviewRange]) else { return }
        overviewRaw = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        // 注意：这里的 JSONDecoder 必须自己带 `convertFromSnakeCase` ——
        // `api.get` 里那一层是做在方法里的，直接 new 一个 decoder 不带，
        // 解出来全是 nil（卡片上就是 CPU 0%、内存 0.0/0G）。
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        if let ov = try? dec.decode(OverviewPayload.self, from: d) { overview = ov }
        onChange?()
    }

    /// 插件页专用的三路：`/api/pulse`（节奏）、`/api/workstat`（账本）、
    /// `/api/inspect/state`（巡检）。失败只记日志，不把页面变空白 ——
    /// 卡片自己会说「没读到」。
    func loadExtras() async {
        async let p = loadRaw("/api/pulse", query: ["days": "90"])
        // apps=1：每行带上当天的前台应用明细（非AI 那两张卡要用）。
        // 不加的话服务端不吐，180 天全量要多几百 KB。
        async let w = loadRaw("/api/workstat", query: ["days": "180", "apps": "1"])
        async let i = loadRaw("/api/inspect/state")
        async let t = loadRaw("/api/tasks", query: ["range": "all"])
        async let wb = loadRaw("/api/wbtasks")
        let (pd, wd, idd, td, wbd) = await (p, w, i, t, wb)
        if let pd { pulseRaw = (try? JSONSerialization.jsonObject(with: pd)) as? [String: Any] ?? [:] }
        if let wd { workstatRaw = (try? JSONSerialization.jsonObject(with: wd)) as? [String: Any] ?? [:] }
        if let idd { inspectRaw = (try? JSONSerialization.jsonObject(with: idd)) as? [String: Any] ?? [:] }
        if let td { tasksRaw = (try? JSONSerialization.jsonObject(with: td)) as? [String: Any] ?? [:] }
        if let wbd { wbtasksRaw = (try? JSONSerialization.jsonObject(with: wbd)) as? [String: Any] ?? [:] }
        if !overviewRaw.isEmpty { extrasLoaded = true }
        onChange?()
    }

    /// 拉一路数据；失败落到 /tmp/moshan-native.log（不然界面上只看到空白，没法查）
    private func load<T: Decodable>(_ path: String, _ type: T.Type,
                                    query: [String: String] = [:]) async -> T? {
        do { return try await api.get(path, query: query, as: type) }
        catch {
            Self.log("\(path) 失败：\(error)")
            return nil
        }
    }

    private func loadRaw(_ path: String, query: [String: String] = [:]) async -> Data? {
        do { return try await api.data(path, query: query) }
        catch {
            Self.log("\(path) 失败：\(error)")
            return nil
        }
    }

    nonisolated static func log(_ message: String) {
        let line = "\(Date()) \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/moshan-native.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - 待办 / 行程

    var todos: [TodoItem] {
        (notesRaw["todos"] as? [[String: Any]] ?? []).compactMap { row in
            guard let id = row["id"] as? String, let text = row["text"] as? String else { return nil }
            return TodoItem(id: id, text: text,
                            done: row["done"] as? Bool ?? false,
                            due: row["due"] as? String)
        }
    }

    var events: [EventItem] {
        (notesRaw["events"] as? [[String: Any]] ?? []).compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String else { return nil }
            return EventItem(id: id, title: title,
                             date: row["date"] as? String ?? "",
                             time: row["time"] as? String,
                             place: row["place"] as? String,
                             done: row["done"] as? Bool ?? false)
        }
    }

    struct MemoItem: Identifiable {
        var id: String
        var text: String
        var at: String?
    }

    /// 备忘（`notes.json` 的 `memo`，跟网页版同一份数据）
    var memos: [MemoItem] {
        (notesRaw["memo"] as? [[String: Any]] ?? []).enumerated().compactMap { i, row in
            guard let text = row["text"] as? String, !text.isEmpty else { return nil }
            return MemoItem(id: row["id"] as? String ?? "m\(i)", text: text, at: row["at"] as? String)
        }
    }

    /// 日记：`{"2026-11-27": "正文"}`，按日期倒序。今天没写就退回最近一篇。
    var diaries: [(day: String, text: String)] {
        (notesRaw["diary"] as? [String: Any] ?? [:])
            .compactMap { k, v in
                guard let t = v as? String, !t.isEmpty else { return nil }
                return (k, t)
            }
            .sorted { $0.0 > $1.0 }
    }

    func toggleTodo(_ id: String) async {
        var rows = notesRaw["todos"] as? [[String: Any]] ?? []
        guard let i = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        rows[i]["done"] = !(rows[i]["done"] as? Bool ?? false)
        notesRaw["todos"] = rows
        await pushNotes()
    }

    func toggleEvent(_ id: String) async {
        var rows = notesRaw["events"] as? [[String: Any]] ?? []
        guard let i = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        rows[i]["done"] = !(rows[i]["done"] as? Bool ?? false)
        notesRaw["events"] = rows
        await pushNotes()
    }

    /// 加一条行程（行程卡下面的输入框）。日期默认今天、时间可空 —— 跟网页版
    /// 「加一条行程」那一行等价：一句话 + 日期就够了，详细的再点侧栏改。
    func addEvent(_ title: String, date: String, time: String?) async {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var rows = notesRaw["events"] as? [[String: Any]] ?? []
        rows.append([
            "id": "ev" + String(Int(Date().timeIntervalSince1970 * 1000)),
            "title": t,
            "date": date,
            "time": time ?? "",
            "place": "",
            "done": false
        ])
        notesRaw["events"] = rows
        await pushNotes()
    }

    /// 记一条备忘。放在卡里直接写，不用去侧栏。
    func addMemo(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var rows = notesRaw["memo"] as? [[String: Any]] ?? []
        let df = DateFormatter(); df.dateFormat = "MM-dd HH:mm"
        rows.insert([
            "id": "me" + String(Int(Date().timeIntervalSince1970 * 1000)),
            "text": t,
            "at": df.string(from: Date())
        ], at: 0)
        notesRaw["memo"] = rows
        await pushNotes()
    }

    // MARK: - 卡内筛选（换月 / 换日）

    /// 工作流水选中的月份（空 = 最新那个月）。放静态是因为卡片会被整片重建，
    /// 实例上的状态一次刷新就没了 —— 用户点了 11 月，下一轮刷新不能自己跳回 12 月。
    static var flowMonth: String = ""
    /// 工作流水的分类筛选（all / open / 项目名）
    static var flowCat: String = "all"
    /// 每日简报选中的那一天
    static var briefDay: String = ""
    /// 「展开」状态也同理：工作流水的项目 / 简报的段落，键是 卡id|项id
    static var expanded: Set<String> = []

    /// 「中台在做的事」的四把筛子（网页版同一套：tab / 插件 / 状态 / 视图 + 搜索词）。
    /// 卡是整片重建的，所以全放静态 —— 点一次筛选不该把视图跳回默认。
    /// 初值可以从环境变量灌进来（`MOSHAN_PKTAB=script` 这种）：
    /// 原生没有脚本化点击的路子，逐档截图只能靠启动时预置。
    nonisolated(unsafe) static var pkTab: String =
        ProcessInfo.processInfo.environment["MOSHAN_PKTAB"] ?? "task"
    nonisolated(unsafe) static var pkPlug: String =
        ProcessInfo.processInfo.environment["MOSHAN_PKPLUG"] ?? "all"
    nonisolated(unsafe) static var pkStatus: String =
        ProcessInfo.processInfo.environment["MOSHAN_PKSTATUS"] ?? "all"
    nonisolated(unsafe) static var pkView: String =
        ProcessInfo.processInfo.environment["MOSHAN_PKVIEW"] ?? "table"
    nonisolated(unsafe) static var pkQuery: String =
        ProcessInfo.processInfo.environment["MOSHAN_PKQ"] ?? ""

    /// 胶囊点击后重画（不重新拉接口：数据是同一份，筛的是本地 items）
    func pickPK(_ kind: String, _ v: String) {
        switch kind {
        case "tab": Hub.pkTab = v
        case "plug": Hub.pkPlug = v
        case "status": Hub.pkStatus = v
        case "view": Hub.pkView = v
        default: break
        }
        onChange?()
    }

    /// 搜索词只存不重画 —— 调用方自己重填列表，输入框才不失焦。
    func setPKQuery(_ q: String) { Hub.pkQuery = q }

    /// 「Agent 监控」那三件：筛选档（全部 / 进行中 / 某家客户端）、视图档
    /// （表格 / 流水 / 谁在干活 / 任务清单）、补记输入行开没开。
    /// 跟 pk* 一个道理：卡片整片重建，状态放静态才不会被一次刷新抹掉。
    /// 初值同样可以从环境变量灌进来（原生没有脚本化点击，逐档截图靠它）。
    nonisolated(unsafe) static var hwFilter: String =
        ProcessInfo.processInfo.environment["MOSHAN_HWFILTER"] ?? "all"
    nonisolated(unsafe) static var hwView: String =
        ProcessInfo.processInfo.environment["MOSHAN_HWV"] ?? "table"
    nonisolated(unsafe) static var hwAdd: Bool =
        (ProcessInfo.processInfo.environment["MOSHAN_HWADD"] ?? "") == "1"

    /// 卡片内部改了状态（筛选、展开）后重画一次，不重新拉接口
    func rerender() { onChange?() }

    /// 勾一条流水（网页版 `fwToggle`）：`done: false → true`。
    /// 只认明确标了未完成的条目，`done == nil` 的点一下才变成 true。
    func toggleFlow(_ item: FlowPayload.FlowItem) async {
        let next = !(item.done == true)
        do {
            try await api.post("/api/flow", json: ["id": item.id, "done": next])
            var days = flow?.days ?? []
            for i in days.indices {
                guard var items = days[i].items,
                      let j = items.firstIndex(where: { $0.id == item.id }) else { continue }
                items[j].done = next
                days[i].items = items
            }
            if var f = flow {
                f.days = days
                var c = f.counts
                let delta = next ? -1 : 1
                let before = c?.open ?? 0
                c?.open = max(0, before + delta)
                f.counts = c
                flow = f
            }
            onChange?()
        } catch {
            errorText = "勾选没保存上：\(error.localizedDescription)"
            onChange?()
        }
    }

    func selectFlowMonth(_ m: String) async {
        guard m != Self.flowMonth else { return }
        Self.flowMonth = m
        if let f = await load("/api/flow", FlowPayload.self, query: ["month": m]) {
            flow = f
        }
        onChange?()
    }

    func selectBriefDay(_ d: String) async {
        guard d != Self.briefDay else { return }
        Self.briefDay = d
        Self.briefSent = ""
        if let b = await load("/api/brief", BriefPayload.self, query: ["day": d]) {
            adoptBrief(b)
        }
        onChange?()
    }

    /// 简报到手先过这里：网页版第一段（中台运行）默认就是展开的 ——
    /// 早上进来第一眼要看「服务活没活」，不该再点一下才能看见。
    /// 只在第一次装载时展开，之后用户收起来就尊重他的选择。
    static var briefInit = false

    private func adoptBrief(_ b: BriefPayload) {
        brief = b
        guard !Self.briefInit else { return }
        Self.briefInit = true
        if (b.sections ?? []).contains(where: { $0.id == "middle" }) {
            Self.expanded.insert("brief|middle")
        }
    }

    // MARK: - 每日简报的三颗按钮（重建 / 发微信 / 每段的小喇叭）

    /// 重建在跑的时候按钮要显示「重算中…」，而卡片每轮刷新都会整片重建，
    /// 所以这个「正在跑」也得放静态，否则按钮状态活不过一次重画。
    nonisolated(unsafe) static var briefBusy = false
    /// 发完微信那一句「已分 5 条发出」。没有 toast 层，就写在卡底右端，
    /// 下次重建 / 换日 / 再发时清掉。
    static var briefSent: String = ""

    /// `POST /api/brief/run` —— 现算一遍（要探十几个端口 + 扫会话流水，慢，给足 180 秒）。
    /// 网页版那颗「重建」是同一个接口。
    func rebuildBrief() async {
        guard !Self.briefBusy else { return }
        Self.briefBusy = true
        defer {
            Self.briefBusy = false
            onChange?()
        }
        Self.briefSent = ""
        onChange?()
        do {
            _ = try await api.post("/api/brief/run",
                                   json: ["day": Self.briefDay], timeout: 180)
            errorText = nil
        } catch {
            errorText = "重建失败：\(error.localizedDescription)"
        }
        let q: [String: String] = Self.briefDay.isEmpty ? [:] : ["day": Self.briefDay]
        if let b = await load("/api/brief", BriefPayload.self, query: q) { adoptBrief(b) }
    }

    /// `POST /api/brief/push` —— 一段一条发给微信。回报里 `sent/fail` 各是数组。
    func pushBrief() async {
        guard !Self.briefBusy else { return }
        Self.briefBusy = true
        Self.briefSent = ""
        onChange?()
        defer {
            Self.briefBusy = false
            onChange?()
        }
        do {
            let data = try await api.post("/api/brief/push",
                                          json: ["day": Self.briefDay], timeout: 120)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let n = (obj["sent"] as? [Any])?.count ?? 0
            let f = (obj["fail"] as? [Any])?.count ?? 0
            Self.briefSent = f > 0 ? "发出 \(n) 条，\(f) 条失败" : "已分 \(n) 条发出"
            errorText = nil
        } catch {
            Self.briefSent = "推送失败"
            errorText = "推送失败：\(error.localizedDescription)"
        }
    }

    /// 段头那只小喇叭：只改「这段发不发」，不重建简报。
    /// 存档在服务端（`_工作台/brief-push.json`），网页、原生、早 8 点的定时推送读同一份。
    func toggleBriefPush(_ sid: String) async {
        guard let secs = brief?.sections, !secs.isEmpty else { return }
        var on = Set(secs.filter { $0.push != false }.map(\.id))
        if on.contains(sid) { on.remove(sid) } else { on.insert(sid) }
        let ids = secs.map(\.id).filter { on.contains($0) }
        guard !ids.isEmpty else {
            errorText = "至少留一段播报"
            onChange?()
            return
        }
        do {
            try await api.post("/api/brief/pushsel", json: ["ids": ids], timeout: 60)
            var next = secs
            for i in next.indices { next[i].push = on.contains(next[i].id) }
            brief?.sections = next
            Self.briefSent = ""
            errorText = nil
        } catch {
            errorText = "播报开关没存上：\(error.localizedDescription)"
        }
        onChange?()
    }

    /// 日期下拉里能选的日子：只要 `YYYY-MM-DD`，`.sent` 与 `_推送` 这类文件不算。
    var briefDays: [String] {
        let raw = brief?.days ?? []
        let ok = raw.filter { s in
            s.count == 10 && s.allSatisfy { $0.isNumber || $0 == "-" }
        }
        return ok.isEmpty ? [brief?.day, brief?.yest].compactMap { $0 }.filter { !$0.isEmpty } : ok
    }

    func toggleExpanded(_ key: String) {
        if Self.expanded.contains(key) { Self.expanded.remove(key) } else { Self.expanded.insert(key) }
        onChange?()
    }

    /// 简报卡要几行才装得下当前内容（含展开的段）。
    ///
    /// 卡高是网格给的整格（行高 56 + 间距 14），内容比卡高就会被 NSStackView 压扁、
    /// 裁在卡外 —— 展开一段正文而外卡不长，等于点了没反应（2026-12-15：开两段就切在第三段）。
    /// 跟系统巡检 `opsRows` 同一思路，只是简报每段正文行数不定，按实际文字量出来。
    func briefNeededRows(cardWidth: CGFloat) -> Int {
        let secs = brief?.sections ?? []
        guard !secs.isEmpty else { return 0 }
        let textW = max(80, cardWidth - 75)   // 卡内左右各 15 + 正文缩进 35 / 右边 10
        var listH: CGFloat = 0
        for (i, s) in secs.enumerated() {
            var h: CGFloat = 34               // 段头行高
            let lines = (s.lines ?? []).filter { !$0.isEmpty }
            if !lines.isEmpty, Self.expanded.contains("brief|\(s.id)") {
                let para = NSMutableParagraphStyle()
                para.lineSpacing = 4
                para.lineBreakMode = .byWordWrapping
                let attr = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [
                    .font: T.font(12), .paragraphStyle: para,
                ])
                let r = attr.boundingRect(with: NSSize(width: textW, height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading])
                h += 1 + 8 + ceil(r.height) + 9   // 分隔线 + 上间距 + 正文 + 下间距
            }
            if i > 0 { listH += 6 }           // 段与段之间的间距
            listH += h
        }
        // 固定件：卡头 64（12 上边距 + 26 图标 + 12 + 1 线 + 13）、底 13、
        // 工具行 26、分隔线 1、底栏 22、三处间距 3×6
        let fixed: CGFloat = 64 + 13 + 26 + 1 + 22 + 18
        let need = fixed + listH + 4            // 留 4pt 余量，免得取整差一截
        return max(1, Int(ceil((need + T.gap) / (CardGridSpec.rowH + T.gap))))
    }

    // MARK: - 文件传输助手（发给自己）

    /// 在卡里发一条：`POST /api/transfer/add`，`src: "web"` 就是「本机发的」——
    /// 服务端按 src 判左右，网页版输入框写的是同一个值。
    ///
    /// 以前这颗「发送」是假的：原生没有写接口，点了只是把浏览器打开。现在接口一直在，
    /// 直接发。成功后重拉一页 —— 新条目的 id / 时间戳由服务端定，本地不要自己造。
    /// 返回 nil 表示成功，否则是给人看的一句话。
    func sendTransfer(_ text: String) async -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "空的不发" }
        do {
            let data = try await api.post("/api/transfer/add",
                                          json: ["text": body, "src": "web"], timeout: 15)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if obj["ok"] as? Bool == false {
                return (obj["error"] as? String) ?? "没发出去"
            }
        } catch {
            Self.log("/api/transfer/add 失败：\(error)")
            return error.localizedDescription
        }
        if let t = await load("/api/transfer", TransferPayload.self, query: ["limit": "60"]) {
            transfer = t
        }
        errorText = nil
        onChange?()
        return nil
    }

    // MARK: - 系统巡检

    /// 系统巡检卡该占几格（网格行高 56 + 间距 14）。
    ///
    /// 网页版那张卡正文是滚动区，所以固定 632 高就够了；原生卡不滚，
    /// 高度只能跟着内容走：
    ///   · 折叠态 8 格 —— 七行服务胶囊 + 三个折叠头 + 巡检日志入口 + 使用报告，刚好；
    ///   · 展开哪一段就按那一段的正文再给它格子（心跳 9 条检查最占地方）。
    /// 没数据（离线 / 中台没起）时收成 3 格，别摆一张空卡占着版面。
    var opsRows: Int {
        guard dash != nil else { return 3 }
        var r = 8
        if Self.expanded.contains("ops|hb") { r += 3 }
        if Self.expanded.contains("ops|hl") { r += 2 }
        if Self.expanded.contains("ops|dd") { r += 1 }
        return min(r, CardGridSpec.maxRows)
    }

    /// 点服务胶囊：在线的开页面（跟插件胶囊同一条路），没起的先让它起。
    /// 网页版点格子调的就是 `/api/apps/launch`，这里不另写一套 ——
    /// `AppLauncher.open` 已经分好了「在线就打开 / 按需就先启动再打开」。
    func openService(_ s: DashService) {
        let apps = builtin + custom
        guard let app = apps.first(where: { $0.id == s.id }) else {
            Toast.show("\(s.name)：没有对应的入口（端口 \(s.port ?? 0)）", in: NSApp.keyWindow)
            return
        }
        AppLauncher.open(app, in: NSApp.keyWindow) { [weak self] in
            Task { await self?.refresh() }
        }
    }

    /// 按 id 开服务：卡片底栏那类「打开 XX →」用它。
    /// 服务在 dash 里没登记（比如刚装还没刷）就直接找应用入口，两处都找不到才提示。
    func openService(id: String, name: String = "") {
        if let s = (dash?.services ?? []).first(where: { $0.id == id }) {
            openService(s)
            return
        }
        if let app = (builtin + custom).first(where: { $0.id == id }) {
            AppLauncher.open(app, in: NSApp.keyWindow) { [weak self] in
                Task { await self?.refresh() }
            }
            return
        }
        Toast.show("\(name.isEmpty ? id : name)：找不到入口", in: NSApp.keyWindow)
    }

    /// 使用报告那条「打开」：交给系统默认程序（日报是 md，里面有表格和日历图，
    /// 中台里复刻一份没意义）。返回 nil 表示成功。
    func openUsageReport() async -> String? {
        do {
            _ = try await api.post("/api/report/open", json: ["kind": "day"], timeout: 15)
            return nil
        } catch {
            Self.log("/api/report/open 失败：\(error)")
            return error.localizedDescription
        }
    }

    // MARK: - AI 工作计划（树 / 收件箱 / 导入）

    /// 卡内导入面板这次是摊开还是收着；草稿同理。
    /// 卡是整片重建的（60 秒一轮刷新也会重建），不放在静态里，粘一半的计划会被刷没。
    static var planImpOpen = false
    static var planImpDraft = ""
    /// 树末尾那个虚线框点开之后是输入行（网页版 `.pl-newrow`）
    static var planNewOpen = false
    /// 「AI 归位」在跑：这颗按钮要当场变成「判断中…」，否则连着点会发一串请求
    static var planTriageBusy = false
    /// 正在「归位」的那条收件箱 id：点开下拉后整页一刷，下拉不能自己合上。
    static var planPickID: String = ""

    struct PlanOutcome {
        var error: String?
        var raw: [String: Any] = [:]
    }

    private func adoptPlan(_ p: PlanPayload) { plan = p }

    func reloadPlan() async {
        if let p = await load("/api/plan", PlanPayload.self) {
            adoptPlan(p)
            onChange?()
        }
    }

    private func applyPlanView(_ v: Any) {
        guard let d = try? JSONSerialization.data(withJSONObject: v) else { return }
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        if let p = try? dec.decode(PlanPayload.self, from: d) { adoptPlan(p) }
    }

    /// 所有计划写操作都走这一个口：`/api/plan/act` 成功会回**整份视图**，
    /// 直接用它覆盖本地快照（网页版也是这个原则 —— 不猜状态，以服务端为准）。
    @discardableResult
    func planAct(_ body: [String: Any], timeout: Double = 25) async -> PlanOutcome {
        do {
            let data = try await api.post("/api/plan/act", json: body, timeout: timeout)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if obj["ok"] as? Bool == false {
                return PlanOutcome(error: (obj["error"] as? String) ?? "操作没成功", raw: obj)
            }
            if let v = obj["view"] {
                applyPlanView(v)
            } else {
                await reloadPlan()
            }
            errorText = nil
            onChange?()
            return PlanOutcome(error: nil, raw: obj)
        } catch {
            Self.log("/api/plan/act 失败：\(error)")
            return PlanOutcome(error: error.localizedDescription)
        }
    }

    /// 「AI 归位」：先让服务端判（代码打分 + 拿不准的问本机模型），
    /// 判得出项目的那些再一次性落库。网页版是同样两步，这里不要合成一个动作。
    func planTriage() async -> String? {
        do {
            let data = try await api.post("/api/plan/triage", json: ["ai": 1], timeout: 150)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if obj["ok"] as? Bool == false { return (obj["error"] as? String) ?? "判断失败" }
            let note = (obj["note"] as? String) ?? ""
            let items = (obj["items"] as? [[String: Any]]) ?? []
            var good: [[String: Any]] = []
            for it in items {
                guard let id = it["id"] as? String,
                      let hint = it["hint"] as? [String: Any],
                      let proj = hint["proj"] as? String, !proj.isEmpty else { continue }
                good.append([
                    "id": id, "proj": proj,
                    "parent": (hint["task_id"] as? String) ?? "",
                    "title": (hint["task"] as? String) ?? (it["t"] as? String) ?? "",
                ])
            }
            guard !good.isEmpty else {
                await reloadPlan()
                return note.isEmpty ? "没有能直接归位的，点每条右边的「归位」" : note
            }
            let d2 = try await api.post("/api/plan/assign", json: ["items": good], timeout: 60)
            let o2 = (try? JSONSerialization.jsonObject(with: d2)) as? [String: Any] ?? [:]
            if let v = o2["view"] { applyPlanView(v) } else { await reloadPlan() }
            onChange?()
            let n = o2["applied"] as? Int ?? good.count
            return "归位 \(n) 条" + (note.isEmpty ? "" : "（\(note)）")
        } catch {
            Self.log("/api/plan/triage 失败：\(error)")
            return "判断失败：\(error.localizedDescription)"
        }
    }

    /// 卡内「导入」：直接 apply（不弹预览确认框 —— 原生这张卡没有第二屏）
    func planImport(_ text: String) async -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "先把计划粘进来" }
        let r = await planAct(["action": "import", "text": body, "name": "", "apply": 1], timeout: 90)
        if let e = r.error { return e }
        let added = r.raw["added"] as? Int ?? 0
        return added > 0 ? nil : "没解析出新任务（内容里要有 # 标题 / - [ ] 勾选 / 1. 编号）"
    }

    private func pushNotes() async {
        do {
            try await api.post("/api/notes", json: notesRaw)
            errorText = nil
            onChange?()
        } catch {
            errorText = "保存失败：\(error.localizedDescription)"
            onChange?()
        }
    }

    // MARK: - 派生

    var servicesUp: (up: Int, total: Int) {
        let list = dash?.services ?? []
        return (list.filter { $0.up == true }.count, list.count)
    }

    /// 今天该看的行程：优先今天，今天没有就退回最近几条没完成的
    var todayEvents: [EventItem] {
        let today = dash?.today ?? ""
        let todays = events.filter { $0.date == today }
        let list = (todays.isEmpty ? events : todays).filter { !$0.done }
        return Array(list.prefix(5))
    }

    var openTodos: [TodoItem] { todos.filter { !$0.done } }
}
