import AppKit

/// 「方格纸」的底：调整模式下铺在卡片下面，让「一格一格」这件事看得见。
///
/// 照网页版 `body.editing main::before`：
/// · 每个**格子交点**（缝的十字正中）一颗 3pt 的点，主色 42%；
/// · 不染色、不铺满 —— 底一染，卡片之间那 14px 的缝会变成一条条淡紫带子，
///   一屏几十条，看着像满页紫线（网页版踩过一次，注释里写着「以前是一屏紫线」）；
/// · 外圈一圈 8% 主色的内描边 + 16pt 圆角，把「画布」跟页面分开。
///
/// 点为什么落在缝的十字上、而不是格子正中：卡片就压在格子上，点在正中会被卡片
/// 整个盖住，等于没画；落在缝里才露得出来，而且拖动时淡入的导轨线也在缝里，
/// 点和线正好重合。
@MainActor
final class GridPaper: NSView {

    var colW: CGFloat = 200 { didSet { needsDisplay = true } }
    var rowH: CGFloat = CardGridSpec.rowH { didSet { needsDisplay = true } }
    var gap: CGFloat = T.gap { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 第一列格子右边的缝中心 —— 之后每隔「一格 + 一条缝」再来一个
    private var stepX: CGFloat { colW + gap }
    private var stepY: CGFloat { rowH + gap }

    override func draw(_ dirtyRect: NSRect) {
        guard stepX > 24, stepY > 24, bounds.width > 0 else { return }

        // 画布边界：1pt 内描边，圆角 16（跟卡片同一个半径）
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: T.radius, yRadius: T.radius)
        T.pri.withAlphaComponent(0.08).setStroke()
        edge.lineWidth = 1
        edge.stroke()

        // 点阵
        T.pri.withAlphaComponent(0.5).setFill()
        var y = rowH + gap / 2
        while y < bounds.maxY {
            var x = colW + gap / 2
            while x < bounds.maxX {
                NSBezierPath(ovalIn: NSRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)).fill()
                x += stepX
            }
            y += stepY
        }
    }
}

/// 拖动时才淡进来的导轨线。
///
/// 照网页版 `body.rszing.editing main::after`：竖线实（主色 38%）、横线压淡（18%）。
/// 横线为什么故意淡：拖宽时唯一要参照的是**列**，横线画浓了满屏格子反而看不清卡片在哪；
/// 行高靠指尖旁边那颗「3 列 × 5 行」的气泡读就够了。
///
/// 单开一个视图是因为「淡入淡出」要能动画 —— `alphaValue` 是可动画的，而自定义
/// 的绘制参数不是。两层叠着，各管各的显隐最省事。
@MainActor
final class GridGuides: NSView {

    var colW: CGFloat = 200 { didSet { needsDisplay = true } }
    var rowH: CGFloat = CardGridSpec.rowH { didSet { needsDisplay = true } }
    var gap: CGFloat = T.gap { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func draw(_ dirtyRect: NSRect) {
        let stepX = colW + gap
        let stepY = rowH + gap
        guard stepX > 24, stepY > 24 else { return }

        // 竖导轨：落在缝的中线上，一条 1pt
        T.pri.withAlphaComponent(0.38).setStroke()
        var x = colW + gap / 2
        while x < bounds.maxX {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x, y: bounds.minY))
            p.line(to: NSPoint(x: x, y: bounds.maxY))
            p.lineWidth = 1
            p.stroke()
            x += stepX
        }

        // 横导轨：压淡
        T.pri.withAlphaComponent(0.18).setStroke()
        var y = rowH + gap / 2
        while y < bounds.maxY {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: bounds.minX, y: y))
            p.line(to: NSPoint(x: bounds.maxX, y: y))
            p.lineWidth = 1
            p.stroke()
            y += stepY
        }
    }
}
