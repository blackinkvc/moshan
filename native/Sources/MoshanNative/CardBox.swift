import AppKit

/// 卡片的外套：真正装内容、也承载「改大小」这一层交互。
///
/// 为什么要有这一层而不是直接摆 panel：
/// 1. 高度要能被外部拉高，所以高度约束挂在这层；
/// 2. 八向把手浮在卡片四周（`ResizeLayer`），只在调整模式里出现；
/// 3. 拖拽时只动这一个约束，卡片内部布局不用重建 —— 跟手、不闪。
@MainActor
final class CardBox: NSView {

    /// 拖拽开始（外面拿它弹尺寸气泡、给卡片描主色边）
    var onResizeBegan: ((RZDir) -> Void)?
    /// 拖拽过程中：(水平累计位移, 当前高度) —— 只用于气泡读数
    var onResizeMove: ((CGFloat, CGFloat) -> Void)?
    /// 松手：(最终高度, 水平累计位移)。宽度要重排整行，交给 BoardArea 一次算
    var onResizeEnd: ((CGFloat, CGFloat) -> Void)?

    private let card: NSView
    private let handles = ResizeLayer()
    /// 拖动时卡片外面那圈主色边（网页版 `[data-card].rszing` 的 `box-shadow 0 0 0 1.5px var(--pri)`）
    private let ring = NSView()
    private var heightC: NSLayoutConstraint!
    private var hover = false
    /// 「调整大小」模式：八向把手在场（默认全透明，鼠标进卡片才淡入 0.55）
    private var adjusting = false

    /// 这一段拖拽的起点高度、水平累计位移
    private var startH: CGFloat = 0
    private var dragDW: CGFloat = 0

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

        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.wantsLayer = true
        ring.layer?.borderColor = T.pri.cgColor
        ring.layer?.borderWidth = 1.5
        ring.layer?.cornerRadius = T.radius
        ring.isHidden = true
        addSubview(ring)

        addSubview(handles)

        NSLayoutConstraint.activate([
            heightC,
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

        // 鼠标进卡片才让把手淡入 —— 跟网页版 `body.editing [data-card]:hover > .rsz` 一致
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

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
        if on && hover { handles.setCardHover(true) }
    }

    /// 自测用：当前最亮那个把手的不透明度（验证「进模式后悬停能浮出来」）
    var debugHandleAlpha: CGFloat { handles.debugAlpha }

    /// 进调整模式时闪一下八个把手，告诉人「这里能拖」
    func flashHandles() { handles.flash() }

    var debugRects: String { handles.debugRects() }

    /// 自测用：直接把手把点亮 / 收掉（绕过悬停）
    func debugForceShow(_ on: Bool) { handles.debugForceShow(on) }

    // MARK: - 拖拽

    private func beginDrag(_ dir: RZDir) {
        startH = heightC.constant
        dragDW = 0
        ring.isHidden = false
        onResizeBegan?(dir)
    }

    /// 每帧把高度约束往前推一点并立刻重排 —— 卡片内容跟着走，不重建。
    /// 宽度只在松手时算：原生这边最宽就两列，中途重排整行会把正在拖的那张卡拆掉。
    private func stepDrag(_ dir: RZDir, _ dx: CGFloat, _ dy: CGFloat) {
        dragDW = dir.growsRight ? dx : -dx
        if dir.changesHeight {
            let dh = dir.growsDown ? dy : -dy
            let target = max(CardH.floor, startH + dh)
            if abs(target - heightC.constant) > 0.5 {
                heightC.constant = target
                superview?.layoutSubtreeIfNeeded()
            }
        }
        onResizeMove?(dragDW, heightC.constant)
    }

    /// 松手：高度吸附到最近的档位（差得远就保持原值，拖到哪就是哪）；
    /// 水平位移一起交给外面 —— 改宽度要重排整行，不能在拖拽过程中做
    private func endDrag() {
        ring.isHidden = true
        let raw = heightC.constant
        let snapped = CardH.all.min { abs($0 - raw) < abs($1 - raw) } ?? raw
        let final = abs(snapped - raw) < 46 ? snapped : raw
        let dw = dragDW
        dragDW = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heightC.animator().constant = final
            superview?.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            self?.onResizeEnd?(final, dw)
        }
        // 松手后指针可能已经在卡片外，把手该退了
        if !hover { handles.setCardHover(false) }
    }

    /// 换工作台 / 重建时用：不拖拽，直接动画到目标高度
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
