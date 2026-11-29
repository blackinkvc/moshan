import AppKit

/// 视觉口径沿用网页版：浅底 / 圆角 14 / 1px 淡边 / 系统强调色。
/// 这里没有 SwiftUI —— 本机只有 CommandLineTools，SwiftUI 的宏插件（SwiftUIMacros）
/// 不在包里，@State 这类属性包装器根本编不过。AppKit 一行不依赖它。
enum T {
    static let page = NSColor.windowBackgroundColor
    static let side = NSColor.underPageBackgroundColor
    static let cardBg = NSColor.textBackgroundColor
    static var line: NSColor { NSColor.separatorColor.withAlphaComponent(0.55) }
    static var lineSoft: NSColor { NSColor.separatorColor.withAlphaComponent(0.28) }
    static var tx: NSColor { .labelColor }
    static var tx2: NSColor { .secondaryLabelColor }
    static var tx3: NSColor { .tertiaryLabelColor }
    /// 主色跟网页版一套（#4f46e5 / 深色 #a49dfb），不吃系统「强调色」——
    /// 这台机器的系统强调色是石墨灰，直接用 controlAccentColor 会让整个界面发灰。
    static let accent = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.643, green: 0.616, blue: 0.984, alpha: 1)
            : NSColor(srgbRed: 0.310, green: 0.275, blue: 0.898, alpha: 1)
    }
    static let accentSoft = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.11, green: 0.105, blue: 0.19, alpha: 1)
            : NSColor(srgbRed: 0.933, green: 0.941, blue: 0.996, alpha: 1)
    }
    static let ok = NSColor.systemGreen
    static let warn = NSColor.systemOrange
    static let bad = NSColor.systemRed

    static let gap: CGFloat = 13
    static let radius: CGFloat = 14
    static let sidebarWidth: CGFloat = 234

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

// MARK: - 小工具

func tx(_ string: String,
        size: CGFloat = 12,
        weight: NSFont.Weight = .regular,
        color: NSColor = T.tx,
        lines: Int = 1,
        mono: Bool = false) -> NSTextField {
    let f = mono ? T.mono(size, weight) : T.font(size, weight)
    let l = NSTextField(labelWithString: string)
    l.font = f
    l.textColor = color
    l.maximumNumberOfLines = lines
    l.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    l.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return l
}

func hstack(_ views: [NSView], spacing: CGFloat = 8, align: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.spacing = spacing
    s.alignment = align
    return s
}

func vstack(_ views: [NSView], spacing: CGFloat = 6, align: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .vertical
    s.spacing = spacing
    s.alignment = align
    return s
}

func hairline() -> NSView {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.backgroundColor = T.lineSoft.cgColor
    v.translatesAutoresizingMaskIntoConstraints = false
    v.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return v
}

/// 自适应外观的圆角面板：CGColor 不会跟着深浅色走，所以 appearance 变了要重刷一层。
class PanelView: NSView {
    var fill: NSColor = T.cardBg { didSet { repaint() } }
    var border: NSColor? = T.line { didSet { repaint() } }
    var radius: CGFloat = T.radius { didSet { repaint() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        repaint()
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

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
    }
}

/// NSScrollView 的 documentView 原点在左下，栈视图直接塞进去会跑到最底部；
/// 套一层 isFlipped 的容器，栈就从顶上往下排。
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 五像素的小圆点（服务在不在）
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
        (on ? T.ok : T.tx3.withAlphaComponent(0.5)).setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// 细进度条
final class BarView: NSView {
    var value: Double { didSet { needsDisplay = true } }
    var tint: NSColor { didSet { needsDisplay = true } }
    init(value: Double, tint: NSColor = T.accent) {
        self.value = value
        self.tint = tint
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 5))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 5).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        T.lineSoft.setFill()
        NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
        let w = max(2, r.width * min(max(value, 0), 1))
        tint.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: r.height),
                     xRadius: 2.5, yRadius: 2.5).fill()
    }
}

/// 左栏 / 卡片里那种「扁平一行」。自己处理点击与右键菜单，
/// 免得 NSButton 的默认内边距把行高撑歪。
final class RowView: NSView {
    var onClick: (() -> Void)?
    var highlight = false { didSet { needsDisplay = true } }
    private let inset: CGFloat = 8

    init(height: CGFloat = 28) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        else { super.rightMouseDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard highlight else { return }
        T.accentSoft.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 7, yRadius: 7).fill()
    }

    /// 往行里塞内容（左内边距统一）
    func fill(_ views: [NSView], spacing: CGFloat = 8) {
        let stack = hstack(views, spacing: spacing)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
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

/// 图标（SF Symbol），统一尺寸
func iconView(_ name: String, size: CGFloat = 11, color: NSColor = T.tx3) -> NSImageView {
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
