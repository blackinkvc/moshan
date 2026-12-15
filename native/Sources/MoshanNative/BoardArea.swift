import AppKit

/// 主区：两行顶栏（问候/进度/日期/状态/按钮 + KPI/服务在线）+ 卡片网格。
///
/// 骨架照旧版网页来：第一行是标题与全局状态，第二行是今天要看的四个数。
/// 之前压成一行，一屏七件东西挤在一起，谁都不突出 —— 恢复两行之后层次立刻回来。
/// 颜色与字号用手上这套（比网页版更收敛），只借它的**结构**。
@MainActor
final class BoardArea: NSView {

    var onAddCards: (() -> Void)?
    /// 加插件：装新插件 / 把收起的放回左栏。跟「加卡片」是两件事，别混。
    var onAddPlugin: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onToggleRail: (() -> Void)?
    var onSettings: (() -> Void)?
    /// 顶栏那颗月亮/太阳：在深浅之间来回切
    var onToggleDark: (() -> Void)?
    var needsRender: (() -> Void)?
    /// 右栏「本页卡片」单独重画一次（钉住状态变了，别为这个把整块板重建）
    var onRailRefresh: (() -> Void)?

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
    /// 顶栏两行与两颗按钮（插件页开着时要藏 / 改语义）
    private var row1View: NSView!
    private var row2View: NSView!
    private var addTile: IconTile?
    private var pluginTile: IconTile?
    /// 插件页模式：顶栏只留第一行（KPI 是工作台的账，不是这一页的）
    private(set) var pluginMode = false
    var onToggleAdjustPlugin: (() -> Void)?
    var onRefreshPlugin: (() -> Void)?

    private let scroll = NSScrollView()
    private let content = NSStackView()
    private var lastClipWidth: CGFloat = 0
    private var cardMenuActions: [MenuAction] = []
    /// 顶栏那颗「卡片大小」：进/出调整模式时高亮它
    private var sizeTile: IconTile!
    /// 顶栏那颗深浅切换（图标要跟着当前模式换）
    private var darkTile: IconTile!
    /// 「调整大小」模式：所有卡片的手柄常显，拖着自由改
    private(set) var adjusting = false
    /// 6 列 × N 行的卡片网格（跨几列、跨几行都由它算）
    private let grid = CardGrid()
    /// 手正按着把手拖（这期间不重建，见 `render`）
    private var dragging = false
    /// 当前这张板上的卡片外套（网格持有，这里只读）
    private var boxes: [String: CardBox] { grid.boxes }
    private var lastSignature = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        // 卡片区透明：壁纸层铺在主窗口最底下，这里再压一层 T.page 就把它全挡死了
        layer?.backgroundColor = NSColor.clear.cgColor

        let add = IconTile("plus.rectangle.on.rectangle", tip: "往这块板加卡片") { [weak self] in
            self?.onAddCards?()
        }
        addTile = add
        // 加插件：跟「加卡片」长得像但办的是另一件事 —— 那颗是往**这块板**上摆卡，
        // 这颗是装一个新插件（装包 / 插件仓库 / 外部应用 / 把收起的那行放回左栏）。
        // 插件页里也不收：那正是最想装东西的时候（2026-12-03：另一台机器上找不到这个口）。
        let plug = IconTile("puzzlepiece.extension", tip: "加插件（装包 / 插件仓库 / 外部应用）") { [weak self] in
            self?.onAddPlugin?()
        }
        pluginTile = plug
        let rail = IconTile("sidebar.right", tip: "显示 / 收起右侧卡片栏") { [weak self] in
            self?.onToggleRail?()
        }
        // 顶栏不再放「网页版」：那是过渡期的备胎，日常用不到却天天占一格。
        // 入口收到设置里（设置 → 中台 → 在浏览器打开网页版），菜单栏和托盘也还留着。
        // 「卡片大小」：进/出调整模式 —— 手柄常显，拖右下角自由改高，
        // 左右拖够就换「整行 / 一栏」。跟网页版编辑态是同一套手感，
        // 不是给你几个预设档挑一个。
        let size = IconTile("arrow.up.and.down.square", tip: "调整卡片大小（拖动卡片右下角）") { [weak self] in
            guard let self else { return }
            // 插件页开着时这颗按钮改的是**那一页**的卡片 —— 工作台的板在下面收着，
            // 点了没反应最让人恼火（2026-12-03）。
            if self.pluginMode { self.onToggleAdjustPlugin?() } else { self.toggleAdjust() }
        }
        sizeTile = size
        // 深浅切换：图标显示「点下去会变成什么」—— 现在是浅色就画月亮，
        // 现在是深色就画太阳。这是 macOS 自己的习惯（系统设置里也是这么反着画的）。
        let dark = IconTile(AppMode.isDark ? "sun.max" : "moon",
                            tip: AppMode.isDark ? "切到浅色" : "切到深色") { [weak self] in
            self?.onToggleDark?()
        }
        darkTile = dark
        let gear = IconTile("gearshape", tip: "设置") { [weak self] in
            self?.onSettings?()
        }
        let refresh = IconTile("arrow.clockwise", tip: "刷新数据") { [weak self] in
            guard let self else { return }
            if self.pluginMode { self.onRefreshPlugin?() } else { self.onRefresh?() }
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
                           add, plug, rail, size, dark, gear, refresh], spacing: 9)
        row1.translatesAutoresizingMaskIntoConstraints = false
        row1View = row1

        let row2 = hstack([kpiPill(), spacer(), svcPill()], spacing: 9)
        row2.translatesAutoresizingMaskIntoConstraints = false
        row2View = row2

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
        // 列宽一变（拖窗口 / 开关右栏）网格会重排；借这个口子把简报这类
        // 「高度跟换行数有关」的卡重新量一遍
        grid.rowsProvider = { [weak self] in
            guard let self, let store = self.storeRef else { return nil }
            return self.rowsMap(store)
        }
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
        // 手正拖着的时候别整片重建：卡片会被拆掉重搭，拖拽当场断掉。
        // 下一次刷新（60 秒轮询）会补上，比打断手强。
        if dragging { return }
        hubRef = hub
        storeRef = store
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
        for id in Array(grid.boxes.keys) { grid.drop(id) }
        // 网格本身留着复用（它的宽高约束、把手状态都在上面），只清掉临时视图（空板提示）
        for v in content.arrangedSubviews where v !== grid {
            content.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let cards = store.cards(of: store.active)
        if !hub.status.isOnline && hub.dash == nil {
            grid.removeFromSuperview()
            content.addArrangedSubview(notice("连不上中台", hub.status.text))
        } else if cards.isEmpty {
            grid.removeFromSuperview()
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

    /// 按 6 列 × N 行的格子摆卡片。宽高都是「跨几格」，跟网页版 `<main>` 的
    /// `repeat(6,minmax(0,1fr))` + `grid-auto-rows:56px` 同一套。
    /// 卡片按顺序紧凑填：先找左上角第一个装得下的位置，装不下往下挪一行。
    private func buildGrid(_ cards: [String], hub: Hub, store: BoardStore) {
        for id in cards {
            let box = makeBox(id: id, hub: hub, store: store)
            grid.adopt(box, id: id)
        }
        if grid.superview == nil {
            content.addArrangedSubview(grid)
            grid.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36).isActive = true
        }
        grid.apply(ids: cards, geoms: store.geoms(for: store.active),
                   rows: rowsMap(store), pins: store.pins(of: store.active))
        // 重建之后调整模式可能还开着：纸和把手都要跟着回来
        grid.setEditing(adjusting)
    }

    /// 增删 / 钉住之后只重排这一块网格（不整片重建工作台）：
    /// 没了的 box 摘掉、新来的补上、几何与钉子一起带过去。
    private func reflow(store: BoardStore) {
        let cards = store.cards(of: store.active)
        let live = Set(cards)
        for (id, _) in grid.boxes where !live.contains(id) { grid.drop(id) }
        for id in cards {
            guard grid.boxes[id] == nil, let hub = hubRef else { continue }
            grid.adopt(makeBox(id: id, hub: hub, store: store), id: id)
        }
        for id in cards { grid.boxes[id]?.pinned = store.isPinned(id, in: store.active) }
        grid.apply(ids: cards, geoms: store.geoms(for: store.active),
                   rows: rowsMap(store), pins: store.pins(of: store.active),
                   animated: true)
    }

    /// 渲染时传进来的数据源：行数自适应（系统巡检卡跟着展开段长高）要用它。
    /// 不在 init 里传 —— BoardArea 比 Hub 早建好，那时候还没有数据。
    private weak var hubRef: Hub?
    /// 板的数据源（render 时记下）——右栏那颗「钉住」要用它
    private weak var storeRef: BoardStore?

    /// 右栏也能钉：跟卡片右上角那颗走同一份逻辑，坐标由网格按当前 frame 反算
    func togglePin(_ id: String) {
        guard let store = storeRef else { return }
        let board = store.active
        if store.isPinned(id, in: board) {
            store.unpin(id, in: board)
            toast("已取消钉住，「\(CardCatalog.title(id))」恢复自动排位")
        } else {
            store.pin(id, at: grid.cell(of: id), in: board)
            toast("已钉住，「\(CardCatalog.title(id))」的位置锁住了")
        }
        reflow(store: store)
        onRailRefresh?()
    }

    private func rowsMap(_ store: BoardStore) -> [String: Int] {
        var out: [String: Int] = [:]
        for id in store.cards(of: store.active) {
            var r = store.rows(id, in: store.active)
            // 系统巡检的高度跟着**内容和展开的那几段**走：网页版那张卡正文是滚动区，
            // 原生不滚 —— 固定高度只有两种下场：折叠时底下空一大块，展开时把
            // 「去重 / 磁盘」和「使用报告」切在卡外。用户自己拖过的高度（存档里有值）
            // 一律不动，那是他定的。
            if id == "ops", !store.hasSize(id, in: store.active), let hub = hubRef {
                r = hub.opsRows
            }
            // 每日简报：内层每段能展开，展开就把外卡撑够（原文按当前列宽量行数）。
            // 存档里的高度当地板 —— 收起后回到用户定的高度，只涨不缩。
            if id == "brief", let hub = hubRef {
                let g = store.geom(id, in: store.active)
                r = max(r, hub.briefNeededRows(cardWidth: cardPixelWidth(g.w)))
            }
            out[id] = r
        }
        return out
    }

    /// 这张卡当前实际占多少像素宽（`rowsMap` 量简报正文换行用；网格还没布局时按窗口宽度兜底）
    private func cardPixelWidth(_ cols: Int) -> CGFloat {
        let gw = grid.bounds.width > 1 ? grid.bounds.width : max(0, bounds.width - 36)
        let cw = max(CardGridSpec.minColW,
                     (gw - CGFloat(CardGridSpec.cols - 1) * T.gap) / CGFloat(CardGridSpec.cols))
        return CGFloat(cols) * cw + CGFloat(max(0, cols - 1)) * T.gap
    }

    private func makeBox(id: String, hub: Hub, store: BoardStore) -> CardBox {
        let card = makeCard(id: id, hub: hub)
        let box = CardBox(card: card)

        box.onResizeBegan = { [weak self] _ in
            // 一上手就把导轨线淡进来（网页版 body.rszing）
            self?.dragging = true
            self?.grid.setGuides(true)
            self?.showTip(w: self?.boxes[id]?.frame.width ?? 0,
                          h: self?.boxes[id]?.frame.height ?? 0)
        }
        // 尺寸当场吸到整格：卡片跳格、不是像素跟手，跟网页版一样利索
        box.onSnap = { [weak self] w, h in
            guard let self else { return NSSize(width: w, height: h) }
            let s = self.grid.snap(pxW: w, pxH: h)
            return self.grid.size(w: s.w, rows: s.rows)
        }
        box.onResizeMove = { [weak self] w, h in
            guard let self else { return }
            self.showTip(w: w, h: h)
            // 别的卡边拖边滑开 —— 松手时不会再有二次跳动
            let s = self.grid.snap(pxW: w, pxH: h)
            self.grid.previewResize(id: id, w: s.w, rows: s.rows)
            self.autoScrollWhileDragging()
        }
        box.onResizeEnd = { [weak self] w, h in
            self?.hideTip()
            self?.grid.setGuides(false)
            self?.dragging = false
            guard let self else { return }
            // 像素 → 格，落定后只本地重排一次（notify: false），
            // 不走 onChange 重建 —— 那样整片卡片会被拆掉重搭，看着闪
            let s2 = self.grid.snap(pxW: w, pxH: h)
            store.setGeom(id, w: s2.w, rows: s2.rows, in: store.active)
            // 钉住的卡改了大小：位置跟着它现在待的那一格走，否则会被弹回旧坐标
            if store.isPinned(id, in: store.active) {
                store.movePin(id, to: self.grid.cell(of: id), in: store.active)
            }
            self.grid.apply(ids: store.cards(of: store.active),
                            geoms: store.geoms(for: store.active),
                            rows: self.rowsMap(store),
                            pins: store.pins(of: store.active),
                            animated: true)
        }
        box.setAdjusting(adjusting)
        box.pinned = store.isPinned(id, in: store.active)
        // 钉住 / 删除：编辑态里直接长在卡片右上角（网页版那排 card-tools 的位置）。
        // 都只本地重排一次，不走 onChange 整片重建 —— 删一张卡让整板闪一下太扎眼。
        box.onPin = { [weak self, weak store] in
            guard let self, let store else { return }
            let board = store.active
            if store.isPinned(id, in: board) {
                store.unpin(id, in: board)
                self.toast("已取消钉住，「\(CardCatalog.title(id))」恢复自动排位")
            } else {
                store.pin(id, at: self.grid.cell(of: id), in: board)
                self.toast("已钉住，「\(CardCatalog.title(id))」的位置锁住了")
            }
            self.reflow(store: store)
            self.onRailRefresh?()
        }
        box.onDelete = { [weak self, weak store] in
            guard let self, let store else { return }
            let board = store.active
            let name = CardCatalog.title(id)
            store.remove(id, from: board)
            self.toast("已从本页拿掉「\(name)」，右栏能加回来")
            self.reflow(store: store)
            self.onRailRefresh?()
        }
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

        // 列宽变了不用重建：网格自己会在 layout 里重算，卡片只是被挪位置、改宽度
        lastClipWidth = w
    }

    // MARK: - 顶栏「卡片大小」

    /// 第一行顶栏的底边。插件页盖上来时**从这条线往下开始**，
    /// 于是问候语 / 日期 / 在线状态 / 那排图标永远在顶上，不会一进插件就没（2026-12-03）。
    var topRowBottom: NSLayoutYAxisAnchor { row1View.bottomAnchor }

    /// 切到「插件页模式」：KPI 那一行和「加卡片」收起来 —— 它们算的是工作台的账，
    /// 摆在巡检页上只会让人以为这一页有 2 条待办。
    func setPluginMode(_ on: Bool) {
        guard pluginMode != on else { return }
        pluginMode = on
        row2View.isHidden = on
        addTile?.isHidden = on
        // 卡片区收起来：插件页那一层现在是**透明**的（要露出主窗最底下的壁纸），
        // 底下这排工作台卡片不藏起来就会从缝里透出来 —— 两层卡片叠在一起。
        // 顶栏（问候 / 日期 / 那排图标）照旧留着，它是常驻的。
        scroll.isHidden = on
        if on && adjusting { toggleAdjust() }
        sizeTile?.toolTip = on ? "调整这一页的卡片大小（拖四边四角）"
                               : "调整卡片大小（拖动卡片右下角）"
    }

    /// 进/出调整模式 —— 就是网页版编辑态那一套：**八向把手**（四边四角）浮在卡片四周，
    /// 边只改一个方向、角同时改宽高，指针压上去才亮，拖的时候旁边那只眼睛不散。
    /// 不做「给你几个预设挑一个」，也不是「只有一个右下角角标」，那两版都试过、都不对。
    func toggleAdjust() {
        adjusting.toggle()
        for box in boxes.values { box.setAdjusting(adjusting) }
        // 方格纸：进模式淡进来，出来淡回去（网页版 body.editing main::before）
        grid.setEditing(adjusting)
        sizeTile?.on = adjusting
        sizeTile?.toolTip = adjusting
            ? "退出调整（6 列网格，拖四边四角改大小）"
            : "调整卡片大小（6 列网格，拖四边四角）"
        guard adjusting else { hideTip(); return }
        // 进模式时闪一下八个把手：平时它们是隐身的（照网页版，鼠标进卡片才浮出来），
        // 不闪这一下，只看按钮变色不一定明白现在能拖哪。
        for box in boxes.values { box.flashHandles() }
        toast("6 列网格：拖四边改一方向，拖四角同时改，松手落到整格")
    }

    /// 切换深浅之后，那颗按钮的图标和提示语要跟着换。
    ///
    /// 五套暗场皮肤（机甲/岩石/深渊/血族/奇幻）没有浅版：选中它们时那颗按钮置灰，
    /// 提示语直说原因 —— 比「能点但点了没变化」强。
    func syncDarkTile() {
        let locked = AppMode.forcesDark(Appearance.shared.skin)
        let d = AppMode.isDark
        darkTile?.alphaValue = locked ? 0.35 : 1
        if locked {
            darkTile?.setSymbol("moon.fill", tip: "这套皮肤只做暗场，切不了浅色")
        } else {
            darkTile?.setSymbol(d ? "sun.max" : "moon", tip: d ? "切到浅色" : "切到深色")
        }
    }

    /// 自测用：钉住本页第二张卡，再把第一张拿掉 ——
    /// 验「别的卡怎么动，钉住的那张都待在原格」。
    func selfTestPinDemo() {
        guard let store = storeRef else { return }
        let cards = store.cards(of: store.active)
        guard cards.count > 1 else { return }
        // 钉**第二张**、删第一张：钉子要是没生效，第二张会挤到第一列来 ——
        // 一眼就能看出来。
        store.pin(cards[1], at: grid.cell(of: cards[1]), in: store.active)
        store.remove(cards[0], from: store.active)
        reflow(store: store)
        onRailRefresh?()
    }

    /// 自测用：把钉住演示改坏的板还原 —— 清钉子、把被删的两张加回来、
    /// 按原来的二十张顺序排好。（自测会往存档里写东西，跑完必须还原。）
    func selfTestRestoreBoard() {
        guard let store = storeRef else { return }
        let board = store.active
        for c in store.cards(of: board) { store.unpin(c, in: board) }
        let want = ["pocketwork", "moon", "hostwork", "brief", "aiplan", "flowlog",
                    "transfer", "todo", "event", "diary", "ledger", "memo",
                    "collect", "read", "ops", "svcgrid", "trends", "media",
                    "llmcost", "apps"]
        for id in want where !store.cards(of: board).contains(id) {
            store.add(id, to: board)
        }
        for (i, id) in want.enumerated() {
            let cur = store.cards(of: board)
            guard let at = cur.firstIndex(of: id), at != i else { continue }
            store.move(id, by: i - at, in: board)
        }
        reflow(store: store)
        onRailRefresh?()
    }

    /// 自测用：进调整模式（已是就不动）
    func selfTestAdjustOn() {
        if !adjusting { toggleAdjust() }
    }

    /// 自测用：滚到指定位置。截图只能拿到可见部分，要看下面的卡就得先滚过去。
    func selfTestScroll(to y: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// 自测用：每张卡的手柄可见度与位置
    func debugGripReport() -> String {
        boxes.map { id, box in
            let r = box.convert(box.bounds, to: nil)
            return "\(id) alpha=\(String(format: "%.2f", box.debugHandleAlpha)) box=\(Int(r.width))x\(Int(r.height)) winY=\(Int(r.minY))\n  \(box.debugRects)"
        }.joined(separator: "\n")
    }

    /// 自测用：把第一张卡「拖」成 3 列 5 行 —— 看方格纸导轨、气泡、其它卡让位
    func selfTestDrag() {
        guard let id = grid.firstID, let box = boxes[id] else { return }
        forceTipPoint = NSPoint(x: 620, y: 470)   // 自测时鼠标不在窗口里，给个定点
        grid.setGuides(true)
        box.selfTestResize(to: grid.size(w: 3, rows: 5).width,
                           grid.size(w: 3, rows: 5).height)
    }

    /// 自测用：把每张卡的八向把手都点亮（等于「鼠标正停在这张卡上」），
    /// 好让截图里能看见四边四角到底长什么样 —— 平时它们是隐身等悬停的
    func selfTestShowHandles() {
        for box in boxes.values { box.debugForceShow(true) }
    }

    /// 自测用：在板子中央弹一颗尺寸气泡，检查排版与避让
    func selfTestTip() {
        guard let one = boxes.values.first else { return }
        showTip(w: one.frame.width, h: one.frame.height,
                at: NSPoint(x: bounds.midX - 60, y: bounds.midY))
    }

    // MARK: - 拖动中的尺寸气泡

    /// 跟指尖走的小气泡：`3 列 × 5 行`。网页版那个 `.rztip` 的原生版
    /// （深底、白字、tab 数字、贴边翻到左上）。
    private var tip: SizeTip?
    /// 自测用：气泡的固定落点（正常拖动时用真实鼠标位置）
    private var forceTipPoint: NSPoint?

    private func showTip(w: CGFloat, h: CGFloat, at point: NSPoint? = nil) {
        let s = grid.snap(pxW: w, pxH: h)
        let t: SizeTip
        if let old = tip { t = old } else {
            t = SizeTip()
            addSubview(t)
            tip = t
        }
        t.text = "\(s.w) 列 × \(s.rows) 行"
        // 指尖位置（窗口坐标）→ 本视图坐标；自测时直接给一个点
        let p = forceTipPoint ?? point
            ?? convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        t.place(near: p, in: bounds)
    }

    private func hideTip() { tip?.isHidden = true }

    /// 贴着窗口上下边就自己滚一点 —— 网页版 `onResize` 里那两行 `window.scrollBy`。
    /// 没有它，一张 9 行的卡往下加行时手指走到屏幕底就顶住了，40 行的上限形同虚设。
    private func autoScrollWhileDragging() {
        guard let win = window else { return }
        let p = win.convertPoint(fromScreen: NSEvent.mouseLocation)
        let edge: CGFloat = 70
        let top = win.frame.height
        var dy: CGFloat = 0
        if p.y < edge { dy = (edge - p.y) / 4 }                 // 鼠标在下方 → 往下看
        else if p.y > top - edge { dy = -(p.y - top + edge) / 4 }
        guard abs(dy) > 0.5 else { return }
        let clip = scroll.contentView
        let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
        var o = clip.bounds.origin
        let next = min(maxY, max(0, o.y + dy))
        guard abs(next - o.y) > 0.5 else { return }
        o.y = next
        clip.scroll(to: o)
        scroll.reflectScrolledClipView(clip)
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
        // 尺寸改动：写存档 + 本地重排（notify: false），不整片重建
        func resize(_ w: Int?, _ rows: Int?) -> MenuAction {
            MenuAction { [weak self, weak store] in
                guard let store else { return }
                if let w { store.setWidth(id, to: w, in: board) }
                if let rows { store.setRows(id, to: rows, in: board) }
                self?.grid.apply(ids: store.cards(of: board),
                                 geoms: store.geoms(for: board),
                                 rows: (self?.rowsMap(store) ?? [:]),
                                 pins: store.pins(of: board),
                                 animated: true)
            }
        }
        let narrow = resize(2, nil)
        let wide = resize(CardGridSpec.cols, nil)
        let hAuto = resize(nil, 0)
        let hSmall = resize(nil, CardH.compact)
        let hMid = resize(nil, CardH.normal)
        let hTall = resize(nil, CardH.tall)
        let del = MenuAction { [weak store] in store?.remove(id, from: board) }
        cardMenuActions += [up, down, narrow, wide, hAuto, hSmall, hMid, hTall, del]

        let menu = NSMenu()
        menu.addItem(menuItem("上移", up))
        menu.addItem(menuItem("下移", down))
        menu.addItem(.separator())

        menu.addItem(heading("宽度"))
        menu.addItem(menuItem("两列", narrow, checked: g.w == 2))
        menu.addItem(menuItem("整行（6 列）", wide, checked: g.w == CardGridSpec.cols))
        menu.addItem(.separator())

        let rows = store.rows(id, in: board)
        menu.addItem(heading("高度"))
        menu.addItem(menuItem("默认（\(CardRows.default(id)) 行）", hAuto, checked: g.h == 0))
        menu.addItem(menuItem("紧凑（\(CardH.compact) 行）", hSmall, checked: g.h == CardH.compact))
        menu.addItem(menuItem("标准（\(CardH.normal) 行）", hMid, checked: g.h == CardH.normal))
        menu.addItem(menuItem("加高（\(CardH.tall) 行）", hTall, checked: g.h == CardH.tall))
        _ = rows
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

    /// 按下→松开才触发。**不能在 mouseDown 里直接做**：那颗齿轮走的是「开设置窗口」，
    /// mouseDown 一开窗，紧随其后的 mouseUp 会落回主窗口，AppKit 顺手把主窗口
    /// makeKey 并提到最前 —— 设置窗口刚露脸就被 1360×880 的主窗口整个盖掉，
    /// 用户看到的就是「闪一下就没了」。
    private var pressed = false

    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        // 再让一拍：AppKit 处理这次点击时可能顺手调了窗口顺序（makeKey 之类），
        // 等它做完再开窗，开出来的就压在最上面。
        DispatchQueue.main.async { [weak self] in self?.action() }
    }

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

    /// 换图标（深浅切换那颗按钮用：浅色时画月亮、深色时画太阳）
    func setSymbol(_ name: String, tip: String? = nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        img.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        img.contentTintColor = on ? T.pri : T.text2
        if let tip { toolTip = tip }
    }
}
