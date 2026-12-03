import AppKit

/// 左栏：品牌（当前板名）+「工作台」组 +「功能」组 + 页脚。
/// 跟网页版同一套信息架构 —— 工作台在第一组，切板 / 新建 / 改名 / 复制 / 删除都在这里。
/// 尺寸照 `.side`：宽 244、行高 31、分组标题 11px/640、行文字 12.5px。
@MainActor
final class SidebarView: NSView {

    var onSelectBoard: ((String) -> Void)?
    var onNewBoard: (() -> Void)?
    var onRenameBoard: ((Board) -> Void)?
    var onDuplicateBoard: ((Board) -> Void)?
    var onDeleteBoard: ((Board) -> Void)?
    var onOpenApp: ((AppEntry) -> Void)?
    /// 右键「停止服务」
    var onStopApp: ((AppEntry) -> Void)?
    /// 右键「卸载插件」
    var onUninstallApp: ((AppEntry) -> Void)?
    /// 头部那把折叠按钮：展开 ↔ 收成图标条
    var onToggleCompact: (() -> Void)?
    /// 头部那颗「回工作台」：只在主窗里开着插件面板时出现
    var onBack: (() -> Void)?
    /// 底栏齿轮
    var onSettings: (() -> Void)?

    private let brandName = tx("工作台", size: 15.5, weight: .semibold)
    private let brandDot = DotView(on: false)
    private let brandSub = tx("AI 项目 · 本机", size: 11, color: T.text3)
    private let logoView = GradientTile(symbol: "square.grid.2x2.fill")
    private let foldBtn = GhostButton(symbol: "sidebar.leading", tip: "收起左栏")
    /// 「回工作台」跟折叠按钮并排放在头部 —— 2026-12-02 从内容区顶栏搬过来的。
    /// 那颗按钮原来占着插件页左上角，可左栏本来就在旁边、板上也写着「工作台」，
    /// 两处说同一件事；收进这里之后内容区第一行直接是插件自己的标题。
    private let backBtn = GhostButton(symbol: "chevron.backward", tip: "回工作台")
    private let gearBtn = GhostButton(symbol: "gearshape", tip: "设置")
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let timeLabel = tx("", size: 10.5, color: T.text3, mono: true)
    /// 头部 / 底栏在「整列」与「图标条」两种布局里的位置约束
    private var brandLead: NSLayoutConstraint!
    private var brandTrail: NSLayoutConstraint!
    private var brandCenter: NSLayoutConstraint!
    private var footLead: NSLayoutConstraint!
    private var footTrail: NSLayoutConstraint!
    private var footCenter: NSLayoutConstraint!
    private var footSpacer: NSView!
    /// 收起态（64px 图标条）—— 照网页版 `body.side-off`
    private(set) var compact = false
    private var menuActions: [MenuAction] = []
    /// 功能行的自定义顺序（只存 id）。网页版记在服务端 `APP_LAYOUT.order` 里，
    /// 原生这边先落本机 —— 拖一次就记住，下次启动照这个排。
    private var appOrder: [String] = []
    /// 行 → 插件 id（拖动排序和落盘都靠它反查）
    private var rowApp: [ObjectIdentifier: String] = [:]
    /// 最近一次渲染的插件清单（重排后要按 id 反查回 AppEntry）
    private var lastApps: [AppEntry] = []
    /// 正被拖着的那一行
    private weak var dragRow: RowView?
    private var dragStartY: CGFloat = 0
    /// 拖动中指针最后的窗口 y（松手落点靠它，不能拿行自己的 frame —— 它被 transform 挪过）
    private var dragPointerY: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = T.side.cgColor
        appearance = NSApp.effectiveAppearance
        appOrder = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []

        // 网页版 .logo：32×32、紫渐变、圆角 10
        let titles = vstack([brandName, brandSub], spacing: 1)
        foldBtn.onClick = { [weak self] in self?.onToggleCompact?() }
        backBtn.onClick = { [weak self] in self?.onBack?() }
        backBtn.isHidden = true          // 没开插件面板时不该出现
        let brand = hstack([logoView, titles, spacer(), brandDot, backBtn, foldBtn], spacing: 8)
        brand.translatesAutoresizingMaskIntoConstraints = false
        addSubview(brand)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 12, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false   // 见下：系统「始终显示滚动条」会让这条灰杠常驻
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        // 底栏：齿轮（设置）+ 上次刷新时间。
        // 「网页模式」那颗已撤，统一收进设置 —— 见上一轮。
        // 齿轮是关键：收起成图标条后，这一列总得留一个还能点的东西。
        gearBtn.onClick = { [weak self] in self?.onSettings?() }
        footSpacer = spacer()
        let foot = hstack([gearBtn, footSpacer, timeLabel], spacing: 6)
        foot.translatesAutoresizingMaskIntoConstraints = false
        let footLine = hairline(T.lineSoft)
        addSubview(footLine)
        addSubview(foot)

        brandLead = brand.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18)
        brandTrail = brand.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        brandCenter = brand.centerXAnchor.constraint(equalTo: centerXAnchor)
        footLead = foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        footTrail = foot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        footCenter = foot.centerXAnchor.constraint(equalTo: centerXAnchor)

        NSLayoutConstraint.activate([
            brand.topAnchor.constraint(equalTo: topAnchor, constant: 15 + T.titlebar),
            brandLead,
            brandTrail,

            scroll.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 13),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: footLine.topAnchor, constant: -6),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),

            footLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footLine.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -9),

            footLead,
            footTrail,
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ])
    }

    // MARK: - 收起成图标条

    /// 整列 ↔ 64px 图标条。照网页版 `body.side-off`：
    /// 品牌文字、分组标题、行名、状态点、时间全隐，只留图标居中；组间补一条分隔线。
    /// 宽度动画在 MainWindow 那边做（这里是「内容换形态」，立即生效）。
    func setCompact(_ on: Bool) {
        guard on != compact else { return }
        compact = on
        brandSub.isHidden = on
        brandName.isHidden = on
        brandDot.isHidden = on
        logoView.isHidden = on
        brandLead.isActive = !on
        brandTrail.isActive = !on
        brandCenter.isActive = on

        timeLabel.isHidden = on
        footSpacer.isHidden = on
        footLead.isActive = !on
        footTrail.isActive = !on
        footCenter.isActive = on

        foldBtn.setSymbol(on ? "sidebar.trailing" : "sidebar.leading")
        foldBtn.setTip(on ? "展开左栏" : "收起左栏")
        foldBtn.alwaysChrome = on
        // 收成图标条时给「回工作台」也描个边：64px 里两颗裸图标挨着，
        // 不描边就看不出是两个可以点的格子。
        backBtn.alwaysChrome = on

        for v in stack.arrangedSubviews { applyCompact(to: v) }
    }

    /// 插件面板开着时点亮头部那颗「回工作台」。
    /// 面板关掉要收回去 —— 否则板上没东西可「回」，那颗按钮就是死的。
    func setShowsBack(_ on: Bool) {
        backBtn.isHidden = !on
        backBtn.alwaysChrome = on && compact
    }

    /// 自测：真点一下那颗按钮（验证它接的闭包确实把面板关了）
    @discardableResult
    func selfTestBackButton() -> Bool {
        guard !backBtn.isHidden else { return false }
        backBtn.onClick?()
        return true
    }

    private func applyCompact(to v: NSView) {
        if let r = v as? RowView {
            r.setCompact(compact)
            r.dragEnabled = !compact && !r.dragLocked
        }
        else if let c = v as? SectionCap { c.setCompact(compact) }
        else { v.isHidden = compact }   // 「没读到插件清单」这种整句说明，64px 里没地方放
    }

    // MARK: - 重建

    func render(boards: [Board], active: String, apps: [AppEntry], status: Hub.Status, lastRefresh: Date?) {
        // 手正拖着某一行时别重建，不然拖到一半整列被拆掉重搭
        if dragRow != nil { return }
        brandName.stringValue = boards.first { $0.id == active }?.name ?? "工作台"
        brandDot.on = status.isOnline
        brandDot.toolTip = status.text
        timeLabel.stringValue = lastRefresh.map { Self.hhmm.string(from: $0) } ?? ""
        menuActions.removeAll()
        rowApp.removeAll()
        lastApps = apps

        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        append(cap("工作台"))
        for b in boards {
            append(boardRow(b, active: active))
        }
        append(newBoardRow())

        append(cap("功能"))
        if apps.isEmpty {
            append(tx(status.isOnline ? "没读到插件清单" : "中台没连上", size: 11.5, color: T.text3))
        }
        // 一级入口（`group:core` / `nav>0`）排最前、按 nav 走，跟网页底栏同一份清单、同一个顺序。
        // 剩下的插件（看图 / 阅读 / 影音…）在下面，仍按用户拖出来的顺序。
        // 以前全揉在一起按 appOrder 排：老的顺序里没有 molu-* 的 id，
        // 五个一级入口就被排到最底下，跟底栏顺序对不上，看着像两套东西。
        let core = apps.filter(Self.isCore).sorted { ($0.nav ?? 0) < ($1.nav ?? 0) }
        let rest = ordered(apps.filter { !Self.isCore($0) })
        for app in core {
            append(appRow(app, locked: true))
        }
        if !core.isEmpty && !rest.isEmpty {
            append(sectionRule())
        }
        for app in rest {
            append(appRow(app))
        }
    }

    /// 一级入口的判据跟网页端一致：`nav>0` 就是底栏那一格；`group:core` 是新清单的写法。
    /// 两个都认，旧清单（只有 group）也不会漏。
    static func isCore(_ a: AppEntry) -> Bool {
        (a.nav ?? 0) > 0 || (a.group ?? "") == "core"
    }

    /// 一级入口与普通插件之间那一条细线（网页版 `body.side-off .side-sec+.side-sec` 的分隔）
    private func sectionRule() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = T.lineSoft.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    private static let orderKey = "moshan.appOrder.v1"

    /// 按存下来的顺序排；没记过的（新装的插件）保持服务端原序、排在同位置的那些后面
    private func ordered(_ apps: [AppEntry]) -> [AppEntry] {
        guard !appOrder.isEmpty else { return apps }
        var rank: [String: Int] = [:]
        for (i, id) in appOrder.enumerated() { rank[id] = i }
        return apps.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.id] ?? Int.max
            let r = rank[rhs.element.id] ?? Int.max
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }

    /// 加一行：先入栈再加宽度约束 —— 反了就是「两边没有共同祖先」，AppKit 直接报错不排版
    private func append(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
        // 行是每次 render 重建的，收起态下新行得立刻切成图标
        if compact { applyCompact(to: v) }
    }

    private static let hhmm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// CSS `.side-cap`：11px / 640 / 字距 .05em，高 26
    private func cap(_ text: String) -> NSView {
        SectionCap(text)
    }

    private func boardRow(_ b: Board, active: String) -> NSView {
        let on = b.id == active
        let row = RowView(height: 31)
        row.highlight = on
        row.onClick = { [weak self] in self?.onSelectBoard?(b.id) }
        row.toolTip = b.name        // 收起成图标条后名字只在这儿看得到

        let mark = iconView("square.grid.2x2", size: 12, color: on ? T.pri : T.text3)
        let name = tx(b.name, size: 12.5, weight: on ? .semibold : .regular,
                      color: on ? T.pri : T.text2)
        var views: [NSView] = [mark, name]
        if !b.cards.isEmpty {
            views.append(spacer())
            views.append(tx("\(b.cards.count)", size: 11, color: T.text3, mono: true))
        }
        row.fill(views)

        let rename = MenuAction { [weak self] in self?.onRenameBoard?(b) }
        let dup = MenuAction { [weak self] in self?.onDuplicateBoard?(b) }
        let del = MenuAction { [weak self] in self?.onDeleteBoard?(b) }
        menuActions += [rename, dup, del]

        let menu = NSMenu()
        menu.addItem(item("重命名…", rename))
        menu.addItem(item("复制一份", dup))
        menu.addItem(.separator())
        let delItem = item("删除这块", del)
        delItem.isEnabled = true
        menu.addItem(delItem)
        row.menu = menu
        return row
    }

    private func newBoardRow() -> NSView {
        let row = RowView(height: 29)
        row.onClick = { [weak self] in self?.onNewBoard?() }
        row.toolTip = "新建工作台"
        row.fill([iconView("plus", size: 10), tx("新建工作台", size: 12, color: T.text3)])
        return row
    }

    private func appRow(_ app: AppEntry, locked: Bool = false) -> NSView {
        let row = RowView(height: 31)
        row.onClick = { [weak self] in self?.onOpenApp?(app) }
        row.toolTip = app.note ?? app.name
        // 一级入口的顺序由清单 nav 决定，不给拖 —— 拖了下一轮也会按 nav 排回来，白拖
        if locked {
            row.dragLocked = true
            row.dragEnabled = false
        }

        // 图标走 glyph（网页版 GLYPH 表那套线性图标的 SF Symbol 对应），
        // 不再拿名字首字当图标 —— 插件名是「口袋」「看图」这种，首字做图标既不像图标、
        // 又会在小方框里被裁掉半个。
        let mark = iconView(Glyph.symbol(app.glyph), size: 12, color: T.text3)

        var views: [NSView] = [mark, tx(app.name, size: 12.5, color: T.text2)]
        if let port = app.port, port > 0 {
            views.append(spacer())
            views.append(DotView(on: app.up ?? false))
        }
        row.fill(views)

        rowApp[ObjectIdentifier(row)] = app.id
        row.onDragBegan = { [weak self] r in self?.dragBegan(r) }
        row.onDragMoved = { [weak self] r, p in self?.dragMoved(r, to: p) }
        row.onDragEnded = { [weak self] r in self?.dragEnded(r) }

        // 右键：启动 / 停止 / 卸载 —— 照网页版 `bindSideMenu()`（13-appbar.js）。
        // 停止走 /api/apps/stop（服务端按端口反查 PID），卸载走 /api/pack/uninstall。
        let up = app.up ?? false
        let hasSvc = (app.port ?? 0) > 0
        let start = MenuAction { [weak self] in self?.onOpenApp?(app) }
        let stop = MenuAction { [weak self] in self?.onStopApp?(app) }
        let uninstall = MenuAction { [weak self] in self?.onUninstallApp?(app) }
        menuActions += [start, stop, uninstall]

        let menu = NSMenu()
        let cap = NSMenuItem(title: "\(app.name) · \(up ? "在线" : "离线")", action: nil, keyEquivalent: "")
        cap.isEnabled = false
        menu.addItem(cap)
        if up {
            menu.addItem(item(hasSvc ? "停止服务  :\(app.port!)" : "停止服务", stop))
        } else if hasSvc {
            menu.addItem(item("启动服务", start))
        }
        menu.addItem(.separator())
        menu.addItem(item("卸载插件…", uninstall))
        row.menu = menu
        return row
    }

    // MARK: - 拖动排序（上下拖功能行）

    private func dragBegan(_ row: RowView) {
        dragRow = row
        dragStartY = row.convert(row.bounds, to: nil).midY
        dragPointerY = dragStartY
        row.alphaValue = 0.85
    }

    private func dragMoved(_ row: RowView, to windowPoint: NSPoint) {
        guard dragRow === row else { return }
        // 只平移它自己（改 transform，不碰约束）—— 松手才真的重排，
        // 这样拖动过程中不会反复拆装栈，也就不会抖。
        dragPointerY = windowPoint.y
        let dy = windowPoint.y - dragStartY
        row.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: dy))
    }

    private func dragEnded(_ row: RowView) {
        guard dragRow === row else { return }
        dragRow = nil
        row.layer?.setAffineTransform(.identity)
        row.alphaValue = 1
        restoreClick(row)

        // 落点：所有功能行里，第一个「指针在它上半截」的就是插到它前面；
        // 都不满足就排到最后。跨组不算（功能只有一组）。
        let rows = stack.arrangedSubviews.filter { rowApp[ObjectIdentifier($0)] != nil }
        guard rows.count > 1,
              let cur = rows.firstIndex(where: { $0 === row }) else { return }
        // 落点只在「别的行」里算：窗口坐标 y 向上，越靠上越大，
        // 第一个「指针压在它上方」的行就是该插到它前面的那行。
        // 算出来的位置正好等于原位置（cur）说明白拖了半天，什么都不用动。
        let others = rows.filter { $0 !== row }
        var insertAt = others.count
        for (i, v) in others.enumerated() {
            let r = v.convert(v.bounds, to: nil)
            if dragPointerY > r.midY { insertAt = i; break }
        }
        if insertAt == cur { return }

        // 真的重排：摘掉再插回去（宽度约束会跟着视图一起被系统收走，重插时补一条）
        stack.removeArrangedSubview(row)
        row.removeFromSuperview()
        let left = stack.arrangedSubviews.filter { rowApp[ObjectIdentifier($0)] != nil }
        let absIndex: Int
        if insertAt >= left.count {
            absIndex = (stack.arrangedSubviews.lastIndex { rowApp[ObjectIdentifier($0)] != nil } ?? stack.arrangedSubviews.count - 1) + 1
        } else {
            guard insertAt < left.count,
                  let i = stack.arrangedSubviews.firstIndex(of: left[insertAt]) else { return }
            absIndex = i
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        stack.insertArrangedSubview(row, at: min(max(0, absIndex), stack.arrangedSubviews.count))
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
        restoreClick(row)

        // 按屏幕上的实际顺序落盘
        let ids = stack.arrangedSubviews.compactMap { rowApp[ObjectIdentifier($0)] }
        appOrder = ids
        UserDefaults.standard.set(ids, forKey: Self.orderKey)
    }

    /// 自测：把第三个功能行拖到最前面，返回前后的顺序 —— 验证重排与落盘
    func selfTestDrag() -> String {
        let rows = stack.arrangedSubviews.filter { rowApp[ObjectIdentifier($0)] != nil }
        guard rows.count >= 3, let third = rows[2] as? RowView, let first = rows.first else {
            return "行数不够"
        }
        let before = rows.compactMap { rowApp[ObjectIdentifier($0)] }
        dragBegan(third)
        let r = first.convert(first.bounds, to: nil)
        dragMoved(third, to: NSPoint(x: 0, y: r.maxY + 20))
        dragEnded(third)
        let after = stack.arrangedSubviews.compactMap { rowApp[ObjectIdentifier($0)] }
        let saved = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []
        return "before=\(before.prefix(4))\nafter=\(after.prefix(4))\nsaved=\(saved.prefix(4))"
    }

    /// 拖完把「点一下打开」接回去（拖动期间为了不误触发， onClick 是摘掉的）
    private func restoreClick(_ row: RowView) {
        row.onClick = { [weak self, weak row] in
            guard let self, let row, let id = self.rowApp[ObjectIdentifier(row)],
                  let app = self.lastApps.first(where: { $0.id == id }) else { return }
            self.onOpenApp?(app)
        }
    }

    private func item(_ title: String, _ action: MenuAction) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        i.target = action
        return i
    }
}

/// 侧栏左上角那个紫渐变方块（CSS `.logo`：linear-gradient(145deg, pri-hi, pri)）。
/// 用 NSGradient 在 draw 里画，不用 CAGradientLayer —— 后者存的是 CGColor，
/// 系统切深浅色时不会跟着变，得自己监听 appearance 重设一遍。
@MainActor
final class GradientTile: NSView {
    private let symbolImage: NSImageView

    init(symbol: String) {
        symbolImage = NSImageView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        symbolImage.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        symbolImage.contentTintColor = .white
        symbolImage.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolImage)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 32),
            heightAnchor.constraint(equalToConstant: 32),
            symbolImage.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolImage.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).addClip()
        NSGradient(starting: T.priHi, ending: T.pri)?.draw(in: bounds, angle: -45)
    }
}

/// NSMenuItem 只能存 target/action，用这个小对象把闭包挂上去（SidebarView 每次重建都留一份强引用）
final class MenuAction: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}

/// 分组标题（网页版 `.side-cap`）。收起成图标条时整条挤不下，
/// 改成一条组间分隔线（网页版 `body.side-off .side-sec+.side-sec` 的 border-top）——
/// 不然「工作台」和「功能」两组连成一片，认不出在哪儿换的组。
final class SectionCap: NSView {
    private let label = NSTextField(labelWithString: "")
    private let rule = NSView()
    private var heightCons: NSLayoutConstraint!

    init(_ text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [.font: T.font(11, .semibold),
                         .foregroundColor: T.text3,
                         .kern: 0.3])
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        rule.wantsLayer = true
        rule.layer?.backgroundColor = T.lineSoft.cgColor
        rule.isHidden = true
        rule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rule)

        heightCons = heightAnchor.constraint(equalToConstant: 26)
        NSLayoutConstraint.activate([
            heightCons,
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            rule.centerYAnchor.constraint(equalTo: centerYAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1)
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    func setCompact(_ on: Bool) {
        label.isHidden = on
        rule.isHidden = !on
        heightCons.constant = on ? 13 : 26
    }
}
