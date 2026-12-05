import AppKit

/// 卡片的外套：真正装内容、也承载「改大小」这一层交互。
///
/// 这一版是**格子驱动**的：宽高都由 `CardGrid` 按「跨几列 × 跨几行」算好 frame 塞进来，
/// 里面不再有高度约束 —— 所以拖动时可以随便改 frame 做实时预览，松手再落格。
/// 上一版挂的是「高度 >= N」的约束，只能一路往下长，宽度还得等松手重排整行。
@MainActor
final class CardBox: NSView {

    /// 拖拽开始（外面拿它弹尺寸气泡、给卡片描主色边）
    var onResizeBegan: ((RZDir) -> Void)?
    /// 拖拽过程中：(宽, 高) 当前像素尺寸 —— 用于气泡读数
    var onResizeMove: ((CGFloat, CGFloat) -> Void)?
    /// 松手：(宽, 高)。落几列几行交给 CardGrid 换算
    var onResizeEnd: ((CGFloat, CGFloat) -> Void)?
    /// 编辑态右上角那颗钉住
    var onPin: (() -> Void)?
    /// 编辑态右上角那颗删除（从本页拿掉，右栏能加回来）
    var onDelete: (() -> Void)?
    /// 这张卡是不是钉着的（工具条上那颗图钉要常亮）
    var pinned = false {
        didSet { syncPinButton() }
    }
    /// 吸附：把「想要多大」换成「整格多大」再返回。
    /// 网页版 `onResize` 每个 pointermove 都重新 `setCardSize()`，卡片是**跳格**的；
    /// 上一版原生做成「像素自由跟手、松手才落格」，手感反而黏。这里对齐网页版。
    var onSnap: ((CGFloat, CGFloat) -> NSSize)?

    private let card: NSView
    private let handles = ResizeLayer()
    /// 拖动时卡片外面那圈主色边（网页版 `[data-card].rszing` 的 `box-shadow 0 0 0 1.5px var(--pri)`）
    private let ring = NSView()
    private var hover = false
    /// 「调整大小」模式：八向把手在场（默认全透明，鼠标进卡片才淡入 0.55）
    private var adjusting = false
    private var startFrame: NSRect = .zero

    /// 编辑态右上角那排：钉住 / 删除。平时隐身，进调整模式才出来，
    /// 出模式立刻收掉 —— 卡片是天天看的东西，不该常驻两颗按钮。
    private let tools = NSView()
    private var pinBtn: CardToolBtn!
    private var delBtn: CardToolBtn!

    init(card: NSView) {
        self.card = card
        super.init(frame: .zero)
        // frame 由 CardGrid 直接给，不参与 Auto Layout 的尺寸协商
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.wantsLayer = true
        ring.layer?.borderColor = T.pri.cgColor
        ring.layer?.borderWidth = 1.5
        ring.layer?.cornerRadius = T.radius
        ring.isHidden = true
        addSubview(ring)

        addSubview(toolbar())
        // 跟自身相连的两条必须**等 tools 进了视图树**再激活 ——
        // 没有共同祖先时激活跨视图约束，异常会被事件循环吞掉，
        // 症状是整块界面画到一半就停住。
        NSLayoutConstraint.activate([
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            tools.topAnchor.constraint(equalTo: topAnchor, constant: 6)
        ])
        addSubview(handles)

        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),

            ring.leadingAnchor.constraint(equalTo: leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: trailingAnchor),
            ring.topAnchor.constraint(equalTo: topAnchor),
            ring.bottomAnchor.constraint(equalTo: bottomAnchor),

            handles.leadingAnchor.constraint(equalTo: leadingAnchor),
            handles.trailingAnchor.constraint(equalTo: trailingAnchor),
            handles.topAnchor.constraint(equalTo: topAnchor),
            handles.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        handles.onDown = { [weak self] dir in self?.beginDrag(dir) }
        handles.onStep = { [weak self] dir, dx, dy in self?.stepDrag(dir, dx, dy) }
        handles.onUp = { [weak self] _ in self?.endDrag() }

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 编辑态那两颗按钮：钉住 / 删除。
    ///
    /// 位置往右让了 24pt 是**故意的** —— 右上角还有一颗改大小的角把手，
    /// 压上去就拖不动了。底下一层淡卡底 + 0.5 描边：卡片头右侧本来就有字，
    /// 不垫一层压上去会糊成一团。
    private func toolbar() -> NSView {
        pinBtn = CardToolBtn("pin", tint: T.pri,
                             tip: "钉住：别的卡怎么挪，它都待在这个位置")
        pinBtn.onTap = { [weak self] in self?.onPin?() }
        delBtn = CardToolBtn("trash", tint: T.bad,
                             tip: "从本页拿掉（右栏「本页卡片」里能加回来）")
        delBtn.onTap = { [weak self] in self?.onDelete?() }

        let row = hstack([pinBtn, delBtn], spacing: 3)
        row.translatesAutoresizingMaskIntoConstraints = false

        tools.wantsLayer = true
        // 底不透明：卡头右侧本来就有字（「同步 / 新建」那种），
        // 半透明垫上去两边一叠谁也读不清。
        tools.layer?.backgroundColor = T.cardBg.cgColor
        tools.layer?.cornerRadius = 7
        tools.layer?.borderWidth = 0.5
        tools.layer?.borderColor = T.line.cgColor
        tools.layer?.shadowColor = NSColor.black.cgColor
        tools.layer?.shadowOpacity = 0.10
        tools.layer?.shadowRadius = 5
        tools.layer?.shadowOffset = CGSize(width: 0, height: -1)
        tools.isHidden = true
        tools.translatesAutoresizingMaskIntoConstraints = false
        tools.addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: tools.leadingAnchor, constant: 3),
            row.trailingAnchor.constraint(equalTo: tools.trailingAnchor, constant: -3),
            row.topAnchor.constraint(equalTo: tools.topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: tools.bottomAnchor, constant: -3)
        ])
        return tools
    }

    private func syncPinButton() {
        guard pinBtn != nil else { return }
        pinBtn.active = pinned
        pinBtn.setSymbol(pinned ? "pin.fill" : "pin")
        pinBtn.toolTip = pinned
            ? "取消钉住：位置交回自动紧凑"
            : "钉住：别的卡怎么挪，它都待在这个位置"
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        handles.setCardHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        handles.setCardHover(false)
    }

    /// 进/出「调整大小」模式：八个把手在场，但按网页版那样**平时隐身**，
    /// 鼠标进哪张卡、哪张卡的把手才浮出来 —— 常驻的话一屏全是小蓝点，像贴了胶带。
    func setAdjusting(_ on: Bool) {
        adjusting = on
        handles.setEditing(on)
        tools.isHidden = !on
        if on && hover { handles.setCardHover(true) }
    }

    /// 自测用：当前最亮那个把手的不透明度
    var debugHandleAlpha: CGFloat { handles.debugAlpha }
    var debugRects: String { handles.debugRects() }

    func flashHandles() { handles.flash() }

    /// 自测用：跳过合成鼠标，直接走一遍「拖到 w×h」的真实路径
    /// （onSnap 吸附 → 改 frame → onResizeMove 报气泡 + 别的卡让位）
    func selfTestResize(to w: CGFloat, _ h: CGFloat) {
        onResizeBegan?(.se)
        let snapped = onSnap?(w, h) ?? NSSize(width: w, height: h)
        frame = NSRect(x: frame.minX, y: frame.minY, width: snapped.width, height: snapped.height)
        onResizeMove?(snapped.width, snapped.height)
    }

    func selfTestResizeEnd() { onResizeEnd?(frame.width, frame.height) }
    func debugForceShow(_ on: Bool) { handles.debugForceShow(on) }

    // MARK: - 拖拽

    private func beginDrag(_ dir: RZDir) {
        startFrame = frame
        ring.isHidden = false
        superview?.addSubview(self, positioned: .above, relativeTo: nil)   // 拖谁谁在上
        onResizeBegan?(dir)
    }

    /// 拖动中：尺寸**当场吸到整格**（网页版 `setCardSize` 每个 pointermove 都做这件事），
    /// 位置按方向钉住对边 —— 拉左/上边时右（下）边不动，手感才对。
    /// 松手后由 `CardGrid` 按格子重新归位，看着像「吸回格子里」。
    private func stepDrag(_ dir: RZDir, _ dx: CGFloat, _ dy: CGFloat) {
        var w = startFrame.width + (dir.growsRight ? dx : -dx)
        var h = startFrame.height + (dir.growsDown ? dy : -dy)
        w = max(80, w)
        h = max(56, h)
        let snapped = onSnap?(w, h) ?? NSSize(width: w, height: h)
        var x = startFrame.minX
        var y = startFrame.minY
        if dir.growsLeft { x = startFrame.maxX - snapped.width }
        if dir.growsUp { y = startFrame.maxY - snapped.height }
        frame = NSRect(x: x, y: y, width: snapped.width, height: snapped.height)
        onResizeMove?(snapped.width, snapped.height)
    }

    private func endDrag() {
        ring.isHidden = true
        onResizeEnd?(frame.width, frame.height)
        if !hover { handles.setCardHover(false) }
    }
}

/// 编辑态卡片右上角那颗小按钮（钉住 / 删除）。
///
/// 自绘而不是 NSButton：卡片里的按钮要跟这套 20pt 的小方块一致，
/// 系统按钮光调 bezel / 描边就对不齐，且 hover 变色的时机也不听话。
@MainActor
final class CardToolBtn: NSView {
    var onTap: (() -> Void)?
    /// 钉住是个开关：钉着的时候保持高亮，一眼看出这张卡是锁住的
    var active = false { didSet { refresh() } }

    private let tint: NSColor
    private let image = NSImageView()
    private var hover = false

    init(_ symbol: String, tint: NSColor, tip: String) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = tip
        wantsLayer = true
        layer?.cornerRadius = 4.5
        layer?.borderWidth = 0.5

        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    func setSymbol(_ s: String) {
        image.image = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        refresh()
    }

    private func refresh() {
        image.contentTintColor = (active || hover) ? tint : T.text2
        let bg: NSColor = active ? tint.withAlphaComponent(0.16)
                        : (hover ? tint.withAlphaComponent(0.10) : .clear)
        layer?.backgroundColor = bg.cgColor
        let edge: NSColor = active ? tint.withAlphaComponent(0.42)
                         : (hover ? tint.withAlphaComponent(0.32) : T.line)
        layer?.borderColor = edge.cgColor
    }

    override func mouseEntered(with event: NSEvent) { hover = true; refresh() }
    override func mouseExited(with event: NSEvent) { hover = false; refresh() }
    override func mouseDown(with event: NSEvent) { onTap?() }
}
