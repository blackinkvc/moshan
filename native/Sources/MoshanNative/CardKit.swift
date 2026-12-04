import AppKit

// 卡片上那两样东西：**切换口径**和**图例**（2026-12-03）。
//
// 网页版每张卡右上角都有一排小芯片：「列表 / 甘特 / 消耗」「花费 / 用量 / 分时」
// 「近 7 天 / 近 30 天」，旁边还有一个「图例 ▸」。原生化那一版只搬了正文，
// 芯片全丢了 —— 于是「好几张卡不能切了」，同一张卡只能看到一种口径。
//
// 这里给一套原生版：
//   · `MChips` —— 一排小芯片（单选），选中项记在 `MCardPick` 里，刷新后还是那一档
//   · `MLegend` / `MLegendButton` —— 标题行那颗小问号，点开一段人话解释这张卡在看什么
//   · `mSwitchCard` —— 把「芯片 + 图例 + 按档位重画正文」拼成一张卡
//
// 换档只重画正文，不重新拉接口：数据是同一份，重拉一遍要等网络，还会闪。

// MARK: - 图例

/// 一张卡的人话说明：标题 + 几段话 + 可选色块图例。
struct MLegend {
    var title: String
    var lines: [String]
    var swatches: [(String, NSColor)]

    init(_ title: String, _ lines: [String], swatches: [(String, NSColor)] = []) {
        self.title = title
        self.lines = lines
        self.swatches = swatches
    }
}

/// 标题行那颗「?」。点开一个 transient 气泡：点别处自动收起，不用管它。
@MainActor
final class MLegendButton: NSButton {
    private let legend: MLegend
    private var pop: NSPopover?

    init(_ legend: MLegend) {
        self.legend = legend
        super.init(frame: .zero)
        isBordered = false
        title = "?"
        font = T.font(9.5, .semibold)
        contentTintColor = T.text3
        target = self
        action = #selector(tap)
        toolTip = "图例：这张卡在看什么"
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = T.line.cgColor
        layer?.backgroundColor = T.chip.cgColor
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    @objc private func tap() {
        if let p = pop, p.isShown { p.performClose(nil); return }
        let vc = LegendBox(legend)
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.contentViewController = vc
        let fit = vc.view.fittingSize
        p.contentSize = NSSize(width: max(250, fit.width), height: fit.height)
        p.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        pop = p
    }
}

@MainActor
private final class LegendBox: NSViewController {
    private let legend: MLegend
    init(_ l: MLegend) { legend = l; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func loadView() {
        let root = NSView()
        var rows: [NSView] = [tx(legend.title, size: 12.5, weight: .semibold, color: T.text,
                                 lines: 2)]
        rows[0].widthAnchor.constraint(equalToConstant: 246).isActive = true
        for line in legend.lines {
            let t = tx(line, size: 11, color: T.text2, lines: 0)
            t.widthAnchor.constraint(equalToConstant: 246).isActive = true
            t.preferredMaxLayoutWidth = 246
            rows.append(t)
        }
        for (name, color) in legend.swatches {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = color.cgColor
            dot.layer?.cornerRadius = 3
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 10),
                dot.heightAnchor.constraint(equalToConstant: 10),
            ])
            rows.append(hstack([dot, tx(name, size: 10.5, color: T.text2)], spacing: 7))
        }
        let st = vstack(rows, spacing: 7)
        st.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(st)
        NSLayoutConstraint.activate([
            st.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            st.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 13),
            st.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -13),
            st.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        view = root
    }
}

// MARK: - 芯片

/// 一颗小芯片。自己画：系统的 borderless 按钮没法把左右内边距和圆角做对，
/// 而这几颗东西在很多卡上重复出现，样式必须一致。
@MainActor
final class MChip: NSControl {
    let key: String
    private let label: String
    var on: Bool = false { didSet { needsDisplay = true } }
    var onTap: ((String) -> Void)?

    /// 身份色小点：客户端 / agent / 模型这一层「谁」的色（见 `Who`）。
    /// nil = 这颗芯片讲的不是某个人（「全部」「表格」这种档位），不画点。
    var dot: NSColor? { didSet { needsDisplay = true } }

    init(key: String, label: String, on: Bool, dot: NSColor? = nil) {
        self.key = key
        self.label = label
        self.on = on
        self.dot = dot
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private var attrs: [NSAttributedString.Key: Any] {
        [.font: T.font(10.5, on ? .semibold : .regular),
         .foregroundColor: on ? T.pri : T.text3]
    }

    override var intrinsicContentSize: NSSize {
        let s = (label as NSString).size(withAttributes: attrs)
        // 有点就多给 8pt（点 + 间距），否则芯片左右内边距会不对称
        return NSSize(width: ceil(s.width) + 15 + (dot == nil ? 0 : 8), height: 19)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        if on {
            T.priSoft.setFill()
            p.fill()
            T.priLine.setStroke()
            p.lineWidth = 1
            p.stroke()
        } else {
            T.chip.setFill()
            p.fill()
        }
        let s = (label as NSString).size(withAttributes: attrs)
        let dx: CGFloat = dot == nil ? 0 : 8
        let x0 = (bounds.width - s.width - dx) / 2
        if let dot {
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: x0, y: (bounds.height - 6) / 2,
                                        width: 6, height: 6)).fill()
        }
        (label as NSString).draw(at: NSPoint(x: x0 + dx,
                                             y: (bounds.height - s.height) / 2),
                                 withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) { onTap?(key) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 一排单选芯片。
///
/// 溢出处理：芯片按内容拿宽度，外面的卡片窄了就**裁掉右边的尾巴**，绝不越出卡片。
/// 原来是把 NSStackView 四边钉在本视图上：一旦内容比容器宽，Auto Layout 只能
/// 丢掉其中一条约束，整排就朝左栽出去 —— 窄卡里「全部 / WorkBuddy / TRAE」
/// 会跑到卡片外面，看着像渲染坏了（2026-12-04 在 Agent 监控那张小卡上撞见）。
@MainActor
final class MChips: NSView {
    private var chips: [MChip] = []
    private var row: NSStackView!
    var onPick: ((String) -> Void)?
    /// false = 只做展示（卡片里的统计行）：点一下不改高亮，免得「亮了却没换内容」。
    var interactive = true
    private(set) var current: String

    /// `dots` 只给「这一档讲的是谁」的芯片（客户端 / agent / 模型）：
    /// key → 身份色。档位类芯片（全部 / 表格 / 7 天）不在里面，就不画点。
    init(items: [(String, String)], current: String, dots: [String: NSColor] = [:]) {
        self.current = current
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true          // 裁掉溢出，别画到卡片外面
        row = NSStackView(views: items.map { it -> NSView in
            let c = MChip(key: it.0, label: it.1, on: it.0 == current, dot: dots[it.0])
            c.onTap = { [weak self] k in self?.pick(k) }
            chips.append(c)
            return c
        })
        row.orientation = .horizontal
        row.spacing = 4
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var intrinsicContentSize: NSSize {
        let h = chips.map { $0.intrinsicContentSize.height }.max() ?? 19
        let w = chips.reduce(CGFloat(0)) { $0 + $1.intrinsicContentSize.width }
            + row.spacing * CGFloat(max(0, chips.count - 1))
        return NSSize(width: ceil(w), height: h)
    }

    /// 放不下就**整颗不画**，别切半颗。
    ///
    /// 裁切（`masksToBounds`）能挡住溢出，但挡不住「半颗芯片」：窄卡里会露出
    /// 一个只有圆点、字被切掉的残片，比直接不显示更像坏了。
    /// 所以按可用宽度一颗一颗摆，摆不下的隐藏；**选中的那颗永远优先**——
    /// 万一它本来放不下，就从它开始重新摆一串（跳过前面那几颗）。
    override func layout() {
        super.layout()
        guard !chips.isEmpty else { return }
        let gap = row.spacing
        func widths() -> [CGFloat] { chips.map { $0.intrinsicContentSize.width } }
        let w = widths()
        func visible(from start: Int) -> [Bool] {
            var vis = [Bool](repeating: false, count: chips.count)
            var x: CGFloat = 0
            for i in start..<chips.count {
                let need = (x > 0 ? gap : 0) + w[i]
                guard x + need <= bounds.width + 0.5 else { break }
                vis[i] = true
                x += need
            }
            return vis
        }
        var vis = visible(from: 0)
        if let si = chips.firstIndex(where: { $0.key == current }), !vis[si] {
            vis = visible(from: si)
        }
        for (i, c) in chips.enumerated() where c.isHidden == vis[i] {
            c.isHidden = !vis[i]          // 只在真的要对调时才写，免得 isHidden 反复触发布局
        }
    }

    func pick(_ k: String) {
        guard interactive, k != current else { return }
        current = k
        for c in chips { c.on = (c.key == k) }
        onPick?(k)
    }
}

// MARK: - 换挡钮（一格里轮着换，不是一排）

/// 网页版那种「点一下换统计窗口」的小钮（`data-pzwin`）：只有一个格子，
/// 点一次换下一档。用在一排芯片已经排满、塞不下第二排的时候（母任务那张：六个视角 + 三个范围）。
@MainActor
final class MCycle: NSControl {
    private let keys: [String]
    private let labels: [String]
    private(set) var index: Int
    var onChange: ((String) -> Void)?

    var current: String { keys.indices.contains(index) ? keys[index] : "" }
    private var label: String { labels.indices.contains(index) ? labels[index] : "" }

    init(keys: [String], labels: [String], current: String) {
        self.keys = keys
        self.labels = labels
        self.index = keys.firstIndex(of: current) ?? 0
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        toolTip = "点一下换统计范围"
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private var attrs: [NSAttributedString.Key: Any] {
        [.font: T.font(10.5), .foregroundColor: T.text2]
    }

    override var intrinsicContentSize: NSSize {
        let s = (label as NSString).size(withAttributes: attrs)
        return NSSize(width: ceil(s.width) + 24, height: 19)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        T.chip.setFill()
        p.fill()
        let s = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: NSPoint(x: 8, y: (bounds.height - s.height) / 2),
                                 withAttributes: attrs)
        let ca: [NSAttributedString.Key: Any] = [.font: T.font(7, .semibold),
                                                 .foregroundColor: T.text3]
        ("▾" as NSString).draw(at: NSPoint(x: bounds.width - 13, y: (bounds.height - 9) / 2),
                               withAttributes: ca)
    }

    override func mouseDown(with event: NSEvent) {
        guard !keys.isEmpty else { return }
        index = (index + 1) % keys.count
        needsDisplay = true
        invalidateIntrinsicContentSize()
        onChange?(current)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - 记住选的那一档

/// 芯片的选择存 UserDefaults：页面 60 秒刷新一次会整片重建，
/// 不记的话用户刚切的档位下一次刷新就弹回第一个。
enum MCardPick {
    private static let key = "moshan.cardPick"
    private static var dict: [String: String] {
        get { (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static func get(_ card: String) -> String? { dict[card] }
    static func set(_ card: String, _ v: String) {
        var d = dict
        d[card] = v
        dict = d
    }
    /// 存过的那档还在就接着用，否则退回第一档
    static func resolved(_ card: String, _ keys: [String]) -> String {
        if let v = get(card), keys.contains(v) { return v }
        return keys.first ?? ""
    }
}

// MARK: - 带切换的卡

/// 插件页实现它：卡里换了一档、内容变高了，页面得把这张卡的行数撑上去，
/// 否则 NSStackView 会把矮不下的行直接压没（看起来就是「正文空了一半」）。
protocol CardFitHost: AnyObject {
    func ensureFit(_ card: NSView)
}

/// 内部可见：`mSwitchCard` 之外的卡（机器规格那种卡底要切档、自己管 paint 的）
/// 也得在换档后把卡撑高，不能只让 CardKit 自己用。
@MainActor
func requestFit(_ v: NSView) {
    var p: NSView? = v
    while let cur = p {
        if let h = cur as? CardFitHost {
            // 等这一轮布局跑完再量：刚 addArrangedSubview 完 fittingSize 还是旧的
            DispatchQueue.main.async { [weak v] in
                guard let v else { return }
                h.ensureFit(v)
            }
            return
        }
        p = cur.superview
    }
}
/// 一张卡：标题行放「芯片 + 图例」，正文按当前档位画。
///
/// `build` 返回（右上角小字, 正文若干行）。换档只调 `build` 重画正文，
/// 不重新拉数据；卡片本身还是同一块 `PanelView`，不闪、不丢滚动位置。
@MainActor
func mSwitchCard(_ title: String, icon: String,
                 legend: MLegend? = nil,
                 key: String,
                 chips: [(String, String)],
                 build: @escaping (String) -> (stat: String, rows: [NSView])) -> NSView {
    let stat = tx("", size: 10.5, color: T.text3, mono: true)
    let bar = MChips(items: chips, current: MCardPick.resolved(key, chips.map { $0.0 }))
    let trail = hstack([stat, bar], spacing: 9)
    let (panel, body) = cardShell(title, icon: icon, trailing: trail, legend: legend)

    weak var wBody: NSStackView? = body
    weak var wStat: NSTextField? = stat
    weak var wPanel: NSView? = panel

    func paint(_ k: String) {
        guard let body = wBody else { return }
        for v in body.arrangedSubviews {
            body.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let out = build(k)
        wStat?.stringValue = out.stat
        for v in out.rows { body.addArrangedSubview(v) }
        wPanel?.needsLayout = true
        wPanel?.superview?.needsLayout = true
        if let wPanel { requestFit(wPanel) }
        // 首次 paint 发生在卡片还没进视图层级的时候，`requestFit` 沿 superview
        // 找不到 PluginPage，撑高就落空了 —— 等一轮布局完再来一次。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak wPanel] in
            if let p = wPanel { requestFit(p) }
        }
    }

    bar.onPick = { k in
        MCardPick.set(key, k)
        paint(k)
    }
    paint(bar.current)
    return panel
}

/// 同上，但标题行多一颗「换挡钮」（范围：7 天 / 30 天 / 全部）。
/// 一排芯片放不下两组的时候用它 —— 母任务那张有六个视角，再加三个范围就撑爆了。
@MainActor
func mSwitchCard(_ title: String, icon: String,
                 legend: MLegend? = nil,
                 key: String,
                 chips: [(String, String)],
                 cycleKey: String, cycleItems: [(String, String)],
                 cycleStart: String? = nil,
                 build: @escaping (_ view: String, _ cycle: String) -> (stat: String, rows: [NSView])) -> NSView {
    let stat = tx("", size: 10.5, color: T.text3, mono: true)
    let bar = MChips(items: chips, current: MCardPick.resolved(key, chips.map { $0.0 }))
    // 没存过就落到 `cycleStart`（母任务那张默认 30 天，跟网页版一致），再不行才取第一档
    let cycKeys = cycleItems.map { $0.0 }
    let cycOn = MCardPick.get(cycleKey).flatMap { cycKeys.contains($0) ? $0 : nil }
        ?? cycleStart.flatMap { cycKeys.contains($0) ? $0 : nil }
        ?? cycKeys.first ?? ""
    let cyc = MCycle(keys: cycKeys, labels: cycleItems.map { $0.1 }, current: cycOn)
    let trail = hstack([stat, cyc, bar], spacing: 8)
    let (panel, body) = cardShell(title, icon: icon, trailing: trail, legend: legend)

    weak var wBody: NSStackView? = body
    weak var wStat: NSTextField? = stat
    weak var wPanel: NSView? = panel

    func paint(_ k: String, _ c: String) {
        guard let body = wBody else { return }
        for v in body.arrangedSubviews {
            body.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let out = build(k, c)
        wStat?.stringValue = out.stat
        for v in out.rows { body.addArrangedSubview(v) }
        wPanel?.needsLayout = true
        wPanel?.superview?.needsLayout = true
        if let wPanel { requestFit(wPanel) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak wPanel] in
            if let p = wPanel { requestFit(p) }
        }
    }

    bar.onPick = { k in
        MCardPick.set(key, k)
        paint(k, cyc.current)
    }
    cyc.onChange = { c in
        MCardPick.set(cycleKey, c)
        paint(bar.current, c)
    }
    paint(bar.current, cyc.current)
    return panel
}

/// 自测用：把一段图例渲染成一张 PNG。
/// 气泡本身是独立窗口，抓主窗抓不到它，所以直接画内容视图来验排版。
@MainActor
func mLegendSnapshot(_ l: MLegend, width: CGFloat = 274, to path: String) {
    let vc = LegendBox(l)
    let fit = vc.view.fittingSize
    vc.view.frame = NSRect(x: 0, y: 0, width: max(width, fit.width),
                           height: max(fit.height, 40))
    vc.view.layoutSubtreeIfNeeded()
    guard let rep = vc.view.bitmapImageRepForCachingDisplay(in: vc.view.bounds) else { return }
    vc.view.cacheDisplay(in: vc.view.bounds, to: rep)
    if let d = rep.representation(using: .png, properties: [:]) {
        try? d.write(to: URL(fileURLWithPath: path))
    }
}
