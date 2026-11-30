import AppKit

/// 手柄的八个方向，一一对应网页版 `.rsz .rz-*`（`dash-src/js/11-layout.js` 的 `RZ_DIRS`）。
///
/// 网页版那套是 2026-11-20「八改」之后定下来的：四条边各一个、四个角各一个，
/// 边只改一个方向、角同时改宽高。之前原生侧只做了右下角一个斜线角标，
/// 既不是八个把手，也看不出来「上边能拖高、左边能拖宽」—— 这一版照网页版重做。
enum RZDir: CaseIterable {
    case n, s, w, e, nw, ne, sw, se

    var isCorner: Bool { self == .nw || self == .ne || self == .sw || self == .se }
    /// 往右拖会变宽（右边缘、右上角、右下角）
    var growsRight: Bool { self == .e || self == .ne || self == .se }
    /// 往左拖会变宽（左边缘、左上角、左下角）
    var growsLeft: Bool { self == .w || self == .nw || self == .sw }
    var changesWidth: Bool { growsRight || growsLeft }
    var changesHeight: Bool { !changesWidth || isCorner }
    /// 往下拖会变高（下边、右下角、左下角）
    var growsDown: Bool { self == .s || self == .se || self == .sw }
    /// 往上拖会变高（上边、右上角、左上角）
    var growsUp: Bool { self == .n || self == .ne || self == .nw }

    /// 网页版 `RZ_TIP` 的中文口径
    var tip: String {
        switch self {
        case .n: return "拖上边：改高"
        case .s: return "拖下边：改高"
        case .w: return "拖左边：改宽"
        case .e: return "拖右边：改宽"
        case .nw: return "拖左上角：同时改宽高"
        case .ne: return "拖右上角：同时改宽高"
        case .sw: return "拖左下角：同时改宽高"
        case .se: return "拖右下角：同时改宽高"
        }
    }

    /// 系统自带的八向缩放光标。macOS 15 才有 `frameResize(position:directions:)`，
    /// 之前只有上下 / 左右两种，对角就退回十字 —— 比指错方向好。
    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            switch self {
            case .n: return NSCursor.frameResize(position: .top, directions: .all)
            case .s: return NSCursor.frameResize(position: .bottom, directions: .all)
            case .w: return NSCursor.frameResize(position: .left, directions: .all)
            case .e: return NSCursor.frameResize(position: .right, directions: .all)
            case .nw: return NSCursor.frameResize(position: .topLeft, directions: .all)
            case .ne: return NSCursor.frameResize(position: .topRight, directions: .all)
            case .sw: return NSCursor.frameResize(position: .bottomLeft, directions: .all)
            case .se: return NSCursor.frameResize(position: .bottomRight, directions: .all)
            }
        }
        switch self {
        case .n, .s: return .resizeUpDown
        case .w, .e: return .resizeLeftRight
        default: return .crosshair
        }
    }
}

/// 一个把手。**看得见的那一笔画在 view 里，命中区是整块 view** ——
/// 跟网页版「`i` 只当命中区、视觉画在 `::before`」是一个意思：
/// 14pt 厚的命中区不用瞄得准，视觉只有 30×3 的圆头短棒 / 9pt 的小圆点。
@MainActor
final class ResizeHandle: NSView {
    let dir: RZDir

    /// 按下 / 每帧位移（dx 向右为正、dy **向下**为正）/ 松手
    var onDown: ((RZDir) -> Void)?
    var onStep: ((RZDir, CGFloat, CGFloat) -> Void)?
    var onUp: ((RZDir) -> Void)?

    private(set) var dragging = false
    private var hovering = false
    /// 角上的圆点：平时白心蓝圈，指针压上去 / 拖动中变实心
    private var lit = false { didSet { needsDisplay = true } }

    init(_ dir: RZDir) {
        self.dir = dir
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = dir.tip
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: dir.cursor)
    }

    override func draw(_ dirtyRect: NSRect) {
        if dir.isCorner {
            // 白心 + 1.5pt 蓝圈的小圆点（网页版注释：比蓝方块干净，不抢卡片内容）
            let d: CGFloat = 9
            let r = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
            (lit ? T.pri : T.cardBg).setFill()
            NSBezierPath(ovalIn: r).fill()
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            T.pri.setStroke()
            ring.stroke()
        } else {
            // 边条：26×3（这里按原生 30×3）的圆头短棒，压在内侧
            let len: CGFloat = 30, th: CGFloat = 3
            let r = (dir == .n || dir == .s)
                ? NSRect(x: (bounds.width - len) / 2, y: (bounds.height - th) / 2, width: len, height: th)
                : NSRect(x: (bounds.width - th) / 2, y: (bounds.height - len) / 2, width: th, height: len)
            T.pri.setFill()
            NSBezierPath(roundedRect: r, xRadius: th / 2, yRadius: th / 2).fill()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        lit = true
        fade(1)
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        if !dragging { lit = false }
    }

    /// 拖动中不跟手做动画，直接给到位 —— 不然指针和视觉差半拍
    func fade(_ v: CGFloat) {
        guard !dragging else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = v
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        lit = true
        alphaValue = 1
        dir.cursor.set()
        onDown?(dir)

        // 用 `nextEvent` 轮询而不是靠 mouseDragged 的局部坐标：拖到卡片外、甚至拖出
        // 滚动区也照样跟手，不会因为鼠标离开这个 view 就断线。
        let start = NSEvent.mouseLocation
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let p = NSEvent.mouseLocation
            onStep?(dir, p.x - start.x, start.y - p.y)   // 屏幕坐标 y 向上 → 换成「向下为正」
            dir.cursor.set()
        }
        dragging = false
        lit = hovering
        if !hovering { alphaValue = 0 }   // 拖完指针可能已经在卡片外
        onUp?(dir)
    }
}

/// 盖在整张卡上的八向把手层。**本身不吃点击**（`hitTest` 里把自己摘掉），
/// 只有八个把手接事件 —— 否则卡片里的按钮、滚动都点不动了。
@MainActor
final class ResizeLayer: NSView {
    var onDown: ((RZDir) -> Void)?
    var onStep: ((RZDir, CGFloat, CGFloat) -> Void)?
    var onUp: ((RZDir) -> Void)?

    private var handles: [ResizeHandle] = []
    private(set) var editing = false
    /// 自测专用：冻结悬停淡入淡出，让截图能稳定抓到把手
    private var frozen = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        for dir in RZDir.allCases {
            let h = ResizeHandle(dir)
            h.alphaValue = 0
            h.onDown = { [weak self] d in self?.down(d) }
            h.onStep = { [weak self] d, dx, dy in self?.onStep?(d, dx, dy) }
            h.onUp = { [weak self] d in self?.up(d) }
            addSubview(h)
            handles.append(h)
        }

        // 命中区尺寸照网页版：边 64×14（横向）/ 14×64（纵向），角 16×16。
        // 角稍放大到 18 —— 原生这边没有 CSS 的 z-index 抢占，稍微好点准头。
        for h in handles {
            let corner = h.dir.isCorner
            let w: CGFloat = corner ? 18 : ((h.dir == .n || h.dir == .s) ? 64 : 14)
            let he: CGFloat = corner ? 18 : ((h.dir == .n || h.dir == .s) ? 14 : 64)
            h.widthAnchor.constraint(equalToConstant: w).isActive = true
            h.heightAnchor.constraint(equalToConstant: he).isActive = true
            switch h.dir {
            case .n:  h.topAnchor.constraint(equalTo: topAnchor, constant: 2).isActive = true
            case .s:  h.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2).isActive = true
            case .w:  h.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2).isActive = true
            case .e:  h.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2).isActive = true
            case .nw: h.topAnchor.constraint(equalTo: topAnchor).isActive = true
                      h.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            case .ne: h.topAnchor.constraint(equalTo: topAnchor).isActive = true
                      h.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            case .sw: h.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
                      h.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            case .se: h.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
                      h.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            }
            if h.dir == .n || h.dir == .s || h.dir == .nw || h.dir == .ne
                || h.dir == .sw || h.dir == .se {
                if h.dir == .n || h.dir == .s {
                    h.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
                }
            }
            if h.dir == .w || h.dir == .e {
                h.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 盖层不吃点击：命中自己就返回 nil，事件落到卡片上
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }

    func setEditing(_ on: Bool) {
        editing = on
        isHidden = !on
        if !on { handles.forEach { $0.alphaValue = 0 } }
    }

    /// 卡片悬停：八个把手淡入到 0.55（网页版 `body.editing [data-card]:hover > .rsz i::before`）
    func setCardHover(_ on: Bool) {
        guard editing, !frozen else { return }
        for h in handles where !h.dragging { h.fade(on ? 0.55 : 0) }
    }

    /// 拖动中：别的把手退场，只留被拖那一个，视线不散
    private func down(_ dir: RZDir) {
        for h in handles where h.dir != dir { h.alphaValue = 0; h.isHidden = true }
        onDown?(dir)
    }

    private func up(_ dir: RZDir) {
        for h in handles { h.isHidden = false }
        onUp?(dir)
    }

    /// 进调整模式时闪一下：告诉人「这里能拖」，之后按网页版那样隐身等悬停
    func flash() {
        guard editing, !frozen else { return }
        for h in handles { h.fade(0.55) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.editing else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                for h in self.handles where !h.dragging {
                    h.animator().alphaValue = 0
                }
            }
        }
    }

    /// 自测用：当前最亮那个把手的不透明度
    var debugAlpha: CGFloat { handles.map(\.alphaValue).max() ?? 0 }

    /// 自测用：八个把手的窗口坐标（验证命中区和卡边是不是对得上）
    func debugRects() -> String {
        handles.map { h in
            let r = h.convert(h.bounds, to: nil)
            return "\(h.dir) \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
        }.joined(separator: " | ")
    }

    /// 自测用：绕过悬停直接点亮（截图要看四边四角的样子）
    func debugForceShow(_ on: Bool) {
        frozen = on
        for h in handles { h.alphaValue = on ? 0.55 : 0 }
    }
}

/// 拖动时跟在指尖的尺寸气泡 —— 网页版 `.rztip` 的原生版：
/// 深底 + 一圈白色 hairline，数字加粗放大、单位压灰，浮在卡片上也不糊。
@MainActor
final class SizeTip: NSView {
    var text: String = "" {
        didSet {
            needsDisplay = true
            invalidateIntrinsicContentSize()
        }
    }

    private let head = NSFont.systemFont(ofSize: 13.5, weight: .bold)
    private let unit = NSFont.systemFont(ofSize: 10.5, weight: .medium)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 「2 列 · 高 340」—— 数字粗白、单位淡灰
    private func styled() -> NSAttributedString {
        let s = NSMutableAttributedString()
        for token in text.split(separator: " ", omittingEmptySubsequences: true) {
            let isNum = token.allSatisfy { $0.isNumber }
            s.append(NSAttributedString(string: String(token) + " ", attributes: [
                .font: isNum ? head : unit,
                .foregroundColor: isNum ? NSColor.white : NSColor.white.withAlphaComponent(0.5)
            ]))
        }
        return s
    }

    override var intrinsicContentSize: NSSize {
        let sz = styled().size()
        return NSSize(width: ceil(sz.width) + 20, height: ceil(sz.height) + 11)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
        NSColor(srgbRed: 0.043, green: 0.063, blue: 0.125, alpha: 0.9).setFill()
        bg.fill()
        NSColor.white.withAlphaComponent(0.1).setStroke()
        bg.lineWidth = 1
        bg.stroke()
        let sz = styled().size()
        styled().draw(at: NSPoint(x: (bounds.width - sz.width) / 2,
                                  y: (bounds.height - sz.height) / 2))
    }

    /// 贴在指尖右下；贴边就翻到左上（网页版 `paintTip` 同一套避让）
    func place(near p: NSPoint, in area: NSRect) {
        let s = intrinsicContentSize
        var x = p.x + 16
        var y = p.y - s.height - 16
        if x + s.width > area.maxX - 8 { x = p.x - s.width - 14 }
        if y < area.minY + 8 { y = p.y + 16 }
        frame = NSRect(x: max(area.minX + 8, x), y: y, width: s.width, height: s.height)
        isHidden = false
    }
}
