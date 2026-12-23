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

func cjD(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
func cjA(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }

func cjS(_ d: [String: Any], _ k: String, _ def: String = "") -> String {
    if let s = d[k] as? String, !s.isEmpty { return s }
    if let n = d[k] as? NSNumber { return n.stringValue }
    return def
}

func cjN(_ d: [String: Any], _ k: String) -> Double {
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
func mNum(_ v: Double) -> String {
    if v >= 1_000_000_000 { return String(format: "%.2fB", v / 1_000_000_000) }
    if v >= 1_000_000 { return String(format: "%.2fM", v / 1_000_000) }
    if v >= 10_000 { return String(format: "%.1fk", v / 1000) }
    return String(format: "%.0f", v)
}

/// 秒 → 「3 小时 12 分」
func mDur(_ sec: Double) -> String {
    guard sec > 0 else { return "—" }
    if sec < 60 { return String(format: "%.0f 秒", sec) }
    if sec < 3600 { return String(format: "%.0f 分", sec / 60) }
    let h = Int(sec / 3600), m = Int(sec.truncatingRemainder(dividingBy: 3600) / 60)
    return m > 0 ? "\(h) 小时 \(m) 分" : "\(h) 小时"
}

/// 「2026-12-02」→「12-02」
func mShort(_ d: String) -> String { d.count >= 10 ? String(d.dropFirst(5)) : d }

// MARK: - 小件

/// 一个大数 + 小标签（卡片顶上那排）
@MainActor
func mKpi(_ label: String, _ value: String, tone: NSColor = T.text, hint: String = "") -> NSView {
    var rows: [NSView] = [tx(value, size: 17, weight: .semibold, color: tone, mono: true),
                          tx(label, size: 10.5, color: T.text3)]
    if !hint.isEmpty { rows.append(tx(hint, size: 9.5, color: T.text3)) }
    return vstack(rows, spacing: 1)
}

/// 一排等宽 KPI
@MainActor
func mKpiRow(_ items: [NSView]) -> NSView {
    let s = NSStackView(views: items)
    s.orientation = .horizontal
    s.spacing = 14
    s.alignment = .top
    s.distribution = .fillEqually
    return s
}

/// 「● 名字」小色块图例：图形下面那排说明，跟图里的颜色一一对上。
/// 知识地层原来是自己手搓的，换成多段堆叠之后三张图都要用，抽出来。
@MainActor
private func mDotLegend(_ items: [(String, NSColor)], spacing: CGFloat = 10) -> NSView {
    let dots: [NSView] = items.prefix(6).map { (name, color) in
        let d = NSView()
        d.wantsLayer = true
        d.layer?.backgroundColor = color.cgColor
        d.layer?.cornerRadius = 3
        d.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            d.widthAnchor.constraint(equalToConstant: 8),
            d.heightAnchor.constraint(equalToConstant: 8),
        ])
        let label = tx(name, size: 9, color: T.text3)
        // NSTextField 默认横向可拉长，`NSStackView.fill` 会把多出来的宽度塞给
        // 第一个标签 —— 看上去就是「问」孤零零在左、写读跑被甩到最右边。
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return hstack([d, label], spacing: 4)
    }
    // 尾部留一个弹簧，多出来的宽度由它吃掉，整排靠左
    return hstack(dots + [spacer()], spacing: spacing)
}

/// 「名字 —— 值」一行，可带状态点
@MainActor
func mLine(_ name: String, right: String = "", dot: Bool? = nil,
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
func mBarRow(_ name: String, _ value: Double, _ maxV: Double,
                     right: String, tint: NSColor = T.pri,
                     nameColor: NSColor? = nil) -> NSView {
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
    let nm = tx(name, size: 11, color: nameColor ?? T.text2)
    nm.widthAnchor.constraint(equalToConstant: 104).isActive = true
    let vv = tx(right, size: 10.5, color: T.text3, mono: true)
    vv.widthAnchor.constraint(equalToConstant: 94).isActive = true
    vv.alignment = .right
    return hstack([nm, track, vv], spacing: 8)
}

/// 一行「谁 · 条 · 数」。跟 `mBarRow` 的差别只有一条：颜色由**名字**决定
/// （`Who`），不由调用点拍脑袋 —— 同一个客户端在进程榜、分 agent、屏幕时间里
/// 必须是同一个色，否则「颜色」就只是装饰，不能拿来认人。
@MainActor
func mWhoRow(_ name: String, _ value: Double, _ maxV: Double, right: String) -> NSView {
    mBarRow(name, value, maxV, right: right,
            tint: Who.color(name), nameColor: Who.text(name))
}

/// 灰底空状态的一句话
@MainActor
func mEmpty(_ s: String) -> NSView {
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

/// 一根一根的柱（分小时 / 按天 / 提示词分时）。
///
/// 2026-12-04 修：原来柱宽 = 可用宽 / 根数，没有上限。7 天数据摆进一张 1000pt 的卡，
/// 就是 7 块 141pt 宽的大色块；那些「值为 0」的天还按 2pt 高画，一整排 2pt 高、
/// 141pt 宽的淡色片连成一条灰带 —— 远看像图渲染坏了。现在照网页版：柱宽封顶 46，
/// 居中摆，没数据的那天只留一道基线，不画柱。
final class HourBars: NSView {
    /// (标签, 值)
    var values: [(String, Double)] = []
    /// 第二序列（「叠一起」视图用）：跟 `values` 同长度，堆在同一根柱上
    var second: [(String, Double)] = []
    var secondTint: NSColor = T.ok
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
        let step = bounds.width / CGFloat(n)
        let w = min(46, max(2, step * 0.56))
        let base = bounds.height - (showLabels ? 13 : 2)
        // 基线：没有这根线，0 值那几天就是「什么都没有」，看不出是 0 还是没画
        T.line.setFill()
        NSRect(x: 0, y: base - 0.5, width: bounds.width, height: 1).fill()
        let every = max(1, Int(ceil(Double(n) / 6.0)))
        // 两序列时按「总高 = 第一段 + 第二段」归一，柱子从上往下堆：
        // 上面是 AI，下面是「我在干」，两者共用一根柱才看得出「这段是谁在忙」。
        let stackedMax = second.isEmpty ? maxV
            : max(maxV, (0..<n).map { (values[$0].1) + (second[$0].1) }.max() ?? maxV)
        for (i, it) in values.enumerated() {
            let x = step * CGFloat(i) + (step - w) / 2
            if it.1 > 0 {
                let h = CGFloat(it.1 / stackedMax) * max(1, base - 4)
                let r = NSRect(x: x, y: base - max(h, 2), width: w, height: max(h, 2))
                tint.withAlphaComponent(0.88).setFill()
                NSBezierPath(roundedRect: r, xRadius: min(3, w / 2), yRadius: min(3, w / 2)).fill()
            }
            if !second.isEmpty, i < second.count, second[i].1 > 0 {
                let h1 = CGFloat(it.1 / stackedMax) * max(1, base - 4)
                let h2 = CGFloat(second[i].1 / stackedMax) * max(1, base - 4)
                let r = NSRect(x: x, y: base - max(h1, 0) - max(h2, 2), width: w, height: max(h2, 2))
                secondTint.withAlphaComponent(0.85).setFill()
                NSBezierPath(roundedRect: r, xRadius: min(3, w / 2), yRadius: min(3, w / 2)).fill()
            }
            if showLabels, i % every == 0 {
                let attr: [NSAttributedString.Key: Any] = [
                    .font: T.font(8.5), .foregroundColor: T.text3,
                ]
                let s = NSAttributedString(string: it.0, attributes: attr)
                let sw = s.size().width
                s.draw(at: NSPoint(x: min(bounds.width - sw, max(0, x + (w - sw) / 2)),
                                   y: base + 2))
            }
        }
    }
}

// MARK: - 机器指标（对齐网页版 `.hw-kpi`）
//
// 2026-12-04 用户拿网页版截图对了一遍：原来这张卡只有「五个裸数字 + 两条进度条
// + 一句脚注」，网页版是「四格瓷砖（大数 / 一句说明 / 进度条 / 底缘迷你折线）
// + 外置盘条 + 网络功耗显存一句话 + 机器走势双折线」。差别不在数据 ——
// 那些字段 `/api/overview` 里本来都有，缺的是「画」。
//
// 两个自绘件（不走 NSStackView）：四格瓷砖里面的行太多，一层层栈在窄格里
// 解不出约束（AgentLogView 那次就是这么卡死的），自绘反而稳且像素可控。

/// 指标格底缘那条迷你折线。照网页 `.hw-k .spk`：只表达形状不标刻度，
/// 渐变 .28 → 0、线 1.6，整块再压到 .34 透明度 —— 压在格底当背景纹理，
/// 不跟上面的大数字抢注意力。
///
/// 是一个**画函数**而不是 NSView：临时 new 一个视图设 frame 再 `draw()` 是行不通的
/// （没进视图层级就没有翻转变换，`isFlipped` 不生效，整条线会上下颠倒还错位），
/// 直接在调用方的 context 里按矩形画最稳。
enum Spark {
    static let h: CGFloat = 26

    /// `r` 用**翻转坐标**（y 向下）：调用方是 isFlipped 的自绘格。
    static func draw(_ pts: [Double], in r: NSRect, tint: NSColor) {
        guard pts.count >= 3, r.width > 6 else { return }
        let lo = pts.min() ?? 0, hi = pts.max() ?? 1
        let span = (hi - lo) > 0.0001 ? (hi - lo) : 1
        func py(_ v: Double) -> CGFloat {
            r.maxY - 3 - CGFloat((v - lo) / span) * (r.height - 8)
        }
        let step = r.width / CGFloat(max(1, pts.count - 1))
        let line = NSBezierPath()
        line.lineWidth = 1.6
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        let area = NSBezierPath()
        area.move(to: NSPoint(x: r.minX, y: r.maxY))
        for (i, v) in pts.enumerated() {
            let p = NSPoint(x: r.minX + CGFloat(i) * step, y: py(v))
            if i == 0 { line.move(to: p) } else { line.line(to: p) }
            area.line(to: p)
        }
        area.line(to: NSPoint(x: r.maxX, y: r.maxY))
        area.close()
        NSGraphicsContext.saveGraphicsState()
        tint.withAlphaComponent(0.34).setStroke()
        if let g = NSGradient(starting: tint.withAlphaComponent(0.07),
                              ending: tint.withAlphaComponent(0)) {
            g.draw(in: area, angle: -90)
        }
        line.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 一格指标的数据。`tone` 是「这个数该不该报警」的颜色（warn / bad / 正文色），
/// `tint` 是这根指标自己的身份色（磁盘紫 / 内存绿 / CPU 黄）—— 跟网页版一致。
struct HwCell {
    var name: String
    var value: String
    var unit: String = ""
    var meta: String = ""
    var pct: Double? = nil
    var spark: [Double] = []
    var tint: NSColor = T.pri
    var tone: NSColor = T.text
}

/// 四格一排（宽到 520 以下降成 2×2）。整体自绘：底、边、标题、大数、说明、
/// 进度条、迷你折线全在一次 `draw` 里排完，宽度变化不用重算约束。
final class HwKpiGrid: NSView {
    var cells: [HwCell] = []
    var rowH: CGFloat = 100
    private let gap: CGFloat = 9

    override var isFlipped: Bool { true }

    /// 列数由**调用方**给定的宽度决定：这里没有可靠的办法在
    /// `intrinsicContentSize` 里知道最终宽度（Auto Layout 只问高度），
    /// 所以列数在 `setFrameSize` 时定下来，高度跟着列数走。
    private var cols: Int = 4

    override var intrinsicContentSize: NSSize {
        let rows = max(1, Int(ceil(Double(max(cells.count, 1)) / Double(cols))))
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: CGFloat(rows) * rowH + CGFloat(rows - 1) * gap)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let want = cells.count <= 2 ? max(1, cells.count) : (newSize.width < 520 ? 2 : 4)
        if want != cols {
            cols = want
            invalidateIntrinsicContentSize()
        }
    }

    private func para(_ align: NSTextAlignment = .left) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = align
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !cells.isEmpty else { return }
        let colW = max(40, (bounds.width - gap * CGFloat(cols - 1)) / CGFloat(cols))
        for (i, c) in cells.enumerated() {
            let col = i % cols, row = i / cols
            let x = CGFloat(col) * (colW + gap)
            let y = CGFloat(row) * (rowH + gap)
            let box = NSRect(x: x, y: y, width: colW, height: rowH)
            let path = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
            T.card2.setFill()
            path.fill()
            T.line.setStroke()
            path.lineWidth = 1
            path.stroke()

            // 迷你折线贴底，超出圆角的部分裁掉（先画，压在文字下面）
            if c.spark.count >= 3 {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                Spark.draw(c.spark, in: NSRect(x: x, y: y + rowH - Spark.h,
                                               width: colW, height: Spark.h),
                           tint: c.tint)
                NSGraphicsContext.restoreGraphicsState()
            }

            let lx = x + 10, lw = colW - 20
            NSAttributedString(string: c.name, attributes: [
                .font: T.font(10.5), .foregroundColor: T.text3, .paragraphStyle: para(),
            ]).draw(in: NSRect(x: lx, y: y + 8, width: lw, height: 14))

            // 大数 + 单位混排：单位小一号、灰一档，跟数字同一个基线
            let vs: CGFloat = colW < 96 ? 19 : 22
            let val = NSMutableAttributedString(string: c.value, attributes: [
                .font: T.mono(vs, .semibold), .foregroundColor: c.tone,
            ])
            if !c.unit.isEmpty {
                val.append(NSAttributedString(string: " " + c.unit, attributes: [
                    .font: T.font(10.5), .foregroundColor: T.text3,
                ]))
            }
            val.draw(in: NSRect(x: lx, y: y + 23, width: lw, height: vs + 6))

            if !c.meta.isEmpty {
                NSAttributedString(string: c.meta, attributes: [
                    .font: T.font(9.5), .foregroundColor: T.text3, .paragraphStyle: para(),
                ]).draw(in: NSRect(x: lx, y: y + 52, width: lw, height: 13))
            }
            if let p = c.pct {
                let track = NSRect(x: lx, y: y + 68, width: max(8, lw), height: 3)
                T.text3.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
                let k = min(1, max(0.02, p / 100))
                let fill = NSRect(x: lx, y: y + 68, width: max(2, track.width * CGFloat(k)), height: 3)
                c.tone.setFill()
                NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }
}

/// 「这张卡里的东西在别处有完整版」—— 卡头上那颗跳转链接用。
/// 由 `PluginPage` 收：只有当前这页真有那张卡时才滚过去（页面之间互不打扰）。
extension Notification.Name {
    static let moshanJumpCard = Notification.Name("moshan.jumpCard")
}

/// 卡头那排时间范围（今天 / 7 天 / 30 天 / 全部）。
///
/// 网页版是四个 `<button>`，点了 `/api/overview?range=` 重拉；原生这边同理 ——
/// 点击只把 key 交给 `Hub.setOverviewRange`，重画由 `hub.onChange` 统一触发
/// （跟 25 秒轮询走同一条路，不另开一套刷新）。
/// 自绘而不是四个 NSButton：默认按钮的内边距会把 20px 高的胶囊撑成 26px，
/// 整条卡头就得跟着变高。
final class HwChips: NSView {
    struct Seg { let key: String; let label: String }

    var segs: [Seg] = []
    var current: String = "7d" { didSet { needsDisplay = true } }
    var onPick: ((String) -> Void)?
    private let segW: CGFloat = 34
    private let boxH: CGFloat = 20

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(segs.count) * segW + 2, height: boxH)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        guard !segs.isEmpty else { return }
        let outer = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0.5,
                                                     width: bounds.width - 1, height: boxH - 1),
                                 xRadius: (boxH - 1) / 2, yRadius: (boxH - 1) / 2)
        T.line.setStroke()
        outer.lineWidth = 1
        outer.stroke()
        for (i, s) in segs.enumerated() {
            let x = 0.5 + CGFloat(i) * segW
            let on = s.key == current
            if on {
                NSGraphicsContext.saveGraphicsState()
                outer.addClip()
                T.priSoft.setFill()
                NSBezierPath(rect: NSRect(x: x, y: 0.5, width: segW, height: boxH - 1)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            if i > 0 {
                T.line.setStroke()
                let p = NSBezierPath()
                p.lineWidth = 1
                p.move(to: NSPoint(x: x, y: 4))
                p.line(to: NSPoint(x: x, y: boxH - 5))
                p.stroke()
            }
            let ss = NSAttributedString(string: s.label, attributes: [
                .font: T.font(9.5, on ? .semibold : .regular),
                .foregroundColor: on ? T.pri : T.text3,
            ])
            let w = ss.size().width
            ss.draw(at: NSPoint(x: x + (segW - w) / 2, y: (boxH - 12) / 2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        let i = Int(x / segW)
        guard i >= 0, i < segs.count, segs[i].key != current else { return }
        current = segs[i].key
        onPick?(segs[i].key)
    }
}

/// 机器走势：磁盘 / 内存两条线。
///
/// 2026-12-04（用户：「折线没有原来的好看」）。旧版三个毛病：
///   1. 纵轴写死 0–100 —— 磁盘 74%、内存 76%，两条线全贴在顶上，下面 3/4 是空白；
///   2. 面积填到 `chartH` 就断，卡片一拉高（或格子里有富余高度）就露出一条硬边，
///      像贴了块色卡；
///   3. 160 个点直连，一像素宽的线里塞三四个点，看着全是锯齿。
/// 现在：纵轴贴着数据取整（至少 10 个百分点宽，窗口写进卡头）、面积渐变到 0、
/// 单调三次平滑、点数超过半像素就按桶抽稀。两条线仍然是**同一个纵轴**，
/// 所以「磁盘比内存高」这种比较依旧成立。
final class DualLine: NSView {
    var a: [(String, Double)] = []
    var b: [(String, Double)] = []
    var ca: NSColor = T.pri
    var cb: NSColor = T.ok
    var chartH: CGFloat = 92
    private let labH: CGFloat = 14

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: chartH + labH)
    }

    /// 纵轴窗口：向下/向上各留 1.5 个点，再取整到 5 的倍数；太窄就撑到 10 个点宽，
    /// 否则 74.2 与 74.4 之间的抖动会被放大成「过山车」。
    static func window(_ a: [(String, Double)], _ b: [(String, Double)]) -> (lo: Double, hi: Double) {
        let vals = (a.map { $0.1 } + b.map { $0.1 }).filter { $0.isFinite }
        guard let mn = vals.min(), let mx = vals.max() else { return (0, 100) }
        var lo = max(0, min(100, ((mn - 1.5) / 5).rounded(.down) * 5))
        var hi = max(0, min(100, ((mx + 1.5) / 5).rounded(.up) * 5))
        if hi <= lo { hi = min(100, lo + 10) }
        if hi - lo < 10 { hi = min(100, lo + 10); lo = max(0, hi - 10) }
        return (lo, hi)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard a.count > 1 || b.count > 1 else { return }
        let win = Self.window(a, b)
        let lo = win.lo, hi = win.hi
        let top: CGFloat = 5
        let base = bounds.height - labH
        guard base > 14, bounds.width > 20 else { return }
        func py(_ v: Double) -> CGFloat {
            let k = (min(hi, max(lo, v)) - lo) / max(0.001, hi - lo)
            return base - CGFloat(k) * (base - top)
        }

        // 参考线只留一条基线 + 一条中点虚线：三条实线像表格，不是走势图
        T.line.setFill()
        NSRect(x: 0, y: base - 0.5, width: bounds.width, height: 1).fill()
        let mid = NSBezierPath()
        mid.lineWidth = 1
        mid.setLineDash([2, 3], count: 2, phase: 0)
        T.line.withAlphaComponent(0.85).setStroke()
        mid.move(to: NSPoint(x: 0, y: py((lo + hi) / 2)))
        mid.line(to: NSPoint(x: bounds.width, y: py((lo + hi) / 2)))
        mid.stroke()

        let maxPts = max(3, Int(bounds.width / 1.6))
        // 右边留 4pt：末点圆点半径 2.6，贴着 bounds.width 画会被裁掉一半
        let usable = max(20, bounds.width - 4)
        func points(_ src: [(String, Double)]) -> [NSPoint] {
            let vals = Curve.thin(src.map { $0.1 }, to: maxPts)
            guard vals.count > 1 else { return [] }
            let step = usable / CGFloat(vals.count - 1)
            return vals.enumerated().map { NSPoint(x: CGFloat($0.offset) * step, y: py($0.element)) }
        }

        func paint(_ pts: [NSPoint], _ color: NSColor, area: Bool) {
            guard pts.count > 1 else { return }
            let line = Curve.path(pts)
            line.lineWidth = 1.7
            line.lineJoinStyle = .round
            line.lineCapStyle = .round
            if area, let first = pts.first, let last = pts.last {
                let fill = line.copy() as! NSBezierPath
                fill.line(to: NSPoint(x: last.x, y: base))
                fill.line(to: NSPoint(x: first.x, y: base))
                fill.close()
                let hi = pts.map { $0.y }.min() ?? top
                Curve.fill(fill, from: hi, to: base, color: color, alpha: 0.13)
            }
            color.setStroke()
            line.stroke()
            // 末点：先一圈底色再一个实心点，压在网格线上也不糊
            if let last = pts.last {
                T.cardBg.setFill()
                NSBezierPath(ovalIn: NSRect(x: last.x - 4.2, y: last.y - 4.2,
                                            width: 8.4, height: 8.4)).fill()
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: last.x - 2.6, y: last.y - 2.6,
                                            width: 5.2, height: 5.2)).fill()
            }
        }
        paint(points(a), ca, area: true)
        paint(points(b), cb, area: false)

        // 首尾时间（两个数据源取点数多的那个当刻度）
        let lab = a.count >= b.count ? a : b
        guard let first = lab.first, let last = lab.last else { return }
        let attr: [NSAttributedString.Key: Any] = [.font: T.font(8.5),
                                                   .foregroundColor: T.text3]
        NSAttributedString(string: first.0, attributes: attr)
            .draw(at: NSPoint(x: 0, y: base + 2))
        let s = NSAttributedString(string: last.0, attributes: attr)
        s.draw(at: NSPoint(x: max(0, bounds.width - s.size().width), y: base + 2))
    }
}

/// 带 1px 边框的圆角小盒（外置盘那一行用）。网页 `.hr-ext`：边 9、底 card2。
final class RoundBox: NSView {
    var fill: NSColor = T.card2 { didSet { needsDisplay = true } }
    var edge: NSColor = T.line { didSet { needsDisplay = true } }
    var radius: CGFloat = 9
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        fill.setFill()
        p.fill()
        edge.setStroke()
        p.lineWidth = 1
        p.stroke()
    }
}

/// 把一行内容装进 `RoundBox`（水平内边距 11 / 垂直 6，照网页 `.hr-ext`）
@MainActor
private func mBoxed(_ inner: NSView) -> NSView {
    let box = RoundBox()
    box.translatesAutoresizingMaskIntoConstraints = false
    inner.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(inner)
    NSLayoutConstraint.activate([
        inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 11),
        inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -11),
        inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
        inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
    ])
    return box
}

/// 「网络 ↓1.2M/s ↑3.4K/s  功耗 16.1W  显存 1.02G  进程 322 个」——
/// 标签灰、数值稍亮一档，一段富文本，不排一堆 label（窄卡里会被挤成两行）。
@MainActor
private func mNoteLine(_ parts: [(String, String)]) -> NSView {
    let m = NSMutableAttributedString()
    for (i, p) in parts.enumerated() {
        if i > 0 { m.append(NSAttributedString(string: "   ")) }
        m.append(NSAttributedString(string: p.0, attributes: [
            .font: T.font(10.5), .foregroundColor: T.text3,
        ]))
        m.append(NSAttributedString(string: p.1, attributes: [
            .font: T.font(10.5, .semibold), .foregroundColor: T.text2,
        ]))
    }
    let l = NSTextField(labelWithAttributedString: m)
    l.maximumNumberOfLines = 2
    l.lineBreakMode = .byWordWrapping
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    l.translatesAutoresizingMaskIntoConstraints = false
    return l
}

/// `[["11-27 00:34", 89.5], …]` → 成对数组。取不到就是空，卡面自己降级。
func mSeries(_ v: Any?) -> [(String, Double)] {
    guard let rows = v as? [[Any]] else { return [] }
    return rows.compactMap { r in
        guard r.count >= 2 else { return nil }
        let lab = (r[0] as? String) ?? ""
        if let n = r[1] as? NSNumber { return (lab, n.doubleValue) }
        return nil
    }
}

/// 一位小数，但整数不拖 `.0`（网页 `Math.round(v*10)/10` 就是这个效果：
/// 74.5% 照写，73% 不会写成 73.0%）
func mPct1(_ v: Double) -> String {
    let s = String(format: "%.1f", v)
    return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
}

/// 秒/字节这种「B/s → 1.2M/s」
private func mRate(_ v: Double) -> String {
    if v >= 1_048_576 { return String(format: "%.1fM/s", v / 1_048_576) }
    if v >= 1024 { return String(format: "%.1fK/s", v / 1024) }
    return String(format: "%.0fB/s", v)
}

// MARK: - 巡检页

/// 「这台机器」卡底那两行折叠入口（网页版 `.hwk-sub > summary`）。
///
/// 网页是就地展开；原生卡是固定档位、不滚，就地展开要另做高度自适应，所以这里
/// 做成「跳过去」—— 点一下滚到同一页的「机器规格」/「磁盘文件」那张卡
/// （跟卡头「进程榜 ↗」同一条路）。收起态的信息一点没少：摘要里就写着这台是什么芯片、
/// 主盘还剩多少。
@MainActor
private func hwkSubRow(icon: String, title: String, sum: String, jumpTo: String) -> NSView {
    let box = TapChip()
    box.wantsLayer = true
    box.layer?.backgroundColor = T.card2.cgColor
    box.layer?.borderColor = T.line.cgColor
    box.layer?.borderWidth = 1
    box.layer?.cornerRadius = 9
    box.toolTip = "跳到「\(title)」那张卡"
    box.onTap = { _ in NotificationCenter.default.post(name: .moshanJumpCard, object: jumpTo) }
    box.translatesAutoresizingMaskIntoConstraints = false
    box.heightAnchor.constraint(equalToConstant: 28).isActive = true

    let img = NSImageView()
    img.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium))
    img.contentTintColor = T.text3
    img.imageScaling = .scaleProportionallyUpOrDown
    img.translatesAutoresizingMaskIntoConstraints = false
    img.widthAnchor.constraint(equalToConstant: 15).isActive = true
    img.heightAnchor.constraint(equalToConstant: 15).isActive = true

    let name = tx(title, size: 11.5, weight: .medium, color: T.text2)
    name.setContentHuggingPriority(.required, for: .horizontal)
    let right = tx(sum, size: 10.5, color: T.text3, lines: 1, mono: true)
    right.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    right.alignment = .right

    // 这两行是「点开还有东西」—— 跟网页 .ar 一样用一只小箭头，不给按钮壳
    let arrow = tx("\u{203A}", size: 12, color: T.text3)

    let stack = hstack([img, name, spacer(), right, arrow], spacing: 7)
    box.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}

/// 这台机器：磁盘 / 内存 / CPU / 已经开了 四格 + 外置盘 + 网络功耗显存 + 走势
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

    // 走势与迷你折线的数据源：`series` 是 7 天逐小时快照（[时间, 值]），
    // CPU 那一格优先用 `app_series.cpu`（近两小时、更细），没有就退回 load 曲线。
    let se = cjD(hub.overviewRaw["series"])
    let diskSeries = mSeries(se["disk"])
    let memSeries = mSeries(se["mem"])
    let loadSeries = mSeries(se["load"])
    let appS = cjD(hub.overviewRaw["app_series"])
    let cpuSeries: [Double] = ((appS["cpu"] as? [Any]) ?? []).compactMap { x in
        if let a = x as? [Any], a.count >= 2 { return (a[1] as? NSNumber)?.doubleValue }
        return (x as? NSNumber)?.doubleValue
    }
    // spark 只要「形状」：超过 30 个点就均匀抽稀，免得 160 根折线挤成一团
    func spark(_ raw: [Double]) -> [Double] {
        guard raw.count > 30 else { return raw }
        let step = Double(raw.count - 1) / 29.0
        return (0..<30).map { raw[min(raw.count - 1, Int(Double($0) * step))] }
    }

    // 卡头右侧：时间范围 + 「10 核 · 读于 00:05」—— 网页版把「这份读数是什么时候的」
    // 写在核数后面，不然 25 秒之后看这屏已经不知道是不是实时的。
    let now = cjS(hub.overviewRaw, "now")
    let hhmm = now.count >= 16 ? String(now.dropFirst(11).prefix(5)) : ""
    var head: [String] = []
    if cpus > 0 { head.append("\(cpus) 核") }
    if !hhmm.isEmpty { head.append("读于 \(hhmm)") }

    // 时间范围是要真用的：服务端的 series 天数跟着它走（今天=1 天、7/30 天、全部），
    // 以前原生写死 `range=1d` 谁也没法改。
    let chips = HwChips()
    chips.segs = [.init(key: "today", label: "今天"), .init(key: "7d", label: "7 天"),
                  .init(key: "30d", label: "30 天"), .init(key: "all", label: "全部")]
    chips.current = hub.overviewRange
    chips.onPick = { [weak hub] k in hub?.setOverviewRange(k) }

    // 「进程榜 ↗」：巡检页第 10 张就是它，点了滚过去（跨页也能用，收不到就当没点）
    let proc = BlockButton("进程榜 ↗", size: 10.5) {
        NotificationCenter.default.post(name: .moshanJumpCard, object: "hwproc")
    }
    proc.contentTintColor = T.text3

    let trail = hstack([chips, proc, tx(head.joined(separator: " · "), size: 10.5,
                                        color: T.text3, mono: true)], spacing: 9)
    let (panel, body) = cardShell("这台机器", icon: "desktopcomputer", trailing: trail)
    guard !m.isEmpty else {
        body.addArrangedSubview(mEmpty("没读到机器状态（/api/overview 无响应）"))
        return panel
    }

    // 阈值照网页 `.hw-k`：磁盘 / 内存 ≥90 红、≥80（内存 ≥75）黄；CPU ≥85 黄
    func diskTone(_ v: Double) -> NSColor { v >= 90 ? T.bad : (v >= 80 ? T.warn : T.text) }
    func memTone(_ v: Double) -> NSColor { v >= 90 ? T.bad : (v >= 75 ? T.warn : T.text) }
    let cpuReady = (m["cpu_ready"] as? Bool) ?? true
    let cpuTone: NSColor = (cpu >= 85) ? T.warn : T.text

    let free = cjN(disk, "free_gb"), total = cjN(disk, "total_gb")
    let used = cjN(mem, "mem_gb"), mtot = cjN(mem, "mem_total_gb")
    let rss = cjN(m, "rss_total_gb")

    var memMeta = String(format: "%.1f / %.0f GB", used, mtot)
    if rss > 0 { memMeta += String(format: " · 进程占 %.2f GB", rss) }

    let loadTxt = load.map { String(format: "%.2f", $0) }.joined(separator: " / ")
    let cells: [HwCell] = [
        HwCell(name: "磁盘",
               value: mPct1(diskPct), unit: "%",
               meta: String(format: "剩 %.1f / %.1f GB", free, total),
               pct: diskPct, spark: spark(diskSeries.map { $0.1 }),
               tint: T.pri, tone: diskTone(diskPct)),
        HwCell(name: "内存",
               value: mPct1(memPct), unit: "%",
               meta: memMeta, pct: memPct,
               spark: spark(memSeries.map { $0.1 }), tint: T.ok, tone: memTone(memPct)),
        HwCell(name: "CPU",
               value: cpuReady ? mPct1(cpu) : "—", unit: cpuReady ? "%" : "",
               meta: "\(cpus > 0 ? "\(cpus)" : "—") 核 · 负载 "
                     + (load.first.map { String(format: "%.2f", $0) } ?? "—")
                     + (cpuReady ? "" : " · 刚启动，等第二个样本"),
               pct: cpuReady ? cpu : nil,
               spark: spark(cpuSeries.count > 1 ? cpuSeries : loadSeries.map { $0.1 }),
               tint: T.warn, tone: cpuTone),
        HwCell(name: "已经开了",
               value: mPct1(cjN(m, "uptime_h")), unit: "小时",
               meta: loadTxt.isEmpty ? "" : loadTxt + "（1/5/15 分负载）",
               spark: spark(loadSeries.map { $0.1 }), tint: T.pri, tone: T.text),
    ]
    let grid = HwKpiGrid()
    grid.cells = cells
    grid.translatesAutoresizingMaskIntoConstraints = false
    // 四格是**整块自绘**的（圆角、进度条、迷你折线都在 draw 里按 bounds 画）——
    // 高度被压一点，折线和说明就直接被裁在格子外面，看起来像「这块没数据」。
    // 卡里内容多了以后 AppKit 第一个压的就是它，所以给成必需高度。
    grid.heightAnchor.constraint(equalToConstant: grid.rowH).isActive = true
    body.addArrangedSubview(grid)

    // 外置盘：只画最满的那一个（网页同款），没有就不占位
    let extras = cjA(m["extra_disks"]).filter { cjN($0, "total_gb") >= 1 }
    if let ex = extras.max(by: { cjN($0, "disk_pct") < cjN($1, "disk_pct") }) {
        let p = cjN(ex, "disk_pct")
        let tone: NSColor = p >= 90 ? T.bad : (p >= 80 ? T.warn : T.pri)
        let bar = BarView(value: min(1, max(0, p / 100)), tint: tone)
        bar.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = hstack([
            tx("外置盘 " + cjS(ex, "name", "外置卷"), size: 11, weight: .medium, color: T.text2),
            tx(mPct1(p) + "%", size: 15, weight: .semibold, color: tone, mono: true),
            bar,
            tx(String(format: "剩 %.1f / %.0f GB", cjN(ex, "free_gb"), cjN(ex, "total_gb")),
               size: 10, color: T.text3, mono: true),
        ], spacing: 9)
        body.addArrangedSubview(mBoxed(row))
    }

    // 网络 / 功耗 / 显存 / 进程：不是每台机器都有，有才写
    var note: [(String, String)] = []
    if !net.isEmpty { note.append(("网络 ", "↓" + mRate(cjN(net, "in_bps")) + " ↑" + mRate(cjN(net, "out_bps")))) }
    if cjN(power, "watts") > 0 { note.append(("功耗 ", String(format: "%.1fW", cjN(power, "watts")))) }
    if cjN(gpu, "used_gb") > 0 { note.append(("显存 ", String(format: "%.2fG", cjN(gpu, "used_gb")))) }
    let appN = cjA(hub.overviewRaw["apps"]).count
    if appN > 0 { note.append(("进程 ", "\(appN) 个")) }
    if !note.isEmpty { body.addArrangedSubview(mNoteLine(note)) }

    // 机器走势：磁盘 / 内存双线
    if diskSeries.count > 2 || memSeries.count > 2 {
        // 纵轴不再是 0–100：窗口贴数据走，所以必须把窗口写出来 ——
        // 不然「线在卡中间」会被读成 50%，其实是 74%。
        let win = DualLine.window(diskSeries, memSeries)
        let cap = hstack([
            tx("机器走势（磁盘 / 内存）", size: 10.5, weight: .medium, color: T.text3),
            spacer(),
            tx("\(max(diskSeries.count, memSeries.count)) 点 · 纵轴 "
               + String(format: "%.0f–%.0f%%", win.lo, win.hi),
               size: 10, color: T.text3, mono: true),
        ], spacing: 6)
        body.addArrangedSubview(cap)
        func last(_ s: [(String, Double)]) -> Double { s.last?.1 ?? 0 }
        body.addArrangedSubview(mDotLegend([
            (String(format: "磁盘 %.1f%%", last(diskSeries)), T.pri),
            (String(format: "内存 %.1f%%", last(memSeries)), T.ok),
        ]))
        let chart = DualLine()
        // 92 是独立卡的默认值；这张卡底下还挂着两行折叠入口，走势图矮一点才放得下
        chart.chartH = 78
        chart.a = diskSeries
        chart.b = memSeries
        chart.translatesAutoresizingMaskIntoConstraints = false
        body.addArrangedSubview(chart)
    }

    // 卡底两行「还能收起来看一眼」：机器规格 / 磁盘文件（网页版那两个折叠栏）。
    // 摘要就是这两行存在的意义 —— 不点开也知道这台是什么芯片、主盘还剩多少。
    let sp = cjD(hub.overviewRaw["spec"])
    var specSum = cjS(cjD(sp["chip"]), "name", "")
    let memTotal = cjN(cjD(sp["mem"]), "total_gb")
    if memTotal > 0 {
        specSum += (specSum.isEmpty ? "" : " · ") + String(format: "%.0f GB", memTotal)
    }
    if specSum.isEmpty { specSum = "读取中…" }
    let diskSum = total > 0 ? String(format: "主盘剩 %.1f / %.1f GB", free, total) : "读取中…"
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(hwkSubRow(icon: "cpu", title: "机器规格",
                                      sum: specSum, jumpTo: "mspec"))
    body.addArrangedSubview(hwkSubRow(icon: "internaldrive", title: "磁盘文件",
                                      sum: diskSum, jumpTo: "diskbrowse"))
    return panel
}

/// 机器规格：型号 / 芯片 / 内存 / 系统 / 装了什么
///
/// 「硬件」这一档照网页版重排过（2026-12-05）：网页不是一串「标签　值」——
/// 顶上一颗芯片缩写方块 + 机型名，下面一张**两列**键值表（芯片/架构、CPU/GPU、
/// NPU/内存、缓存/机型、系统/内核、磁盘/SSD），末尾一行显示器，
/// 最底下三颗计数器（83 个应用 / 27 个命令 / 59 个常驻服务）本身就是另外两档的入口。
/// 原来这里只有 7 行竖排文字：架构、缓存、显示器、三颗入口全缺。
@MainActor
func makeMspecCard(_ hub: Hub) -> NSView {
    let sp = cjD(hub.overviewRaw["spec"])
    let os = cjD(sp["os"]), model = cjD(sp["model"]), chip = cjD(sp["chip"])
    let cpu = cjD(sp["cpu"]), gpu = cjD(sp["gpu"]), mem = cjD(sp["mem"]), disk = cjD(sp["disk"])
    let inst = cjD(hub.overviewRaw["installed"])
    let units = cjD(hub.overviewRaw["units"])

    let legend = MLegend("机器规格", [
        "「硬件」= 这台机器本身：芯片、架构、核数、缓存、内存、磁盘、系统版本、显示器。"
        + "底上三颗计数器（应用 / 命令 / 常驻服务）点一下就切到对应那一档。",
        "「软件」= 装了多少应用（/Applications）、多少 brew 命令与 cask 包。"
        + "应用数量多不等于占地方大 —— 体积在「磁盘文件」那张。",
        "「服务」= launchd 里注册了多少常驻项：用户级（登录才起）、全局、守护进程（开机就起），"
        + "再加 brew services 起的那几个。看着多很正常，macOS 自带一多半。",
    ])

    // 自建卡头（不走 mSwitchCard）：卡底那三颗入口也要能切档，
    // 而 mSwitchCard 的芯片排与 paint 都藏在闭包里，外面够不着。
    let stat = tx("", size: 10.5, color: T.text3)
    let bar = MChips(items: [("hw", "硬件"), ("sw", "软件"), ("svc", "服务")],
                     current: MCardPick.resolved("mspec", ["hw", "sw", "svc"]))
    let trail = hstack([stat, bar], spacing: 9)
    let (panel, body) = cardShell("机器规格", icon: "cpu", trailing: trail, legend: legend)

    weak var wBody: NSStackView? = body
    weak var wStat: NSTextField? = stat
    weak var wPanel: NSView? = panel

    func paint(_ mode: String) {
        guard let body = wBody else { return }
        for v in body.arrangedSubviews {
            body.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard !sp.isEmpty else {
            wStat?.stringValue = "—"
            body.addArrangedSubview(mEmpty("没读到规格（/api/overview 还在扫）"))
            return
        }
        let out = mspecRows(mode, sp: sp, os: os, model: model, chip: chip, cpu: cpu,
                            gpu: gpu, mem: mem, disk: disk, inst: inst, units: units,
                            onJump: { k in
                                // 别在按钮的 mouseDown 里把整个 body 拆了 —— 视图正在
                                // 事件栈上，下一帧再切。
                                DispatchQueue.main.async { bar.pick(k) }
                            })
        wStat?.stringValue = out.0
        for v in out.1 { body.addArrangedSubview(v) }
        wPanel?.needsLayout = true
        wPanel?.superview?.needsLayout = true
        if let wPanel { requestFit(wPanel) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak wPanel] in
            if let p = wPanel { requestFit(p) }
        }
    }

    bar.onPick = { k in
        MCardPick.set("mspec", k)
        paint(k)
    }
    paint(bar.current)
    return panel
}

/// 机器规格三档的正文。`onJump` 只给「硬件」档用：底下那三颗计数器要切档。
@MainActor
private func mspecRows(_ mode: String, sp: [String: Any], os: [String: Any],
                       model: [String: Any], chip: [String: Any], cpu: [String: Any],
                       gpu: [String: Any], mem: [String: Any], disk: [String: Any],
                       inst: [String: Any], units: [String: Any],
                       onJump: @escaping (String) -> Void) -> (String, [NSView]) {
    switch mode {
        case "sw":
            let appsList = cjA(inst["apps"])
            let formula = (inst["formula"] as? [String]) ?? []
            let leaves = (inst["leaves"] as? [String]) ?? []
            let cask = (inst["cask"] as? [String]) ?? []
            var rows: [NSView] = [mKpiRow([
                mKpi("应用", "\(appsList.count)"),
                mKpi("brew 命令", "\(formula.count)"),
                mKpi("自己装的", "\(leaves.count)"),
                mKpi("cask 包", "\(cask.count)"),
            ])]
            guard !appsList.isEmpty else { return ("\(appsList.count) 个应用", rows) }
            rows.append(hairline())
            rows.append(tx("应用（按名字）", size: 10.5, weight: .semibold, color: T.text3))
            for a in appsList.sorted(by: { cjS($0, "name") < cjS($1, "name") }).prefix(8) {
                rows.append(mLine(cjS(a, "name", "—"),
                                  right: cjS(a, "ver", cjB(a, "user") ? "用户装" : "")))
            }
            if !leaves.isEmpty {
                rows.append(tx("brew 叶子包：" + leaves.prefix(6).joined(separator: " · "),
                               size: 9.5, color: T.text3, lines: 2))
            }
            return ("\(appsList.count) 个应用 · \(formula.count) 个命令", rows)
        case "svc":
            let user = cjA(units["user"]), global = cjA(units["global"])
            let daemon = cjA(units["daemon"]), brew = cjA(units["brew_services"])
            var rows: [NSView] = [mKpiRow([
                mKpi("用户级", "\(user.count)"),
                mKpi("全局", "\(global.count)"),
                mKpi("守护进程", "\(daemon.count)"),
                mKpi("brew 服务", "\(brew.count)"),
            ])]
            rows.append(hairline())
            rows.append(tx("brew services", size: 10.5, weight: .semibold, color: T.text3))
            if brew.isEmpty {
                rows.append(tx("没有 brew 起的服务", size: 10, color: T.text3))
            } else {
                for b in brew.prefix(4) {
                    let on = cjS(b, "status") == "started"
                    rows.append(mLine(cjS(b, "name", "—"), right: cjS(b, "status", "—"), dot: on))
                }
            }
            rows.append(tx("用户级服务前几个", size: 10.5, weight: .semibold, color: T.text3))
            for u in user.prefix(5) {
                rows.append(mLine(cjS(u, "label", "—"), right: cjS(u, "prog"), dot: nil,
                                  tone: T.text2))
            }
            let total = user.count + global.count + daemon.count
            return ("\(total) 个常驻项", rows)
        default:
            return mspecHardware(sp: sp, os: os, model: model, chip: chip, cpu: cpu,
                                 gpu: gpu, mem: mem, disk: disk,
                                 inst: inst, units: units, onJump: onJump)
    }
}

/// 「硬件」那一档：芯片方块 + 机型 + 两列键值表 + 显示器 + 三颗计数器
@MainActor
private func mspecHardware(sp: [String: Any], os: [String: Any], model: [String: Any],
                           chip: [String: Any], cpu: [String: Any], gpu: [String: Any],
                           mem: [String: Any], disk: [String: Any], inst: [String: Any],
                           units: [String: Any], onJump: @escaping (String) -> Void)
    -> (String, [NSView]) {
    let chipFull = cjS(chip, "name", "—")
    // 方块里只放得下「M4」这种；M4 Pro 缩成 M4P（照网页 `.mshero .bx` 的缩写规则）
    var ab = chipFull.replacingOccurrences(of: "Apple ", with: "")
    for (full, one) in [("Pro", "P"), ("Max", "M"), ("Ultra", "U")] {
        ab = ab.replacingOccurrences(of: full, with: one)
    }
    if ab.isEmpty { ab = "—" }

    // —— 芯片方块 + 机型名 ——
    let badge = RoundBox()
    // 网页这块是 --pri（品牌紫）的 13% 淡底 + 紫字。原生 `T.pri` 是深灰蓝，
    // 照搬就是一块灰方块；品牌紫在原生叫 `pri2`，用它才跟网页一个观感。
    badge.fill = T.pri2.withAlphaComponent(0.13)
    badge.edge = T.pri2.withAlphaComponent(0.24)
    badge.radius = 10
    badge.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        badge.widthAnchor.constraint(equalToConstant: 36),
        badge.heightAnchor.constraint(equalToConstant: 36),
    ])
    let abLabel = tx(ab, size: ab.count > 4 ? 9 : 11, weight: .bold, color: T.pri2)
    badge.addSubview(abLabel)
    NSLayoutConstraint.activate([
        abLabel.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
        abLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
    ])
    let nm = tx(cjS(model, "name", "未知机型"), size: 14, weight: .semibold)
    let sub = tx(chipFull + (cjS(chip, "arch").isEmpty ? "" : " · " + cjS(chip, "arch")),
                 size: 10.5, color: T.text3)
    let hero = hstack([badge, vstack([nm, sub], spacing: 1)], spacing: 10)

    // —— 键值表：一行两对，左右各占一半 ——
    func lbl(_ s: String) -> NSTextField {
        let l = tx(s, size: 10.5, color: T.text3)
        l.setContentHuggingPriority(.required, for: .horizontal)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)
        l.widthAnchor.constraint(equalToConstant: 42).isActive = true
        return l
    }
    /// 值 = 一段主文（可加粗）+ 若干段灰注。整条是一段富文本：
    /// 排成好几个 label 的话，窄卡里它们会各让各的宽度，断得七零八落。
    /// 灰注之间统一用「 · 」连 —— 调用点只写内容，不写分隔符。
    func val(_ main: String, _ notes: [String] = [], bold: Bool = true) -> NSTextField {
        let m = NSMutableAttributedString()
        m.append(NSAttributedString(string: main, attributes: [
            .font: T.font(11.5, bold ? .semibold : .regular),
            .foregroundColor: bold ? T.text : T.text2,
        ]))
        let keep = notes.filter { !$0.isEmpty }
        if !keep.isEmpty {
            m.append(NSAttributedString(string: " · " + keep.joined(separator: " · "), attributes: [
                .font: T.font(10.5), .foregroundColor: T.text3,
            ]))
        }
        let l = NSTextField(labelWithAttributedString: m)
        l.maximumNumberOfLines = 1
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        l.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return l
    }
    func pair(_ k: String, _ v: NSTextField) -> NSView {
        hstack([lbl(k), v, spacer()], spacing: 6)
    }
    func line(_ a: (String, NSTextField), _ b: (String, NSTextField)) -> NSView {
        let row = hstack([pair(a.0, a.1), pair(b.0, b.1)], spacing: 22)
        row.distribution = .fillEqually
        return row
    }

    var rows: [NSView] = [hero]
    let chipV = val(chipFull, [
        cjS(model, "soc").isEmpty ? "" : "SoC " + cjS(model, "soc"),
        cjN(chip, "nm") > 0 ? "\(Int(cjN(chip, "nm"))) nm" : "",
    ])
    let archV = val(cjS(chip, "arch", "—"),
                    [cjS(chip, "arch") == "arm64" ? "Apple Silicon" : ""])
    rows.append(line(("芯片", chipV), ("架构", archV)))

    let coreTxt = "\(Int(cjN(cpu, "cores"))) 核"
    let split = cjN(cpu, "perf") > 0 || cjN(cpu, "eff") > 0
        ? "（\(Int(cjN(cpu, "perf"))) 性能 + \(Int(cjN(cpu, "eff"))) 能效）" : ""
    let cpuV = val(coreTxt, [split])
    let gpuV = val(cjN(gpu, "cores") > 0 ? "\(Int(cjN(gpu, "cores"))) 核" : "—",
                   [cjS(gpu, "metal")])
    rows.append(line(("CPU", cpuV), ("GPU", gpuV)))

    let npuV = val(cjN(chip, "npu_cores") > 0 ? "\(Int(cjN(chip, "npu_cores"))) 核" : "—",
                   [cjN(chip, "npu_cores") > 0 ? "官方标称" : ""])
    let memV = val(cjN(mem, "total_gb") > 0 ? "\(Int(cjN(mem, "total_gb"))) GB" : "—",
                   [cjS(mem, "type"),
                    cjN(chip, "bw_gbs") > 0 ? "\(Int(cjN(chip, "bw_gbs"))) GB/s" : ""])
    rows.append(line(("NPU", npuV), ("内存", memV)))

    var cache: [String] = []
    if cjN(cpu, "l1_kb") > 0 { cache.append("L1 \(Int(cjN(cpu, "l1_kb"))) KB") }
    if cjN(cpu, "l2_mb") > 0 { cache.append("L2 \(Int(cjN(cpu, "l2_mb"))) MB") }
    let cacheV = val(cache.joined(separator: " · "), [
        cjN(cpu, "cacheline") > 0 ? "缓存行 \(Int(cjN(cpu, "cacheline"))) B" : "",
        cjN(cpu, "page_kb") > 0 ? "页 \(Int(cjN(cpu, "page_kb"))) KB" : "",
    ])
    // 行的配对照网页版那张四列网格（行优先填）：
    // 缓存|机型、系统|内核、磁盘|SSD —— 左右两列各自成组，不是随手排的。
    let modelV = val(cjS(model, "id", "—"), [
        cjS(model, "number"),
        cjS(model, "board").isEmpty ? "" : "板 " + cjS(model, "board"),
    ])
    rows.append(line(("缓存", cacheV), ("机型", modelV)))

    let osV = val(cjS(os, "name", "macOS") + " " + cjS(os, "ver"),
                  [cjS(os, "build").isEmpty ? "" : "（\(cjS(os, "build"))）"])
    let kernV = val("Darwin " + cjS(os, "kernel", "—"),
                    [cjS(model, "fw").isEmpty ? "" : "固件 \(cjS(model, "fw"))"])
    rows.append(line(("系统", osV), ("内核", kernV)))

    let diskV = val(cjN(disk, "total_gb") > 0 ? "\(Int(cjN(disk, "total_gb").rounded())) GB" : "—",
                    [mspecDiskLeft(disk)])
    let ssdV = val(cjS(disk, "ssd", "—"), bold: false)
    rows.append(line(("磁盘", diskV), ("SSD", ssdV)))

    // 显示器：一行占满，值比上面两列宽得多，塞进半列只会剩省略号
    let displays = cjA(sp["displays"])
    if let d = displays.first {
        // 「1920 x 1080 @ 60.00Hz」→「1920 × 1080 @ 60Hz」：网页版那条正则的直译，
        // 小数去掉、乘号换成真乘号，但 @ 两边留空格 —— 挤成 1080@60 读着像邮箱。
        var ui = cjS(d, "ui").replacingOccurrences(of: " x ", with: " × ")
        if let r = ui.range(of: #"\.\d+Hz"#, options: .regularExpression) {
            ui.replaceSubrange(r, with: "Hz")
        }
        let res = cjS(d, "res").replacingOccurrences(of: " x ", with: " × ")
        let n = displays.count > 1 ? "显示器（\(displays.count)）" : "显示器"
        rows.append(hstack([lbl(n),
                            val(cjS(d, "name", "—"), [res,
                                                       ui,
                                                       cjB(d, "main") ? "主屏" : ""]),
                            spacer()], spacing: 6))
    }

    // —— 三颗计数器：每一颗都是另一档的入口 ——
    let apps = cjA(inst["apps"]).count
    let leaves = (inst["leaves"] as? [String])?.count ?? 0
    let uAll = cjA(units["user"]).count + cjA(units["global"]).count + cjA(units["daemon"]).count
    let uOn = cjA(units["user"]).filter { cjB($0, "running") }.count
    func jump(_ n: Int, _ label: String, _ entry: String, _ tab: String) -> NSView {
        let box = TapChip()
        box.wantsLayer = true
        box.layer?.backgroundColor = T.card2.cgColor
        box.layer?.borderColor = T.line.cgColor
        box.layer?.borderWidth = 1
        box.layer?.cornerRadius = 10
        box.toolTip = "切到「\(label)」那一档"
        box.onTap = { _ in onJump(tab) }
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let num = tx("\(n)", size: 15, weight: .semibold, color: T.text, mono: true)
        num.setContentHuggingPriority(.required, for: .horizontal)
        let name = tx(label, size: 10.5, color: T.text3)
        name.setContentHuggingPriority(.required, for: .horizontal)
        let ent = tx(entry, size: 9.5, color: T.text3)
        ent.alignment = .right
        let inner = hstack([num, name, spacer(), ent], spacing: 5)
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 11),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -11),
            inner.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        return box
    }
    let pills = hstack([
        jump(apps, "个应用", "看清单 ›", "sw"),
        jump(leaves, "个命令", "brew ›", "sw"),
        jump(uAll, "个常驻服务", "\(uOn) 在跑 ›", "svc"),
    ], spacing: 9)
    pills.distribution = .fillEqually
    rows.append(pills)

    // 卡头右侧：芯片 · 内存（跟网页 #mspecStat 一致）
    let memGb = cjN(mem, "total_gb")
    let head = [chipFull, memGb > 0 ? "\(Int(memGb)) GB" : ""]
        .filter { !$0.isEmpty }.joined(separator: " · ")
    return (head, rows)
}

/// 「228 GB 剩 55.8 GB（24%）」里的后半句
private func mspecDiskLeft(_ disk: [String: Any]) -> String {
    let total = cjN(disk, "total_gb"), free = cjN(disk, "free_gb")
    guard total > 0, free >= 0 else { return "" }
    return "剩 \(mPct1(free)) GB（\(Int((free / total * 100).rounded()))%）"
}


/// 磁盘文件：主盘 + 各外挂卷
@MainActor
func makeDiskBrowseCard(_ hub: Hub) -> NSView {
    let m = cjD(hub.overviewRaw["machine"])
    let main = cjD(m["disk"])
    let extra = cjA(m["extra_disks"])
    let d = hub.dash?.disk
    let (panel, body) = cardShell("磁盘容量", icon: "internaldrive",
                                  trailing: tx(d?.freeH.map { "可用 \($0)" } ?? "", size: 10.5,
                                               color: T.text3, mono: true))

    if main.isEmpty && extra.isEmpty {
        body.addArrangedSubview(mEmpty("没读到磁盘信息"))
        return panel
    }
    func tone(_ v: Double) -> NSColor { v >= 92 ? T.bad : (v >= 85 ? T.warn : T.accent) }

    // 一个卷 = 「名字 ……… 75% · 172/228G」+ 一条容量条
    func volRow(_ name: String, pct: Double, sub: String) -> [NSView] {
        [mLine(name, right: String(format: "%.0f%% · ", pct) + sub,
               tone: pct >= 90 ? T.warn : T.text),
         BarView(value: pct / 100, tint: tone(pct))]
    }

    // 名字改成「磁盘容量」：这里只画容量，不做文件浏览 —— 原来叫「磁盘文件」，
    // 人家点进来以为是能翻目录的。所有卷（含 4 个 1G 以上的安装盘）全列，
    // 两栏摆开，不再用一句「另有 N 个没列」糊过去。
    let vols = extra.filter { cjN($0, "total_gb") >= 1 }
    var left: [NSView] = [], right: [NSView] = []
    if !main.isEmpty {
        let pct = cjN(main, "disk_pct")
        left += volRow("系统盘", pct: pct,
                       sub: String(format: "%.0f/%.0fG", cjN(main, "used_gb"), cjN(main, "total_gb")))
    }
    if vols.count <= 3 {
        for v in vols {
            left += volRow(cjS(v, "name", cjS(v, "mount")), pct: cjN(v, "disk_pct"),
                           sub: String(format: "可用 %.0fG", cjN(v, "free_gb")))
        }
    } else {
        let half = (vols.count + 1) / 2
        for v in vols.prefix(half) {
            left += volRow(cjS(v, "name", cjS(v, "mount")), pct: cjN(v, "disk_pct"),
                           sub: String(format: "可用 %.0fG", cjN(v, "free_gb")))
        }
        for v in vols.dropFirst(half) {
            right += volRow(cjS(v, "name", cjS(v, "mount")), pct: cjN(v, "disk_pct"),
                            sub: String(format: "可用 %.0fG", cjN(v, "free_gb")))
        }
    }
    if right.isEmpty {
        for v in left { body.addArrangedSubview(v) }
    } else {
        let l = VStackFill(left, spacing: 4)
        let r = VStackFill(right, spacing: 4)
        let row = hstack([l, r], spacing: 26, align: .top)
        row.distribution = .fillEqually
        body.addArrangedSubview(row)
    }
    let small = extra.count - vols.count
    body.addArrangedSubview(hairline())
    body.addArrangedSubview(tx(small > 0
        ? "\(vols.count) 个卷在列 · 另有 \(small) 个 dmg 安装盘（<1G，不算进来）"
        : "\(vols.count) 个卷在列 · 容量按 APFS 卷算", size: 10, color: T.text3))
    return panel
}

/// 巡检日志：常驻状态 + 中断条 + 每轮一条的流水 + 跑一轮 / 自愈
///
/// 照网页版重排（2026-12-05）。网页这张卡的重点不是「最新一轮通过没通过」——
/// 那是 KPI 数字能答的；它答的是「昨天到底断了多久、哪一轮修了什么」，
/// 所以主体是**每轮一条的流水**（时间 / 判定 / 查了什么 · 来源 / 报告入口），
/// 上面压一条最近的中断（多久 + 哪种断法），最上面一行常驻状态和两个动作。
/// 原来这里只有四格数字 + 一句「没有待处理项」，历史一条都看不到。
@MainActor
func makeInspLogCard(_ hub: Hub) -> NSView {
    let ins = cjD(hub.dashRaw["inspect"])
    let alive = cjD(ins["alive"])
    let downs = cjA(ins["downs"])
    var rows = cjA(ins["rows"])

    // /api/inspect/state 是「手动那一轮」的实时态；dash 的 rows 才是流水。
    // 两个口子都可能单边失败，所以缺了流水就用 repair.result 拼一行兜底。
    let repair = cjD(hub.inspectRaw["repair"])
    let res = cjD(repair["result"])
    let running = cjB(repair, "running")
    if rows.isEmpty, !res.isEmpty {
        let total = Int(cjN(res, "checks_total")), bad = Int(cjN(res, "failed"))
        rows = [[
            "at": cjS(res, "at", "—"),
            "verdict": bad > 0 ? "有问题" : "通过",
            "level": bad > 0 ? "warn" : "ok",
            "brief": "\(Int(cjN(res, "checks_passed")))/\(total) 检查",
            "src": "巡检 + 自愈",
            "report": cjS(res, "report"),
        ]]
    }

    let at = cjS(rows.first ?? [:], "at", cjS(res, "at", ""))
    let (panel, body) = cardShell("巡检日志", icon: "doc.text.magnifyingglass",
                                  trailing: tx(mShortTime(at), size: 10.5,
                                               color: T.text3, mono: true))

    guard !rows.isEmpty else {
        body.addArrangedSubview(mEmpty("还没跑过巡检（口令：8774 的 /api/repair）"))
        body.addArrangedSubview(hstack([runButton(hub, running), healButton(hub, running),
                                        spacer()], spacing: 8))
        return panel
    }

    // —— 第一行：常驻状态 + 两个动作 ——
    // 超 180 秒没刷就红：alive 文件是「上次心跳」，进程死了文件还躺着。
    let fresh = cjB(alive, "fresh")
    var live = NSMutableAttributedString()
    let liveText = fresh
        ? "常驻\(cjB(alive, "always") ? "" : "（按需）") · 已连续 "
        : "常驻进程没在跑"
    live.append(NSAttributedString(string: liveText, attributes: [
        .font: T.font(11.5), .foregroundColor: T.text2,
    ]))
    if fresh, !cjS(alive, "up").isEmpty {
        live.append(NSAttributedString(string: cjS(alive, "up"), attributes: [
            .font: T.font(11.5, .semibold), .foregroundColor: T.text,
        ]))
    }
    if fresh, cjN(alive, "pid") > 0 {
        live.append(NSAttributedString(string: " · pid \(Int(cjN(alive, "pid")))", attributes: [
            .font: T.mono(10.5), .foregroundColor: T.text3,
        ]))
    }
    if !fresh, !cjS(alive, "at").isEmpty {
        live.append(NSAttributedString(string: "（最后心跳 \(mHm(cjS(alive, "at")))）", attributes: [
            .font: T.font(10.5), .foregroundColor: T.text3,
        ]))
    }
    let liveLabel = NSTextField(labelWithAttributedString: live)
    liveLabel.maximumNumberOfLines = 1
    liveLabel.lineBreakMode = .byTruncatingTail
    liveLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let liveRow = hstack([DotView(on: fresh), liveLabel, spacer(),
                          runButton(hub, running), healButton(hub, running)], spacing: 8)
    body.addArrangedSubview(liveRow)

    // —— 中断条：只放最近一次（历史都在下面的流水里）——
    // 收成一行：多久 + 哪种断法。原因和处理办法放 tooltip —— 常驻摆着要占三四行，
    // 把真正要看的流水推下去。
    if let dn = downs.last {
        let box = TapChip()
        box.toolTip = [cjS(dn, "reason"), cjS(dn, "fix")]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        box.onTap = { _ in PluginActions.open("/?v=ops#card=inspLog") }
        box.translatesAutoresizingMaskIntoConstraints = false
        let t = tx(mShortTime(cjS(dn, "from")), size: 11, color: T.text3, mono: true)
        t.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let v = tx("中断", size: 11, weight: .semibold, color: T.bad)
        v.widthAnchor.constraint(equalToConstant: 30).isActive = true
        let dur = cjS(dn, "duration")
        let title = cjS(dn, "title")
        let box2 = NSMutableAttributedString()
        if !dur.isEmpty {
            box2.append(NSAttributedString(string: dur, attributes: [
                .font: T.font(11.5, .semibold), .foregroundColor: T.text,
            ]))
        }
        if !title.isEmpty {
            box2.append(NSAttributedString(string: (dur.isEmpty ? "" : " · ") + title, attributes: [
                .font: T.font(11.5), .foregroundColor: T.text2,
            ]))
        }
        let mid = NSTextField(labelWithAttributedString: box2)
        mid.maximumNumberOfLines = 1
        mid.lineBreakMode = .byTruncatingTail
        mid.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let x = tx("已恢复 ›", size: 10.5, color: T.ok)
        let row = hstack([t, v, mid, spacer(), x], spacing: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            row.topAnchor.constraint(equalTo: box.topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
        ])
        body.addArrangedSubview(box)
    }

    body.addArrangedSubview(hairline())

    // —— 流水：一行一轮 ——
    // 卡是固定档、不滚，所以只画放得下的前 N 条；剩下的用脚注交代去处。
    let shown = 9
    var list: [NSView] = []
    for (i, r) in rows.prefix(shown).enumerated() {
        if i > 0 { list.append(hairline(T.lineSoft)) }
        list.append(inspRowView(r))
    }
    body.addArrangedSubview(VStackFill(list, spacing: 0))
    if rows.count > shown {
        body.addArrangedSubview(tx("共 \(rows.count) 轮 · 更早的在网页版这张卡里",
                                   size: 10, color: T.text3))
    }
    return panel
}

/// 流水一行：「时间 / 判定 / 查了什么 · 来源 / 报告 ›」，跟网页 `.ilg-i` 同一套列
@MainActor
private func inspRowView(_ r: [String: Any]) -> NSView {
    let t = tx(mShortTime(cjS(r, "at")), size: 11, color: T.text3, mono: true)
    t.widthAnchor.constraint(equalToConstant: 76).isActive = true
    let level = cjS(r, "level")
    let tone: NSColor = level == "ok" ? T.ok : (level == "bad" ? T.bad
                                               : (level == "warn" ? T.warn : T.text2))
    let v = tx(cjS(r, "verdict", "—"), size: 11, weight: .semibold, color: tone)
    v.widthAnchor.constraint(equalToConstant: 30).isActive = true

    // 摘要分两段：前面是「检查了什么」，后面淡色跟来源 / 磁盘 / 待人工。
    // 来源排第一 —— 看历史最想知道的是「这轮自己动手了没」。
    var tail: [String] = []
    if !cjS(r, "src").isEmpty { tail.append(cjS(r, "src")) }
    let downSvc = (r["down_svc"] as? [String]) ?? []
    if !downSvc.isEmpty { tail.append("离线 " + downSvc.joined(separator: "/")) }
    if cjN(r, "disk") > 0 { tail.append("磁盘 \(Int(cjN(r, "disk")))%") }
    let unres = (r["unresolved"] as? [String]) ?? []
    if !unres.isEmpty { tail.append("待人工 " + unres.joined(separator: "/")) }

    let m = NSMutableAttributedString()
    m.append(NSAttributedString(string: cjS(r, "brief"), attributes: [
        .font: T.font(11.5), .foregroundColor: T.text2,
    ]))
    if !tail.isEmpty {
        m.append(NSAttributedString(string: "  " + tail.joined(separator: " · "), attributes: [
            .font: T.font(10.5), .foregroundColor: T.text3,
        ]))
    }
    let mid = NSTextField(labelWithAttributedString: m)
    mid.maximumNumberOfLines = 1
    mid.lineBreakMode = .byTruncatingTail
    mid.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let report = cjS(r, "report")
    let rep = tx(report.isEmpty ? "" : "报告 ›", size: 10, color: T.pri)
    let row = hstack([t, v, mid, spacer(), rep], spacing: 8)
    // 24 = 11.5pt 字 + 上下各 6 的呼吸；网页 `.ilg-i` 是 padding 6px，换算下来一个节奏
    row.heightAnchor.constraint(equalToConstant: 24).isActive = true
    row.toolTip = report.isEmpty ? "这一轮没留下报告文件"
        : "点开看这一轮的报告（在网页版这张卡里）"
    return row
}

@MainActor
private func runButton(_ hub: Hub, _ running: Bool) -> NSView {
    inspPill(running ? "正在巡检…" : "跑一轮", primary: false, enabled: !running) {
        Task { await PluginActions.inspect(hub, heal: false) }
    }
}

@MainActor
private func healButton(_ hub: Hub, _ running: Bool) -> NSView {
    inspPill("巡检并自愈", primary: true, enabled: !running) {
        Task { await PluginActions.inspect(hub, heal: true) }
    }
}

/// 网页 `.ilg-b` 那种小方钮（22 高、可见边）。卡里用文本链会跟「报告 ›」混成一片，
/// 动作得看得出是按钮。
@MainActor
private func inspPill(_ title: String, primary: Bool, enabled: Bool,
                      action: @escaping () -> Void) -> NSView {
    let box = TapChip()
    box.wantsLayer = true
    box.layer?.backgroundColor = (primary ? T.priSoft : T.card2).cgColor
    box.layer?.borderColor = (primary ? T.priLine : T.line).cgColor
    box.layer?.borderWidth = 1
    box.layer?.cornerRadius = 7
    box.translatesAutoresizingMaskIntoConstraints = false
    box.heightAnchor.constraint(equalToConstant: 22).isActive = true
    if enabled { box.onTap = { _ in action() } }
    box.toolTip = title
    let l = tx(title, size: 11, color: enabled ? (primary ? T.pri : T.text2) : T.text3)
    box.addSubview(l)
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}

/// 「2026-12-05 01:04:36」→「12-05 01:04」（网页 `at.slice(5,16)`）
private func mShortTime(_ s: String) -> String {
    s.count >= 16 ? String(s.dropFirst(5).prefix(11)) : s
}

/// 只取时:分
private func mHm(_ s: String) -> String {
    s.count >= 16 ? String(s.dropFirst(11).prefix(5)) : s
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
///
/// 照网页版重排（2026-12-05）：一只狗 + 一个大数字（此刻终端类进程合计多少，跟基线比），
/// 下面那片是「过去几场风暴」的流水；没出事时那片只有一句「没发现终端风暴」。
/// 以前这里是三行小字：`65.6` 带小数没单位、基线写成「阈值」、底下一句「最近没出事」——
/// 读不出「这算不算高」，历史也一条都看不到（模型读的还是另一个口子的字段）。
@MainActor
func makeStormCard(_ hub: Hub) -> NSView {
    let st = hub.dash?.storm
    let now = st?.nowMb ?? 0
    let base = st?.baseMb ?? 0
    let thr = st?.thresholdMb ?? 0
    let items = st?.items ?? []
    let sampled = st?.sampled ?? false
    let rawAt = st?.at ?? ""
    let at = rawAt.count >= 16 ? String(rawAt.dropFirst(5).prefix(11)) : rawAt
    let hot = thr > 0 && now >= thr

    let legend = MLegend("风暴看门狗", [
        "「此刻」= 这一轮采样里，终端类进程（终端、编辑器、渲染进程）合计占多少内存。"
        + "基线是平时的水位，门槛是「该抬头了」那条线（默认 1.2 GB）。",
        "没出事时它只是一只趴着的狗，账一直在记：每 5 分钟扫一遍进程采样，超门槛才记一场。",
        "下面那片是过去几场风暴：起止时间、峰值、那一刻最占内存的几个进程。"
        + "原生卡固定档不滚，只画最近几场；全部历史在网页版这张卡里。",
    ])
    let (panel, body) = cardShell("风暴看门狗", icon: "dog",
                                  customIcon: swDogChip(),
                                  trailing: tx(at, size: 10.5, color: T.text3, mono: true),
                                  legend: legend, stretchBody: true)
    guard st != nil else {
        body.addArrangedSubview(mEmpty("没读到看门狗账本（dash 里没有 storm 段）"))
        return panel
    }

    // —— 顶部：狗 + 此刻 / 基线 ——
    // 数字与单位同一个 label、同一个字号，照网页 `swMB` 取整（65 MB，不是 65.6）；
    // 拆成两个的话，窄卡里它们会各让各的宽度。
    let big = tx(sampled ? (now > 0 ? swMem(now) : "0 MB") : "—",
                 size: 20, weight: .semibold, color: hot ? T.bad : T.text)
    let sub = tx(swSubtitle(now: now, base: base, thr: thr, sampled: sampled, hot: hot),
                 size: 11.5, color: T.text3)
    body.addArrangedSubview(hstack([DogHeadView(size: 54, hot: hot),
                                    vstack([big, sub], spacing: 3, align: .leading),
                                    spacer()], spacing: 13))

    // —— 剩下那片：没出事是一句居中的人话，出事是每场一格的流水 ——
    // 高度跟着卡高走（卡能被拖高）：body 可用高 = 卡高 − 77（卡头 12+26+12+1 与上下各 13），
    // 这里已经有 54 的狗 + 6 的间距，剩下的都给这片。
    let rest = NSView()
    rest.translatesAutoresizingMaskIntoConstraints = false
    body.addArrangedSubview(rest)
    rest.heightAnchor.constraint(equalTo: panel.heightAnchor, constant: -137).isActive = true

    if items.isEmpty {
        let stack = vstack([
            tx(sampled ? "没发现终端风暴" : "采样刚接上", size: 13.5, weight: .semibold,
               color: sampled ? T.ok : T.text3),
            tx(sampled ? "终端一直在门槛以下" : "很快就会有数", size: 12.5, color: T.text3),
        ], spacing: 5, align: .centerX)
        rest.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: rest.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: rest.centerYAnchor),
        ])
    } else {
        // 网页那张是「越新越靠下、整片自己滚」；原生不滚，就取最近三场、从新到旧排。
        let shown = Array(items.suffix(3).reversed())
        let top = max(1, items.map { $0.peakMb ?? 0 }.max() ?? 1)
        let list = VStackFill([], spacing: 5)
        for it in shown { list.addArrangedSubview(swItem(it, peakMax: top)) }
        rest.addSubview(list)
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: rest.topAnchor),
            list.leadingAnchor.constraint(equalTo: rest.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: rest.trailingAnchor),
        ])
        if items.count > shown.count {
            let foot = tx("共 \(items.count) 场 · 更早的在网页版这张卡里", size: 10, color: T.text3)
            rest.addSubview(foot)
            foot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                foot.topAnchor.constraint(equalTo: list.bottomAnchor, constant: 6),
                foot.leadingAnchor.constraint(equalTo: rest.leadingAnchor),
            ])
        }
    }
    return panel
}

/// `65.6 → 65 MB`、`1180 → 1.2 GB`（网页 `swMB`：过 1024 换 GB，过 10240 不要小数位）
private func swMem(_ v: Double) -> String {
    if v <= 0 { return "—" }
    if v >= 1024 {
        let g = v / 1024
        return String(format: g >= 10 ? "%.0f GB" : "%.1f GB", g)
    }
    return "\(Int(v.rounded())) MB"
}

/// 大数字底下那行：没采样 / 超门槛 / 正常 三种说法，照网页 `swBase`
private func swSubtitle(now: Double, base: Double, thr: Double, sampled: Bool, hot: Bool) -> String {
    if !sampled { return "还没有进程采样" }
    if hot { return "超过门槛 \(swMem(thr))，桌面上应该正冒窗口" }
    if now > 0 { return "基线 \(swMem(base)) · 门槛 \(swMem(thr))" }
    return "这台机器上没有终端窗口在跑"
}

/// 一场风暴的起止：「12-04 03:06」；跨小时补上收尾，跨天退化成整串（同网页 `span`）
private func swSpan(_ it: DashStorm.Item) -> String {
    let a = it.start ?? "", b = it.end ?? ""
    let t0 = a.count >= 16 ? String(a.dropFirst(5).prefix(11)) : a
    guard b.count >= 16, a.prefix(16) != b.prefix(16) else { return t0 }
    if a.prefix(10) == b.prefix(10) { return t0 + "–" + String(b.dropFirst(11).prefix(5)) }
    return t0 + "–" + String(b.dropFirst(5).prefix(11))
}

/// 那一刻最占内存的几个进程：`WezTerm 812 MB · Code 403 MB`
private func swProcs(_ it: DashStorm.Item) -> String {
    let ps = (it.procs ?? []).map { "\($0.name) \(swMem($0.mb))" }.joined(separator: " · ")
    return ps.isEmpty ? "终端类进程" : ps
}

/// 卡头那颗小方托：26×26 淡紫底 + 紫狗脸（网页 `.ci` 就是把 `.sw-dog` 缩到 16px）
@MainActor
private func swDogChip() -> NSView {
    let chip = NSView()
    chip.translatesAutoresizingMaskIntoConstraints = false
    chip.wantsLayer = true
    // 跟网页 `.ci` 一样是品牌紫的淡底 + 紫线。原生 `T.pri` 是深灰蓝（会变成一块灰方块），
    // 品牌紫在原生叫 `pri2`，机器规格那颗芯片方块也是这么取的色。
    chip.layer?.backgroundColor = T.pri2.withAlphaComponent(0.13).cgColor
    chip.layer?.cornerRadius = 8
    let dog = DogHeadView(size: 15, tint: T.pri2)
    chip.addSubview(dog)
    NSLayoutConstraint.activate([
        chip.widthAnchor.constraint(equalToConstant: 26),
        chip.heightAnchor.constraint(equalToConstant: 26),
        dog.centerXAnchor.constraint(equalTo: chip.centerXAnchor),
        dog.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
    ])
    return chip
}

/// 一场风暴一格（网页 `.sw-i`）：时间 / 峰值 · 那一刻的进程 / 一条峰值占比的细条
@MainActor
private func swItem(_ it: DashStorm.Item, peakMax: Double) -> NSView {
    let box = RoundBox()
    box.fill = T.card2
    box.edge = T.lineSoft
    box.radius = 9
    box.translatesAutoresizingMaskIntoConstraints = false
    box.toolTip = (it.peakAt ?? "").isEmpty ? nil : "峰值出现在 \(it.peakAt!)"

    let t = tx(swSpan(it), size: 11.5, color: T.text3, mono: true)
    let m = tx(swMem(it.peakMb ?? 0), size: 12.5, weight: .semibold, color: T.bad, mono: true)
    let k = tx(swProcs(it), size: 11.5, color: T.text2)

    let barBox = NSView()
    barBox.translatesAutoresizingMaskIntoConstraints = false
    barBox.wantsLayer = true
    barBox.layer?.backgroundColor = T.line.cgColor
    barBox.layer?.cornerRadius = 1.5
    barBox.layer?.masksToBounds = true
    let barFill = NSView()
    barFill.translatesAutoresizingMaskIntoConstraints = false
    barFill.wantsLayer = true
    barFill.layer?.backgroundColor = T.bad.withAlphaComponent(0.75).cgColor
    barBox.addSubview(barFill)
    let ratio = max(0.06, min(1, (it.peakMb ?? 0) / max(1, peakMax)))
    NSLayoutConstraint.activate([
        barBox.heightAnchor.constraint(equalToConstant: 3),
        barFill.leadingAnchor.constraint(equalTo: barBox.leadingAnchor),
        barFill.topAnchor.constraint(equalTo: barBox.topAnchor),
        barFill.bottomAnchor.constraint(equalTo: barBox.bottomAnchor),
        barFill.widthAnchor.constraint(equalTo: barBox.widthAnchor, multiplier: ratio),
    ])

    for v in [t, m, k, barBox] { box.addSubview(v) }
    NSLayoutConstraint.activate([
        t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        t.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
        m.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        m.centerYAnchor.constraint(equalTo: t.centerYAnchor),
        m.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 8),
        k.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        k.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        k.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 2),
        barBox.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        barBox.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        barBox.topAnchor.constraint(equalTo: k.bottomAnchor, constant: 5),
        barBox.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
    ])
    return box
}

/// 网页版那只狗脸（`.sw-dog` 的 64×64 描边图）。
/// SF Symbols 的 `dog` 是整只侧身狗，不是这张脸，所以 SVG 的路径直接搬过来画；
/// 出事（hot）变红、抬头 1pt —— 不用读数字也知道出事了。
final class DogHeadView: NSView {
    private let baked: CGFloat
    var hot: Bool { didSet { needsDisplay = true } }
    var tint: NSColor? { didSet { needsDisplay = true } }

    init(size: CGFloat, hot: Bool = false, tint: NSColor? = nil) {
        self.baked = size
        self.hot = hot
        self.tint = tint
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: baked, height: baked) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = min(bounds.width, bounds.height) / 64
        guard s > 0 else { return }
        let ink = tint ?? (hot ? T.bad : T.text2)
        let stroke = ink.withAlphaComponent(tint == nil && !hot ? 0.9 : 1)
        let lw = 2.4 * s

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // 抬头：flipped 坐标里往上 = y 减小
        if hot { ctx.translateBy(x: 0, y: -1) }

        func scaled(_ p: NSBezierPath) {
            p.transform(using: AffineTransform(scale: s))
            p.lineWidth = lw
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
        }

        // 耳朵先画：拿卡片底色填上，狗头的轮廓线才不会从耳廓里穿过去。
        for cx in [16.4, 47.6] {
            let p = NSBezierPath(ovalIn: NSRect(x: cx - 4.9, y: 29.6 - 9.8,
                                                width: 9.8, height: 19.6))
            scaled(p)
            T.cardBg.setFill()
            p.fill()
            stroke.setStroke()
            p.stroke()
        }

        // 头（`M17.6 31.4c…` 那串贝塞尔，控制点按 SVG 的反射规则算好）
        let head = NSBezierPath()
        head.move(to: NSPoint(x: 17.6, y: 31.4))
        head.curve(to: NSPoint(x: 32, y: 19.6),
                   controlPoint1: NSPoint(x: 17.6, y: 24.2),
                   controlPoint2: NSPoint(x: 24, y: 19.6))
        head.curve(to: NSPoint(x: 46.4, y: 31.4),
                   controlPoint1: NSPoint(x: 40, y: 19.6),
                   controlPoint2: NSPoint(x: 46.4, y: 24.2))
        head.line(to: NSPoint(x: 46.4, y: 39.6))
        head.curve(to: NSPoint(x: 32, y: 52.4),
                   controlPoint1: NSPoint(x: 46.4, y: 47.4),
                   controlPoint2: NSPoint(x: 40, y: 52.4))
        head.curve(to: NSPoint(x: 17.6, y: 39.6),
                   controlPoint1: NSPoint(x: 24, y: 52.4),
                   controlPoint2: NSPoint(x: 17.6, y: 47.4))
        head.close()
        scaled(head)
        stroke.setStroke()
        head.stroke()

        // 眼睛（SVG 是 stroke-width 4.2 的圆点）/ 鼻子 / 嘴
        for ex in [25.6, 38.4] {
            let p = NSBezierPath(ovalIn: NSRect(x: ex - 2.1, y: 29.3, width: 4.2, height: 4.2))
            scaled(p)
            stroke.setFill()
            p.fill()
        }
        let nose = NSBezierPath(ovalIn: NSRect(x: 32 - 3.7, y: 39.4 - 2.7, width: 7.4, height: 5.4))
        scaled(nose)
        stroke.setFill()
        nose.fill()

        let mouth = NSBezierPath()
        mouth.move(to: NSPoint(x: 32, y: 42.1))
        mouth.line(to: NSPoint(x: 32, y: 44.7))
        mouth.move(to: NSPoint(x: 32, y: 44.7))
        mouth.curve(to: NSPoint(x: 28.6, y: 42.8),
                    controlPoint1: NSPoint(x: 30.3, y: 44.7),
                    controlPoint2: NSPoint(x: 29.2, y: 43.8))
        mouth.move(to: NSPoint(x: 32, y: 44.7))
        mouth.curve(to: NSPoint(x: 35.4, y: 42.8),
                    controlPoint1: NSPoint(x: 33.7, y: 44.7),
                    controlPoint2: NSPoint(x: 34.8, y: 43.8))
        scaled(mouth)
        stroke.setStroke()
        mouth.stroke()

        ctx.restoreGState()
    }
}

// MARK: - 进程消耗（CPU / 内存 / 磁盘写 / 网络 / 耗电 / Token）

/// 六个维度同一张卡：一条时间轴折线（这个维度里最闹的五个进程）+ 一份排行。
///
/// 照网页版重排（2026-12-05）。之前原生只有「谁此刻最大」的四行条形，三处对不上：
///   1. 卡头只有一串「345 个进程」，没有整机已用内存 / 累计 token，也没有折线 ——
///      看得见谁最大，看不见它是刚窜上来的还是已经啃了一小时；
///   2. 维度芯片挤在卡头右边，网页是卡头下面单独一排（`.hw-tabbar`）；
///   3. 排行只有名字和条，没有应用图标、没有「15 个进程」这种合并注记、右边也没读数。
/// 现在按网页的四段来：维度排 → 折线（含图例）→ 十行排行 → 口径脚注。
@MainActor
func makeHwProcCard(_ hub: Hub) -> NSView {
    let apps = cjA(hub.overviewRaw["apps"])
    // 今日各客户端的 token（hourly[].apps 是 {客户端: {in,out,calls}}，按名字合起来）
    var tokByApp: [String: Double] = [:]
    for h in cjA(cjD(hub.overviewRaw["tokens"])["hourly"]) {
        for (k, v) in cjD(h["apps"]) {
            tokByApp[k.lowercased(), default: 0] += cjN(cjD(v), "in") + cjN(cjD(v), "out")
        }
    }

    let legend = MLegend("进程消耗", [
        "六个口径同一张卡：上面一条时间轴折线，下面一份排行。折线只画这个维度里最闹的"
        + "五个进程 —— 再多的线挤在一起，谁也认不出谁。",
        "「此刻」是每 10 秒一笔采样，服务端降采样到 30 秒一点返回；折线是近一小时。"
        + "磁盘与网络都是**每秒**速率（这一轮采样减上一轮，再除以间隔），不是累计量。",
        "同一应用开的一堆 helper 已经被后端按名字合并了，名字后面会标「N 个进程」——"
        + "不写清楚的话，这里的数会比活动监视器里最大的那一行还大，看着像错了。",
        "耗电是按 CPU 时间估的：风扇不转的时候这个数不准，只用来比大小。"
        + "token 那一档不是硬件指标（按天记、归不到单个进程），所以按客户端排。",
    ])

    // 卡头右侧那句话随档位变（网页 `hwpStat`）：硬件五档报「在册 / 已用 / 累计」，
    // Token 档报「总量 / 缓存命中 / 轮数」。内存这里**不能按进程相加** ——
    // footprint 的共享页会在每个进程里各记一遍，16 GB 的机器能加出 22.9 GB。
    let machine = cjD(hub.overviewRaw["machine"])
    let mem = cjD(machine["mem"])
    let tokAll = cjN(cjD(cjD(hub.overviewRaw["tokens"])["totals"]), "total")
    var statText = "\(apps.count) 个进程在册"
    if cjN(mem, "mem_gb") > 0 {
        statText += " · 已用 \(hwpNum(cjN(mem, "mem_gb"))) / \(hwpNum(cjN(mem, "mem_total_gb"))) GB"
    }
    if tokAll > 0 { statText += " · \(hwTokN(tokAll)) tok" }
    let stat = tx(statText, size: 10.5, color: T.text3)
    stat.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let keys = hwpM.map { $0.k }
    let bar = MChips(items: hwpM.map { ($0.k, $0.label) },
                     current: MCardPick.resolved("hwproc", keys))
    let (panel, body) = cardShell("进程消耗", icon: "chart.bar",
                                  trailing: stat, legend: legend)

    // 维度排单独一行（网页在卡头下面，不在卡头里）：切档只换下面的内容，
    // 这排自己留着 —— 每次重建它，点中的那颗会闪一下才亮。
    body.addArrangedSubview(hstack([bar, spacer()], spacing: 0))
    let content = VStackFill([], spacing: 6)
    body.addArrangedSubview(content)

    weak var wContent: NSStackView? = content
    weak var wPanel: NSView? = panel
    weak var wStat: NSTextField? = stat

    func paint(_ k: String) {
        guard let content = wContent else { return }
        for v in content.arrangedSubviews {
            content.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        wStat?.stringValue = hwpStat(hub: hub, apps: apps, metric: k)
        let ph = (wPanel?.bounds.height ?? 0) > 300 ? wPanel!.bounds.height : 546
        for v in hwpBody(hub: hub, apps: apps, tokByApp: tokByApp, metric: k, panelH: ph) {
            content.addArrangedSubview(v)
        }
        wPanel?.needsLayout = true
        wPanel?.superview?.needsLayout = true
        if let wPanel { requestFit(wPanel) }
    }

    bar.onPick = { k in
        MCardPick.set("hwproc", k)
        paint(k)
    }
    paint(bar.current)
    return panel
}

/// 六个维度。`idx` 是 `app_series.apps[].v[idx]` 的下标 —— 折线用；
/// `field` 是 `apps[].field` 这份「此刻」的快照，排行用。
private let hwpM: [(k: String, label: String, idx: Int, field: String, liveMin: Double)] = [
    ("cpu", "CPU",    0, "cpu",    0.1),
    ("mem", "内存",    1, "mem",    0.5),
    ("dw",  "磁盘写",  2, "dwrite", 256),
    ("net", "网络",    4, "net",    256),
    ("pwr", "耗电",    5, "pwr",    0.01),
    ("tok", "Token",  -1, "",       0),
]

private func hwpDef(_ k: String) -> (k: String, label: String, idx: Int, field: String, liveMin: Double) {
    hwpM.first { $0.k == k } ?? hwpM[0]
}

/// 卡头右侧那句：硬件五档报「多少个进程在册 / 整机已用内存 / 累计 token」，
/// Token 档换报「总量 / 缓存命中 / 轮数」（网页 `hwpStat` 的两套说法）。
@MainActor
private func hwpStat(hub: Hub, apps: [[String: Any]], metric: String) -> String {
    let t = cjD(hub.overviewRaw["tokens"])
    let tot = cjD(t["totals"])
    if metric == "tok" {
        var s = "\(hwTokN(cjN(tot, "total"))) tok"
        let hit = cjN(t, "cache_hit")
        if hit > 0 { s += " · 缓存命中 \(String(format: "%.1f", hit * 100))%" }
        s += " · \(Int(cjN(tot, "calls"))) 轮"
        return s
    }
    let mem = cjD(cjD(hub.overviewRaw["machine"])["mem"])
    var s = "\(apps.count) 个进程在册"
    if cjN(mem, "mem_gb") > 0 {
        s += " · 已用 \(hwpNum(cjN(mem, "mem_gb"))) / \(hwpNum(cjN(mem, "mem_total_gb"))) GB"
    }
    if cjN(tot, "total") > 0 { s += " · \(hwTokN(cjN(tot, "total"))) tok" }
    return s
}

/// 这一格的一页内容：折线 + 图例 + 排行 + 脚注（Token 那档换成客户端排行）
///
/// `panelH` 是这张卡到手的高度：折线是**唯一能长的那块**，排行几行定下来之后，
/// 剩下的高度全给它 —— 这台机器上 CPU 过 0.01% 的常常只有六七个进程，
/// 折线要是写死 140，卡底就会空出一整片（用户最常抱怨的那种「下半张空着」）。
@MainActor
private func hwpBody(hub: Hub, apps: [[String: Any]], tokByApp: [String: Double],
                     metric: String, panelH: CGFloat) -> [NSView] {
    guard !apps.isEmpty else { return [mEmpty("没读到进程表（/api/overview 还在扫）")] }
    let M = hwpDef(metric)

    if M.k == "tok" { return hwpTokBody(hub: hub, panelH: panelH) }

    // —— 排行先定下来：这一维度上有数的，宽卡十行（网页 `maxRows = narrow ? 7 : 10`）——
    func val(_ a: [String: Any]) -> Double {
        switch M.k {
        case "mem": return cjN(a, "mem")
        case "dw": return cjN(a, "dwrite")
        case "net": return cjN(a, "net")
        case "pwr": return cjN(a, "pwr")
        default: return cjN(a, "cpu")
        }
    }
    // 不设门槛：网页那份采样里「闲置」也是 0.1%，原生这份常常直接是 0 ——
    // 按 0.01 过滤的话，这台机器上常常只剩五六个进程，底下的图就得撑到两百多点高，
    // 比例跟网页完全不是一个样。排满十行（0.0% 的条只留一道 2% 的根）更接近，
    // 也真的有用：第 6 到第 10 名正是「接下来会不会涨上去」的那几个。
    let rows = Array(apps.sorted { val($0) > val($1) }.prefix(10))

    var out: [NSView] = []

    // —— 折线：这个维度里最闹的五个 ——
    let ap = cjD(hub.overviewRaw["app_series"])
    let at = (ap["at"] as? [String]) ?? []
    var series: [(name: String, pts: [Double])] = []
    for a in cjA(ap["apps"]) {
        let vv = (a["v"] as? [[Any]]) ?? []
        guard M.idx >= 0, M.idx < vv.count else { continue }
        let pts = vv[M.idx].map { ($0 as? NSNumber)?.doubleValue ?? 0 }
        if !pts.isEmpty { series.append((cjS(a, "name", "—"), pts)) }
    }
    let live = series.filter { ($0.pts.max() ?? 0) >= M.liveMin }
        .sorted { ($0.pts.max() ?? 0) > ($1.pts.max() ?? 0) }
        .prefix(5)
        .map { $0 }

    if at.count < 5 {
        out.append(tx("正在攒数据：已采 \(at.count) 点，满 5 点开始画（每 30 秒一个点）",
                      size: 11, color: T.text3))
    } else if live.isEmpty {
        out.append(tx(hwpEmpty(M.k), size: 11, color: T.text3))
    } else {
        let peak = live.flatMap { $0.pts }.max() ?? 0
        out.append(hstack([
            tx("近一小时的\(M.label)（前 \(live.count) 名）", size: 10, color: T.text3),
            spacer(),
            tx("峰值 \(hwpFmt(M.k, peak))", size: 10, color: T.text3, mono: true),
        ], spacing: 8))
        let chart = HWPChart()
        chart.at = at
        chart.metric = M.k
        chart.lines = live
        // 卡高 −（卡头 77 + 维度排 30 + 标题/图例/脚注 44 + 每行 22）—— 余下的归折线
        chart.chartH = max(120, panelH - 151 - CGFloat(rows.count) * 22)
        out.append(chart)
        // 图例：色块 + 名字（跟折线同一套 Who 配色，认色即认人）
        var legendRow: [NSView] = []
        for l in live {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = Who.color(l.name).cgColor
            dot.layer?.cornerRadius = 2
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            let nm = tx(l.name, size: 10, color: T.text3)
            nm.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            legendRow.append(hstack([dot, nm], spacing: 4))
        }
        out.append(hstack(legendRow + [spacer()], spacing: 12))
    }

    let base = rows.first.map { val($0) } ?? 0
    if rows.isEmpty || base <= 0 {
        out.append(mEmpty("这会儿没有进程在吃\(M.label)"))
        return out
    }
    for a in rows {
        let name = cjS(a, "name", "—")
        var sub: [String] = []
        if Int(cjN(a, "pids")) > 1 { sub.append("\(Int(cjN(a, "pids"))) 个进程") }
        if let t = tokByApp[name.lowercased()], t > 0 { sub.append("\(hwTokN(t)) tok") }
        out.append(hwpRow(name: name, icon: cjS(a, "icon"),
                          sub: sub.joined(separator: " · "),
                          value: val(a), maxV: base, right: hwpFmt(M.k, val(a)),
                          tint: Who.color(name), api: hub.api))
    }
    // —— 口径脚注 ——
    var note = "按\(M.label)排 · 按进程名合并 · 条形相对第一名"
    if M.k == "mem" { note += " · 内存取 phys_footprint（含压缩页）" }
    out.append(tx(note, size: 10.5, color: T.text3))
    return out
}

/// Token 这一档跟硬件那五档不是一回事：没有 10 秒采样，也归不到单个进程
/// （会话日志只记到「哪天、哪个模型、花了多少」）。所以这里换一套：
/// 上面近七天的每日柱（实心=输出、浅色=输入），下面按模型排行 ——
/// 跟网页 `renderHWProcTok` 同一套口径，否则切到这一档就是一大片空白。
@MainActor
private func hwpTokBody(hub: Hub, panelH: CGFloat) -> [NSView] {
    let t = cjD(hub.overviewRaw["tokens"])
    let tot = cjD(t["totals"])
    var out: [NSView] = []

    let days = Array(cjA(t["by_day"]).suffix(7))
    if days.count >= 2 {
        let d0 = cjS(days[0], "d")
        out.append(hstack([
            tx("每天烧了多少 token（实心=输出，浅色=输入）", size: 10, color: T.text3),
            spacer(),
            tx(d0.count >= 10 ? String(d0.dropFirst(5)) + " 起" : d0,
               size: 10, color: T.text3, mono: true),
        ], spacing: 8))
        let bars = HWPBarChart()
        bars.days = days.map {
            let d = cjS($0, "d")
            return (label: d.count >= 10 ? String(d.dropFirst(5)) : d,
                    tin: cjN($0, "in"), tout: cjN($0, "out"))
        }
        // 柱高跟着剩下多少高度走（模型行数少的时候别在卡底留一大片）
        let nRows = min(9, cjA(t["by_model"]).filter { cjN($0, "total") > 0 }.count)
        bars.chartH = min(260, max(120, (panelH - 77) - 128 - CGFloat(nRows) * 22))
        out.append(bars)
    } else {
        out.append(tx("还没有两天的 token 记录，攒够两天才有柱", size: 11, color: T.text3))
    }

    let models = cjA(t["by_model"]).filter { cjN($0, "total") > 0 }
        .sorted { cjN($0, "total") > cjN($1, "total") }
    guard let top = models.first else {
        out.append(mEmpty("这段时间没有 token 记录"))
        return out
    }
    let topV = cjN(top, "total")
    for r in models.prefix(9) {
        let model = cjS(r, "model", "—")
        let n = Int(cjN(r, "n"))
        out.append(hwpRow(name: model, icon: "", sub: n > 0 ? "\(n) 轮" : "",
                          value: cjN(r, "total"), maxV: topV, right: hwTokN(cjN(r, "total")),
                          tint: Who.color(model), api: hub.api))
    }
    // 四格汇总（网页 `.hw-toksum`）：输入 / 输出 / 缓存命中 / 命中率
    let hit = cjN(t, "cache_hit")
    func cell(_ v: String, _ k: String) -> NSView {
        vstack([tx(v, size: 15, weight: .semibold, color: T.text, mono: true),
                tx(k, size: 9.5, color: T.text3)], spacing: 2, align: .leading)
    }
    out.append(hstack([
        cell(hwTokN(cjN(tot, "in")), "输入"),
        cell(hwTokN(cjN(tot, "out")), "输出"),
        cell(hwTokN(cjN(tot, "cached")), "缓存命中"),
        cell(hit > 0 ? String(format: "%.1f%%", hit * 100) : "—", "命中率"),
        spacer(),
    ], spacing: 26, align: .top))
    out.append(tx("按模型排 · 条形相对第一名 · 会话日志只记到模型，归不到单个进程",
                  size: 10.5, color: T.text3))
    return out
}

/// 每日 token 柱（网页 `hwBarSvg`）：一根柱里两段 —— 浅色是输入、实心是输出。
/// 一天几亿输入压着几十万输出，不分开画就看不出「这天的量是读进来的还是写出去的」。
final class HWPBarChart: NSView {
    var days: [(label: String, tin: Double, tout: Double)] = []
    var chartH: CGFloat = 148

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: chartH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 40, !days.isEmpty else { return }
        let labH: CGFloat = 14, topPad: CGFloat = 8
        let base = bounds.height - labH
        let maxV = max(1, days.map { $0.tin + $0.tout }.max() ?? 1)
        let slot = bounds.width / CGFloat(days.count)
        let bw = max(6, slot * 0.58)
        let attr: [NSAttributedString.Key: Any] = [.font: T.font(8.5), .foregroundColor: T.text3]

        for (i, d) in days.enumerated() {
            let x = CGFloat(i) * slot + (slot - bw) / 2
            let total = d.tin + d.tout
            let h = CGFloat(total / maxV) * (base - topPad)
            let outH = total > 0 ? h * CGFloat(d.tout / total) : 0
            let inH = h - outH
            if inH > 0.5 {
                T.priHi.withAlphaComponent(0.30).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: base - inH, width: bw, height: inH),
                             xRadius: 3, yRadius: 3).fill()
            }
            if outH > 0.5 {
                T.pri.withAlphaComponent(0.85).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: base - inH - outH,
                                                 width: bw, height: outH),
                             xRadius: 3, yRadius: 3).fill()
            }
            let w = (d.label as NSString).size(withAttributes: attr).width
            (d.label as NSString).draw(at: NSPoint(x: x + bw / 2 - w / 2, y: bounds.height - 12),
                                       withAttributes: attr)
        }
        T.line.setFill()
        NSRect(x: 0, y: base, width: bounds.width, height: 1).fill()
    }
}

/// 排行一行：图标托 + 名字（+ 灰注）+ 条 + 右读数
///
/// 名字和灰注分成两个 label：拼成一段富文本的话，遇到 `com.apple.WebKit.WebContent`
/// 这种长名，省略号会连后面「19 个进程」一起吞掉一半（网页那张格子是两列，
/// 名字截断、徽标照常显示）。名字让宽，徽标不让 —— 它只有十来个字，值得占位。
@MainActor
private func hwpRow(name: String, icon: String, sub: String, value: Double, maxV: Double,
                    right: String, tint: NSColor, api: HubAPI) -> NSView {
    let badge = ProcBadge(name: name, icon: icon, api: api)
    let nm = tx(name, size: 11.5, color: T.text2)
    nm.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    nm.setContentHuggingPriority(.defaultLow, for: .horizontal)

    // 名字 + 灰注占**固定一格**（网页 `minmax(88px,190px)`）：让它们自己拿宽度的话，
    // 每行的条就从不同的 x 起步，十行摆在一起像五线谱没对齐。
    //
    // 名字的宽按「200 − 灰注实测宽」写死，而不是丢给两边去协商：协商的结果是
    // 长名那一行的隐含宽超过 200，Auto Layout 就把「200 等宽」那条给挑了，
    // 于是唯独那一行的条往左缩了十几点（2026-12-05 在 WebKit 那行上撞见）。
    var colItems: [NSView] = []
    var subW: CGFloat = 0
    if !sub.isEmpty {
        subW = (sub as NSString).size(withAttributes: [.font: T.font(9.5)]).width + 5
        let s = tx(sub, size: 9.5, color: T.text3)
        s.setContentCompressionResistancePriority(.required, for: .horizontal)
        s.setContentHuggingPriority(.required, for: .horizontal)
        colItems.append(s)
    }
    nm.widthAnchor.constraint(equalToConstant: max(48, 200 - subW)).isActive = true
    nm.setContentHuggingPriority(.init(1), for: .horizontal)
    let col = NSView()
    col.translatesAutoresizingMaskIntoConstraints = false
    col.widthAnchor.constraint(equalToConstant: 200).isActive = true
    let inner = hstack([nm] + colItems, spacing: 5)
    inner.translatesAutoresizingMaskIntoConstraints = false
    col.addSubview(inner)
    NSLayoutConstraint.activate([
        inner.leadingAnchor.constraint(equalTo: col.leadingAnchor),
        inner.centerYAnchor.constraint(equalTo: col.centerYAnchor),
    ])


    let track = NSView()
    track.wantsLayer = true
    track.layer?.backgroundColor = T.lineSoft.cgColor
    track.layer?.cornerRadius = 2.5
    track.translatesAutoresizingMaskIntoConstraints = false
    track.heightAnchor.constraint(equalToConstant: 5).isActive = true
    let fill = NSView()
    fill.wantsLayer = true
    fill.layer?.backgroundColor = tint.withAlphaComponent(0.55).cgColor
    fill.layer?.cornerRadius = 2.5
    fill.translatesAutoresizingMaskIntoConstraints = false
    track.addSubview(fill)
    let k = max(0.02, min(1, maxV <= 0 ? 0 : value / maxV))
    NSLayoutConstraint.activate([
        fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
        fill.topAnchor.constraint(equalTo: track.topAnchor),
        fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
        fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: k),
    ])

    let vv = tx(right, size: 10.5, color: T.text2, mono: true)
    vv.widthAnchor.constraint(equalToConstant: 62).isActive = true
    vv.alignment = .right
    let row = hstack([badge, col, track, vv], spacing: 7)
    row.heightAnchor.constraint(equalToConstant: 21).isActive = true
    row.toolTip = name
    return row
}

// MARK: - 进程消耗的零件

/// 应用图标托（18×18 圆角 5）。有真图标贴图，没有就用名字色的字母块 ——
/// 网页 `.idb` 就是这个两路：`.app` 贴 /api/icon 转出来的 png，系统进程给类别图形。
@MainActor
final class ProcBadge: NSView {
    private let img = NSImageView()
    private var letter: NSTextField?

    init(name: String, icon: String, api: HubAPI) {
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.masksToBounds = true
        layer?.backgroundColor = Who.color(name).withAlphaComponent(0.15).cgColor

        img.translatesAutoresizingMaskIntoConstraints = false
        img.imageScaling = .scaleProportionallyUpOrDown
        img.isHidden = true
        addSubview(img)

        let ch = name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "·"
        let l = tx(ch, size: 9.5, weight: .bold, color: Who.color(name))
        l.alignment = .center
        addSubview(l)
        letter = l

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
            img.leadingAnchor.constraint(equalTo: leadingAnchor),
            img.trailingAnchor.constraint(equalTo: trailingAnchor),
            img.topAnchor.constraint(equalTo: topAnchor),
            img.bottomAnchor.constraint(equalTo: bottomAnchor),
            l.centerXAnchor.constraint(equalTo: centerXAnchor),
            l.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),
        ])
        if !icon.isEmpty {
            if let cached = ProcIconCache.shared.image(icon) {
                apply(cached)
            } else {
                ProcIconCache.shared.fetch(icon, api) { [weak self] got in
                    self?.apply(got)
                }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func apply(_ image: NSImage) {
        img.image = image
        img.isHidden = false
        letter?.isHidden = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

/// `/api/icon` 的小缓存：一张卡十行、每次刷新都重建，不缓存就是十次请求。
/// 失败记进 `miss`，别每次刷新都去问一遍 404。
@MainActor
final class ProcIconCache {
    static let shared = ProcIconCache()
    private var imgs: [String: NSImage] = [:]
    private var miss: Set<String> = []
    private var busy: Set<String> = []

    func image(_ key: String) -> NSImage? { imgs[key] }

    func fetch(_ key: String, _ api: HubAPI, apply: @escaping (NSImage) -> Void) {
        guard !miss.contains(key), !busy.contains(key) else { return }
        busy.insert(key)
        Task { [weak self] in
            var got: NSImage?
            if let d = try? await api.data("/api/icon", query: ["f": key]),
               let i = NSImage(data: d), i.size.width > 1 { got = i }
            guard let self else { return }
            self.busy.remove(key)
            if let got {
                self.imgs[key] = got
                apply(got)
            } else {
                self.miss.insert(key)
            }
        }
    }
}

/// 一条时间轴上的五条线（网页 `hwMultiLine`）：横向拉满卡片，纵轴贴着峰值取整。
/// 横向不能用 SVG 那套 `preserveAspectRatio="none"` 的思路 —— AppKit 里直接按
/// 实际像素算坐标，字和线都是原尺寸，不会一边被拉扁。
final class HWPChart: NSView {
    var at: [String] = []
    var lines: [(name: String, pts: [Double])] = []
    var metric: String = "cpu"
    var chartH: CGFloat = 140

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: chartH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 60, !lines.isEmpty, at.count > 1 else { return }
        let peak = lines.flatMap { $0.pts }.max() ?? 0
        let maxV = hwpNiceMax(peak)
        // 左边留多少看刻度字有多长：「9 MB/s」比「7%」宽一倍，写死 30 会把字切掉
        let widest = CGFloat(hwpAxis(metric, maxV).count) * 5.6
        let padL = max(30, 10 + widest)
        let padT: CGFloat = 6, padB: CGFloat = 15
        let plot = NSRect(x: padL, y: padT,
                          width: max(20, bounds.width - padL - 10),
                          height: max(20, bounds.height - padT - padB))
        guard plot.height > 16 else { return }
        let base = plot.maxY
        func py(_ v: Double) -> CGFloat {
            let k = min(1, max(0, v) / maxV)
            return base - CGFloat(k) * plot.height
        }

        // 网格 + 纵轴刻度（五档）
        let labFont = T.font(8.5)
        for g in 0...4 {
            let y = plot.minY + plot.height * CGFloat(g) / 4
            T.line.withAlphaComponent(0.55).setFill()
            NSRect(x: plot.minX, y: y, width: plot.width, height: 1).fill()
            let s = hwpAxis(metric, maxV * (1 - Double(g) / 4))
            let attr: [NSAttributedString.Key: Any] = [.font: labFont,
                                                       .foregroundColor: T.text3]
            let w = (s as NSString).size(withAttributes: attr).width
            (s as NSString).draw(at: NSPoint(x: plot.minX - 6 - w, y: y - 5.5),
                                 withAttributes: attr)
        }

        // 横轴：首 / 中 / 尾三个时间（首尾贴边，别被卡边切掉）
        let picks: [(Int, NSTextAlignment)] = [(0, .left),
                                               (at.count / 2, .center),
                                               (at.count - 1, .right)]
        for (i, align) in picks where i >= 0 && i < at.count {
            let s = at[i]
            let attr: [NSAttributedString.Key: Any] = [.font: labFont,
                                                       .foregroundColor: T.text3]
            let w = (s as NSString).size(withAttributes: attr).width
            var x = plot.minX + CGFloat(i) / CGFloat(max(1, at.count - 1)) * plot.width
            if align == .center { x -= w / 2 }
            if align == .right { x -= w }
            (s as NSString).draw(at: NSPoint(x: max(0, x), y: bounds.height - 12),
                                 withAttributes: attr)
        }

        // 线：点数超过一像素一个就先抽稀，再走单调三次平滑（不过冲）
        let maxPts = max(3, Int(plot.width / 1.6))
        for l in lines {
            let vals = Curve.thin(l.pts, to: maxPts)
            guard vals.count > 1 else { continue }
            let step = plot.width / CGFloat(vals.count - 1)
            let pts = vals.enumerated().map {
                NSPoint(x: plot.minX + CGFloat($0.offset) * step, y: py($0.element))
            }
            let path = Curve.path(pts)
            path.lineWidth = 1.7
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            Who.color(l.name).withAlphaComponent(0.92).setStroke()
            path.stroke()
        }
        // 基线
        T.line.setFill()
        NSRect(x: plot.minX, y: base, width: plot.width, height: 1).fill()
    }
}

/// 峰值往上取到 1 / 2 / 5 / 10 × 10ⁿ（网页 `hwNiceMax`）—— 否则 5.3% 的峰
/// 会被抬到 10%，图上小半截是空的。
private func hwpNiceMax(_ v: Double) -> Double {
    let raw = max(0.0001, v)
    let pow10 = pow(10.0, floor(log10(raw)))
    let r = raw / pow10
    // 档位放细（照网页第二版 hwNiceMax）：只有 1/2/5/10 的话，6% 的峰会被抬到 10%，
    // 图上小半截全空着 —— 补上 1.2 / 1.5 / 2.5 / 3 / 4 / 6 / 8，柱顶基本落在 85% 高。
    let ladder: [Double] = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]
    let step = ladder.first { r <= $0 + 1e-9 } ?? 10
    return step * pow10
}

/// 读数（行尾那一列）：网页 `HWP_M[].f`
private func hwpFmt(_ k: String, _ v: Double) -> String {
    switch k {
    case "mem": return hwMem(v)
    case "dw", "net": return hwBps(v)
    case "pwr": return v < 10 ? String(format: "%.2f W", v) : String(format: "%.1f W", v)
    default: return String(format: "%.1f%%", v)
    }
}

/// 纵轴刻度（网页 `HWP_M[].ax`）
private func hwpAxis(_ k: String, _ v: Double) -> String {
    switch k {
    case "cpu": return "\(Int(v.rounded()))%"
    case "mem": return hwMem(v)
    case "dw", "net": return hwBps(v, dec: 0)
    case "pwr": return v < 0.05 ? "0 W" : String(format: "%.1f W", v)
    default: return String(format: "%.1f%%", v)
    }
}

/// 这一档「一条都没有」时说的话 —— 每档原因不同，不能一律「没有数据」
private func hwpEmpty(_ k: String) -> String {
    switch k {
    case "mem": return "没有内存采样"
    case "dw": return "这一小时没人往盘上写东西"
    case "net": return "这一小时没有网络流量（nettop 每 60 秒采一次）"
    case "pwr": return "这一小时没有可读的能耗采样（别人的进程读不到）"
    default: return "这一小时 CPU 一直是 0"
    }
}

/// 内存口径（网页 `hwMem`）：小数量保留一位小数，过 10 MB 取整，过 1 GB 换单位
private func hwMem(_ v: Double) -> String {
    let n = max(0, v)
    if n < 1 { return "0" }
    if n >= 1024 { return String(format: n >= 10240 ? "%.0f GB" : "%.1f GB", n / 1024) }
    if n >= 10 { return String(format: "%.0f MB", n.rounded()) }
    return String(format: "%.1f MB", n)
}

/// 速率口径（网页 `hwBps`）：轴上的 0 别写成「0 B/s」，跟旁边的 KB/s 打架
private func hwBps(_ v: Double, dec: Int? = nil) -> String {
    let n = max(0, v)
    let d = dec ?? 1
    if n >= 1048576 { return String(format: "%.\(d)f MB/s", n / 1048576) }
    if n >= 1024 {
        return n >= 10240 ? String(format: "%.0f KB/s", n / 1024)
                          : String(format: "%.\(d)f KB/s", n / 1024)
    }
    if n < 1 { return "0" }
    return "\(Int(n.rounded())) B/s"
}

/// token 数（网页 `hwTokN`）
private func hwTokN(_ v: Double) -> String {
    let n = max(0, v)
    if n >= 1e9 { return String(format: "%.2fB", n / 1e9) }
    if n >= 1e6 { return String(format: n >= 1e8 ? "%.0fM" : "%.1fM", n / 1e6) }
    if n >= 1e3 { return "\(Int((n / 1e3).rounded()))K" }
    return "\(Int(n.rounded()))"
}

/// 11.4 → "11.4"、12.0 → "12"（卡头那句「已用 12 / 16 GB」不写 12.0）
private func hwpNum(_ v: Double) -> String {
    v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
}

/// 今天内存曲线：近 24 个点的内存占用
@MainActor
func makeHwMemDayCard(_ hub: Hub) -> NSView {
    let series = cjD(hub.overviewRaw["series"])
    // series.mem 是 ["MM-DD HH:MM", 值] 的数组，按小时采样 —— 24 个点就是一天。
    // （以前读 daily[].hourly_mem，可 daily 是「有账的那天」的聚合，今天还没结账时它是空的，
    //  卡片就显示「今天还没有采样」—— 明明 series 里一直有点。）
    let raw = (series["mem"] as? [[Any]]) ?? []
    let pts: [(key: String, hh: String, v: Double)] = raw.compactMap { r in
        guard r.count >= 2, let k = r[0] as? String,
              let v = (r[1] as? NSNumber)?.doubleValue else { return nil }
        let hh = k.split(separator: " ").last.map { String($0.prefix(2)) } ?? k
        return (k, hh, v)
    }
    let legend = MLegend("内存曲线", [
        "按小时采样，一天 24 个点。看的是「有没有冲到高位」「有没有一直不降」。",
        "macOS 的内存是能压就压：数字高不代表卡，绿色内存（可压缩）被回收是正常操作。"
        + "真正要留意的是**持续贴着 95% 以上**，那时候交换会开始动。",
        "曲线只留最近几十个采样点，所以最早只能回看两三天。",
    ])
    return mSwitchCard("今天内存曲线", icon: "waveform.path.ecg", legend: legend,
                       key: "hwmemday",
                       chips: [("0", "今天"), ("1", "昨天"), ("2", "前天")]) { mode in
        guard !pts.isEmpty else { return ("", [mEmpty("没读到内存序列（/api/overview 的 series 是空的）")]) }
        let off = Int(mode) ?? 0
        let end = pts.count - off * 24
        guard end > 0, end - 24 > -24 else {
            return ("只留了 \(pts.count) 个点", [mEmpty("这份采样回看不到那么早")])
        }
        let slice = Array(pts[max(0, end - 24)..<end])
        let vals = slice.map { $0.v }
        let maxV = vals.max() ?? 0, minV = vals.min() ?? 0
        let avg = vals.reduce(0, +) / Double(max(1, vals.count))
        let day = String(slice[slice.count - 1].key.prefix(5))
        var rows: [NSView] = [mKpiRow([
            mKpi("当前", String(format: "%.0f%%", vals.last ?? 0), tone: maxV >= 90 ? T.warn : T.text),
            mKpi("峰值", String(format: "%.0f%%", maxV)),
            mKpi("均值", String(format: "%.0f%%", avg)),
            mKpi("最低", String(format: "%.0f%%", minV)),
        ])]
        // 24 根柱子在这张卡里是「一样高的墙」：内存一天就在 66–76 之间，
        // 从 0 起画看不出任何形状。换成贴数据窗口的曲线（这张卡本来就叫曲线）。
        let line = PulseLine()
        line.values = slice.map { ($0.hh, $0.v) }
        line.tint = T.warn
        line.fit = true
        line.height = 74
        rows.append(line)
        rows.append(tx(String(format: "\(day) · 纵轴 %.0f–%.0f%% · 按小时采样；横轴是钟点。",
                              minV, maxV),
                       size: 9.5, color: T.text3))
        return (day, rows)
    }
}
// MARK: - 本体启停（2026-12-04）

/// 30 天在线带：一天一根竖条，高度 = 当天在线时长占满一天的比例。
///
/// 为什么是竖条不是折线：这是「在不在」的账。断一天就该是一个缺口，
/// 折线会把缺口连成一条平滑的下坡，看着像「在线时长在缓慢下降」—— 那是假的。
final class LifeBand: NSView {
    /// (日期 MM-DD, 启动次数, 在线分钟)
    var days: [(String, Int, Int)] = []
    var todayIdx: Int = -1
    var height: CGFloat = 46

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height + 13)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !days.isEmpty else { return }
        let n = days.count
        let gap: CGFloat = 2
        let bw = max(2, (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n))
        let maxMin = max(60, days.map { $0.2 }.max() ?? 0)
        let base = height
        for (i, d) in days.enumerated() {
            let x = CGFloat(i) * (bw + gap)
            let off = d.2 <= 0 && d.1 <= 0
            // 有启动但几乎没在线（刚起来就换包）也要看得见：给个 6% 的底
            let h = off ? 3 : max(4, CGFloat(d.2) / CGFloat(maxMin) * base)
            let r = NSRect(x: x, y: base - h, width: bw, height: h)
            if off {
                T.text3.withAlphaComponent(0.18).setFill()
            } else {
                T.pri.withAlphaComponent(0.38 + min(0.6, CGFloat(d.2) / CGFloat(maxMin) * 0.6)).setFill()
            }
            NSBezierPath(roundedRect: r, xRadius: 1.6, yRadius: 1.6).fill()
            if i == todayIdx {
                T.pri.setStroke()
                let p = NSBezierPath(roundedRect: r.insetBy(dx: -0.8, dy: -0.8),
                                     xRadius: 1.8, yRadius: 1.8)
                p.lineWidth = 1
                p.stroke()
            }
        }
        // 轴：首 / 中 / 末三个日期
        let a: [NSAttributedString.Key: Any] = [.font: T.font(8.5), .foregroundColor: T.text3]
        let marks = [0, n / 2, n - 1]
        for i in marks where i >= 0 && i < n {
            let s = days[i].0 as NSString
            let w = s.size(withAttributes: a).width
            let x = min(max(0, CGFloat(i) * (bw + gap) + bw / 2 - w / 2), bounds.width - w)
            s.draw(at: NSPoint(x: x, y: base + 2), withAttributes: a)
        }
    }
}

@MainActor
func makeLifecycCard(_ hub: Hub) -> NSView {
    let L = hub.dash?.lifecycle
    let run = L?.running
    let cap: NSView = {
        if let r = run, let s = r.secs {
            return tx("在跑 " + mDur(s), size: 10.5, color: T.ok, mono: true)
        }
        return tx(L == nil ? "—" : "未在跑", size: 10.5, color: T.text3, mono: true)
    }()
    let (panel, body) = cardShell("本体启停", icon: "power", trailing: cap)
    guard let L else {
        body.addArrangedSubview(mEmpty("没读到启停账（dash 里没有 lifecycle 段）"))
        return panel
    }
    body.addArrangedSubview(mKpiRow([
        mKpi("启动", "\(L.boots ?? 0) 次", hint: "近 \(L.days ?? 30) 天"),
        mKpi("崩溃", "\(L.crashes ?? 0) 次",
             tone: (L.crashes ?? 0) > 0 ? T.bad : T.text,
             hint: (L.crashes ?? 0) > 0 ? "没跟正常退出就重启了" : "一次没崩"),
        mKpi("平均连续", mDur(L.uptimeAvg ?? 0), hint: "最长 " + mDur(L.uptimeMax ?? 0)),
        mKpi("换版本", "\(L.updates ?? 0) 次", hint: "现 v" + (L.ver ?? "—")),
    ]))

    // 在线带：按日历补齐 —— 没启动的那天也得留个缺口，不能把日子挤掉
    let map = Dictionary(uniqueKeysWithValues: (L.daysArr ?? []).compactMap {
        d -> (String, DashLifecycle.Day)? in
        guard let k = d.d else { return nil }
        return (k, d)
    })
    let cal = Calendar(identifier: .gregorian)
    let now = Date()
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    let fx = DateFormatter()
    fx.dateFormat = "MM-dd"
    let n = min(60, max(7, L.days ?? 30))
    var bars: [(String, Int, Int)] = []
    for i in stride(from: n - 1, through: 0, by: -1) {
        guard let d = cal.date(byAdding: .day, value: -i, to: now) else { continue }
        let k = f.string(from: d)
        let row = map[k]
        bars.append((fx.string(from: d), row?.n ?? 0, row?.mins ?? 0))
    }
    let band = LifeBand()
    band.days = bars
    band.todayIdx = bars.count - 1
    band.height = 46
    band.translatesAutoresizingMaskIntoConstraints = false
    body.addArrangedSubview(band)
    band.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

    let off = bars.filter { $0.2 <= 0 && $0.1 <= 0 }.count
    body.addArrangedSubview(tx(off > 0 ? "最近 \(bars.count) 天里 \(off) 天没在线"
                                      : "最近 \(bars.count) 天每天都开着",
                                size: 9.5, color: T.text3))
    body.addArrangedSubview(hairline())

    // 最近事件：一条启动一段，`secs` 是这一段跑了多久
    let evs = (L.events ?? []).prefix(7)
    if evs.isEmpty {
        body.addArrangedSubview(mEmpty("还没有事件记录"))
    }
    for e in evs {
        let isApp = (e.role ?? "") == "app"
        let crash = !isApp && (e.ok == false) && e.secs != nil
        let badge = isApp ? "桌面壳" : (crash ? "崩了" : ((e.ok ?? false) ? "正常退出" : "在跑"))
        let dur = e.secs.map { (crash ? "跑了 " : "") + mDur($0) } ?? "在跑"
        let when = String((e.t ?? "").dropFirst(5).prefix(11))     // MM-DD HH:MM
        let left = "\(when)  \(badge)" + ((e.ver ?? "").isEmpty ? "" : "  v\(e.ver!)")
        body.addArrangedSubview(mLine(left, right: dur,
                                      tone: crash ? T.bad : T.text))
    }
    body.addArrangedSubview(tx("共 \(L.total ?? 0) 段 · 文件 _本机工作/本体事件.jsonl"
                               + ((L.appOpens ?? 0) > 0 ? " · 桌面壳开过 \(L.appOpens!) 次" : ""),
                               size: 9.5, color: T.text3))
    return panel
}

// MARK: - 中台使用（2026-12-17）

/// 跟网页版 `lcDur` 同一口径：<1 分说秒、<1 时说明、<1 天说「N 时 M 分」、再往上「N 天 M 时」。
/// nil（宿主机还没样本 / 没读到）→ 「—」。
func usDur(_ sec: Double?) -> String {
    guard let sec else { return "—" }
    let n = Int(max(0, sec.rounded()))
    if n < 60 { return "\(n) 秒" }
    if n < 3600 { return "\(Int((Double(n) / 60).rounded())) 分" }
    if n < 86400 {
        let h = n / 3600, m = Int((Double(n % 3600) / 60).rounded())
        return "\(h) 时" + (m > 0 ? " \(m) 分" : "")
    }
    let d = n / 86400, h = Int((Double(n % 86400) / 3600).rounded())
    return "\(d) 天" + (h > 0 ? " \(h) 时" : "")
}

/// 可选数值：`null` / 缺字段 / 字符串数字都接住，别让 `cjN` 把 null 当 0。
private func usOpt(_ d: [String: Any], _ k: String) -> Double? {
    if let n = d[k] as? NSNumber { return n.doubleValue }
    if let s = d[k] as? String { return Double(s) }
    return nil
}

/// 右对齐、定宽的等宽列 —— 表头与每行共用同一组宽度，列才对得齐。
@MainActor
private func usCol(_ s: String, _ w: CGFloat, color: NSColor = T.text3,
                   size: CGFloat = 10.5) -> NSTextField {
    let l = tx(s, size: size, color: color, mono: true)
    l.alignment = .right
    l.widthAnchor.constraint(equalToConstant: w).isActive = true
    l.setContentHuggingPriority(.required, for: .horizontal)
    l.setContentCompressionResistancePriority(.required, for: .horizontal)
    return l
}

@MainActor
func makeUptimeCard(_ hub: Hub) -> NSView {
    let D = hub.uptimeRaw
    let H = D["host"] as? [String: Any]
    let hostOnline = H.map { cjB($0, "online") } ?? false

    let cap: NSView = {
        guard H != nil, let h = H else { return tx("—", size: 10.5, color: T.text3, mono: true) }
        if hostOnline { return tx("本机在线", size: 10.5, color: T.ok, mono: true) }
        return tx("本机离线 " + usDur(usOpt(h, "off_secs")), size: 10.5, color: T.text3, mono: true)
    }()
    let (panel, body) = cardShell("中台使用", icon: "clock", trailing: cap)

    if D.isEmpty {
        body.addArrangedSubview(mEmpty("读取中…"))
        return panel
    }
    if let ok = D["ok"] as? Bool, !ok {
        body.addArrangedSubview(mEmpty("读取失败：" + (cjS(D, "error", "接口报错"))))
        return panel
    }
    let devs = (D["devices"] as? [[String: Any]]) ?? []
    if devs.isEmpty {
        body.addArrangedSubview(mEmpty("还没有任何设备上报过快照（虫巢 agent 报一次才会有账）"))
        return panel
    }

    // 开始使用：第一台设备的第一条实测快照
    let start = cjS(D, "start")
    let sDay = start.count >= 10 ? String(start.prefix(10)) : "—"
    let sTime = start.count >= 16 ? String(start.dropFirst(11).prefix(5)) : ""
    let firstDev = devs.first { ($0["first"] as? String) == start } ?? devs[0]
    let firstNm = cjS(firstDev, "name", cjS(firstDev, "id", ""))

    // 2×2：四列在半宽卡里装不下「26 天 6 时」这种带单位的时长（跟网页版同一处取舍）
    let kA = mKpiRow([
        mKpi("开始", sDay, hint: (sTime.isEmpty ? "开始使用" : sTime + " 起") + " · \(firstNm) 最早"),
        mKpi("已用", usDur(usOpt(D, "elapsed_secs")), hint: "从第一台接入到现在"),
    ])
    let kB: NSView
    if let h = H, usOpt(h, "online_secs") != nil {
        kB = mKpiRow([
            mKpi("在线", usDur(usOpt(h, "online_secs")), tone: T.ok,
                 hint: "\(cjS(h, "name", "本机")) 累计"),
            mKpi("断开", usDur(usOpt(h, "offline_secs")), tone: T.warn,
                 hint: "\(Int(cjN(h, "outages"))) 次，最长 \(usDur(usOpt(h, "longest_secs")))"),
        ])
    } else {
        kB = mKpiRow([
            mKpi("在线", "—", hint: "宿主还没快照"),
            mKpi("断开", "—", hint: "宿主还没快照"),
        ])
    }
    body.addArrangedSubview(kA)
    body.addArrangedSubview(kB)

    // 设备表：表头与每行同一组定宽（62 / 64 / 64），名字弹性吃余量
    let cStart: CGFloat = 62, cOn: CGFloat = 64, cOff: CGFloat = 64
    body.addArrangedSubview(hstack([
        tx("设备", size: 10, color: T.text3),
        spacer(),
        usCol("开始", cStart, size: 10),
        usCol("用了", cOn, size: 10),
        usCol("断了", cOff, size: 10),
    ], spacing: 6))
    body.addArrangedSubview(hairline(T.lineSoft))

    for d in devs {
        let samples = Int(cjN(d, "samples"))
        let has = samples > 0 && usOpt(d, "online_secs") != nil
        let online = has && cjB(d, "online")
        let nm = tx(cjS(d, "name", cjS(d, "id", "—")), size: 11.5, weight: .semibold, color: T.text)
        nm.setContentHuggingPriority(.init(1), for: .horizontal)
        nm.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        var left: [NSView] = [DotView(on: online), nm]
        if cjB(d, "self") { left.append(tx("本机", size: 9, color: T.text3)) }
        let first = cjS(d, "first")
        let tt = first.count >= 16 ? String(first.dropFirst(5).prefix(11)) : "—"
        let row = hstack(left + [
            spacer(),
            usCol(tt, cStart, color: T.text3),
            usCol(has ? usDur(usOpt(d, "online_secs")) : "—", cOn,
                  color: has ? T.ok : T.text3),
            usCol(has ? usDur(usOpt(d, "offline_secs")) : "—", cOff,
                  color: has ? T.text2 : T.text3),
        ], spacing: 6)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
        body.addArrangedSubview(row)
    }

    let gapMin = Int((cjN(D, "gap_secs") > 0 ? cjN(D, "gap_secs") : 120) / 60)
    body.addArrangedSubview(tx("口径：相邻快照间隔 > \(gapMin) 分钟记一次断开 · 源 16-虫巢思维/history 与 fleet.db",
                               size: 9.5, color: T.text3, lines: 0))
    return panel
}

// MARK: - Agent 监控页（2026-12-03 重画）
//
// 这一版把两样丢了的东西补回来：
//
//   1. **切换**。网页版每张卡右上角都有一排小芯片 ——「列表 / 排行 / 花费」
//      「花费 / 用量 / 分时 / 额度 / 名词」「字 / tok」「AI / 人工 / 提示词 / 字数」
//      「近 7 / 30 / 90 天」「近 4 / 9 / 16 / 26 周」。12-02 原生化那一版只搬了
//      正文，芯片全丢，同一张卡永远只显示一种口径。现在按 `mSwitchCard` 重做：
//      换档只重画正文，不重新拉接口（数据是同一份，重拉要等网络还会闪），
//      选择记在 `MCardPick` 里，60 秒刷新后还是那一档。
//
//   2. **图例**。标题行那颗小问号，点开说清这张卡在看什么、单位是什么。
//      知识地层与知识指数这两张最容易被问「这到底是什么」，所以写得最细。
//
// 数据仍是那四份 JSON：overview（花费/进程/提示词）、workstat（180 天账本）、
// pulse（节奏账：天 / 周 / 7×24）、dash。取值一律手取，少一个字段不该整张卡空白。

// MARK: - 这张页专用的三个小画布

/// 折线（时间投入）：面积 + 折线 + 末点。网页版是 SVG，这里直接画。
final class PulseLine: NSView {
    var values: [(String, Double)] = []
    var tint: NSColor = T.pri
    var height: CGFloat = 96
    /// 纵轴贴不贴数据。`false`（默认）从 0 起 —— 次数 / 分钟这类「总量」必须从 0 看；
    /// `true` 用于百分比：内存 66→76 在 0–100 里是四条几乎一样高的柱子，
    /// 在 65–80 里才看得出「下午冲过一次」。
    var fit = false

    /// 实际用的纵轴窗口（调用方要把它写进脚注，否则「线在中间」会被读成 50%）
    private(set) var range: (lo: Double, hi: Double) = (0, 1)

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count > 0 else { return }
        let base = bounds.height - 12
        let n = values.count
        let step: CGFloat = n > 1 ? bounds.width / CGFloat(n - 1) : 0
        let vals = values.map { $0.1 }
        var lo = 0.0, hi = max(1, vals.max() ?? 0)
        if fit {
            let mn = vals.min() ?? 0
            lo = max(0, ((mn - 1) / 2).rounded(.down) * 2)
            hi = min(100, ((hi + 1) / 2).rounded(.up) * 2)
            if hi - lo < 4 { hi = min(100, lo + 4) }
        }
        range = (lo, hi)
        func pt(_ i: Int) -> NSPoint {
            let k = (min(hi, max(lo, values[i].1)) - lo) / max(0.0001, hi - lo)
            return NSPoint(x: n > 1 ? CGFloat(i) * step : bounds.midX,
                           y: base - CGFloat(k) * (base - 6))
        }
        // 曲线先算出来，面积与描边共用同一条路径 —— 各画各的会在拐点处错开一像素
        let pts = (0..<n).map { pt($0) }
        let line = Curve.path(pts)
        line.lineWidth = 1.7
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        // 面积：上浓下淡的渐变，比一层平铺的淡色更像「量」
        let area = line.copy() as! NSBezierPath
        area.line(to: NSPoint(x: pts[pts.count - 1].x, y: base))
        area.line(to: NSPoint(x: pts[0].x, y: base))
        area.close()
        let peakY = pts.map { $0.y }.min() ?? base
        Curve.fill(area, from: peakY, to: base, color: tint, alpha: 0.22)
        tint.setStroke()
        line.stroke()
        // 峰值：点一个小圈，标上数字（网页版也在峰上标「峰值 … 分钟」）
        if let pi = values.indices.max(by: { values[$0].1 < values[$1].1 }), values[pi].1 > 0 {
            let p = pt(pi)
            tint.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)).fill()
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 2.2, y: p.y - 2.2,
                                        width: 4.4, height: 4.4)).fill()
            let pa: [NSAttributedString.Key: Any] = [.font: T.font(8.5),
                                                     .foregroundColor: T.text3]
            let s = "峰值 \(mNum(values[pi].1))" as NSString
            let w = s.size(withAttributes: pa).width
            // 峰靠右就把字摆到点的左边，别被卡片边切掉；竖直方向放到点上方，
            // 压在折线上会看不清（第一版就压在线上）
            let lx = p.x + w + 14 > bounds.width ? p.x - w - 6 : p.x + 6
            s.draw(at: NSPoint(x: lx, y: max(0, p.y - 16)), withAttributes: pa)
        }
        // 末点
        let d = pt(n - 1)
        let dot = NSBezierPath(ovalIn: NSRect(x: d.x - 2.4, y: d.y - 2.4, width: 4.8, height: 4.8))
        tint.setFill()
        dot.fill()
        // 纵轴刻度：贴数据窗口的时候，「线在中间」到底是多少必须写出来 ——
        // 否则读者只能去脚注里找那个 66–76。三条（高 / 中 / 低）压在右侧，
        // 低透明不抢线；`fit == false` 时只有 0 和顶，不必画。
        if fit {
            let ta: [NSAttributedString.Key: Any] = [
                .font: T.mono(8, .regular), .foregroundColor: T.text3.withAlphaComponent(0.9)
            ]
            for k in [1.0, 0.5, 0.0] {
                let v = lo + (hi - lo) * k
                let y = base - CGFloat(k) * (base - 6)
                if k > 0 {
                    T.line.withAlphaComponent(0.5).setFill()
                    NSRect(x: 0, y: y - 0.25, width: bounds.width, height: 0.5).fill()
                }
                let s = String(format: "%.0f", v) as NSString
                let w = s.size(withAttributes: ta).width
                s.draw(at: NSPoint(x: bounds.width - w - 1, y: min(base - 10, max(0, y - 9))),
                       withAttributes: ta)
            }
        }
        // 首尾标签
        let attr: [NSAttributedString.Key: Any] = [.font: T.font(8.5), .foregroundColor: T.text3]
        NSAttributedString(string: values[0].0, attributes: attr).draw(at: NSPoint(x: 0, y: base + 1))
        let lastLabel = NSAttributedString(string: values[n - 1].0, attributes: attr)
        let lw = lastLabel.size().width
        lastLabel.draw(at: NSPoint(x: bounds.width - lw, y: base + 1))
    }
}

/// 7×24 格（活跃时段）：横 24 个钟点、竖 7 天，颜色深浅 = 这个钟点累计投入多少分钟。
final class HourHeat: NSView {
    var values: [Double] = []          // 168 个，下标 = 周一 0 点起
    var tint: NSColor = T.pri
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private let rowH: CGFloat = 14
    private let labelW: CGFloat = 15
    private let gap: CGFloat = 1.5
    /// 格子边长（正方形）。宽度决定它，高度 = 7 行 × 边长，两者一起走。
    private var side: CGFloat = 10
    private var wantH: CGFloat = 70

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: wantH)
    }

    override func layout() {
        super.layout()
        guard bounds.width > labelW + 40 else { return }
        // 24 个钟点摊满卡宽：一格多宽，格子就多大（上限 24，再大就成色块墙了）
        let s = min(24, max(6, (bounds.width - labelW - gap * 23) / 24))
        let want = s * 7 + gap * 6
        if abs(s - side) > 0.5 || abs(want - wantH) > 0.5 {
            side = s
            wantH = want
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count == 168 else { return }
        let maxV = max(1, values.max() ?? 0)
        // 列宽可能比格子宽（格子被上限卡住时）：居中摆，别让 24 列歪在左边
        let span = CGFloat(24) * side + gap * 23
        let x0 = labelW + max(0, (bounds.width - labelW - span) / 2)
        for w in 0..<7 {
            let y = CGFloat(w) * (side + gap)
            let attr: [NSAttributedString.Key: Any] = [
                .font: T.font(8), .foregroundColor: T.text3,
            ]
            NSAttributedString(string: weekdays[w], attributes: attr)
                .draw(at: NSPoint(x: 0, y: y + (side - 9) / 2))
            for h in 0..<24 {
                let v = values[w * 24 + h]
                // 开方压过：不然最忙那格独亮，其余全是一片淡
                let a: CGFloat = v <= 0 ? 0.06
                    : min(0.95, 0.14 + pow(CGFloat(v / maxV), 0.42) * 0.82)
                tint.withAlphaComponent(a).setFill()
                let r = NSRect(x: x0 + CGFloat(h) * (side + gap), y: y,
                               width: side, height: side)
                NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
            }
        }
    }
}

/// 知识地层：一周一条，条里按「这一周围在各空间的 token 占比」切段（√ 归一）。
final class StrataRows: NSView {
    struct Week {
        var label: String
        var now: Bool
        var segs: [(String, Double)]     // (空间名, token)
    }
    var weeks: [Week] = []
    var palette: [NSColor] = []
    /// 名字 → 固定颜色。有就优先用：某周某一段为 0 时 `segs` 会被过滤，
    /// 按序号取色就会整体错位（这一周「墨山插件」拿到的颜色，下一周给了别人）。
    var colorOf: [String: NSColor] = [:]
    var rowH: CGFloat = 14
    private let labelW: CGFloat = 34

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 行数一多就是一两百点高，NSStackView 会优先压它而不是撑卡片 ——
        // 不锁死的话「近 26 周」只能看见前十来周，下面悄悄没了。
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(1, CGFloat(weeks.count)) * rowH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !weeks.isEmpty else { return }
        let barH = max(4, rowH - 6)
        for (i, w) in weeks.enumerated() {
            let y = CGFloat(i) * rowH
            let attr: [NSAttributedString.Key: Any] = [
                .font: T.font(8.5, w.now ? .semibold : .regular),
                .foregroundColor: w.now ? T.text2 : T.text3,
            ]
            NSAttributedString(string: w.label, attributes: attr)
                .draw(at: NSPoint(x: 0, y: y + (rowH - 10) / 2))
            let x0 = labelW, wAll = bounds.width - labelW
            var tot = 0.0
            var ent: [(String, Double)] = []
            for s in w.segs where s.1 > 0 {
                ent.append((s.0, sqrt(s.1)))
                tot += sqrt(s.1)
            }
            if tot <= 0 { ent = []; tot = 1 }
            var x = x0
            for (idx, s) in ent.enumerated() {
                let segW = wAll * CGFloat(s.1 / tot)
                let color = colorOf[s.0] ?? (palette.isEmpty ? T.pri : palette[idx % palette.count])
                color.withAlphaComponent(w.now ? 0.95 : 0.8).setFill()
                let r = NSRect(x: x, y: y + (rowH - barH) / 2, width: max(1, segW), height: barH)
                NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
                x += segW
            }
            if ent.isEmpty {
                T.lineSoft.setFill()
                NSBezierPath(roundedRect: NSRect(x: x0, y: y + (rowH - barH) / 2,
                                                 width: wAll, height: barH),
                             xRadius: 2, yRadius: 2).fill()
            }
        }
    }
}

/// 知识指数：一天一根堆叠柱，四段 = 问 / 写 / 读 / 跑（单位是动作次数，不是 token）
final class StackBars: NSView {
    /// 段数是变的：AI 档四段（问/写/读/跑）、非AI 档按应用分段、全部档两段。
    /// 所以不写死字段，用 `parts` 数组，颜色由 `colors` 按同一顺序给。
    struct Day {
        var label: String
        var parts: [Double]
        var total: Double { parts.reduce(0, +) }
    }
    var days: [Day] = []
    var colors: [NSColor] = [T.warn.withAlphaComponent(0.72), T.pri,
                             T.pri.withAlphaComponent(0.45), T.text3.withAlphaComponent(0.55)]
    var height: CGFloat = 78

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !days.isEmpty else { return }
        let base = bounds.height - 12
        let maxV = max(10, days.map { $0.total }.max() ?? 0)
        let gap: CGFloat = 2
        let cw = max(2, (bounds.width - gap * CGFloat(days.count - 1)) / CGFloat(days.count))
        for (i, d) in days.enumerated() {
            let h = max(2, CGFloat(d.total / maxV) * base)
            let x = CGFloat(i) * (cw + gap)
            var y = base
            for (idx, v) in d.parts.enumerated() {
                guard v > 0 else { continue }
                let color = colors.isEmpty ? T.pri : colors[idx % colors.count]
                let sh = h * CGFloat(v / max(1, d.total))
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: y - sh, width: cw, height: sh),
                             xRadius: 1.5, yRadius: 1.5).fill()
                y -= sh
            }
        }
        let attr: [NSAttributedString.Key: Any] = [.font: T.font(8.5), .foregroundColor: T.text3]
        NSAttributedString(string: days[0].label, attributes: attr).draw(at: NSPoint(x: 0, y: base + 1))
        let lastS = NSAttributedString(string: days[days.count - 1].label, attributes: attr)
        lastS.draw(at: NSPoint(x: bounds.width - lastS.size().width, y: base + 1))
    }
}

// MARK: - 名词表（「名词」那一档用）
//
// 这张表只解释「这些名字是什么」，不讲价格：价格在「花费」那一档。
// 匹配用包含关系（deepseek-v4.1-flash → DeepSeek），表里没有的老实说没有。
private let hwModelGloss: [(String, String, String)] = [
    ("deepseek", "DeepSeek", "主力模型：便宜、上下文长，日常写码和整理都压在它身上。"),
    ("hy4", "混元 4", "腾讯混元：中文语料厚，中文改写、摘要顺手。"),
    ("qwen", "通义千问", "阿里通义：本地和云端都能跑，工具调用稳定。"),
    ("claude", "Claude", "长文阅读与代码审阅见长。"),
    ("gpt", "GPT", "通用对话与多模态。"),
    ("glm", "智谱 GLM", "中文对话、结构化输出。"),
    ("kimi", "Kimi", "超长文档阅读。"),
    ("gemini", "Gemini", "谷歌模型，长上下文与图片理解。"),
]

private let hwAgentGloss: [(String, String, String)] = [
    ("workbuddy", "客户端", "这台机器上的主力 AI 客户端，会话都记在它的账本里。"),
    ("trae", "客户端", "写代码的客户端，账走另一套库。"),
    ("explore", "子代理", "只读的翻代码专手：找文件、查实现，不改任何东西，所以又快又便宜。"),
    ("general-purpose", "子代理", "通用跑腿：多步调研、连着执行一长串命令。"),
    ("sheet-agent", "子代理", "表格专手：读 xlsx、改单元格、套公式、出汇总。"),
    ("senior-developer", "专家", "全栈开发：给能直接跑的完整代码。"),
    ("ui-designer", "专家", "界面与版式：布局、配色、组件方案。"),
    ("agent", "模式", "自己动手干（读文件、跑命令、改代码）的那一档。"),
    ("plan", "模式", "先出方案再动手，等你确认。"),
    ("ask", "模式", "只回答、只读文件，不改任何东西。"),
]

private func hwGlossHit(_ tbl: [(String, String, String)], _ name: String) -> (String, String, String)? {
    let k = name.lowercased()
    for it in tbl where k.contains(it.0) { return it }
    return nil
}

// MARK: - 母任务（空间 → 会话 → 说过的话）
//
// 数据源是 `/api/tasks?range=all`（`Hub.tasksRaw`），口径跟网页版 `03-mother.js`
// 一模一样：先按 WorkBuddy 的**空间**归并成母任务（用户嘴里那个「分组」），
// 母任务下面是名下那几条会话（子任务），再下面是那条会话里说过的话。
//
// 六个视角共用一份数据，换视角 / 换范围都**不重新拉接口** —— 拉一次要扫会话库
// 0.6 秒（172KB），切个芯片重扫一遍是白花的。
//
// 数字口径有个坑：任务对象上自带的 `tok` / `asks` 是这条会话**一辈子**的累计，
// 切到「7 天」它纹丝不动，看着就像没生效。所以每一个字段都按窗口重算。

private struct TskSub {
    var name: String
    var tok: Double
    var asks: Double
    var days: Int
    var tokDay: [String: Double]
    var from: String
    var to: String
    var state: String
    var kids: [(String, String)]      // (时间, 说过的话)
}

private struct TskMom {
    var name: String
    var agent: String
    var subs: [TskSub] = []
    var tok: Double = 0
    var asks: Double = 0
    var working: Int = 0
    var tokDay: [String: Double] = [:]
    var act: [String: Double] = [:]
    var days: [String] = []
}

private let tskRanges: [(String, String)] = [("7", "7 天"), ("30", "30 天"), ("all", "全部")]

private let ymdFmt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .current
    return f
}()

private func ymdToday() -> String { ymdFmt.string(from: Date()) }

private func ymdAdd(_ d: String, _ n: Int) -> String {
    guard let t = ymdFmt.date(from: d),
          let x = Calendar.current.date(byAdding: .day, value: n, to: t) else { return d }
    return ymdFmt.string(from: x)
}

private func ymdDiff(_ a: String, _ b: String) -> Int {
    guard let x = ymdFmt.date(from: a), let y = ymdFmt.date(from: b) else { return 0 }
    return Int((x.timeIntervalSince(y) / 86400).rounded())
}

private func ymdList(_ from: String, _ to: String) -> [String] {
    var out: [String] = []
    var d = from
    while d <= to && out.count < 400 {
        out.append(d)
        d = ymdAdd(d, 1)
    }
    return out
}

/// 窗口：7 天 / 30 天取日历天；「全部」从最早的活跃日算起，最多回看 120 天
/// （再长一根格子不到 2pt，画出来只是噪音 —— 跟网页版同一个规矩）。
private func tskWindow(_ raw: [String: Any], _ range: String) -> (from: String, to: String) {
    let today = ymdToday()
    if range == "7" { return (ymdAdd(today, -6), today) }
    if range == "30" { return (ymdAdd(today, -29), today) }
    var from = today
    for g in cjA(raw["groups"]) {
        for t in cjA(g["tasks"]) {
            for (d, v) in cjD(t["tok_day"]) {
                if ((v as? NSNumber)?.doubleValue ?? 0) > 0 && d < from { from = d }
            }
            for x in cjA(cjD(t["span"])["days"]) {
                let d = cjS(x, "d")
                if !d.isEmpty && d < from { from = d }
            }
        }
    }
    if ymdDiff(today, from) > 119 { from = ymdAdd(today, -119) }
    return (from, today)
}

/// 按空间把会话并成母任务；所有数字只算窗口内的。
private func tskMothers(_ raw: [String: Any], _ from: String, _ to: String) -> [TskMom] {
    var map: [String: TskMom] = [:]
    var order: [String] = []
    for g in cjA(raw["groups"]) {
        let agent = cjS(g, "agent")
        for t in cjA(g["tasks"]) {
            let span = cjD(t["span"])
            var tokDay: [String: Double] = [:]
            var tok = 0.0
            for (d, v) in cjD(t["tok_day"]) {
                let x = (v as? NSNumber)?.doubleValue ?? 0
                guard x > 0, d >= from, d <= to else { continue }
                tokDay[d] = x
                tok += x
            }
            var act: [String: Double] = [:]
            var asks = 0.0
            for x in cjA(span["days"]) {
                let d = cjS(x, "d")
                guard !d.isEmpty, d >= from, d <= to else { continue }
                let a = cjN(x, "a")
                act[d] = a > 0 ? a : 1
                asks += a > 0 ? a : 1
            }
            let daySet = Set(tokDay.keys).union(act.keys)
            guard !daySet.isEmpty else { continue }     // 这个窗口里没动过：不占一行
            if asks <= 0 && tok > 0 { asks = cjN(t, "asks") }
            let sp = cjS(t, "space").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = sp.isEmpty ? "未归属" + (agent == "WorkBuddy" ? "" : " · \(agent)") : sp
            let kids = Array(cjA(t["children"]).suffix(6)).map {
                (cjS($0, "at"), cjS($0, "text"))
            }
            let sub = TskSub(name: cjS(t, "name", "—"), tok: tok, asks: asks,
                             days: daySet.count, tokDay: tokDay,
                             from: cjS(span, "from"), to: cjS(span, "to"),
                             state: cjS(t, "state"), kids: kids)
            if map[key] == nil {
                map[key] = TskMom(name: key, agent: agent)
                order.append(key)
            }
            map[key]?.subs.append(sub)
            map[key]?.tok += tok
            map[key]?.asks += asks
            if sub.state == "working" { map[key]?.working += 1 }
            for (d, v) in tokDay { map[key]?.tokDay[d, default: 0] += v }
            for (d, v) in act { map[key]?.act[d, default: 0] += v }
        }
    }
    var out: [TskMom] = []
    for k in order {
        guard var m = map[k] else { continue }
        // 去重：同一天可能两边都有（有活动、也有 token 账），直接拼会把天数数两遍
        m.days = Array(Set(m.act.keys).union(m.tokDay.keys)).sorted()
        m.subs.sort { ($0.tok, $0.asks) > ($1.tok, $1.asks) }
        out.append(m)
    }
    out.sort {
        if $0.tok != $1.tok { return $0.tok > $1.tok }
        if $0.days.count != $1.days.count { return $0.days.count > $1.days.count }
        return $0.name < $1.name
    }
    return out
}

/// 一格的颜色档：按这一屏所有「有量的格子」的四分位分 4 档。
/// 固定阈值在这儿没用 —— 不同项目之间的 token 差三个数量级。
private func tskQuart(_ vals: [Double]) -> (Double, Double, Double) {
    let s = vals.filter { $0 > 0 }.sorted()
    guard !s.isEmpty else { return (1, 2, 3) }
    func q(_ p: Double) -> Double { s[min(s.count - 1, Int(Double(s.count) * p))] }
    return (q(0.25), q(0.55), q(0.82))
}

private func tskLevel(_ v: Double, _ q: (Double, Double, Double)) -> NSColor {
    if v >= q.2 { return T.pri.withAlphaComponent(0.92) }
    if v >= q.1 { return T.pri.withAlphaComponent(0.66) }
    if v >= q.0 { return T.pri.withAlphaComponent(0.42) }
    return T.pri.withAlphaComponent(0.22)
}

/// 母任务 × 天 的一天一格（甘特 / 热图共用）。
/// 甘特比热图多一条刻度轴：甘特要能对到「几号」，热图只要看出疏密。
final class DayMatrix: NSView {
    struct Row {
        var name: String
        var tok: Double
        var tokDay: [String: Double]
        var act: [String: Double]
    }
    var days: [String] = []
    var rows: [Row] = []
    var today = ""
    var rowH: CGFloat = 16
    var showAxis = true
    /// >0 时格子画**正方形**（边长就是这个值），横向按列宽居中。
    /// 热图必须这样：整行宽摊 30 天，一格 30×13 看着像根横条，不像「一格一天」。
    var square: CGFloat = 0
    private let nameW: CGFloat = 92
    private let totW: CGFloat = 44

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        let step = square > 0 ? square + 3 : rowH
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: 14 + CGFloat(max(1, rows.count)) * step)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !days.isEmpty, !rows.isEmpty else { return }
        var all: [Double] = []
        for r in rows { for d in days { if let v = r.tokDay[d], v > 0 { all.append(v) } } }
        let q = tskQuart(all)
        let x0 = nameW
        let wAll = max(10, bounds.width - nameW - totW - 4)
        let cw = wAll / CGFloat(days.count)
        // 正方形模式：格子边长固定，列宽可能比它宽（30 天摊满整行就是这样），
        // 那就把格子摆在列中央 —— 日期对得上，也不会拉成条。
        let cellW = square > 0 ? min(square, max(3, cw - 1)) : cw - 0.9
        // 甘特的格子横向铺满列宽连成条，但高度必须小于行高 —— 宽卡时 cw 会涨到
        // 20pt 以上，早先直接拿 cw 当边长，格子比 rowH 还高，上下两行就叠在一起了。
        let cellH = square > 0 ? cellW : min(cellW, max(4, rowH - 4))
        let stepH = square > 0 ? square + 3 : rowH
        if showAxis {
            let step = days.count <= 16 ? 1 : (days.count <= 40 ? 5 : 10)
            var i = 0
            while i < days.count {
                if !(i == 0 && days.count > 16) {
                    let a: [NSAttributedString.Key: Any] = [.font: T.font(8),
                                                            .foregroundColor: T.text3]
                    (mShort(days[i]) as NSString).draw(
                        at: NSPoint(x: x0 + CGFloat(i) * cw, y: 0), withAttributes: a)
                }
                i += step
            }
        }
        let nmStyle = NSMutableParagraphStyle()
        nmStyle.lineBreakMode = .byTruncatingTail
        for (ri, r) in rows.enumerated() {
            let y = 14 + CGFloat(ri) * stepH
            let na: [NSAttributedString.Key: Any] = [
                .font: T.font(9.5), .foregroundColor: T.text2, .paragraphStyle: nmStyle,
            ]
            (r.name as NSString).draw(in: NSRect(x: 0, y: y + (stepH - 12) / 2,
                                                 width: nameW - 8, height: 12),
                                      withAttributes: na)
            for (i, d) in days.enumerated() {
                let v = r.tokDay[d] ?? 0
                let act = r.act[d] ?? 0
                var c: NSColor?
                if v > 0 {
                    c = tskLevel(v, q)
                } else if act > 0 {
                    // 动过但没 token 账（TRAE 那种）：浅灰，不冒充精确的量
                    c = T.text3.withAlphaComponent(0.22)
                }
                let cx = x0 + CGFloat(i) * cw + (cw - cellW) / 2
                let cy = y + (stepH - cellH) / 2
                if let c {
                    c.setFill()
                    NSBezierPath(roundedRect: NSRect(x: cx, y: cy, width: max(1, cellW),
                                                     height: max(1, cellH)),
                                 xRadius: 2, yRadius: 2).fill()
                }
                if d == today && (v > 0 || act > 0) {
                    T.text3.withAlphaComponent(0.55).setStroke()
                    let p = NSBezierPath(roundedRect: NSRect(x: cx + 0.5, y: cy + 0.5,
                                                             width: max(1, cellW - 1),
                                                             height: max(1, cellH - 1)),
                                         xRadius: 2, yRadius: 2)
                    p.lineWidth = 1
                    p.stroke()
                }
            }
            let sa: [NSAttributedString.Key: Any] = [.font: T.mono(9),
                                                     .foregroundColor: T.text3]
            let s = (r.tok > 0 ? mNum(r.tok) : "—") as NSString
            let w = s.size(withAttributes: sa).width
            s.draw(at: NSPoint(x: bounds.width - w, y: y + (stepH - 11) / 2),
                   withAttributes: sa)
        }
    }
}

/// WorkBuddy「后台任务」：跟 WorkBuddy 输入框上方「N 个后台任务运行中」同源。
/// 数据走 /api/wbtasks（轻量独立接口，不搭 /api/overview 的慢车），
/// 两档：运行中 / 最近结束，行内是状态点 + 标题 + 命令 + 时长。
@MainActor
func makeWbTasksCard(_ hub: Hub) -> NSView {
    let raw = hub.wbtasksRaw
    let runningN = Int(cjN(raw, "running_n"))
    let total = Int(cjN(raw, "total"))
    let file = cjS(raw, "file")

    func dur(_ sec: Double) -> String {
        let s = max(0, Int(sec))
        if s >= 86400 { return "\(s / 86400)天\((s % 86400) / 3600)时" }
        if s >= 3600 { return String(format: "%dh%02dm", s / 3600, (s % 3600) / 60) }
        if s >= 60 { return String(format: "%d分%02d秒", s / 60, s % 60) }
        return "\(s)秒"
    }

    func row(_ r: [String: Any]) -> NSView {
        let st = cjS(r, "status")
        let isRun = st == "running"
        let isFail = st == "failed"
        let dot = DotView(on: isRun)
        if isFail { dot.toolTip = "失败" }
        let title = cjS(r, "title", cjS(r, "task_id"))
        let cmd = cjS(r, "command")
        let proj = cjS(r, "project")
        let sess = cjS(r, "session_title")
        let meta = [proj, sess].filter { !$0.isEmpty }.joined(separator: " · ")
        let t = tx(title, size: 11.5, weight: isRun ? .semibold : .regular,
                   color: isRun ? T.text : T.text2)
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let c = tx(meta.isEmpty ? (cmd.isEmpty ? ("任务 " + cjS(r, "task_id")) : cmd) : meta,
                   size: 9.5, color: T.text3)
        c.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let mid = vstack([t, c], spacing: 2)
        mid.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let el = tx(dur(cjN(r, "elapsed_sec")), size: 10.5, color: T.text2, mono: true)
        el.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        el.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        var right: [NSView] = [el]
        if let m = r["rss_mb"] as? NSNumber, m.doubleValue > 0 {
            let mem = tx(String(format: "%.1f MB", m.doubleValue), size: 9.5, color: T.text3, mono: true)
            mem.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            mem.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            right.append(mem)
        }
        let line = hstack([dot, mid, spacer(), vstack(right, spacing: 1)], spacing: 8)
        line.toolTip = [title, meta.isEmpty ? "" : meta, cmd].filter { !$0.isEmpty }.joined(separator: "\n")
        // 自绘行给死高度，别让 VStackFill 把余量摊到每一行上
        line.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return line
    }

    return mSwitchCard("后台任务", icon: "terminal", key: "wbtasks",
                       chips: [("running", "运行中"), ("recent", "最近结束"), ("history", "全部历史")]) { mode in
        let rows = mode == "history" ? cjA(raw["history"])
                 : mode == "recent" ? cjA(raw["recent"]) : cjA(raw["running"])
        let stat = "\(runningN) 运行中 · 共 \(total) 条"
        if rows.isEmpty {
            return (stat, [mEmpty(mode == "running" ? "这会儿没有后台任务在跑" : "没有符合条件的记录")])
        }
        var out: [NSView] = rows.prefix(mode == "history" ? 4 : 5).map { row($0) }
        out.append(tx("留档 \(total) 条 · \(Int(cjN(raw, "projects_n"))) 个项目 · \(file)", size: 9.5, color: T.text3))
        return (stat, out)
    }
}

/// 母任务：一张会话树，六个视角（列表 / 甘特 / 排行 / 热图 / 成本 / 效率）。
@MainActor
func makeHwTaskCard(_ hub: Hub) -> NSView {
    let raw = hub.tasksRaw
    let money = cjD(hub.overviewRaw["money"])
    let cur = cjS(money, "currency", "¥")
    var priced = 0.0, pricedTok = 0.0
    for r in cjA(money["rows"]) where r["cost"] != nil {
        priced += cjN(r, "cost")
        pricedTok += cjN(r, "total")
    }
    let rate = pricedTok > 0 ? priced / pricedTok : 0      // ¥ / token
    let today = ymdToday()

    let legend = MLegend("母任务", [
        "母任务 = 侧栏那个分组（WorkBuddy 的**空间**）。一个分组下面挂着十几条会话，"
        + "一条会话就是一次子任务；再往下是那次会话里我说过的话。",
        "六个视角看的是同一份账，只是切法不同：列表（谁在办、办了几轮）、"
        + "甘特（哪天在动、断在哪）、排行（token 烧在哪条）、热图（哪个分组最近在推进）、"
        + "成本（折成钱 + 七天了没动的僵尸）、效率（一句问话值多少 token）。",
        "所有数字只算当前范围（7 天 / 30 天 / 全部，全部最多回看 120 天），"
        + "不是会话一辈子的累计 —— 不然换个范围数字不动，看着像没生效。",
        "TRAE 那种没有空间归属的老会话统一进「未归属 · TRAE」，它们没有 token 账，"
        + "格子里画浅灰表示「那天动过」，不冒充精确的量。",
    ], swatches: [("token 多", T.pri.withAlphaComponent(0.92)),
                  ("token 少", T.pri.withAlphaComponent(0.22)),
                  ("动过但没 token 账", T.text3.withAlphaComponent(0.22))])

    return mSwitchCard("母任务", icon: "point.3.connected.trianglepath.dotted",
                       legend: legend, key: "hwtask",
                       chips: [("list", "列表"), ("gantt", "甘特"), ("rank", "排行"),
                               ("heat", "热图"), ("cost", "成本"), ("eff", "效率")],
                       cycleKey: "hwtaskwin", cycleItems: tskRanges,
                       cycleStart: "30") { mode, range in
        let (from, to) = tskWindow(raw, range)
        let moms = tskMothers(raw, from, to)
        guard !moms.isEmpty else {
            return ("", [mEmpty(hub.tasksRaw.isEmpty
                                ? "没读到会话库（/api/tasks 没响应或还在扫）"
                                : "这个范围里没有会话")])
        }
        let nSub = moms.reduce(0) { $0 + $1.subs.count }
        let tokAll = moms.reduce(0.0) { $0 + $1.tok }
        let stat = "\(moms.count) 组 · \(nSub) 条"
        let dayList = ymdList(from, to)

        switch mode {
        case "gantt":
            let m = DayMatrix()
            m.days = dayList
            m.today = today
            m.rowH = 20
            m.rows = moms.prefix(10).map {
                DayMatrix.Row(name: $0.name, tok: $0.tok, tokDay: $0.tokDay, act: $0.act)
            }
            var rows: [NSView] = [m]
            rows.append(tx("色深 = 当天烧的 token · 浅灰 = 动过但没 token 账 · "
                           + "\(mShort(from)) → \(mShort(to)) · \(dayList.count) 天",
                           size: 9.5, color: T.text3, lines: 2))
            if moms.count > 10 {
                rows.append(tx("还有 \(moms.count - 10) 组没画（按 token 排在后面）",
                               size: 9.5, color: T.text3))
            }
            return (stat, rows)

        case "heat":
            let m = DayMatrix()
            m.days = dayList
            m.today = today
            m.rowH = 13
            m.square = 13          // 一格一天，就该是方块；宽扁的条读不出「天」
            m.showAxis = false
            m.rows = moms.prefix(9).map {
                DayMatrix.Row(name: $0.name, tok: $0.tok, tokDay: $0.tokDay, act: $0.act)
            }
            var rows: [NSView] = [m,
                                  hstack([tx(mShort(from), size: 9, color: T.text3),
                                          spacer(),
                                          tx(mShort(to) + "（今天）", size: 9, color: T.text3)])]
            if moms.count > 9 {
                rows.append(tx("还有 \(moms.count - 9) 组（token 少，没画）", size: 9.5, color: T.text3))
            }
            return (stat, rows)

        case "rank":
            let top = moms.prefix(9)
            guard let first = top.first, first.tok > 0 else {
                return (stat, [mEmpty("这个范围里没有 token 账（只有动作次数）")])
            }
            var rows: [NSView] = []
            for m in top where m.tok > 0 {
                rows.append(mWhoRow(m.name, m.tok, first.tok,
                                    right: mNum(m.tok) + " · \(Int(m.asks)) 轮"))
            }
            rows.append(tx("按 token 总量（\(mNum(tokAll)) · \(Int(moms.reduce(0) { $0 + $1.asks })) 轮）",
                           size: 9.5, color: T.text3))
            return (stat, rows)

        case "cost":
            guard rate > 0 else {
                return (stat, [mEmpty("没配价表（计费卡里没有定价的模型），这里只能看 token")])
            }
            var rows: [NSView] = [tx(String(format: "折价用混合单价 %@%.2f / 百万 token",
                                            cur, rate * 1_000_000),
                                     size: 9.5, color: T.text3)]
            let top = moms.prefix(8)
            guard let first = top.first else { return (stat, rows) }
            for m in top where m.tok > 0 {
                rows.append(mWhoRow(m.name, m.tok, first.tok,
                                    right: String(format: "%@%.1f", cur, m.tok * rate)))
            }
            rows.append(hairline())
            // 僵尸：在办（state=working）但 7 天没动 —— 这不是「还在做」，是「忘了收尾」
            let lastDay = dayList.last ?? today
            var zom: [(String, String, Int, Double)] = []
            for m in moms {
                for s in m.subs where s.state == "working" {
                    guard !s.to.isEmpty else { continue }
                    let gap = ymdDiff(lastDay, s.to)
                    if gap >= 7 { zom.append((s.name, m.name, gap, s.tok)) }
                }
            }
            zom.sort { $0.2 > $1.2 }
            rows.append(tx("在办但 7 天没动 · \(zom.isEmpty ? "没有" : "\(zom.count) 条")",
                           size: 10, weight: .semibold, color: T.text3))
            for z in zom.prefix(5) {
                rows.append(mLine(z.0, right: "\(z.2) 天没动 · \(mNum(z.3))",
                                  dot: false, tone: T.text2))
            }
            return (stat, rows)

        case "eff":
            let rows0 = moms.filter { $0.tok > 0 }.map { m -> (TskMom, Double, Double) in
                let days = max(1, m.days.count)
                return (m, m.asks > 0 ? m.tok / m.asks : 0, m.tok / Double(days))
            }.sorted { $0.1 > $1.1 }
            guard let first = rows0.first else {
                return (stat, [mEmpty("这个范围里没有 token 账")])
            }
            func cell(_ s: String, _ head: Bool) -> NSView {
                let t = tx(s, size: head ? 9 : 10,
                           color: T.text3, mono: !head)
                t.widthAnchor.constraint(equalToConstant: 58).isActive = true
                t.alignment = .right
                return t
            }
            func row(_ name: String, _ a: String, _ b: String, _ c: String,
                     _ head: Bool) -> NSView {
                hstack([tx(name, size: head ? 9 : 11, weight: head ? .semibold : .regular,
                           color: head ? T.text3 : T.text2),
                        spacer(), cell(a, head), cell(b, head), cell(c, head)], spacing: 6)
            }
            var rows: [NSView] = [row("母任务", "每条", "每天", "活跃天", true)]
            for (m, perAsk, perDay) in rows0.prefix(9) {
                rows.append(row(m.name, mNum(perAsk), mNum(perDay),
                                "\(m.days.count) 天", false))
            }
            rows.append(tx("最贵的一条：\(first.0.name) · 每条 \(mNum(first.1)) token"
                           + "（\(Int(first.0.asks)) 轮）", size: 9.5, color: T.text3, lines: 2))
            return (stat, rows)

        default:
            var rows: [NSView] = [hstack([
                tx("母任务 / 子任务", size: 9.5, weight: .semibold, color: T.text3),
                spacer(),
                tx("子任务 · 跨天 · 轮数", size: 9.5, color: T.text3),
                tx("token", size: 9.5, color: T.text3, mono: true),
            ], spacing: 8)]
            // 8 组 × 4 条会把这卡拉成一屏半 —— 卡片没有折叠，那就只列前 6 组、每组 3 条，
            // 剩下的在脚注里说清楚（要看全切「排行 / 甘特」，那两张是全量的前 N）
            for m in moms.prefix(6) {
                rows.append(hairline())
                let head = hstack([
                    tx(m.name, size: 12, weight: .medium),
                    m.working > 0 ? tx("在办 \(m.working)", size: 9, color: T.warn) : spacer(),
                    spacer(),
                    tx("\(m.subs.count) 条 · \(m.days.count) 天 · \(Int(m.asks)) 轮",
                       size: 9.5, color: T.text3, mono: true),
                    tx(m.tok > 0 ? mNum(m.tok) : "—", size: 10.5, color: T.text3, mono: true),
                ], spacing: 6)
                rows.append(head)
                for s in m.subs.prefix(3) {
                    rows.append(mLine("· " + s.name, right: s.tok > 0 ? mNum(s.tok) : "",
                                      tone: T.text2))
                }
                if m.subs.count > 3 {
                    rows.append(tx("…还有 \(m.subs.count - 3) 条", size: 9.5, color: T.text3))
                }
            }
            if moms.count > 6 {
                rows.append(hairline())
                rows.append(tx("还有 \(moms.count - 6) 组没列（按 token 排在后面）",
                               size: 9.5, color: T.text3))
            }
            return (stat, rows)
        }
    }
}

private func kindLabel(_ k: String) -> String {
    switch k {
    case "model": return "模型"
    case "expert": return "专家"
    case "mode": return "模式"
    case "skill": return "技能"
    case "mcp": return "MCP"
    default: return k
    }
}

// MARK: - 花费与用量

/// 花费与用量：钱、token、分时、额度、名词，五个口径。
@MainActor
func makeHwTokCard(_ hub: Hub) -> NSView {
    let money = cjD(hub.overviewRaw["money"])
    let tokens = cjD(hub.overviewRaw["tokens"])
    let quota = cjD(hub.overviewRaw["quota"])
    let legend = MLegend("花费与用量", [
        "「花费」= 价表 × token 的估算，再乘上汇率；点了「录入账号」之后才会去问官方余额，"
        + "没录的时候这里只是估算。",
        "「用量」= 每天烧掉多少 token（进 + 出），看的是走势，不是钱。",
        "「分时」= 今天逐小时的请求与 token；哪几个小时在烧钱，一眼看见。",
        "「额度」= 撞到限额、断网、限流这些异常的记录（服务端返回的原始码）。"
        + "它不代表花了多少，代表「有一次没跑成」。",
        "「名词」= 这些模型和 agent 分别是谁、干什么的。",
    ], swatches: [("进（prompt）", T.text3), ("出（completion）", T.pri)])
    return mSwitchCard("花费与用量", icon: "yensign.circle",
                       legend: legend, key: "hwtok",
                       chips: [("cost", "花费"), ("use", "用量"), ("hour", "分时"),
                               ("quota", "额度"), ("gloss", "名词")]) { mode in
        switch mode {
        case "use":
            let totals = cjD(tokens["totals"])
            let days = cjA(tokens["by_day"])
            guard !totals.isEmpty else { return ("", [mEmpty("没读到 token 账本")]) }
            var rows: [NSView] = [mKpiRow([
                mKpi("总 token", mNum(cjN(totals, "total"))),
                mKpi("输入", mNum(cjN(totals, "in"))),
                mKpi("输出", mNum(cjN(totals, "out"))),
                mKpi("缓存命中", String(format: "%.0f%%", cjN(tokens, "cache_hit") * 100)),
                mKpi("调用", "\(Int(cjN(totals, "calls")))"),
            ])]
            let tail = days.suffix(14)
            if !tail.isEmpty {
                let bars = HourBars()
                bars.values = tail.map { (mShort(cjS($0, "d")), cjN($0, "in") + cjN($0, "out")) }
                bars.height = 66
                rows.append(hairline())
                rows.append(tx("近 14 天每天烧多少（进+出）", size: 10, color: T.text3))
                rows.append(bars)
            }
            return ("\(days.count) 天有账", rows)
        case "hour":
            let hourly = cjA(tokens["hourly"])
            guard !hourly.isEmpty else { return ("", [mEmpty("还没有逐小时账")]) }
            // hourly 是「今天」的 24 个桶（key 形如 2026-12-03T08）。跨过零点那一刻可能
            // 新旧混在一起，所以只取最后一天那 24 个。
            let day = String(cjS(hourly.last ?? [:], "key").prefix(10))
            let mine = hourly.filter { cjS($0, "key").hasPrefix(day) }
            let src = mine.isEmpty ? hourly : mine
            let calls = src.reduce(0.0) { $0 + cjN($1, "calls") }
            let tok = src.reduce(0.0) { $0 + cjN($1, "in") + cjN($1, "out") }
            var rows: [NSView] = [mKpiRow([
                mKpi("当天请求", "\(Int(calls))"),
                mKpi("当天 token", mNum(tok)),
                mKpi("峰值小时", peakHourText(src)),
            ])]
            let bars = HourBars()
            bars.values = src.map { (cjS($0, "h"), cjN($0, "in") + cjN($0, "out")) }
            bars.height = 66
            rows.append(bars)
            rows.append(tx("柱高 = 这一小时进+出的 token；空的小时是没发请求。",
                           size: 9.5, color: T.text3))
            return ("\(day) · \(Int(calls)) 次", rows)
        case "quota":
            let events = cjA(quota["events"])
            var byKind: [String: Int] = [:]
            for e in events { byKind[cjS(e, "kind", "other"), default: 0] += 1 }
            var rows: [NSView] = [mKpiRow([
                mKpi("异常次数", "\(events.count)"),
                mKpi("统计窗口", "近 \(Int(cjN(quota, "days"))) 天"),
                mKpi("最近一次", String(cjS(quota, "last_s", "—").prefix(10))),
            ])]
            if events.isEmpty {
                rows.append(mEmpty("这段时间没有限额 / 断网记录"))
            } else {
                for (k, n) in byKind.sorted(by: { $0.value > $1.value }) {
                    rows.append(mLine(quotaLabel(k), right: "\(n) 次", tone: T.warn))
                }
                rows.append(hairline())
                for e in events.suffix(4).reversed() {
                    let at = cjS(e, "at")
                    let t = cjS(e, "title", cjS(e, "proj", "—"))
                    let n = Int(cjN(e, "n"))
                    rows.append(mLine(String(t.prefix(22)), right: "\(n) 次", dot: false))
                    rows.append(tx(String(at.prefix(16)).replacingOccurrences(of: "T", with: " "),
                                   size: 9, color: T.text3))
                }
            }
            return ("\(events.count) 条 · 近 \(Int(cjN(quota, "days"))) 天", rows)
        case "gloss":
            let rows0 = cjA(money["rows"]).filter { !cjS($0, "model").isEmpty }
            let tot = rows0.reduce(0.0) { $0 + cjN($1, "total") }
            var rows: [NSView] = [tx("模型 · 钱花给谁了", size: 10.5, weight: .semibold, color: T.text3)]
            for r in rows0.sorted(by: { cjN($0, "total") > cjN($1, "total") }).prefix(5) {
                let name = cjS(r, "model", "—")
                let hit = hwGlossHit(hwModelGloss, name)
                let pct = tot > 0 ? cjN(r, "total") / tot * 100 : 0
                rows.append(tx(name, size: 11.5, weight: .medium))
                rows.append(tx((hit?.1 ?? "厂商表里没记") + String(format: " · 占 %.0f%% token", pct),
                               size: 9.5, color: T.text3))
                rows.append(tx(hit?.2 ?? "这个模型的厂商和定位还没写进表里；数字是真的，解释暂时缺。",
                               size: 10, color: T.text2, lines: 2))
            }
            var agents: [(String, Double, String)] = []
            for c in cjA(hub.overviewRaw["clients"]) {
                for k in cjA(c["kids"]) where ["mode", "expert", "skill", "mcp"].contains(cjS(k, "kind")) {
                    let nm = cjS(k, "name")
                    if nm.isEmpty { continue }
                    agents.append((nm, cjN(k, "n"), cjS(k, "kind")))
                }
            }
            rows.append(hairline())
            rows.append(tx("Agent · 谁在替你干活", size: 10.5, weight: .semibold, color: T.text3))
            for (nm, n, kind) in agents.sorted(by: { $0.1 > $1.1 }).prefix(4) {
                let hit = hwGlossHit(hwAgentGloss, nm)
                rows.append(mLine(nm, right: n > 0 ? "\(Int(n)) 次" : "没跑过"))
                rows.append(tx(hit?.2 ?? kindLabel(kind) + " · 名字来自会话日志里真实的调用记录",
                               size: 9.5, color: T.text3, lines: 2))
            }
            return ("\(rows0.count) 个模型 · \(agents.count) 个 agent", rows)
        default:  // 花费
            let rows0 = cjA(money["rows"]).filter { cjN($0, "cost") > 0 || cjN($0, "total") > 0 }
            var rows: [NSView] = [mKpiRow([
                mKpi("估算花费", String(format: "¥%.0f", cjN(money, "cost")), tone: T.accent),
                mKpi("计费条目", "\(rows0.count)"),
                mKpi("未定价", cjN(money, "unpriced") > 0 ? "\(Int(cjN(money, "unpriced"))) 条" : "—"),
            ])]
            guard !rows0.isEmpty else { return ("—", rows + [mEmpty("还没读到价表账")]) }
            let top = rows0.sorted { cjN($0, "total") > cjN($1, "total") }.prefix(5)
            let maxV = cjN(top.first ?? [:], "total")
            for r in top {
                rows.append(mWhoRow(cjS(r, "model", "—"), cjN(r, "total"), maxV,
                                    right: String(format: "¥%.0f · %@", cjN(r, "cost"),
                                                  mNum(cjN(r, "total")))))
            }
            if cjN(money, "unpriced") > 0 {
                rows.append(tx("有 \(Int(cjN(money, "unpriced"))) 个模型在单价表里没有档位，"
                               + "它们的花费是「不知道」，不是 0。", size: 9.5, color: T.text3, lines: 2))
            }
            return (String(format: "¥%.0f", cjN(money, "cost")), rows)
        }
    }
}

private func peakHourText(_ hourly: [[String: Any]]) -> String {
    guard let peak = hourly.max(by: { cjN($0, "in") + cjN($0, "out") < cjN($1, "in") + cjN($1, "out") }),
          cjN(peak, "in") + cjN(peak, "out") > 0 else { return "—" }
    return cjS(peak, "h") + ":00"
}

private func quotaLabel(_ k: String) -> String {
    switch k {
    case "quota": return "额度用尽"
    case "credit": return "余额/积分不足"
    case "free": return "免费额度用完"
    case "retry": return "重试"
    default: return "其它（断网 / 限流 / 502）"
    }
}
// MARK: - 计费账号

/// 计费账号：供应商余额 / 月度账单（录入入口仍在网页版，这里只读）
@MainActor
func makeHwBillCard(_ hub: Hub) -> NSView {
    let b = cjD(hub.overviewRaw["billing"])
    let accounts = cjA(b["accounts"])
    let (panel, body) = cardShell("计费账号", icon: "doc.text",
                                  trailing: tx(accounts.isEmpty ? "未录入" : "\(accounts.count) 个",
                                               size: 10.5, color: T.text3, mono: true),
                                  legend: MLegend("计费账号", [
                                      "「花费与用量」那张卡的金额是**价表乘 token 估出来的**；"
                                      + "这里录了官方账号之后，余额和月度账单才是官方原话。",
                                      "还没录账号时这张卡只告诉你「没录」，不会拿估算冒充余额。",
                                      "录入入口在网页版：Agent 监控 → 计费账号 → + 录入账号。",
                                  ]))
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

// MARK: - 每条 token / 每条耗时

/// 每条 token：一条提示词摊下来多少 token
@MainActor
func makeHwPtokCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let tot = cjD(ws["tot"])
    let avg = cjD(ws["avg"])
    let prompts = cjN(tot, "prompts")
    let (panel, body) = cardShell("每条 token", icon: "number",
                                  trailing: tx(prompts > 0 ? "\(Int(prompts)) 条" : "—",
                                               size: 10.5, color: T.text3, mono: true),
                                  legend: MLegend("每条 token", [
                                      "一条提示词 = 我在输入框里敲的一轮。它带出去的不只是这句话："
                                      + "系统提示、历史对话、读进来的文件都会重新发一遍，"
                                      + "所以「入/条」通常是「出/条」的几十倍。",
                                      "「合计/条」= 180 天总 token ÷ 总条数，用来判断「一句话到底有多贵」。",
                                  ]))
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
                                  trailing: tx(sec > 0 ? mDur(sec) : "—", size: 10.5,
                                               color: T.text3, mono: true),
                                  legend: MLegend("每条耗时", [
                                      "一条提示词常带好几轮工具调用：读文件、跑命令、再改代码。"
                                      + "所以「每条提示词」比「每次请求」长得多 —— 两个数都要看。",
                                      "「每天 AI 时长」是它所有会话累计干活的时长，不是墙上的钟表时间。",
                                  ]))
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
            body.addArrangedSubview(mWhoRow(cjS(r, key, cjS(r, "name", "—")),
                                            cjN(r, "avg_sec"), maxV,
                                            right: mDur(cjN(r, "avg_sec"))))
        }
    }
    return panel
}

// MARK: - 分 agent

/// 分 agent：谁在干活、各占多少（可以按 token / 时长 / 条数排）
@MainActor
func makeHwAgentCard(_ hub: Hub) -> NSView {
    let list = cjA(hub.workstatRaw["agents"]).filter {
        cjN($0, "tok") > 0 || cjN($0, "secs") > 0 || cjN($0, "prompts") > 0
    }
    let legend = MLegend("分 agent", [
        "「agent」在这里指的是真正调模型的那个东西：客户端（WorkBuddy / TRAE）、"
        + "子代理（Explore / general-purpose）、专家包，都算一条。",
        "三个口径看的是三件事：token = 花了多少；时长 = 占了我多少时间；"
        + "条数 = 我朝它说了多少句话。",
        "有的条目没有 token 账（本地模型、别家客户端没记），那就只出现在「时长 / 条数」里。",
    ])
    return mSwitchCard("分 agent", icon: "person.2", legend: legend, key: "hwagent",
                       chips: [("tok", "token"), ("secs", "时长"), ("prompts", "条数")]) { mode in
        guard !list.isEmpty else { return ("", [mEmpty("还没有 agent 记录")]) }
        let sorted = list.sorted { cjN($0, mode) > cjN($1, mode) }
        guard cjN(sorted[0], mode) > 0 else {
            return ("—", [mEmpty("这一档还没有账")])
        }
        let maxV = cjN(sorted[0], mode)
        var rows: [NSView] = []
        for a in sorted.prefix(8) {
            let v = cjN(a, mode)
            guard v > 0 else { continue }
            let right: String
            switch mode {
            case "secs": right = mDur(v)
            case "prompts": right = "\(Int(v)) 条"
            default: right = mNum(v) + " token"
            }
            rows.append(mWhoRow(cjS(a, "name", "—"), v, maxV, right: right))
        }
        return ("\(list.count) 个", rows)
    }
}

// MARK: - 提示词

/// 提示词：一天说了多少字 / 折算成多少 token
@MainActor
func makeHwPrmCard(_ hub: Hub) -> NSView {
    let p = cjD(hub.overviewRaw["prompts"])
    let byDay = cjA(p["by_day"])
    let legend = MLegend("提示词", [
        "「字」= 我在输入框里实际敲了多少个字符（中文按字算）。",
        "「tok」= 同样这些字被模型读进去时折成的 token —— 两者不是一回事："
        + "中文大约 1 字 ≈ 0.6~1 token，英文一个词可能拆成好几个。",
        "「平均每条」是最能说明习惯的数：短命令多，还是长需求多。",
    ])
    return mSwitchCard("提示词", icon: "text.bubble", legend: legend, key: "hwprm",
                       chips: [("chars", "字"), ("tok", "tok")]) { mode in
        guard cjN(p, "n") > 0 else { return ("", [mEmpty("还没有提示词记录")]) }
        if mode == "tok" {
            let ptok = cjN(p, "ptok")
            var rows: [NSView] = [mKpiRow([
                mKpi("提示词 token", mNum(ptok)),
                mKpi("每条", mNum(cjN(p, "per_tok"))),
                mKpi("条数", "\(Int(cjN(p, "n")))"),
            ])]
            if !byDay.isEmpty {
                let bars = HourBars()
                bars.values = byDay.map { (mShort(cjS($0, "d")), cjN($0, "c")) }
                bars.tint = T.warn
                bars.height = 60
                rows.append(bars)
                rows.append(tx("按天：每天敲进去的字折成 token 的量。", size: 9.5, color: T.text3))
            }
            return ("\(Int(cjN(p, "n"))) 条 · \(mNum(ptok))", rows)
        }
        var rows: [NSView] = [mKpiRow([
            mKpi("条数", "\(Int(cjN(p, "n")))"),
            mKpi("写了多少字", mNum(cjN(p, "chars"))),
            mKpi("平均每条", String(format: "%.0f 字", cjN(p, "per"))),
            mKpi("活跃天", "\(Int(cjN(p, "active_days"))) 天"),
            mKpi("每天", String(format: "%.1f 条", cjN(p, "per_active"))),
        ])]
        if !byDay.isEmpty {
            let bars = HourBars()
            bars.values = byDay.map { (mShort(cjS($0, "d")), cjN($0, "c")) }
            bars.height = 60
            rows.append(bars)
            rows.append(tx("按天：每天敲了多少字。", size: 9.5, color: T.text3))
        }
        return ("\(Int(cjN(p, "n"))) 条", rows)
    }
}

/// 提示词分时：哪个小时在说话
@MainActor
func makeHwPhrCard(_ hub: Hub) -> NSView {
    let ws = hub.workstatRaw
    let hours = cjA(ws["hours_win"])
    let winDays = Int(cjN(ws, "hours_win_days"))
    let (panel, body) = cardShell("提示词分时", icon: "clock",
                                  trailing: tx(winDays > 0 ? "取近 \(winDays) 天" : "",
                                               size: 10.5, color: T.text3, mono: true),
                                  legend: MLegend("提示词分时", [
                                      "把整窗（近 \(winDays) 天）里每一条提示词按「几点敲的」归堆。",
                                      "看的是作息：哪几个小时我通常在工作。挂机不算 —— "
                                      + "只累加相邻两次操作间隔 ≤5 分钟的小段。",
                                      "想看某一天的具体情况，用「分小时」那张。",
                                  ]))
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
                                               size: 10.5, color: T.text3, mono: true),
                                  legend: MLegend("链接与图片", [
                                      "数的是我粘进对话框的网址和张数 —— 模型要花 token 去读的东西。",
                                      "一张图比一条链接贵得多：图会被切块编码，几万 token 起步。"
                                      + "所以「图多」的日子，「每条 token」会明显抬起来。",
                                  ]))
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
// MARK: - 活跃度

/// 日历热图（可以按 AI / 人工 / 提示词 / 字数四种口径上色）
final class CalHeat: NSView {
    struct Cell {
        var d: String
        var ai: Double
        var human: Double
        var prompts: Double
        var chars: Double
    }
    var cells: [Cell] = []
    /// 0 = AI 时长，1 = 我敲键盘的时长，2 = 提示词条数，3 = 敲的字数
    var lens = 0
    private let rows = 7
    private let gap: CGFloat = 2

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private func value(_ c: Cell) -> Double {
        switch lens {
        case 1: return c.human
        case 2: return c.prompts
        case 3: return c.chars
        default: return c.ai
        }
    }

    private var tint: NSColor {
        switch lens {
        case 1: return T.ok
        case 2: return T.warn
        case 3: return T.text2
        default: return T.pri
        }
    }

    override var isFlipped: Bool { true }
    /// 高度跟着格子大小走：格子是方的，宽度一变化高度也得跟着变（见 `layout()`）
    private var wantH: CGFloat = 56
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: wantH)
    }

    /// 格子边长：按卡宽把 26 周摊满，不再卡 16 —— 卡宽 660 时一周一格 25 点，
    /// 7 行就是 180 高，一屏能看全 180 天，也才看得清「这周在忙还是空」。
    private func sideFor(_ width: CGFloat, _ cols: Int) -> CGFloat {
        let byW = (width - gap * CGFloat(cols - 1)) / CGFloat(cols)
        return max(4, min(byW, 26))
    }

    override func layout() {
        super.layout()
        guard !cells.isEmpty, bounds.width > 40 else { return }
        let cols = max(1, (cells.count + 6) / rows + 1)
        let side = sideFor(bounds.width, cols)
        let want = side * CGFloat(rows) + gap * CGFloat(rows - 1)
        if abs(want - wantH) > 0.5 {
            wantH = want
            invalidateIntrinsicContentSize()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !cells.isEmpty else { return }
        // 周一打头：第一格是周几，前面就空几格，否则整块会往前串一天
        var lead = 0
        if let d = CalHeat.fmt.date(from: cells[0].d) {
            let wd = Calendar(identifier: .gregorian).component(.weekday, from: d)   // 1 = 周日
            lead = (wd + 5) % 7
        }
        let n = lead + cells.count
        let cols = max(1, (n + rows - 1) / rows)
        // 格子画成**方的**：边长由列宽定，高度跟着它走。
        // 以前还要跟 `byH` 取小，结果卡片高一点矮一点就把格子压成横条 ——
        // 现在高度是 `wantH` 反过来算出来的，格子永远是方的。
        let side = sideFor(bounds.width, cols)
        let usedW = side * CGFloat(cols) + gap * CGFloat(cols - 1)
        let x0 = max(0, (bounds.width - usedW) / 2)
        let usedH = side * CGFloat(rows) + gap * CGFloat(rows - 1)
        let y0 = max(0, (bounds.height - usedH) / 2)
        let maxV = max(1, cells.map { value($0) }.max() ?? 0)
        for (i, c) in cells.enumerated() {
            let idx = i + lead
            let col = idx / rows, row = idx % rows
            guard col < cols else { break }
            let v = value(c)
            // 开方压过：不然只有最忙那天看得见，其余全是一片淡
            let a: CGFloat = v <= 0 ? 0.07
                : min(0.95, 0.16 + pow(CGFloat(v / maxV), 0.5) * 0.79)
            tint.withAlphaComponent(a).setFill()
            let r = NSRect(x: x0 + CGFloat(col) * (side + gap),
                           y: y0 + CGFloat(row) * (side + gap),
                           width: side, height: side)
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
        }
    }
}

/// 活跃度：180 天日历热图
@MainActor
func makeHwCalCard(_ hub: Hub) -> NSView {
    let heat = cjD(hub.workstatRaw["heat"])
    let raw = cjA(heat["cells"])
    let activeDays = Int(cjN(hub.workstatRaw, "active_days"))
    var chars: [String: Double] = [:]
    for r in cjA(hub.workstatRaw["rows"]) { chars[cjS(r, "d")] = cjN(r, "chars") }
    let cells = raw.map { c -> CalHeat.Cell in
        let d = cjS(c, "d")
        return CalHeat.Cell(d: d, ai: cjN(c, "ai"), human: cjN(c, "human"),
                            prompts: cjN(c, "prompts"), chars: chars[d] ?? 0)
    }
    let legend = MLegend("活跃度", [
        "一格 = 一天，从 \(cjS(heat, "from", "—")) 到今天。颜色越深，那天越忙。",
        "四个口径：「AI」= AI 实际干活的时长；「人工」= 我敲键盘的时长；"
        + "「提示词」= 那天敲了几句；「字数」= 敲了多少字。",
        "时长只累加相邻两次操作间隔 ≤5 分钟的小段 —— 挂着不动的时间不算。",
    ], swatches: [("AI 时长", T.pri), ("人工时长", T.ok), ("提示词条数", T.warn), ("字数", T.text2)])
    return mSwitchCard("活跃度", icon: "calendar", legend: legend, key: "hwcal",
                       chips: [("ai", "AI"), ("human", "人工"),
                               ("prompts", "提示词"), ("chars", "字数")]) { mode in
        guard !cells.isEmpty else { return ("", [mEmpty("还没有热力账")]) }
        let grid = CalHeat()
        grid.cells = cells
        grid.lens = mode == "human" ? 1 : (mode == "prompts" ? 2 : (mode == "chars" ? 3 : 0))
        var rows: [NSView] = [grid]
        // 连续天数
        var run = 0, best = 0, act = 0
        for c in cells {
            let v = grid.lens == 1 ? c.human : (grid.lens == 2 ? c.prompts
                                               : (grid.lens == 3 ? c.chars : c.ai))
            if v > 0 { act += 1; run += 1; best = max(best, run) } else { run = 0 }
        }
        let foot: String
        switch grid.lens {
        case 1: foot = "颜色深浅 = 我自己敲键盘的时长"
        case 2: foot = "颜色深浅 = 那天敲了几句"
        case 3: foot = "颜色深浅 = 那天敲了多少字"
        default: foot = "颜色深浅 = AI 干活的时长"
        }
        rows.append(tx("\(cjS(heat, "from", "—")) → \(cjS(heat, "to", "—")) · \(foot)",
                       size: 9.5, color: T.text3, lines: 2))
        _ = activeDays
        return ("活跃 \(act)/\(cells.count) 天 · 连续 \(best) 天", rows)
    }
}

// MARK: - 分小时 / 屏幕时间

/// 分小时：一天 24 小时里 AI 与人在干什么
@MainActor
func makeHwHodCard(_ hub: Hub) -> NSView {
    let hours = cjA(hub.workstatRaw["hours_win"])
    let legend = MLegend("分小时", [
        "把整窗每天的 24 小时叠在一起：这个钟点我通常在干什么。",
        "「分开」是上下两张：上面 AI 在干活的分钟数，下面**我**在敲键盘的分钟数；"
        + "「叠一起」把它们摞成一根柱，看的是这个钟点总共忙了多久、其中多少是 AI。",
    ], swatches: [("AI 在干", T.pri), ("我在干", T.ok)])
    // 用户要「一个卡片两个视图」：默认还是分开（信息最全），切过去是原来那种
    // 一根柱的整体感 —— 两个视图共用同一份 hours，切换不重拉接口。
    return mSwitchCard("分小时", icon: "chart.bar.xaxis", legend: legend, key: "hwhod",
                       chips: [("split", "分开"), ("one", "叠一起")]) { view in
        guard !hours.isEmpty else { return ("", [mEmpty("还没有分时账")]) }
        let aiVals = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "ai") / 60) }
        let huVals = hours.enumerated().map { (String(format: "%02d", $0.offset), cjN($0.element, "human") / 60) }
        let total = aiVals.reduce(0.0) { $0 + $1.1 }
        let human = huVals.reduce(0.0) { $0 + $1.1 }
        if view == "one" {
            let bar = HourBars()
            bar.values = aiVals
            bar.second = huVals
            bar.secondTint = T.ok
            bar.height = 118
            let lead = hstack([dotView(T.pri, size: 6), tx("AI 在干", size: 9.5, color: T.text3),
                               spacer(),
                               dotView(T.ok, size: 6), tx("我在干", size: 9.5, color: T.text3)],
                              spacing: 5)
            return ("AI \(Int(total)) 分 · 我 \(Int(human)) 分", [lead, bar])
        }
        let ai = HourBars()
        ai.values = aiVals
        ai.height = 58
        let hu = HourBars()
        hu.values = huVals
        hu.tint = T.ok
        hu.height = 58
        return ("AI \(Int(total)) 分 · 我 \(Int(human)) 分", [
            tx("AI 在干（分钟）", size: 10, color: T.text3), ai,
            tx("我在干（分钟）", size: 10, color: T.text3), hu
        ])
    }
}

/// 屏幕时间：哪个应用占了多少
@MainActor
func makeHwScreenCard(_ hub: Hub) -> NSView {
    let scr = cjD(hub.workstatRaw["screen"])
    let appsRaw = scr["apps"] as? [[Any]] ?? []
    let apps = appsRaw.compactMap { r -> (String, Double)? in
        guard r.count >= 2 else { return nil }
        let name = (r[0] as? String) ?? "—"
        if AppClass.isNoise(name) { return nil }   // loginwindow / 通知中心不是「我在用」
        let sec = (r[1] as? NSNumber)?.doubleValue ?? 0
        return (name, sec)
    }
    let (panel, body) = cardShell("屏幕时间", icon: "display",
                                  trailing: tx(cjS(scr, "day"), size: 10.5, color: T.text3, mono: true),
                                  legend: MLegend("屏幕时间", [
                                      "这份数来自系统的「屏幕使用时间」库，跟 AI 账无关 —— "
                                      + "它回答的是「我今天在电脑前干什么」，不是「AI 干了多少」。",
                                      "读不到的时候通常是权限：系统设置 → 隐私与安全性 → 完全磁盘访问权限。",
                                  ]))
    guard !apps.isEmpty else {
        body.addArrangedSubview(mEmpty(cjS(scr, "why", "还没有屏幕时间数据")))
        return panel
    }
    let total = apps.reduce(0.0) { $0 + $1.1 }
    body.addArrangedSubview(tx("今天用了 \(mDur(total))", size: 12, weight: .medium))
    let maxV = apps.map { $0.1 }.max() ?? 1
    for (name, sec) in apps.prefix(8) {
        body.addArrangedSubview(mWhoRow(name, sec, maxV, right: mDur(sec)))
    }
    return panel
}

// MARK: - 节奏四张（时间投入 / 活跃时段 / 知识地层 / 知识指数）
//
// 这四张吃的是同一份 `/api/pulse`：days（每天投入分钟 / token / 动作）、
// weeks（按周汇总的空间 token）、hours_by（7×24 分钟）。窗口只在前端切片，
// 换档不发请求 —— 180 天的账一次就取回来了。

private let pulseWindows: [(String, String)] = [("7", "近 7 天"), ("14", "近 14 天"),
                                                ("30", "近 30 天"), ("60", "近 60 天"),
                                                ("90", "近 90 天")]

/// 时间投入：AI 与人的时长分布（近 N 天的曲线）
@MainActor
func makeHwTimeCard(_ hub: Hub) -> NSView {
    let days = cjA(hub.pulseRaw["days"])
    let legend = MLegend("时间投入", [
        "每一分钟都是「我或 AI 真的在动」的时间：相邻两次操作间隔 ≤5 分钟才算，挂机不算。",
        "曲线是每天投入的分钟数；「今天」是最后一根。",
        "单位是分钟，不是小时 —— 一天几百分钟，写成 0.3 小时看不出差别。",
    ], swatches: [("每天投入", T.pri), ("今天（末点）", T.pri)])
    return mSwitchCard("时间投入", icon: "hourglass", legend: legend, key: "hwtime",
                       chips: pulseWindows) { mode in
        let n = Int(mode) ?? 30
        let win = days.suffix(n)
        guard let last = win.last else { return ("", [mEmpty("还没读到节奏账")]) }
        let act = win.map { cjN($0, "act") }
        let sum = act.reduce(0, +)
        guard sum > 0 else { return ("近 \(n) 天", [mEmpty("这个窗口里没有投入记录")]) }
        let peak = act.max() ?? 0
        var rows: [NSView] = [mKpiRow([
            mKpi("合计", String(format: "%.0f 分钟", sum)),
            mKpi("今天", String(format: "%.0f 分钟", cjN(last, "act"))),
            mKpi("平均", String(format: "%.0f 分钟/天", sum / Double(win.count))),
            mKpi("峰值", String(format: "%.0f 分钟", peak)),
        ])]
        let line = PulseLine()
        line.values = win.map { (mShort(cjS($0, "d")), cjN($0, "act")) }
        rows.append(line)
        rows.append(tx("曲线是每天的投入分钟 · 圈起来的是峰值 · 最右的圆点是今天", size: 9.5, color: T.text3))
        return ("", rows)
    }
}

/// 活跃时段：7×24 里哪段最忙
@MainActor
func makeHwHourCard(_ hub: Hub) -> NSView {
    let by = cjD(hub.pulseRaw["hours_by"])
    let full = (hub.pulseRaw["hours"] as? [NSNumber])?.map { $0.doubleValue } ?? []
    let legend = MLegend("活跃时段", [
        "横轴是 24 个钟点，竖轴是周一到周日。一格 = 「这一周几的这个钟点」累计投入的分钟数。",
        "颜色越深，这个钟点越常在工作。开方压过一档：最忙的格子不会把别的全压成灰色。",
        "窗口可切 30 / 90 / 180 天；90 和 180 天那份还没算出来时，会退回全窗那一份并在右上角注明。",
    ])
    let wins: [(String, String)] = [("30", "近 30 天"), ("90", "近 90 天"), ("180", "近 180 天")]
    return mSwitchCard("活跃时段", icon: "clock.badge.checkmark", legend: legend,
                       key: "hwhour", chips: wins) { mode in
        let arr = (by[mode] as? [NSNumber])?.map { $0.doubleValue } ?? []
        var vals = arr.count == 168 ? arr : full
        var note = ""
        if vals.count != 168 { return (note, [mEmpty("还没读到 7×24 的账")]) }
        if (vals.max() ?? 0) <= 0 && (full.max() ?? 0) > 0 {
            vals = full
            note = "全窗（\(mode) 天那份还没算）"
        }
        let v = HourHeat()
        v.values = vals
        var rows: [NSView] = [v]
        let peak = vals.enumerated().max { $0.element < $1.element }
        if let peak, peak.element > 0 {
            let wk = ["一", "二", "三", "四", "五", "六", "日"][peak.offset / 24]
            rows.append(tx(String(format: "最常 周%@ %02d:00 · %d 分钟", wk,
                                  peak.offset % 24, Int(peak.element)),
                           size: 10.5, color: T.text3))
        }
        rows.append(tx("颜色越深 = 这个钟点越常在干活（单位：分钟）。", size: 9.5, color: T.text3))
        return (note, rows)
    }
}

/// 知识地层：每周一条，段长 = 那一周各空间的 token 占比
@MainActor
func makeHwStratCard(_ hub: Hub) -> NSView {
    let weeks = cjA(hub.pulseRaw["weeks"])
    let spaces = (hub.pulseRaw["spaces"] as? [String]) ?? []
    let palette = strataPalette()
    // 前台应用按周摊（同一把尺子：周一）
    var byWeek: [String: [(String, Double)]] = [:]
    for a in hub.appDays { byWeek[WeekKey.monday(a.day), default: []].append((a.name, a.secs)) }
    let screens = hub.screenDayCount
    let wins: [(String, String)] = [("4", "近 4 周"), ("9", "近 9 周"),
                                    ("16", "近 16 周"), ("26", "近 26 周")]
    return mSwitchCard("知识地层", icon: "square.3.layers.3d",
                       legend: hostStratLegend(spaces, palette: palette),
                       key: "hwstrat", chips: [("ai", "AI"), ("all", "全部"), ("local", "非AI")],
                       cycleKey: "hwstratwin", cycleItems: wins, cycleStart: "9") { mode, win in
        let n = Int(win) ?? 9
        let winW = weeks.suffix(n)
        let nowW = cjS(winW.last ?? [:], "w")
        let rowsV = StrataRows()
        rowsV.palette = palette
        rowsV.rowH = max(7, min(18, 170 / CGFloat(max(1, winW.count))))

        // ---- AI 档：周 × 空间，单位 token
        if mode == "ai" {
            guard !winW.isEmpty else { return ("", [mEmpty("没读到分周账（/api/pulse 无响应）")]) }
            // 先按窗口内 token 总量排名：前 5 名各给一个颜色，其余合并成「其他」。
            // 不能每个空间一个颜色 —— 空间有十几个，图例放不下，就会出现
            // 「一条显眼的红带，图例里找不到红色是谁」（√ 归一还会放大这种情况）。
            var tot: [String: Double] = [:]
            for w in winW {
                for (k, v) in cjD(w["spaces"]) {
                    tot[k, default: 0] += (v as? NSNumber)?.doubleValue ?? 0
                }
            }
            let ranked = tot.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { $0.key }
            let top = ranked.prefix(5)
            let topSet = Set(top)
            var colorOf: [String: NSColor] = [:]
            for (i, nm) in top.enumerated() { colorOf[nm] = palette[i % palette.count] }
            colorOf["其他空间"] = T.text3.withAlphaComponent(0.45)
            rowsV.colorOf = colorOf
            var wsum = 0.0
            rowsV.weeks = winW.map { w in
                let sp = cjD(w["spaces"])
                var segs: [(String, Double)] = []
                var other = 0.0
                for nm in top {
                    let v = cjN(sp, nm)
                    if v > 0 { segs.append((nm, v)) }
                }
                for (k, v) in sp {
                    let d = (v as? NSNumber)?.doubleValue ?? 0
                    if d > 0, !topSet.contains(k) { other += d }
                }
                if other > 0 { segs.append(("其他空间", other)) }
                wsum += cjN(w, "tok")
                return StrataRows.Week(label: mShort(cjS(w, "w")), now: cjS(w, "w") == nowW, segs: segs)
            }
            var rows: [NSView] = [rowsV]
            var leg = top.map { ($0, colorOf[$0] ?? T.pri) }
            if ranked.count > top.count {
                leg.append(("其他空间 \(ranked.count - top.count) 个",
                            colorOf["其他空间"] ?? T.text3))
            }
            rows.append(mDotLegend(leg))
            rows.append(tx("合计 \(mNum(wsum)) token · \(ranked.count) 个空间 · 段长按 √token 归一",
                           size: 9.5, color: T.text3, lines: 2))
            return ("", rows)
        }

        // ---- 非AI / 全部：单位是分钟（人机共有的一把尺子）
        guard !winW.isEmpty else { return ("", [mEmpty("没读到分周账（/api/pulse 无响应）")]) }
        let wkKeys = winW.map { cjS($0, "w") }
        var totalMin = 0.0
        var colorOf: [String: NSColor] = [:]

        if mode == "local" {
            // 前 4 个本地应用固定成段（按窗口内总时长排），其余并入「其他」
            var sum: [String: Double] = [:]
            for k in wkKeys { for (nm, sec) in byWeek[k] ?? [] where !AppClass.isAI(nm) {
                sum[nm, default: 0] += sec } }
            let top = sum.sorted { $0.value > $1.value }.prefix(4).map { $0.key }
            for (i, nm) in top.enumerated() { colorOf[nm] = palette[i % palette.count] }
            colorOf["其他"] = T.text3.withAlphaComponent(0.5)
            rowsV.colorOf = colorOf
            var built: [(String, Bool, [(String, Double)])] = []
            for w in winW {
                let k = cjS(w, "w")
                var m: [String: Double] = [:]
                var other = 0.0
                for (nm, sec) in byWeek[k] ?? [] {
                    if AppClass.isAI(nm) { continue }
                    if top.contains(nm) { m[nm, default: 0] += sec } else { other += sec }
                }
                if other > 0 { m["其他"] = other }
                let mins = m.mapValues { $0 / 60 }
                totalMin += mins.values.reduce(0, +)
                built.append((k, k == nowW, mins.map { ($0.key, $0.value) }))
            }
            // 系统「屏幕使用时间」只留四周，再往前是空的。空行留给用户看，比缺行
            // 更容易被当成画坏了 —— 干脆只留有账的周，脚注说清留了几周。
            let kept = built.filter { $0.2.reduce(0) { $0 + $1.1 } > 0 }
            guard !kept.isEmpty else {
                return ("", [mEmpty("这个窗口里没有前台应用账 —— 屏幕使用时间只留四周")])
            }
            rowsV.rowH = max(7, min(18, 170 / CGFloat(kept.count)))
            rowsV.weeks = kept.map { StrataRows.Week(label: mShort($0.0), now: $0.1, segs: $0.2) }
            var rows: [NSView] = [rowsV]
            rows.append(mDotLegend(top.map { ($0, colorOf[$0] ?? T.pri) }
                                   + [("其他", colorOf["其他"] ?? T.text3)]))
            rows.append(tx("合计 \(mDur(totalMin * 60)) 前台 · 前 4 个应用 + 其他 · 段长按 √分钟归一。"
                           + (kept.count < built.count ? "窗口内只有 \(kept.count) 周有账。" : "")
                           + screensBlockNote(screens),
                           size: 9.5, color: T.text3, lines: 3))
            return ("", rows)
        }

        // ---- 全部档：AI 活跃（act）+ 本地应用，两段
        var aiSum: [String: Double] = [:]
        for k in wkKeys { for (nm, sec) in byWeek[k] ?? [] where !AppClass.isAI(nm) {
            aiSum[nm, default: 0] += sec } }
        let top3 = aiSum.sorted { $0.value > $1.value }.prefix(3).map { $0.key }
        colorOf["AI 活跃"] = T.pri
        for (i, nm) in top3.enumerated() { colorOf[nm] = palette[(i + 1) % palette.count] }
        colorOf["其他"] = T.text3.withAlphaComponent(0.5)
        rowsV.colorOf = colorOf
        var built: [(String, Bool, [(String, Double)])] = []
        for w in winW {
            let k = cjS(w, "w")
            var segs: [(String, Double)] = []
            let act = cjN(w, "act") / 60
            if act > 0 { segs.append(("AI 活跃", act)) }
            var other = 0.0
            for (nm, sec) in byWeek[k] ?? [] {
                if AppClass.isAI(nm) { continue }
                if top3.contains(nm) { segs.append((nm, sec / 60)) } else { other += sec }
            }
            if other > 0 { segs.append(("其他", other / 60)) }
            totalMin += segs.reduce(0) { $0 + $1.1 }
            built.append((k, k == nowW, segs))
        }
        let kept = built.filter { $0.2.reduce(0) { $0 + $1.1 } > 0 }
        guard !kept.isEmpty else {
            return ("", [mEmpty("这个窗口里没有前台应用账 —— 屏幕使用时间只留四周")])
        }
        rowsV.rowH = max(7, min(18, 170 / CGFloat(kept.count)))
        rowsV.weeks = kept.map { StrataRows.Week(label: mShort($0.0), now: $0.1, segs: $0.2) }
        var rows: [NSView] = [rowsV]
        rows.append(mDotLegend([("AI 活跃", T.pri)]
                               + top3.map { ($0, colorOf[$0] ?? T.pri) }
                               + [("其他", colorOf["其他"] ?? T.text3)]))
        rows.append(tx("合计 \(mDur(totalMin * 60)) · AI 活跃分钟 + 本地前台分钟。"
                       + (kept.count < built.count ? "窗口内只有 \(kept.count) 周有前台账。" : "")
                       + screensBlockNote(screens),
                       size: 9.5, color: T.text3, lines: 3))
        return ("", rows)
    }
}

/// 前台账覆盖不足时掏心窝子说一句 —— 不这么说，用户会以为图没画出来。
private func screensBlockNote(_ screens: Int) -> String {
    if screens == 0 {
        return "前台账还没有：需要给 MoshanNative.app 开「完全磁盘访问」。"
    }
    return "前台账 \(screens) 天 —— 系统「屏幕使用时间」只留最近四周，更早的是本机采样补的。"
}

func strataPalette() -> [NSColor] {
    [T.pri,
     T.pri.blended(withFraction: 0.55, of: .systemBlue) ?? T.pri,
     T.ok, T.warn,
     T.pri.blended(withFraction: 0.6, of: .systemPurple) ?? T.pri,
     T.text3, T.bad]
}

/// 知识指数：每天一根堆叠柱。三档 = 三种尺子（AI 数动作、非AI 数分钟、全部数分钟）
@MainActor
func makeHwIndexCard(_ hub: Hub) -> NSView {
    let days = cjA(hub.pulseRaw["days"])
    // 前台应用按天摊好，三档里的「非AI / 全部」要用
    var byDay: [String: [(String, Double)]] = [:]
    for a in hub.appDays { byDay[a.day, default: []].append((a.name, a.secs)) }
    let screens = hub.screenDayCount
    let cls = [("ai", "AI"), ("all", "全部"), ("local", "非AI")]
    return mSwitchCard("知识指数", icon: "chart.line.uptrend.xyaxis", legend: hostIndexLegend,
                       key: "hwindex", chips: cls,
                       cycleKey: "hwindexwin", cycleItems: pulseWindows, cycleStart: "30") { mode, win in
        let n = Int(win) ?? 30
        let winD = days.suffix(n)
        guard !winD.isEmpty else { return ("", [mEmpty("没读到节奏账（/api/pulse 无响应）")]) }

        // ---- AI 档：问 / 写 / 读 / 跑，单位是「动作次数」
        if mode == "ai" {
            let readRE = ["Read", "Grep", "Glob", "ViewImage", "WebFetch", "WebSearch",
                          "LS", "ToolSearch", "NotebookRead"]
            let writeRE = ["Write", "Edit", "MultiEdit", "NotebookEdit", "apply_patch"]
            var sm = (ask: 0.0, wr: 0.0, rd: 0.0, rn: 0.0)
            let rowsD = winD.map { d -> StackBars.Day in
                var rd = 0.0, wr = 0.0, rn = 0.0
                for (k, v) in cjD(d["tools"]) {
                    let x = (v as? NSNumber)?.doubleValue ?? 0
                    if writeRE.contains(k) { wr += x }
                    else if readRE.contains(k) { rd += x }
                    else { rn += x }
                }
                let ask = cjN(d, "ask")
                sm.ask += ask; sm.wr += wr; sm.rd += rd; sm.rn += rn
                return StackBars.Day(label: mShort(cjS(d, "d")), parts: [ask, wr, rd, rn])
            }
            let bars = StackBars()
            bars.days = rowsD
            bars.colors = ActTone.bars
            var rows: [NSView] = [mKpiRow([
                mKpi("动作合计", mNum(sm.ask + sm.wr + sm.rd + sm.rn)),
                mKpi("问", "\(Int(sm.ask))", tone: T.warn),
                mKpi("写", "\(Int(sm.wr))"),
                mKpi("读", "\(Int(sm.rd))"),
                mKpi("跑", "\(Int(sm.rn))", tone: T.text3),
            ])]
            rows.append(bars)
            rows.append(mDotLegend([("问 · 我敲的每一轮", ActTone.ask),
                                    ("写 · 真落文件", ActTone.write),
                                    ("读 · 翻文件查网页", ActTone.read),
                                    ("跑 · 命令/子代理/技能", ActTone.run)]))
            rows.append(tx("每天的动作次数（问 + 写 + 读 + 跑）；不是 token，也不是「产出」。",
                           size: 9.5, color: T.text3, lines: 2))
            return ("", rows)
        }

        // ---- 非AI / 全部：单位是「前台分钟」 —— 这是人和 AI 唯一共有的尺子
        let dayKeys = winD.map { cjS($0, "d") }
        var aiMin = 0.0, locMin = 0.0
        if mode == "local" {
            // 窗口内按总时长排前 4 的应用固定成段，其余并入「其他」——
            // 不固定的话每天名次一变颜色就跟着变，看着像两张图。
            var sum: [String: Double] = [:]
            for k in dayKeys { for (nm, sec) in byDay[k] ?? [] { sum[nm, default: 0] += sec } }
            let top = sum.filter { !AppClass.isAI($0.key) }
                .sorted { $0.value > $1.value }.prefix(4).map { $0.key }
            // 应用身份色（Who）：Safari 在哪张卡都是那个蓝，VS Code 都是那个蓝 ——
            // 原来给的是主题调色板，同一台机器上「Safari」今天紫明天蓝，认不出来。
            let colors = top.map { Who.color($0) } + [T.text3.withAlphaComponent(0.5)]
            let rowsD = dayKeys.map { k -> StackBars.Day in
                var m: [String: Double] = [:]
                var other = 0.0
                for (nm, sec) in byDay[k] ?? [] {
                    if AppClass.isAI(nm) { continue }
                    if top.contains(nm) { m[nm, default: 0] += sec } else { other += sec }
                }
                locMin += (m.values.reduce(0, +) + other) / 60
                return StackBars.Day(label: mShort(k),
                                     parts: top.map { (m[$0] ?? 0) / 60 } + [other / 60])
            }
            let bars = StackBars()
            bars.days = rowsD
            bars.colors = colors
            var rows: [NSView] = [mKpiRow([
                mKpi("前台合计", mDur(locMin * 60)),
                mKpi("日均", mDur(locMin * 60 / Double(max(1, rowsD.filter { $0.total > 0 }.count)))),
                mKpi("有账天数", "\(screens) 天", tone: T.text3),
            ])]
            rows.append(bars)
            rows.append(mDotLegend(zip(top, colors).map { ("\($0.0)", $0.1) }
                                   + [("其他", T.text3.withAlphaComponent(0.5))]))
            rows.append(tx(screensNote(screens, n: n), size: 9.5, color: T.text3, lines: 2))
            return ("", rows)
        }

        // ---- 全部档：AI 应用 / 本地应用 两段，回答「一整天坐在电脑前的时间怎么分」
        let rowsD = dayKeys.map { k -> StackBars.Day in
            var a = 0.0, l = 0.0
            for (nm, sec) in byDay[k] ?? [] {
                if AppClass.isAI(nm) { a += sec } else { l += sec }
            }
            aiMin += a / 60; locMin += l / 60
            return StackBars.Day(label: mShort(k), parts: [a / 60, l / 60])
        }
        let bars = StackBars()
        bars.days = rowsD
        bars.colors = [T.pri, T.text3.withAlphaComponent(0.55)]
        var rows: [NSView] = [mKpiRow([
            mKpi("前台合计", mDur((aiMin + locMin) * 60)),
            mKpi("AI 应用", mDur(aiMin * 60)),
            mKpi("本地应用", mDur(locMin * 60), tone: T.text3),
        ])]
        rows.append(bars)
        rows.append(mDotLegend([("AI 应用 · WorkBuddy / TRAE / Cherry …", T.pri),
                                ("本地应用 · 浏览器 / 编辑器 / 访达 …", T.text3)]))
        rows.append(tx("同一台电脑上的时间怎么分。只有屏幕时间采到的 \(screens) 天有数。",
                       size: 9.5, color: T.text3, lines: 2))
        return ("", rows)
    }
}

/// 非AI / 全部 两档共用的一句实话：前台账只有几天，窗口开大了会空。
private func screensNote(_ screens: Int, n: Int) -> String {
    if screens == 0 {
        return "还没有前台应用账 —— 需要把 MoshanNative.app 加进「完全磁盘访问」，"
            + "或等本机采样器攒几天。"
    }
    if screens < n {
        return "前台账只有 \(screens) 天（系统屏幕使用时间需要「完全磁盘访问」，"
            + "更早的用本机采样补不到）。单位是分钟，不是 token。"
    }
    return "每天在前台应用里待的分钟数。单位是分钟，跟 AI 那档的 token / 动作次数不可比。"
}

// MARK: - 两张「最容易被问」的图例
//
// 单独拎出来，是因为卡片和自测（`MOSHAN_HOSTPAGE=1` 会把这两段画成 PNG 验排版）
// 要共用同一份文案 —— 两处各写一份，改了一处忘了另一处就会说两套话。

func hostStratLegend(_ spaces: [String], palette: [NSColor]) -> MLegend {
    MLegend("知识地层", [
        "一条 = 一周。每一周横着切成一格一格，一格是一摊工作，格子的宽度 = 那一周它占的份量。",
        "份量按 √ 归一。直接用百分比的话，小的一份会被大的一份压成一条看不见的线；"
        + "开方之后 1% 和 9% 还能看出差别 —— 这是这张图唯一一个不直观的地方。",
        "三个口径看的是三种账，单位不同，别横向比：",
        "· AI = 周 × WorkBuddy 空间，单位 token（模型算力花在哪个项目上）；",
        "· 非AI = 周 × 前台应用，单位分钟（我在哪个应用里坐着，已经剔掉 AI 应用）；",
        "· 全部 = 周 × 「AI 活跃分钟 + 本地应用分钟」，回答一整周的时间怎么分。",
        "同一个颜色连续贯穿好几周 = 那阵子一直泡在同一件事里；哪天换了方向，颜色立刻变。",
    ], swatches: spaces.prefix(4).map {
        ($0, palette[max(0, spaces.firstIndex(of: $0) ?? 0) % max(1, palette.count)])
    })
}

var hostIndexLegend: MLegend {
    MLegend("知识指数", [
        "一天一根堆叠柱。三个口径，用三把不同的尺子：",
        "· AI（默认）= 那天我做了多少个「动作」，四段：问（我敲的每一轮）/ 写（真落文件）"
        + "/ 读（翻文件查网页）/ 跑（命令、子代理、技能）。",
        "· 非AI = 那天我在各个前台应用里待了多少分钟，按应用分色，前 4 个单独列。",
        "· 全部 = 把前台分钟分成「AI 应用」和「本地应用」两段 —— 回答「一整天坐在电脑前的时间怎么分」。",
        "AI 档的单位是动作次数（不是 token、也不是分钟）；非AI / 全部 档的单位是分钟。"
        + "token 那本账在「花费与用量」里，这里不重复画。",
        "非AI / 全部 两档要读系统「屏幕使用时间」，MoshanNative.app 没开「完全磁盘访问」时"
        + "只有本机采样器攒的几天。",
    ], swatches: [("问", T.warn.withAlphaComponent(0.72)), ("写", T.pri),
                  ("读", T.pri.withAlphaComponent(0.45)), ("跑", T.text3.withAlphaComponent(0.55))])
}
