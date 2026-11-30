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
