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

/// 卡片外壳：标题行 + 内容区，返回两个栈供调用方往里塞东西
@MainActor
func cardShell(_ title: String, icon: String, trailing: NSView? = nil) -> (PanelView, NSStackView) {
    let panel = PanelView()
    let headViews: [NSView] = [iconView(icon), tx(title, size: 12.5, weight: .semibold, color: T.tx2),
                               spacer()] + (trailing.map { [$0] } ?? [])
    let head = hstack(headViews, spacing: 7)
    let body = vstack([], spacing: 6)
    body.translatesAutoresizingMaskIntoConstraints = false
    head.translatesAutoresizingMaskIntoConstraints = false
    head.setContentHuggingPriority(.defaultHigh, for: .vertical)
    panel.addSubview(head)
    panel.addSubview(body)
    NSLayoutConstraint.activate([
        head.topAnchor.constraint(equalTo: panel.topAnchor, constant: 13),
        head.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 14),
        head.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -14),

        body.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 9),
        body.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 14),
        body.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -14),
        body.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -13)
    ])
    return (panel, body)
}

// MARK: - 待办

@MainActor
private func makeTodoCard(_ hub: Hub) -> NSView {
    let open = hub.openTodos.count
    let (panel, body) = cardShell("待办", icon: CardCatalog.icon("todo"),
                                  trailing: tx(open == 0 ? "清空" : "\(open) 项", size: 10.5, color: T.tx3, mono: true))
    if hub.todos.isEmpty {
        body.addArrangedSubview(tx("还没有待办（P1-b 会在卡里直接加）", size: 11.5, color: T.tx3))
        return panel
    }
    for item in hub.todos.prefix(8) {
        let row = RowView(height: 27)
        row.onClick = { Task { await hub.toggleTodo(item.id) } }
        let mark = iconView(item.done ? "checkmark.circle.fill" : "circle",
                            size: 12, color: item.done ? T.ok : T.tx3)
        let title = tx(item.text, size: 12, color: item.done ? T.tx3 : T.tx, lines: 2)
        var views: [NSView] = [mark, title]
        if let due = item.due, !due.isEmpty {
            views.append(spacer())
            views.append(tx(String(due.suffix(5)), size: 10, color: T.tx3, mono: true))
        }
        row.fill(views, spacing: 7)
        body.addArrangedSubview(row)
    }
    return panel
}

// MARK: - 行程

@MainActor
private func makeEventCard(_ hub: Hub) -> NSView {
    let (panel, body) = cardShell("行程", icon: CardCatalog.icon("event"),
                                  trailing: tx(hub.dash?.today ?? "", size: 10.5, color: T.tx3, mono: true))
    let list = hub.todayEvents
    if list.isEmpty {
        body.addArrangedSubview(tx("今天没有行程", size: 11.5, color: T.tx3))
        return panel
    }
    for ev in list {
        let row = RowView(height: 30)
        let time = tx(ev.time ?? "—", size: 11, weight: .medium, color: T.accent, mono: true)
        time.widthAnchor.constraint(equalToConstant: 38).isActive = true
        let stack = vstack([tx(ev.title, size: 12),
                            tx(ev.place ?? "", size: 10.5, color: T.tx3)], spacing: 1)
        row.fill([time, stack, spacer(), iconView("checkmark.circle", size: 11)], spacing: 8)
        row.onClick = { Task { await hub.toggleEvent(ev.id) } }
        body.addArrangedSubview(row)
    }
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
        body.addArrangedSubview(hairline())
        let used = disk.usedPct ?? 0
        body.addArrangedSubview(hstack([
            tx("磁盘", size: 11, color: T.tx3),
            spacer(),
            tx("\(disk.freeH ?? "") 可用 · 共 \(disk.totalH ?? "")", size: 10.5, color: T.tx3, mono: true)
        ], spacing: 6))
        body.addArrangedSubview(BarView(value: used / 100, tint: used > 88 ? T.bad : T.accent))
    }
    if let h = hub.dash?.health, (h.anomalyCount ?? 0) > 0 {
        let w = tx("\(h.anomalyCount ?? 0) 条异常待看", size: 11, color: T.warn)
        body.addArrangedSubview(hstack([iconView("exclamationmark.triangle", size: 10.5, color: T.warn), w], spacing: 5))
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
        statBlock("存图", "\(g?.articles ?? 0)", "篇", g?.bytesH ?? "—"),
        statBlock("阅读", "\(r?.unread ?? 0)", "篇未读", "\(r?.charsH ?? "—") · 进度 \(Int(r?.pct ?? 0))%"),
        statBlock("影音", "\(m?.titles ?? 0)", "部", (m?.up ?? false) ? "服务在线" : "服务没开")
    ], spacing: 16)
    row.distribution = .fillEqually
    body.addArrangedSubview(row)
    return panel
}

@MainActor
private func statBlock(_ title: String, _ value: String, _ unit: String, _ sub: String) -> NSView {
    let big = hstack([tx(value, size: 21, weight: .medium, mono: true),
                      tx(unit, size: 10.5, color: T.tx3)], spacing: 3, align: .lastBaseline)
    return vstack([tx(title, size: 10.5, color: T.tx3), big, tx(sub, size: 10.5, color: T.tx3)], spacing: 2)
}

// MARK: - Agent 监控

@MainActor
private func makeAgentCard(_ hub: Hub) -> NSView {
    let m = hub.overview?.machine
    let (panel, body) = cardShell("Agent 监控", icon: CardCatalog.icon("hostwork"),
                                  trailing: tx(hub.overview?.spec?.model?.name ?? "本机",
                                               size: 10.5, color: T.tx3))
    let metrics = hstack([
        metricBlock("CPU", String(format: "%.0f%%", m?.cpuPct ?? 0)),
        metricBlock("内存", String(format: "%.1f/%.0fG", m?.mem?.memGb ?? 0, m?.mem?.memTotalGb ?? 0)),
        metricBlock("负载", String(format: "%.2f", m?.load?.first ?? 0)),
        metricBlock("功耗", String(format: "%.0fW", m?.power?.watts ?? 0))
    ], spacing: 14)
    metrics.distribution = .fillEqually
    body.addArrangedSubview(metrics)

    if let mem = m?.mem {
        let pct = mem.memPct ?? 0
        body.addArrangedSubview(BarView(value: pct / 100, tint: pct > 85 ? T.warn : T.accent))
    }
    body.addArrangedSubview(hairline())

    let apps = (hub.overview?.apps ?? [])
        .sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }
        .prefix(5)
    for app in apps {
        let cpu = tx(String(format: "%.1f%%", app.cpu ?? 0), size: 10.5, color: T.tx3, mono: true)
        cpu.alignment = .right
        cpu.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let mem = tx(String(format: "%.0fM", app.mem ?? 0), size: 10.5, color: T.tx3, mono: true)
        mem.alignment = .right
        mem.widthAnchor.constraint(equalToConstant: 48).isActive = true
        body.addArrangedSubview(hstack([tx(app.name, size: 11.5), spacer(), cpu, mem], spacing: 8))
    }
    return panel
}

@MainActor
private func metricBlock(_ k: String, _ v: String) -> NSView {
    vstack([tx(k, size: 10, color: T.tx3), tx(v, size: 13.5, weight: .medium, mono: true)], spacing: 1)
}

// MARK: - 未迁移

@MainActor
private func makePlaceholder(_ id: String) -> NSView {
    let (panel, body) = cardShell(CardCatalog.title(id), icon: CardCatalog.icon(id))
    body.addArrangedSubview(tx("这张卡还没搬成 AppKit 原生，网页版里是能用的。",
                               size: 11.5, color: T.tx3, lines: 2))
    let btn = BlockButton("在浏览器打开网页版") {
        if let url = MoshanConfig.load().dashURL { NSWorkspace.shared.open(url) }
    }
    body.addArrangedSubview(btn)
    return panel
}

// MARK: - 入口

@MainActor
func makeCard(id: String, hub: Hub) -> NSView {
    switch id {
    case "todo": return makeTodoCard(hub)
    case "event": return makeEventCard(hub)
    case "flowlog": return makeFlowCard(hub)
    case "svcgrid": return makeServiceCard(hub)
    case "collect": return makeMediaCard(hub)
    case "hostwork": return makeAgentCard(hub)
    default: return makePlaceholder(id)
    }
}
