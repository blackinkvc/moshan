import AppKit

/// 网页页自述的一组只读信息（右栏用）。
///
/// 页面里写 `<script type="application/json" id="moshan-rail">`：
/// `{"about":"这个插件是干嘛的","panels":[{"title":"设备与连接",
///   "rows":[["机型","Kindle Paperwhite 11"],["设备在线","在线"]]}]}`
///
/// 为什么让页面自己报：各插件要显示的字段根本不一样（Kindle 有「USB 插线」，
/// Divoom 有「MAC / 推送帧数」），宿主维护一份对照表迟早对不上。
/// 这份 JSON 网页版和原生版读同一份，改插件不用动宿主。
struct RailPanel {
    let title: String
    let rows: [(String, String)]
}

/// 右栏「卡片抽屉」。旧版网页右侧那一条 —— 一屏能看到这块板装了哪些卡、
/// 还能往里面添什么。没有它，加卡只能走顶部那颗＋弹一个勾选窗，太笨。
///
/// 两段：**本页卡片**（点右侧 ✕ 拿掉）+ **可加**（点即加入，整行都是热区）。
@MainActor
final class CardRail: NSView {

    var onAdd: ((String) -> Void)?
    var onRemove: ((String) -> Void)?
    /// 钉住 / 拔钉（右栏这一行也能钉 —— 坐标由板那边按卡片当前格子算）
    var onPin: ((String) -> Void)?

    private let stack = NSStackView()
    private let scroll = NSScrollView()
    private let countLabel = tx("", size: 10.5, color: T.text3, mono: true)
    /// 右栏标题。工作台是「本页卡片」；进插件页换成插件自己的名字 ——
    /// 网页页右栏现在不止有卡片（还有设备信息），再挂「本页卡片」名不副实。
    private let titleLabel = tx("本页卡片", size: 11, weight: .semibold, color: T.text3)
    private let editButton = NSButton(title: "编辑", target: nil, action: nil)

    /// 编辑态：只有这时候才出现 ✕ 和「可加」区。
    /// 平时右栏就是一张目录，一眼看完本页有什么，不会满屏红叉。
    private var editing = false
    private weak var store: BoardStore?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = T.side.cgColor

        editButton.target = self
        editButton.action = #selector(toggleEdit)
        editButton.isBordered = false
        editButton.font = T.font(11, .medium)
        editButton.contentTintColor = T.pri
        editButton.title = editing ? "完成" : "编辑"
        editButton.contentTintColor = editing ? T.ok : T.pri
        editButton.translatesAutoresizingMaskIntoConstraints = false
        let head = hstack([titleLabel, spacer(), countLabel, editButton], spacing: 8)
        head.translatesAutoresizingMaskIntoConstraints = false
        addSubview(head)

        let headLine = hairline(T.lineSoft)
        addSubview(headLine)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 16, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: topAnchor, constant: 14 + T.titlebar),
            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),

            headLine.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 10),
            headLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            headLine.trailingAnchor.constraint(equalTo: trailingAnchor),

            scroll.topAnchor.constraint(equalTo: headLine.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor)
        ])
    }

    // MARK: - 编辑态

    @objc private func toggleEdit() {
        editing.toggle()
        editButton.title = editing ? "完成" : "编辑"
        editButton.contentTintColor = editing ? T.ok : T.pri
        if let store { render(store: store) }
    }

    // MARK: - 重建

    /// 插件页（巡检 / Agent 监控 / 智能设备）开着时：列**这一页**的卡。
    ///
    /// 这列以前永远挂着当前板的 17 条 —— 进巡检页还写着「待办 / 记账 / 备忘」，
    /// 等于告诉用户这一页有这些东西（2026-12-03 用户：「要根据实际情况来」）。
    /// 插件页的卡是固定的，所以没有「编辑」也没有 ✕，就是一张目录。
    /// `about` 来自插件清单的 `note`（一句「这个插件是干嘛的」），
    /// 原生页读不到网页那份 JSON，只能走这里 —— 右栏顶上那栏不能只有网页页有。
    func render(plugin: PluginPage, about: String = "") {
        self.store = nil
        editing = false
        editButton.isHidden = true
        editButton.title = "编辑"
        let ids = plugin.cardKeys
        titleLabel.stringValue = Self.pageName(plugin)
        countLabel.stringValue = "\(ids.count) 张"
        clearStack()

        if !about.isEmpty { append(para(about)) }
        for id in ids { append(row(id: id, added: true, title: plugin.label(id))) }
        fadeIn()
    }

    /// 中台自己的页面（`?v=ops` / `?v=host`）走网页内嵌时，右栏照样要列**这一页**的卡。
    ///
    /// 2026-12-03：巡检 / Agent 监控退回网页版之后，`render(plugin:)` 就用不上了
    /// （没有那个页面对象），但这一列不能退回「当前板的 17 条」—— 那等于说
    /// 巡检页里有「待办 / 记账 / 备忘」。卡名从 `CardCatalog` 取，跟网页版同一套中文名。
    func render(page ids: [String], name: String) {
        self.store = nil
        editing = false
        editButton.isHidden = true
        editButton.title = "编辑"
        countLabel.stringValue = "\(ids.count) 张"
        clearStack()

        append(cap("这一页 · \(name)"))
        for id in ids { append(row(id: id, added: true)) }
        fadeIn()
    }

    /// 网页页（插件页 / dash 的 `?v=` 页）：**自我介绍 + 清单**都由页面自己给。
    ///
    /// 三样东西都是页面自述，宿主不猜（2026-12-09）：
    ///   · `about`  这个插件是干嘛的，一段话，摆在右栏最上面；
    ///   · `panels` 只读信息面板（设备与连接 / 显示设置…），键值行；
    ///   · `ids`    这一页有哪几块，点一行滚过去（`data-card`/`data-title`）。
    ///
    /// 为什么信息面板也搬进右栏：插件页左中右三栏挤在一格里，右栏反而是空的。
    /// 「设备在线 / 拉图帧数」这种看一眼就走的量，留在页面里只是占地。
    /// 页面写 `<script type="application/json" id="moshan-rail">` 就能有
    /// （见 `InHubWebView.railJS`），两个插件共用同一套，加第三个插件不用改宿主。
    func render(web name: String, about: String = "", panels: [RailPanel] = [],
                ids: [(id: String, title: String)],
                onPick: ((String) -> Void)?, loading: Bool = false) {
        self.store = nil
        editing = false
        editButton.isHidden = true
        editButton.title = "编辑"
        titleLabel.stringValue = name
        countLabel.stringValue = ids.isEmpty ? (panels.isEmpty ? "" : "\(panels.count) 组")
                                            : "\(ids.count) 张"
        clearStack()

        // ① 插件是干嘛的：一段就够，别写说明书。
        if !about.isEmpty { append(para(about)) }

        // ② 只读面板：一组标题 + 若干键值行。
        for p in panels {
            append(cap(p.title))
            for (k, v) in p.rows { append(kv(k, v)) }
        }

        // ③ 本页卡片（能滚过去的那种）。没有就整段不出现 —— 空标题最碍眼。
        if !ids.isEmpty { append(cap("本页卡片 · \(ids.count)")) }
        if ids.isEmpty && panels.isEmpty {
            append(pad(tx(loading ? "正在读这一页…" : "这一页没有自述卡片",
                          size: 11.5, color: T.text3, lines: 2)))
        }
        for it in ids {
            append(row(id: it.id, added: true, title: it.title,
                       onClick: onPick.map { f in { f(it.id) } }))
        }
        fadeIn()
    }

    /// 一段说明文字（右栏最上面那栏）。左内边距跟 `cap` 对齐，行距给 2。
    private func para(_ text: String) -> NSView {
        let l = tx(text, size: 11.5, color: T.text2, lines: 0)
        l.preferredMaxLayoutWidth = 168
        let box = NSView()
        l.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
            l.topAnchor.constraint(equalTo: box.topAnchor, constant: 0),
            l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8)
        ])
        return box
    }

    /// 键值行：左边灰标签、右边深值。值太长（IP、URL）时折成上下两行，
    /// 右栏只有 200pt 宽，硬挤一行会把键也挤没。
    private func kv(_ k: String, _ v: String) -> NSView {
        let value = v.isEmpty ? "—" : v
        let box = NSView()
        let kl = tx(k, size: 11.5, color: T.text3)
        let vl = tx(value, size: 11.5, color: T.text2)
        vl.alignment = .right
        vl.toolTip = value
        vl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        kl.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        kl.translatesAutoresizingMaskIntoConstraints = false
        vl.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(kl)
        box.addSubview(vl)

        let stacked = value.count > 17      // 长了就上下排，别把键挤成「Kind…」
        var cs: [NSLayoutConstraint] = [
            kl.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            kl.topAnchor.constraint(equalTo: box.topAnchor, constant: 2),
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
        ]
        if stacked {
            cs += [
                vl.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
                vl.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
                vl.topAnchor.constraint(equalTo: kl.bottomAnchor, constant: 0),
                vl.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
            ]
        } else {
            cs += [
                vl.leadingAnchor.constraint(greaterThanOrEqualTo: kl.trailingAnchor, constant: 8),
                vl.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
                vl.centerYAnchor.constraint(equalTo: kl.centerYAnchor),
                vl.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -2),
            ]
        }
        NSLayoutConstraint.activate(cs)
        return box
    }

    func render(store: BoardStore) {
        self.store = store
        titleLabel.stringValue = "本页卡片"
        editButton.isHidden = false
        let board = store.active
        let cards = store.cards(of: board)
        let available = store.available(for: board)
        countLabel.stringValue = "\(cards.count) 张"

        clearStack()

        if cards.isEmpty {
            append(pad(tx(editing ? "空的，从下面挑一张" : "这张板还没有卡片，点「编辑」添加",
                          size: 11.5, color: T.text3, lines: 2)))
        }
        for id in cards {
            append(row(id: id, added: true))
        }

        if editing {
            append(cap("可加 · \(available.count)"))
            if available.isEmpty {
                append(pad(tx("全部卡片都摆上了", size: 11.5, color: T.text3)))
            }
            for id in available {
                append(row(id: id, added: false))
            }
        }
        fadeIn()
    }

    private func clearStack() {
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    /// 切换编辑态 / 增删卡片时短淡入，别让列表硬切
    private func fadeIn() {
        stack.animator().alphaValue = 0.45
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            stack.animator().alphaValue = 1
        }
    }

    /// 插件页叫什么：类名不够人话，按页面拿到左栏里那个名字
    private static func pageName(_ p: PluginPage) -> String {
        switch p {
        case is InspectPage: return "系统巡检"
        case is HostworkPage: return "Agent 监控"
        case is DevicesPage: return "智能设备"
        default: return String(describing: type(of: p))
        }
    }

    /// 入栈统一走这里：宽度绑到 stack 上（-12 是左右各 6 的内边距）。
    /// 漏了这条，行会按「内容固有宽度」缩成 0 —— 一屏就只剩下一堆空行。
    private func append(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
    }

    private func pad(_ v: NSView) -> NSView {
        let box = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            v.topAnchor.constraint(equalTo: box.topAnchor, constant: 2),
            v.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: 20)
        ])
        return box
    }

    private func cap(_ text: String) -> NSView {
        let l = tx(text, size: 10.5, weight: .semibold, color: T.text3)
        let box = NSView()
        l.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            l.topAnchor.constraint(equalTo: box.topAnchor, constant: 14),
            l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -5)
        ])
        return box
    }

    /// 自测：行尾那颗 ✕ 到底能不能点到。
    /// 打印 `RowView -> HoverGlyph` 才算修好；打印 `RowView -> RowView` 就是又被整行热区吞了。
    func selfTestHit() -> String {
        if !editing { setEditingForTest() }
        // 刚重建完还没跑 layout，所有 frame 都是 0 —— 先排一次版再量
        layoutSubtreeIfNeeded()
        for row in stack.arrangedSubviews {
            for sub in row.subviews {
                for glyph in sub.subviews where glyph is HoverGlyph {
                    // hitTest 收的是「父视图坐标系」的点，别拿行自己的坐标去喂它
                    let inRow = row.convert(NSPoint(x: glyph.frame.midX, y: glyph.frame.midY),
                                            from: glyph.superview)
                    let hit = row.hitTest(row.convert(inRow, to: row.superview))
                    let name = hit.map { String(describing: type(of: $0)) } ?? "nil"
                    return "row=\(type(of: row)) glyph=(\(Int(glyph.frame.width))x\(Int(glyph.frame.height))) hit=\(name)"
                }
            }
        }
        return "没找到 ✕（editing=\(editing)）"
    }

    /// 自测用：直接进编辑态（截图要看那两颗「钉住 / 删除」）
    func selfTestEditing() {
        if !editing { setEditingForTest() }
    }

    private func setEditingForTest() {
        editing = true
        if let store { render(store: store) }
    }

    private func row(id: String, added: Bool, title: String? = nil,
                     onClick: (() -> Void)? = nil) -> NSView {
        let label = title ?? CardCatalog.title(id)
        let row = RowView(height: 28)
        row.toolTip = added ? "\(label) · 点右侧 ✕ 拿掉" : "\(label) · 点一下加到本页"
        if let onClick {
            row.toolTip = "\(label) · 点一下滚过去"
            row.onClick = onClick
        } else if added {
            row.onClick = nil
        } else {
            row.onClick = { [weak self] in self?.onAdd?(id) }
        }

        let mark = iconView(CardCatalog.icon(id), size: 11, color: added ? T.text2 : T.text3)
        let name = tx(label, size: 12, color: added ? T.text2 : T.text3)
        name.lineBreakMode = .byTruncatingTail
        var views: [NSView] = [mark, name, spacer()]
        if editing {
            if added {
                // 两颗文字按钮，照网页版插件面板里那颗「删除」：
                // 有边框、hover 才上色，删除要点两下（第一次变「真的删」），
                // 免得在这么窄的一列里一滑手就把卡拿掉。
                let board = store?.active ?? ""
                let isPinned = store?.isPinned(id, in: board) ?? false
                let pin = RailBtn(isPinned ? "已钉" : "钉住",
                                  tint: T.pri, active: isPinned,
                                  tip: isPinned ? "取消钉住，位置交回自动排位"
                                                : "钉住：别的卡怎么挪，它都待在这个位置")
                pin.onTap = { [weak self] in self?.onPin?(id) }
                let del = RailBtn("删除", tint: T.bad, tip: "从本页拿掉（上面「可加」里能加回来）")
                del.onTap = { [weak self, weak del] in
                    guard let self, let del else { return }
                    if del.active { self.onRemove?(id) } else {
                        del.active = true
                        del.setTitle("真的删")
                    }
                }
                views.append(pin)
                views.append(del)
            } else {
                views.append(HoverGlyph("plus", tint: T.pri, base: 0.5))
            }
        }
        row.fill(views, spacing: 7)
        return row
    }
}

/// 行尾那颗小图标：平时很淡，鼠标进到行里才亮起来 —— 一屏十几个灰 ✕ 太吵。
/// 打上 `RowInlineClickable` 才能在整行热区里抢到点击（否则点它等于点这一行）。
@MainActor
final class HoverGlyph: NSView, RowInlineClickable {
    var onClick: (() -> Void)?
    private let base: CGFloat
    private let image: NSImageView

    init(_ symbol: String, tint: NSColor, base: CGFloat = 0.22) {
        self.base = base
        image = NSImageView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold))
        image.contentTintColor = tint
        image.alphaValue = base
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16),
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            image.animator().alphaValue = 1
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            image.animator().alphaValue = base
        }
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// 右栏编辑态行尾那颗文字按钮：「钉住 / 删除」。
///
/// 照网页版插件面板 `.pl-row .del` —— 有框、字小、hover 才上色。
/// 原来这里只是一颗很淡的 ✕ 图标：一屏十几颗灰叉太吵，也读不出是「删除」还是「收起」。
/// 打 `RowInlineClickable` 才能在整行热区里抢到点击（否则点它等于点这一行）。
@MainActor
final class RailBtn: NSView, RowInlineClickable {
    var onTap: (() -> Void)?
    /// 删除的二次确认 / 钉住的常亮，都靠这一位
    var active = false { didSet { refresh() } }

    private let label = NSTextField(labelWithString: "")
    private let tint: NSColor
    private var hover = false

    init(_ title: String, tint: NSColor, active: Bool = false, tip: String) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = tip
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 0.5

        label.stringValue = title
        label.font = T.font(9.5, .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 18)
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
        self.active = active
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    func setTitle(_ s: String) {
        label.stringValue = s
        invalidateIntrinsicContentSize()
        refresh()
    }

    private func refresh() {
        label.textColor = (active || hover) ? tint : T.text3
        let bg: NSColor = active ? tint.withAlphaComponent(0.14)
                        : (hover ? tint.withAlphaComponent(0.08) : .clear)
        layer?.backgroundColor = bg.cgColor
        let edge: NSColor = active ? tint.withAlphaComponent(0.42)
                         : (hover ? tint.withAlphaComponent(0.30) : T.lineSoft)
        layer?.borderColor = edge.cgColor
    }

    override func mouseEntered(with event: NSEvent) { hover = true; refresh() }
    override func mouseExited(with event: NSEvent) { hover = false; refresh() }
    override func mouseDown(with event: NSEvent) { onTap?() }
}
