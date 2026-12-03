import AppKit

/// 折线的画法（原生这几张图的共同底座）。
///
/// 为什么不用直连折线：160 个点直连出来是锯齿，深色底上尤其脏；Catmull-Rom 虽然圆，
/// 但会在尖角外「鼓包」—— 磁盘从 74 跳到 79 会被画成先下后上的过冲，看着像假数据。
/// 单调三次（Fritsch–Carlson）两头都对：光滑、且不过冲，数据往哪走线往哪走。
enum Curve {
    static func path(_ pts: [NSPoint]) -> NSBezierPath {
        let p = NSBezierPath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        let n = pts.count
        guard n >= 3 else {
            for q in pts.dropFirst() { p.line(to: q) }
            return p
        }
        // 段斜率
        var d = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = pts[i + 1].x - pts[i].x
            d[i] = dx == 0 ? 0 : (pts[i + 1].y - pts[i].y) / dx
        }
        // 节点切线：取左右斜率均值，极值处置 0（这才是「不过冲」的关键）
        var m = [CGFloat](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        for i in 1..<(n - 1) {
            m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2
        }
        // Fritsch–Carlson 限幅
        for i in 0..<(n - 1) where d[i] != 0 {
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[i] = t * a * d[i]
                m[i + 1] = t * b * d[i]
            }
        }
        for i in 0..<(n - 1) {
            let dx = pts[i + 1].x - pts[i].x
            p.curve(to: pts[i + 1],
                    controlPoint1: NSPoint(x: pts[i].x + dx / 3, y: pts[i].y + m[i] * dx / 3),
                    controlPoint2: NSPoint(x: pts[i + 1].x - dx / 3,
                                           y: pts[i + 1].y - m[i + 1] * dx / 3))
        }
        return p
    }

    /// 点数远多于像素时先按桶取均值：一条线一像素宽，挤进去三个点只是多三层毛刺。
    /// 保留首尾，标签才对得上。
    static func thin(_ vals: [Double], to maxCount: Int) -> [Double] {
        guard vals.count > maxCount, maxCount > 2 else { return vals }
        let step = Double(vals.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { i -> Double in
            let lo = Int(Double(i) * step), hi = min(vals.count, Int(Double(i + 1) * step) + 1)
            guard hi > lo else { return vals[min(vals.count - 1, lo)] }
            let seg = vals[lo..<hi]
            return seg.reduce(0, +) / Double(seg.count)
        }
    }
}

/// 知识指数那四段的配色（问 / 写 / 读 / 跑）。
///
/// 原来给的是「琥珀 / 紫 / 紫的浅版 / 灰」—— 写和读同色相，堆在一根柱子上就是
/// 一团深浅不同的紫，图例点上更分不出来。四段就该是四个色相。
enum ActTone {
    static var ask: NSColor { T.warn }
    static var write: NSColor { T.pri }
    static var read: NSColor { T.hex(0x0d8a70, 0x3fd3ac) }
    static var run: NSColor { T.text3 }
    static var bars: [NSColor] { [ask, write, read, run] }
}

extension Curve {
    /// 垂直渐变填充（顶浓底淡）。
    ///
    /// 不用 `NSGradient.draw(in:angle:)`：视图是 `isFlipped`，那个 angle 在翻转
    /// 坐标系里方向是反的 —— 同一个 `-90`，在普通视图里是顶→底，在这里成了底→顶，
    /// 结果面积从下往上变浓，糊成一块「硬边色卡」（用户说的「折线没有原来的好看」，
    /// 一半原因在这）。CG 的 `drawLinearGradient` 直接给两个点，翻不翻都看得懂。
    static func fill(_ path: NSBezierPath, from top: CGFloat, to bottom: CGFloat,
                     color: NSColor, alpha: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        path.addClip()
        let cols = [color.withAlphaComponent(alpha).cgColor,
                    color.withAlphaComponent(0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: cols, locations: [0, 1]) {
            ctx.drawLinearGradient(g,
                                   start: CGPoint(x: 0, y: top),
                                   end: CGPoint(x: 0, y: bottom),
                                   options: [])
        }
        ctx.restoreGState()
    }
}
