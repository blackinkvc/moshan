import AppKit

/// 卡片的外套：真正装内容、也承载「改大小」这一层交互。
///
/// 为什么要有这一层而不是直接摆 panel：
/// 1. 高度要能被外部拉高，所以高度约束挂在这层；
/// 2. 手柄得浮在卡片右下角、悬停才出现；
/// 3. 拖拽时只动这一个约束，卡片内部布局不用重建 —— 跟手、不闪。
@MainActor
final class CardBox: NSView {

    /// 拖拽松手后回传：最终高度 + 整段拖拽的水平位移（>0 向右）。
    /// 高度由 CardBox 自己跟手改；宽度要重排整行，交给 BoardArea 松手时一次做。
    var onResizeEnd: ((CGFloat, CGFloat) -> Void)?

    private let card: NSView
    private let grip = ResizeGrip()
    private var heightC: NSLayoutConstraint!
    private var hover = false
    /// 「调整大小」模式下：手柄常显、卡片描一圈淡紫边，眼睛一看就知道现在能拖
    private var pinned = false
    /// 这一段拖拽里水平方向累计走了多少（松手时才决定要不要换宽度）
    private var dragDX: CGFloat = 0

    /// `minHeight` 来自存档里的档位；0 交给内容自己决定
    init(card: NSView, minHeight: CGFloat) {
        self.card = card
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let h = minHeight > 0 ? max(minHeight, CardH.floor) : CardH.floor
        heightC = heightAnchor.constraint(greaterThanOrEqualToConstant: h)

        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.alphaValue = 0
        grip.toolTip = "拖右下角自由改大小（左右改宽度、上下改高度）"
        grip.onStep = { [weak self] dy, dx in
            self?.dragDX += dx
            self?.stepHeight(dy)
        }
        grip.onCommit = { [weak self] in self?.commitHeight() }
        addSubview(grip)

        NSLayoutConstraint.activate([
            heightC,
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),

            grip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            grip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            grip.widthAnchor.constraint(equalToConstant: 24),
            grip.heightAnchor.constraint(equalToConstant: 24)
        ])

        // 平时悬停整张卡才亮手柄；「调整大小」模式下常显（见 pinGrip）
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        updateGripAlpha()
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        updateGripAlpha()
    }

    /// 「调整大小」模式：手柄常显，整屏卡都能直接拖，不用一张张悬停
    func pinGrip(_ on: Bool) {
        pinned = on
        grip.lit = on
        updateGripAlpha()
    }

    /// 自测用：手柄当前不透明度（验证常显有没有真的生效）
    var debugGripAlpha: CGFloat { grip.alphaValue }

    private func updateGripAlpha() {
        let show = pinned || hover || grip.dragging
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            grip.animator().alphaValue = show ? (pinned ? 0.95 : 0.85) : 0
        }
    }

    // MARK: - 拖拽

    /// 每帧把高度约束往前推一点，并立刻重排 —— 卡片内容跟着走，不需要重建
    private func stepHeight(_ delta: CGFloat) {
        let target = max(CardH.floor, heightC.constant + delta)
        guard abs(target - heightC.constant) > 0.5 else { return }
        heightC.constant = target
        superview?.layoutSubtreeIfNeeded()
    }

    /// 松手：高度吸附到最近的档位（离得远就保持原值，用户拖到哪就是哪）；
    /// 水平位移一起交给外面 —— 改宽度要重排整行，不能在拖拽过程中做
    private func commitHeight() {
        let raw = heightC.constant
        let snapped = CardH.all.min { abs($0 - raw) < abs($1 - raw) } ?? raw
        let final = abs(snapped - raw) < 46 ? snapped : raw
        let dx = dragDX
        dragDX = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heightC.animator().constant = final
            superview?.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            self?.onResizeEnd?(final, dx)
        }
        updateGripAlpha()
    }

    /// 菜单改档位时用：不拖拽，直接动画到目标高度
    func animate(toHeight h: CGFloat) {
        let target = h > 0 ? max(h, CardH.floor) : CardH.floor
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heightC.animator().constant = target
            superview?.layoutSubtreeIfNeeded()
        }
    }
}

/// 右下角那个两条斜线的手柄。只认自己的鼠标事件，拖出卡片外也照样跟手
/// （所以用 `nextEvent` 轮询而不是靠 mouseDragged 的局部坐标）。
@MainActor
final class ResizeGrip: NSView {
    /// (往下拖多少, 往右拖多少) —— 两个方向都报，宽度由外面松手时决定
    var onStep: ((CGFloat, CGFloat) -> Void)?
    var onCommit: (() -> Void)?
    private(set) var dragging = false
    /// 调整模式下把角标画实：淡紫底 + 主色斜线，一眼能看见「这里能拖」
    var lit = false { didSet { needsDisplay = true } }
    private var last = NSPoint.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func draw(_ dirtyRect: NSRect) {
        // 调整模式下先垫一块淡紫圆角，浅灰斜线贴在白卡角上太不显眼
        if lit {
            let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2),
                                  xRadius: 6, yRadius: 6)
            T.priSoft.setFill()
            bg.fill()
        }
        let base = lit ? T.pri : T.text3
        let color = base.withAlphaComponent(dragging ? 1 : (lit ? 0.9 : 0.6))
        color.setStroke()
        // 三条递增的 45° 线（标准的「可缩放」记号）：原来两条太短，
        // 放大到 24 的块里几乎看不见
        for d in [5.0, 9.0, 13.0] {
            let p = NSBezierPath()
            p.lineWidth = 1.5
            p.lineCapStyle = .round
            p.move(to: NSPoint(x: bounds.maxX - d, y: bounds.minY + 4))
            p.line(to: NSPoint(x: bounds.maxX - 4, y: bounds.minY + d))
            p.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        last = NSEvent.mouseLocation
        needsDisplay = true
        // 自绘一帧，让手柄先变深再开始跟手
        displayIfNeeded()
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let p = NSEvent.mouseLocation
            let dy = last.y - p.y          // 屏幕坐标向上为正 → 往下拖是正数，高度加
            let dx = p.x - last.x          // 往右拖是正数
            last = p
            onStep?(dy, dx)
        }
        dragging = false
        needsDisplay = true
        onCommit?()
    }
}
