import AppKit

/// 主界面装配：左栏 + 主区，一本 Hub 一份 BoardStore，数据变了就重画。
/// 注意：**这里没有任何 WebView** —— P0 那个壳里嵌的网页已经拿掉了。
@MainActor
final class MainViewController: NSViewController {

    private let hub = Hub()
    private let store = BoardStore()
    private let sidebar = SidebarView()
    private let board = BoardArea()

    /// 托盘要跟着「连上没连上」变色，这里把状态透出去
    var onHubChange: ((Bool) -> Void)?
    var isHubOnline: Bool { hub.status.isOnline }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = T.page.cgColor
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        build()
        wire()
        render()
        hub.start()
    }

    private func build() {
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = T.line.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        for v in [sidebar, divider, board] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: T.sidebarWidth),

            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: view.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            board.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            board.topAnchor.constraint(equalTo: view.topAnchor),
            board.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func wire() {
        hub.onChange = { [weak self] in self?.render() }
        store.onChange = { [weak self] in self?.render() }

        sidebar.onSelectBoard = { [weak self] id in self?.store.select(id) }
        sidebar.onNewBoard = { [weak self] in
            guard let self else { return }
            if self.store.create() != nil { self.presentAddCards() }
        }
        sidebar.onRenameBoard = { [weak self] b in self?.presentRename(b) }
        sidebar.onDuplicateBoard = { [weak self] b in self?.store.duplicate(b.id) }
        sidebar.onDeleteBoard = { [weak self] b in
            guard let self, self.store.boards.count > 1 else { return }
            self.store.delete(b.id)
        }
        sidebar.onOpenApp = { app in Self.open(app) }
        sidebar.onWebMode = {
            if let url = MoshanConfig.load().dashURL { NSWorkspace.shared.open(url) }
        }

        board.onAddCards = { [weak self] in self?.presentAddCards() }
        board.onRefresh = { [weak self] in
            Task { await self?.hub.refresh() }
        }
        board.needsRender = { [weak self] in self?.render() }
    }

    func refreshFromMenu() {
        Task { await hub.refresh() }
    }

    private func render() {
        sidebar.render(boards: store.boards,
                       active: store.active,
                       apps: hub.builtin + hub.custom,
                       status: hub.status,
                       lastRefresh: hub.lastRefresh)
        board.render(hub: hub, store: store)
        onHubChange?(hub.status.isOnline)
    }

    // MARK: - 打开插件

    private static func open(_ app: AppEntry) {
        var target: URL?
        if let host = app.host, !host.isEmpty, let port = app.port {
            target = URL(string: "http://\(host):\(port)")
        } else if let port = app.port, port > 0 {
            var path = app.url ?? "/"
            if !path.hasPrefix("/") { path = "/" + path }
            target = URL(string: "http://127.0.0.1:\(port)\(path)")
        }
        if let target { NSWorkspace.shared.open(target) }
    }

    // MARK: - 加卡片

    private func presentAddCards() {
        let boardID = store.active
        let available = store.available(for: boardID)
        let name = store.activeBoard.name

        guard !available.isEmpty else {
            let a = NSAlert()
            a.messageText = "这张板已经把全部卡片都摆上了"
            a.informativeText = "想换一批，可以右键卡片「从这块板移除」。"
            a.addButton(withTitle: "好")
            a.runModal()
            return
        }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        var boxes: [NSButton] = []
        for id in available {
            let title = CardCatalog.title(id) + (CardCatalog.native.contains(id) ? "" : "（待迁移）")
            let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            b.identifier = NSUserInterfaceItemIdentifier(id)
            b.font = T.font(12)
            b.state = .off
            boxes.append(b)
            stack.addArrangedSubview(b)
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 430, height: 320))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = stack
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        let alert = NSAlert()
        alert.messageText = "往「\(name)」加卡片"
        alert.informativeText = "勾选后点「添加」，卡片会加在这块板的末尾。"
        alert.accessoryView = scroll
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            for b in boxes where b.state == .on {
                if let id = b.identifier?.rawValue { store.add(id, to: boardID) }
            }
        }
    }

    // MARK: - 改名

    private func presentRename(_ b: Board) {
        let alert = NSAlert()
        alert.messageText = "重命名工作台"
        alert.informativeText = "名字会显示在左上角和左栏里。"
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = b.name
        field.placeholderString = "工作台"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            store.rename(b.id, to: field.stringValue)
        }
    }
}
