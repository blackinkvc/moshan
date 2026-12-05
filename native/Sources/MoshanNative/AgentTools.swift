import AppKit

// MARK: - 折行胶囊

/// 一行放不下就折成两行（网页版的筛选条在 448 宽的卡里也是这么折的）。
///
/// 为什么不用 `pickRow`：它是纯横排 + 裁切，第 5 颗「手记」在 418 宽里会整颗不见 ——
/// 用户对着截图圈的就是这一排少了东西。这里按可用宽度自己折行，
/// 高度跟着行数走（`invalidateIntrinsicContentSize`），卡片正文再按它重排。
@MainActor
final class ChipFlow: NSView {
    private struct Item { let key: String; let view: NSView; let w: CGFloat }
    private var items: [Item] = []
    private var rows: [[Int]] = []
    var onPick: ((String) -> Void)?

    private let gap: CGFloat = 4
    private let chipH: CGFloat = 19

    init(_ list: [(String, String)], current: String, dots: [String: NSColor] = [:]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for it in list {
            let tone = dots[it.0] ?? T.accent
            let inner = chipView(it.1, tone: tone, on: it.0 == current)
            let box = TapChip()
            box.key = it.0
            box.onTap = { [weak self] k in self?.onPick?(k) }
            box.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(inner)
            inner.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                inner.topAnchor.constraint(equalTo: box.topAnchor),
                inner.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            ])
            addSubview(box)
            let w = ceil(inner.fittingSize.width)
            items.append(Item(key: it.0, view: box, w: max(28, w)))
        }
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        let n = max(1, rows.count)
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: CGFloat(n) * chipH + CGFloat(n - 1) * gap)
    }

    override func layout() {
        super.layout()
        guard !items.isEmpty else { return }
        let avail = bounds.width
        var next: [[Int]] = []
        var cur: [Int] = []
        var x: CGFloat = 0
        for (i, it) in items.enumerated() {
            let need = (cur.isEmpty ? 0 : gap) + it.w
            if !cur.isEmpty && x + need > avail + 0.5 {
                next.append(cur)
                cur = []
                x = 0
            }
            x += (cur.isEmpty ? 0 : gap) + it.w
            cur.append(i)
        }
        if !cur.isEmpty { next.append(cur) }

        var y: CGFloat = 0
        for r in next {
            var cx: CGFloat = 0
            for i in r {
                items[i].view.frame = NSRect(x: cx, y: y, width: items[i].w, height: chipH)
                cx += items[i].w + gap
            }
            y += chipH + gap
        }
        if next != rows {
            rows = next
            invalidateIntrinsicContentSize()
        }
    }
}

/// 只接点击的小盒子（`chipView` 里的标签会吃掉 mouseDown）
@MainActor
final class TapChip: NSView {
    var key: String = ""
    var onTap: ((String) -> Void)?
    override func mouseDown(with e: NSEvent) { onTap?(key) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = convert(p, from: superview)
        return bounds.contains(q) ? self : nil
    }
}

// MARK: - 图标分段（视图切换）

/// 网页版 `.wl-view` 那排分段：图标 + 文字。2026-12-05 起原生也带文字了
/// —— 只有图标时，「合表」「任务清单」这种没人认得出来（用户圈的就是这一排）。
/// 宽卡上五个词都排得下；窄卡上靠 `labels: false` 退回纯图标（悬停有 tooltip）。
@MainActor
final class IconSeg: NSView {
    private var current: String
    private let items: [(String, String, String, String)]   // key / symbol / 文字 / tooltip
    private let labels: Bool
    private var width: CGFloat = 0
    var onPick: ((String) -> Void)?

    init(_ items: [(String, String, String, String)], current: String, labels: Bool = true) {
        self.items = items
        self.current = current
        self.labels = labels
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = T.card2.cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        layer?.borderColor = T.line.cgColor

        let font = T.font(9.5, .medium)
        var segs: [NSView] = []
        var total: CGFloat = 4
        for it in items {
            let on = it.0 == current
            let seg = TapChip()
            seg.key = it.0
            seg.onTap = { [weak self] k in self?.onPick?(k) }
            seg.toolTip = it.3
            seg.wantsLayer = true
            if on {
                seg.layer?.backgroundColor = T.accent.withAlphaComponent(0.14).cgColor
                seg.layer?.cornerRadius = 4.5
            }
            seg.translatesAutoresizingMaskIntoConstraints = false
            let img = NSImageView()
            img.image = NSImage(systemSymbolName: it.1, accessibilityDescription: it.3)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
            img.contentTintColor = on ? T.accent : T.text3
            img.translatesAutoresizingMaskIntoConstraints = false
            seg.addSubview(img)

            var cons: [NSLayoutConstraint] = [
                img.centerYAnchor.constraint(equalTo: seg.centerYAnchor),
                img.widthAnchor.constraint(equalToConstant: 11),
                img.heightAnchor.constraint(equalToConstant: 11),
                seg.heightAnchor.constraint(equalToConstant: 18),
            ]
            let w: CGFloat
            if labels {
                let l = tx(it.2, size: 9.5, weight: .medium, color: on ? T.accent : T.text2)
                l.font = font
                l.translatesAutoresizingMaskIntoConstraints = false
                seg.addSubview(l)
                let tw = ceil((it.2 as NSString).size(withAttributes: [.font: font]).width)
                cons += [
                    img.leadingAnchor.constraint(equalTo: seg.leadingAnchor, constant: 6),
                    l.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 3),
                    l.trailingAnchor.constraint(equalTo: seg.trailingAnchor, constant: -6),
                    l.centerYAnchor.constraint(equalTo: seg.centerYAnchor),
                ]
                w = 6 + 11 + 3 + tw + 6
            } else {
                cons += [img.centerXAnchor.constraint(equalTo: seg.centerXAnchor)]
                w = 25
            }
            cons.append(seg.widthAnchor.constraint(equalToConstant: ceil(w)))
            NSLayoutConstraint.activate(cons)
            segs.append(seg)
            total += ceil(w) + 1
        }
        width = total
        let row = hstack(segs, spacing: 1)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            heightAnchor.constraint(equalToConstant: 22),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: width, height: 22)
    }
}

/// 一行两段：左边筛选胶囊（自己按宽度折行）、右边视图分段。
///
/// 为什么不用 `hstack`：ChipFlow 的宽度要「先知道可用宽度才能算折几行」，
/// 塞进 stack 里它拿到的是不断变化的剩余宽度，折行结果会抖（也会跟分段抢宽度）。
/// 这里用固定布局：右边按自身宽度靠右，剩下的全给左边。
@MainActor
final class SplitBar: NSView {
    private let left: NSView
    private let right: NSView
    private let gap: CGFloat = 10

    init(left: NSView, right: NSView) {
        self.left = left
        self.right = right
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        left.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        addSubview(left)
        addSubview(right)
        // 这一条是硬需求：胶囊折行后高度会变，但绝不能被正文挤扁 ——
        // 被挤扁时胶囊只剩上半截（用户看到的「上圆下平」就是这么来的）。
        setContentCompressionResistancePriority(.init(800), for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override var isFlipped: Bool { true }
    private var lastH: CGFloat = 0
    override var intrinsicContentSize: NSSize {
        let h = max(left.intrinsicContentSize.height, right.intrinsicContentSize.height)
        return NSSize(width: NSView.noIntrinsicMetric, height: max(h, 22))
    }
    override func layout() {
        super.layout()
        let rw = min(max(0, right.intrinsicContentSize.width), bounds.width)
        let rh = max(22, right.intrinsicContentSize.height)
        right.frame = NSRect(x: bounds.width - rw, y: 0, width: rw, height: rh)
        let lw = max(40, bounds.width - rw - gap)
        left.frame = NSRect(x: 0, y: 0, width: lw, height: left.intrinsicContentSize.height)
        let h = max(left.intrinsicContentSize.height, rh)
        if abs(h - lastH) > 0.5 {
            lastH = h
            invalidateIntrinsicContentSize()
        }
    }
}

// MARK: - 文字按钮（底栏那两颗）

@MainActor
func linkButton(_ title: String, color: NSColor = T.accent,
                size: CGFloat = 10.5, pill: Bool = true,
                onTap: @escaping () -> Void) -> NSView {
    let l = tx(title, size: size, weight: .medium, color: color)
    let box = TapChip()
    box.onTap = { _ in onTap() }
    box.toolTip = title
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(l)
    l.translatesAutoresizingMaskIntoConstraints = false
    // 强调色默认是石墨灰，纯文字放在正文里像一句说明，点不到的样子。
    // 给一层浅底 + 圆角，读起来才是「按钮」（pill: false 的纯文字链接仍可用）。
    let padH: CGFloat = pill ? 7 : 0
    if pill {
        box.wantsLayer = true
        box.layer?.backgroundColor = color.withAlphaComponent(0.10).cgColor
        box.layer?.cornerRadius = 6
        box.heightAnchor.constraint(equalToConstant: 20).isActive = true
    }
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: padH),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -padH),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        l.topAnchor.constraint(greaterThanOrEqualTo: box.topAnchor),
        l.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor),
    ])
    return box
}

/// 卡头那颗小按钮（配置面 / 导入数据）：图标 + 字，浅底细边。
@MainActor
func headButton(_ title: String, symbol: String, onTap: @escaping () -> Void) -> NSView {
    let box = TapChip()
    box.onTap = { _ in onTap() }
    box.toolTip = title
    box.wantsLayer = true
    box.layer?.backgroundColor = T.card2.cgColor
    box.layer?.cornerRadius = 6
    box.layer?.borderWidth = 0.5
    box.layer?.borderColor = T.line.cgColor
    box.translatesAutoresizingMaskIntoConstraints = false

    let img = NSImageView()
    img.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
    img.contentTintColor = T.text2
    img.translatesAutoresizingMaskIntoConstraints = false
    let l = tx(title, size: 9.5, weight: .medium, color: T.text2)
    box.addSubview(img)
    box.addSubview(l)
    NSLayoutConstraint.activate([
        box.heightAnchor.constraint(equalToConstant: 19),
        img.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
        img.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        l.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 3),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}

// MARK: - 面板

/// 「配置面 / 导入数据 / 连接 Agent / 全部流水」四件事共用一个窗口。
///
/// 网页版这四件都是浮层，原生原来一件都没有 —— 卡头只能干看着两行数字。
/// 合在一扇窗里而不是四个：都是「点一下看一眼」的动作，来回切不该开四扇。
@MainActor
final class AgentToolsWindow: NSObject, NSWindowDelegate {

    enum Pane: String, CaseIterable {
        case config, imp, connect, log

        var label: String {
            switch self {
            case .config:  return "配置面"
            case .imp:     return "导入数据"
            case .connect: return "连接 Agent"
            case .log:     return "全部流水"
            }
        }
        var sub: String {
            switch self {
            case .config:  return "各家的分组 / 任务 / 插件 / Skill / MCP 一眼看完"
            case .imp:     return "从本机其它 AI 客户端导入历史账"
            case .connect: return "装一份说明书进它的技能目录，它下次就知道中台是什么、数据在哪"
            case .log:     return "本机会话流水，按开始时间倒序"
            }
        }
    }

    static let shared = AgentToolsWindow()

    private var win: NSWindow?
    private var pane: Pane = .config
    private let api = HubAPI(cfg: .load())

    // 各档自己的小状态（切档不重拉：同一扇窗里来回看）
    private var cfgData: [String: Any] = [:]
    private var cfgAgent = ""
    private var cfgFacet = "groups"
    private var impData: [String: Any] = [:]
    private var impPick: Set<String> = []
    private var impMsg = ""
    private var linkData: [String: Any] = [:]
    private var linkMsg = ""
    private var logRows: [DashWorklog.Host] = []
    private var err = ""
    private var loading = false

    var debugWindow: NSWindow? { win }

    private let W: CGFloat = 880
    private let H: CGFloat = 660

    func show(_ p: Pane) {
        pane = p
        if let w = win {
            w.makeKeyAndOrderFront(nil)
            reload()
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                         // 不开放缩放：可缩放时 AppKit 会按内容的 fitting 宽反推，
                         // 一路缩到「最宽那一行」的宽度（connect 实测 880 → 651 → 356），
                         // 加 minSize / contentMinSize / 约束都拦不住。这几扇窗是「看一眼」的，
                         // 定死 880×660 更省事。
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Agent 监控 · \(p.label)"
        w.minSize = NSSize(width: 720, height: 440)
        // contentMinSize 是给「内容反推窗口」那条路用的：minSize 管不住它
        // （connect 档实测被缩到 356，minSize 660 形同虚设）
        w.contentMinSize = NSSize(width: 720, height: 440)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.backgroundColor = T.page
        // 显式给一个「按 frame 走」的内容视图。
        // 用窗口默认那个 contentView 时，子视图的约束会参与窗口尺寸反推 ——
        // 同一条命令三档内容各自缩成 880 / 790 / 580，档位栏跟着被挤没了。
        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        root.autoresizingMask = [.width, .height]
        w.contentView = root
        win = w
        w.center()
        w.setContentSize(NSSize(width: W, height: H))
        w.makeKeyAndOrderFront(nil)
        render()
        reload()
    }

    func windowWillClose(_ n: Notification) { win = nil }

    // MARK: 取数

    private func reload() {
        guard let w = win else { return }
        w.title = "Agent 监控 · \(pane.label)"
        err = ""
        loading = true
        render()
        switch pane {
        case .config:
            guard cfgData.isEmpty else { loading = false; render(); return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    let d = try await self.api.data("/api/agent/config/scan")
                    self.cfgData = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                    if self.cfgAgent.isEmpty {
                        let installed = cjA(self.cfgData["agents"]).filter {
                            ($0["installed"] as? Bool) ?? false
                        }
                        self.cfgAgent = cjS(installed.first ?? [:], "id")
                    }
                } catch { self.err = "读不到配置面：\(error.localizedDescription)" }
                self.loading = false
                self.render()
            }
        case .imp:
            Task { [weak self] in
                guard let self else { return }
                do {
                    let d = try await self.api.data("/api/agent/import/detect")
                    self.impData = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                    // 默认勾上「装了并且解析得了」的那几个（网页版也是默认全勾）
                    if self.impPick.isEmpty {
                        for a in cjA(self.impData["agents"])
                        where ((a["installed"] as? Bool) ?? false) && ((a["parsable"] as? Bool) ?? false) {
                            self.impPick.insert(cjS(a, "id"))
                        }
                    }
                } catch { self.err = "识别失败：\(error.localizedDescription)" }
                self.loading = false
                self.render()
            }
        case .connect:
            Task { [weak self] in
                guard let self else { return }
                do {
                    let d = try await self.api.data("/api/agent/link/scan")
                    self.linkData = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                } catch { self.err = "探测失败：\(error.localizedDescription)" }
                self.loading = false
                self.render()
            }
        case .log:
            Task { [weak self] in
                guard let self else { return }
                do {
                    let snap = try await self.api.get("/api/dash", as: DashSnapshot.self)
                    self.logRows = snap.worklog?.host ?? []
                } catch { self.err = "读不到流水：\(error.localizedDescription)" }
                self.loading = false
                self.render()
            }
        }
    }

    // MARK: 骨架

    private func render() {
        guard let w = win, let root = w.contentView else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        root.wantsLayer = true
        root.layer?.backgroundColor = T.page.cgColor
        // 装内容的是这一层 page。窗口会按内容的 fitting 宽自己缩 ——
        // connect 那档最宽一行只有 356，整扇窗就一路缩到 356（实测 880 → 651 → 356），
        // 档位栏跟着被挤没；minSize / contentMinSize / >= 约束都拦不住。
        // 所以这里给死尺寸：page 等于 W×H，窗口就老实停在这个大小（窗口本身也不可缩放）。
        let page = NSView()
        page.translatesAutoresizingMaskIntoConstraints = false
        page.wantsLayer = true
        root.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            page.topAnchor.constraint(equalTo: root.topAnchor),
            page.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            page.widthAnchor.constraint(equalToConstant: W),
            page.heightAnchor.constraint(equalToConstant: H),
        ])

        let headTitle = tx("Agent 监控 · \(pane.label)", size: 16, weight: .semibold)
        let headSub = tx(pane.sub, size: 11, color: T.text3, lines: 1)
        let head = vstack([headTitle, headSub], spacing: 3)
        // 窗口窄的时候宁可副标被截，也不能把右上那排档位挤成几个空白圆角
        head.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var tabs: [NSView] = []
        for p in Pane.allCases {
            let on = p == pane
            let b = TapChip()
            b.onTap = { [weak self] _ in self?.switchTo(p) }
            b.wantsLayer = true
            b.layer?.cornerRadius = 7
            b.layer?.backgroundColor = (on ? T.accent.withAlphaComponent(0.14) : T.card2).cgColor
            let l = tx(p.label, size: 10.5, weight: on ? .semibold : .regular,
                       color: on ? T.accent : T.text2)
            l.setContentCompressionResistancePriority(.required, for: .horizontal)
            l.setContentHuggingPriority(.required, for: .horizontal)
            l.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(l)
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 9),
                l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -9),
                l.centerYAnchor.constraint(equalTo: b.centerYAnchor),
                b.heightAnchor.constraint(equalToConstant: 24),
            ])
            tabs.append(b)
        }
        let tabRow = hstack(tabs, spacing: 4)
        tabRow.setContentCompressionResistancePriority(.required, for: .horizontal)
        let top = hstack([head, spacer(), tabRow], spacing: 12)
        top.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(top)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        page.addSubview(scroll)

        let body = VStackFill([], spacing: 10)
        body.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(body)

        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 22),
            top.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -22),
            top.topAnchor.constraint(equalTo: page.topAnchor, constant: 20),

            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -22),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -18),

            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            body.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            body.topAnchor.constraint(equalTo: doc.topAnchor),
            body.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -10),
        ])

        for v in paneViews() { body.addArrangedSubview(v) }

    }

    private func switchTo(_ p: Pane) {
        guard p != pane else { return }
        pane = p
        err = ""
        if !hasData(p) { reload() } else { render() }
    }

    private func hasData(_ p: Pane) -> Bool {
        switch p {
        case .config:  return !cfgData.isEmpty
        case .imp:     return !impData.isEmpty
        case .connect: return !linkData.isEmpty
        case .log:     return !logRows.isEmpty
        }
    }

    // MARK: 三档内容

    private func paneViews() -> [NSView] {
        if !err.isEmpty {
            return [tx(err, size: 11.5, color: T.bad, lines: 3),
                    linkButton("重试") { [weak self] in self?.reload() }]
        }
        if loading && !hasData(pane) {
            return [tx("读取中…", size: 11.5, color: T.text3)]
        }
        switch pane {
        case .config:  return configViews()
        case .imp:     return impViews()
        case .connect: return connectViews()
        case .log:     return logViews()
        }
    }

    // MARK: 配置面

    private static let facets: [(String, String)] =
        [("groups", "分组"), ("tasks", "任务"), ("plugins", "插件"),
         ("skills", "Skill"), ("mcp", "MCP")]

    private func configViews() -> [NSView] {
        let agents = cjA(cfgData["agents"]).filter { ($0["installed"] as? Bool) ?? false }
        guard !agents.isEmpty else {
            return [tx("这台机器上一家 AI 客户端都没找到", size: 11.5, color: T.text3)]
        }
        var out: [NSView] = []

        // ① 哪一家
        var agentChips: [(String, String)] = []
        var agentDots: [String: NSColor] = [:]
        for a in agents {
            let id = cjS(a, "id")
            let nm = cjS(a, "name", id)
            let g = Int(cjN(cjD(a["counts"]), "groups"))
            agentChips.append((id, g > 0 ? "\(nm) \(g) 组" : nm))
            agentDots[id] = Who.color(nm)
        }
        let flow = ChipFlow(agentChips, current: cfgAgent, dots: agentDots)
        flow.onPick = { [weak self] k in
            self?.cfgAgent = k
            self?.render()
        }
        out.append(flow)

        let cur = agents.first { cjS($0, "id") == cfgAgent } ?? agents[0]
        let counts = cjD(cur["counts"])

        // ② 哪一面
        let facetChips = Self.facets.map { f -> (String, String) in
            let n = Int(cjN(counts, f.0))
            return (f.0, n > 0 ? "\(f.1) \(n)" : f.1)
        }
        let fc = ChipFlow(facetChips, current: cfgFacet)
        fc.onPick = { [weak self] k in
            self?.cfgFacet = k
            self?.render()
        }
        out.append(fc)

        // ③ 这一面的一条条
        let label = Self.facets.first { $0.0 == cfgFacet }?.1 ?? cfgFacet
        var rows: [[String: Any]] = []
        var headNote = ""
        if cfgFacet == "tasks" {
            let t = cjD(cur["tasks"])
            rows = cjA(t["items"])
            let by = cjD(t["by_status"])
            let parts = by.keys.sorted { cjN(by, $0) > cjN(by, $1) }
                .map { "\($0) \(Int(cjN(by, $0)))" }
            headNote = "\(parts.joined(separator: " · "))"
        } else {
            rows = cjA(cur[cfgFacet])
        }
        out.append(groupHead("\(label) · \(rows.count) 条", headNote))
        if rows.isEmpty {
            out.append(tx("这一面没有内容（\(cjS(cur, "name")) 没报上来）", size: 11, color: T.text3))
            return out
        }
        for r in rows.prefix(300) {
            out.append(configRow(r))
        }
        if rows.count > 300 {
            out.append(tx("只列前 300 条，共 \(rows.count) 条", size: 10, color: T.text3))
        }
        return out
    }

    /// 五个面字段不一样，统一收成「标题 / 副标 / 右列」三块。
    private func configRow(_ r: [String: Any]) -> NSView {
        let name = cjS(r, "name", cjS(r, "label", "—"))
        var sub = ""
        var right = ""
        switch cfgFacet {
        case "groups":
            sub = cjS(r, "path")
            let n = Int(cjN(r, "count"))
            right = n > 0 ? "\(n) 次" : ""
            let last = cjS(r, "last")
            if !last.isEmpty { right += (right.isEmpty ? "" : " · ") + last }
        case "tasks":
            sub = cjS(r, "group")
            if sub.isEmpty { sub = cjS(r, "note") }
            right = cjS(r, "status").replacingOccurrences(of: "in_progress", with: "进行中")
                .replacingOccurrences(of: "pending", with: "待办")
                .replacingOccurrences(of: "completed", with: "完成")
        case "plugins":
            let market = cjS(r, "market")
            let ver = cjS(r, "ver")
            sub = [market, ver].filter { !$0.isEmpty }.joined(separator: " · ")
            let on = (r["on"] as? Bool) ?? true
            right = on ? "开着" : "关着"
            if let d = r["desc"] as? String, !d.isEmpty, sub.isEmpty { sub = d }
        case "skills":
            sub = cjS(r, "desc")
            right = cjS(r, "src")
        default:   // mcp
            let kind = cjS(r, "kind")
            let tools = Int(cjN(r, "tools"))
            sub = cjS(r, "target")
            right = kind + (tools > 0 ? " · \(tools) 个工具" : "")
        }
        let title = tx(name, size: 11.5, color: T.text2, lines: 1, mono: true)
        let subL = tx(sub, size: 9.5, color: T.text3, lines: 1)
        let rightL = tx(right, size: 9.5, color: T.text3, mono: true)
        rightL.setContentHuggingPriority(.required, for: .horizontal)
        let row = hstack([vstack([title, subL], spacing: 1), spacer(), rightL], spacing: 10)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        return row
    }

    // MARK: 导入数据

    private func impViews() -> [NSView] {
        let agents = cjA(impData["agents"])
        guard !agents.isEmpty else {
            return [tx("没识别到可导入的客户端", size: 11.5, color: T.text3)]
        }
        var out: [NSView] = []
        let installed = agents.filter { ($0["installed"] as? Bool) ?? false }
        out.append(groupHead("这台机器", "\(installed.count) 家装了 · 勾了 \(impPick.count) 家"))

        // 动作行放最上面：客户端一多，页尾那颗按钮要滚到底才看得见（实测 10 家就滚没了）
        let go = linkButton(impPick.isEmpty ? "没有勾选的客户端"
                                            : "导入选中的 \(impPick.count) 家") { [weak self] in
            self?.runImport()
        }
        go.alphaValue = impPick.isEmpty ? 0.45 : 1
        let foot = hstack([go, spacer(),
                           tx(impMsg, size: 10, color: impMsg.isEmpty ? T.text3 : T.text2, lines: 2)],
                          spacing: 10)
        out.append(foot)
        out.append(hairline())

        for a in agents {
            let id = cjS(a, "id")
            let on = (a["installed"] as? Bool) ?? false
            let parsable = (a["parsable"] as? Bool) ?? true
            let box = NSButton(checkboxWithTitle: "", target: self,
                               action: #selector(toggleImp(_:)))
            box.state = impPick.contains(id) ? .on : .off
            box.isEnabled = on && parsable
            box.identifier = NSUserInterfaceItemIdentifier(id)
            box.translatesAutoresizingMaskIntoConstraints = false

            let name = cjS(a, "name", id)
            var bits: [String] = []
            if !on { bits.append("这台没装") }
            if on && !parsable { bits.append("读不了") }
            let size = cjS(a, "size")
            if !size.isEmpty { bits.append(size) }
            let files = Int(cjN(a, "files"))
            if files > 0 { bits.append("\(files) 个文件") }
            let last = cjS(a, "last")
            if !last.isEmpty { bits.append("最近 \(last)") }

            let t = tx(name, size: 11.5, weight: .medium,
                       color: on ? T.text : T.text3)
            let sub = tx([bits.joined(separator: " · "), cjS(a, "note")]
                            .filter { !$0.isEmpty }.joined(separator: " — "),
                         size: 9.5, color: T.text3, lines: 2)
            let path = tx(cjS(a, "path"), size: 9, color: T.text3, lines: 1, mono: true)
            let stack = vstack([hstack([t], spacing: 6), sub, path], spacing: 1)
            stack.alphaValue = on ? 1 : 0.6
            let row = hstack([box, stack], spacing: 9)
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            out.append(row)
        }
        return out
    }

    @objc private func toggleImp(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if sender.state == .on { impPick.insert(id) } else { impPick.remove(id) }
        render()
    }

    private func runImport() {
        guard !impPick.isEmpty, !loading else { return }
        let names = Array(impPick)
        loading = true
        impMsg = "正在导入 \(names.count) 家…"
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                let d = try await self.api.post("/api/agent/import",
                                                json: ["sources": names], timeout: 180)
                let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                let written = cjN(o, "written")
                let rows = cjN(o, "rows")
                var msg = "导入完成"
                if written > 0 { msg += " · 写了 \(Int(written)) 条" }
                else if rows > 0 { msg += " · 读到 \(Int(rows)) 行" }
                self.impMsg = msg
            } catch {
                self.impMsg = "导入失败：\(error.localizedDescription)"
            }
            self.loading = false
            self.render()
        }
    }

    // MARK: 连接 Agent

    private func connectViews() -> [NSView] {
        let agents = cjA(linkData["agents"])
        guard !agents.isEmpty else {
            return [tx("没探测到任何客户端", size: 11.5, color: T.text3)]
        }
        var out: [NSView] = []
        out.append(tx("装说明书是一次性动作；装完点「导入它」把它的历史账并进来。"
                      + "只读本机明文数据，对话正文在加密库里，不碰。",
                      size: 10.5, color: T.text3, lines: 2))
        for a in agents {
            let id = cjS(a, "id")
            let name = cjS(a, "name", id)
            let found = (a["found"] as? Bool) ?? false
            let sk = cjD(a["skill"])
            let installed = (sk["installed"] as? Bool) ?? false

            var tags: [NSView] = []
            tags.append(tagPill(found ? "发现了" : "这台没装", tone: found ? T.ok : T.text3))
            tags.append(tagPill(installed ? "说明书已装" : "说明书未装",
                                tone: installed ? T.ok : T.warn))
            if let rep = cjD(a["report"])["at"] as? String, !rep.isEmpty {
                tags.append(tagPill("回报 \(rep.prefix(10))", tone: T.text3))
            }

            var acts: [NSView] = []
            if found {
                if !installed {
                    acts.append(linkButton("装说明书", size: 10) { [weak self] in
                        self?.link(action: "install", id: id)
                    })
                } else {
                    acts.append(linkButton("重装说明书", color: T.text3, size: 10) { [weak self] in
                        self?.link(action: "install", id: id)
                    })
                }
                acts.append(linkButton("导入它", size: 10) { [weak self] in
                    self?.link(action: "import", id: id)
                })
            }
            let nameL = tx(name, size: 11.5, weight: .medium, color: found ? T.text : T.text3)
            nameL.setContentCompressionResistancePriority(.required, for: .horizontal)
            nameL.setContentHuggingPriority(.required, for: .horizontal)
            let line = hstack([nameL] + tags + [spacer()] + acts, spacing: 6)
            let note = tx(cjS(a, "note"), size: 9.5, color: T.text3, lines: 2)
            let path = tx(installed ? cjS(sk, "path") : "说明书要装到 \(cjS(sk, "path"))",
                          size: 9, color: T.text3, lines: 1, mono: true)
            var items = [line, note, path]
            if let evi = a["evidence"] as? [[String: Any]], !evi.isEmpty {
                let ev = evi.prefix(3).map { cjS($0, "label") }.filter { !$0.isEmpty }
                if !ev.isEmpty {
                    items.append(tx(ev.joined(separator: " · "), size: 9, color: T.text3, lines: 1))
                }
            }
            let card = VStackFill(items, spacing: 2)
            card.wantsLayer = true
            card.layer?.backgroundColor = T.card2.cgColor
            card.layer?.cornerRadius = 9
            card.edgeInsets = NSEdgeInsets(top: 9, left: 11, bottom: 9, right: 11)
            out.append(card)
        }
        if !linkMsg.isEmpty {
            out.append(tx(linkMsg, size: 10, color: T.text2, lines: 2))
        }
        return out
    }

    private func tagPill(_ s: String, tone: NSColor) -> NSView {
        let l = tx(s, size: 9, weight: .medium, color: tone)
        let b = NSView()
        b.wantsLayer = true
        b.layer?.backgroundColor = tone.withAlphaComponent(0.12).cgColor
        b.layer?.cornerRadius = 4
        b.translatesAutoresizingMaskIntoConstraints = false
        l.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 5),
            l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -5),
            l.centerYAnchor.constraint(equalTo: b.centerYAnchor),
            b.heightAnchor.constraint(equalToConstant: 15),
        ])
        return b
    }

    private func link(action: String, id: String) {
        guard !loading else { return }
        loading = true
        linkMsg = (action == "install" ? "正在装说明书…" : "正在导入 \(id)…")
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                let d = try await self.api.post("/api/agent/link/\(action)",
                                                json: ["id": id], timeout: 180)
                let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                if (o["ok"] as? Bool) == false {
                    self.linkMsg = cjS(o, "error", "失败")
                } else if action == "install" {
                    self.linkMsg = "说明书已装到 \(cjS(o, "path", id))"
                } else {
                    self.linkMsg = "已导入 \(cjS(o, "name", id))"
                }
                let fresh = try await self.api.data("/api/agent/link/scan")
                self.linkData = (try? JSONSerialization.jsonObject(with: fresh)) as? [String: Any] ?? [:]
            } catch {
                self.linkMsg = "失败：\(error.localizedDescription)"
            }
            self.loading = false
            self.render()
        }
    }

    // MARK: 全部流水

    private func logViews() -> [NSView] {
        guard !logRows.isEmpty else {
            return [tx("这两天电脑上没别的活", size: 11.5, color: T.text3)]
        }
        let sorted = logRows.sorted { a, b in
            let ra = a.status == "run", rb = b.status == "run"
            if ra != rb { return ra }
            return (a.start ?? "") > (b.start ?? "")
        }
        let nRun = logRows.filter { $0.status == "run" }.count
        var out: [NSView] = []
        out.append(groupHead("会话流水", "\(logRows.count) 条" + (nRun > 0 ? " · \(nRun) 个在跑" : "")))

        let table = AgentLogView()
        table.rowH = 40
        table.rows = sorted.map { h in
            var sub: [String] = []
            if let det = h.detail, !det.isEmpty, det != h.task { sub.append(det) }
            let tok = h.tokens?.total ?? 0
            if tok > 0 { sub.append(mNum(tok) + " token") }
            let who = h.client ?? ""
            var modelName = ""
            if let md = (h.sources ?? []).first(where: { $0.kind == "ai" })?.name, !md.isEmpty {
                modelName = md
            }
            return AgentLogView.Row(time: self.clock(h.start), dur: self.dur(h),
                                    tone: self.statusTone(h.status),
                                    badge: self.statusBadge(h.status),
                                    title: h.task ?? h.detail ?? "—",
                                    sub: sub.joined(separator: " · "),
                                    who: who,
                                    whoTint: who.isEmpty ? nil : Who.color(who),
                                    whoBadge: who.isEmpty ? "" : Who.initials(who),
                                    model: Who.shortModel(modelName),
                                    modelTint: modelName.isEmpty ? nil : Who.color(modelName))
        }
        table.translatesAutoresizingMaskIntoConstraints = false
        out.append(table)
        return out
    }

    private func clock(_ s: String?) -> String {
        guard let s, s.count >= 16 else { return "—" }
        return String(s.dropFirst(11).prefix(5))
    }
    private func dur(_ h: DashWorklog.Host) -> String {
        if h.status == "run", let t0 = h.t0, t0 > 0 {
            return mDur(max(0, Date().timeIntervalSince1970 - t0 / 1000))
        }
        return mDur(h.secs ?? 0)
    }
    private func statusTone(_ s: String?) -> NSColor? {
        switch s {
        case "run":  return T.ok
        case "fail": return T.bad
        case "warn": return T.warn
        case "skip": return T.text3
        default:     return nil
        }
    }
    private func statusBadge(_ s: String?) -> String {
        switch s {
        case "run":  return "进行中"
        case "fail": return "失败"
        case "warn": return "注意"
        case "skip": return "跳过"
        default:     return ""
        }
    }
}
