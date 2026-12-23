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
func cardShell(_ title: String, icon: String, customIcon: NSView? = nil,
               trailing: NSView? = nil,
               legend: MLegend? = nil,
               stretchBody: Bool = false) -> (PanelView, NSStackView) {
    let panel = PanelView()
    panel.dropShadow = true
    // 材质与玻璃：五套材质皮肤在卡片上自绘那一层（金属/砂砾/虹彩/铜线/金线），
    // 毛玻璃（g2）再多垫一层 NSVisualEffectView 做真模糊。
    // 其余皮肤 surface 是 .plain，等于什么都没加。
    panel.surface = T.surface
    panel.frosty = (T.skin == "g2")

    let headViews: [NSView] = [customIcon ?? IconChip(icon),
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
    // 跟网页版一样，卡里能直接加一条（网页那边是「一句话 + 日期 + 时间 + 加」）。
    // 这一行必须在「空状态」之前 —— 今天没行程的时候正是最想加一条的时候。
    let today = hub.dash?.today ?? ""
    body.addArrangedSubview(inputRow(placeholder: "加一条行程，如「取快递 18:30 菜鸟驿站」",
                                     action: "加") { text in
        Task { await hub.addEvent(text, date: today, time: nil) }
    })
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
    let trailing = tx("\(counts?.items ?? 0) 条 · 未完成 \(counts?.open ?? 0)",
                      size: 10.5, color: T.tx3, mono: true)
    let (panel, body) = cardShell("工作流水", icon: CardCatalog.icon("flowlog"), trailing: trailing)

    let months = hub.flow?.months ?? []
    let curMonth = hub.flow?.month ?? ""
    if months.isEmpty && (hub.flow?.days ?? []).isEmpty {
        body.addArrangedSubview(tx("还没导入流水", size: 11.5, color: T.tx3))
        return panel
    }

    // ① 月份筛选：九个月排不下，取当前月 + 往前三个月 + 往后一个
    var picks: [String] = []
    if let at = months.firstIndex(of: curMonth) {
        for i in max(0, at - 1)...min(months.count - 1, at + 2) { picks.append(months[i]) }
    } else {
        picks = Array(months.prefix(4))
    }
    let monthChips = MChips(items: picks.map { m in
        (m, String(m.suffix(2)) + "月")
    }, current: curMonth)
    monthChips.onPick = { k in Task { await hub.selectFlowMonth(k) } }
    body.addArrangedSubview(monthChips)

    // ② 分类筛选：全部 / 未完成 / 各项目（来自 kind == group 的那些行）
    let days = hub.flow?.days ?? []
    var byCat: [String: Int] = [:]
    for d in days {
        for it in d.items ?? [] where it.kind != "group" {
            byCat[it.cat ?? "其他", default: 0] += 1
        }
    }
    let open = counts?.open ?? 0
    // 「全部」自己数一遍（含行程），跟下面几颗分类胶囊加起来对得上 ——
    // 服务端 counts.items 只数任务不数行程，直接用它会出现
    // 「全部 11」但下面四个分类加起来 14 的自相矛盾（网页版也是自己数的）。
    let totalN = byCat.values.reduce(0, +)
    var catItems: [(String, String)] = [("all", "全部 \(totalN)"),
                                        ("open", "未完成 \(open)")]
    // 项目多的月份（8 个项目）全排会挤成两行，取前五
    for (k, v) in byCat.sorted(by: { $0.value > $1.value }).prefix(5) {
        catItems.append((k, "\(k) \(v)"))
    }
    let catPick = MChips(items: catItems, current: Hub.flowCat,
                         dots: Dictionary(uniqueKeysWithValues: catItems.dropFirst(2).map { ($0.0, Who.color($0.0)) }))
    catPick.onPick = { k in
        Hub.flowCat = k
        hub.rerender()
    }
    body.addArrangedSubview(catPick)

    // ③ 按天分组。**分组行也要画** —— 原来把 `kind == "group"` 整行滤掉了，
    //    再拿分类（cat）凑一行小标题，于是「墨狗」变成「— 其他」、红驼那层直接消失。
    //    网页版 `fwDayBlock()` 是「分组名 + 分类徽章」，这里照它来。
    //    行数有上限：476 高的卡塞不下整月，塞多了 NSStackView 会把最后一行压成 0 高。
    var shown = 0
    let budget = 16          // 总行数：日期头 + 分组行 + 条目一起数
    let wantCat = Hub.flowCat
    // 列表单独装一层、行距压到 1 —— 直接塞进 body 的话，卡里二十来个子视图
    // 每个都要吃一份 body 的 6pt 间距（二十行就是 120pt），胶囊两排和页脚
    // 全被挤成 0 高（2026-12-04 实测：顶部空白一片、底部页脚只剩半行）。
    var listRows: [NSView] = []
    for day in days.suffix(2).reversed() {
        guard shown + 1 < budget else { break }
        var items = day.items ?? []
        if wantCat == "open" { items = items.filter { $0.done == false } }
        else if wantCat != "all" { items = items.filter { ($0.cat ?? "") == wantCat } }
        if items.isEmpty { continue }
        // 「5 条」数的是事情，不数板块名（网页版 `tasks.length`）
        let n = items.filter { ($0.kind ?? "task") != "group" }.count
        listRows.append(groupHead(flowDayLabel(day.date), "\(n) 条"))
        shown += 1
        for it in items {
            guard shown < budget else { break }
            shown += 1
            let grp = (it.kind ?? "") == "group"
            let trip = (it.kind ?? "") == "trip"
            let done = it.done == true
            // 「未完成」才标黄（网页版 done === false 的条目是橙色）：
            // done == nil 那些只是记录，不是欠账，保持灰字。
            let late = it.done == false
            let lvl = it.level ?? 0
            // 板块行矮一点：它是标题不是一条事（网页版 `.fw-grp` 也压得更紧）
            let row = RowView(height: grp ? 17 : 18)
            var parts: [NSView] = []
            // level 2 = 板块下的子条目，缩一格（网页版 `padding-left:15+lv*14`）
            if lvl > 0 {
                let pad = NSView()
                pad.translatesAutoresizingMaskIntoConstraints = false
                pad.widthAnchor.constraint(equalToConstant: CGFloat(lvl) * 14).isActive = true
                parts.append(pad)
            }
            // 板块名 → 一道横杠（它是个标题，不该长成勾选框）；行程 → 小钟
            if grp { parts.append(flowDash()) }
            else if trip { parts.append(iconView("clock", size: 9.5, color: T.tx3)) }
            else {
                parts.append(iconView(done ? "checkmark.circle.fill" : "circle", size: 10.5,
                                      color: done ? T.ok : (late ? T.warn : T.tx3)))
            }
            // 文字：`==xxx==` 画成高亮（网页版 `<mark>`），别把等号原样露出来
            let tone: NSColor = grp ? T.tx2 : (done ? T.tx3 : (late ? T.warn : T.tx2))
            let label = tx("", size: 11, weight: grp ? .semibold : .regular, color: tone, lines: 1)
            label.attributedStringValue = flowAttr(it.text, size: 11,
                                                   weight: grp ? .semibold : .regular, color: tone)
            parts.append(label)
            // 分类徽章：只挂第一层板块行，且跟板块名不同才挂（「墨一」不用写两遍）
            if grp, lvl == 0, let c = it.cat, c != it.text { parts.append(flowChip(c)) }
            row.fill(parts, spacing: 6)
            if !grp { row.onClick = { Task { await hub.toggleFlow(it) } } }
            listRows.append(row)
        }
    }
    if listRows.isEmpty {
        body.addArrangedSubview(tx("这个筛选下没有条目", size: 11, color: T.tx3))
    } else {
        let list = vstack(listRows, spacing: 1)
        // 竖栈默认 .leading，行自己不会变宽 —— 一条一条绑到栈宽上
        for r in listRows { r.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        body.addArrangedSubview(list)
    }

    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("\(days.count) 天 · \(counts?.items ?? 0) 条 · \(counts?.trips ?? 0) 行程",
                                    right: "展开整月 \(days.count) 天"))
    return panel
}

/// `2026-12-04` → `12-04 周五`
private func flowDayLabel(_ date: String) -> String {
    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
    guard let d = df.date(from: date) else { return date }
    df.dateFormat = "MM-dd"
    let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    let w = Calendar.current.component(.weekday, from: d)
    return df.string(from: d) + " " + names[(w - 1) % 7]
}

/// 板块行前面那道横杠（网页版 `.fw-gdot`）—— 板块名是标题，不该长成一个勾选框。
@MainActor
private func flowDash() -> NSView {
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.widthAnchor.constraint(equalToConstant: 13).isActive = true
    box.heightAnchor.constraint(equalToConstant: 13).isActive = true
    let bar = NSView()
    bar.wantsLayer = true
    bar.translatesAutoresizingMaskIntoConstraints = false
    bar.layer?.backgroundColor = T.tx3.withAlphaComponent(0.7).cgColor
    bar.layer?.cornerRadius = 1
    box.addSubview(bar)
    NSLayoutConstraint.activate([
        bar.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 1),
        bar.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -1),
        bar.heightAnchor.constraint(equalToConstant: 2),
        bar.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}

/// 分类徽章（网页版 `.fw-cat`）：细描边小片，跟在板块名后面。
@MainActor
private func flowChip(_ s: String) -> NSView {
    let box = NSView()
    box.wantsLayer = true
    box.translatesAutoresizingMaskIntoConstraints = false
    box.layer?.cornerRadius = 5
    box.layer?.borderWidth = 1
    box.layer?.borderColor = T.line.cgColor
    let l = tx(s, size: 9, color: T.tx3)
    l.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(l)
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 4),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        box.heightAnchor.constraint(equalToConstant: 15),
    ])
    return box
}

/// `==xxx==` → 高亮。网页版 `fwText()` 把它换成 `<mark>`（暖底暖字）；
/// 原生原来把两个等号原样画出来，截图里那条「==给go姐发工资」看着像乱码。
/// 手写底稿里一半的 `==` 没写收尾 —— 从 `==` 高亮到行尾，总比露出等号好。
@MainActor
private func flowAttr(_ s: String, size: CGFloat, weight: NSFont.Weight,
                      color: NSColor) -> NSAttributedString {
    let f = T.font(size, weight)
    let plain: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
    let hot: [NSAttributedString.Key: Any] = [.font: f,
                                              .foregroundColor: T.warn,
                                              .backgroundColor: T.warn.withAlphaComponent(0.15)]
    let out = NSMutableAttributedString()
    var rest = s[s.startIndex...]
    while let r = rest.range(of: "==") {
        out.append(NSAttributedString(string: String(rest[..<r.lowerBound]), attributes: plain))
        let tail = rest[r.upperBound...]
        if let e = tail.range(of: "==") {
            out.append(NSAttributedString(string: String(tail[..<e.lowerBound]), attributes: hot))
            rest = tail[e.upperBound...]
        } else {
            out.append(NSAttributedString(string: String(tail), attributes: hot))
            return out
        }
    }
    out.append(NSAttributedString(string: String(rest), attributes: plain))
    return out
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
    //
    // 2026-12-04 对照网页版 448×488 补齐的四组构件（用户圈出来的就是这四处）：
    //   ① 卡头两颗按钮：配置面 / 导入数据（原来只有一个数字串）
    //   ② 筛选条两行：全部 / 进行中 / 各家客户端（原来只有客户端，还装不下）
    //   ③ 视图分段：表格 / 流水 / 谁在干活 / 任务清单（原来只有后三档中的三档文字）
    //   ④ 底栏：＋记一笔 / 连接 Agent / 全部 N 条（原来根本没有底栏）
    let wl = hub.dash?.worklog
    let all = wl?.host ?? []
    let clients = wl?.clients ?? []
    let m = hub.overview?.machine
    let running = all.filter { $0.status == "run" }.count

    // 卡头：磁盘 / 内存两颗小胶囊 + 条数 + 在跑 + 两颗按钮，顺序照网页版
    // （`.hwcap` 在 `.r` 里排最前）。2026-12-05 摆动因：这两颗原来占着正文
    // 一整行，把「筛选条」和「视图分段」挤成上下两行 —— 网页版是一行。
    func capPill(_ k: String, _ v: String) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = T.card2.cgColor
        box.layer?.cornerRadius = 6
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = T.line.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        let row = hstack([tx(k, size: 9, color: T.text3),
                          tx(v, size: 9.5, weight: .medium, color: T.text2, mono: true)],
                         spacing: 3)
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            box.heightAnchor.constraint(equalToConstant: 18),
        ])
        return box
    }
    var trail: [NSView] = []
    if let d = m?.disk?.diskPct { trail.append(capPill("磁盘", String(format: "%.0f%%", d))) }
    if let p = m?.mem?.memPct { trail.append(capPill("内存", String(format: "%.0f%%", p))) }
    trail.append(tx("\(all.count) 条", size: 10, color: T.text3, mono: true))
    if running > 0 {
        trail.append(hstack([dotView(T.ok, size: 5),
                             tx("\(running) 个在跑", size: 10, color: T.ok, mono: true)],
                            spacing: 3))
    }
    trail.append(headButton("配置面", symbol: "slider.horizontal.3") {
        AgentToolsWindow.shared.show(.config)
    })
    trail.append(headButton("导入数据", symbol: "square.and.arrow.down") {
        AgentToolsWindow.shared.show(.imp)
    })
    // stretchBody：卡里有富余高度时给正文（多出来的都归列表，行距摊开）。
    // 不开的话 body 只到内容高，底部会空出一整块 —— 卡片被拉宽拉高后特别明显。
    let (panel, body) = cardShell("Agent 监控", icon: CardCatalog.icon("hostwork"),
                                  trailing: hstack(trail, spacing: 6),
                                  stretchBody: true)

    guard !all.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到会话流水（worklog.host 空着）"))
        return panel
    }

    /// `2026-12-03 23:26:46` → `23:26:46`
    func clock(_ s: String?) -> String {
        guard let s, s.count >= 8 else { return "" }
        return String(s.suffix(8))
    }
    /// `2026-12-03 23:26:46` → `23:26`（表格档只到分）
    func clockMin(_ s: String?) -> String {
        guard let s, s.count >= 16 else { return "—" }
        return String(s.dropFirst(11).prefix(5))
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
    /// 网页版 `WL_ST`：ok 不画徽章，其余四种各一颗
    func statusBadge(_ s: String?) -> String {
        switch s {
        case "run":  return "进行中"
        case "fail": return "失败"
        case "warn": return "注意"
        case "skip": return "跳过"
        default:     return ""
        }
    }
    /// 老数据 client 可能是空的，网页版一律算「手记」
    func owner(_ h: DashWorklog.Host) -> String {
        (h.client?.isEmpty == false) ? h.client! : "手记"
    }
    func filtered(_ f: String) -> [DashWorklog.Host] {
        switch f {
        case "all":   return all
        case "__run": return all.filter { $0.status == "run" }
        default:
            let nm = f.hasPrefix("c:") ? String(f.dropFirst(2)) : f
            return all.filter { owner($0) == nm }
        }
    }
    func modelName(_ h: DashWorklog.Host) -> String {
        (h.sources ?? []).first(where: { $0.kind == "ai" })?.name ?? ""
    }

    // ② 筛选条：两把筛子合成一排 —— 全部 / 进行中 / 各家客户端。
    // 「进行中」排在最前（网页版也是），因为「还在干」才是这张卡要回答的问题。
    var chipItems: [(String, String)] = [("all", "全部 \(all.count)")]
    var chipDots: [String: NSColor] = [:]
    if running > 0 {
        chipItems.append(("__run", "进行中 \(running)"))
        chipDots["__run"] = T.ok
    }
    var seen: [String] = []
    for c in clients {
        let nm = (c.name?.isEmpty == false) ? c.name! : "手记"
        guard !seen.contains(nm) else { continue }
        seen.append(nm)
        chipItems.append(("c:" + nm, "\(nm) \(c.n ?? 0)"))
        chipDots["c:" + nm] = Who.color(nm)
    }
    let chips = ChipFlow(chipItems, current: Hub.hwFilter, dots: chipDots)
    chips.onPick = { k in
        // 选中的档位在数据里没了（比如那家客户端这一轮清零了）就退回「全部」，
        // 否则会停在一张空列表上，看着像卡坏了。
        Hub.hwFilter = k
        hub.rerender()
    }

    // ③ 筛选条 + 视图分段：网页版 `.wl-bar` 是**同一行**（左边胶囊、右边分段），
    //    原生以前拆成两行（上面还夹着磁盘/内存），占掉一行半高度。
    //    分段补成网页版的五档，并且带文字 —— 只有图标时认不出「合表」是什么。
    let seg = IconSeg([("table", "tablecells", "表格", "表格：按列对齐看谁干的、花了多久"),
                       ("flow", "list.bullet", "流水", "流水：按时间一条条读"),
                       ("who", "person.2", "谁在干活", "谁在干活：客户端 → 模型"),
                       ("tasks", "checklist", "任务清单", "任务清单：各 agent 名下的任务"),
                       ("smart", "tablecells.badge.ellipsis", "合表",
                        "合表：四档数据并成一张宽表，一列一个维度")],
                      current: Hub.hwView, labels: true)
    seg.onPick = { k in
        Hub.hwView = k
        hub.rerender()
    }
    body.addArrangedSubview(SplitBar(left: chips, right: seg))

    // ④ 表头（网页版 `#whHead`）：时间 / 任务 / 执行者 / 项目 token。
    //    只在表格档出现；列宽跟 AgentLogView 里那份常量同源，否则字会错列。
    let head = AgentHeadView(cols: AgentHeadView.tableCols)
    head.isHidden = Hub.hwView != "table"
    body.addArrangedSubview(head)

    // ⑤ 列表：四档视图共用一块自绘视图（AgentLogView），切档只换行
    let log = AgentLogView()

    /// token 跟网页版 `whTok` 一个口径：万 / 亿，不用 M / k
    func tokText(_ v: Double) -> String {
        if v <= 0 { return "—" }
        if v >= 1e8 { return String(format: "%.1f 亿", v / 1e8) }
        if v >= 1e4 { return String(format: v >= 1e6 ? "%.0f 万" : "%.1f 万", v / 1e4) }
        return String(format: "%.0f", v)
    }
    /// 项目名：`2026_11_20_01-49-36` 这种纯目录戳剥掉后不剩东西就不写
    func projName(_ h: DashWorklog.Host) -> String {
        var p = (h.project ?? "").trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty, p != "—", p != owner(h) else { return "" }
        p = p.replacingOccurrences(of: #"\d{4}[-_]\d{1,2}[-_]\d{1,2}(?:[-_ T]\d{1,2}[-:]\d{2}(?:[-:]\d{2})?)?"#,
                                   with: "", options: .regularExpression)
        p = p.trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
        return p.count > 1 ? p : ""
    }
    /// 进行中那条的进度：已跑 / 同客户端近几轮的 3/4 分位。
    /// 网页版 `wlRunBar` 就是这么算的（没有可比记录时画不定长条）。
    func runBase(_ h: DashWorklog.Host) -> Double? {
        let c = owner(h)
        let secs = all.filter { owner($0) == c && $0.status != "run" }
            .compactMap { $0.secs }.filter { $0 > 0 }.sorted()
        guard secs.count >= 3 else { return nil }
        return secs[Int(Double(secs.count - 1) * 0.75)]
    }
    func runProgress(_ h: DashWorklog.Host) -> Double? {
        guard h.status == "run" else { return nil }
        let el = (h.t0 ?? 0) > 0
            ? max(0, Date().timeIntervalSince1970 - (h.t0 ?? 0) / 1000)
            : (h.secs ?? 0)
        guard let base = runBase(h), base > 0, el > 0 else { return -1 }  // -1 = 不定长
        return min(0.97, max(0.06, el / base))
    }

    /// 「今天 / 昨天 / 12-03」——网页版列表的日分组带就是这么三种写法
    func dayName(_ d: String) -> String {
        guard d.count >= 10 else { return "" }
        let today = String((hub.dash?.today ?? "").prefix(10))
        if !today.isEmpty, d == today { return "今天" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        if let t = f.date(from: today), let y = Calendar.current.date(byAdding: .day, value: -1, to: t) {
            if f.string(from: y) == d { return "昨天" }
        }
        return String(d.dropFirst(5))
    }

    func tableRows(_ f: String, limit: Int) -> [AgentLogView.Row] {
        let list = filtered(f).sorted { a, b in
            let ra = a.status == "run", rb = b.status == "run"
            if ra != rb { return ra }
            return (a.start ?? "") > (b.start ?? "")
        }
        var out: [AgentLogView.Row] = []
        var lastDay = ""
        for h in list {
            if out.filter({ $0.dayLabel.isEmpty }).count >= limit { break }
            let day = String((h.start ?? "").prefix(10))
            if day != lastDay {
                lastDay = day
                out.append(AgentLogView.Row(time: "", dur: "", tone: nil, title: "",
                                            sub: "", who: "", dayLabel: dayName(day)))
            }
            var sub: [String] = []
            if let det = h.detail, !det.isEmpty, det != h.task { sub.append(det) }
            let c = owner(h)
            let md = modelName(h)
            let tk = h.tokens?.total ?? 0
            out.append(AgentLogView.Row(time: clockMin(h.start), dur: dur(h),
                                    tone: statusTone(h.status),
                                    badge: statusBadge(h.status),
                                    title: h.task ?? h.detail ?? "—",
                                    sub: sub.joined(separator: " · "),
                                    who: c,
                                    whoTint: Who.color(c),
                                    whoBadge: Who.initials(c),
                                    model: Who.shortModel(md),
                                    modelTint: md.isEmpty ? nil : Who.color(md),
                                    proj: projName(h),
                                    tok: tokText(tk),
                                    progress: runProgress(h)))
        }
        return out
    }


    /// 流水档：一行一条，时刻到秒、不再分组（网页版这档就是一条时间轴）
    func flowRows(_ f: String, limit: Int) -> [AgentLogView.Row] {
        let list = filtered(f).sorted { ($0.start ?? "") > ($1.start ?? "") }
        return list.prefix(limit).map { h in
            var sub: [String] = [owner(h)]
            if let det = h.detail, !det.isEmpty, det != h.task { sub.append(det) }
            return AgentLogView.Row(time: clock(h.start), dur: dur(h),
                                    tone: statusTone(h.status),
                                    badge: statusBadge(h.status),
                                    title: h.task ?? h.detail ?? "—",
                                    sub: sub.joined(separator: " · "), who: "")
        }
    }

    func whoRows() -> [AgentLogView.Row] {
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
            let nm = (c.name?.isEmpty == false) ? c.name! : "手记"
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

    func taskRows() -> [AgentLogView.Row] {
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

    /// 合表（网页版第五档 `smart`）：把四档的字段摊成一张宽表。
    /// 网页版那一档能选列 / 拖列头 / 排序；原生先给一套固定列 —— 一列一个维度，
    /// 眼过一遍就是「谁、什么时候、干了啥、花了多少」。
    func smartRows(_ f: String, limit: Int) -> [[String]] {
        let list = filtered(f).sorted { ($0.start ?? "") > ($1.start ?? "") }
        return list.prefix(limit).map { h in
            let tk = h.tokens?.total ?? 0
            return [clockMin(h.start), statusBadge(h.status), h.task ?? h.detail ?? "—",
                    owner(h), Who.shortModel(modelName(h)),
                    tk > 0 ? tokText(tk) : "—", dur(h)]
        }
    }
    let smartView = SimpleTable(cols: [("时间", 54, false), ("状态", 50, false),
                                       ("任务", 0, false), ("客户端", 86, false),
                                       ("模型", 62, false), ("token", 68, true),
                                       ("耗时", 54, true)])

    func paint() {
        switch Hub.hwView {
        case "flow":
            log.rowH = 34
            log.rows = flowRows(Hub.hwFilter, limit: 8)
        case "who":
            log.rowH = 40
            log.rows = whoRows()
        case "tasks":
            log.rowH = 40
            log.rows = taskRows()
        case "smart":
            smartView.rows = smartRows(Hub.hwFilter, limit: 20)
            smartView.isHidden = false
            log.isHidden = true
            return
        default:
            log.rowH = 40
            log.tableMode = true
            log.rows = tableRows(Hub.hwFilter, limit: Hub.hwAdd ? 6 : 8)
        }
        smartView.isHidden = true
        log.isHidden = false
        log.tableMode = Hub.hwView == "table"
        head.isHidden = Hub.hwView != "table"
        log.empty = Hub.hwFilter == "__run"
            ? "现在没有在跑的任务"
            : (Hub.hwFilter == "all" ? "这两天电脑上没别的活"
                                     : "这个客户端这两天没记录")
        log.invalidateIntrinsicContentSize()
        log.needsDisplay = true
    }

    body.addArrangedSubview(smartView)
    smartView.isHidden = Hub.hwView != "smart"
    if Hub.hwView == "smart" { log.isHidden = true }
    smartView.setContentHuggingPriority(.init(1), for: .vertical)
    body.addArrangedSubview(log)
    log.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    smartView.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    // 纵向 hugging 给最低：卡里多出来的高度全给列表（行距摊开），
    // 不然会全压在底栏上面那块空白里。
    // 压缩阻力也给最低：卡矮了的时候先压列表（行距自己会收），
    // 别去压上面的筛选条 / 表头 —— 那些一压就是「胶囊只剩半截」。
    log.setContentHuggingPriority(.init(1), for: .vertical)
    log.setContentCompressionResistancePriority(.init(120), for: .vertical)
    paint()

    // ⑤ 补记：点「＋记一笔」就地长出一行输入（网页版是同样一件事的表单）
    if Hub.hwAdd {
        body.addArrangedSubview(inputRow(placeholder: "做完了什么，如「把 12 月工资条写好」",
                                         action: "记下") { text in
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            Task {
                try? await hub.api.post("/api/worklog", json: [
                    "task": t, "status": "ok", "kind": "code",
                    "client": "手记", "who": "",
                ])
                Hub.hwAdd = false
                hub.rerender()
                await hub.refresh()
            }
        })
    }

    // ⑥ 底栏
    body.addArrangedSubview(hairline())
    let addBtn = linkButton(Hub.hwAdd ? "收起" : "＋ 记一笔") {
        Hub.hwAdd.toggle()
        hub.rerender()
    }
    let connBtn = linkButton("连接 Agent") { AgentToolsWindow.shared.show(.connect) }
    let moreBtn = linkButton("展开全部 \(all.count) 条", color: T.text3, pill: false) {
        AgentToolsWindow.shared.show(.log)
    }
    body.addArrangedSubview(hstack([addBtn, connBtn, spacer(), moreBtn], spacing: 12))
    return panel
}

/// 表格档的四列宽度（网页版 `WHT_COLS`：时间 52 / 任务 grow / 执行者 108 / 项目 token 74）。
/// 表头和行都从这里取 —— 各写一遍就会像之前那样「表头写得下、行里挤掉了」。
enum AgentCols {
    static let time: CGFloat = 52
    static let who: CGFloat = 108
    static let tok: CGFloat = 74
    static let gap: CGFloat = 8
    static var lead: CGFloat { time + 6 }
}

/// 表头（网页版 `#whHead`）：一条浅灰带子 + 四个列名，右两列右对齐。
/// 用户圈的就是这一块 —— 原生原来没有表头，右边那两列的字认得出来但不知道是什么。
final class AgentHeadView: NSView {
    static let tableCols: [(String, Bool)] = [("时间", false), ("任务", false),
                                              ("执行者", true), ("项目 token", true)]
    private let cols: [(String, Bool)]
    init(cols: [(String, Bool)]) {
        self.cols = cols
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 20)
    }
    override func draw(_ dirtyRect: NSRect) {
        T.card2.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        let attr: [NSAttributedString.Key: Any] = [.font: T.font(9), .foregroundColor: T.text3]
        let tokL = bounds.width - AgentCols.tok
        let whoR = tokL - AgentCols.gap
        let whoL = whoR - AgentCols.who
        for (i, c) in cols.enumerated() {
            let s = c.0 as NSString
            let w = s.size(withAttributes: attr).width
            let x: CGFloat
            switch i {
            case 0: x = 2
            case 1: x = AgentCols.lead
            case 2: x = c.1 ? whoR - w : whoL
            default: x = bounds.width - w
            }
            s.draw(at: NSPoint(x: x, y: 6), withAttributes: attr)
        }
    }
}

/// 合表那一档：固定列的宽表（表头 + 行，一列一个维度）。
/// 网页版那一档能选列 / 拖列头 / 排序，原生先给一套「够用且认得出」的列 ——
/// 想做花活再往上加，别一上来就是半个表格控件。
final class SimpleTable: NSView {
    /// (列名, 宽度, 是否右对齐)；宽度 0 = 吃剩余宽度
    private let cols: [(String, CGFloat, Bool)]
    var rows: [[String]] = []
    var rowH: CGFloat = 30

    init(cols: [(String, CGFloat, Bool)]) {
        self.cols = cols
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric,
               height: 22 + CGFloat(max(rows.count, 1)) * rowH)
    }
    /// 每列的 (x, 宽)
    private func layout(_ w: CGFloat) -> [(CGFloat, CGFloat)] {
        let fixed = cols.reduce(0) { $0 + $1.1 }
        let growN = cols.filter { $0.1 == 0 }.count
        let spare = max(0, w - fixed) / CGFloat(max(1, growN))
        var x: CGFloat = 0
        return cols.map { c in
            let cw = c.1 == 0 ? spare : c.1
            defer { x += cw }
            return (x, cw)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        right.lineBreakMode = .byTruncatingTail
        let left = NSMutableParagraphStyle()
        left.lineBreakMode = .byTruncatingTail
        let headAttr: [NSAttributedString.Key: Any] = [.font: T.font(9), .foregroundColor: T.text3]
        let cellAttr: [NSAttributedString.Key: Any] = [.font: T.font(10.5),
                                                       .foregroundColor: T.text2,
                                                       .paragraphStyle: left]
        let numAttr: [NSAttributedString.Key: Any] = [.font: T.mono(10),
                                                      .foregroundColor: T.text2,
                                                      .paragraphStyle: right]
        let geo = layout(bounds.width)
        // 表头条
        T.card2.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width, height: 20),
                     xRadius: 5, yRadius: 5).fill()
        for (i, c) in cols.enumerated() {
            let (x, w) = geo[i]
            let attr = c.2 ? headAttr.merging([.paragraphStyle: right]) { a, _ in a } : headAttr
            (c.0 as NSString).draw(in: NSRect(x: x + 4, y: 6, width: w - 8, height: 12),
                                   withAttributes: attr)
        }
        for (r, row) in rows.enumerated() {
            let y = 22 + CGFloat(r) * rowH
            // 卡矮时宁可少画一行，也别画半行（被下边界切一半最难看）
            if y + rowH > bounds.height + 0.5 { break }
            for (i, cell) in row.enumerated() where i < cols.count {
                let (x, w) = geo[i]
                (cell as NSString).draw(in: NSRect(x: x + 4, y: y + 6, width: w - 8, height: 15),
                                        withAttributes: cols[i].2 ? numAttr : cellAttr)
            }
            T.lineSoft.withAlphaComponent(0.6).setFill()
            NSRect(x: 0, y: y + rowH - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }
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
        /// 行首那颗状态徽章（网页版 `<span class="wl-st run">进行中</span>`）：
        /// 原生原来只有一颗 6pt 圆点 —— 红点绿点分不出来，也读不出是「进行中」还是「失败」。
        var badge: String = ""
        var title: String
        var sub: String
        var who: String
        /// 客户端那一列的身份色（`Who`）。有值就画一颗小点，并且名字染成同色系 ——
        /// 原来整张卡只有一个强调色，四行 WorkBuddy 看着一模一样，得逐行读字。
        var whoTint: NSColor? = nil
        /// 标题本身就是「谁」的时候（谁在干活那一档）用它上色。
        var titleTint: NSColor? = nil
        /// 执行者徽标上的字（`Who.initials`）：WB / TR / 手 / pk。
        /// 网页版每一行前面都有一枚方块头像，原生原来只有一颗 6pt 圆点 ——
        /// 「模型和 agent 按原来的方式标颜色和 logo」指的就是这一块。
        var whoBadge: String = ""
        /// 模型短名（`Who.shortModel`）+ 它的色。表格档挂在执行者下面（网页版
        /// `whWhoRows` 就是客户端在上、模型在下），其余档挂在副标前面。
        var model: String = ""
        var modelTint: NSColor? = nil
        /// 第四列：项目名（上行）+ token（下行），只有表格档画。
        var proj: String = ""
        var tok: String = ""
        /// 进行中那行的进度（0…1，-1 = 还没有可比记录，画不定长条），
        /// 对应网页版 `wlRunBar`：条子铺在任务列下面。
        var progress: Double? = nil
        /// 日分组带（网页版 `今天 / 昨天 / MM-DD`）：非空时这一条不画行，只画一条带子。
        /// 没有它，跨过零点的那几行（23:38 那种）看着跟今天的一个样。
        var dayLabel: String = ""
    }
    var rows: [Row] = []
    var rowH: CGFloat = 40
    var empty = ""
    /// 表格档：右端多出「执行者 / 项目 token」两列，列宽跟表头对齐
    var tableMode = false

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        let heads = rows.filter { !$0.dayLabel.isEmpty }.count
        // 日分组带按 22pt 算（跟 draw 里那个 dayH 同一个数）
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: rows.isEmpty ? 30
                        : CGFloat(rows.count - heads) * rowH + CGFloat(heads) * 22)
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
        // 行距跟着可用高度走：卡片被拉高时把行摊开，而不是底下空一块
        // （网页版 448×488 里一行本来就有 54pt 上下，原生 40 是「能塞几行」的下限）。
        // 上限 72：只剩一两行时（比如筛到只有 1 条的客户端），按高度均分会把
        // 那一行拉到几百点高，看着像卡坏了。
        // 日分组带占固定 20pt，先从可分配高度里扣掉，再摊给各行。
        let dayH: CGFloat = 22
        let normals = rows.filter { $0.dayLabel.isEmpty }.count
        let headN = rows.count - normals
        // 进行中那行要额外一截：底下那条进度条得有自己的位置，
        // 否则会横穿副标文字（看着像给那行划了下划线）。
        let runN = rows.filter { $0.progress != nil }.count
        let extra: CGFloat = 11
        // 下限放到 28 而不是 rowH：卡被压矮时宁可把行收紧，也不要把最后一行
        // 和它的日分组带挤出边界（用户看到的「昨天只剩半个字」就是这么来的）。
        let avail = bounds.height - CGFloat(headN) * dayH - CGFloat(runN) * extra
        let pitch = normals <= 0 ? rowH
            : (normals == 1 ? min(rowH, max(28, avail))
               : min(72, max(28, avail / CGFloat(normals))))
        // 第四列/第三列的右边界：表格档才留出 token 列
        let tokR = bounds.width
        let tokL = tableMode ? tokR - AgentCols.tok : tokR
        let whoR = tableMode ? tokL - AgentCols.gap : bounds.width
        let rightPara = NSMutableParagraphStyle()
        rightPara.alignment = .right
        rightPara.lineBreakMode = .byTruncatingTail
        let tkAttr: [NSAttributedString.Key: Any] = [.font: T.mono(10),
                                                     .foregroundColor: T.text3]
        var y: CGFloat = 0
        for r in rows {
            let rh = pitch + (r.progress != nil ? extra : 0)
            // 日分组带：「今天 / 昨天 / MM-DD」+ 一条淡线，占 22pt
            if !r.dayLabel.isEmpty {
                (r.dayLabel as NSString).draw(at: NSPoint(x: 0, y: y + 3), withAttributes: [
                    .font: T.font(9, .medium), .foregroundColor: T.text3])
                let lw = (r.dayLabel as NSString).size(withAttributes: [
                    .font: T.font(9, .medium)]).width
                T.lineSoft.withAlphaComponent(0.75).setFill()
                NSRect(x: lw + 8, y: y + 9, width: max(0, bounds.width - lw - 8), height: 0.5).fill()
                y += dayH
                continue
            }
            // 进行中那行整条淡绿底（网页版 `wlRunTint`）：一眼看出「还在干」
            if !r.badge.isEmpty, let tone = r.tone {
                tone.withAlphaComponent(0.06).setFill()
                NSRect(x: 0, y: y, width: bounds.width, height: pitch - 0.5).fill()
            }
            (r.time as NSString).draw(at: NSPoint(x: 0, y: y + 4), withAttributes: timeAttr)
            (r.dur as NSString).draw(at: NSPoint(x: 0, y: y + 21), withAttributes: durAttr)

            var x: CGFloat = 58
            if r.badge.isEmpty, let tone = r.tone {
                // 没有徽章的状态（谁在干活 / 任务清单那两档）还是那颗小圆点
                tone.setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: y + 9, width: 6, height: 6)).fill()
                x += 11
            }
            if !r.badge.isEmpty {
                let tint = r.tone ?? T.text3
                let f = T.font(9, .semibold)
                let txt = r.badge as NSString
                let tw = txt.size(withAttributes: [.font: f]).width
                let pw = ceil(tw) + 16
                let pill = NSRect(x: x, y: y + 5, width: pw, height: 14)
                tint.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect: pill, xRadius: 7, yRadius: 7).fill()
                tint.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 5, y: y + 10, width: 4, height: 4)).fill()
                txt.draw(at: NSPoint(x: x + 12, y: y + 6),
                         withAttributes: [.font: f, .foregroundColor: tint])
                x += pw + 6
            }
            // 执行者：徽标方块 + 名字。方块用身份色 14% 底 + 28% 描边，
            // 字用同色 —— 一眼能分出 WorkBuddy（绿 WB）/ TRAE（墨 TR）/ 手记（暖 手）。
            let ws = r.who as NSString
            var wAttr = whoAttr
            if r.whoTint != nil { wAttr[.foregroundColor] = Who.text(r.who) }
            let ww = ws.size(withAttributes: wAttr).width
            var whoLead: CGFloat = 0
            if ww > 0 {
                if let tint = r.whoTint {
                    let bs: CGFloat = 14
                    let bx = whoR - ww - bs - 5
                    let box = NSRect(x: bx, y: y + 3, width: bs, height: bs)
                    let p = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
                    tint.withAlphaComponent(0.14).setFill()
                    p.fill()
                    tint.withAlphaComponent(0.30).setStroke()
                    p.lineWidth = 0.75
                    p.stroke()
                    let badge = (r.whoBadge.isEmpty ? "?" : r.whoBadge) as NSString
                    let bAttr: [NSAttributedString.Key: Any] = [
                        .font: T.mono(r.whoBadge.count > 1 ? 7.5 : 8.5, .semibold),
                        .foregroundColor: Who.text(r.who)
                    ]
                    let bsz = badge.size(withAttributes: bAttr)
                    badge.draw(at: NSPoint(x: box.midX - bsz.width / 2,
                                           y: box.midY - bsz.height / 2), withAttributes: bAttr)
                    whoLead = bs + 5
                }
                ws.draw(at: NSPoint(x: whoR - ww, y: y + 4), withAttributes: wAttr)
            }
            // 模型徽标：表格档像网页版那样挂在执行者名字下面（同一列里上下两行），
            // 其余档还是挂在副标前面 —— 那几档本来就没有执行者列。
            var sx = x
            var modelChip: (String, NSColor, NSSize)?
            if !r.model.isEmpty, tableMode {
                let m = r.model as NSString
                let tint = r.modelTint ?? T.tx3
                let mAttr2: [NSAttributedString.Key: Any] = [
                    .font: T.mono(9, .semibold), .foregroundColor: tint
                ]
                modelChip = (r.model, tint, m.size(withAttributes: mAttr2))
            } else if !r.model.isEmpty {
                let m = r.model as NSString
                let tint = r.modelTint ?? T.tx3
                let mAttr2: [NSAttributedString.Key: Any] = [
                    .font: T.mono(9, .semibold), .foregroundColor: tint
                ]
                let mw = m.size(withAttributes: mAttr2).width
                let chip = NSRect(x: sx, y: y + 22, width: mw + 6, height: 12)
                tint.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: chip, xRadius: 3, yRadius: 3).fill()
                m.draw(at: NSPoint(x: chip.minX + 3, y: chip.minY + 0.5), withAttributes: mAttr2)
                sx += mw + 11
            }
            if let mc = modelChip {
                // 竖排：徽标 + 短名，右对齐到执行者列右缘，接在客户端名字下面
                let bw: CGFloat = 12
                let chipW = bw + 3 + mc.2.width + 5
                let cx = whoR - chipW
                let box = NSRect(x: cx, y: y + 19, width: bw, height: 12)
                let p = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
                mc.1.withAlphaComponent(0.16).setFill()
                p.fill()
                let s = "AI" as NSString
                let sAttr: [NSAttributedString.Key: Any] = [.font: T.mono(6.5, .semibold),
                                                            .foregroundColor: mc.1]
                s.draw(at: NSPoint(x: box.midX - s.size(withAttributes: sAttr).width / 2,
                                   y: box.minY + 2), withAttributes: sAttr)
                (mc.0 as NSString).draw(in: NSRect(x: box.maxX + 3, y: y + 20,
                                                   width: mc.2.width + 2, height: 12),
                                        withAttributes: [.font: T.mono(9, .semibold),
                                                         .foregroundColor: mc.1,
                                                         .paragraphStyle: para])
            }
            let maxW = max(20, whoR - x - ww - whoLead - 10)
            (r.title as NSString).draw(in: NSRect(x: x, y: y + 3, width: maxW, height: 15),
                withAttributes: [.font: T.font(12),
                                 .foregroundColor: r.titleTint ?? T.text,
                                 .paragraphStyle: para])
            if !r.sub.isEmpty {
                (r.sub as NSString).draw(in: NSRect(x: sx, y: y + 21, width: max(10, whoR - sx - 6),
                                                    height: 13),
                    withAttributes: [.font: T.font(9.5), .foregroundColor: T.text3,
                                     .paragraphStyle: para])
            }
            // 进行中进度条（网页版 `wlRunBar`）：只有进行中那行有，铺在任务列底下
            if let p = r.progress {
                let barW = max(40, whoR - AgentCols.lead)
                let bar = NSRect(x: AgentCols.lead, y: y + rh - 8, width: barW, height: 2.5)
                let tone = r.tone ?? T.ok
                tone.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
                if p > 0 {
                    let fill = NSRect(x: bar.minX, y: bar.minY,
                                      width: max(4, barW * CGFloat(p)), height: 2.5)
                    tone.withAlphaComponent(0.8).setFill()
                    NSBezierPath(roundedRect: fill, xRadius: 1.25, yRadius: 1.25).fill()
                } else {
                    // 不定长：画三分之一的一小段，表示「还不知道多久」
                    let fill = NSRect(x: bar.minX, y: bar.minY,
                                      width: max(4, barW * 0.33), height: 2.5)
                    tone.withAlphaComponent(0.45).setFill()
                    NSBezierPath(roundedRect: fill, xRadius: 1.25, yRadius: 1.25).fill()
                }
            }
            // 第四列：项目（上）+ token（下），整列右对齐
            if tableMode, !r.tok.isEmpty || !r.proj.isEmpty {
                if !r.proj.isEmpty {
                    (r.proj as NSString).draw(in: NSRect(x: tokL, y: y + 4,
                                                         width: AgentCols.tok, height: 12),
                                              withAttributes: [
                                                .font: T.font(9, .semibold),
                                                .foregroundColor: T.text2,
                                                .paragraphStyle: rightPara])
                }
                let ts = r.tok == "—" ? "—" : r.tok + " token"
                let tw2 = (ts as NSString).size(withAttributes: tkAttr).width
                (ts as NSString).draw(at: NSPoint(x: bounds.width - tw2, y: y + 21),
                                      withAttributes: tkAttr)
            }
            T.lineSoft.withAlphaComponent(0.6).setFill()
            NSRect(x: 0, y: y + rh - 0.5, width: bounds.width, height: 0.5).fill()
            y += rh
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
    let wl = hub.dash?.worklog
    let all = wl?.items ?? []
    let total = wl?.total ?? all.count
    // 卡头右边跟网页版一样写「03:04 更新」（原来写日期，同一行里看不出新旧）
    let atRaw = wl?.at.map { String($0.dropFirst(11).prefix(5)) } ?? ""
    let (panel, body) = cardShell("中台在做的事", icon: CardCatalog.icon("pocketwork"),
                                  trailing: tx(atRaw.isEmpty ? "" : "\(atRaw) 更新",
                                               size: 10, color: T.tx3, mono: true))

    // ① tab：任务 / 口袋脚本（网页版 `#pkTab`）。两个档的数据源不是一个接口：
    //    任务 = worklog.items（各插件现算的账）；脚本 = pocket.jsonl 按脚本归的堆。
    body.addArrangedSubview(pickRow([("task", "任务"), ("script", "口袋脚本")],
                                    current: Hub.pkTab) { hub.pickPK("tab", $0) })

    if Hub.pkTab == "script" { return pockScriptBody(hub, panel, body) }

    guard !all.isEmpty else {
        body.addArrangedSubview(tx("还没有流水 —— 中台没记到活", size: 11.5, color: T.tx3))
        return panel
    }

    // ② 插件筛：名单来自 `worklog.plugins`（后端读 plugins.json 现生成）。
    //    网页版把 11 个全列出来横滚；418 宽放不下，只列「出过活」的前四个，
    //    剩下的用右边那颗「+N」兜底 —— 别像以前那样把 zerocount 的也塞进来。
    var names: [String: String] = [:]
    for p in wl?.plugins ?? [] { names[p.id] = p.name ?? p.id }
    let live = (wl?.plugins ?? []).filter { ($0.n ?? 0) > 0 }
        .sorted { ($0.n ?? 0) > ($1.n ?? 0) }
    var plugItems: [(String, String)] = [("all", "全部 \(all.count)")]
    var plugTones: [String: NSColor] = [:]
    for p in live.prefix(4) {
        plugItems.append((p.id, "\(p.name ?? p.id) \(p.n ?? 0)"))
        plugTones[p.id] = Who.color(p.name ?? p.id)
    }
    if live.count > 4 { plugItems.append(("more", "+\(live.count - 4)")) }
    body.addArrangedSubview(pickRow(plugItems, current: Hub.pkPlug, dots: plugTones) {
        hub.pickPK("plug", $0)
    })

    // ③ 状态筛：两把筛子是**叠加**的，计数也按插件 scope 现算 ——
    //    选了「App 监工」，右边「失败 2」就该是它自己的失败数，不是全中台的。
    let scope = Hub.pkPlug == "all" ? all
        : all.filter { ($0.plugin ?? "pocket") == Hub.pkPlug }
    func isAI(_ it: DashWorklog.Item) -> Bool {
        (it.sources ?? []).contains { $0.kind == "ai" }
    }
    let nRun = scope.filter { $0.status == "run" }.count
    let nFail = scope.filter { $0.status == "fail" }.count
    let nAI = scope.filter(isAI).count
    func num(_ n: Int) -> String { n > 0 ? " \(n)" : "" }
    body.addArrangedSubview(pickRow([
        ("all", "全部\(num(scope.count))"),
        ("run", "进行中\(num(nRun))"),
        ("fail", "失败\(num(nFail))"),
        ("ai", "AI\(num(nAI))")
    ], current: Hub.pkStatus) { hub.pickPK("status", $0) })

    // ④ 视图 + 搜索：一行放不下，搜索框吃掉剩余宽度（网页版窄了也是这样折的）
    let viewPick = pickRow([("table", "表格"), ("flow", "流水")],
                           current: Hub.pkView) { hub.pickPK("view", $0) }
    var refill: ((String) -> Void)?
    let search = SearchBox(placeholder: "搜索", text: Hub.pkQuery) { q in
        hub.setPKQuery(q)
        refill?(q)
    }
    // 搜索框必须「低 hugging + 低抗压」，否则 NSStackView 按 placeholder 的固有宽度
    // 分给它十几个点，右边只剩一条灰缝（2026-12-04 实测）。
    // 不用 hstack：SearchBox 是纯 NSView（没有 intrinsicContentSize），
    // NSStackView 在 fill 分配下会把它压到十几个点，只剩一条灰缝。
    // 这里手摆：左边胶囊定宽，右边搜索吃满剩下的。
    let tool = NSView()
    tool.translatesAutoresizingMaskIntoConstraints = false
    tool.addSubview(viewPick)
    tool.addSubview(search)
    viewPick.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        tool.heightAnchor.constraint(equalToConstant: 24),
        viewPick.leadingAnchor.constraint(equalTo: tool.leadingAnchor),
        viewPick.centerYAnchor.constraint(equalTo: tool.centerYAnchor),
        search.leadingAnchor.constraint(equalTo: viewPick.trailingAnchor, constant: 6),
        search.trailingAnchor.constraint(equalTo: tool.trailingAnchor),
        search.topAnchor.constraint(equalTo: tool.topAnchor),
        search.bottomAnchor.constraint(equalTo: tool.bottomAnchor),
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
    ])
    body.addArrangedSubview(tool)

    // ⑤ 列表：搜索只重填这一块（整卡重建会让输入框失焦）
    let listBox = VStackFill([], spacing: 1)
    body.addArrangedSubview(listBox)

    func pick(_ it: DashWorklog.Item) -> Bool {
        switch Hub.pkStatus {
        case "run":  return it.status == "run"
        case "fail": return it.status == "fail"
        case "ai":   return isAI(it)
        default:     return true
        }
    }
    /// 右列：跑着的写「跑着」，有耗时的写耗时，否则退回**开始时刻**。
    /// pocket 记的活 secs 全是 0（瞬时动作），只写「—」等于白占一列。
    func rightText(_ it: DashWorklog.Item) -> String {
        if it.status == "run" { return "跑着" }
        let s = it.secs ?? 0
        if s >= 60 { return s < 3600 ? String(format: "%.0fm", s / 60) : String(format: "%.1fh", s / 3600) }
        if s > 0 { return String(format: "%.0fs", s) }
        return clock(it.start)
    }

    /// `2026-12-04 13:25:31` → `13:25`。
    /// **不能用 `suffix(5)`**：那是「25:31」（秒 + 半个分），2026-12-04 就踩过。
    func clock(_ s: String?) -> String {
        guard let s, s.count >= 16 else { return "—" }
        return String(s.dropFirst(11).prefix(5))
    }

    /// `2026-12-04` → 今天 / 昨天 / 12-04
    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
    let todayKey = df.string(from: Date())
    let ydayKey = df.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
    func dayLabel(_ k: String) -> String {
        if k == todayKey { return "今天" }
        if k == ydayKey { return "昨天" }
        return k.count >= 10 ? String(k.suffix(5)) : "更早"
    }

    func rows(_ q: String) -> [NSView] {
        let qq = q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = scope.filter { it in
            guard pick(it) else { return false }
            guard !qq.isEmpty else { return true }
            let hay = ([it.task ?? "", it.detail ?? ""]
                        + (it.sources ?? []).compactMap { $0.name })
                        .joined(separator: " ").lowercased()
            return hay.contains(qq)
        }
        guard !list.isEmpty else {
            let why = qq.isEmpty
                ? (Hub.pkStatus == "fail" ? "这段时间没有失败记录"
                   : Hub.pkStatus == "run" ? "现在没有在跑的任务"
                   : Hub.pkStatus == "ai" ? "还没有 AI 参与的记录" : "没有记录")
                : "没搜到「\(q.trimmingCharacters(in: .whitespaces))」"
            return [tx(why, size: 11, color: T.tx3)]
        }
        var out: [NSView] = []
        if Hub.pkView == "flow" {
            // 流水：按时序一条条读，带上时刻与执行者（不分组 —— 本来就一串）
            for it in list.prefix(5) {
                let t = clock(it.start)
                let who = (it.sources ?? []).first?.name
                    ?? names[it.plugin ?? ""] ?? it.plugin ?? ""
                let title = (it.task?.isEmpty == false ? it.task! : (it.detail ?? "—"))
                let sub = (it.detail?.isEmpty == false && it.detail != it.task) ? it.detail! : who
                out.append(EntryRow(plugin: it.plugin, title: title, sub: sub,
                                    right: t, count: it.count ?? 1))
            }
        } else {
            // 表格：状态点 + 任务 …… 执行者 + 右列（时刻）。按天插一条分组线 ——
            // 网页版的表格视图也是有「今天 / 昨天」的，平铺下来分不清哪天。
            var lastDay = ""
            var shown = 0
            for it in list {
                // 8 行 + 两条分组头会把列表撑过剩余高度，VStackFill 直接压扁第一条
                // 分组头（文字只露上半截）。6 行留出分组头的空间。
                guard shown < 6 else { break }
                let day = String((it.start ?? "").prefix(10))
                if day != lastDay {
                    lastDay = day
                    let n = list.filter { String(($0.start ?? "").prefix(10)) == day }.count
                    out.append(groupHead(dayLabel(day), "\(n) 条"))
                }
                shown += 1
                let title = (it.task?.isEmpty == false ? it.task! : (it.detail ?? "—"))
                let who = (it.sources ?? []).first?.name
                    ?? names[it.plugin ?? ""] ?? (it.plugin ?? "")
                let row = hstack([
                    dotView(it.status == "fail" ? T.bad
                            : it.status == "run" ? T.ok
                            : it.status == "warn" ? T.warn : T.line, size: 5),
                    tx(title, size: 11, color: it.status == "fail" ? T.bad : T.tx2, lines: 1),
                    spacer(),
                    tx(who, size: 9, color: T.tx3, lines: 1),
                    tx(rightText(it), size: 9, color: T.tx3, mono: true)
                ], spacing: 6)
                row.heightAnchor.constraint(equalToConstant: 21).isActive = true
                out.append(row)
            }
        }
        return out
    }

    func fill(_ q: String) {
        for v in listBox.arrangedSubviews { v.removeFromSuperview() }
        for v in rows(q) { listBox.addArrangedSubview(v) }
        listBox.needsLayout = true
    }
    fill(Hub.pkQuery)
    refill = { fill($0) }

    // ⑥ 底栏
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("各插件的日志自动汇的账，不用手填",
                                    right: "展开全部 \(total) 条"))
    return panel
}

/// 「口袋脚本」档：pocket.jsonl 按脚本归堆（次数 / 失败 / 最近一次）。
/// 数据在 `/api/overview` 的 `pocket.scripts` —— 跟任务档不是一个接口，
/// 所以切 tab 时整卡重画一次（不重新拉：overview 一轮刷新里就有了）。
@MainActor
private func pockScriptBody(_ hub: Hub, _ panel: NSView, _ body: NSStackView) -> NSView {
    let scripts = cjA(cjD(hub.overviewRaw["pocket"])["scripts"])
    guard !scripts.isEmpty else {
        // 空档不能只写一句「没有」—— 用户会以为卡坏了。说清为什么空：
        // 这档只认 pocket.jsonl 里的**脚本级事件**，链接/文章那类只进「任务」档。
        body.addArrangedSubview(tx("这 7 天没有脚本级记录", size: 12, color: T.tx2))
        body.addArrangedSubview(tx("pocket.jsonl 里只有链接 / 文章这类事件时，它们只算「任务」档；"
                                   + "脚本运行（去重、趋势、微信守卫…）才会记到这里。",
                                   size: 10, color: T.tx3, lines: 3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(footBar("口袋里跑过的脚本，按名字归堆", right: "0 个"))
        return panel
    }
    var failN = 0
    for r in scripts { failN += Int(cjN(r, "fail")) }
    body.addArrangedSubview(groupHead("按脚本归",
                                      "\(scripts.count) 个" + (failN > 0 ? " · 失败 \(failN)" : "")))
    for r in scripts.prefix(6) {
        let name = cjS(r, "script", "—")
        let n = Int(cjN(r, "n"))
        let f = Int(cjN(r, "fail"))
        let last = cjS(r, "last").replacingOccurrences(of: "T", with: " ")
        let row = hstack([
            tx(name, size: 10.5, color: T.tx2, lines: 1, mono: true),
            spacer(),
            tx("\(n) 次", size: 9.5, color: T.tx3, mono: true),
            tx(f > 0 ? "失败 \(f)" : "—", size: 9.5, color: f > 0 ? T.bad : T.tx3, mono: true),
            tx(String(last.suffix(5)), size: 9.5, color: T.tx3, mono: true)
        ], spacing: 8)
        row.heightAnchor.constraint(equalToConstant: 20).isActive = true
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("口袋里跑过的脚本，按名字归堆", right: "\(scripts.count) 个"))
    return panel
}

// MARK: - 文件传输助手

/// 哪些 src 算「本机」—— 跟网页版 `TF_SELF` 同一张白名单。
/// 不在这里的一律算「外面来的」：落左边、带设备头像。以后接新设备不用改这段。
private let tfSelfSrc: Set<String> = ["web", "host", "mac", "macmini", "local", "desk", "mine"]

/// 设备的名字 / 头像字 / 颜色。网页版 `TF_DEV` 那张表。
/// 微信那口绿是品牌色，**不能走 `Who.color`** —— 那是身份色的哈希环，微信会被配成
/// 随机的靛蓝，图上一眼认不出是谁发的。
private func tfDevMeta(_ raw: String?) -> (name: String, short: String, color: NSColor) {
    let k = (raw ?? "").lowercased()
    switch k {
    case "wechat":
        return ("微信", "微", NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 1))
    case "xhs":
        return ("小红书", "书", NSColor(srgbRed: 1, green: 0.14, blue: 0.26, alpha: 1))
    case "tg", "telegram":
        return ("Telegram", "T", NSColor(srgbRed: 0.16, green: 0.67, blue: 0.93, alpha: 1))
    case "file":
        return ("文件", "文", T.text2)
    case "":
        return ("未知", "?", T.text3)
    default:
        let s = raw ?? ""
        return (s, String(s.prefix(1)).uppercased(), Who.color(s))
    }
}

/// `2026-12-03T21:04:29+08:00` → `21:04`。
/// **不用 DateFormatter**：这条记录里带的是「发的时候几点」的本地时间，
/// 转成 Date 再按时区取时分等于把它换个时区重算一遍 —— 这里就是要原样的时分。
private func tfClock(_ at: String?) -> String {
    guard let s = at, s.count >= 16 else { return "" }
    return String(s[s.index(s.startIndex, offsetBy: 11)..<s.index(s.startIndex, offsetBy: 16)])
}

private func tfDayKey(_ at: String?) -> String { String((at ?? "").prefix(10)) }

/// 日期分隔上的字：今天 / 昨天 / 12月3日（跨年才带年份）—— 跟网页版 `tfDayLabel` 一致。
private func tfDayLabel(_ key: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    guard let d = f.date(from: key) else { return key }
    let cal = Calendar.current
    if cal.isDateInToday(d) { return "今天" }
    if cal.isDateInYesterday(d) { return "昨天" }
    let y = cal.component(.year, from: d)
    let m = cal.component(.month, from: d)
    let day = cal.component(.day, from: d)
    return y == cal.component(.year, from: Date()) ? "\(m)月\(day)日" : "\(y)年\(m)月\(day)日"
}

/// 加内边距的盒子（气泡壳）。四条等号钉住内层，盒子的宽高跟着内容走 ——
/// 这样文字气泡按字长短、链接卡按卡宽，而不是一律拉满整行。
@MainActor
private func tfPad(_ inner: NSView, h: CGFloat, v: CGFloat,
                   bg: NSColor, border: NSColor? = nil, radius: CGFloat) -> NSView {
    let box = NSView()
    box.wantsLayer = true
    box.layer?.backgroundColor = bg.cgColor
    box.layer?.cornerRadius = radius
    if let border {
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = border.cgColor
    }
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(inner)
    NSLayoutConstraint.activate([
        inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: h),
        inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -h),
        inner.topAnchor.constraint(equalTo: box.topAnchor, constant: v),
        inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -v),
    ])
    return box
}

/// 一条消息的气泡本体：文字 / 链接卡 / 文件卡 / 图音视频卡 —— 网页版 `tfRow` 那几支。
/// `mine` 决定用哪套底色；最大宽度那条约束**由 tfRow 在挂上树之后**再加 ——
/// 跨视图约束在两边还没有共同祖先时激活，AppKit 会抛异常，而异常被事件循环吞掉，
/// 表现是「窗口出来了、卡片只画到一半，所有探针都不触发」（这一坑踩过两次了）。
@MainActor
private func tfBubble(_ it: TransferPayload.Item, mine: Bool) -> NSView {
    let kind = it.kind ?? "text"
    // 本机发的绿气泡（网页版 --tf-bub），外面来的白底描边（--tf-in-bub）
    let bubBg = mine ? T.hex(0xd8f6c6, 0x2b4433) : T.hex(0xffffff, 0x232833)
    let bubTx = mine ? T.hex(0x16260f, 0xe0f2e4) : T.text
    // 链接卡 / 文件卡是「卡片」不是「气泡」：两侧都用卡片色，靠描边跟正文分开
    let cardBg = T.hex(0xffffff, 0x232833)

    // ① 纯文本：一个可折行的标签。整句就是 URL 时给链接色 ——
    //    网页版会把句子里的 http 抠成下划线链接，原生不做富文本，
    //    但「一眼看出这是条链接」这件事得留住。
    let hasLinks = !((it.links ?? []).isEmpty)
    if kind == "text" || (kind == "link" && !hasLinks) {
        let raw = it.text ?? it.name ?? ""
        let isURL = raw.hasPrefix("http")
        let label = tx(raw, size: 12.5, color: (isURL && !mine) ? T.pri : bubTx, lines: 0)
        let box = tfPad(label, h: 10, v: 7, bg: bubBg,
                        border: mine ? nil : T.line, radius: 11)
        box.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true
        return box
    }

    // ② 链接卡：host 一行（主色）+ 地址两行 —— 微信里那张卡的样子
    if kind == "link", let u = (it.links ?? []).first {
        let host = URL(string: u)?.host?.replacingOccurrences(of: "www.", with: "") ?? u
        let head = tx(host, size: 10.5, weight: .medium, color: T.pri)
        let url = tx(u, size: 11, color: T.tx2, lines: 2)
        let col = vstack([head, url], spacing: 3)
        let box = tfPad(col, h: 10, v: 8, bg: cardBg, border: T.line, radius: 11)
        // 网页版是 `width: min(320px, 100%)`；卡窄时这条 750 让位，气泡跟着缩
        let w = box.widthAnchor.constraint(equalToConstant: 288)
        w.priority = .init(750)
        w.isActive = true
        return box
    }

    // ③ 文件 / 图片 / 音视频：左边一枚「扩展名」方块，右边名字 + 体积
    let ext: String = {
        let n = it.name ?? ""
        if let dot = n.lastIndex(of: "."), n.distance(from: dot, to: n.endIndex) <= 6, dot != n.startIndex {
            return String(n[n.index(after: dot)...]).uppercased()
        }
        switch kind {
        case "image": return "图"
        case "video": return "视频"
        case "voice": return "音频"
        default: return "文件"
        }
    }()
    let tile = NSView()
    tile.wantsLayer = true
    tile.layer?.backgroundColor = T.chip.cgColor
    tile.layer?.cornerRadius = 6
    tile.translatesAutoresizingMaskIntoConstraints = false
    let glyph = tx(ext, size: 8.5, weight: .bold, color: T.tx2, mono: true)
    tile.addSubview(glyph)
    NSLayoutConstraint.activate([
        tile.widthAnchor.constraint(equalToConstant: 32),
        tile.heightAnchor.constraint(equalToConstant: 38),
        glyph.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
        glyph.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
    ])
    let name = tx(it.name ?? it.text ?? "—", size: 11.5, weight: .medium, color: T.text, lines: 1)
    var bits: [String] = []
    if let s = it.sizeH, !s.isEmpty { bits.append(s) }
    if kind == "image" { bits.append("图片") }
    if kind == "video" { bits.append("视频") }
    if kind == "voice" { bits.append("语音") }
    let meta = tx(bits.isEmpty ? "—" : bits.joined(separator: " · "), size: 9.5, color: T.tx3)
    let col = vstack([name, meta], spacing: 2)
    let line = hstack([tile, col], spacing: 8)
    let box = tfPad(line, h: 8, v: 6, bg: cardBg, border: T.line, radius: 11)
    let w = box.widthAnchor.constraint(equalToConstant: 260)
    w.priority = .init(750)
    w.isActive = true
    return box
}

/// 设备头像：24×24 圆角方，底色是设备色 18% —— 网页版 `.tf-av` 那一颗。
@MainActor
private func tfAvatar(_ dev: (name: String, short: String, color: NSColor)) -> NSView {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.backgroundColor = dev.color.withAlphaComponent(0.18).cgColor
    v.layer?.cornerRadius = 7
    v.translatesAutoresizingMaskIntoConstraints = false
    let glyph = tx(dev.short, size: 10.5, weight: .bold, color: dev.color)
    v.addSubview(glyph)
    NSLayoutConstraint.activate([
        glyph.centerXAnchor.constraint(equalTo: v.centerXAnchor),
        glyph.centerYAnchor.constraint(equalTo: v.centerYAnchor),
    ])
    return v
}

/// 日期分隔（「今天」「昨天」「12月3日」）：中间一颗 chip 底的小药丸。
@MainActor
private func tfDayPill(_ text: String) -> NSView {
    let pill = tfPad(tx(text, size: 10, color: T.tx3), h: 9, v: 2,
                     bg: T.chip, radius: 9)
    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(pill)
    NSLayoutConstraint.activate([
        pill.centerXAnchor.constraint(equalTo: row.centerXAnchor),
        pill.topAnchor.constraint(equalTo: row.topAnchor),
        pill.bottomAnchor.constraint(equalTo: row.bottomAnchor),
    ])
    return row
}

/// 一条消息：本机发的靠右（只有时间，不带头像），外面来的靠左（头像 + 「微信 · 21:04」）。
@MainActor
private func tfRow(_ it: TransferPayload.Item) -> NSView {
    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    let mine = tfSelfSrc.contains((it.src ?? "").lowercased())
    let dev = tfDevMeta(it.src)
    let bubble = tfBubble(it, mine: mine)
    let stamp = mine ? tfClock(it.at) : "\(dev.name) · \(tfClock(it.at))"
    let time = tx(stamp, size: 10, color: T.tx3)
    let col = vstack([time, bubble], spacing: 3)
    col.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(col)
    // 气泡最宽到「自己那一侧减去头像和边距」。**必须等 col 挂上 row 之后再加** ——
    // 跨视图约束在两边没有共同祖先时激活会抛异常（被事件循环吞掉→整卡画不全）。
    bubble.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor,
                                  constant: mine ? -24 : -44).isActive = true
    if mine {
        col.alignment = .trailing
        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: row.topAnchor),
            col.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            col.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            col.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor, constant: 24),
        ])
    } else {
        let avatar = tfAvatar(dev)
        row.addSubview(avatar)
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            // 头像跟**气泡**顶对齐（时间那行在上面），跟网页版 `.tf-av{margin-top:16px}` 一致
            avatar.topAnchor.constraint(equalTo: row.topAnchor, constant: 16),
            avatar.widthAnchor.constraint(equalToConstant: 24),
            avatar.heightAnchor.constraint(equalToConstant: 24),
            col.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 8),
            col.topAnchor.constraint(equalTo: row.topAnchor),
            col.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            col.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -12),
        ])
    }
    return row
}

/// 一条消息大约占多高（只用来决定「这张卡里塞得下几条」）。
/// 卡是固定档位的（网页版那边是滚动区，原生不滚）—— 所以宁可按大一点估，
/// 少放一条也不要让最后一条气泡画到卡片外面去。
private func tfEstHeight(_ it: TransferPayload.Item) -> CGFloat {
    switch it.kind ?? "text" {
    case "link": return 74
    case "text":
        let n = (it.text ?? "").count
        return 30 + CGFloat(min(3, max(1, n / 24 + 1))) * 17
    default: return 60
    }
}

@MainActor
private func makeTransferCard(_ hub: Hub) -> NSView {
    let t = hub.transfer
    let st = t?.stats
    // 卡头右端照网页版：`351 条 · 今天 1`（今天 0 就不写后半句）。
    // 以前这里是「收件箱 N」—— 那是存图的待整理数，跟这张卡没关系。
    var right = "—"
    if let n = st?.total ?? t?.total {
        let today = st?.today ?? 0
        right = "\(n) 条" + (today > 0 ? " · 今天 \(today)" : "")
    }
    let (panel, body) = cardShell("文件传输助手", icon: CardCatalog.icon("transfer"),
                                  trailing: tx(right, size: 10, color: T.tx3, mono: true))

    // 推送失败条（网页版 `.tf-push`）：卡片说「发送成功」只代表记账成功，
    // 本体到没到手机是另一条链。只在真有失败时出现 —— 这一行比什么都重要，
    // 2026-11-21 图片全被微信拒的那次，页面一片正常，人翻了手机才发现。
    if let p = t?.push, (p.failed ?? 0) > 0 {
        body.addArrangedSubview(hstack([
            tx("⚠︎ \(p.failed ?? 0) 条没推到手机", size: 10.5, weight: .medium, color: T.warn),
            tx("· 东西还在传输助手，打开传输能补发", size: 10, color: T.tx3, lines: 1),
            spacer()
        ], spacing: 5))
    }

    // ① 对话窗：日期分隔 + 微信式气泡。原生这张卡不滚（跟别的卡一样吃档位，
    //    拖右下角能长高），所以按「这几条塞得下」挑 —— 从最新往回累计。
    //    网页版那是个滚动区，一屏也是两三条，视觉上等价。
    let all = Array((t?.items ?? []).prefix(24))      // 接口新的在前
    var picked: [TransferPayload.Item] = []
    var budget: CGFloat = 300                         // 6 格卡（406）留给时间线的高度
    for it in all {
        if picked.count >= 4 { break }
        let h = tfEstHeight(it)
        if picked.count >= 2 && budget - h < 18 { break }
        picked.append(it)
        budget -= h
    }
    if picked.isEmpty {
        body.addArrangedSubview(tx("手机发来的在左，自己发的在右", size: 11, weight: .medium, color: T.tx2))
        body.addArrangedSubview(tx("手机微信发一句话、链接、图片或文件过来就落在这；在下面输入框发的落在右边。",
                                   size: 10.5, color: T.tx3, lines: 0))
    } else {
        var lastDay = ""
        for it in picked.reversed() {                 // 旧的在上，最新的贴底
            let day = tfDayKey(it.at)
            if day != lastDay {
                body.addArrangedSubview(tfDayPill(tfDayLabel(day)))
                lastDay = day
            }
            body.addArrangedSubview(tfRow(it))
        }
    }

    // ② 输入行：这回是真发（`POST /api/transfer/add`，src=web 算本机），
    //    以前点「发送」只是把浏览器打开 —— 那不算能发。
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(inputRow(placeholder: "发给自己：一句话、一个链接、一个文件",
                                     action: "发送") { text in
        Task {
            let err = await hub.sendTransfer(text)
            let win = NSApp.windows.first { $0.isVisible }
            if let err { Toast.show("没发出去：\(err)", in: win) }
            else { Toast.show("发了", in: win) }
        }
    })
    body.addArrangedSubview(hstack([
        tx("手机发来的在左，这儿发出去的在右", size: 10, color: T.tx3),
        spacer(),
        BlockButton("打开传输 ›", size: 10) {
            if let u = URL(string: "http://127.0.0.1:\(hub.api.cfg.localPort)/") {
                NSWorkspace.shared.open(u)
            }
        }
    ], spacing: 6))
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
        ("week", "本周", r?.weekNew ?? 0)
    ], dots: ["read": T.ok, "unread": Who.color("阅读"), "week": T.accent]))
    body.addArrangedSubview(hstack([
        tx("\(Int(pct))%", size: 20, weight: .medium, color: Who.color("阅读"), mono: true),
        tx("读完 \(r?.read ?? 0) / \(r?.total ?? 0)", size: 10, color: T.tx3),
        spacer(),
        tx(r?.charsH ?? "", size: 9.5, color: T.tx3, mono: true)
    ], spacing: 8, align: .lastBaseline))
    body.addArrangedSubview(BarView(value: pct / 100, tint: Who.color("阅读")))
    let unread = Array((r?.unreadList ?? []).prefix(3))
    if unread.isEmpty {
        body.addArrangedSubview(groupHead("待读", "0 篇"))
        body.addArrangedSubview(tx("全读完了 —— 新存的长文会排在这", size: 10.5, color: T.tx3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(footBar("读一篇算一篇，进度按字数算", right: "\(r?.total ?? 0) 篇"))
        return panel
    }
    body.addArrangedSubview(groupHead("待读", "\(unread.count) 篇"))
    for u in unread {
        // 一条待读：标题一行，下面「字数 · 分类」—— 网页版这两段都在
        let title = tx(u.title, size: 11, color: T.tx2, lines: 1)
        var bits: [String] = []
        if let c = u.chars, c > 0 { bits.append("\(c) 字") }
        if let t = u.topic, !t.isEmpty { bits.append(t) }
        let row = RowView(height: 32)
        row.fill([vstack([title,
                          tx(bits.isEmpty ? "—" : bits.joined(separator: " · "),
                             size: 9.5, color: T.tx3, lines: 1)], spacing: 1), spacer()], spacing: 6)
        body.addArrangedSubview(row)
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(footBar("读一篇算一篇，进度按字数算", right: "\(r?.total ?? 0) 篇"))
    return panel
}

// MARK: - 系统巡检

/// 服务胶囊（网页版 `.svc-i`）：圆点 + 名字 + 端口。
///
/// 四种状态必须**长得不一样** —— 一张卡上十八颗胶囊，只靠红点的话，
/// 「按需没开」和「掉线」看起来一样，人就不敢点任何一颗：
///   · 在线：实线边 + 绿实心点；
///   · 按需没开：虚线边 + 空心圈（关着是常态，不是故障）；
///   · 掉线：红底红字 + 红实心点；
///   · 没装：点线边 + 名字划掉（这台机器压根没有它）。
///
/// 整颗自己画（不摆 NSTextField）：18 颗 × 两层标签的子视图太碎，
/// 而且胶囊是按字宽排的，量一次 `NSString.size` 就够，交给 `OpsSvcFlow` 直接摆 frame。
@MainActor
final class OpsPill: NSView {
    enum State { case up, lazy, down, gone }

    var onTap: (() -> Void)?
    private let state: State
    private let nameStr: String
    private let portStr: String
    private let nameFont: NSFont
    private let portFont: NSFont
    private let nameW: CGFloat
    private let portW: CGFloat

    static let height: CGFloat = 24

    init(_ s: DashService) {
        // 判定顺序照网页版：先看「装没装」，再看「是不是按需」，最后才是掉线。
        if s.installed == false {
            state = .gone
        } else if s.up == true {
            state = .up
        } else if s.lazy == true {
            state = .lazy
        } else {
            state = .down
        }
        nameStr = s.name
        portStr = s.port.map { ":\($0)" } ?? ""
        nameFont = T.font(11.5, .medium)
        portFont = T.mono(9.5)
        nameW = ceil((nameStr as NSString).size(withAttributes: [.font: nameFont]).width)
        portW = ceil((portStr as NSString).size(withAttributes: [.font: portFont]).width)
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: Self.height))
        translatesAutoresizingMaskIntoConstraints = true
        toolTip = Self.tip(s, state)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 悬停那句话：网页版把「为什么点不动 / 点了会发生什么」写在这里。
    private static func tip(_ s: DashService, _ st: State) -> String {
        let head = "\(s.name) · 端口 \(s.port ?? 0) · "
        switch st {
        case .up:   return head + "在跑，点开页面"
        case .lazy: return head + "没开（正常）：点一下启动，页面关掉自己退"
        case .down: return head + "端口不通，点一下重试"
        case .gone: return head + "这台机器上没装" + ((s.why ?? "").isEmpty ? "" : "：" + (s.why ?? ""))
        }
    }

    /// 宽度：左内边距 9 + 点 6 + 5 + 名字 + 4 + 端口 + 右内边距 10
    var boxW: CGFloat {
        ceil(9 + 6 + 5 + nameW + (portStr.isEmpty ? 0 : portW + 4) + 10)
    }

    private var tone: NSColor {
        switch state {
        case .up:   return T.ok
        case .lazy: return T.tx3.withAlphaComponent(0.75)
        case .down: return T.bad
        case .gone: return T.tx3
        }
    }

    private var nameColor: NSColor {
        switch state {
        case .up:   return T.tx
        case .lazy: return T.tx2
        case .down: return T.bad
        case .gone: return T.tx3
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)

        // 底：只有「在线」和「掉线」有底色；按需 / 没装是透明 —— 它们不是状态灯，是说明
        switch state {
        case .up:   T.card2.setFill(); path.fill()
        case .down: T.bad.withAlphaComponent(0.07).setFill(); path.fill()
        default:    break
        }

        path.lineWidth = 1
        if state == .lazy { path.setLineDash([3, 2], count: 2, phase: 0) }
        if state == .gone { path.setLineDash([1.5, 2], count: 2, phase: 0) }
        (state == .down ? T.bad.withAlphaComponent(0.28)
                        : (state == .up ? T.line : T.lineSoft)).setStroke()
        path.stroke()

        // 圆点：实心 / 空心圈（按需关着画空心，第一眼就能跟「红点」分开）
        let dot = NSRect(x: 9, y: (bounds.height - 6) / 2, width: 6, height: 6)
        if state == .lazy || state == .gone {
            let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5))
            ring.lineWidth = 1
            tone.setStroke()
            ring.stroke()
        } else {
            tone.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }

        // 名字
        var attrs: [NSAttributedString.Key: Any] = [.font: nameFont, .foregroundColor: nameColor]
        if state == .gone { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let ns = nameStr as NSString
        let nh = ns.size(withAttributes: attrs).height
        ns.draw(at: NSPoint(x: 20, y: (bounds.height - nh) / 2), withAttributes: attrs)

        // 端口（等宽、灰色、贴着名字）
        guard !portStr.isEmpty else { return }
        let patch: [NSAttributedString.Key: Any] = [
            .font: portFont,
            .foregroundColor: state == .down ? T.bad.withAlphaComponent(0.8) : T.tx3,
        ]
        let ps = portStr as NSString
        let ph = ps.size(withAttributes: patch).height
        ps.draw(at: NSPoint(x: 20 + nameW + 4, y: (bounds.height - ph) / 2), withAttributes: patch)
    }

    override func mouseDown(with event: NSEvent) { onTap?() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// 服务胶囊的流式排布：宽度只包住内容，一行塞几个算几个。
/// 跟 `ChipFlow` 是同一个算法，只是这颗高 24、间距 6 ——
/// 网页版 `.svc` 就是 `display:flex;flex-wrap:wrap;gap:6px`，不按列对齐。
@MainActor
final class OpsSvcFlow: NSView {
    private var pills: [OpsPill] = []
    private var rows: [[Int]] = []
    private let gap: CGFloat = 6

    init(_ svcs: [DashService], onTap: @escaping (DashService) -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for s in svcs {
            let p = OpsPill(s)
            p.onTap = { onTap(s) }
            addSubview(p)
            pills.append(p)
        }
        // 高度按行数长：这中间不能被人压扁，不然胶囊会叠在一起
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let n = max(1, rows.count)
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: CGFloat(n) * OpsPill.height + CGFloat(n - 1) * gap)
    }

    override func layout() {
        super.layout()
        guard !pills.isEmpty else { return }
        let avail = bounds.width
        var next: [[Int]] = []
        var cur: [Int] = []
        var x: CGFloat = 0
        for (i, p) in pills.enumerated() {
            let w = p.boxW
            let need = (cur.isEmpty ? 0 : gap) + w
            if !cur.isEmpty && x + need > avail + 0.5 {
                next.append(cur)
                cur = []
                x = 0
            }
            x += (cur.isEmpty ? 0 : gap) + w
            cur.append(i)
        }
        if !cur.isEmpty { next.append(cur) }

        var y: CGFloat = 0
        for r in next {
            var cx: CGFloat = 0
            for i in r {
                pills[i].frame = NSRect(x: cx, y: y, width: pills[i].boxW, height: OpsPill.height)
                cx += pills[i].boxW + gap
            }
            y += OpsPill.height + gap
        }
        if next != rows {
            rows = next
            invalidateIntrinsicContentSize()
        }
    }
}

/// 心跳时间：`2026-12-05 00:28:04` → `00:28`（卡头只放得下这五个字）
private func opsClock(_ at: String?) -> String {
    let s = at ?? ""
    guard s.count >= 16 else { return s }
    return String(s.dropFirst(11).prefix(5))
}

/// 使用报告那一行的一句话：去掉 markdown 的 `**`、把换行压成空格。
private func opsReportLine(_ l: DashReport.Latest) -> String {
    let key = (l.key ?? "").count >= 5 ? String((l.key ?? "").dropFirst(5)) : (l.key ?? "")
    var head = l.head ?? ""
    head = head.replacingOccurrences(of: "**", with: "")
    head = head.replacingOccurrences(of: "\n", with: " ")
    head = head.replacingOccurrences(of: "  ", with: " ")
    return key.isEmpty ? head : key + " · " + head
}

/// 折叠段的一行（网页版的 `<summary>`）：箭头 + 说法 + 尾巴，点整行开合。
@MainActor
private func opsFold(_ key: String, _ head: [NSView], hub: Hub,
                     content: () -> [NSView]) -> NSView {
    let open = Hub.expanded.contains(key)
    let row = RowView(height: 30)
    let chev = iconView(open ? "chevron.down" : "chevron.right", size: 8, color: T.tx3)
    row.fill([chev] + head + [spacer()], spacing: 6)
    row.onClick = { hub.toggleExpanded(key) }
    row.toolTip = open ? "点一下收起来" : "点一下看这段的正文"
    let box = VStackFill([row], spacing: 3)
    if open {
        for v in content() { box.addArrangedSubview(v) }
    }
    return box
}

/// 折叠段里的一行「键 值」（网页版 `.kv .row`，键宽 68px 对齐）。
@MainActor
private func opsKV(_ k: String, _ v: String, tone: NSColor = T.tx2, mono: Bool = false) -> NSView {
    let key = tx(k, size: 10, color: T.tx3)
    key.setContentHuggingPriority(.required, for: .horizontal)
    key.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let val = tx(v, size: 10.5, color: tone, lines: 2, mono: mono)
    let row = hstack([key, val, spacer()], spacing: 6, align: .top)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 15).isActive = true
    return row
}

/// 一条虚线分隔（网页版「使用报告」上面那条 `1px dashed`）。
/// 现成的 `hairline()` 是实线 —— 这一条在网页版里刻意用虚线，
/// 意思是「下面是另一件事（长期报告），不是这张卡的正文」。
@MainActor
final class OpsDashRule: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 0, y: 0.5))
        p.line(to: NSPoint(x: bounds.width, y: 0.5))
        p.lineWidth = 1
        p.setLineDash([3, 3], count: 2, phase: 0)
        T.line.setStroke()
        p.stroke()
    }
}

@MainActor
private func makeOpsCard(_ hub: Hub) -> NSView {
    let d = hub.dash
    let h = d?.health
    let hb = d?.heartbeat
    let insp = (d?.services ?? []).first { $0.id == "inspect" }
    // 采集服务停了之后 latest.json 全是历史快照，中台把它标成 paused 并把异常清零。
    // 这一条只影响「采集体检」那一段的说法 —— 别的段（服务胶囊、心跳、磁盘、报告）
    // 照常是有数的，不能像以前那样整张卡提前 return 成一句「采集服务已停」。
    let paused = h?.status == "paused"
    let hhmm = opsClock(hb?.at)

    let (panel, body) = cardShell("系统巡检", icon: CardCatalog.icon("ops"),
                                  trailing: hhmm.isEmpty ? nil
                                    : tx("心跳 \(hhmm)", size: 10, color: T.tx3, mono: true))
    guard d != nil else {
        body.addArrangedSubview(tx("还没连上中台，读不到巡检数据", size: 11, color: T.tx3))
        return panel
    }

    // ① 服务胶囊：跟网页版吃同一份 services（本机没装的不画成红点）
    let svcs = (d?.services ?? []).filter { ($0.installed ?? true) && !($0.soon ?? false) }
    if !svcs.isEmpty {
        let flow = OpsSvcFlow(svcs) { s in hub.openService(s) }
        flow.setContentCompressionResistancePriority(.required, for: .vertical)
        body.addArrangedSubview(flow)
        body.setCustomSpacing(9, after: flow)
    }
    if let insp, insp.up != true, insp.installed != false {
        body.addArrangedSubview(tx("巡检服务 8774 没在跑 —— 心跳、磁盘这些是口袋自己采的，"
                                   + "照常有数；但「跑一轮 / 自愈」得由它接。",
                                   size: 10, color: T.tx3, lines: 2))
    }

    // ② 心跳自检：9 项 5 分钟一轮，跟 8774 在不在无关
    let checks = hb?.checks ?? []
    let okN = checks.filter { $0.ok == true }.count
    body.addArrangedSubview(hairline(T.lineSoft))
    let passLine = checks.isEmpty ? "还没跑过" : "（\(okN)/\(checks.count) 通过）"
    let hbFold = opsFold("ops|hb", [
        tx("心跳自检" + passLine, size: 11.5,
           color: checks.isEmpty || okN == checks.count ? T.tx2 : T.warn)
    ], hub: hub) {
        checks.map { c in
            let bad = c.ok != true
            let tone: NSColor = bad ? (c.level == "critical" ? T.bad : T.warn) : T.ok
            let dot = dotView(tone, size: 6)
            let name = tx(c.name ?? c.id, size: 10, weight: .medium, color: bad ? tone : T.tx2)
            name.setContentHuggingPriority(.required, for: .horizontal)
            let detail = tx(c.detail ?? "", size: 10, color: T.tx3, lines: 2)
            let row = hstack([dot, name, detail, spacer()], spacing: 5, align: .top)
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 14).isActive = true
            return row
        }
    }
    body.addArrangedSubview(hbFold)

    // ③ 采集体检：停了就老实说「已停用 · N 天前停的」，别把历史快照当现状
    let anoms = (h?.anomalies ?? [])
    let anN = h?.anomalyCount ?? anoms.count
    let statusText: String = paused ? "已停用"
        : ((h?.status ?? "") == "ok" ? "正常" : ((h?.status ?? "") == "warn" ? "有异常" : (h?.status ?? "未知")))
    let statusTone: NSColor = paused ? T.tx3 : (anN > 0 ? T.warn : T.ok)
    var collectHead: [NSView] = [
        tx("采集体检", size: 11.5, color: T.tx2),
        tx("·", size: 11, color: T.tx3),
        tx(statusText, size: 10.5, weight: .medium, color: statusTone),
    ]

    if paused, let days = h?.stoppedDays, days > 0 {
        collectHead.append(tx("· \(days) 天前停的", size: 10, color: T.tx3))
    } else if !paused, anN > 0 {
        collectHead.append(tx("· \(anN) 条异常", size: 10, color: T.warn))
    }
    body.addArrangedSubview(hairline(T.lineSoft))
    let hlFold = opsFold("ops|hl", collectHead, hub: hub) {
        var rows: [NSView] = []
        if paused {
            rows.append(opsKV("说明", "采集服务已停，最后一份体检是 \(h?.stoppedAt ?? "——") 的；"
                              + "下面的数字都是那一次的", tone: T.tx3))
        }
        let last = (h?.lastRunAt ?? "").replacingOccurrences(of: "T", with: " ")
        var lastLine = last.isEmpty ? "—" : String(last.prefix(16))
        if !paused, let age = h?.ageMinutes { lastLine += "（\(Int(age)) 分钟前）" }
        rows.append(opsKV("上次运行", lastLine))
        rows.append(opsKV("本轮新增", "\(h?.newItems ?? 0) 条（上轮 \(h?.prevNewItems ?? 0)）"))
        rows.append(opsKV("知识库", (h?.qdrantOk == true ? "在线" : "离线")
                          + " · \(h?.qdrantPoints ?? 0) 个向量点"))
        let failed = h?.sources?.failed ?? 0
        var srcLine = paused ? "—" : (failed > 0 ? "\(failed) 个失败" : "全部正常")
        if let dup = h?.sources?.duplicate, dup > 0, !paused { srcLine += " · 去重 \(dup)" }
        rows.append(opsKV("抓取源", srcLine, tone: (!paused && failed > 0) ? T.warn : T.tx2))
        for a in anoms.prefix(4) where !paused {
            let cat = tx(a.category ?? "异常", size: 10, weight: .medium, color: T.warn)
            cat.setContentHuggingPriority(.required, for: .horizontal)
            let sum = tx(a.summary, size: 10, color: T.tx2, lines: 2)
            let row = hstack([dotView(T.warn, size: 6), cat, sum, spacer()], spacing: 5, align: .top)
            rows.append(row)
        }
        return rows
    }
    body.addArrangedSubview(hlFold)

    // ④ 去重 / OCR / 磁盘
    let dd = d?.dedupe
    let oc = d?.ocr
    let disk = d?.disk
    body.addArrangedSubview(hairline(T.lineSoft))
    let ddFold = opsFold("ops|dd", [tx("去重 / OCR / 磁盘", size: 11.5, color: T.tx2)], hub: hub) {
        var rows: [NSView] = []
        var ddLine = (dd?.at ?? "").isEmpty ? "未跑" : (dd?.at ?? "")
        ddLine += " · \(dd?.groups ?? 0) 组重复 · 释放 \(dd?.freedH ?? "0 B")"
        if let n = dd?.images, n > 0 { ddLine += " · 扫 \(n) 张" }
        rows.append(opsKV("去重", ddLine))
        let ocAt = String((oc?.at ?? "").dropFirst(5).prefix(11))
        var ocLine = (ocAt.isEmpty ? "未跑" : ocAt) + " · 转 \(oc?.done ?? 0) 篇"
        if let f = oc?.failed, f > 0 { ocLine += " · 失败 \(f)" }
        if let c = oc?.chars, c > 0 { ocLine += " · \(c) 字" }
        rows.append(opsKV("OCR", ocLine, tone: (oc?.failed ?? 0) > 0 ? T.warn : T.tx2))
        let used = disk?.usedPct ?? 0
        rows.append(opsKV("磁盘", "已用 \(String(format: "%.0f", used))% · 剩 \(disk?.freeH ?? "—") / \(disk?.totalH ?? "—")",
                          tone: used > 88 ? T.bad : T.tx2, mono: false))
        return rows
    }
    body.addArrangedSubview(ddFold)

    // ⑤ 巡检日志入口（网页版 `.media-go`）：跑一轮 / 自愈在那一页
    // 这一行必须给死高度：`linkButton` 是自绘小盒子，没有固有高度，
    // 放进 `VStackFill` 会被「卡比内容高」的那点余量拉长 —— 表现就是
    // 「去重」和这行之间凭空多出六七十点空白（2026-12-05 实测）。
    let goRow = hstack([linkButton("巡检日志 · 跑一轮 / 自愈 →", size: 11, pill: false) {
        if let app = (hub.builtin + hub.custom).first(where: { $0.id == "inspect" }) {
            AppLauncher.open(app, in: NSApp.keyWindow)
        } else {
            Toast.show("找不到巡检页入口", in: NSApp.keyWindow)
        }
    }, spacer()], spacing: 0)
    goRow.heightAnchor.constraint(equalToConstant: 22).isActive = true
    body.addArrangedSubview(goRow)

    // ⑥ 使用报告（网页版 `.rep`）：一行「日期 · 一句话」+ 打开，交给系统程序看
    if let latest = d?.report?.latest, (latest.key ?? "").isEmpty == false {
        body.addArrangedSubview(OpsDashRule())
        let k = tx("使用报告", size: 10.5, color: T.tx3)
        k.setContentHuggingPriority(.required, for: .horizontal)
        let line = tx(opsReportLine(latest), size: 10.5, color: T.tx2, lines: 1)
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let btn = linkButton("打开", size: 10, pill: true) {
            Task {
                if let err = await hub.openUsageReport() {
                    Toast.show("打不开：\(err)", in: NSApp.keyWindow)
                } else {
                    Toast.show("已打开今日报告", in: NSApp.keyWindow)
                }
            }
        }
        let row = hstack([k, line, spacer(), btn], spacing: 8)
        row.heightAnchor.constraint(equalToConstant: 26).isActive = true
        body.addArrangedSubview(row)
    }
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

/// 五行键值里的一行（网页版 `.mstat`）：左标签定宽 50，右边值可以是一串混色片段。
///
/// 行高给死（单行 19 / 双行 36）—— `VStackFill` 在「卡比内容高」时会把没定高的行
/// 拉开，五行各拉几像素就是一片虚白（系统巡检那张卡踩过同一个坑）。
@MainActor
private func lcKV(_ key: String, height: CGFloat = 19, _ value: NSView) -> NSView {
    let k = tx(key, size: 10.5, color: T.tx3)
    k.setContentHuggingPriority(.required, for: .horizontal)
    k.setContentCompressionResistancePriority(.required, for: .horizontal)
    k.widthAnchor.constraint(equalToConstant: 50).isActive = true
    let row = hstack([k, value, spacer()], spacing: 10, align: .top)
    row.heightAnchor.constraint(equalToConstant: height).isActive = true
    return row
}

@MainActor
private func lcSep() -> NSView { tx("·", size: 10, color: T.tx3) }

/// 卡底那条入口。网页版分两态：服务开着是主色链接「打开 Token 价格追踪 →」，
/// 关着是一句灰提示「入口条点「Token 价格追踪」即可起服务 →」。
/// 原生两态都能点 —— 关着点一下就是拉起服务再开页面，比让人回顶栏找入口省事。
@MainActor
private func lcFoot(_ hub: Hub) -> NSView {
    let up = hub.dash?.llmcost?.up ?? false
    let text = up ? "打开 Token 价格追踪 →" : "入口条点「Token 价格追踪」即可起服务 →"
    let link = linkButton(text, color: up ? T.accent : T.tx2, size: 10.5, pill: false) {
        hub.openService(id: "llmcost", name: "Token 价格追踪")
    }
    // 自绘小盒子没有固有高度，放进 VStackFill 会被余量拉长 —— 给死。
    let row = hstack([link, spacer()], spacing: 0)
    row.heightAnchor.constraint(equalToConstant: 22).isActive = true
    return row
}

@MainActor
private func makeLLMCostCard(_ hub: Hub) -> NSView {
    let c = hub.dash?.llmcost
    // 卡头右边照网页版写「数据 11-25（9 天前）」：只写「9 天前」看不出是哪天的快照。
    var stamp = ""
    if let at = c?.at, at.count >= 10 {
        stamp = "数据 " + String(at.suffix(5))
        if let age = c?.age, age > 1 { stamp += "（\(age) 天前）" }
    }
    let (panel, body) = cardShell("Token 价格追踪", icon: CardCatalog.icon("llmcost"),
                                  trailing: tx(stamp, size: 10, color: T.tx3))

    guard c?.ready == true else {
        body.addArrangedSubview(tx("还没跑过。双击 13-算价/_算价.command，或从「Token 价格追踪」入口进去看一眼，数据就会落下来。",
                                   size: 11, color: T.tx3, lines: 3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(lcFoot(hub))
        return panel
    }

    // 三条产品线的条数（API / 套餐 / 本机）：网页版把这三个数揉进正文了，
    // 原生留成一排胶囊，一眼看得出「这份快照覆盖了多少」。
    body.addArrangedSubview(statChips([
        ("api", "API", c?.nApi ?? 0),
        ("plan", "套餐", c?.nPlans ?? 0),
        ("rig", "本机", c?.nRigs ?? 0)
    ], dots: ["api": Who.color("算价"), "plan": T.ok, "rig": T.accent]))

    // ① 最低价：三条线里最便宜的那个 API 单价
    if let ch = c?.cheapest {
        var v: [NSView] = [tx(ch.name, size: 11, color: T.tx, lines: 1)]
        if let cny = ch.cny {
            v.append(lcSep())
            v.append(tx(String(format: "%.2f 元/百万", cny), size: 11, color: T.tx, mono: true))
        }
        body.addArrangedSubview(lcKV("最低价", hstack(v, spacing: 5)))
    }

    // ② 回本点：套餐里最快回本的那一档（单价是折算到每次调用的）
    if let bp = c?.bestPlan {
        var v: [NSView] = [tx(bp.name, size: 11, color: T.tx, lines: 1)]
        if let cny = bp.cny {
            v.append(lcSep())
            v.append(tx(String(format: "%.3f 元/百万", cny), size: 11, color: T.tx, mono: true))
        }
        body.addArrangedSubview(lcKV("回本点", hstack(v, spacing: 5)))
    }

    // ③ 核验：多源一致几条 / 冲突几条 / 一共多少条观测
    let counts = c?.counts
    var ver: [NSView] = [tx("\(counts?.confirmed ?? 0)/\(c?.nApi ?? 0) 多源一致",
                            size: 11, color: T.tx, mono: true)]
    if let bad = counts?.conflict, bad > 0 {
        ver.append(lcSep())
        ver.append(tx("\(bad) 条冲突", size: 11, color: T.warn))
    }
    if let obs = c?.obs, obs > 0 {
        ver.append(lcSep())
        ver.append(tx("\(obs) 条观测", size: 11, color: T.tx, mono: true))
    }
    body.addArrangedSubview(lcKV("核验", hstack(ver, spacing: 5)))

    // ④ 价格史：区间 + 几期几模型 + 调价次数，第二行是动得最多的那几个模型。
    //    这一行的涨跌按国内习惯上色（涨红跌绿）—— 网页版是纯文字，
    //    但这行本来就是回答「谁在变便宜」，上一色省得再读一遍数字。
    if let h = c?.history, let from = h.from, let to = h.to {
        var line1: [NSView] = [
            tx("\(from.suffix(5)) → \(to.suffix(5))", size: 11, color: T.tx, mono: true),
            lcSep(),
            tx("\(h.nDates ?? 0) 期 \(h.nModels ?? 0) 模型", size: 11, color: T.tx, mono: true),
            lcSep()
        ]
        if let changed = h.nChanged, changed > 0 {
            line1.append(tx("\(changed) 次调价", size: 11, weight: .semibold, color: T.tx))
        } else {
            line1.append(tx("一个都没动", size: 11, color: T.tx))
        }
        var lines: [NSView] = [hstack(line1, spacing: 4)]
        if let top = h.top, !top.isEmpty {
            var parts: [NSView] = []
            for (i, m) in top.enumerated() {
                if i > 0 { parts.append(tx("、", size: 10.5, color: T.tx3)) }
                let pct = m.pct ?? 0
                parts.append(tx("\(m.name) \(pct > 0 ? "↑" : "↓") \(String(format: "%.0f", abs(pct)))%",
                                size: 10.5, weight: .medium,
                                color: pct > 0 ? T.bad : T.ok, lines: 1))
            }
            lines.append(hstack(parts, spacing: 2))
        }
        body.addArrangedSubview(lcKV("价格史", height: lines.count > 1 ? 36 : 19,
                                     vstack(lines, spacing: 2)))
    }

    // ⑤ 平台：同模型在不同平台最多差几倍（这一个数最能说明「别只看一家」）
    if let h = c?.history, let n = h.nPlatforms, n > 0 {
        var v: [NSView] = [tx("\(n) 个平台", size: 11, color: T.tx, mono: true)]
        if let sp = h.spreadMax, sp > 0 {
            v.append(lcSep())
            v.append(tx("同模型最大差 \(String(format: "%.2f", sp))×", size: 11, color: T.tx, mono: true))
        }
        body.addArrangedSubview(lcKV("平台", hstack(v, spacing: 5)))
    }

    // ⑥ 冲突清单：名字加粗在左，右边一句「谁 · 哪个口径 与上游差多少」
    body.addArrangedSubview(hairline())
    let conf = c?.conflicts ?? []
    if conf.isEmpty {
        body.addArrangedSubview(tx("本轮没有数值冲突", size: 10.5, color: T.tx3))
    } else {
        for x in conf.prefix(2) {
            var bits: [String] = []
            if let p = x.provider, !p.isEmpty { bits.append(p) }
            if let m = x.metric, !m.isEmpty { bits.append(m) }
            let head = bits.isEmpty ? "" : bits.joined(separator: " · ") + " "
            let name = tx(x.name, size: 11.5, weight: .semibold, color: T.tx, lines: 1)
            let sub = tx(head + "与上游差 \(Int(x.rel ?? 0))%", size: 10, color: T.tx3, lines: 1)
            sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let row = RowView(height: 26)
            row.fill([name, spacer(), sub], spacing: 8)
            body.addArrangedSubview(row)
        }
    }

    body.addArrangedSubview(lcFoot(hub))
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
    // 「新增」是上一轮被点名没做的功能：网页版卡里能直接写一句，
    // 原生原来只能去侧栏。输入行放最上面（写完的那条会自动出现在下面第一行）。
    body.addArrangedSubview(inputRow(placeholder: "随手记一句，回车存下", action: "记") { text in
        Task { await hub.addMemo(text) }
    })
    if list.isEmpty {
        body.addArrangedSubview(tx("还没有备忘 —— 在上面写一句就有了", size: 11.5, color: T.tx3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(footBar("随手写的几句，存在本地", right: "共 0 条"))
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

/// 段头那只小喇叭（网页版 `.bf-push`）：亮 = 这段会发到微信，斜杠 = 不发。
/// 整段头是一个热区（RowView），所以这里必须打 `RowInlineClickable`
/// 才抢得到点击 —— 否则点喇叭等于点「展开」。
final class BriefHorn: NSView, RowInlineClickable {
    var onTap: (() -> Void)?
    private let img = NSImageView()

    init(push: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        img.imageScaling = .scaleProportionallyUpOrDown
        img.translatesAutoresizingMaskIntoConstraints = false
        addSubview(img)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 20),
            heightAnchor.constraint(equalToConstant: 20),
            img.centerXAnchor.constraint(equalTo: centerXAnchor),
            img.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        set(push: push)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    func set(push: Bool) {
        img.image = NSImage(systemSymbolName: push ? "speaker.wave.2.fill" : "speaker.slash.fill",
                            accessibilityDescription: "播报")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        img.contentTintColor = push ? T.pri : T.tx3
        toolTip = push ? "这段会发到微信，点一下不播" : "这段不发微信，点一下播"
    }

    override func mouseDown(with e: NSEvent) { onTap?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 工具行左边那颗日期下拉（网页版 `.bf-sel` 的 `<select>`）。
/// 原生没有现成的圆角下拉可抄，用一个小小的自绘控件 + NSMenu：
/// 点开列出落过盘的日子，`12-04` 这种只显示后 5 位。
final class BriefDayPick: NSView {
    var onPick: ((String) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private let days: [String]
    private let current: String

    init(days: [String], current: String) {
        self.days = days
        self.current = current
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = T.card2.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = T.line.cgColor

        label.stringValue = String(current.suffix(5))
        label.font = T.font(11.5)
        label.textColor = T.tx2
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        let chev = iconView("chevron.down", size: 8, color: T.tx3)
        addSubview(label)
        addSubview(chev)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            chev.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 5),
            chev.centerYAnchor.constraint(equalTo: centerYAnchor),
            chev.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
        ])
        toolTip = "选日期（只列落过盘的那几天）"
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func mouseDown(with e: NSEvent) {
        guard days.count > 1 else { return }
        let menu = NSMenu()
        for d in days {
            let it = NSMenuItem(title: d, action: #selector(fire(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = d
            it.state = d == current ? .on : .off
            menu.addItem(it)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }

    @objc private func fire(_ it: NSMenuItem) {
        guard let d = it.representedObject as? String else { return }
        onPick?(d)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 工具行那两颗按钮（重建 / 发微信）。网页版 26 高、圆角 8、11.5px。
/// 发微信是实底主色那颗 —— 这是整张卡唯一一个「真会出去」的动作，得最显眼。
@MainActor
private func briefBtn(_ title: String, primary: Bool = false, dim: Bool = false,
                      onTap: @escaping () -> Void) -> NSView {
    let chip = TapChip()
    chip.onTap = { _ in onTap() }
    chip.toolTip = title
    chip.wantsLayer = true
    chip.layer?.cornerRadius = 8
    chip.translatesAutoresizingMaskIntoConstraints = false
    if primary {
        chip.layer?.backgroundColor = T.pri.cgColor
    } else {
        chip.layer?.backgroundColor = T.card2.cgColor
        chip.layer?.borderWidth = 1
        chip.layer?.borderColor = T.line.cgColor
    }
    // 主色底上的字：浅色主题用白，深色主题用近黑（强调色在深色下是浅灰）
    let ink: NSColor = primary ? (T.isDarkNow ? T.hex(0x0b0d12, 0x0b0d12) : .white) : T.tx2
    let l = tx(title, size: 11.5, weight: primary ? .semibold : .regular, color: ink)
    chip.addSubview(l)
    NSLayoutConstraint.activate([
        chip.heightAnchor.constraint(equalToConstant: 26),
        l.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 10),
        l.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -10),
        l.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
    ])
    if dim { chip.alphaValue = 0.5 }
    return chip
}

/// 工具行：日期 / 重建 / 发微信（网页版 `.bf-bar`）。
@MainActor
private func briefBar(_ hub: Hub) -> NSView {
    let busy = Hub.briefBusy
    let cur = Hub.briefDay.isEmpty ? (hub.brief?.day ?? "") : Hub.briefDay
    let pick = BriefDayPick(days: Array(hub.briefDays.prefix(8)), current: cur)
    pick.onPick = { d in Task { await hub.selectBriefDay(d) } }

    let rebuild = briefBtn(busy ? "重算中…" : "重建", dim: busy) {
        Task { await hub.rebuildBrief() }
    }
    // 关掉几段之后还写「发微信」会让人以为全都发 —— 跟网页版一样把条数带上
    let secs = hub.brief?.sections ?? []
    let willPush = secs.filter { $0.push != false }.count
    let send = briefBtn(willPush == secs.count ? "发微信" : "发微信 \(willPush)",
                        primary: true, dim: busy || secs.isEmpty) {
        Task { await hub.pushBrief() }
    }
    return hstack([pick, rebuild, send, spacer()], spacing: 7)
}

/// 一段 = 一个圆角小卡（网页版 `.bf-sec`）：序号圆标 + 标题 + 右对齐摘要 + 小喇叭 + 状态点，
/// 点一下展开正文。原来这些段是平铺的裸行，粗看像一列表格，跟网页版差着一层「卡片」。
@MainActor
private func briefSection(_ hub: Hub, _ s: BriefPayload.Section, number: Int?) -> NSView {
    let muted = s.push == false
    let key = "brief|\(s.id)"
    let open = Hub.expanded.contains(key)
    let lines = (s.lines ?? []).filter { !$0.isEmpty }
    let hasBody = !lines.isEmpty

    let box = PanelView()
    box.fill = T.card2
    box.border = T.line
    box.radius = 10
    box.dropShadow = false
    box.translatesAutoresizingMaskIntoConstraints = false

    // 序号圆标（`.bf-n`）：17×17、主色软底；关掉播报的那段变空心灰
    let numBox = PanelView()
    numBox.fill = muted ? .clear : T.priSoft
    numBox.border = muted ? T.line : nil
    numBox.radius = 8.5
    numBox.translatesAutoresizingMaskIntoConstraints = false
    let num = tx(number.map(String.init) ?? "·", size: 9.5, weight: .bold,
                 color: muted ? T.tx3 : T.pri)
    num.alignment = .center
    num.translatesAutoresizingMaskIntoConstraints = false
    numBox.addSubview(num)
    NSLayoutConstraint.activate([
        numBox.widthAnchor.constraint(equalToConstant: 17),
        numBox.heightAnchor.constraint(equalToConstant: 17),
        num.centerXAnchor.constraint(equalTo: numBox.centerXAnchor),
        num.centerYAnchor.constraint(equalTo: numBox.centerYAnchor),
    ])

    let title = tx(s.title, size: 12.5, weight: .semibold, color: muted ? T.tx2 : T.tx)
    let warn = s.badge == "warn"
    let head = tx(s.head ?? "—", size: 11, color: warn ? T.warn : T.tx3)
    head.alignment = .right
    // 摘要靠右但要让位：卡一窄，先把摘要截掉，不许把标题挤没
    head.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let horn = BriefHorn(push: !muted)
    horn.onTap = { Task { await hub.toggleBriefPush(s.id) } }

    let dot = PanelView()
    dot.fill = warn ? T.warn : T.ok
    dot.border = nil
    dot.radius = 3
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
    dot.heightAnchor.constraint(equalToConstant: 6).isActive = true

    let row = RowView(height: 34)
    row.fill([numBox, title, spacer(), head, horn, dot], spacing: 8)
    row.toolTip = hasBody ? (open ? "点一下收起来" : "点一下看这段的正文") : nil
    if hasBody { row.onClick = { hub.toggleExpanded(key) } }
    box.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: box.leadingAnchor),
        row.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        row.topAnchor.constraint(equalTo: box.topAnchor),
    ])
    // 摘要最宽只占段头的 56%（网页版 `.bf-s`）。这条**必须**等 head 和 box 都在树里
    // 再激活：跨视图约束在两边还没共同祖先时激活会抛异常，而异常被事件循环吞掉，
    // 表现是「窗口出来了，卡片只画到一半」—— 排查起来完全看不出是约束的锅。
    head.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor, multiplier: 0.56).isActive = true

    guard open, hasBody else {
        row.bottomAnchor.constraint(equalTo: box.bottomAnchor).isActive = true
        return box
    }
    // 展开：一条分隔线 + 缩进 35 的正文（左边界跟标题对齐，网页版 `.bf-l` 是 35px）。
    // 正文用**一个**多行标签整段画（网页版也是 `white-space: pre-wrap` 的一整块）：
    // 每行一个小标签塞进栈里时，AppKit 量不出换行后的高度，块会塌成 0 高 —— 只剩一条空白带。
    let sep = hairline(T.lineSoft)
    let para = NSMutableParagraphStyle()
    para.lineSpacing = 4          // 网页版 line-height 1.66
    para.paragraphSpacing = 0
    para.lineBreakMode = .byWordWrapping
    let attr = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [
        .font: T.font(12),
        .foregroundColor: T.tx2,
        .paragraphStyle: para,
    ])
    let text = NSTextField(wrappingLabelWithString: "")
    text.attributedStringValue = attr
    text.maximumNumberOfLines = 0
    text.preferredMaxLayoutWidth = 300      // 真宽在布局时由约束覆盖
    text.translatesAutoresizingMaskIntoConstraints = false
    sep.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(sep)
    box.addSubview(text)
    NSLayoutConstraint.activate([
        sep.topAnchor.constraint(equalTo: row.bottomAnchor),
        sep.leadingAnchor.constraint(equalTo: box.leadingAnchor),
        sep.trailingAnchor.constraint(equalTo: box.trailingAnchor),

        text.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 8),
        text.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 35),
        text.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
        text.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),
    ])
    return box
}

@MainActor
private func makeBriefCard(_ hub: Hub) -> NSView {
    let b = hub.brief
    // 卡头右边跟网页版一样报「昨天那天的账」：简报算的是昨天的数，日期让工具行那颗下拉去显
    let at = (b?.yest ?? "").count >= 10
        ? String((b?.yest ?? "").suffix(5)) + " 的账"
        : (b?.day ?? "")
    let (panel, body) = cardShell("每日简报", icon: CardCatalog.icon("brief"),
                                  trailing: tx(at, size: 10, color: T.tx3, mono: true))

    body.addArrangedSubview(briefBar(hub))

    let sections = b?.sections ?? []
    if sections.isEmpty {
        body.addArrangedSubview(tx("还没有简报。点「重建」算一份。", size: 11.5, color: T.tx3))
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(footBar("早上 8 点推微信", right: "0 段"))
        return panel
    }

    // 序号只看「会发的那几段」—— 关掉中间一段后，页面上的编号才跟手机收到的对得上
    var pn = 0
    let list = VStackFill([], spacing: 6)
    for s in sections {
        if s.push != false { pn += 1 }
        list.addArrangedSubview(briefSection(hub, s, number: s.push == false ? nil : pn))
    }
    body.addArrangedSubview(list)
    body.addArrangedSubview(hairline())
    let tail = Hub.briefSent.isEmpty
        ? "\(sections.count) 段"
        : "\(sections.count) 段 · \(Hub.briefSent)"
    body.addArrangedSubview(footBar("早上 8 点推微信", right: tail))
    return panel
}

// MARK: - AI 工作计划

/// 卡头那两颗小按钮（网页版 `.mini`：卡片底 + 细边 + 10.5px，19 高）。
/// 强调色默认是石墨灰，纯文字放卡头会像一句说明 —— 给个描边壳才像按钮。
@MainActor
private func planMini(_ title: String, tip: String,
                      onTap: @escaping (NSView) -> Void) -> NSView {
    let box = TapChip()
    box.toolTip = tip
    box.wantsLayer = true
    box.layer?.backgroundColor = T.cardBg.cgColor
    box.layer?.cornerRadius = 6
    box.layer?.borderWidth = 0.5
    box.layer?.borderColor = T.line.cgColor
    box.translatesAutoresizingMaskIntoConstraints = false
    let l = tx(title, size: 10.5, color: T.text2)
    box.addSubview(l)
    NSLayoutConstraint.activate([
        box.heightAnchor.constraint(equalToConstant: 19),
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    box.onTap = { [weak box] _ in
        guard let b = box else { return }
        onTap(b)
    }
    return box
}

/// 树末尾那条虚线框（网页版 `.pl-newproj`）：新建入口，也把卡下半截填得像一页纸。
@MainActor
private final class PlanNewBox: NSView {
    var onTap: (() -> Void)?
    private var hot = false {
        didSet {
            label.textColor = hot ? T.accent : T.text3
            needsDisplay = true
        }
    }
    private var tracking: NSTrackingArea?
    private let label = NSTextField(labelWithString: "＋ 新建计划")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.font = T.font(11)
        label.textColor = T.text3
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with e: NSEvent) { hot = true }
    override func mouseExited(with e: NSEvent) { hot = false }
    override func mouseUp(with e: NSEvent) { onTap?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        (hot ? T.priSoft : T.cardBg).setFill()
        p.fill()
        (hot ? T.priLine : T.line).setStroke()
        p.lineWidth = 1
        p.setLineDash([3, 3], count: 2, phase: 0)
        p.stroke()
    }
}

/// 收件箱「归位」那颗下拉菜单的回调落点（NSMenuItem 需要一个 target/action）。
/// 只做一件事：把 `representedObject`（项目 id，空串 = 新建计划）交回去。
@MainActor
private final class PlanPickSink: NSObject {
    static let shared = PlanPickSink()
    var onPick: ((String) -> Void)?
    @objc func fire(_ sender: NSMenuItem) {
        onPick?((sender.representedObject as? String) ?? "")
    }
}

/// 导入框的草稿要跨整卡重建活着（60 秒一轮刷新会重建），
/// 所以变更一律写回 `Hub.planImpDraft`。
@MainActor
private final class PlanDraftSink: NSObject, NSTextViewDelegate {
    static let shared = PlanDraftSink()
    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView else { return }
        Hub.planImpDraft = tv.string
    }
}

@MainActor
private func planToast(_ s: String) {
    let win = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible }
    Toast.show(s, in: win)
}

/// 把多级任务摊平（最多两层、最多 limit 条）。原生这张卡不滚，
/// 一个项目展开四行刚好，再多就把下面的项目挤没了。
private func planFlat(_ nodes: [PlanPayload.Task], depth: Int = 0,
                      into out: inout [(PlanPayload.Task, Int)], limit: Int) {
    for n in nodes {
        if out.count >= limit { return }
        out.append((n, depth))
        if depth < 2, let c = n.children, !c.isEmpty {
            planFlat(c, depth: depth + 1, into: &out, limit: limit)
        }
    }
}

@MainActor
private func makePlanCard(_ hub: Hub) -> NSView {
    let p = hub.plan
    let projects = p?.projects ?? []
    let done = p?.stat?.done ?? projects.reduce(0) { $0 + ($1.stat?.done ?? 0) }
    let total = p?.stat?.total ?? projects.reduce(0) { $0 + ($1.stat?.total ?? 0) }
    let pct = p?.stat?.pct ?? (total > 0 ? Int(Double(done) / Double(total) * 100) : 0)

    // 卡头右侧三件：同步 / 导入 / 147/171（网页版 #plSync / #plImportBtn / #plStat）
    let sync = planMini("同步", tip: "把未完成的计划推进 Agent 总线，别的 AI 就能读到") { _ in
        Task {
            let r = await hub.planAct(["action": "agent.export"], timeout: 60)
            if let e = r.error { planToast("同步失败：\(e)"); return }
            let n = r.raw["written"] as? Int ?? 0
            planToast(n > 0 ? "已同步 \(n) 条到 Agent 总线" : "全部已同步，没有新条目")
        }
    }
    let imp = planMini("导入", tip: "把 AI 写的长期计划表粘进来") { _ in
        Hub.planImpOpen.toggle()
        if !Hub.planImpOpen { Hub.planImpDraft = "" }
        hub.onChange?()
    }
    let statView = tx("\(done)/\(total)", size: 10, color: T.tx3, mono: true)
    statView.toolTip = "已完成 / 全部" + (p?.stat?.doneToday ?? 0 > 0 ? "　今日完成 \(p!.stat!.doneToday!)" : "")

    let (panel, body) = cardShell("AI 工作计划", icon: CardCatalog.icon("aiplan"),
                                  trailing: hstack([sync, imp, statView], spacing: 6))

    // ① 总进度条（网页版 `.pl-bar` 那条 4px 通栏）
    body.addArrangedSubview(BarView(value: Double(pct) / 100.0, tint: T.accent))

    // ② 导入面板：网页版展开时把树整个藏起来（一张卡塞不下「树 + 粘贴框」）
    if Hub.planImpOpen {
        let hint = tx("把 AI 写的长期计划整段粘进来：认得 # 标题、- [ ] 勾选、1. 编号，缩进会自动变成子任务。",
                      size: 10.5, color: T.tx3, lines: 2)
        body.addArrangedSubview(hint)

        let tv = NSTextView()
        tv.isRichText = false
        tv.font = T.font(11.5)
        tv.textColor = T.text
        tv.backgroundColor = T.cardBg
        tv.drawsBackground = true
        tv.string = Hub.planImpDraft
        tv.delegate = PlanDraftSink.shared
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true

        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = T.cardBg
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 7
        scroll.layer?.borderWidth = 0.5
        scroll.layer?.borderColor = T.line.cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        body.addArrangedSubview(scroll)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        let row = hstack([
            tx("导入后落在新项目里，任务会自动打进 Agent 总线", size: 9.5, color: T.tx3, lines: 1),
            spacer(),
            planMini("取消", tip: "收起，不导入") { _ in
                Hub.planImpOpen = false
                Hub.planImpDraft = ""
                hub.onChange?()
            },
            planMini("导入", tip: "按这份文本建一个新计划") { _ in
                let text = Hub.planImpDraft
                Task {
                    let err = await hub.planImport(text)
                    if let err { planToast(err); return }
                    Hub.planImpOpen = false
                    Hub.planImpDraft = ""
                    planToast("导进来了")
                    hub.onChange?()
                }
            },
        ], spacing: 6)
        body.addArrangedSubview(row)
        return panel
    }

    // ③ 树：项目行 +（展开时）子任务。整段套一个 spacing:1 的栈 ——
    //    直接往 body 里逐行 add，每行要吃一份 6pt 间距，九行就是 54pt 白缝。
    let tree = NSStackView(views: [])
    tree.orientation = .vertical
    tree.alignment = .leading
    tree.spacing = 1
    tree.translatesAutoresizingMaskIntoConstraints = false

    /// 卡高 8 格 = 546：卡头 ~40、进度条 5、收件箱 ~165，剩给树约 290。
    /// 留 30 给末尾「＋ 新建计划 / 还有 N 个」，其余按行算（折叠 28、展开再加四行子任务）。
    let cap: CGFloat = 230
    var used: CGFloat = 0
    var shown = 0

    for pr in projects {
        let key = "aiplan|\(pr.id)"
        let isOpen = Hub.expanded.contains(key)
        var kids: [(PlanPayload.Task, Int)] = []
        if isOpen { planFlat(pr.tasks ?? [], into: &kids, limit: 4) }
        let need = 28 + (isOpen ? CGFloat(kids.count) * 19 : 0)
        // 前三个无论多高都画（不能一展开就整张卡只剩一个项目）
        if shown >= 3 && used + need > cap { break }
        used += need
        shown += 1

        let caret = iconView(isOpen ? "chevron.down" : "chevron.right", size: 7.5, color: T.tx3)
        caret.setContentHuggingPriority(.required, for: .horizontal)
        let name = tx(pr.name, size: 12, weight: .semibold, color: T.tx)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var bits: [NSView] = [caret, name, spacer()]
        // token 徽章：网页版 > 5 亿是主色，否则灰；没绑定的那个「未绑定」只在悬停显，
        // 原生没悬停态，干脆不画（免得十几个项目全是灰字）
        if let tk = pr.usage?.tok, tk > 0 {
            bits.append(tagView(mNum(Double(tk)), tone: tk > 500_000_000 ? T.accent : T.tx3))
        }
        let pDone = pr.stat?.done ?? (pr.tasks ?? []).filter { $0.done == true }.count
        let pTotal = pr.stat?.total ?? (pr.tasks ?? []).count
        bits.append(tx("\(pDone)/\(pTotal)", size: 10, color: T.tx3, mono: true))

        let row = RowView(height: 27)
        row.fill(bits, spacing: 6)
        row.toolTip = isOpen ? "点一下收起来" : "点一下看这一项的子任务"
        row.onClick = { hub.toggleExpanded(key) }
        tree.addArrangedSubview(row)
        // 宽度约束必须等它进了树（有共同祖先）再加，否则 AppKit 抛异常被事件循环吞掉
        row.widthAnchor.constraint(equalTo: tree.widthAnchor).isActive = true

        guard isOpen else { continue }
        for (t, d) in kids {
            let mark = iconView(t.done == true ? "checkmark.square.fill" : "square",
                                size: 9.5, color: t.done == true ? T.ok : T.tx3)
            mark.setContentHuggingPriority(.required, for: .horizontal)
            let indent = NSView()
            indent.translatesAutoresizingMaskIntoConstraints = false
            indent.widthAnchor.constraint(equalToConstant: CGFloat(d) * 11 + 10).isActive = true
            let title = tx(t.t, size: 10.5, color: t.done == true ? T.tx3 : T.tx2, lines: 1)
            title.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            var kb: [NSView] = [indent, mark, title, spacer()]
            if let due = t.due, !due.isEmpty { kb.append(tx(String(due.suffix(5)), size: 9.5, color: T.tx3)) }
            let krow = RowView(height: 19)
            krow.fill(kb, spacing: 5)
            krow.toolTip = t.done == true ? "点一下标回未完成" : "点一下打钩"
            krow.onClick = {
                Task {
                    let r = await hub.planAct(["action": "task.toggle", "proj": pr.id,
                                               "id": t.id, "done": t.done != true])
                    if let e = r.error { planToast("没改成：\(e)") }
                }
            }
            tree.addArrangedSubview(krow)
            krow.widthAnchor.constraint(equalTo: tree.widthAnchor).isActive = true
        }
    }

    if projects.isEmpty {
        tree.addArrangedSubview(tx("还没有计划。点右上「导入」把 AI 写的表粘进来，或在下面直接写一条。",
                                   size: 11, color: T.tx3, lines: 2))
    }
    body.addArrangedSubview(tree)
    tree.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

    // ④ 新建计划：虚线框 → 点开变成输入行（网页版 .pl-newproj / .pl-newrow）
    if Hub.planNewOpen {
        body.addArrangedSubview(inputRow(placeholder: "新计划的名字", action: "建") { name in
            Task {
                let r = await hub.planAct(["action": "proj.add", "name": name])
                if let e = r.error { planToast("没建成：\(e)"); return }
                Hub.planNewOpen = false
                planToast("建好了")
                hub.onChange?()
            }
        })
    } else {
        let nb = PlanNewBox()
        nb.onTap = {
            Hub.planNewOpen = true
            hub.onChange?()
        }
        body.addArrangedSubview(nb)
    }
    if projects.count > shown {
        let rest = tx("还有 \(projects.count - shown) 个项目 · 打开网页看全部",
                      size: 9.5, color: T.tx3)
        // 这一行被压成半截过一次：整卡塞满时 AppKit 先砍它。给成必需。
        rest.setContentCompressionResistancePriority(.required, for: .vertical)
        body.addArrangedSubview(rest)
    }

    // ⑤ 收件箱（网页版 `.pl-inbox` 贴底）：自由添加 + AI 归位 + 每条「归位 / ×」+ 输入行
    body.addArrangedSubview(hairline(T.line))
    let inbox = p?.inbox ?? []
    let ibHead = hstack([
        tx("自由添加", size: 11, weight: .semibold, color: T.tx2),
        tx(inbox.isEmpty ? "" : "\(inbox.count) 条待归位", size: 10, color: T.tx3),
        spacer(),
        planMini(Hub.planTriageBusy ? "判断中…" : "AI 归位",
                 tip: "拿不准归哪的，让本机模型判一下") { _ in
            guard !Hub.planTriageBusy else { return }
            Hub.planTriageBusy = true
            hub.onChange?()
            Task {
                let msg = await hub.planTriage()
                Hub.planTriageBusy = false
                if let msg { planToast(msg) }
                hub.onChange?()
            }
        },
    ], spacing: 6)
    body.addArrangedSubview(ibHead)

    for it in inbox.prefix(2) {
        // 标题单独一行（长句要折两行），下面一行放「为什么这么建议 + 归位 + ×」——
        // 挤在同一行里，418 宽会把这句话截成「换别的大模型…」看不出是什么。
        let lineOne = tx(it.t, size: 11, color: T.tx2, lines: 2)
        // 多行标题在 NSStackView 里最容易被压成 0 高（卡一挤，AppKit 先砍它）——
        // 这是这张卡里唯一不能少的字，给成必需。
        lineOne.setContentCompressionResistancePriority(.required, for: .vertical)
        body.addArrangedSubview(lineOne)
        var meta: [NSView] = []
        if let why = it.hint?.why, !why.isEmpty {
            let w = tx(why + (it.hint?.ai == true ? "　· 模型判断" : ""), size: 9.5, color: T.tx3, lines: 1)
            w.setContentCompressionResistancePriority(.required, for: .vertical)
            w.lineBreakMode = .byTruncatingTail
            w.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meta.append(w)
        }
        meta.append(spacer())
        meta.append(planMini("归位", tip: "放进某个计划，或新建一个") { anchor in
            planAssignMenu(from: anchor, item: it, hub: hub)
        })
        meta.append(planMini("×", tip: "删掉这条") { _ in
            Task { _ = await hub.planAct(["action": "inbox.del", "id": it.id]) }
        })
        body.addArrangedSubview(hstack(meta, spacing: 5))
    }
    if inbox.count > 2 {
        body.addArrangedSubview(tx("还有 \(inbox.count - 2) 条 · 打开网页归位", size: 9.5, color: T.tx3))
    }

    body.addArrangedSubview(inputRow(placeholder: "不知道归哪个子任务？写在这里，回车", action: "加") { text in
        Task {
            let r = await hub.planAct(["action": "inbox.add", "text": text])
            if let e = r.error { planToast("没加上：\(e)") }
        }
    })
    return panel
}

/// 「归位」下拉：先选项目（或「新建一个计划」），再把这条原文放进去。
/// 网页版还要再选一条父任务、改标题；原生先给最常用的一步 —— 归到项目下当一条新任务，
/// 标题就是它的原文（服务端拿不到标题时会自动取原文）。
@MainActor
private func planAssignMenu(from anchor: NSView, item: PlanPayload.Inbox, hub: Hub) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let ps = hub.plan?.projects ?? []
    for p in ps {
        let mi = NSMenuItem(title: p.name, action: #selector(PlanPickSink.fire(_:)), keyEquivalent: "")
        mi.target = PlanPickSink.shared
        mi.representedObject = p.id
        menu.addItem(mi)
    }
    if !ps.isEmpty { menu.addItem(.separator()) }
    let nw = NSMenuItem(title: "＋ 新建一个计划", action: #selector(PlanPickSink.fire(_:)),
                        keyEquivalent: "")
    nw.target = PlanPickSink.shared
    nw.representedObject = ""
    menu.addItem(nw)

    let title = (item.hint?.task?.isEmpty == false) ? item.hint!.task! : item.t
    PlanPickSink.shared.onPick = { pid in
        Task {
            let r = await hub.planAct(["action": "inbox.assign", "id": item.id,
                                       "proj": pid, "parent": "", "title": title])
            if let e = r.error { planToast("没归成：\(e)") }
            else { planToast(pid.isEmpty ? "建了新计划" : "归进去了") }
        }
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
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
    case "uptime": return makeUptimeCard(hub)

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

    // Agent 监控页剩下的十七张（网页版 `?v=host` 一共 18 张）
    case "wbtasks": return makeWbTasksCard(hub)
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
