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
               legend: MLegend? = nil) -> (PanelView, NSStackView) {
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
    // 库读不到时上面三个数全是 0，得说一句是「读不到」而不是「没了」。
    if hub.dash?.library?.blocked == true {
        body.addArrangedSubview(tx("资料库读不到 · 数字按 0 显示（看外挂卷 / 隐私授权）",
                                   size: 10.5, color: T.bad))
    }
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

// MARK: - 中台在做的事

/// worklog 里 plugin 是英文 id，卡片上用人话
private let pluginCN: [String: String] = [
    "pocket": "口袋", "gallery": "看图", "reader": "阅读", "media": "影音",
    "inspect": "巡检", "follow": "关注", "review": "评审", "llmcost": "算价",
    "nest": "虫巢", "molu": "墨录", "transfer": "传输", "trends": "趋势"
]

@MainActor
private func makePocketWorkCard(_ hub: Hub) -> NSView {
    let items = Array((hub.dash?.worklog?.items ?? []).prefix(4))
    let (panel, body) = cardShell("中台在做的事", icon: CardCatalog.icon("pocketwork"),
                                  trailing: tx(hub.dash?.report?.latest?.key ?? "",
                                               size: 10.5, color: T.tx3, mono: true))
    if items.isEmpty {
        body.addArrangedSubview(tx("还没有流水 —— 中台没记到活", size: 11.5, color: T.tx3))
        return panel
    }
    for it in items {
        let who = pluginCN[it.plugin ?? ""] ?? (it.plugin ?? "中台")
        let what = (it.detail?.isEmpty == false ? it.detail! : (it.task ?? ""))
        let row = hstack([DotView(on: (it.status ?? "ok") == "ok"),
                          tx(who, size: 11.5, color: T.tx2),
                          tx(what, size: 11.5, color: T.tx3, lines: 1),
                          spacer(),
                          tx(String((it.start ?? "").suffix(5)), size: 10, color: T.tx3, mono: true)],
                         spacing: 7)
        body.addArrangedSubview(row)
    }
    return panel
}

// MARK: - 文件传输助手

@MainActor
private func makeTransferCard(_ hub: Hub) -> NSView {
    let f = hub.dash?.files
    let (panel, body) = cardShell("文件传输助手", icon: CardCatalog.icon("transfer"),
                                  trailing: tx("收件箱 \(f?.inbox ?? 0)", size: 10.5, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("今日", "\(f?.today ?? 0) 个"),
        metricBlock("体积", f?.todayH ?? "0 B"),
        metricBlock("待整理", "\(f?.inbox ?? 0)")
    ], spacing: 14))
    let recent = Array((f?.recent ?? []).prefix(3))
    if recent.isEmpty {
        body.addArrangedSubview(tx("最近没有新文件", size: 11.5, color: T.tx3))
        return panel
    }
    body.addArrangedSubview(hairline())
    for r in recent {
        body.addArrangedSubview(hstack([
            iconView("doc", size: 10.5, color: T.tx3),
            tx(r.name, size: 11, color: T.tx2),
            spacer(),
            tx(r.size ?? "", size: 10, color: T.tx3, mono: true)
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
                                  trailing: tx("\(r?.unread ?? 0) 篇未读", size: 10.5, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        tx("\(Int(pct))%", size: 21, weight: .medium, mono: true),
        tx("已读 \(r?.read ?? 0) / \(r?.total ?? 0)", size: 10.5, color: T.tx3),
        spacer(),
        tx(r?.charsH ?? "", size: 10.5, color: T.tx3, mono: true)
    ], spacing: 8, align: .lastBaseline))
    body.addArrangedSubview(BarView(value: pct / 100, tint: T.accent))
    let unread = Array((r?.unreadList ?? []).prefix(3))
    if unread.isEmpty { return panel }
    body.addArrangedSubview(hairline())
    for u in unread {
        body.addArrangedSubview(hstack([
            tx("·", size: 11.5, color: T.tx3),
            tx(u.title, size: 11.5, color: T.tx2),
            spacer(),
            tx(u.topic ?? "", size: 10, color: T.tx3)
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
                                               size: 10.5, color: tint, mono: true))
    if paused {
        body.addArrangedSubview(hstack([
            iconView("pause.circle", size: 10.5, color: T.tx3),
            tx("采集服务已停，最后一份体检是 \(h?.stoppedAt ?? "——") 的", size: 11.5, color: T.tx3, lines: 2)
        ], spacing: 6))
        return panel
    }
    for a in Array((h?.anomalies ?? []).prefix(2)) {
        body.addArrangedSubview(hstack([
            iconView("exclamationmark.triangle", size: 10.5, color: T.warn),
            tx(a.summary, size: 11.5, color: T.tx2, lines: 2)
        ], spacing: 6))
    }
    if (h?.anomalies ?? []).isEmpty {
        body.addArrangedSubview(hstack([iconView("checkmark.seal", size: 10.5, color: T.ok),
                                        tx("没发现异常", size: 11.5, color: T.tx3)], spacing: 6))
    }
    if let age = h?.ageMinutes {
        body.addArrangedSubview(tx("上次巡检 \(Int(age)) 分钟前", size: 10, color: T.tx3))
    }
    return panel
}

// MARK: - 趋势

@MainActor
private func makeTrendsCard(_ hub: Hub) -> NSView {
    let t = hub.dash?.trends
    let s = t?.stats
    let failed = (t?.sources ?? []).filter { $0.ok != true }.count
    let (panel, body) = cardShell("趋势", icon: CardCatalog.icon("trends"),
                                  trailing: tx(t?.date ?? "", size: 10.5, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("新增", "\(s?.new ?? 0)"),
        metricBlock("新闻", "\(s?.news ?? 0)"),
        metricBlock("GitHub", "\(s?.github ?? 0)"),
        metricBlock("HF", "\(s?.hf ?? 0)")
    ], spacing: 14))
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(hstack([
        tx("\(t?.sources?.count ?? 0) 个源", size: 10.5, color: T.tx3),
        spacer(),
        tx(failed == 0 ? "全部抓到" : "\(failed) 个源失败", size: 10.5,
           color: failed == 0 ? T.tx3 : T.warn, mono: true)
    ], spacing: 6))
    return panel
}

// MARK: - 媒体库

@MainActor
private func makeLibraryCard(_ hub: Hub) -> NSView {
    let m = hub.dash?.media
    let up = m?.up ?? false
    let (panel, body) = cardShell("媒体库", icon: CardCatalog.icon("media"),
                                  trailing: tx(up ? "在线" : "服务没开", size: 10.5,
                                               color: up ? T.tx3 : T.warn, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("影片", "\(m?.titles ?? 0)"),
        metricBlock("集数", "\(m?.episodes ?? 0)"),
        metricBlock("待看", "\(m?.pending ?? 0)")
    ], spacing: 14))
    body.addArrangedSubview(tx(m?.bytesH ?? "0 B", size: 10.5, color: T.tx3, mono: true))
    return panel
}

// MARK: - Token 价格追踪

@MainActor
private func makeLLMCostCard(_ hub: Hub) -> NSView {
    let c = hub.dash?.llmcost
    let (panel, body) = cardShell("Token 价格追踪", icon: CardCatalog.icon("llmcost"),
                                  trailing: tx("\(c?.age ?? 0) 天前", size: 10.5, color: T.tx3, mono: true))
    if let best = c?.cheapest {
        body.addArrangedSubview(hstack([
            tx("最低价", size: 10.5, color: T.tx3),
            tx(best.name, size: 11.5, color: T.tx2),
            spacer(),
            tx(String(format: "¥%.2f/M", best.cny ?? 0), size: 11.5, weight: .medium, mono: true)
        ], spacing: 6))
    }
    if let plan = c?.bestPlan {
        body.addArrangedSubview(hstack([
            tx("套餐", size: 10.5, color: T.tx3),
            tx(plan.name, size: 11.5, color: T.tx2),
            spacer(),
            tx(String(format: "¥%.3f/次", plan.cny ?? 0), size: 11.5, weight: .medium, mono: true)
        ], spacing: 6))
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(tx("\(c?.nApi ?? 0) 个 API · \(c?.nPlans ?? 0) 个套餐 · \(c?.nRigs ?? 0) 台本机方案",
                               size: 10.5, color: T.tx3))
    return panel
}

// MARK: - 我的应用

@MainActor
private func makeAppsCard(_ hub: Hub) -> NSView {
    let apps = (hub.builtin + hub.custom).filter { ($0.nav ?? 0) == 0 && ($0.scope ?? "") != "ext" }
    let up = apps.filter { $0.up == true }.count
    let (panel, body) = cardShell("我的应用", icon: CardCatalog.icon("apps"),
                                  trailing: tx("\(up)/\(apps.count) 在线", size: 10.5, color: T.tx3, mono: true))
    if apps.isEmpty {
        body.addArrangedSubview(tx("清单还没回来（中台没连上）", size: 11.5, color: T.tx3))
        return panel
    }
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
    let list = Array(hub.memos.prefix(3))
    let (panel, body) = cardShell("备忘", icon: CardCatalog.icon("memo"),
                                  trailing: tx("\(hub.memos.count) 条", size: 10.5, color: T.tx3, mono: true))
    if list.isEmpty {
        body.addArrangedSubview(tx("没有备忘", size: 11.5, color: T.tx3))
        return panel
    }
    for m in list {
        body.addArrangedSubview(hstack([
            tx(m.text, size: 11.5, color: T.tx2, lines: 2),
            spacer(),
            tx(m.at ?? "", size: 10, color: T.tx3, mono: true)
        ], spacing: 8, align: .top))
    }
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
                                               size: 10.5, color: T.tx3, mono: true))
    guard let entry else {
        body.addArrangedSubview(tx("今天还没写", size: 11.5, color: T.tx3))
        return panel
    }
    body.addArrangedSubview(tx(entry.text, size: 11.5, color: T.tx2, lines: 4))
    body.addArrangedSubview(tx("\(entry.text.count) 字", size: 10, color: T.tx3, mono: true))
    return panel
}

// MARK: - 记账

@MainActor
private func makeLedgerCard(_ hub: Hub) -> NSView {
    let s = hub.ledger?.summary
    let items = Array((hub.ledger?.items ?? []).prefix(3))
    let (panel, body) = cardShell("记账", icon: CardCatalog.icon("ledger"),
                                  trailing: tx("\(s?.total ?? 0) 件", size: 10.5, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("在用", "\(s?.owned ?? 0)"),
        metricBlock("花费", String(format: "¥%.2f", s?.spent ?? 0)),
        metricBlock("盈亏", String(format: "%@¥%.2f", (s?.pnl ?? 0) < 0 ? "-" : "", abs(s?.pnl ?? 0)))
    ], spacing: 14))
    if items.isEmpty { return panel }
    body.addArrangedSubview(hairline())
    for it in items {
        body.addArrangedSubview(hstack([
            tx(it.name, size: 11, color: T.tx2),
            spacer(),
            tx(String(format: "¥%.2f", it.price ?? 0), size: 10.5, color: T.tx3, mono: true)
        ], spacing: 6))
    }
    return panel
}

// MARK: - 月相

/// 月相：朔望月 29.530588853 天，起点用 2000-01-06 18:14 UTC 的那次新月。
/// 只算亮面比例和月龄，画不画月亮图是后话 —— 先让这张卡不再是「还在网页版里跑」。
@MainActor
private func makeMoonCard(_ hub: Hub) -> NSView {
    let synodic = 29.530588853
    let ref = Date(timeIntervalSince1970: 947182440)
    var age = (Date().timeIntervalSince(ref) / 86400).truncatingRemainder(dividingBy: synodic)
    if age < 0 { age += synodic }
    let lit = (1 - cos(2 * .pi * age / synodic)) / 2
    let names = ["新月", "娥眉月", "上弦月", "盈凸月", "满月", "亏凸月", "下弦月", "残月"]
    let idx = Int((age / synodic * 8 + 0.5).rounded(.down)) % 8
    let (panel, body) = cardShell("月相", icon: CardCatalog.icon("moon"),
                                  trailing: tx(hub.dash?.weekday ?? "", size: 10.5, color: T.tx3))
    body.addArrangedSubview(hstack([
        tx(names[idx], size: 21, weight: .medium),
        spacer(),
        tx("\(Int((lit * 100).rounded()))% 亮", size: 10.5, color: T.tx3, mono: true)
    ], spacing: 8, align: .lastBaseline))
    body.addArrangedSubview(tx(String(format: "月龄 %.1f 天 · 距下次新月 %.1f 天",
                                      age, synodic - age), size: 10.5, color: T.tx3))
    return panel
}

// MARK: - 每日简报

@MainActor
private func makeBriefCard(_ hub: Hub) -> NSView {
    let b = hub.brief
    let when = [b?.day, b?.weekday].compactMap { $0 }.joined(separator: " · ")
    let (panel, body) = cardShell("每日简报", icon: CardCatalog.icon("brief"),
                                  trailing: tx(when, size: 10.5, color: T.tx3, mono: true))
    // 五段：中台运行 / 虫巢思维 / 昨日消耗 / 工作与计划 / 新闻（关注 2026-12-02 退役）
    let sections = Array((b?.sections ?? []).prefix(6))
    if sections.isEmpty {
        body.addArrangedSubview(tx("今天还没生成（早 8 点推微信）", size: 11.5, color: T.tx3))
        return panel
    }
    for s in sections {
        // 网页上关掉播报的段，这里也要看得出来 —— 否则两个前端读到同一份简报，
        // 一个说「会发」一个说「不发」。灰掉 + 尾巴「不播」，不再占位造按钮。
        let muted = s.push == false
        let name = tx(s.title, size: 10.5, color: T.tx3)
        name.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let head = (s.head ?? "—") + (muted ? " · 不播" : "")
        body.addArrangedSubview(hstack([
            name,
            tx(head, size: 11.5,
               color: muted ? T.tx3 : (s.badge == "warn" ? T.warn : T.tx2), lines: 1)
        ], spacing: 8))
    }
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
                                  trailing: tx("\(projects.count) 个项目", size: 10.5, color: T.tx3, mono: true))
    body.addArrangedSubview(hstack([
        metricBlock("待办", "\(open)"),
        metricBlock("收件箱", "\(p?.inboxN ?? 0)"),
        metricBlock("更新", String((p?.updatedAt ?? "").prefix(10)))
    ], spacing: 14))
    let top = projects.filter { pr in (pr.tasks ?? []).contains { $0.done != true } }.prefix(3)
    if top.isEmpty { return panel }
    body.addArrangedSubview(hairline())
    for pr in top {
        let tasks = pr.tasks ?? []
        let done = tasks.filter { $0.done == true }.count
        body.addArrangedSubview(hstack([
            tx(pr.name, size: 11.5, color: T.tx2),
            spacer(),
            tx("\(done)/\(tasks.count)", size: 10, color: T.tx3, mono: true)
        ], spacing: 6))
    }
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
