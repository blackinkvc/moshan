import AppKit

/// 左栏：品牌（当前板名）+「工作台」组 +「功能」组 + 页脚。
/// 跟网页版同一套信息架构 —— 工作台在第一组，切板 / 新建 / 改名 / 复制 / 删除都在这里。
@MainActor
final class SidebarView: NSView {

    var onSelectBoard: ((String) -> Void)?
    var onNewBoard: (() -> Void)?
    var onRenameBoard: ((Board) -> Void)?
    var onDuplicateBoard: ((Board) -> Void)?
    var onDeleteBoard: ((Board) -> Void)?
    var onOpenApp: ((AppEntry) -> Void)?
    var onWebMode: (() -> Void)?

    private let brandName = tx("工作台", size: 13, weight: .semibold)
    private let brandDot = DotView(on: false)
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let timeLabel = tx("", size: 10, color: T.tx3, mono: true)
    private var menuActions: [MenuAction] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = T.side.cgColor
        appearance = NSApp.effectiveAppearance

        let logo = NSImageView()
        logo.image = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        logo.contentTintColor = T.accent
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.widthAnchor.constraint(equalToConstant: 20).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let sub = tx("AI 项目 · 本机", size: 9.5, color: T.tx3)
        let titles = vstack([brandName, sub], spacing: 0)
        let brand = hstack([logo, titles, spacer(), brandDot], spacing: 8)
        brand.translatesAutoresizingMaskIntoConstraints = false
        addSubview(brand)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 12, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        let web = BlockButton("网页模式") { [weak self] in self?.onWebMode?() }
        let foot = hstack([iconView("safari", size: 10), web, spacer(), timeLabel], spacing: 6)
        foot.translatesAutoresizingMaskIntoConstraints = false
        let footLine = NSView()
        footLine.wantsLayer = true
        footLine.layer?.backgroundColor = T.lineSoft.cgColor
        footLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footLine)
        addSubview(foot)

        NSLayoutConstraint.activate([
            brand.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            brand.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            brand.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            scroll.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: footLine.topAnchor, constant: -4),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),

            footLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            footLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            footLine.heightAnchor.constraint(equalToConstant: 1),
            footLine.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -8),

            foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
    }

    // MARK: - 重建

    func render(boards: [Board], active: String, apps: [AppEntry], status: Hub.Status, lastRefresh: Date?) {
        brandName.stringValue = boards.first { $0.id == active }?.name ?? "工作台"
        brandDot.on = status.isOnline
        brandDot.toolTip = status.text
        timeLabel.stringValue = lastRefresh.map { Self.hhmm.string(from: $0) } ?? ""
        menuActions.removeAll()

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
            append(tx(status.isOnline ? "没读到插件清单" : "中台没连上", size: 11, color: T.tx3))
        }
        for app in apps {
            append(appRow(app))
        }
    }

    /// 加一行：先入栈再加宽度约束 —— 反了就是「两边没有共同祖先」，AppKit 直接报错不排版
    private func append(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
    }

    private static let hhmm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private func cap(_ text: String) -> NSView {
        let l = tx(text, size: 10.5, weight: .semibold, color: T.tx3)
        let box = NSView()
        box.translatesAutoresizingMaskIntoConstraints = false
        l.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            l.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
            l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3)
        ])
        return box
    }

    private func boardRow(_ b: Board, active: String) -> NSView {
        let on = b.id == active
        let row = RowView(height: 28)
        row.highlight = on
        row.onClick = { [weak self] in self?.onSelectBoard?(b.id) }

        let mark = iconView("square.grid.2x2", size: 11, color: on ? T.accent : T.tx3)
        let name = tx(b.name, size: 12, weight: on ? .semibold : .regular, color: on ? T.accent : T.tx)
        var views: [NSView] = [mark, name]
        if !b.cards.isEmpty {
            views.append(spacer())
            views.append(tx("\(b.cards.count)", size: 10, color: T.tx3, mono: true))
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
        let row = RowView(height: 27)
        row.onClick = { [weak self] in self?.onNewBoard?() }
        row.fill([iconView("plus", size: 9), tx("新建工作台", size: 11.5, color: T.tx3)])
        return row
    }

    private func appRow(_ app: AppEntry) -> NSView {
        let row = RowView(height: 27)
        row.onClick = { [weak self] in self?.onOpenApp?(app) }
        row.toolTip = app.note ?? app.name

        let initial = String(app.name.prefix(1))
        let badge = tx(initial, size: 10, weight: .medium, color: T.tx2)
        badge.alignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        let badgeBox = PanelView()
        badgeBox.fill = T.lineSoft
        badgeBox.border = nil
        badgeBox.radius = 4.5
        badgeBox.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badge)
        NSLayoutConstraint.activate([
            badgeBox.widthAnchor.constraint(equalToConstant: 17),
            badgeBox.heightAnchor.constraint(equalToConstant: 17),
            badge.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor)
        ])

        var views: [NSView] = [badgeBox, tx(app.name, size: 12)]
        if let port = app.port, port > 0 {
            views.append(spacer())
            views.append(DotView(on: app.up ?? false))
        }
        row.fill(views)
        return row
    }

    private func item(_ title: String, _ action: MenuAction) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        i.target = action
        return i
    }
}

/// NSMenuItem 只能存 target/action，用这个小对象把闭包挂上去（SidebarView 每次重建都留一份强引用）
final class MenuAction: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}
