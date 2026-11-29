import AppKit

/// 主区：顶栏（问候 / 四个数 / 状态 / 加卡 / 刷新）+ 卡片网格。
/// 布局是「自适应两列」，卡片自己撑高度；点日期不再有今日条那种时间轴 —— 那是 P2 的事。
@MainActor
final class BoardArea: NSView {

    var onAddCards: (() -> Void)?
    var onRefresh: (() -> Void)?

    private let greet = tx("", size: 14, weight: .semibold)
    private let dateLine = tx("", size: 11, color: T.tx3, mono: true)
    private let kpiBox = NSStackView()
    private let statusDot = DotView(on: false)
    private let statusLabel = tx("", size: 10.5, color: T.tx3)
    private let scroll = NSScrollView()
    private let content = NSStackView()
    private var lastWidth: CGFloat = 0
    private var cardMenuActions: [MenuAction] = []
    private var didFirstLayout = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = T.page.cgColor

        kpiBox.orientation = .horizontal
        kpiBox.spacing = 14
        kpiBox.alignment = .centerY

        let add = iconButton("plus.rectangle.on.rectangle", tip: "往这块板加卡片") { [weak self] in self?.onAddCards?() }
        let refresh = iconButton("arrow.clockwise", tip: "刷新数据") { [weak self] in self?.onRefresh?() }

        let pill = PanelView()
        pill.fill = T.lineSoft
        pill.border = nil
        pill.radius = 9
        pill.translatesAutoresizingMaskIntoConstraints = false
        let pillStack = hstack([statusDot, statusLabel], spacing: 5)
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pillStack)
        NSLayoutConstraint.activate([
            pillStack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 9),
            pillStack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -9),
            pillStack.topAnchor.constraint(equalTo: pill.topAnchor, constant: 3),
            pillStack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -3)
        ])

        let left = vstack([greet, dateLine], spacing: 1)
        let bar = hstack([left, spacer(), kpiBox, spacer(), pill, add, refresh], spacing: 12)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = T.lineSoft.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = T.gap
        content.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 20, right: 16)
        content.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            line.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 11),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),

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

    private func iconButton(_ symbol: String, tip: String, action: @escaping () -> Void) -> NSView {
        let b = BlockButton("") { action() }
        b.title = ""
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        b.contentTintColor = T.tx2
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }

    // MARK: - 重建

    func render(hub: Hub, store: BoardStore) {
        greet.stringValue = Self.greeting()
        dateLine.stringValue = Self.dateFormatter.string(from: Date())
        statusDot.on = hub.status.isOnline
        statusLabel.stringValue = hub.status.text

        if kpiBox.arrangedSubviews.isEmpty {
            for (value, label) in [("", "待办"), ("", "行程"), ("", "流水"), ("", "入库")] {
                let v = tx(value, size: 12.5, weight: .semibold, mono: true)
                let l = tx(label, size: 11.5, color: T.tx3)
                kpiBox.addArrangedSubview(hstack([v, l], spacing: 4))
            }
        }
        let numbers = ["\(hub.openTodos.count)",
                       "\(hub.events.filter { !$0.done }.count)",
                       "\(hub.flow?.counts?.items ?? 0)",
                       "\(hub.dash?.files?.inbox ?? 0)"]
        for (i, view) in kpiBox.arrangedSubviews.enumerated() {
            if let stack = view as? NSStackView, let first = stack.arrangedSubviews.first as? NSTextField {
                first.stringValue = i < numbers.count ? numbers[i] : ""
            }
        }

        let origin = scroll.contentView.bounds.origin
        for v in content.arrangedSubviews {
            content.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let cards = store.cards(of: store.active)
        if !hub.status.isOnline && hub.dash == nil {
            content.addArrangedSubview(notice("连不上中台", hub.status.text))
        } else if cards.isEmpty {
            content.addArrangedSubview(notice("「\(store.activeBoard.name)」还是空的",
                                              "点右上角那颗＋，从卡片目录里挑这张板要摆的卡。"))
        } else {
            // 两列 masonry：每列一条独立的竖栈，卡片按序号分到左右。
            // 按行排（hstack）会让矮的那张跟着高的一起拉出大片空白，第一版就是那样。
            if bounds.width > 1020 {
                let left = columnStack(), right = columnStack()
                let row = hstack([left, right], spacing: T.gap, align: .top)
                row.distribution = .fillEqually
                content.addArrangedSubview(row)
                row.translatesAutoresizingMaskIntoConstraints = false
                row.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32).isActive = true
                for (i, id) in cards.enumerated() {
                    let col = i % 2 == 0 ? left : right
                    let card = makeCard(id: id, hub: hub)
                    col.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
                    attachCardMenu(card, id: id, store: store)
                }
            } else {
                for id in cards {
                    let card = makeCard(id: id, hub: hub)
                    content.addArrangedSubview(card)
                    card.translatesAutoresizingMaskIntoConstraints = false
                    card.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32).isActive = true
                    attachCardMenu(card, id: id, store: store)
                }
            }
        }

        // 重建之后把滚动位置放回去，别让 60 秒一次的刷新把用户弹回顶上
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// 宽度一变（首次布局 / 拖窗口）就重排。用「记住上次宽」而不是一次性开关：
    /// 首次 layout() 时 clipView 还没量出来，一次性开关会把唯一一次机会用掉，页面就一直空着。
    private var lastClipWidth: CGFloat = 0
    override func layout() {
        super.layout()
        let w = bounds.width
        if w > 200, abs(w - lastClipWidth) > 1 {
            lastClipWidth = w
            needsRender?()
        }
    }

    /// 窗口宽度跨过两列/一列的分界才重排（拖动窗口时不抖）
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let crossed = (lastWidth > 1020) != (newSize.width > 1020)
        lastWidth = newSize.width
        if crossed { needsRender?() }
    }

    var needsRender: (() -> Void)?

    /// 卡片的右键菜单：挪位置 / 从这块板拿掉（对齐网页版编辑态那套动作）
    private func attachCardMenu(_ card: NSView, id: String, store: BoardStore) {
        let up = MenuAction { [weak store] in store?.move(id, by: -1, in: store?.active ?? "") }
        let down = MenuAction { [weak store] in store?.move(id, by: 1, in: store?.active ?? "") }
        let del = MenuAction { [weak store] in
            guard let store else { return }
            store.remove(id, from: store.active)
        }
        cardMenuActions += [up, down, del]
        let menu = NSMenu()
        for (title, act) in [("上移", up), ("下移", down)] {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
            item.target = act
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let item = NSMenuItem(title: "从这块板移除", action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = del
        menu.addItem(item)
        card.menu = menu
        // 每次重画都换一批 action，老的释放掉
        if cardMenuActions.count > 60 { cardMenuActions.removeFirst(30) }
    }

    private func columnStack() -> NSStackView {
        let s = NSStackView()
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = T.gap
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    private func notice(_ title: String, _ sub: String) -> NSView {
        let box = PanelView()
        box.fill = T.page
        box.border = nil
        box.translatesAutoresizingMaskIntoConstraints = false
        let body = vstack([tx(title, size: 14, weight: .medium),
                           tx(sub, size: 12, color: T.tx3, lines: 3)], spacing: 6)
        body.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: box.topAnchor, constant: 60),
            body.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -60),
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
        f.dateFormat = "M月d日 EEEE"
        return f
    }()
}
