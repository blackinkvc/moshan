import AppKit

/// 卡片工厂（P1）。每张卡都是「读 Hub 的快照 → 搭一套 AppKit 视图」，
/// 数据一变就整片重建（BoardArea 负责），所以卡本身不持有状态，也不用写 diff。
/// 已原生化：待办 / 行程 / 工作流水 / 服务与磁盘 / 看图与阅读 / Agent 监控。
/// 其余卡在网页版里还有，先给一张明确标着「待迁移」的占位，功能不断链。

// MARK: - 公共小件

final class BlockButton: NSButton {
    private let block: () -> Void
    init(_ title: String, size: CGFloat = 11.5, block: @escaping () -> Void) {
        self.block = block
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(fire)
        self.bezelStyle = .inline
        self.isBordered = false
        self.font = T.font(size)
        self.contentTintColor = T.accent
        self.translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    @objc private func fire() { block() }
}

/// 卡片外壳：标题行 + 内容区，返回两个栈供调用方往里塞东西。
/// 尺寸照抄网页版 `.card-h` 12px 15px / 26×26 图标托 / 一条 line2 分隔线 / `.card-b` 13px 15px。
///
/// `legend` 不为空时，标题行最右多一颗小问号 —— 点开一段人话，说清这张卡在看什么
/// （网页版那颗「图例 ▸」的原生版）。
@MainActor
func cardShell(_ title: String, icon: String, trailing: NSView? = nil,
               legend: MLegend? = nil,
               stretchBody: Bool = false) -> (PanelView, NSStackView) {
    let panel = PanelView()
    panel.dropShadow = true
    // 材质与玻璃：五套材质皮肤在卡片上自绘那一层（金属/砂砾/虹彩/铜线/金线），
    // 毛玻璃（g2）再多垫一层 NSVisualEffectView 做真模糊。
    // 其余皮肤 surface 是 .plain，等于什么都没加。
    panel.surface = T.surface
    panel.frosty = (T.skin == "g2")

    let headViews: [NSView] = [IconChip(icon),
                               skinTitle(title),
                               spacer()] + (trailing.map { [$0] } ?? [])
        + (legend.map { [MLegendButton($0)] } ?? [])
    let head = hstack(headViews, spacing: 9)
    let headLine = hairline(T.lineSoft)
    let body = VStackFill([], spacing: 6)
    body.translatesAutoresizingMaskIntoConstraints = false
    panel.bodyStack = body
    head.translatesAutoresizingMaskIntoConstraints = false
    headLine.translatesAutoresizingMaskIntoConstraints = false
    head.setContentHuggingPriority(.defaultHigh, for: .vertical)
    panel.addSubview(head)
    panel.addSubview(headLine)
    panel.addSubview(body)
    NSLayoutConstraint.activate([
        head.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
        head.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 15),
        head.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -15),

        headLine.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 12),
        headLine.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
        headLine.trailingAnchor.constraint(equalTo: panel.trailingAnchor),

        body.topAnchor.constraint(equalTo: headLine.bottomAnchor, constant: 13),
        body.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 15),
        body.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -15),
        // 这里是 `<=` 而不是 `==`：卡高可以被外部（拖拽手柄 / 尺寸档位）拉高，
        // 拉高之后内容留在顶部、下面留白，而不是报约束冲突（等号会把面板高度钉死在内容高度上）。
        body.bottomAnchor.constraint(lessThanOrEqualTo: panel.bottomAnchor, constant: -13)
    ])
    // 有几张卡的内容是「能拉长的」（月历、图表）：给一条低优先的等号约束，
    // 卡被拉高时正文跟着长，而不是底下空一块。纯文本卡不要开 —— 那会把行距撑散。
    if stretchBody {
        let fill = body.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -13)
        fill.priority = .init(520)
        fill.isActive = true
    }
    // 有几张卡的内容是「能拉长的」（月历、图表）：给一条低优先的等号约束，
    // 卡被拉高时正文跟着长，而不是底下空一块。纯文本卡不要开 —— 那会把行距撑散。
    if stretchBody {
        let fill = body.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -13)
        fill.priority = .init(520)
        fill.isActive = true
    }
    return (panel, body)
}

// MARK: - 待办

@MainActor
private func makeTodoCard(_ hub: Hub) -> NSView {
    let open = hub.openTodos.count
    let done = hub.todos.filter { $0.done == true }.count
    let (panel, body) = cardShell("待办", icon: CardCatalog.icon("todo"),
                                  trailing: tx(open == 0 ? "清空" : "\(open) 项", size: 10, color: T.tx3, mono: true))
    if hub.todos.isEmpty {
        body.addArrangedSubview(tx("还没有待办（P1-b 会在卡里直接加）", size: 11.5, color: T.tx3))
        return panel
    }
    let today = hub.dash?.today ?? ""
    let dueToday = hub.openTodos.filter { ($0.due ?? "").prefix(10) == String(today.prefix(10)) }.count
    let overdue = hub.openTodos.filter {
        let d = $0.due ?? ""
        return !d.isEmpty && !today.isEmpty && d < today
    }.count
    body.addArrangedSubview(statChips([
        ("all", "全部", hub.todos.count),
        ("today", "今天", dueToday),
        ("late", "逾期", overdue),
        ("done", "已办", done)
    ], dots: ["today": T.accent, "late": T.bad, "done": T.ok]))

    for item in hub.todos.prefix(7) {
        let row = RowView(height: 26)
        row.onClick = { Task { await hub.toggleTodo(item.id) } }
        let mark = iconView(item.done == true ? "checkmark.circle.fill" : "circle",
                            size: 12, color: item.done == true ? T.ok : T.tx3)
        let title = tx(item.text, size: 11.5, color: item.done == true ? T.tx3 : T.tx, lines: 1)
        var views: [NSView] = [mark, title]
        if let due = item.due, !due.isEmpty {
            let late = !today.isEmpty && due < today
            views.append(spacer())
            views.append(tagView(String(due.suffix(5)), tone: late ? T.warn : T.tx3))
        }
        row.fill(views, spacing: 7)
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("点一下勾掉，再点一下取消", right: "完成 \(done)/\(hub.todos.count)"))
    return panel
}

// MARK: - 行程

@MainActor
private func makeEventCard(_ hub: Hub) -> NSView {
    let (panel, body) = cardShell("行程", icon: CardCatalog.icon("event"),
                                  trailing: tx(hub.dash?.today ?? "", size: 10, color: T.tx3, mono: true))
    let list = hub.todayEvents
    if list.isEmpty {
        body.addArrangedSubview(tx("今天没有行程", size: 11.5, color: T.tx3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(footBar("一天里要去的地方会列在这", right: "0 项"))
        return panel
    }
    body.addArrangedSubview(groupHead("今天", "\(list.count) 项"))
    for ev in list {
        let row = RowView(height: 32)
        let time = tagView(ev.time ?? "—", tone: T.accent)
        time.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        let stack = vstack([tx(ev.title, size: 11.5, color: T.tx2, lines: 1),
                            tx(ev.place ?? "没写地点", size: 9.5, color: T.tx3, lines: 1)], spacing: 1)
        row.fill([time, stack, spacer(),
                  iconView(ev.done == true ? "checkmark.circle.fill" : "circle",
                           size: 11, color: ev.done == true ? T.ok : T.tx3)], spacing: 8)
        row.onClick = { Task { await hub.toggleEvent(ev.id) } }
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("点一下标记去过", right: "今天 \(list.count) 项"))
    return panel
}

// MARK: - 工作流水

@MainActor
private func makeFlowCard(_ hub: Hub) -> NSView {
    let counts = hub.flow?.counts
    let trailing = tx("\(counts?.items ?? 0) 条 · \(counts?.trips ?? 0) 行程",
                      size: 10.5, color: T.tx3, mono: true)
    let (panel, body) = cardShell("工作流水", icon: CardCatalog.icon("flowlog"), trailing: trailing)
    let days = Array((hub.flow?.days ?? []).suffix(3).reversed())
    if days.isEmpty {
        body.addArrangedSubview(tx("这个月还没有流水", size: 11.5, color: T.tx3))
        return panel
    }
    for (i, day) in days.enumerated() {
        if i > 0 { body.addArrangedSubview(hairline()) }
        let head = hstack([tx(String(day.date.suffix(5)), size: 11, weight: .semibold, color: T.tx2, mono: true),
                           spacer(),
                           tx("\((day.items ?? []).count)", size: 10.5, color: T.tx3, mono: true)], spacing: 6)
        body.addArrangedSubview(head)
        for it in (day.items ?? []).prefix(3) {
            body.addArrangedSubview(tx("· " + it.text, size: 11.5, color: T.tx2))
        }
    }
    return panel
}

// MARK: - 服务与磁盘

@MainActor
private func makeServiceCard(_ hub: Hub) -> NSView {
    let up = hub.servicesUp
    let (panel, body) = cardShell("服务与磁盘", icon: CardCatalog.icon("svcgrid"),
                                  trailing: tx("\(up.up)/\(up.total)", size: 11, weight: .medium,
                                               color: up.up == up.total ? T.ok : T.warn, mono: true))
    let services = (hub.dash?.services ?? []).filter { ($0.installed ?? true) && !($0.soon ?? false) }
    if !services.isEmpty {
        body.addArrangedSubview(statChips([
            ("all", "全部", services.count),
            ("up", "在线", up.up),
            ("down", "停着", max(0, up.total - up.up))
        ], dots: ["up": T.ok, "down": T.tx3]))
    }
    let half = (services.count + 1) / 2
    let left = Array(services.prefix(half))
    let right = Array(services.dropFirst(half))
    for i in 0..<half {
        let cells: [NSView] = [i < left.count ? serviceCell(left[i]) : spacer(),
                               i < right.count ? serviceCell(right[i]) : spacer()]
        let row = hstack(cells, spacing: 14)
        row.distribution = .fillEqually
        body.addArrangedSubview(row)
    }

    if let disk = hub.dash?.disk {
        let used = disk.usedPct ?? 0
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(hstack([
            tx("磁盘", size: 10.5, color: T.tx3),
            spacer(),
            tx("\(disk.freeH ?? "") 可用 · 共 \(disk.totalH ?? "")", size: 9.5,
               color: used > 88 ? T.bad : T.tx3, mono: true)
        ], spacing: 6))
        body.addArrangedSubview(BarView(value: used / 100, tint: used > 88 ? T.bad : T.accent))
    }
    if let h = hub.dash?.health, (h.anomalyCount ?? 0) > 0 {
        let w = tx("\(h.anomalyCount ?? 0) 条异常待看", size: 10.5, color: T.warn)
        body.addArrangedSubview(hstack([iconView("exclamationmark.triangle", size: 10, color: T.warn), w], spacing: 5))
    }
    return panel
}

@MainActor
private func serviceCell(_ s: DashService) -> NSView {
    hstack([DotView(on: s.up == true),
            tx(s.name, size: 11.5, color: s.up == true ? T.tx2 : T.tx3)], spacing: 5)
}

// MARK: - 看图与阅读

@MainActor
private func makeMediaCard(_ hub: Hub) -> NSView {
    let g = hub.dash?.gallery
    let r = hub.dash?.reader
    let m = hub.dash?.media
    let (panel, body) = cardShell("看图与阅读", icon: CardCatalog.icon("collect"),
                                  trailing: tx("今日 +\(g?.todayNew ?? 0)", size: 10.5, color: T.tx3, mono: true))
    let row = hstack([
        statBlock("存图", "\(g?.articles ?? 0)", "篇", g?.bytesH ?? "—", tone: Who.color("看图")),
        statBlock("阅读", "\(r?.unread ?? 0)", "篇未读", "\(r?.charsH ?? "—") · 进度 \(Int(r?.pct ?? 0))%", tone: Who.color("阅读")),
        statBlock("影音", "\(m?.titles ?? 0)", "部", (m?.up ?? false) ? "服务在线" : "服务没开", tone: Who.color("影音"))
    ], spacing: 16)
    row.distribution = .fillEqually
    // 库读不到时上面三个数全是 0，得说一句是「读不到」而不是「没了」。
    if hub.dash?.library?.blocked == true {
        body.addArrangedSubview(tx("资料库读不到 · 数字按 0 显示（看外挂卷 / 隐私授权）",
                                   size: 10.5, color: T.bad))
    }
    body.addArrangedSubview(row)
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("三处库存一起看", right: "点开各自的侧栏"))
    return panel
}

@MainActor
private func statBlock(_ title: String, _ value: String, _ unit: String, _ sub: String,
                       tone: NSColor? = nil) -> NSView {
    let big = hstack([tx(value, size: 21, weight: .medium, color: tone ?? T.text, mono: true),
                      tx(unit, size: 10.5, color: T.tx3)], spacing: 3, align: .lastBaseline)
    return vstack([tx(title, size: 10.5, color: tone ?? T.tx3), big,
                   tx(sub, size: 10.5, color: T.tx3, lines: 1)], spacing: 2)
}

// MARK: - Agent 监控

@MainActor
private func makeAgentCard(_ hub: Hub) -> NSView {
    // 这张卡网页版画的是 **agent 会话流水**（谁在干什么、走了几步、烧了多少 token），
    // 不是机器负载 —— 原生版原来画 CPU / 内存 / 进程榜，跟「巡检 → 这台机器」
    // 几乎重复，用户一眼就看出来「Agent 监控的功能少了」。
    // 数据在 `/api/dash` 的 worklog.host（80 条会话）+ worklog.clients（按客户端计数）。
    let wl = hub.dash?.worklog
    let all = wl?.host ?? []
    let clients = wl?.clients ?? []
    let m = hub.overview?.machine

    var capBits: [String] = []
    if let d = m?.disk?.diskPct { capBits.append(String(format: "磁盘 %.0f%%", d)) }
    if let p = m?.mem?.memPct { capBits.append(String(format: "内存 %.0f%%", p)) }
    let running = all.filter { $0.status == "run" }.count
    capBits.append("\(all.count) 条")
    if running > 0 { capBits.append("\(running) 个在跑") }
    let cap = tx(capBits.joined(separator: " · "), size: 10, color: T.text3, mono: true)

    let (panel, body) = cardShell("Agent 监控", icon: CardCatalog.icon("hostwork"),
                                  trailing: cap)

    guard !all.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到会话流水（worklog.host 空着）"))
        return panel
    }

    /// `2026-12-03 23:26:46` → `23:26:46`
    func clock(_ s: String?) -> String {
        guard let s, s.count >= 8 else { return "" }
        return String(s.suffix(8))
    }
    /// 进行中的那行走秒表：t0 是起点（毫秒），比 secs 新
    func dur(_ h: DashWorklog.Host) -> String {
        if h.status == "run", let t0 = h.t0, t0 > 0 {
            return mDur(max(0, Date().timeIntervalSince1970 - t0 / 1000))
        }
        return mDur(h.secs ?? 0)
    }
    func statusTone(_ s: String?) -> NSColor? {
        switch s {
        case "run":  return T.ok
        case "fail": return T.bad
        case "warn": return T.warn
        case "skip": return T.text3
        default:     return nil
        }
    }

    var client = "all"
    var view = "table"

    let log = AgentLogView()

    func rowsForTable() -> [AgentLogView.Row] {
        let list = client == "all" ? all : all.filter { ($0.client ?? "") == client }
        let sorted = list.sorted { a, b in
            let ra = a.status == "run", rb = b.status == "run"
            if ra != rb { return ra }
            return (a.start ?? "") > (b.start ?? "")
        }
        return sorted.prefix(8).map { h in
            var sub: [String] = []
            if let md = (h.sources ?? []).first(where: { $0.kind == "ai" })?.name,
               !md.isEmpty { sub.append(md) }
            if let det = h.detail, !det.isEmpty, det != h.task { sub.append(det) }
            let tok = h.tokens?.total ?? 0
            if tok > 0 { sub.append(mNum(tok) + " token") }
            let who = h.client ?? ""
            return AgentLogView.Row(time: clock(h.start), dur: dur(h),
                                    tone: statusTone(h.status),
                                    title: h.task ?? h.detail ?? "—",
                                    sub: sub.joined(separator: " · "),
                                    who: who,
                                    whoTint: who.isEmpty ? nil : Who.color(who))
        }
    }

    func rowsForWho() -> [AgentLogView.Row] {
        var out: [AgentLogView.Row] = []
        let maxN = Double(clients.compactMap { $0.n }.max() ?? 1)
        var byModel: [String: Int] = [:]
        for h in all {
            for s in h.sources ?? [] where s.kind == "ai" {
                byModel[s.name ?? "—", default: 0] += 1
            }
        }
        for c in clients {
            let n = Double(c.n ?? 0)
            let nm = c.name ?? "—"
            out.append(AgentLogView.Row(time: "",
                                        dur: maxN > 0 ? String(format: "%.0f%%", n / maxN * 100) : "",
                                        tone: nil, title: nm,
                                        sub: "\(Int(n)) 次调用", who: "",
                                        titleTint: Who.color(nm)))
        }
        if !byModel.isEmpty {
            for (k, v) in byModel.sorted(by: { $0.value > $1.value }).prefix(6) {
                out.append(AgentLogView.Row(time: "", dur: "", tone: nil,
                                            title: k, sub: "跑过 \(v) 个会话", who: "模型",
                                            titleTint: Who.color(k)))
            }
        }
        return out
    }

    func rowsForTasks() -> [AgentLogView.Row] {
        var out: [AgentLogView.Row] = []
        let groups = hub.tasksRaw["groups"] as? [[String: Any]] ?? []
        for g in groups {
            let agent = (g["agent"] as? String) ?? "—"
            for t in (g["tasks"] as? [[String: Any]] ?? []).prefix(5) {
                if out.count >= 10 { break }
                out.append(AgentLogView.Row(
                    time: "", dur: "",
                    tone: ((t["asks"] as? NSNumber)?.intValue ?? 0) > 0 ? nil : T.text3,
                    title: (t["name"] as? String) ?? "—",
                    sub: "\((t["asks"] as? NSNumber)?.intValue ?? 0) 轮 · "
                        + ((t["source"] as? String) ?? ""),
                    who: agent,
                    whoTint: Who.color(agent)))
            }
        }
        return out
    }

    func paint() {
        switch view {
        case "who":   log.rows = rowsForWho()
        case "tasks": log.rows = rowsForTasks()
        default:      log.rows = rowsForTable()
        }
        log.empty = "这个范围里没有记录"
        log.invalidateIntrinsicContentSize()
        log.needsDisplay = true
        // 行数变了卡高也得跟着变（原生页靠 ensureFit 重新量一次）
        DispatchQueue.main.async {
            var p: NSView? = log
            while let cur = p {
                if let h = cur as? CardFitHost { h.ensureFit(log); return }
                p = cur.superview
            }
        }
    }

    let clientItems: [(String, String)] = [("all", "全部 \(all.count)")]
        + clients.compactMap { c -> (String, String)? in
            guard let nm = c.name, !nm.isEmpty else { return nil }
            return (nm, "\(nm) \(c.n ?? 0)")
        }
    // 芯片上的点和行上的点必须是同一套色 —— 点哪颗，列表里就是那一串同色的行
    var clientDots: [String: NSColor] = [:]
    for it in clientItems where it.0 != "all" { clientDots[it.0] = Who.color(it.0) }
    let clientChips = MChips(items: clientItems, current: "all", dots: clientDots)
    clientChips.setContentHuggingPriority(.defaultLow, for: .horizontal)
    clientChips.onPick = { k in
        client = k
        paint()
    }

    let viewChips = MChips(items: [("table", "表格"), ("who", "谁在干活"),
                                   ("tasks", "任务清单")], current: "table")
    viewChips.setContentHuggingPriority(.required, for: .horizontal)
    viewChips.setContentCompressionResistancePriority(.required, for: .horizontal)
    viewChips.onPick = { k in
        view = k
        paint()
    }

    let bar = hstack([clientChips, spacer(), viewChips], spacing: 8)
    bar.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
    body.addArrangedSubview(bar)
    bar.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

    body.addArrangedSubview(log)
    log.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    paint()
    return panel
}

/// 会话流水：一行四段（时间 / 耗时 / 标题+副标 / 客户端），自己画。
///
/// 为什么不用 NSStackView 拼：一行里套三层 stack，宽度互相反推（标题要压缩、
/// 客户端要固定），Auto Layout 解不出来 —— 实测主线程直接卡死。
/// 自绘跟甘特那张是同一套手法，行高、截断、点都自己说了算。
final class AgentLogView: NSView {
    struct Row {
        var time: String
        var dur: String
        var tone: NSColor?      // nil = ok（不画状态点）
        var title: String
        var sub: String
        var who: String
        /// 客户端那一列的身份色（`Who`）。有值就画一颗小点，并且名字染成同色系 ——
        /// 原来整张卡只有一个强调色，四行 WorkBuddy 看着一模一样，得逐行读字。
        var whoTint: NSColor? = nil
        /// 标题本身就是「谁」的时候（谁在干活那一档）用它上色。
        var titleTint: NSColor? = nil
    }
    var rows: [Row] = []
    var rowH: CGFloat = 40
    var empty = ""

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,
               height: rows.isEmpty ? 30 : CGFloat(rows.count) * rowH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !rows.isEmpty else {
            (empty as NSString).draw(at: NSPoint(x: 0, y: 6), withAttributes: [
                .font: T.font(11), .foregroundColor: T.text3])
            return
        }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let timeAttr: [NSAttributedString.Key: Any] = [.font: T.mono(10),
                                                       .foregroundColor: T.text2]
        let durAttr: [NSAttributedString.Key: Any] = [.font: T.mono(9),
                                                      .foregroundColor: T.text3]
        let whoAttr: [NSAttributedString.Key: Any] = [.font: T.font(10),
                                                      .foregroundColor: T.text2]
        for (i, r) in rows.enumerated() {
            let y = CGFloat(i) * rowH
            (r.time as NSString).draw(at: NSPoint(x: 0, y: y + 4), withAttributes: timeAttr)
            (r.dur as NSString).draw(at: NSPoint(x: 0, y: y + 21), withAttributes: durAttr)

            var x: CGFloat = 58
            if let tone = r.tone {
                tone.setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: y + 9, width: 6, height: 6)).fill()
                x += 11
            }
            // 客户端靠右：名字短，挤不坏标题。有身份色就先画点再写字，
            // 点比染色更不吵，两者一起用才一眼分得清四个客户端。
            let ws = r.who as NSString
            var wAttr = whoAttr
            if r.whoTint != nil { wAttr[.foregroundColor] = Who.text(r.who) }
            let ww = ws.size(withAttributes: wAttr).width
            var whoLead: CGFloat = 0
            if ww > 0 {
                if let tint = r.whoTint {
                    tint.setFill()
                    NSBezierPath(ovalIn: NSRect(x: bounds.width - ww - 10, y: y + 9,
                                                width: 6, height: 6)).fill()
                    whoLead = 10
                }
                ws.draw(at: NSPoint(x: bounds.width - ww, y: y + 4), withAttributes: wAttr)
            }
            let maxW = max(20, bounds.width - x - ww - whoLead - 12)
            (r.title as NSString).draw(in: NSRect(x: x, y: y + 3, width: maxW, height: 15),
                withAttributes: [.font: T.font(12),
                                 .foregroundColor: r.titleTint ?? T.text,
                                 .paragraphStyle: para])
            (r.sub as NSString).draw(in: NSRect(x: x, y: y + 21, width: maxW, height: 13),
                withAttributes: [.font: T.font(9.5), .foregroundColor: T.text3,
                                 .paragraphStyle: para])
            if i < rows.count - 1 {
                T.lineSoft.withAlphaComponent(0.6).setFill()
                NSRect(x: 0, y: y + rowH - 0.5, width: bounds.width, height: 0.5).fill()
            }
        }
    }
}

@MainActor
private func metricBlock(_ k: String, _ v: String) -> NSView {
    vstack([tx(k, size: 10, color: T.tx3), tx(v, size: 13.5, weight: .medium, mono: true)], spacing: 1)
}

// MARK: - 中台在做的事

@MainActor
private func makePocketWorkCard(_ hub: Hub) -> NSView {
    let all = hub.dash?.worklog?.items ?? []
    let total = hub.dash?.worklog?.total ?? all.count
    let (panel, body) = cardShell("中台在做的事", icon: CardCatalog.icon("pocketwork"),
                                  trailing: tx(hub.dash?.report?.latest?.key ?? "",
                                               size: 10, color: T.text3, mono: true))
    if all.isEmpty {
        body.addArrangedSubview(tx("还没有流水 —— 中台没记到活", size: 11.5, color: T.text3))
        return panel
    }

    // ① 栏目行：按插件统计（用全量，不受下面显示条数限制）
    var byPlugin: [String: Int] = [:]
    for it in all { byPlugin[it.plugin ?? "work", default: 0] += 1 }
    var chips: [(String, String, Int)] = [("all", "全部", total)]
    var dots: [String: NSColor] = [:]
    for (k, v) in byPlugin.sorted(by: { $0.value > $1.value }).prefix(4) {
        let cn = pluginCN[k] ?? k
        chips.append((k, cn, v))
        dots[k] = Who.color(cn)
    }
    body.addArrangedSubview(statChips(chips, dots: dots))

    // ② 同一条 task 的重复记一条，右侧带 ×N（网页版「收到 · 链接 ×13」）
    struct Agg {
        let plugin: String?
        let task: String
        var count: Int
        let detail: String?
        let at: String?
    }
    func key(_ s: String?) -> String { String((s ?? "").prefix(10)) }
    var order: [String] = []
    var days: [String: [Agg]] = [:]
    var index: [String: (String, Int)] = [:]       // 天|插件|任务 → (天, 第几条)
    for it in all {
        let d = key(it.start)
        let task = (it.task?.isEmpty == false ? it.task! : (it.detail ?? "—"))
        let k = "\(d)|\(it.plugin ?? "")|\(task)"
        if let hit = index[k], days[d] != nil, hit.1 < days[d]!.count {
            days[d]![hit.1].count += 1
        } else {
            if days[d] == nil { order.append(d) }
            days[d, default: []].append(Agg(plugin: it.plugin, task: task,
                                            count: 1, detail: it.detail, at: it.start))
            index[k] = (d, days[d]!.count - 1)
        }
    }

    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
    let todayKey = df.string(from: Date())
    let ydayKey = df.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
    func dayLabel(_ k: String) -> String {
        if k == todayKey { return "今天" }
        if k == ydayKey { return "昨天" }
        return k.count >= 10 ? String(k.suffix(5)) : "更早"
    }

    // ③ 分组 + 条目：每天最多 2 条，全卡最多 6 条（再多的交给底栏「展开全部」）
    var budget = 5
    for d in order where budget > 0 {
        let list = days[d] ?? []
        guard !list.isEmpty else { continue }
        body.addArrangedSubview(groupHead(dayLabel(d), "\(list.count) 条"))
        for a in list.prefix(min(2, budget)) {
            let clock = String((a.at ?? "").suffix(5))
            let sub = (a.detail?.isEmpty == false && a.detail != a.task) ? a.detail : nil
            body.addArrangedSubview(EntryRow(plugin: a.plugin, title: a.task,
                                             sub: sub, right: clock, count: a.count))
            budget -= 1
        }
    }

    // ④ 底栏：一句话说清这张卡在干什么 + 总量入口
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("各插件的日志自动汇的账，不用手填",
                                    right: "展开全部 \(total) 条"))
    return panel
}

// MARK: - 文件传输助手

@MainActor
private func makeTransferCard(_ hub: Hub) -> NSView {
    let f = hub.dash?.files
    let (panel, body) = cardShell("文件传输助手", icon: CardCatalog.icon("transfer"),
                                  trailing: tx("收件箱 \(f?.inbox ?? 0)", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(statChips([
        ("today", "今日", f?.today ?? 0),
        ("size", "体积", 0),
        ("inbox", "待整理", f?.inbox ?? 0)
    ], dots: ["today": T.accent, "inbox": T.warn]))
    let recent = Array((f?.recent ?? []).prefix(4))
    if recent.isEmpty {
        body.addArrangedSubview(tx("最近没有新文件", size: 11.5, color: T.tx3))
        return panel
    }
    body.addArrangedSubview(groupHead("最近", "\(recent.count) 个 · \(f?.todayH ?? "0 B")"))
    for r in recent {
        body.addArrangedSubview(hstack([
            iconView("doc.text", size: 10, color: T.tx3),
            tx(r.name, size: 10.5, color: T.tx2, lines: 1),
            spacer(),
            tx(r.size ?? "", size: 9.5, color: T.tx3, mono: true)
        ], spacing: 6))
    }
    return panel
}

// MARK: - 阅读进度

@MainActor
private func makeReadCard(_ hub: Hub) -> NSView {
    let r = hub.dash?.reader
    let pct = r?.pct ?? 0
    let (panel, body) = cardShell("阅读进度", icon: CardCatalog.icon("read"),
                                  trailing: tx("\(r?.unread ?? 0) 篇未读", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(statChips([
        ("read", "已读", r?.read ?? 0),
        ("unread", "未读", r?.unread ?? 0),
        ("chars", "字数", 0)
    ], dots: ["read": T.ok, "unread": Who.color("阅读")]))
    body.addArrangedSubview(hstack([
        tx("\(Int(pct))%", size: 20, weight: .medium, color: Who.color("阅读"), mono: true),
        tx("读完 \(r?.read ?? 0) / \(r?.total ?? 0)", size: 10, color: T.tx3),
        spacer(),
        tx(r?.charsH ?? "", size: 9.5, color: T.tx3, mono: true)
    ], spacing: 8, align: .lastBaseline))
    body.addArrangedSubview(BarView(value: pct / 100, tint: Who.color("阅读")))
    let unread = Array((r?.unreadList ?? []).prefix(3))
    if unread.isEmpty { return panel }
    body.addArrangedSubview(groupHead("待读", "\(unread.count) 篇"))
    for u in unread {
        body.addArrangedSubview(hstack([
            tx("·", size: 11, color: T.tx3),
            tx(u.title, size: 11, color: T.tx2, lines: 1),
            spacer(),
            tx(u.topic ?? "", size: 9.5, color: T.tx3)
        ], spacing: 6))
    }
    return panel
}

// MARK: - 系统巡检

@MainActor
private func makeOpsCard(_ hub: Hub) -> NSView {
    let h = hub.dash?.health
    let state = h?.status ?? "—"
    // 采集服务停了之后，那份 latest.json 全是历史快照。中台会把它标成
    // paused 并把异常清零，这里就别再显示「0 条异常」—— 那不是「没事」，
    // 是「没人看了」。
    let paused = state == "paused"
    let tint: NSColor = paused ? T.tx3 : (state == "ok" ? T.ok : (state == "fail" ? T.bad : T.warn))
    let (panel, body) = cardShell("系统巡检", icon: CardCatalog.icon("ops"),
                                  trailing: tx(paused
                                               ? "已停 \(h?.stoppedDays ?? 0) 天"
                                               : (state == "ok" ? "全部正常" : "\(h?.anomalyCount ?? 0) 条异常"),
                                               size: 10, color: tint, mono: true))
    if paused {
        body.addArrangedSubview(hstack([
            iconView("pause.circle", size: 10.5, color: T.tx3),
            tx("采集服务已停，最后一份体检是 \(h?.stoppedAt ?? "——") 的", size: 11, color: T.tx3, lines: 2)
        ], spacing: 6))
        return panel
    }
    let anomalies = h?.anomalies ?? []
    body.addArrangedSubview(statChips([
        ("ok", "正常", 1),
        ("bad", "异常", anomalies.count),
        ("warn", "待看", 0)
    ], dots: ["ok": T.ok, "bad": T.bad, "warn": T.warn]))

    if anomalies.isEmpty {
        body.addArrangedSubview(groupHead("本轮", "没发现异常"))
        body.addArrangedSubview(hstack([iconView("checkmark.seal", size: 10.5, color: T.ok),
                                        tx("磁盘、内存、服务、进程都过了一遍", size: 11, color: T.tx2, lines: 1)], spacing: 6))
    } else {
        body.addArrangedSubview(groupHead("本轮异常", "\(anomalies.count) 条"))
        for a in anomalies.prefix(4) {
            body.addArrangedSubview(hstack([
                iconView("exclamationmark.triangle", size: 10, color: T.warn),
                tx(a.summary, size: 11, color: T.tx2, lines: 1)
            ], spacing: 6))
        }
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("每 30 分钟自己跑一遍",
                                    right: h?.ageMinutes.map { "上次 \(Int($0)) 分钟前" } ?? ""))
    return panel
}

// MARK: - 趋势

@MainActor
private func makeTrendsCard(_ hub: Hub) -> NSView {
    let t = hub.dash?.trends
    let s = t?.stats
    let failed = (t?.sources ?? []).filter { $0.ok != true }.count
    let (panel, body) = cardShell("新闻与磁盘", icon: CardCatalog.icon("trends"),
                                  trailing: tx(t?.date ?? "", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("新增", "\(s?.new ?? 0)"),
        metricBlock("新闻", "\(s?.news ?? 0)"),
        metricBlock("GitHub", "\(s?.github ?? 0)"),
        metricBlock("HF", "\(s?.hf ?? 0)")
    ], spacing: 14))
    let srcs = Array((t?.sources ?? []).prefix(5))
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(groupHead("各源", "\(t?.sources?.count ?? 0) 个 · \(failed > 0 ? "\(failed) 失败" : "全部抓到")"))
    for src in srcs {
        let ok = src.ok == true
        body.addArrangedSubview(hstack([
            DotView(on: ok),
            tx(src.source, size: 10.5, color: ok ? T.tx2 : T.bad, lines: 1),
            spacer(),
            tx(src.items.map { "\($0) 条" } ?? "—", size: 9.5, color: T.tx3, mono: true)
        ], spacing: 6))
    }
    return panel
}

// MARK: - 媒体库

@MainActor
private func makeLibraryCard(_ hub: Hub) -> NSView {
    let m = hub.dash?.media
    let up = m?.up ?? false
    let (panel, body) = cardShell("媒体库", icon: CardCatalog.icon("media"),
                                  trailing: tx(up ? "在线" : "服务没开", size: 10,
                                               color: up ? T.tx3 : T.warn, mono: true))
    body.addArrangedSubview(statChips([
        ("film", "影片", m?.titles ?? 0),
        ("ep", "集数", m?.episodes ?? 0),
        ("todo", "待看", m?.pending ?? 0)
    ], dots: ["film": Who.color("影音"), "todo": T.warn]))
    body.addArrangedSubview(hstack([
        tx("\(m?.titles ?? 0)", size: 20, weight: .medium, color: Who.color("影音"), mono: true),
        tx("部收录", size: 10, color: T.tx3),
        spacer(),
        tx(m?.bytesH ?? "0 B", size: 10, color: T.tx3, mono: true)
    ], spacing: 6, align: .lastBaseline))
    if !up {
        body.addArrangedSubview(tx("影音服务没起，数字是上次的", size: 10, color: T.tx3))
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("扫盘结果，跟 Jellyfin 同一份目录", right: "待看 \(m?.pending ?? 0)"))
    return panel
}

// MARK: - Token 价格追踪

@MainActor
private func makeLLMCostCard(_ hub: Hub) -> NSView {
    let c = hub.dash?.llmcost
    let (panel, body) = cardShell("Token 价格追踪", icon: CardCatalog.icon("llmcost"),
                                  trailing: tx("\(c?.age ?? 0) 天前", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(statChips([
        ("api", "API", c?.nApi ?? 0),
        ("plan", "套餐", c?.nPlans ?? 0),
        ("rig", "本机", c?.nRigs ?? 0)
    ], dots: ["api": Who.color("算价"), "plan": T.ok, "rig": T.accent]))
    if let best = c?.cheapest {
        body.addArrangedSubview(hstack([
            tagView("最低价", tone: T.ok),
            tx(best.name, size: 11, color: T.tx2, lines: 1),
            spacer(),
            tx(String(format: "¥%.2f/M", best.cny ?? 0), size: 11, weight: .medium, color: T.ok, mono: true)
        ], spacing: 6))
    }
    if let plan = c?.bestPlan {
        body.addArrangedSubview(hstack([
            tagView("套餐", tone: T.accent),
            tx(plan.name, size: 11, color: T.tx2, lines: 1),
            spacer(),
            tx(String(format: "¥%.3f/次", plan.cny ?? 0), size: 11, weight: .medium, mono: true)
        ], spacing: 6))
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("\(c?.nSources ?? 0) 个来源在盯价", right: "价目表"))
    return panel
}

// MARK: - 我的应用

@MainActor
private func makeAppsCard(_ hub: Hub) -> NSView {
    let apps = (hub.builtin + hub.custom).filter { ($0.nav ?? 0) == 0 && ($0.scope ?? "") != "ext" }
    let up = apps.filter { $0.up == true }.count
    let (panel, body) = cardShell("外部插件", icon: CardCatalog.icon("apps"),
                                  trailing: tx("\(up)/\(apps.count) 在线", size: 10, color: T.tx3, mono: true))
    if apps.isEmpty {
        body.addArrangedSubview(tx("清单还没回来（中台没连上）", size: 11.5, color: T.tx3))
        return panel
    }
    body.addArrangedSubview(statChips([
        ("all", "全部", apps.count),
        ("up", "在线", up),
        ("down", "停着", apps.count - up)
    ], dots: ["up": T.ok, "down": T.tx3]))
    let half = (min(apps.count, 8) + 1) / 2
    let left = Array(apps.prefix(half))
    let right = Array(apps.dropFirst(half).prefix(half))
    for i in 0..<half {
        let row = hstack([
            i < left.count ? appCell(left[i]) : spacer(),
            i < right.count ? appCell(right[i]) : spacer()
        ], spacing: 12)
        row.distribution = .fillEqually
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("挂着的外挂插件，点开在侧栏", right: "停着 \(apps.count - up)"))
    return panel
}

@MainActor
private func appCell(_ a: AppEntry) -> NSView {
    hstack([DotView(on: a.up ?? false),
            tx(a.name, size: 11, color: (a.up ?? false) ? T.tx2 : T.tx3)], spacing: 5)
}

// MARK: - 备忘

@MainActor
private func makeMemoCard(_ hub: Hub) -> NSView {
    let list = Array(hub.memos.prefix(4))
    let (panel, body) = cardShell("备忘", icon: CardCatalog.icon("memo"),
                                  trailing: tx("\(hub.memos.count) 条", size: 10, color: T.tx3, mono: true))
    if list.isEmpty {
        body.addArrangedSubview(tx("没有备忘", size: 11.5, color: T.tx3))
        return panel
    }
    let today = String((hub.dash?.today ?? "").suffix(5))
    for m in list {
        let at = m.at ?? ""
        let isToday = !today.isEmpty && at.contains(today)
        body.addArrangedSubview(hstack([
            tagView(isToday ? "今天" : (at.count >= 5 ? String(at.suffix(5)) : at),
                    tone: isToday ? T.accent : T.tx3),
            tx(m.text, size: 11, color: T.tx2, lines: 2),
            spacer()
        ], spacing: 7, align: .top))
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("随手写的几句，存在本地", right: "共 \(hub.memos.count) 条"))
    return panel
}

// MARK: - 日记

@MainActor
private func makeDiaryCard(_ hub: Hub) -> NSView {
    let today = hub.dash?.today ?? ""
    let all = hub.diaries
    let entry = all.first { $0.day == today } ?? all.first
    let (panel, body) = cardShell("日记", icon: CardCatalog.icon("diary"),
                                  trailing: tx(entry.map { $0.day == today ? "今天" : $0.day } ?? "",
                                               size: 10, color: T.tx3, mono: true))
    guard let entry else {
        body.addArrangedSubview(tx("今天还没写", size: 11.5, color: T.tx3))
        return panel
    }
    body.addArrangedSubview(hstack([
        tagView(entry.day == today ? "今天" : entry.day, tone: Who.color("手记")),
        tx("\(entry.text.count) 字", size: 9.5, color: T.tx3, mono: true),
        spacer(),
        tx("\(all.count) 天有记", size: 9.5, color: T.tx3, mono: true)
    ], spacing: 6))
    body.addArrangedSubview(tx(entry.text, size: 11, color: T.tx2, lines: 4))
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("写给自己看的", right: "全部 \(all.count) 天"))
    return panel
}

// MARK: - 记账

@MainActor
private func makeLedgerCard(_ hub: Hub) -> NSView {
    let s = hub.ledger?.summary
    let items = Array((hub.ledger?.items ?? []).prefix(4))
    let pnl = s?.pnl ?? 0
    let (panel, body) = cardShell("记账", icon: CardCatalog.icon("ledger"),
                                  trailing: tx("\(s?.total ?? 0) 件", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("在用", "\(s?.owned ?? 0)"),
        metricBlock("花费", String(format: "¥%.2f", s?.spent ?? 0)),
        vstack([tx("盈亏", size: 10, color: T.tx3),
                tx(String(format: "%@¥%.2f", pnl < 0 ? "-" : "+", abs(pnl)),
                   size: 13, weight: .medium, color: pnl < 0 ? T.bad : (pnl > 0 ? T.ok : T.tx3), mono: true)], spacing: 2)
    ], spacing: 16, align: .top))
    if items.isEmpty { return panel }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(groupHead("最近", "\(items.count) 件"))
    for it in items {
        body.addArrangedSubview(hstack([
            tx(it.name, size: 10.5, color: T.tx2, lines: 1),
            spacer(),
            tx(String(format: "¥%.2f", it.price ?? 0), size: 10, color: T.tx3, mono: true)
        ], spacing: 6))
    }
    body.addArrangedSubview(footBar("记一笔在侧栏「记账」里", right: "共 \(s?.total ?? 0) 件"))
    return panel
}

// MARK: - 月相

/// 月相：朔望月 29.530588853 天，起点用 2000-01-06 18:14 UTC 的那次新月。
/// 只算亮面比例和月龄，画不画月亮图是后话 —— 先让这张卡不再是「还在网页版里跑」。
@MainActor
private func makeMoonCard(_ hub: Hub) -> NSView {
    let age = Moon.age()
    let lit = Moon.lit()
    let (panel, body) = cardShell("月相", icon: CardCatalog.icon("moon"),
                                  trailing: tx(hub.dash?.weekday ?? "", size: 10, color: T.text3))
    body.addArrangedSubview(hstack([
        tx(Moon.name(), size: 14, weight: .medium),
        tx("\(Int((lit * 100).rounded()))% 亮", size: 10.5, color: T.text3, mono: true),
        spacer(),
        tx(String(format: "月龄 %.1f 天", age), size: 10, color: T.text3, mono: true)
    ], spacing: 8, align: .lastBaseline))

    body.addArrangedSubview(MoonGrid())

    // 本月满月有几天 —— 底栏给个能读的读数，不留空
    let cal = Calendar.current
    let first = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
    let days = cal.range(of: .day, in: .month, for: first)?.count ?? 30
    let full = (0..<days).filter { d in
        guard let day = cal.date(byAdding: .day, value: d, to: first) else { return false }
        return Moon.lit(day) > 0.96
    }.count
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("每天一颗，跟月龄对得上",
                                    right: "距新月 \(String(format: "%.1f", Moon.synodic - age)) 天 · 本月 \(full) 天满月"))
    return panel
}

// MARK: - 每日简报

@MainActor
private func makeBriefCard(_ hub: Hub) -> NSView {
    let b = hub.brief
    let when = [b?.day, b?.weekday].compactMap { $0 }.joined(separator: " · ")
    let (panel, body) = cardShell("每日简报", icon: CardCatalog.icon("brief"),
                                  trailing: tx(when, size: 10, color: T.tx3, mono: true))
    // 五段：中台运行 / 虫巢思维 / 昨日消耗 / 工作与计划 / 新闻（关注 2026-12-02 退役）
    let sections = Array((b?.sections ?? []).prefix(6))
    if sections.isEmpty {
        body.addArrangedSubview(tx("今天还没生成（早 8 点推微信）", size: 11.5, color: T.tx3))
        return panel
    }
    let tones: [NSColor] = [T.accent, T.ok, T.warn, Who.color("虫巢"), Who.color("影音"), T.pri]
    for (i, s) in sections.enumerated() {
        // 网页上关掉播报的段，这里也要看得出来 —— 否则两个前端读到同一份简报，
        // 一个说「会发」一个说「不发」。灰掉 + 尾巴「不播」，不再占位造按钮。
        let muted = s.push == false
        let name = tx(s.title, size: 10, color: muted ? T.tx3 : T.tx2)
        name.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let head = (s.head ?? "—") + (muted ? " · 不播" : "")
        let tone: NSColor = muted ? T.tx3 : tones[i % tones.count]
        let row = hstack([dotView(tone), name,
                          tx(head, size: 11, color: muted ? T.tx3 : (s.badge == "warn" ? T.warn : T.tx2), lines: 1)],
                         spacing: 7)
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("早上 8 点推微信", right: "\(sections.count) 段"))
    return panel
}

// MARK: - AI 工作计划

@MainActor
private func makePlanCard(_ hub: Hub) -> NSView {
    let p = hub.plan
    let projects = p?.projects ?? []
    var open = 0
    for pr in projects { open += (pr.tasks ?? []).filter { $0.done != true }.count }
    let (panel, body) = cardShell("AI 工作计划", icon: CardCatalog.icon("aiplan"),
                                  trailing: tx("\(projects.count) 个项目", size: 10, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("待办", "\(open)"),
        metricBlock("收件箱", "\(p?.inboxN ?? 0)"),
        metricBlock("更新", String((p?.updatedAt ?? "").prefix(10)))
    ], spacing: 14))
    let top = projects.filter { pr in (pr.tasks ?? []).contains { $0.done != true } }.prefix(3)
    if top.isEmpty { return panel }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(groupHead("在推", "\(top.count) 个"))
    for pr in top {
        let tasks = pr.tasks ?? []
        let done = tasks.filter { $0.done == true }.count
        let ratio = tasks.isEmpty ? 0 : Double(done) / Double(tasks.count)
        body.addArrangedSubview(hstack([
            tx(pr.name, size: 10.5, color: T.tx2, lines: 1),
            spacer(),
            tx("\(done)/\(tasks.count)", size: 9.5, color: T.tx3, mono: true)
        ], spacing: 6))
        body.addArrangedSubview(BarView(value: ratio, tint: ratio >= 1 ? T.ok : T.accent))
    }
    body.addArrangedSubview(footBar("按项目算完成度", right: "待办 \(open)"))
    return panel
}

// MARK: - 未迁移

@MainActor
private func makePlaceholder(_ id: String) -> NSView {
    let (panel, body) = cardShell(CardCatalog.title(id), icon: CardCatalog.icon(id))
    // 原来这里写「这张卡还没搬成 AppKit 原生，网页版里是能用的」+ 一个大蓝链接，
    // 一屏八张卡有五张长这样，整页像报错清单。现在收成一行灰字 + 一个小入口。
    let btn = BlockButton("去看看 ↗", size: 11.5) {
        if let url = MoshanConfig.load().dashURL { NSWorkspace.shared.open(url) }
    }
    // 卡头右侧的次要入口（网页版 .card-h .hl 是 11px、tx3）。原来用的是主色，
    // 一屏五张占位卡全是蓝色链接，整页像一堆待办提醒。
    btn.contentTintColor = T.text3
    body.addArrangedSubview(hstack([
        tx("还在网页版里跑", size: 12, color: T.text3),
        spacer(),
        btn
    ], spacing: 8))
    return panel
}

// MARK: - 入口

@MainActor
func makeCard(id: String, hub: Hub) -> NSView {
    let v = makeCardInner(id: id, hub: hub)
    // 每张卡记住自己的 id。逐卡导出（`MOSHAN_CARDSHOT`）靠它跟网页版的
    // `data-card` 配对 —— 用标题配会被「服务与磁盘 / 服务方阵」这种改名搞错。
    v.identifier = NSUserInterfaceItemIdentifier(id)
    return v
}

@MainActor
private func makeCardInner(id: String, hub: Hub) -> NSView {
    switch id {
    case "todo": return makeTodoCard(hub)
    case "event": return makeEventCard(hub)
    case "flowlog": return makeFlowCard(hub)
    case "svcgrid": return makeServiceCard(hub)
    case "collect": return makeMediaCard(hub)
    case "hostwork": return makeAgentCard(hub)
    case "pocketwork": return makePocketWorkCard(hub)
    case "transfer": return makeTransferCard(hub)
    case "read": return makeReadCard(hub)
    case "ops": return makeOpsCard(hub)
    case "trends": return makeTrendsCard(hub)
    case "media": return makeLibraryCard(hub)
    case "llmcost": return makeLLMCostCard(hub)
    case "apps": return makeAppsCard(hub)
    case "memo": return makeMemoCard(hub)
    case "diary": return makeDiaryCard(hub)
    case "ledger": return makeLedgerCard(hub)
    case "moon": return makeMoonCard(hub)
    case "brief": return makeBriefCard(hub)
    case "aiplan": return makePlanCard(hub)

    // 巡检页剩下的九张（网页版 `?v=ops` 一共 12 张）
    case "hwkpi": return makeHwKpiCard(hub)
    case "mspec": return makeMspecCard(hub)
    case "diskbrowse": return makeDiskBrowseCard(hub)
    case "inspLog": return makeInspLogCard(hub)
    case "sysmap": return makeSysmapCard(hub)
    case "fdocs": return makeFdocsCard(hub)
    case "storm": return makeStormCard(hub)
    case "hwproc": return makeHwProcCard(hub)
    case "hwmemday": return makeHwMemDayCard(hub)
    case "lifecyc": return makeLifecycCard(hub)

    // Agent 监控页剩下的十六张（网页版 `?v=host` 一共 17 张）
    case "hwtask": return makeHwTaskCard(hub)
    case "hwtok": return makeHwTokCard(hub)
    case "hwbill": return makeHwBillCard(hub)
    case "hwptok": return makeHwPtokCard(hub)
    case "hwpsec": return makeHwPsecCard(hub)
    case "hwagent": return makeHwAgentCard(hub)
    case "hwprm": return makeHwPrmCard(hub)
    case "hwphr": return makeHwPhrCard(hub)
    case "hwlink": return makeHwLinkCard(hub)
    case "hwcal": return makeHwCalCard(hub)
    case "hwhod": return makeHwHodCard(hub)
    case "hwscreen": return makeHwScreenCard(hub)
    case "hwtime": return makeHwTimeCard(hub)
    case "hwhour": return makeHwHourCard(hub)
    case "hwstrat": return makeHwStratCard(hub)
    case "hwindex": return makeHwIndexCard(hub)

    default: return makePlaceholder(id)
    }
}
