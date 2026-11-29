import AppKit

/// 视觉口径**逐项抄网页版**（`moshan/dash.html` 的 CSS 变量），不抄系统语义色。
/// 原因很实在：`windowBackgroundColor` 是 macOS 的中性灰、`underPageBackgroundColor` 更暗，
/// 两个一叠整个界面就发灰 —— 网页版那层 #f3f4f8 的冷调紫白全丢了。
/// 这里没有 SwiftUI —— 本机只有 CommandLineTools，SwiftUIMacros 不在包里，@State 编不过。
enum T {
    // MARK: - 颜色（浅色 / 深色两套，跟 dash.html 的 :root 与 prefers-color-scheme 一致）
    //
    // 这些全是 `var`：设置里换皮肤/强调色时整表换一遍（见 `applySkin`），
    // 然后主界面重建 —— 各处 layer 存的是 CGColor 快照，不重建只会有半截变色。
    // 数值抄服务端生成的 `appearance.css`（`_工作台/appearance.css`），不自己配色。

    static var page = hex(0xf3f4f8, 0x0a0d13)
    static var side = hex(0xfafbfd, 0x10141a)
    static var cardBg = hex(0xffffff, 0x14181f)
    static var card2 = hex(0xf8f9fc, 0x1a1e27)
    static var line = hex(0xe5e8ef, 0x252a35)
    static var lineSoft = hex(0xeef0f6, 0x1d222b)
    static var chip = hex(0xf1f3f8, 0x1a1e27)

    static var text = hex(0x111420, 0xe9ecf3)
    static var text2 = hex(0x565f6e, 0xb4bccb)
    static var text3 = hex(0x7c8698, 0x8d97a9)

    static var pri = hex(0x4f46e5, 0xa49dfb)
    static var priHi = hex(0x7c72f2, 0xc3befd)
    static var priSoft = hex(0xeef0fe, 0x1c1b31)
    static var priLine = hex(0xdcdcfb, 0x2d2b4c)

    static let ok = hex(0x0d9f6e, 0x35c48f)
    static let warn = hex(0xc07908, 0xe0a33a)
    static let bad = hex(0xdc2626, 0xf07070)

    // 旧名字保留，免得十几处调用一起改（内部都指到新表）
    static var accent: NSColor { pri }
    static var accentSoft: NSColor { priSoft }
    static var tx: NSColor { text }
    static var tx2: NSColor { text2 }
    static var tx3: NSColor { text3 }

    // MARK: - 度量

    static let gap: CGFloat = 14
    static let pad: CGFloat = 15          // 卡片内边距（CSS .card-b 13px 15px）
    static var radius: CGFloat = 16       // CSS --r（皮肤会改：拟物 12 / 玻璃 24）
    static var radiusSm: CGFloat = 10     // 胶囊 / 按钮 / 图标底
    static let sidebarWidth: CGFloat = 244
    /// 左栏收起后的图标条宽度（照网页版 `body.side-off{--side-w:64px}`）
    static let sideCompactWidth: CGFloat = 64
    static let railWidth: CGFloat = 208       // 右侧卡片抽屉；收起来时宽度约束归 0
    static let rowH: CGFloat = 31         // CSS .side-row height:31px
    static let controlH: CGFloat = 32     // 顶栏胶囊与圆按钮
    static let titlebar: CGFloat = 34     // 窗口用 fullSizeContentView，内容要给红绿灯让出这一段

    // MARK: - 字体

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    // MARK: - 动态色

    /// 深浅两套写死的十六进制；`NSColor(name:)` 让它跟着 appearance 走，
    /// 又不用碰系统强调色（这台机器的强调色是石墨灰，一用整个界面就灰）。
    static func hex(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light)
        }
    }

    /// 带透明度的版本（液态玻璃的卡片、白边都靠它）
    static func hex(_ light: UInt32, _ lightAlpha: CGFloat,
                    _ dark: UInt32, _ darkAlpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light, isDark ? darkAlpha : lightAlpha)
        }
    }

    private static func rgb(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255,
                alpha: a)
    }

    // MARK: - 皮肤

    /// 四套皮肤 → 原生 token。数值来自服务端生成的 `appearance.css`：
    ///   classic 就是原来的白卡靛紫；
    ///   g1 拟物 = 亚麻底 + 深线 + 小圆角（卡片在网页那边是渐变，这里取中间调）；
    ///   g2 毛玻璃 = 冷蓝底 + 18 圆角（网页靠 backdrop-filter，原生不做实时模糊，卡片给不透明色）；
    ///   g3 液态玻璃 = 大圆角 + 半透明卡片 + 白边。
    /// 强调色只在非经典皮肤下生效 —— 这一条跟 `appearance.py` 的口径一致。
    static func applySkin(_ skin: String, accentHex: String) {
        switch skin {
        case "g1":
            page = hex(0xded9c9, 0x1a1713)
            side = hex(0xe8e3d4, 0x211d19)
            cardBg = hex(0xf7f3e7, 0x2b2620)      // 渐变 #fdfcf8→#e4dfcd 的中间调
            card2 = hex(0xf2eddd, 0x2e2822)
            line = hex(0x8f8773, 0x5a5245)
            lineSoft = hex(0xc9c2ad, 0x3d372e)
            chip = hex(0xe9e4d3, 0x2e2922)
            text = hex(0x2b2721, 0xece5d5)
            text2 = hex(0x5b5546, 0xb5ab97)
            text3 = hex(0x8a8272, 0x8b8271)
            radius = 12
            radiusSm = 9

        case "g2":
            page = hex(0xd9e2ef, 0x0b0e14)
            side = hex(0xf4f8fd, 0x161b23)
            cardBg = hex(0xffffff, 0x1c212a)
            card2 = hex(0xf5f8fd, 0x242a34)
            line = hex(0xeceef3, 0x262b34)        // rgba(16,24,40,.055) 压在底色上
            lineSoft = hex(0xf2f4f9, 0x1f242c)
            chip = hex(0xeceef3, 0x252a33)
            text = hex(0x0e1116, 0xe9edf4)
            text2 = hex(0x4b5262, 0xa6aebd)
            text3 = hex(0x7b8291, 0x7c8496)
            radius = 18
            radiusSm = 12

        case "g3":
            page = hex(0xdde5f2, 0x080d15)
            side = hex(0xeef3fb, 0x111823)
            cardBg = hex(0xffffff, 0.62, 0x1a212e, 0.80)
            card2 = hex(0xffffff, 0.38, 0x202837, 0.62)
            line = hex(0xffffff, 0.72, 0xffffff, 0.17)
            lineSoft = hex(0xffffff, 0.40, 0xffffff, 0.09)
            chip = hex(0xffffff, 0.46, 0xffffff, 0.08)
            text = hex(0x0a0e16, 0xeef3fb)
            text2 = hex(0x2f3646, 0xaeb7c7)
            text3 = hex(0x565e6d, 0x848fa1)
            radius = 24
            radiusSm = 16

        default:
            page = hex(0xf3f4f8, 0x0a0d13)
            side = hex(0xfafbfd, 0x10141a)
            cardBg = hex(0xffffff, 0x14181f)
            card2 = hex(0xf8f9fc, 0x1a1e27)
            line = hex(0xe5e8ef, 0x252a35)
            lineSoft = hex(0xeef0f6, 0x1d222b)
            chip = hex(0xf1f3f8, 0x1a1e27)
            text = hex(0x111420, 0xe9ecf3)
            text2 = hex(0x565f6e, 0xb4bccb)
            text3 = hex(0x7c8698, 0x8d97a9)
            radius = 16
            radiusSm = 10
        }
        applyAccent(skin == "classic" ? "#4f46e5" : accentHex)
    }

    /// 强调色 → 主色四件套。服务端那边是 python 算明度，这里只做线性混色：
    /// 深色模式整族提亮（否则深底上根本看不清），浅色模式往白里掺一点做底与边。
    static func applyAccent(_ hexStr: String) {
        guard let v = rgbValue(hexStr) else { return }
        pri = hex(v, mix(v, 0xffffff, 0.42))
        priHi = hex(mix(v, 0xffffff, 0.18), mix(v, 0xffffff, 0.60))
        priSoft = hex(mix(v, 0xffffff, 0.92), mix(v, 0x000000, 0.80))
        priLine = hex(mix(v, 0xffffff, 0.80), mix(v, 0x000000, 0.64))
    }

    static func rgbValue(_ s: String) -> UInt32? {
        let t = s.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "#", with: "")
        guard t.count == 6 else { return nil }
        return UInt32(t, radix: 16)
    }

    /// 从 a 往 b 线性掺（t = 0 是 a，1 是 b）
    static func mix(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
        func ch(_ shift: UInt32) -> UInt32 {
            let x = CGFloat((a >> shift) & 0xff)
            let y = CGFloat((b >> shift) & 0xff)
            return UInt32(max(0, min(255, (x + (y - x) * t).rounded())))
        }
        return (ch(16) << 16) | (ch(8) << 8) | ch(0)
    }
}

// MARK: - 文本

func tx(_ string: String,
        size: CGFloat = 12.5,
        weight: NSFont.Weight = .regular,
        color: NSColor = T.text,
        lines: Int = 1,
        mono: Bool = false) -> NSTextField {
    let f = mono ? T.mono(size, weight) : T.font(size, weight)
    let l = NSTextField(labelWithString: string)
    l.font = f
    l.textColor = color
    l.maximumNumberOfLines = lines
    l.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    // 多行文字要能被压窄才能换行，所以压缩阻力给最低；
    // 单行文字相反 —— 压不动（.defaultHigh），空间不够时宁可整体溢出也不要把字挤成 0 宽。
    // 这条是「问候语凭空消失」的根因：一路 .defaultLow 时，顶栏一挤，标题和日期全被压没了。
    l.setContentCompressionResistancePriority(lines == 1 ? .defaultHigh : .defaultLow, for: .horizontal)
    // 单行还要"抱住内容宽度"：hugging 低的话 NSStackView 会把它拉长去填满剩余空间，
    // 顶栏那颗 KPI 胶囊就会被越拉越宽，最后把右边的加卡 / 刷新按钮挤出窗口外（现场就是「右边没了」）。
    if lines == 1 {
        l.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }
    return l
}

// MARK: - 栈

func hstack(_ views: [NSView], spacing: CGFloat = 8,
            align: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.spacing = spacing
    s.alignment = align
    return s
}

func vstack(_ views: [NSView], spacing: CGFloat = 6,
            align: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .vertical
    s.spacing = spacing
    s.alignment = align
    return s
}

/// 每一行都跟容器同宽的竖栈。
/// 卡片正文里那些 `RowView` / `hairline()` / `BarView` 自己没有固有宽度，
/// 普通 NSStackView 配 `.leading` 会把它们排成 0 宽（有标题没内容）；
/// 而 `alignment = .width` 只约束宽度、不管水平位置，长文本会被甩到右边去。
/// 所以这里显式给每个子视图加 `width == 容器宽`，位置仍由 `.leading` 钉在左边。
final class VStackFill: NSStackView {
    init(_ views: [NSView] = [], spacing: CGFloat = 6) {
        super.init(frame: .zero)
        orientation = .vertical
        self.spacing = spacing
        alignment = .leading
        translatesAutoresizingMaskIntoConstraints = false
        for v in views { addArrangedSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func addArrangedSubview(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        super.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

/// 撑满剩余宽度的空壳（NSStackView 里当 Spacer 用）
func spacer() -> NSView {
    let v = NSView()
    v.translatesAutoresizingMaskIntoConstraints = false
    v.setContentHuggingPriority(.init(1), for: .horizontal)
    v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return v
}

func hairline(_ color: NSColor = T.lineSoft) -> NSView {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.backgroundColor = color.cgColor
    v.translatesAutoresizingMaskIntoConstraints = false
    v.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return v
}

// MARK: - 面板

/// 自适应外观的圆角面板：CGColor 不跟 appearance 走，所以换外观要重刷一层。
/// `dropShadow` 给卡片用（CSS --sh1：0 1px 2px 4% + 0 1px 3px 3%）。
/// 有阴影就必须有 shadowPath，否则 Core Animation 按 alpha 现场算，圆角会糊、滚动会卡。
class PanelView: NSView {
    var fill: NSColor = T.cardBg { didSet { repaint() } }
    var border: NSColor? = T.line { didSet { repaint() } }
    var radius: CGFloat = T.radius { didSet { repaint(); needsLayout = true } }
    var dropShadow = false { didSet { repaint() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        repaint()
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func layout() {
        super.layout()
        guard dropShadow else { return }
        layer?.shadowPath = CGPath(roundedRect: bounds,
                                   cornerWidth: radius, cornerHeight: radius,
                                   transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        repaint()
    }

    private func repaint() {
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = border == nil ? 0 : 1
        layer?.borderColor = border?.cgColor
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = dropShadow ? (isDark ? 0.5 : 0.09) : 0
        layer?.shadowOffset = CGSize(width: 0, height: -1.5)
        layer?.shadowRadius = 5
    }
}

/// 卡片头那个 26×26 的软底图标（CSS `.card-h .ci`：pri-soft 底 + 主色图标 + 圆角 8）。
/// 之前是裸的灰色 SF Symbol，卡片头因此看着"散"——网页版这个紫色底托是关键的一笔。
final class IconChip: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 26, height: 26) }

    init(_ symbol: String, size: CGFloat = 13) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let box = PanelView()
        box.fill = T.priSoft
        box.border = nil
        box.radius = 8
        box.translatesAutoresizingMaskIntoConstraints = false
        let image = iconView(symbol, size: size, color: T.pri)
        addSubview(box)
        box.addSubview(image)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),
            image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("no nib") }
}

// MARK: - 小组件

/// NSScrollView 的 documentView 原点在左下，栈视图直接塞进去会跑到最底部；
/// 套一层 isFlipped 的容器，栈就从顶上往下排。
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 六像素的状态圆点（服务在不在），带一圈淡光晕 —— 跟网页版 .dot.ok 一样
final class DotView: NSView {
    var on: Bool { didSet { needsDisplay = true } }
    init(on: Bool) {
        self.on = on
        super.init(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 6).isActive = true
        heightAnchor.constraint(equalToConstant: 6).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override func draw(_ dirtyRect: NSRect) {
        if on {
            T.ok.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: -3, dy: -3)).fill()
        }
        (on ? T.ok : T.text3.withAlphaComponent(0.55)).setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// 细进度条
final class BarView: NSView {
    var value: Double { didSet { needsDisplay = true } }
    var tint: NSColor { didSet { needsDisplay = true } }
    init(value: Double, tint: NSColor = T.pri) {
        self.value = value
        self.tint = tint
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 5))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 5).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        // 轨道用 text3 的淡色而不是 chip —— chip 在浅色底上几乎和背景同色，条子等于没画
        T.text3.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
        let w = max(2, r.width * min(max(value, 0), 1))
        tint.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: r.height),
                     xRadius: 2.5, yRadius: 2.5).fill()
    }
}

/// 行内自己会响应点击的小控件（右栏那颗 ✕、＋ 之类）。
///
/// 为什么要这个标记：`RowView` 默认把**整行**当热区（见下面 hitTest 的注释），
/// 顺手把子视图的点击也一起吞了 —— 表现就是「行尾那个 ✕ 按了没反应」。
/// 打了这个标记的视图优先拿事件。
protocol RowInlineClickable: AnyObject {}

/// 左栏 / 卡片里那种「扁平一行」。自己处理点击与右键菜单，
/// 免得 NSButton 的默认内边距把行高撑歪。
/// 选中态照 CSS `.side-row.on`：pri-soft 整行填充 + 主色文字。
final class RowView: NSView {
    var onClick: (() -> Void)?
    var highlight = false { didSet { needsDisplay = true } }
    private let inset: CGFloat = 8

    // MARK: 收起态（左栏收成 64px 图标条时用）
    //
    // 照网页版 `body.side-off .side-row`：只留图标、居中、行高 34、名字挂 tooltip。
    // 实现就是「除第一颗图标外全隐藏 + 内容栈从左边距改成居中」——
    // 隐藏后 NSStackView 会自动塌缩，不用动子视图约束。
    private var contentStack: NSStackView?
    private var leadCons: NSLayoutConstraint!
    private var trailCons: NSLayoutConstraint!
    private var centerCons: NSLayoutConstraint!
    private var heightCons: NSLayoutConstraint!
    private let baseHeight: CGFloat
    private(set) var compact = false

    init(height: CGFloat = T.rowH) {
        baseHeight = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightCons = heightAnchor.constraint(equalToConstant: height)
        heightCons.isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 收进图标条 / 退回整行。行是每次 render 重建的，所以调用方要在建完之后补一次。
    func setCompact(_ on: Bool) {
        compact = on
        guard let stack = contentStack else { return }
        for (i, v) in stack.arrangedSubviews.enumerated() where i > 0 {
            v.isHidden = on
        }
        leadCons.isActive = !on
        trailCons.isActive = !on
        centerCons.isActive = on
        heightCons.constant = on ? 34 : baseHeight
    }

    /// 整行是一个热区（点哪儿都算点这一行），所以**不能**走 `super.hitTest` ——
    /// 里面的文字标签、空白的 spacer 会把事件接走，行本身反而点不动。
    /// 但反过来，行尾那颗 ✕ 也就永远收不到点击了。所以：先看有没有打了
    /// `RowInlineClickable` 的子视图压在这儿，有就给它，其余一律归这一行。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if let hit = inlineHit(for: p) { return hit }
        return self
    }

    private func inlineHit(for p: NSPoint) -> NSView? {
        var queue: [NSView] = subviews
        while let v = queue.popLast() {
            let q = v.convert(p, from: self)
            guard v.bounds.contains(q) else { continue }
            if v is RowInlineClickable { return v }
            queue.append(contentsOf: v.subviews)
        }
        return nil
    }

    // MARK: 拖动排序（左栏功能行用；不设 onDragBegan 就是纯点击行）

    /// 拖着上下改顺序：按下先不动，挪过 4pt 才算拖（手指抖一下不算）
    var onDragBegan: ((RowView) -> Void)?
    var onDragMoved: ((RowView, NSPoint) -> Void)?
    var onDragEnded: ((RowView) -> Void)?
    /// 图标条里不给拖（每行只剩图标，挪顺序看不出来还容易误触）。
    /// 注意别用「在 onDragBegan 里 return」来关 —— 那时 dragLive 已经是 true，
    /// 松手会走 onDragEnded，这次点击就被吞了。要在 mouseDown 之前拦。
    var dragEnabled = true
    private var pressPoint: NSPoint = .zero
    private var dragLive = false

    override func mouseDown(with event: NSEvent) {
        guard onDragBegan != nil, dragEnabled else { onClick?(); return }
        pressPoint = event.locationInWindow
        dragLive = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard onDragBegan != nil, dragEnabled else { return }
        if !dragLive {
            guard abs(event.locationInWindow.y - pressPoint.y) > 4 else { return }
            dragLive = true
            onDragBegan?(self)
        }
        onDragMoved?(self, event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        if dragLive {
            dragLive = false
            onDragEnded?(self)
        } else {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        else { super.rightMouseDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard highlight else { return }
        T.priSoft.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: 8, yRadius: 8).fill()
    }

    /// 往行里塞内容（左内边距统一）
    func fill(_ views: [NSView], spacing: CGFloat = 9) {
        let stack = hstack(views, spacing: spacing)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        contentStack = stack
        leadCons = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset)
        trailCons = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset)
        centerCons = stack.centerXAnchor.constraint(equalTo: centerXAnchor)
        NSLayoutConstraint.activate([
            leadCons,
            trailCons,
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        if compact { setCompact(true) }
    }
}

/// 左栏那颗 24×24 的「幽灵按钮」：平时只有图标，悬停才浮出描边与底色。
/// 照网页版 `.side-fold`（24×24、圆角 7、hover 主色）。
/// 用 NSButton 做不出这么薄的盒子和这么轻的 hover，所以自己画。
final class GhostButton: NSView {
    var onClick: (() -> Void)?
    /// 收起态那颗折叠按钮是常显描边的（网页版 `body.side-off .side-fold`）
    var alwaysChrome = false { didSet { needsDisplay = true } }
    private let img = NSImageView()
    private let tipText: String
    private let pointSize: CGFloat
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(symbol: String, tip: String, size: CGFloat = 12) {
        tipText = tip
        pointSize = size
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = tipText
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true

        img.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium))
        img.contentTintColor = T.text3
        img.imageScaling = .scaleProportionallyUpOrDown
        img.translatesAutoresizingMaskIntoConstraints = false
        addSubview(img)
        NSLayoutConstraint.activate([
            img.centerXAnchor.constraint(equalTo: centerXAnchor),
            img.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    func setSymbol(_ name: String) {
        img.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium))
    }

    func setTip(_ s: String) { toolTip = s }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        let on = hovering || alwaysChrome
        guard on else { return }
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        (hovering ? T.priSoft : T.cardBg).setFill()
        path.fill()
        (hovering ? T.priLine : T.line).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// 图标（SF Symbol），统一尺寸
func iconView(_ name: String, size: CGFloat = 12, color: NSColor = T.text3) -> NSImageView {
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    let v = NSImageView()
    v.image = img?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium))
    v.contentTintColor = color
    v.translatesAutoresizingMaskIntoConstraints = false
    v.widthAnchor.constraint(equalToConstant: size + 5).isActive = true
    v.heightAnchor.constraint(equalToConstant: size + 5).isActive = true
    v.imageScaling = .scaleProportionallyUpOrDown
    return v
}
