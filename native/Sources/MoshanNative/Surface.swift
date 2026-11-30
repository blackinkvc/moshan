import AppKit

/// 皮肤带的「那一层东西」。
///
/// 四套老皮肤（经典 / 拟物 / 毛玻璃 / 液态玻璃）的差别主要是**色板和圆角**；
/// 五套材质皮肤（机甲 / 岩石 / 深渊 / 吸血鬼 / 奇幻）不同 —— 它们看着不一样，
/// 靠的是卡片表面那层**材质**：金属反光、砂砾颗粒、油膜虹彩、丝绒、金线。
///
/// 网页版这些是伪元素 + CSS 渐变；原生没有 CSS，就自己画。
/// 两边必须对得上，所以数值一律从 `appearance_skins.css` 抄，不另配。
enum Surface {
    /// 什么都没有（经典 / 毛玻璃 / 液态玻璃 —— 后两个的「白边」由 `edgeHighlight` 单独管）
    case plain
    /// 拟物：顶部一道白高光 + 底部一道暗线（Aqua 的斜面）
    case linen
    /// 机甲：透明聚碳酸酯壳、顶部青晕、四角 HUD 括号
    case mecha
    /// 岩石：哑光砂砾、低沉的内阴影、顶部一丝微光
    case stone
    /// 深渊：墨绿深水、油膜虹彩细边、左上/右下两团色雾
    case cthulhu
    /// 吸血鬼：黑红丝绒、铜线内框、顶部一团酒红晕
    case vampire
    /// 奇幻：暮紫、金线双描边、四角金符点
    case fantasy
}

/// 毛玻璃四参数。默认值 = 老「扁平毛玻璃」的手感，不动它看不出跟以前有差别。
struct GlassParams: Codable, Equatable {
    /// 卡片底色不透明度 0.12–0.92
    var alpha: CGFloat = 0.58
    /// 背景模糊 0–48（真模糊只有 NSVisualEffectView 能给，所以映射成档位）
    var blur: CGFloat = 18
    /// 颗粒 0–0.22
    var grain: CGFloat = 0.06
    /// 背景饱和 0.6–1.8
    var sat: CGFloat = 1.15

    static let lo = GlassParams(alpha: 0.12, blur: 0, grain: 0, sat: 0.6)
    static let hi = GlassParams(alpha: 0.92, blur: 48, grain: 0.22, sat: 1.8)

    func clamped() -> GlassParams {
        GlassParams(alpha: min(max(alpha, 0.12), 0.92),
                    blur: min(max(blur, 0), 48),
                    grain: min(max(grain, 0), 0.22),
                    sat: min(max(sat, 0.6), 1.8))
    }
}

// MARK: - 颗粒噪声

/// 平铺用的小噪声图。`CIRandomGenerator` 每次出图不一样、还得走 CoreImage，
/// 这里直接填像素：140×140 的灰度随机，`.overlay` 混合上去就是砂砾/颗粒。
///
/// 全局只生成一次 —— 每张卡各生成一份会明显拖慢重建（一屏十几张卡）。
@MainActor
enum GrainImage {
    private static var cache: [Int: NSImage] = [:]

    static func image(_ size: Int = 140) -> NSImage {
        if let i = cache[size] { return i }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: size, pixelsHigh: size,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else {
            return NSImage(size: NSSize(width: size, height: size))
        }
        // 固定种子：每次启动颗粒花纹一样，不会「重开 App 像换了张砂纸」
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func rnd() -> UInt8 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return UInt8((seed >> 33) & 0xff)
        }
        let px = rep.bitmapData!
        for y in 0..<size {
            for x in 0..<size {
                let v = rnd()
                let o = y * rep.bytesPerRow + x * 4
                px[o] = v
                px[o + 1] = v
                px[o + 2] = v
                px[o + 3] = 255
            }
        }
        let img = NSImage(size: NSSize(width: size, height: size))
        img.addRepresentation(rep)
        cache[size] = img
        return img
    }
}

// MARK: - 材质层

/// 盖在卡片底上、内容之下的那一层材质。
///
/// 为什么单独一个 view 而不是 `PanelView.draw`：卡片的内容是 Auto Layout 排的
/// 一堆子视图，`draw(_:)` 只能画在**它们下面**没错，但材质改一次就得让整块重绘，
/// 滚动时跟着重绘很浪费。独立一层可以直接改参数、单独 `needsDisplay`。
@MainActor
final class SurfaceOverlay: NSView {

    var spec: Surface = .plain { didSet { needsDisplay = true } }
    var radius: CGFloat = T.radius { didSet { needsDisplay = true } }
    var grain: CGFloat = 0 { didSet { needsDisplay = true } }
    /// 毛玻璃模式：`g2` 的卡片底色由外面的玻璃层给，这里只负责颗粒和镜面边
    var frosty = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 由 PanelView 用四条边约束钉住 —— 这里必须是 false，
        // 否则「翻译 autoresizing 成约束」会和那四条打架，整块布局算崩
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)

        // 颗粒在哪几套都有，先画（画在渐变下面会被盖掉，所以放在最前）
        if grain > 0.001 { paintGrain(path) }

        switch spec {
        case .plain:
            if frosty { paintMirrorEdge(path, dark) }

        case .linen:
            // Aqua 斜面：上白下暗，各 1px
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            NSColor(white: 1, alpha: dark ? 0.13 : 0.85)
                .setFill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
            NSColor(white: 0, alpha: dark ? 0.5 : 0.10)
                .setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            NSGraphicsContext.restoreGraphicsState()

        case .mecha:
            paintMecha(path, dark)
        case .stone:
            paintStone(path, dark)
        case .cthulhu:
            paintCthulhu(path)
        case .vampire:
            paintVampire(path)
        case .fantasy:
            paintFantasy(path)
        }
    }

    // MARK: 颗粒

    private func paintGrain(_ clip: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        guard let ctx = NSGraphicsContext.current else {
            NSGraphicsContext.restoreGraphicsState(); return
        }
        ctx.imageInterpolation = .none
        // `.overlay`：亮处提亮、暗处压暗，砂砾在深底和浅底上都能咬住
        ctx.compositingOperation = .overlay
        ctx.cgContext.saveGState()
        ctx.cgContext.setAlpha(grain)
        NSColor(patternImage: GrainImage.image(140)).setFill()
        bounds.fill()      // pattern 自带平铺
        ctx.cgContext.restoreGState()
        ctx.compositingOperation = .sourceOver
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: 各套材质

    /// 机甲：壳是**透明聚碳酸酯** —— 顶部一层青白高光斜下来，到中段收干净。
    /// 四角不是描边，是两条「L」：机舱读数框的语法（网页版 `::after` 那四段 linear-gradient）。
    private func paintMecha(_ path: NSBezierPath, _ dark: Bool) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let g = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.82, green: 0.92, blue: 1, alpha: 0.13), 0.0),
            (NSColor(srgbRed: 0.04, green: 0.06, blue: 0.09, alpha: 0.30), 0.58),
            (NSColor(srgbRed: 0.82, green: 0.92, blue: 1, alpha: 0.06), 1.0))
        g?.draw(in: path, angle: -65)
        NSGraphicsContext.restoreGraphicsState()

        // 四角括号：左上 + 右下各一条 L，主色，50% 透明
        let c = T.pri.withAlphaComponent(0.5)
        c.setFill()
        let inset: CGFloat = 5, arm: CGFloat = 9, thick: CGFloat = 1
        let w = bounds.width, h = bounds.height
        // 左上
        NSRect(x: inset, y: h - inset - thick, width: arm, height: thick).fill()
        NSRect(x: inset, y: h - inset - arm, width: thick, height: arm).fill()
        // 右下
        NSRect(x: w - inset - arm, y: inset, width: arm, height: thick).fill()
        NSRect(x: w - inset - thick, y: inset, width: thick, height: arm).fill()
    }

    /// 岩石：哑光 —— 关键**没有**高光反射，只有一道很弱的顶光和一圈内阴影。
    private func paintStone(_ path: NSBezierPath, _ dark: Bool) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let g = NSGradient(colorsAndLocations:
            (NSColor(white: 1, alpha: 0.05), 0.0),
            (NSColor(white: 0, alpha: 0.18), 1.0))
        g?.draw(in: path, angle: -78)
        // 内阴影：沿顶边内侧压一道暗，做出「凹进去」的错觉
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                 xRadius: max(0, radius - 1), yRadius: max(0, radius - 1))
        NSColor(white: 0, alpha: 0.28).setStroke()
        inner.lineWidth = 2
        inner.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 深渊：两团色雾（左上荧绿、右下紫）+ 一圈 conic 虹彩细边。
    /// 虹彩是「油膜」的翻译 —— 一道环上颜色绕着走，单色描边出不来这个意思。
    private func paintCthulhu(_ path: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let g1 = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.31, green: 0.88, blue: 0.63, alpha: 0.11), 0.0),
            (NSColor(srgbRed: 0.31, green: 0.88, blue: 0.63, alpha: 0), 1.0))
        g1?.draw(fromCenter: NSPoint(x: bounds.width * 0.2, y: bounds.height),
                 radius: 0, toCenter: NSPoint(x: bounds.width * 0.2, y: bounds.height),
                 radius: max(bounds.width, bounds.height) * 0.75, options: [])
        let g2 = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 0.15), 0.0),
            (NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 0), 1.0))
        g2?.draw(fromCenter: NSPoint(x: bounds.width * 0.9, y: 0),
                 radius: 0, toCenter: NSPoint(x: bounds.width * 0.9, y: 0),
                 radius: max(bounds.width, bounds.height) * 0.7, options: [])
        NSGraphicsContext.restoreGraphicsState()

        // 虹彩：四段主色/副色交替描在 1px 的内框上，用虚线相位错开
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                 xRadius: radius, yRadius: radius)
        inner.lineWidth = 1.5
        let colors = [T.pri, T.pri2, NSColor(srgbRed: 0.22, green: 0.71, blue: 1, alpha: 1), T.pri]
        // 用 conic 近似不了，就沿框画四段：上绿、右紫、下蓝、左绿
        for (i, c) in colors.enumerated() {
            c.withAlphaComponent(0.45).setStroke()
            let seg = NSBezierPath()
            let box = bounds.insetBy(dx: 0.75, dy: 0.75)
            switch i {
            case 0: seg.move(to: NSPoint(x: box.minX + radius, y: box.maxY))
                    seg.line(to: NSPoint(x: box.maxX - radius, y: box.maxY))
            case 1: seg.move(to: NSPoint(x: box.maxX, y: box.maxY - radius))
                    seg.line(to: NSPoint(x: box.maxX, y: box.minY + radius))
            case 2: seg.move(to: NSPoint(x: box.maxX - radius, y: box.minY))
                    seg.line(to: NSPoint(x: box.minX + radius, y: box.minY))
            default: seg.move(to: NSPoint(x: box.minX, y: box.minY + radius))
                     seg.line(to: NSPoint(x: box.minX, y: box.maxY - radius))
            }
            seg.lineWidth = 1.5
            seg.stroke()
        }
    }

    /// 吸血鬼：顶部一团酒红晕（丝绒在暗处的反光）+ 一圈铜线内框。
    private func paintVampire(_ path: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let g = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.76, green: 0.12, blue: 0.26, alpha: 0.12), 0.0),
            (NSColor(srgbRed: 0.76, green: 0.12, blue: 0.26, alpha: 0), 1.0))
        g?.draw(fromCenter: NSPoint(x: bounds.midX, y: bounds.height * 1.2),
                 radius: 0, toCenter: NSPoint(x: bounds.midX, y: bounds.height * 1.2),
                 radius: max(bounds.width, bounds.height) * 0.85, options: [])
        NSGraphicsContext.restoreGraphicsState()

        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: radius, yRadius: radius)
        NSColor(srgbRed: 0.60, green: 0.45, blue: 0.25, alpha: 0.24).setStroke()
        inner.lineWidth = 1
        inner.stroke()
    }

    /// 奇幻：金线**双**描边（外框 + 内缩 4px 的第二圈）+ 四角金点。
    private func paintFantasy(_ path: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let g = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.48, green: 0.82, blue: 1, alpha: 0.08), 0.0),
            (NSColor(srgbRed: 0.48, green: 0.82, blue: 1, alpha: 0), 1.0))
        g?.draw(fromCenter: NSPoint(x: bounds.midX, y: bounds.height * 1.1),
                 radius: 0, toCenter: NSPoint(x: bounds.midX, y: bounds.height * 1.1),
                 radius: max(bounds.width, bounds.height) * 0.62, options: [])
        NSGraphicsContext.restoreGraphicsState()

        let gold = NSColor(srgbRed: 0.85, green: 0.70, blue: 0.35, alpha: 1)
        gold.withAlphaComponent(0.28).setStroke()
        do {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: radius, yRadius: radius)
            p.lineWidth = 1
            p.stroke()
            let q = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4),
                                 xRadius: max(0, radius - 4), yRadius: max(0, radius - 4))
            gold.withAlphaComponent(0.14).setStroke()
            q.lineWidth = 1
            q.stroke()
        }
        // 四角符点
        gold.withAlphaComponent(0.55).setFill()
        let r: CGFloat = 1.4, inset: CGFloat = 7
        for p in [NSPoint(x: inset, y: inset),
                  NSPoint(x: bounds.width - inset, y: inset),
                  NSPoint(x: inset, y: bounds.height - inset),
                  NSPoint(x: bounds.width - inset, y: bounds.height - inset)] {
            NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
        }
    }

    /// 镜面边（毛玻璃 / 液态玻璃共用）：上沿一道白、下沿一道淡白。
    /// 网页版是 `inset 0 1px 0 rgba(255,255,255,.66)` 那种「玻璃反光」。
    private func paintMirrorEdge(_ path: NSBezierPath, _ dark: Bool) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSColor(white: 1, alpha: dark ? 0.10 : 0.62)
            .setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        NSColor(white: 1, alpha: dark ? 0.05 : 0.24)
            .setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - 毛玻璃（自绘模糊）

/// 卡片底下那层「透过玻璃看到的背景」。
///
/// **为什么不用 `NSVisualEffectView`：** 试过，不行。窗口里只要有 `.withinWindow`
/// 的 NSVisualEffectView，AppKit 就给整个窗口单开一条合成通道，那条通道里
/// `NSApp.appearance` 不生效 —— 表现是「设了深色，只要卡片上玻璃，整屏立刻
/// 退回系统浅色」。给 view 显式设 appearance 也没用。
///
/// 所以自己来：先把壁纸按窗口尺寸模糊一次缓存住，卡片绘制时按自己在窗口里的
/// 位置从那张图上取一块 —— 视觉上就是「背后的东西被磨砂了」。
/// 滚动时会有轻微错位，但图本身是糊的，肉眼看不出。
@MainActor
final class GlassBackdrop: NSView {

    var radius: CGFloat = 16 { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        needsDisplay = true       // 挪位置了就重新取一块
    }

    override func draw(_ dirtyRect: NSRect) {
        let winSize = window?.contentView?.bounds.size ?? .zero
        guard winSize.width > 1, let full = FrostCache.shared.image(window: winSize) else {
            NSColor.black.withAlphaComponent(0.06).setFill()
            bounds.fill()
            return
        }
        // convert(to: nil) 给的是窗口坐标（左下原点），跟 NSImage 的坐标系一致
        let inWin = convert(bounds, to: nil)
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        full.draw(in: bounds, from: inWin, operation: .sourceOver, fraction: 1)
        // 模糊背景之上压卡片那层纱 —— 透明度就是设置里那根「卡片不透明度」滑杆。
        // 这层必须画在这儿：`PanelView` 的 layer 背景在子视图**下面**，
        // 只靠它压不住这张不透明的模糊图（卡片会整个亮起来、字看不清）。
        T.cardBg.setFill()
        bounds.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 整窗尺寸的模糊壁纸。同一张壁纸 + 同一组参数只算一次。
@MainActor
final class FrostCache {
    static let shared = FrostCache()

    private var cacheKey = ""
    private var cached: NSImage?
    private var loading = false

    func image(window size: NSSize) -> NSImage? {
        guard let key = Appearance.shared.effectiveBg else { return nil }
        let blur = T.glass.blur
        let sat = T.glass.sat
        let ck = "\(key)|\(Int(blur))|\(String(format: "%.2f", sat))|\(Int(size.width))x\(Int(size.height))"
        if ck == cacheKey { return cached }

        guard let src = WallCache.shared.cached(key) else {
            if !loading {
                loading = true
                WallCache.shared.image(key) { _ in
                    MainActor.assumeIsolated {
                        FrostCache.shared.loading = false
                        FrostCache.shared.cacheKey = ""      // 让下一次重算
                        NSApp.windows.forEach { $0.contentView?.needsDisplay = true }
                    }
                }
            }
            return cached
        }
        cached = FrostCache.blur(src, size: size, radius: blur, sat: sat)
        cacheKey = ck
        return cached
    }

    /// cover 铺满 → 缩到 1/4 再模糊（半径也跟着除 4，性能差二十倍）→ 调饱和 → 放大回来
    static func blur(_ img: NSImage, size: NSSize, radius: CGFloat, sat: CGFloat) -> NSImage? {
        guard let tiff = img.tiffRepresentation, let src = CIImage(data: tiff) else { return nil }
        let s = img.size
        guard s.width > 1, s.height > 1 else { return nil }
        let k = max(size.width / s.width, size.height / s.height)
        var out = src.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let crop = CGRect(x: (out.extent.width - size.width) / 2,
                          y: (out.extent.height - size.height) / 2,
                          width: size.width, height: size.height)
        out = out.cropped(to: crop)
             .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))

        let f: CGFloat = 4
        out = out.transformed(by: CGAffineTransform(scaleX: 1 / f, y: 1 / f))
        if let b = CIFilter(name: "CIGaussianBlur") {
            b.setValue(out.clampedToExtent(), forKey: kCIInputImageKey)
            b.setValue(max(0.1, radius / f), forKey: kCIInputRadiusKey)
            if let o = b.outputImage { out = o.cropped(to: out.extent) }
        }
        if let c = CIFilter(name: "CIColorControls") {
            c.setValue(out, forKey: kCIInputImageKey)
            c.setValue(sat, forKey: kCIInputSaturationKey)
            if let o = c.outputImage { out = o }
        }
        out = out.transformed(by: CGAffineTransform(scaleX: f, y: f))
        let rect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        guard let cg = CIContext(options: [.useSoftwareRenderer: false])
                .createCGImage(out, from: rect) else { return nil }
        return NSImage(cgImage: cg, size: size)
    }
}
