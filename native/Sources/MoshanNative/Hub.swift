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
    private(set) var lastRefresh: Date?
    private(set) var refreshing = false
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
                // 在线时 60 秒一轮（省电、也没必要更勤）；**掉线时 5 秒一轮**。
                // 后者是必需的不是优化：App 重启时中台还在冷启（或刚被上一个实例收走），
                // 第一轮 ping 必然失败 —— 按 60 秒算的话，卡片会空白整整一分钟，
                // 看着就像「中台没起来」。
                let wait: UInt64 = (self?.status.isOnline ?? false) ? 60 : 5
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
        if refreshing { return }
        refreshing = true
        defer { refreshing = false }

        let alive = await api.ping()
        if !alive {
            Self.log("ping 失败：port=\(api.cfg.localPort) token=\(api.cfg.token.isEmpty ? "空" : "有") 端口开=\(ServiceHost.portOpen(api.cfg.localPort))")
        }
        guard alive else {
            // 端口在听却不应答 = 服务进程活着但卡在磁盘 open 上（隐私授权没给）。
            // 这两种情况在界面上必须分开说，不然用户只会看到「中台没起来」，去重启服务也没用。
            if ServiceHost.portOpen(api.cfg.localPort) {
                status = .blocked
            } else {
                status = .offline(api.cfg.token.isEmpty
                                  ? "配置里没有 token"
                                  : "中台没起来（\(api.cfg.localPort) 端口没有服务）")
            }
            return
        }
        status = .online

        async let d: DashSnapshot? = load("/api/dash", DashSnapshot.self)
        async let a: AppsPayload? = load("/api/apps", AppsPayload.self)
        async let f: FlowPayload? = load("/api/flow", FlowPayload.self)
        async let o: OverviewPayload? = load("/api/overview", OverviewPayload.self, query: ["range": "1d"])
        async let n: Data? = loadRaw("/api/notes")

        let (dashV, appsV, flowV, ovV, notesD) = await (d, a, f, o, n)

        if let dashV { dash = dashV }
        if let appsV {
            builtin = appsV.builtin ?? []
            custom = appsV.custom ?? []
        }
        if let flowV { flow = flowV }
        if let ovV { overview = ovV }
        if let notesD,
           let obj = try? JSONSerialization.jsonObject(with: notesD) as? [String: Any] {
            notesRaw = obj
        }
        lastRefresh = Date()

        if dash == nil && builtin.isEmpty && flow == nil {
            status = .stuck(200)
        }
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

    private func loadRaw(_ path: String) async -> Data? {
        do { return try await api.data(path) }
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
