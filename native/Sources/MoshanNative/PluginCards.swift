import AppKit

// 巡检页 / Agent 监控页那批卡（2026-12-02）。
//
// 起因：这两页原生化时只画了三张（这台机器 / 服务网格 / 巡检项），
// 网页版 `?v=ops` 有 12 张、`?v=host` 有 17 张 —— 用户一眼就看出「很多卡片丢了」。
//
// 这一批卡的数据全在四份 JSON 里，不需要另开接口：
//   · `/api/overview`  → Hub.overviewRaw（机器 / 规格 / 进程 / token / 计费 / 每日曲线）
//   · `/api/workstat`  → Hub.workstatRaw（180 天账本：提示词 / 时长 / 分 agent / 热力）
//   · `/api/pulse`     → Hub.pulseRaw（知识地层）
//   · `/api/inspect/state` → Hub.inspectRaw（巡检结果）
//   · `/api/dash`      → hub.dash（服务 / 磁盘 / 风暴看门狗）
//
// 取值一律手取（`cj*` 这几个小件），不用 Decodable：这些接口字段随业务长，
// 少一个字段不该让整张卡变成空白。

// MARK: - 取值

private func cjD(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
private func cjA(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }

private func cjS(_ d: [String: Any], _ k: String, _ def: String = "") -> String {
    if let s = d[k] as? String, !s.isEmpty { return s }
    if let n = d[k] as? NSNumber { return n.stringValue }
    return def
}

private func cjN(_ d: [String: Any], _ k: String) -> Double {
    if let n = d[k] as? NSNumber { return n.doubleValue }
    if let s = d[k] as? String { return Double(s) ?? 0 }
    return 0
}

private func cjB(_ d: [String: Any], _ k: String) -> Bool {
    if let b = d[k] as? Bool { return b }
    if let n = d[k] as? NSNumber { return n.boolValue }
    return false
}

/// 12.3k / 3.4M / 1.2G 这种
private func mNum(_ v: Double) -> String {
    if v >= 1_000_000_000 { return String(format: "%.2fB", v / 1_000_000_000) }
    if v >= 1_000_000 { return String(format: "%.2fM", v / 1_000_000) }
    if v >= 10_000 { return String(format: "%.1fk", v / 1000) }
    return String(format: "%.0f", v)
}

/// 秒 → 「3 小时 12 分」
private func mDur(_ sec: Double) -> String {
    guard sec > 0 else { return "—" }
    if sec < 60 { return String(format: "%.0f 秒", sec) }
    if sec < 3600 { return String(format: "%.0f 分", sec / 60) }
    let h = Int(sec / 3600), m = Int(sec.truncatingRemainder(dividingBy: 3600) / 60)
    return m > 0 ? "\(h) 小时 \(m) 分" : "\(h) 小时"
}

/// 「2026-12-02」→「12-02」
private func mShort(_ d: String) -> String { d.count >= 10 ? String(d.dropFirst(5)) : d }

// MARK: - 小件

/// 一个大数 + 小标签（卡片顶上那排）
@MainActor
private func mKpi(_ label: String, _ value: String, tone: NSColor = T.text, hint: String = "") -> NSView {
    var rows: [NSView] = [tx(value, size: 17, weight: .semibold, color: tone, mono: true),
                          tx(label, size: 10.5, color: T.text3)]
    if !hint.isEmpty { rows.append(tx(hint, size: 9.5, color: T.text3)) }
    return vstack(rows, spacing: 1)
}

/// 一排等宽 KPI
@MainActor
private func mKpiRow(_ items: [NSView]) -> NSView {
    let s = NSStackView(views: items)
    s.orientation = .horizontal
    s.spacing = 14
    s.alignment = .top
    s.distribution = .fillEqually
    return s
}

/// 「名字 —— 值」一行，可带状态点
@MainActor
private func mLine(_ name: String, right: String = "", dot: Bool? = nil,
                   tone: NSColor = T.text) -> NSView {
    var left: [NSView] = []
    if let dot {
        let d = DotView(on: dot)
        d.translatesAutoresizingMaskIntoConstraints = false
        d.widthAnchor.constraint(equalToConstant: 7).isActive = true
        d.heightAnchor.constraint(equalToConstant: 7).isActive = true
        left.append(d)
    }
    left.append(tx(name, size: 11.5, color: tone))
    let row = hstack(left + [spacer(), tx(right, size: 10.5, color: T.text3, mono: true)], spacing: 7)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 21).isActive = true
    return row
}

/// 带名字的细条（进程榜 / 耗时榜用）
@MainActor
private func mBarRow(_ name: String, _ value: Double, _ maxV: Double,
                     right: String, tint: NSColor = T.pri) -> NSView {
    let track = NSView()
    track.wantsLayer = true
    track.layer?.backgroundColor = T.lineSoft.cgColor
    track.layer?.cornerRadius = 2.5
    track.translatesAutoresizingMaskIntoConstraints = false
    track.heightAnchor.constraint(equalToConstant: 5).isActive = true
    let fill = NSView()
    fill.wantsLayer = true
    fill.layer?.backgroundColor = tint.cgColor
    fill.layer?.cornerRadius = 2.5
    fill.translatesAutoresizingMaskIntoConstraints = false
    track.addSubview(fill)
    let k = max(0.004, min(1, maxV <= 0 ? 0 : value / maxV))
    NSLayoutConstraint.activate([
        fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
        fill.topAnchor.constraint(equalTo: track.topAnchor),
        fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
        fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: k),
    ])
    let nm = tx(name, size: 11, color: T.text2)
    nm.widthAnchor.constraint(equalToConstant: 104).isActive = true
    let vv = tx(right, size: 10.5, color: T.text3, mono: true)
    vv.widthAnchor.constraint(equalToConstant: 94).isActive = true
    vv.alignment = .right
    return hstack([nm, track, vv], spacing: 8)
}

/// 灰底空状态的一句话
@MainActor
private func mEmpty(_ s: String) -> NSView {
    tx(s, size: 11.5, color: T.text3, lines: 0)
}

/// 圆形/方块热度格（活跃度日历）
final class HeatGrid: NSView {
    /// (ai 秒, human 秒)
    var cells: [(Double, Double)] = []
    var cols = 26

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 58)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !cells.isEmpty else { return }
        let rows = 7
        let gap: CGFloat = 2
        let w = max(2, (bounds.width - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let h = max(2, (bounds.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
        let maxV = max(cells.map { $0.0 + $0.1 }.max() ?? 0, 1)
        for (i, c) in cells.enumerated() {
            let col = i / rows, row = i % rows
            guard col < cols else { break }
            let v = (c.0 + c.1) / maxV
            let r = NSRect(x: CGFloat(col) * (w + gap), y: CGFloat(row) * (h + gap),
                           width: w, height: h)
            let a: CGFloat = v <= 0.001 ? 0.10 : min(0.95, 0.22 + v * 0.8)
            T.pri.withAlphaComponent(a).setFill()
            NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

/// 24 根柱（分小时 / 内存曲线）
final class HourBars: NSView {
    /// (标签, 值) —— 值为 nil 的那根画成浅色
    var values: [(String, Double)] = []
    var tint: NSColor = T.pri
    var showLabels = true
    var height: CGFloat = 78

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else { return }
        let maxV = max(values.map { $0.1 }.max() ?? 0, 0.0001)
        let n = values.count
        let gap: CGFloat = 2
        let w = max(2, (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n))
        let base = bounds.height - (showLabels ? 13 : 2)
        for (i, it) in values.enumerated() {
            let h = CGFloat(it.1 / maxV) * max(1, base - 4)
            let x = CGFloat(i) * (w + gap)
            let r = NSRect(x: x, y: base - max(h, 2), width: w, height: max(h, 2))
            tint.withAlphaComponent(it.1 > 0 ? 0.85 : 0.14).setFill()
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
            if showLabels, i % 4 == 0 {
                let attr: [NSAttributedString.Key: Any] = [
                    .font: T.font(8.5), .foregroundColor: T.text3,
                ]
                NSAttributedString(string: it.0, attributes: attr)
                    .draw(at: NSPoint(x: x, y: base + 1))
            }
        }
    }
}

// MARK: - 巡检页

/// 这台机器：磁盘 / 内存 / 负载 / CPU / 网络 / 功耗
@MainActor
func makeHwKpiCard(_ hub: Hub) -> NSView {
    let m = cjD(hub.overviewRaw["machine"])
    let disk = cjD(m["disk"])
    let mem = cjD(m["mem"])
    let load = (m["load"] as? [NSNumber])?.map { $0.doubleValue } ?? []
    let power = cjD(m["power"])
    let net = cjD(m["net"])
    let gpu = cjD(m["gpu"])

    let diskPct = cjN(disk, "disk_pct")
    let memPct = cjN(mem, "mem_pct")
    let cpu = cjN(m, "cpu_pct")
    let load1 = load.first ?? 0
    let cpus = Int(cjN(m, "cpus"))

    let (panel, body) = cardShell("这台机器", icon: "desktopcomputer",
                                  trailing: tx(cpus > 0 ? "\(cpus) 核" : "", size: 10.5,
                                               color: T.text3, mono: true))
    guard !m.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到机器状态（/api/overview 无响应）"))
        return panel
    }

    func tone(_ v: Double) -> NSColor { v >= 92 ? T.bad : (v >= 80 ? T.warn : T.ok) }

    body.addArrangedSubview(mKpiRow([
        mKpi("CPU", String(format: "%.0f%%", cpu), tone: tone(cpu)),
        mKpi("磁盘", String(format: "%.0f%%", diskPct), tone: tone(diskPct)),
        mKpi("内存", String(format: "%.0f%%", memPct), tone: tone(memPct)),
        mKpi("负载", String(format: "%.2f", load1)),
        mKpi("功耗", String(format: "%.0f W", cjN(power, "watts"))),
    ]))
    body.addArrangedSubview(BarView(value: diskPct / 100, tint: tone(diskPct)))
    body.addArrangedSubview(BarView(value: memPct / 100, tint: tone(memPct)))

    let free = cjN(disk, "free_gb"), total = cjN(disk, "total_gb")
    let used = cjN(mem, "mem_gb"), mtot = cjN(mem, "mem_total_gb")
    var bits: [String] = []
    if total > 0 { bits.append(String(format: "磁盘 %.0f/%.0fG（可用 %.0fG）", total - free, total, free)) }
    if mtot > 0 { bits.append(String(format: "内存 %.1f/%.0fG", used, mtot)) }
    if cjN(gpu, "used_gb") > 0 { bits.append(String(format: "GPU %.1fG · %.0f%%", cjN(gpu, "used_gb"), cjN(gpu, "util_pct"))) }
    if cjN(m, "uptime_h") > 0 {
        let h = cjN(m, "uptime_h")
        bits.append("已运行 " + (h >= 24 ? String(format: "%.0f 天 %.0f 小时", h / 24, h.truncatingRemainder(dividingBy: 24)) : String(format: "%.0f 小时", h)))
    }
    if !bits.isEmpty {
        body.addArrangedSubview(tx(bits.joined(separator: " · "), size: 10.5, color: T.text3, lines: 2))
    }
    if cjN(net, "in_bps") > 0 || cjN(net, "out_bps") > 0 {
        body.addArrangedSubview(tx(String(format: "网络 ↓ %@/s · ↑ %@/s",
                                         mNum(cjN(net, "in_bps")), mNum(cjN(net, "out_bps"))),
                                  size: 10.5, color: T.text3))
    }
    return panel
}

/// 机器规格：型号 / 芯片 / 内存 / 系统 / 装了什么
@MainActor
func makeMspecCard(_ hub: Hub) -> NSView {
    let sp = cjD(hub.overviewRaw["spec"])
    let os = cjD(sp["os"]), model = cjD(sp["model"]), chip = cjD(sp["chip"])
    let cpu = cjD(sp["cpu"]), gpu = cjD(sp["gpu"]), mem = cjD(sp["mem"]), disk = cjD(sp["disk"])
    let inst = cjD(hub.overviewRaw["installed"])
    let units = cjD(hub.overviewRaw["units"])

    let (panel, body) = cardShell("机器规格", icon: "cpu",
                                  trailing: tx(cjS(chip, "name"), size: 10.5, color: T.text3))
    guard !sp.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到规格（/api/overview 还在扫）"))
        return panel
    }

    body.addArrangedSubview(tx(cjS(model, "name"), size: 14, weight: .semibold))
    var rows: [String] = []
    if !cjS(chip, "name").isEmpty {
        var c = cjS(chip, "name")
        if cjN(chip, "nm") > 0 { c += String(format: " · %d nm", Int(cjN(chip, "nm"))) }
        if cjN(chip, "bw_gbs") > 0 { c += " · 带宽 \(Int(cjN(chip, "bw_gbs"))) GB/s" }
        rows.append("芯片　\(c)")
    }
    if cjN(cpu, "cores") > 0 {
        rows.append("CPU　\(Int(cjN(cpu, "cores"))) 核（\(Int(cjN(cpu, "perf"))) 性能 + \(Int(cjN(cpu, "eff"))) 能效）· L2 \(Int(cjN(cpu, "l2_mb")))MB")
    }
    if cjN(mem, "total_gb") > 0 {
        rows.append("内存　\(Int(cjN(mem, "total_gb"))) GB \(cjS(mem, "type"))")
    }
    if cjN(gpu, "cores") > 0 {
        rows.append("图形　\(Int(cjN(gpu, "cores"))) 核 · \(cjS(gpu, "metal"))")
    }
    if !cjS(disk, "ssd").isEmpty {
        rows.append("磁盘　\(cjS(disk, "ssd")) · \(Int(cjN(disk, "total_gb"))) GB")
    }
    if !cjS(os, "name").isEmpty {
        rows.append("系统　\(cjS(os, "name")) \(cjS(os, "ver"))（\(cjS(os, "build"))）")
    }
    rows.append("机身　\(cjS(model, "id")) · \(cjS(model, "number"))")
    for r in rows { body.addArrangedSubview(tx(r, size: 11.5, color: T.text2)) }

    let apps = (inst["apps"] as? [Any])?.count ?? 0
    let leaves = (inst["leaves"] as? [Any])?.count ?? 0
    let cask = (inst["cask"] as? [Any])?.count ?? 0
    let users = (units["user"] as? [Any])?.count ?? 0
    let global = (units["global"] as? [Any])?.count ?? 0
    let daemon = (units["daemon"] as? [Any])?.count ?? 0
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(tx("装了　\(apps) 个应用 · \(leaves) 个命令 · \(cask) 个 brew 包", size: 10.5, color: T.text3))
    body.addArrangedSubview(tx("常驻　\(users + global + daemon) 个服务（用户 \(users) / 全局 \(global) / 守护 \(daemon)）",
                               size: 10.5, color: T.text3))
    return panel
}

/// 磁盘文件：主盘 + 各外挂卷
@MainActor
func makeDiskBrowseCard(_ hub: Hub) -> NSView {
    let m = cjD(hub.overviewRaw["machine"])
    let main = cjD(m["disk"])
    let extra = cjA(m["extra_disks"])
    let d = hub.dash?.disk
    let (panel, body) = cardShell("磁盘文件", icon: "internaldrive",
                                  trailing: tx(d?.freeH.map { "可用 \($0)" } ?? "", size: 10.5,
                                               color: T.text3, mono: true))

    if main.isEmpty && extra.isEmpty {
        body.addArrangedSubview(mEmpty("没读到磁盘信息"))
        return panel
    }
    func tone(_ v: Double) -> NSColor { v >= 92 ? T.bad : (v >= 85 ? T.warn : T.accent) }

    if !main.isEmpty {
        let pct = cjN(main, "disk_pct")
        body.addArrangedSubview(mLine("系统盘",
                                      right: String(format: "%.0f%% · %.0f/%.0fG",
                                                    pct, cjN(main, "used_gb"), cjN(main, "total_gb"))))
        body.addArrangedSubview(BarView(value: pct / 100, tint: tone(pct)))
    }
    // 只列像样的卷：挂载点那些 0.1G 的 dmg 安装盘不算
    let vols = extra.filter { cjN($0, "total_gb") >= 1 }
    for v in vols {
        let pct = cjN(v, "disk_pct")
        let name = cjS(v, "name", cjS(v, "mount"))
        let free = cjN(v, "free_gb")
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(mLine(name, right: String(format: "%.0f%% · 可用 %.0fG", pct, free),
                                      tone: pct >= 90 ? T.warn : T.text))
        body.addArrangedSubview(BarView(value: pct / 100, tint: tone(pct)))
    }
    if vols.count < extra.count {
        body.addArrangedSubview(tx("另有 \(extra.count - vols.count) 个安装盘 / 小卷没列", size: 10, color: T.text3))
    }
    return panel
}

/// 巡检日志：上次结果 + 检查项 + 跑一轮 / 自愈
@MainActor
func makeInspLogCard(_ hub: Hub) -> NSView {
    let repair = cjD(hub.inspectRaw["repair"])
    let res = cjD(repair["result"])
    let running = cjB(repair, "running")
    let at = cjS(res, "at", cjS(repair, "at", "—"))
    let pass = Int(cjN(res, "checks_passed"))
    let total = Int(cjN(res, "checks_total"))
    let failed = Int(cjN(res, "failed"))

    let (panel, body) = cardShell("巡检日志", icon: "doc.text.magnifyingglass",
                                  trailing: tx(at, size: 10.5, color: T.text3, mono: true))

    if total == 0 {
        body.addArrangedSubview(mEmpty(cjS(repair, "error", "还没跑过巡检")))
    } else {
        body.addArrangedSubview(mKpiRow([
            mKpi("通过项", "\(pass)/\(total)", tone: failed > 0 ? T.warn : T.ok),
            mKpi("失败", "\(failed)", tone: failed > 0 ? T.bad : T.text),
            mKpi("待手工", "\(Int(cjN(res, "manual")))"),
            mKpi("自愈修复", "\(Int(cjN(res, "fixed")))"),
        ]))
        body.addArrangedSubview(hairline())
        let items = cjA(res["items"])
        let unresolved = cjA(res["unresolved"])
        if items.isEmpty && unresolved.isEmpty {
            body.addArrangedSubview(mLine("没有待处理项", right: "全绿", dot: true))
        } else {
            for it in items.prefix(6) {
                body.addArrangedSubview(mLine(cjS(it, "name", cjS(it, "id", "未命名项")),
                                              right: cjS(it, "detail"), dot: false, tone: T.warn))
            }
            for it in unresolved.prefix(6) {
                body.addArrangedSubview(mLine(cjS(it, "name", cjS(it, "id", "待处理")),
                                              right: cjS(it, "detail")))
            }
        }
        let report = cjS(res, "report")
        if !report.isEmpty {
            body.addArrangedSubview(tx("报告　\((report as NSString).lastPathComponent)",
                                       size: 10, color: T.text3))
        }
    }

    let run = BlockButton(running ? "正在巡检…" : "跑一轮") { Task { await PluginActions.inspect(hub, heal: false) } }
    let heal = BlockButton("巡检并自愈") { Task { await PluginActions.inspect(hub, heal: true) } }
    run.isEnabled = !running
    heal.isEnabled = !running
    body.addArrangedSubview(hstack([run, heal, spacer()], spacing: 14))
    return panel
}

/// 巡检页 / 监控页上那几个「点一下就跑」的动作
@MainActor
enum PluginActions {
    static func inspect(_ hub: Hub, heal: Bool) async {
        _ = try? await hub.api.post("/api/inspect/run", json: ["heal": heal], timeout: 120)
        await hub.loadExtras()
    }
    static func open(_ path: String) {
        let cfg = MoshanConfig.load()
        guard let u = URL(string: "http://127.0.0.1:\(cfg.localPort)\(path)") else { return }
        NSWorkspace.shared.open(u)
    }
}

/// 系统地图：这台机器上都有哪些层、各自活没活
@MainActor
func makeSysmapCard(_ hub: Hub) -> NSView {
    let svcs = hub.dash?.services ?? []
    let (panel, body) = cardShell("系统地图", icon: "map",
                                  trailing: tx("\(svcs.filter { $0.up == true }.count)/\(svcs.count) 在线",
                                               size: 10.5, color: T.text3, mono: true))
    guard !svcs.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到服务清单"))
        return panel
    }
    // 中台 / 巡检 / 虫巢这几层是「常驻」的，先单列一行；其余是插件入口。
    let core = svcs.filter { s in
        ["pocket", "inspect", "nest", "gateway", "hostwork"].contains(s.id)
    }
    let others = svcs.filter { s in !core.contains(where: { $0.id == s.id }) }

    func grid(_ list: [DashService]) -> NSView {
        let half = (list.count + 1) / 2
        let left = Array(list.prefix(half)), right = Array(list.dropFirst(half))
        let rows = (0..<half).map { i -> NSView in
            let cells: [NSView] = [
                i < left.count ? sysCell(left[i]) : spacer(),
                i < right.count ? sysCell(right[i]) : spacer(),
            ]
            let row = hstack(cells, spacing: 10)
            row.distribution = .fillEqually
            return row
        }
        return vstack(rows, spacing: 4, align: .width)
    }

    body.addArrangedSubview(tx("常驻层", size: 10.5, weight: .semibold, color: T.text3))
    body.addArrangedSubview(grid(core.isEmpty ? Array(svcs.prefix(5)) : core))
    if !others.isEmpty {
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(tx("插件层 · 用到才启动", size: 10.5, weight: .semibold, color: T.text3))
        body.addArrangedSubview(grid(others))
    }
    return panel
}

@MainActor
private func sysCell(_ s: DashService) -> NSView {
    let on = s.up == true
    let nm = tx(s.name, size: 11, color: on ? T.text2 : T.text3)
    let port = tx(s.port.map { ":\($0)" } ?? "", size: 9.5, color: T.text3, mono: true)
    return hstack([DotView(on: on), nm, spacer(), port], spacing: 5)
}

/// 功能文档：三张底图的入口
@MainActor
func makeFdocsCard(_ hub: Hub) -> NSView {
    let (panel, body) = cardShell("功能文档", icon: "book",
                                  trailing: tx("三张底图", size: 10.5, color: T.text3))
    body.addArrangedSubview(tx("这套系统自己的说明书：有哪些东西、怎么实现、名字什么意思。",
                               size: 11, color: T.text3, lines: 2))
    let docs: [(String, String, String, String)] = [
        ("全景", "panorama", "功能全景图", "七层架构 · 22 个模块 · 端口与数据域"),
        ("实现", "impl", "实现原理", "88 条要点 · 41 条踩坑 · 流程与降级路径"),
        ("释义", "gloss", "功能与名称释义", "22 条定义 · 33 个名词 · 命名约定"),
    ]
    for d in docs {
        let row = RowView(height: 34)
        let k = tx(d.0, size: 10, weight: .semibold, color: T.pri)
        k.widthAnchor.constraint(equalToConstant: 30).isActive = true
        let t = vstack([tx(d.2, size: 11.5), tx(d.3, size: 9.5, color: T.text3)], spacing: 1)
        row.fill([k, t, spacer(), tx("打开 ↗", size: 10, color: T.text3)], spacing: 8)
        row.onClick = { PluginActions.open("/docs/\(d.1)") }
        body.addArrangedSubview(row)
    }
    return panel
}

/// 风暴看门狗：机器是不是被一堆终端/渲染进程拖住了
@MainActor
func makeStormCard(_ hub: Hub) -> NSView {
    let st = hub.dash?.storm
    let now = st?.nowMb ?? 0
    let base = st?.baseMb ?? 0
    let thr = st?.thresholdMb ?? 0
    let items = st?.items ?? []
    let sampled = st?.sampled ?? false
    let (panel, body) = cardShell("风暴看门狗", icon: "shield.lefthalf.filled",
                                  trailing: tx(st?.at ?? "", size: 10.5, color: T.text3, mono: true))
    guard st != nil else {
        body.addArrangedSubview(mEmpty("没读到看门狗账本（dash 里没有 storm 段）"))
        return panel
    }
    let hot = thr > 0 && now >= thr
    body.addArrangedSubview(hstack([
        tx(String(format: "%.1f", now), size: 22, weight: .semibold,
           color: hot ? T.bad : T.text, mono: true),
        tx("MB 当前", size: 10.5, color: T.text3),
        spacer(),
        tx(thr > 0 ? String(format: "基线 %.1f · 阈值 %.0f", base, thr) : String(format: "基线 %.1f", base),
           size: 10.5, color: T.text3, mono: true),
    ], spacing: 6))
    if !sampled { body.addArrangedSubview(tx("这一轮没采到样", size: 10.5, color: T.warn)) }
    if items.isEmpty {
        body.addArrangedSubview(mLine("最近没出事", right: "狗在睡觉", dot: true))
    } else {
        for it in items.prefix(8) {
            body.addArrangedSubview(mLine(it.name ?? it.n ?? "—",
                                          right: String(format: "%.0f MB · %@", it.mb ?? 0, it.at ?? ""),
                                          dot: false, tone: T.warn))
        }
    }
    body.addArrangedSubview(tx("每 5 分钟扫一遍进程采样，超阈值才抬头；没出事时它只是一只趴着的狗。",
                               size: 9.5, color: T.text3, lines: 2))
    return panel
}

/// 进程消耗：CPU / 内存两个榜
@MainActor
func makeHwProcCard(_ hub: Hub) -> NSView {
    let apps = cjA(hub.overviewRaw["apps"])
    let (panel, body) = cardShell("进程消耗", icon: "chart.bar",
                                  trailing: tx("\(apps.count) 个进程", size: 10.5, color: T.text3, mono: true))
    guard !apps.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到进程表（/api/overview 还在扫）"))
        return panel
    }
    let byCpu = apps.sorted { cjN($0, "cpu") > cjN($1, "cpu") }.prefix(6)
    let byMem = apps.sorted { cjN($0, "mem") > cjN($1, "mem") }.prefix(6)
    let maxCpu = byCpu.map { cjN($0, "cpu") }.max() ?? 1
    let maxMem = byMem.map { cjN($0, "mem") }.max() ?? 1

    body.addArrangedSubview(tx("CPU 前 6", size: 10.5, weight: .semibold, color: T.text3))
    for a in byCpu {
        body.addArrangedSubview(mBarRow(cjS(a, "name", "—"), cjN(a, "cpu"), maxCpu,
                                        right: String(format: "%.1f%%", cjN(a, "cpu"))))
    }
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(tx("内存前 6", size: 10.5, weight: .semibold, color: T.text3))
    for a in byMem {
        body.addArrangedSubview(mBarRow(cjS(a, "name", "—"), cjN(a, "mem"), maxMem,
                                        right: String(format: "%.0f MB", cjN(a, "mem")),
                                        tint: T.ok))
    }
    return panel
}

/// 今天内存曲线：近 24 个点的内存占用
@MainActor
func makeHwMemDayCard(_ hub: Hub) -> NSView {
    let series = cjD(hub.overviewRaw["series"])
    // series.mem 是 ["MM-DD HH:MM", 值] 的数组，按小时采样 —— 取最后 24 个点就是这一天的曲线。
    // （以前读 daily[].hourly_mem，可 daily 是「有账的那天」的聚合，今天还没结账时它是空的，
    //  卡片就显示「今天还没有采样」—— 明明 series 里一直有点。）
    let raw = (series["mem"] as? [[Any]]) ?? []
    let pts: [(String, Double)] = raw.compactMap { r in
        guard r.count >= 2, let k = r[0] as? String,
              let v = (r[1] as? NSNumber)?.doubleValue else { return nil }
        // 标签形如 "12-01 23:31"：只取小时那两位，横轴才不打架
        let hh = k.split(separator: " ").last.map { String($0.prefix(2)) } ?? k
        return (hh, v)
    }
    let today = pts.suffix(24)
    let (panel, body) = cardShell("今天内存曲线", icon: "waveform.path.ecg",
                                  trailing: tx(hub.dash?.today ?? "", size: 10.5,
                                               color: T.text3, mono: true))
    guard !today.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到内存序列（/api/overview 的 series 是空的）"))
        return panel
    }
    let vals = today.map { $0.1 }
    let maxV = vals.max() ?? 0, minV = vals.min() ?? 0, avg = vals.reduce(0, +) / Double(vals.count)
    body.addArrangedSubview(mKpiRow([
        mKpi("当前", String(format: "%.0f%%", vals.last ?? 0), tone: maxV >= 90 ? T.warn : T.text),
        mKpi("峰值", String(format: "%.0f%%", maxV)),
        mKpi("均值", String(format: "%.0f%%", avg)),
        mKpi("最低", String(format: "%.0f%%", minV)),
    ]))
    let bars = HourBars()
    bars.values = today.map { ($0.0, $0.1) }
    bars.tint = T.warn
    body.addArrangedSubview(bars)
    body.addArrangedSubview(tx("按小时采样（/api/overview 的 series.mem），看一天里有没有冲到高位。",
                               size: 9.5, color: T.text3, lines: 2))
    return panel
}

// MARK: - Agent 监控页

/// 母任务：谁在干活、分给哪些模型 / 专家 / 技能
@MainActor
func makeHwTaskCard(_ hub: Hub) -> NSView {
    let clients = cjA(hub.overviewRaw["clients"])
    let (panel, body) = cardShell("母任务", icon: "point.3.connected.trianglepath.dotted",
                                  trailing: tx(clients.isEmpty ? "" : "\(clients.count) 个客户端",
                                               size: 10.5, color: T.text3, mono: true))
    guard let c = clients.first else {
        body.addArrangedSubview(mEmpty("没读到客户端账本"))
        return panel
    }
    let tok = cjD(c["tokens"])
    body.addArrangedSubview(hstack([
        tx(cjS(c, "name", "—"), size: 13, weight: .semibold),
        tx(cjS(c, "last"), size: 10.5, color: T.text3, mono: true),
        spacer(),
        tx("\(Int(cjN(c, "calls"))) 次 · \(mNum(cjN(tok, "in") + cjN(tok, "out"))) token",
           size: 10.5, color: T.text3, mono: true),
    ], spacing: 8))

    let kids = cjA(c["kids"])
    let groups: [(String, String)] = [("model", "模型"), ("expert", "专家"),
                                      ("mode", "模式"), ("skill", "技能"), ("mcp", "MCP")]
    for (kind, label) in groups {
        let rows = kids.filter { cjS($0, "kind") == kind }.sorted { cjN($0, "n") > cjN($1, "n") }
        guard !rows.isEmpty else { continue }
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(tx(label, size: 10.5, weight: .semibold, color: T.text3))
        for r in rows.prefix(5) {
            let n = Int(cjN(r, "n"))
            let cost = cjN(r, "cost")
            let right = cost > 0 ? "\(n) 次 · ¥\(String(format: "%.2f", cost))" : "\(n) 次"
            body.addArrangedSubview(mLine(cjS(r, "name", "—"), right: right))
        }
        if rows.count > 5 { body.addArrangedSubview(tx("…还有 \(rows.count - 5) 个", size: 9.5, color: T.text3)) }
    }
    return panel
}

/// 花费与用量：花了多少钱、烧了多少 token
@MainActor
func makeHwTokCard(_ hub: Hub) -> NSView {
    let money = cjD(hub.overviewRaw["money"])
    let tokens = cjD(hub.overviewRaw["tokens"])
    let totals = cjD(tokens["totals"])
    let days = cjA(tokens["by_day"])
    let today = days.last ?? [:]
    let cost = cjN(money, "cost")
    let (panel, body) = cardShell("花费与用量", icon: "yensign.circle",
                                  trailing: tx(cost > 0 ? String(format: "¥%.2f", cost) : "—",
                                               size: 10.5, color: T.accent, mono: true))
    guard !totals.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到 token 账本"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("总 token", mNum(cjN(totals, "total"))),
        mKpi("输入", mNum(cjN(totals, "in"))),
        mKpi("输出", mNum(cjN(totals, "out"))),
        mKpi("缓存命中", String(format: "%.1f%%", cjN(tokens, "cache_hit") * 100)),
        mKpi("调用", "\(Int(cjN(totals, "calls")))"),
    ]))
    body.addArrangedSubview(tx(String(format: "今天 %@ · %@ token · %d 次调用",
                                      mShort(cjS(today, "d")), mNum(cjN(today, "in") + cjN(today, "out")),
                                      Int(cjN(today, "calls"))),
                               size: 10.5, color: T.text3))
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(tx("按模型", size: 10.5, weight: .semibold, color: T.text3))
    let models = cjA(tokens["by_model"])
    let maxTok = models.map { cjN($0, "total") }.max() ?? 1
    for m in models.prefix(4) {
        let c = cjN(m, "cost")
        let right = (c > 0 ? "¥\(String(format: "%.2f", c)) · " : "") + mNum(cjN(m, "total"))
        body.addArrangedSubview(mBarRow(cjS(m, "model", "—"), cjN(m, "total"), maxTok, right: right))
    }
    return panel
}

/// 计费账号：供应商余额 / 月度账单
@MainActor
func makeHwBillCard(_ hub: Hub) -> NSView {
    let b = cjD(hub.overviewRaw["billing"])
    let accounts = cjA(b["accounts"])
    let (panel, body) = cardShell("计费账号", icon: "doc.text",
                                  trailing: tx(accounts.isEmpty ? "未录入" : "\(accounts.count) 个",
                                               size: 10.5, color: T.text3, mono: true))
    guard cjB(b, "ok") else {
        body.addArrangedSubview(mEmpty("计费账号读不到"))
        return panel
    }
    if accounts.isEmpty {
        body.addArrangedSubview(mEmpty("还没录账号。价表乘 token 只是估算；录了账号，余额和月度账单就能直接问官方要。"))
        body.addArrangedSubview(tx("录入入口在网页版：Agent 监控 → 计费账号 → + 录入账号",
                                   size: 9.5, color: T.text3, lines: 2))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("余额合计", String(format: "¥%.2f", cjN(b, "total_balance"))),
        mKpi("本月账单", String(format: "¥%.2f", cjN(b, "total_month"))),
    ]))
    for a in accounts.prefix(6) {
        body.addArrangedSubview(mLine(cjS(a, "name", cjS(a, "vendor", "—")),
                                      right: String(format: "¥%.2f", cjN(a, "balance")),
                                      dot: cjB(a, "ok")))
    }
    return panel
}

/// 每条 token：一条提示词摊下来多少 token
@MainActor
func makeHwPtokCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let tot = cjD(ws["tot"])
    let avg = cjD(ws["avg"])
    let prompts = cjN(tot, "prompts")
    let (panel, body) = cardShell("每条 token", icon: "number",
                                  trailing: tx(prompts > 0 ? "\(Int(prompts)) 条" : "—",
                                               size: 10.5, color: T.text3, mono: true))
    guard prompts > 0 else {
        body.addArrangedSubview(mEmpty("还没有提示词账"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("入/条", mNum(cjN(tot, "tin") / prompts), hint: "含缓存重发"),
        mKpi("出/条", mNum(cjN(tot, "tout") / prompts), hint: "真实新写出来的"),
        mKpi("合计/条", mNum(cjN(tot, "tok") / prompts), hint: "\(Int(prompts)) 条摊下来"),
    ]))
    body.addArrangedSubview(tx("180 天：入 \(mNum(cjN(tot, "tin"))) · 出 \(mNum(cjN(tot, "tout")))",
                               size: 10.5, color: T.text3))
    if cjN(avg, "out_per_prompt") > 0 {
        body.addArrangedSubview(tx("平均每条写出 \(mNum(cjN(avg, "out_per_prompt"))) token",
                                   size: 9.5, color: T.text3))
    }
    return panel
}

/// 每条耗时：一条提示词从发出去到收尾
@MainActor
func makeHwPsecCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let avg = cjD(ws["avg"])
    let sec = cjN(avg, "sec_per_prompt")
    let (panel, body) = cardShell("每条耗时", icon: "timer",
                                  trailing: tx(sec > 0 ? mDur(sec) : "—", size: 10.5, color: T.text3, mono: true))
    guard sec > 0 else {
        body.addArrangedSubview(mEmpty("还没有够细的耗时账"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("每条提示词", mDur(sec)),
        mKpi("每次请求", mDur(cjN(avg, "sec_per_req"))),
        mKpi("每天 AI 时长", String(format: "%.1f 小时", cjN(avg, "ai_hours_per_day"))),
    ]))
    body.addArrangedSubview(tx("分请求看的是单次调用；一条提示词常带好几轮工具调用。",
                               size: 9.5, color: T.text3, lines: 2))

    let groups: [(String, [[String: Any]], String)] = [
        ("分 agent", cjA(ws["agents"]), "name"),
        ("分专家", cjA(ws["experts"]), "label"),
        ("分插件 / MCP", cjA(ws["mcps"]), "name"),
    ]
    for (label, list, key) in groups {
        let rows = list.filter { cjN($0, "avg_sec") > 0 }
            .sorted { cjN($0, "avg_sec") > cjN($1, "avg_sec") }
        guard !rows.isEmpty else { continue }
        body.addArrangedSubview(hairline())
        body.addArrangedSubview(tx(label, size: 10.5, weight: .semibold, color: T.text3))
        let maxV = rows.map { cjN($0, "avg_sec") }.max() ?? 1
        for r in rows.prefix(3) {
            body.addArrangedSubview(mBarRow(cjS(r, key, cjS(r, "name", "—")),
                                            cjN(r, "avg_sec"), maxV,
                                            right: mDur(cjN(r, "avg_sec")), tint: T.warn))
        }
    }
    return panel
}

/// 分 agent：谁在干活、各占多少
@MainActor
func makeHwAgentCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let list = cjA(ws["agents"]).filter {
        cjN($0, "tok") > 0 || cjN($0, "secs") > 0 || cjN($0, "prompts") > 0
    }.sorted { cjN($0, "tok") > cjN($1, "tok") }
    let (panel, body) = cardShell("分 agent", icon: "person.2",
                                  trailing: tx("\(list.count) 个", size: 10.5, color: T.text3, mono: true))
    guard !list.isEmpty else {
        body.addArrangedSubview(mEmpty("还没有 agent 记录"))
        return panel
    }
    let maxTok = list.map { cjN($0, "tok") }.max() ?? 1
    for a in list.prefix(8) {
        let tok = cjN(a, "tok")
        let secs = cjN(a, "secs")
        let right = (secs > 0 ? mDur(secs) + " · " : "") + (tok > 0 ? mNum(tok) : "无 token 账")
        body.addArrangedSubview(mBarRow(cjS(a, "name", "—"), tok, maxTok, right: right))
    }
    return panel
}

/// 提示词：一天说了多少字、平均多长
@MainActor
func makeHwPrmCard(_ hub: Hub) -> NSView {
    let p = cjD(hub.overviewRaw["prompts"])
    let (panel, body) = cardShell("提示词", icon: "text.bubble",
                                  trailing: tx(cjN(p, "n") > 0 ? "\(Int(cjN(p, "n"))) 条" : "—",
                                               size: 10.5, color: T.text3, mono: true))
    guard cjN(p, "n") > 0 else {
        body.addArrangedSubview(mEmpty("还没有提示词记录"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("条数", "\(Int(cjN(p, "n")))"),
        mKpi("写了多少字", mNum(cjN(p, "chars"))),
        mKpi("平均每条", String(format: "%.0f 字", cjN(p, "per"))),
        mKpi("活跃天", "\(Int(cjN(p, "active_days"))) 天"),
        mKpi("每天", String(format: "%.1f 条", cjN(p, "per_active"))),
    ]))
    let byDay = cjA(p["by_day"])
    if !byDay.isEmpty {
        let bars = HourBars()
        bars.values = byDay.map { (mShort(cjS($0, "d")), cjN($0, "c")) }
        bars.tint = T.pri
        bars.height = 64
        body.addArrangedSubview(bars)
    }
    return panel
}

/// 提示词分时：哪个小时在说话
@MainActor
func makeHwPhrCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let hours = cjA(ws["hours_win"])
    let winDays = Int(cjN(ws, "hours_win_days"))
    let (panel, body) = cardShell("提示词分时", icon: "clock",
                                  trailing: tx(winDays > 0 ? "取近 \(winDays) 天" : "",
                                               size: 10.5, color: T.text3, mono: true))
    guard !hours.isEmpty else {
        body.addArrangedSubview(mEmpty("还没有分时账"))
        return panel
    }
    let bars = HourBars()
    bars.values = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "prompts")) }
    body.addArrangedSubview(bars)
    let total = hours.reduce(0.0) { $0 + cjN($1, "prompts") }
    let peak = hours.enumerated().max { cjN($0.element, "prompts") < cjN($1.element, "prompts") }
    if let peak, total > 0 {
        body.addArrangedSubview(tx(String(format: "共 %@ 条 · 最忙 %02d 点（%d 条）",
                                          mNum(total), peak.offset, Int(cjN(peak.element, "prompts"))),
                                   size: 10.5, color: T.text3))
    }
    return panel
}

/// 链接与图片：发出去多少链接、多少张图
@MainActor
func makeHwLinkCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let tot = cjD(ws["tot"])
    let rows = cjA(ws["rows"]).suffix(30)
    let links = cjN(tot, "links"), imgs = cjN(tot, "imgs")
    let (panel, body) = cardShell("链接与图片", icon: "link",
                                  trailing: tx("\(Int(links)) 链 · \(Int(imgs)) 图",
                                               size: 10.5, color: T.text3, mono: true))
    body.addArrangedSubview(mKpiRow([
        mKpi("链接", "\(Int(links))"),
        mKpi("图片", "\(Int(imgs))"),
        mKpi("近 30 天链接", "\(Int(rows.reduce(0.0) { $0 + cjN($1, "links") }))"),
        mKpi("近 30 天图片", "\(Int(rows.reduce(0.0) { $0 + cjN($1, "imgs") }))"),
    ]))
    let active = rows.filter { cjN($0, "links") > 0 || cjN($0, "imgs") > 0 }
    if active.isEmpty {
        body.addArrangedSubview(mEmpty("近 30 天没发过链接或图"))
    } else {
        body.addArrangedSubview(hairline())
        for r in active.suffix(8).reversed() {
            body.addArrangedSubview(mLine(mShort(cjS(r, "d")),
                                          right: "\(Int(cjN(r, "links"))) 链 · \(Int(cjN(r, "imgs"))) 图"))
        }
    }
    return panel
}

/// 活跃度：180 天日历热图
@MainActor
func makeHwCalCard(_ hub: Hub) -> NSView {
    let heat = cjD(hub.workstatRaw["heat"])
    let cells = cjA(heat["cells"])
    let activeDays = Int(cjN(hub.workstatRaw, "active_days"))
    let (panel, body) = cardShell("活跃度", icon: "calendar",
                                  trailing: tx(activeDays > 0 ? "\(activeDays) 天有账" : "",
                                               size: 10.5, color: T.text3, mono: true))
    guard !cells.isEmpty else {
        body.addArrangedSubview(mEmpty("还没有热力账"))
        return panel
    }
    let grid = HeatGrid()
    grid.cells = cells.map { (cjN($0, "ai"), cjN($0, "human")) }
    grid.cols = max(1, (cells.count + 6) / 7)
    body.addArrangedSubview(grid)
    let from = cjS(heat, "from"), to = cjS(heat, "to")
    body.addArrangedSubview(tx("\(from) → \(to) · 颜色深浅 = 当天干活时长（AI 紫 + 人 灰绿）",
                               size: 9.5, color: T.text3, lines: 2))
    return panel
}

/// 分小时：一天 24 小时里 AI 与人在干什么
@MainActor
func makeHwHodCard(_ hub: Hub) -> NSView {
    let hours = cjA(hub.workstatRaw["hours_win"])
    let (panel, body) = cardShell("分小时", icon: "chart.bar.xaxis",
                                  trailing: tx("24 小时", size: 10.5, color: T.text3, mono: true))
    guard !hours.isEmpty else {
        body.addArrangedSubview(mEmpty("还没有分时账"))
        return panel
    }
    let ai = HourBars()
    ai.values = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "ai") / 60) }
    ai.height = 62
    body.addArrangedSubview(tx("AI 在干（分钟）", size: 10, color: T.text3))
    body.addArrangedSubview(ai)
    let hu = HourBars()
    hu.values = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "human") / 60) }
    hu.tint = T.ok
    hu.height = 62
    body.addArrangedSubview(tx("我在干（分钟）", size: 10, color: T.text3))
    body.addArrangedSubview(hu)
    return panel
}

/// 屏幕时间：哪个应用占了多少
@MainActor
func makeHwScreenCard(_ hub: Hub) -> NSView {
    let scr = cjD(hub.workstatRaw["screen"])
    let appsRaw = scr["apps"] as? [[Any]] ?? []
    let apps = appsRaw.compactMap { r -> (String, Double)? in
        guard r.count >= 2 else { return nil }
        let name = (r[0] as? String) ?? "—"
        let sec = (r[1] as? NSNumber)?.doubleValue ?? 0
        return (name, sec)
    }
    let (panel, body) = cardShell("屏幕时间", icon: "display",
                                  trailing: tx(cjS(scr, "day"), size: 10.5, color: T.text3, mono: true))
    guard !apps.isEmpty else {
        body.addArrangedSubview(mEmpty(cjS(scr, "why", "还没有屏幕时间数据")))
        return panel
    }
    let total = apps.reduce(0.0) { $0 + $1.1 }
    body.addArrangedSubview(tx("今天用了 \(mDur(total))", size: 12, weight: .medium))
    let maxV = apps.map { $0.1 }.max() ?? 1
    for (name, sec) in apps.prefix(8) {
        body.addArrangedSubview(mBarRow(name, sec, maxV, right: mDur(sec), tint: T.pri))
    }
    return panel
}

/// 时间投入：AI 与人的时长分布
@MainActor
func makeHwTimeCard(_ hub: Hub) -> NSView {
    let tot = cjD(hub.workstatRaw["tot"])
    let avg = cjD(hub.workstatRaw["avg"])
    let ai = cjN(tot, "ai"), human = cjN(tot, "human")
    let (panel, body) = cardShell("时间投入", icon: "hourglass",
                                  trailing: tx(mDur(ai + human), size: 10.5, color: T.text3, mono: true))
    guard ai + human > 0 else {
        body.addArrangedSubview(mEmpty("还没有时长账"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("AI 在干", mDur(ai)),
        mKpi("我在干", mDur(human)),
        mKpi("每天 AI", String(format: "%.1f h", cjN(avg, "ai_hours_per_day"))),
        mKpi("每天我", String(format: "%.1f h", cjN(avg, "human_hours_per_day"))),
    ]))
    let ratio = ai / max(ai + human, 1)
    body.addArrangedSubview(BarView(value: ratio, tint: T.pri))
    body.addArrangedSubview(tx(String(format: "AI 占 %.0f%% · 人占 %.0f%%（180 天累计）",
                                      ratio * 100, (1 - ratio) * 100),
                               size: 10, color: T.text3))
    return panel
}

/// 活跃时段：24 小时里哪段最忙（AI 小时数）
@MainActor
func makeHwHourCard(_ hub: Hub) -> NSView {
    let hours = cjA(hub.workstatRaw["hours"])
    let (panel, body) = cardShell("活跃时段", icon: "clock.badge.checkmark",
                                  trailing: tx("全天", size: 10.5, color: T.text3, mono: true))
    guard !hours.isEmpty else {
        body.addArrangedSubview(mEmpty("还没有分时账"))
        return panel
    }
    let bars = HourBars()
    bars.values = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "ai") / 3600) }
    bars.height = 70
    body.addArrangedSubview(bars)
    let peak = hours.enumerated().max { cjN($0.element, "ai") < cjN($1.element, "ai") }
    if let peak, cjN(peak.element, "ai") > 0 {
        body.addArrangedSubview(tx(String(format: "最忙 %02d:00–%02d:00 · AI 干了 %.1f 小时",
                                          peak.offset, peak.offset + 1, cjN(peak.element, "ai") / 3600),
                                   size: 10.5, color: T.text3))
    }
    return panel
}

/// 知识地层：每个空间攒了多少 token
@MainActor
func makeHwStratCard(_ hub: Hub) -> NSView {
    let days = cjA(hub.pulseRaw["days"])
    // 把每天的分层账加起来：layers = {"个人中台": 12, "墨山插件": 34}
    var sum: [String: Double] = [:]
    for d in days {
        for (k, v) in cjD(d["layers"]) {
            sum[k, default: 0] += (v as? NSNumber)?.doubleValue ?? 0
        }
    }
    let list = sum.sorted { $0.value > $1.value }
    let (panel, body) = cardShell("知识地层", icon: "square.3.layers.3d",
                                  trailing: tx(list.isEmpty ? "" : "\(list.count) 层",
                                               size: 10.5, color: T.text3, mono: true))
    guard !list.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到分层账（/api/pulse 无响应）"))
        return panel
    }
    let total = list.reduce(0.0) { $0 + $1.value }
    let maxV = list.first?.value ?? 1
    for (name, v) in list.prefix(6) {
        body.addArrangedSubview(mBarRow(name, v, maxV,
                                        right: String(format: "%.0f%%", v / max(total, 1) * 100)))
    }
    body.addArrangedSubview(tx("按工作空间分：钱花在哪个项目上，一眼看见。", size: 9.5, color: T.text3))
    return panel
}

/// 知识指数：攒了多少天、多少 token、多少工具调用
@MainActor
func makeHwIndexCard(_ hub: Hub) -> NSView {
    let pulse = hub.pulseRaw
    let days = cjA(pulse["days"])
    let tot = cjD(hub.workstatRaw["tot"])
    let (panel, body) = cardShell("知识指数", icon: "chart.line.uptrend.xyaxis",
                                  trailing: tx(days.isEmpty ? "" : "\(days.count) 天",
                                               size: 10.5, color: T.text3, mono: true))
    guard !days.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到节奏账（/api/pulse 无响应）"))
        return panel
    }
    let toolCalls = days.reduce(0.0) { acc, d in
        acc + cjD(d["tools"]).values.reduce(0.0) { $0 + (($1 as? NSNumber)?.doubleValue ?? 0) }
    }
    let tok = days.reduce(0.0) { $0 + cjN($1, "tok") }
    let asks = days.reduce(0.0) { $0 + cjN($1, "ask") }
    body.addArrangedSubview(mKpiRow([
        mKpi("有账天数", "\(days.count) 天"),
        mKpi("token", mNum(tok)),
        mKpi("提问", mNum(asks)),
        mKpi("工具调用", mNum(toolCalls)),
        mKpi("累计字数", mNum(cjN(tot, "chars"))),
    ]))
    // 每天工具调用数：看得出手越来越熟
    let bars = HourBars()
    bars.values = days.suffix(20).map { d in
        let n = cjD(d["tools"]).values.reduce(0.0) { $0 + (($1 as? NSNumber)?.doubleValue ?? 0) }
        return (mShort(cjS(d, "d")), n)
    }
    bars.height = 62
    body.addArrangedSubview(bars)
    body.addArrangedSubview(tx("近 20 天的工具调用量。", size: 9.5, color: T.text3))
    return panel
}
