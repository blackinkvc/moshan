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
    var onWebMode: (() -> Void)?

    private let brandName = tx("工作台", size: 15.5, weight: .semibold)
    private let brandDot = DotView(on: false)
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let timeLabel = tx("", size: 10.5, color: T.text3, mono: true)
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
        let logo = GradientTile(symbol: "square.grid.2x2.fill")
        let sub = tx("AI 项目 · 本机", size: 11, color: T.text3)
        let titles = vstack([brandName, sub], spacing: 1)
        let brand = hstack([logo, titles, spacer(), brandDot], spacing: 10)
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

        let web = BlockButton("网页模式", size: 11.5) { [weak self] in self?.onWebMode?() }
        let foot = hstack([iconView("safari", size: 11), web, spacer(), timeLabel], spacing: 6)
        foot.translatesAutoresizingMaskIntoConstraints = false
        let footLine = hairline(T.lineSoft)
        addSubview(footLine)
        addSubview(foot)

        NSLayoutConstraint.activate([
            brand.topAnchor.constraint(equalTo: topAnchor, constant: 15 + T.titlebar),
            brand.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            brand.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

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

            foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ])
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
        for app in ordered(apps) {
            append(appRow(app))
        }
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
    }

    private static let hhmm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// CSS `.side-cap`：11px / 640 / 字距 .05em，高 26
    private func cap(_ text: String) -> NSView {
        let l = NSTextField(labelWithString: text)
        l.font = T.font(11, .semibold)
        l.textColor = T.text3
        l.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [.font: T.font(11, .semibold),
                         .foregroundColor: T.text3,
                         .kern: 0.3])
        let box = NSView()
        box.translatesAutoresizingMaskIntoConstraints = false
        l.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            box.heightAnchor.constraint(equalToConstant: 26),
            l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            l.topAnchor.constraint(greaterThanOrEqualTo: box.topAnchor, constant: 4)
        ])
        return box
    }

    private func boardRow(_ b: Board, active: String) -> NSView {
        let on = b.id == active
        let row = RowView(height: 31)
        row.highlight = on
        row.onClick = { [weak self] in self?.onSelectBoard?(b.id) }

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
        row.fill([iconView("plus", size: 10), tx("新建工作台", size: 12, color: T.text3)])
        return row
    }

    private func appRow(_ app: AppEntry) -> NSView {
        let row = RowView(height: 31)
        row.onClick = { [weak self] in self?.onOpenApp?(app) }
        row.toolTip = app.note ?? app.name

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
