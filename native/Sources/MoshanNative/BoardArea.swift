import AppKit

/// 主区：两行顶栏（问候/进度/日期/状态/按钮 + KPI/服务在线）+ 卡片网格。
///
/// 骨架照旧版网页来：第一行是标题与全局状态，第二行是今天要看的四个数。
/// 之前压成一行，一屏七件东西挤在一起，谁都不突出 —— 恢复两行之后层次立刻回来。
/// 颜色与字号用手上这套（比网页版更收敛），只借它的**结构**。
@MainActor
final class BoardArea: NSView {

    var onAddCards: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onToggleRail: (() -> Void)?
    var onOpenWeb: (() -> Void)?
    var onSettings: (() -> Void)?
    var needsRender: (() -> Void)?

    // 第一行
    private let greet = tx("", size: 20, weight: .semibold)
    private let subLine = tx("", size: 11, color: T.text3)
    private let dayPct = tx("", size: 10.5, color: T.text3, mono: true)
    private let dayBar = BarView(value: 0)
    private let dateLabel = tx("", size: 11.5, color: T.text2, mono: true)
    private let statusDot = DotView(on: false)
    private let statusLabel = tx("", size: 11.5, color: T.text2)

    // 第二行
    private var kpiValues: [NSTextField] = []
    private let svcDot = DotView(on: true)
    private let svcLabel = tx("", size: 11.5, color: T.text2)

    /// 顶栏里可牺牲的几块：窗口窄的时候先收起它们，别把按钮挤出窗口外
    private var dayBox: NSView!
    private var dateBox: NSView!
    private var statusBox: NSView!

    private let scroll = NSScrollView()
    private let content = NSStackView()
    private var lastClipWidth: CGFloat = 0
    private var lastCols = 0
    private var cardMenuActions: [MenuAction] = []
    /// 顶栏那颗「卡片大小」：进/出调整模式时高亮它
    private var sizeTile: IconTile!
    /// 「调整大小」模式：所有卡片的手柄常显，拖着自由改
    private(set) var adjusting = false
    /// 当前这张板上的卡片外套，改档位时直接对它们做高度动画
    private var boxes: [String: CardBox] = [:]
    private var lastSignature = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = T.page.cgColor

        let add = IconTile("plus.rectangle.on.rectangle", tip: "往这块板加卡片") { [weak self] in
            self?.onAddCards?()
        }
        let rail = IconTile("sidebar.right", tip: "显示 / 收起右侧卡片栏") { [weak self] in
            self?.onToggleRail?()
        }
        let web = IconTile("safari", tip: "在浏览器打开网页版") { [weak self] in
            self?.onOpenWeb?()
        }
        // 「卡片大小」：进/出调整模式 —— 手柄常显，拖右下角自由改高，
        // 左右拖够就换「整行 / 一栏」。跟网页版编辑态是同一套手感，
        // 不是给你几个预设档挑一个。
        let size = IconTile("arrow.up.and.down.square", tip: "调整卡片大小（拖动卡片右下角）") { [weak self] in
            self?.toggleAdjust()
        }
        sizeTile = size
        let gear = IconTile("gearshape", tip: "设置") { [weak self] in
            self?.onSettings?()
        }
        let refresh = IconTile("arrow.clockwise", tip: "刷新数据") { [weak self] in
            self?.onRefresh?()
        }

        // 今日已过：一根细条 + 百分比。旧版那行「23 小时 29 分 · 已过 2%」占了太多注意力，
        // 这里只留进度本身，字数减半。
        dayBar.translatesAutoresizingMaskIntoConstraints = false
        dayBar.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let day = hstack([dayBar, dayPct], spacing: 7)
        let date = datePill()
        let status = statusPill()
        dayBox = day
        dateBox = date
        statusBox = status

        let row1 = hstack([vstack([greet, subLine], spacing: 0),
                           spacer(),
                           day,
                           date,
                           status,
                           add, rail, web, size, gear, refresh], spacing: 9)
        row1.translatesAutoresizingMaskIntoConstraints = false

        let row2 = hstack([kpiPill(), spacer(), svcPill()], spacing: 9)
        row2.translatesAutoresizingMaskIntoConstraints = false

        let head = VStackFill([row1, row2], spacing: 11)
        head.translatesAutoresizingMaskIntoConstraints = false
        addSubview(head)

        let line = hairline(T.line)
        addSubview(line)

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = T.gap
        content.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 26, right: 18)
        content.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: topAnchor, constant: 12 + T.titlebar),
            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),

            line.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 12),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),

            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            content.topAnchor.constraint(equalTo: doc.topAnchor),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: doc.bottomAnchor)
        ])
    }

    // MARK: - 顶栏小件

    /// 白色胶囊：1px line 边、圆角 10、32px 高、极淡阴影 —— CSS `.pill` 那一套
    private func pill(_ inner: NSView) -> NSView {
        let p = PanelView()
        p.fill = T.cardBg
        p.border = T.line
        p.radius = T.radiusSm
        p.dropShadow = true
        p.translatesAutoresizingMaskIntoConstraints = false
        inner.translatesAutoresizingMaskIntoConstraints = false
        p.addSubview(inner)
        NSLayoutConstraint.activate([
            p.heightAnchor.constraint(equalToConstant: T.controlH),
            inner.leadingAnchor.constraint(equalTo: p.leadingAnchor, constant: 11),
            inner.trailingAnchor.constraint(equalTo: p.trailingAnchor, constant: -11),
            inner.centerYAnchor.constraint(equalTo: p.centerYAnchor)
        ])
        return p
    }

    private func datePill() -> NSView {
        pill(hstack([iconView("calendar", size: 11), dateLabel], spacing: 6))
    }

    private func statusPill() -> NSView {
        pill(hstack([statusDot, statusLabel], spacing: 6))
    }

    private func svcPill() -> NSView {
        pill(hstack([svcDot, svcLabel], spacing: 6))
    }

    private func kpiPill() -> NSView {
        var groups: [NSView] = []
        for (i, label) in ["待办", "行程", "流水", "入库"].enumerated() {
            if i > 0 { groups.append(vline()) }
            let v = tx("0", size: 12.5, weight: .semibold, mono: true)
            kpiValues.append(v)
            groups.append(hstack([v, tx(label, size: 11.5, color: T.text3)], spacing: 4))
        }
        return pill(hstack(groups, spacing: 11))
    }

    private func vline() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = T.lineSoft.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 14).isActive = true
        return v
    }

    // MARK: - 重建

    func render(hub: Hub, store: BoardStore) {
        greet.stringValue = Self.greeting()
        subLine.stringValue = "AI 项目 · 本机"
        dateLabel.stringValue = Self.dateFormatter.string(from: Date())
        statusDot.on = hub.status.isOnline
        statusLabel.stringValue = hub.status.text

        let secs = Date().timeIntervalSince(Calendar.current.startOfDay(for: Date()))
        let pct = min(1, max(0, secs / 86400))
        dayBar.value = pct
        dayPct.stringValue = "已过 \(Int(pct * 100))%"

        let numbers = ["\(hub.openTodos.count)",
                       "\(hub.events.filter { !$0.done }.count)",
                       "\(hub.flow?.counts?.items ?? 0)",
                       "\(hub.dash?.files?.inbox ?? 0)"]
        for (i, field) in kpiValues.enumerated() {
            field.stringValue = i < numbers.count ? numbers[i] : ""
        }

        let up = hub.servicesUp
        svcDot.on = up.up == up.total
        svcLabel.stringValue = up.total > 0 ? "\(up.up)/\(up.total) 服务在线" : "服务未知"
        svcLabel.textColor = up.total > 0 && up.up == up.total ? T.text2 : T.warn

        let origin = scroll.contentView.bounds.origin
        boxes.removeAll()
        for v in content.arrangedSubviews {
            content.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let cards = store.cards(of: store.active)
        if !hub.status.isOnline && hub.dash == nil {
            content.addArrangedSubview(notice("连不上中台", hub.status.text))
        } else if cards.isEmpty {
            content.addArrangedSubview(notice("「\(store.activeBoard.name)」还是空的",
                                              "点右上角那颗＋，或者从右侧卡片栏里挑一张加进来。"))
        } else {
            buildGrid(cards, hub: hub, store: store)
        }

        // 重建之后把滚动位置放回去，别让 60 秒一次的刷新把用户弹回顶上
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)

        // 只有「卡片的集合或尺寸变了」才淡入一次。
        // 每次数据刷新都淡入的话，60 秒一轮，整块板会周期性地闪一下 —— 很像卡了。
        let signature = cards.map { "\($0):\(store.geom($0, in: store.active).w)x\(Int(store.geom($0, in: store.active).h))" }
            .joined(separator: ",")
        if signature != lastSignature {
            lastSignature = signature
            content.animator().alphaValue = 0.5
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                content.animator().alphaValue = 1
            }
        }
    }

    /// 按列铺格子：`w=2` 独占一行，`w=1` 两张并排。列数只看宽度，
    /// 窄到放不下两栏就整体降成一栏（和网页版 breakpoint 一个意思）。
    private func buildGrid(_ cards: [String], hub: Hub, store: BoardStore) {
        let cols = bounds.width > 700 ? 2 : 1
        lastCols = cols
        let geoms = store.geoms(for: store.active)

        var rows: [[String]] = []
        var cur: [String] = []
        var used = 0
        for id in cards {
            let w = min(max(1, geoms[id]?.w ?? 1), cols)
            if used > 0 && used + w > cols {
                rows.append(cur); cur = []; used = 0
            }
            cur.append(id)
            used += w
            if used >= cols { rows.append(cur); cur = []; used = 0 }
        }
        if !cur.isEmpty { rows.append(cur) }

        for ids in rows {
            let row = hstack([], spacing: T.gap, align: .top)
            row.translatesAutoresizingMaskIntoConstraints = false
            content.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36).isActive = true

            for id in ids {
                let w = min(max(1, geoms[id]?.w ?? 1), cols)
                let box = makeBox(id: id, hub: hub, store: store, minH: geoms[id]?.h ?? 0)
                row.addArrangedSubview(box)
                box.translatesAutoresizingMaskIntoConstraints = false
                // 跨两列就是整宽；一栏就是一栏减去中间那道沟的一半
                let mult = CGFloat(w) / CGFloat(cols)
                let inset = -T.gap * CGFloat(cols - w) / CGFloat(cols)
                box.widthAnchor.constraint(equalTo: row.widthAnchor,
                                           multiplier: mult, constant: inset).isActive = true
                boxes[id] = box
            }
        }
    }

    private func makeBox(id: String, hub: Hub, store: BoardStore, minH: CGFloat) -> CardBox {
        let box = CardBox(card: makeCard(id: id, hub: hub), minHeight: minH)
        var dragDir: RZDir = .se
        let baseW = store.geom(id, in: store.active).w

        box.onResizeBegan = { [weak self] dir in
            dragDir = dir
            self?.showTip(0, minH > 0 ? minH : CardH.floor, from: dir, baseW: baseW)
        }
        box.onResizeMove = { [weak self] dw, h in
            self?.showTip(dw, h, from: dragDir, baseW: baseW)
        }
        box.onResizeEnd = { [weak self] h, dw in
            self?.hideTip()
            // notify: false —— 把手已经把卡片拉到这个高度了，不用再让整片重建一次
            store.setHeight(id, to: h, in: store.active)

            // 宽度：跟网页版编辑态同一套反解 —— 拖过半列就换宽度，不设阈值、
            // 不挑档位。dw 已经带好方向（左边缘往左拖是「变宽」）。
            guard let self, abs(dw) > 2 else { return }
            let board = store.active
            let g = store.geom(id, in: board)
            let w = self.targetCols(dw: dw, from: g.w)
            if w != g.w { store.setWidth(id, to: w, in: board) }   // 会触发重建
        }
        box.setAdjusting(adjusting)
        attachCardMenu(box, id: id, store: store)
        return box
    }

    /// 宽度一变（首次布局 / 拖窗口 / 开关右侧栏）就重排。
    /// 记住「上次宽度 + 上次列数」：只在跨过断点才整片重建，拖窗口时不抖。
    override func layout() {
        super.layout()
        let w = bounds.width
        guard w > 200 else { return }
        // 窄的时候按重要性依次收起：进度 → 日期 → 状态 → 副标题。
        // 顶栏的按钮永远留在窗口里（反例见「右边没了」那一轮：全被挤出可视区）。
        dayBox.isHidden = w < 700
        dateBox.isHidden = w < 780
        statusBox.isHidden = w < 600
        subLine.isHidden = w < 560

        let cols = w > 700 ? 2 : 1
        if abs(w - lastClipWidth) > 1 {
            lastClipWidth = w
            if cols != lastCols {
                lastCols = cols
                needsRender?()
            }
        }
    }

    // MARK: - 顶栏「卡片大小」

    /// 进/出调整模式 —— 就是网页版编辑态那一套：**八向把手**（四边四角）浮在卡片四周，
    /// 边只改一个方向、角同时改宽高，指针压上去才亮，拖的时候旁边那只眼睛不散。
    /// 不做「给你几个预设挑一个」，也不是「只有一个右下角角标」，那两版都试过、都不对。
    func toggleAdjust() {
        adjusting.toggle()
        for box in boxes.values { box.setAdjusting(adjusting) }
        sizeTile?.on = adjusting
        sizeTile?.toolTip = adjusting
            ? "退出调整（拖卡片四边四角改大小）"
            : "调整卡片大小（四边改高宽、四角同时改）"
        guard adjusting else { hideTip(); return }
        // 进模式时闪一下八个把手：平时它们是隐身的（照网页版，鼠标进卡片才浮出来），
        // 不闪这一下，只看按钮变色不一定明白现在能拖哪。
        for box in boxes.values { box.flashHandles() }
        toast("拖卡片四边四角改大小：边只改一个方向，角同时改宽高")
    }

    /// 自测用：每张卡的手柄可见度与位置
    func debugGripReport() -> String {
        boxes.map { id, box in
            let r = box.convert(box.bounds, to: nil)
            return "\(id) alpha=\(String(format: "%.2f", box.debugHandleAlpha)) box=\(Int(r.width))x\(Int(r.height)) winY=\(Int(r.minY))\n  \(box.debugRects)"
        }.joined(separator: "\n")
    }

    /// 自测用：把每张卡的八向把手都点亮（等于「鼠标正停在这张卡上」），
    /// 好让截图里能看见四边四角到底长什么样 —— 平时它们是隐身等悬停的
    func selfTestShowHandles() {
        for box in boxes.values { box.debugForceShow(true) }
    }

    /// 自测用：在板子中央弹一颗尺寸气泡，检查排版与避让
    func selfTestTip() {
        showTip(24, 340, from: .se, baseW: 1, at: NSPoint(x: bounds.midX - 60, y: bounds.midY))
    }

    // MARK: - 拖动中的尺寸气泡

    /// 跟指尖走的小气泡：`2 列 · 高 340`。网页版那个 `.rztip` 的原生版
    /// （深底、白字、tab 数字、贴边翻到左上）。
    private var tip: SizeTip?

    private func showTip(_ dw: CGFloat, _ h: CGFloat, from dir: RZDir, baseW: Int,
                         at point: NSPoint? = nil) {
        var text = ""
        if dir.changesWidth {
            text = "\(targetCols(dw: dw, from: baseW)) 列"
        }
        if dir.changesHeight {
            text += (text.isEmpty ? "" : " · ") + "高 \(Int(h.rounded()))"
        }
        guard !text.isEmpty else { return }

        let t: SizeTip
        if let old = tip { t = old } else {
            t = SizeTip()
            addSubview(t)
            tip = t
        }
        t.text = text
        // 指尖位置（窗口坐标）→ 本视图坐标；自测时直接给一个点
        let p = point ?? convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        t.place(near: p, in: bounds)
    }

    private func hideTip() { tip?.isHidden = true }

    /// 水平位移 → 目标列数。跟网页版 `onResize` 同一个反解：
    /// `round((当前宽 + dx + gap) / (列宽 + gap))`，夹在 1…cols 之间。
    private func targetCols(dw: CGFloat, from w: Int) -> Int {
        let cols = max(1, lastCols)
        let rowW = max(160, content.bounds.width - 36)
        let colW = (rowW - T.gap * CGFloat(cols - 1)) / CGFloat(cols)
        let step = colW + T.gap
        let curW = CGFloat(w) * colW + CGFloat(w - 1) * T.gap
        let target = Int(((curW + dw + T.gap) / step).rounded())
        return max(1, min(cols, target))
    }

    private func toast(_ text: String) {        let t = tx(text, size: 11.5, color: T.cardBg)
        let box = PanelView()
        box.fill = T.text
        box.border = nil
        box.radius = 9
        box.translatesAutoresizingMaskIntoConstraints = false
        t.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(t)
        NSLayoutConstraint.activate([
            t.topAnchor.constraint(equalTo: box.topAnchor, constant: 7),
            t.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -7),
            t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            t.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12)
        ])
        addSubview(box)
        NSLayoutConstraint.activate([
            box.centerXAnchor.constraint(equalTo: centerXAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22)
        ])
        box.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            box.animator().alphaValue = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                box.animator().alphaValue = 0
            }, completionHandler: { box.removeFromSuperview() })
        }
    }

    /// 卡片的右键菜单：挪位置 / 宽度 / 高度 / 拿掉
    private func attachCardMenu(_ box: CardBox, id: String, store: BoardStore) {
        let board = store.active
        let g = store.geom(id, in: board)

        let up = MenuAction { [weak store] in store?.move(id, by: -1, in: board) }
        let down = MenuAction { [weak store] in store?.move(id, by: 1, in: board) }
        let narrow = MenuAction { [weak store] in store?.setWidth(id, to: 1, in: board) }
        let wide = MenuAction { [weak store] in store?.setWidth(id, to: 2, in: board) }
        let hAuto = MenuAction { [weak self, weak store] in
            store?.setHeight(id, to: 0, in: board)
            self?.boxes[id]?.animate(toHeight: 0)
        }
        let hSmall = MenuAction { [weak self, weak store] in
            store?.setHeight(id, to: CardH.compact, in: board)
            self?.boxes[id]?.animate(toHeight: CardH.compact)
        }
        let hMid = MenuAction { [weak self, weak store] in
            store?.setHeight(id, to: CardH.normal, in: board)
            self?.boxes[id]?.animate(toHeight: CardH.normal)
        }
        let hTall = MenuAction { [weak self, weak store] in
            store?.setHeight(id, to: CardH.tall, in: board)
            self?.boxes[id]?.animate(toHeight: CardH.tall)
        }
        let del = MenuAction { [weak store] in store?.remove(id, from: board) }
        cardMenuActions += [up, down, narrow, wide, hAuto, hSmall, hMid, hTall, del]

        let menu = NSMenu()
        menu.addItem(menuItem("上移", up))
        menu.addItem(menuItem("下移", down))
        menu.addItem(.separator())

        menu.addItem(heading("宽度"))
        menu.addItem(menuItem("一栏", narrow, checked: g.w <= 1))
        menu.addItem(menuItem("整行", wide, checked: g.w >= 2))
        menu.addItem(.separator())

        menu.addItem(heading("高度"))
        menu.addItem(menuItem("跟着内容", hAuto, checked: g.h == 0))
        menu.addItem(menuItem("紧凑", hSmall, checked: abs(g.h - CardH.compact) < 1))
        menu.addItem(menuItem("标准", hMid, checked: abs(g.h - CardH.normal) < 1))
        menu.addItem(menuItem("加高", hTall, checked: abs(g.h - CardH.tall) < 1))
        menu.addItem(.separator())

        menu.addItem(menuItem("从这块板移除", del))
        box.menu = menu
        if cardMenuActions.count > 80 { cardMenuActions.removeFirst(40) }
    }

    private func menuItem(_ title: String, _ action: MenuAction, checked: Bool = false) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        i.target = action
        i.state = checked ? .on : .off
        return i
    }

    private func heading(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func notice(_ title: String, _ sub: String) -> NSView {
        let box = PanelView()
        box.fill = T.cardBg
        box.border = T.line
        box.radius = T.radius
        box.translatesAutoresizingMaskIntoConstraints = false
        let body = vstack([tx(title, size: 15, weight: .medium),
                           tx(sub, size: 12.5, color: T.text3, lines: 3)], spacing: 7)
        body.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: box.topAnchor, constant: 64),
            body.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -64),
            body.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            body.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 20)
        ])
        return box
    }

    private static func greeting() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "早上好"
        case 11..<13: return "中午好"
        case 13..<18: return "下午好"
        case 18..<23: return "晚上好"
        default: return "夜深了"
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()
}

/// 顶栏那种 32×32 的白底图标按钮（网页版 `.icon`）；悬停变主色 —— CSS `.icon:hover` 那一套。
@MainActor
final class IconTile: PanelView {
    private let action: () -> Void
    private var img: NSImageView!
    private var hovering = false
    /// 选中态（「调整大小」模式开着）：整颗按钮跟着点亮，一眼看出现在是拖动状态
    var on = false { didSet { restyle() } }

    init(_ symbol: String, tip: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        fill = T.cardBg
        border = T.line
        radius = T.radiusSm
        dropShadow = true
        toolTip = tip
        translatesAutoresizingMaskIntoConstraints = false
        let v = iconView(symbol, size: 13, color: T.text2)
        img = v
        addSubview(v)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: T.controlH),
            heightAnchor.constraint(equalToConstant: T.controlH),
            v.centerXAnchor.constraint(equalTo: centerXAnchor),
            v.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        let area = NSTrackingArea(rect: .zero,
                                  options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func mouseDown(with event: NSEvent) { action() }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        restyle()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        restyle()
    }

    private func restyle() {
        let lit = hovering || on
        fill = lit ? T.priSoft : T.cardBg
        border = lit ? T.priLine : T.line
        img.contentTintColor = on ? T.pri : T.text2
    }
}
