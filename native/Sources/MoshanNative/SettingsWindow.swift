import AppKit

/// 顶栏那颗齿轮打开的面板。
///
/// 只放**真会改到东西**的几项：外观、新卡片默认高度、登录自启、中台入口、版本。
/// 不做只读的信息墙 —— 那种面板点开看两眼，之后再也没有打开的理由。
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {

    static let shared = SettingsWindow()

    /// 外观换了要把主界面重建一遍：各处的 layer 背景存的是 CGColor 快照，
    /// 不重建的话先导是旧底色、卡片却是新底色，看着像花了。
    var onAppearanceChange: (() -> Void)?

    static let appearanceKey = "moshan.appearance"
    /// 新卡片的默认行数（0 = 按卡片类型的默认值，见 CardRows）
    private static let heightOptions: [Int] = [0, CardH.compact, CardH.normal, CardH.tall]

    private var window: NSWindow?
    private var page: FlippedView?
    private var appSeg: NSSegmentedControl?
    private var cardSeg: NSSegmentedControl?
    private var loginBox: NSButton?
    /// 外观那三排（皮肤 / 强调色 / 背景），换完要回填选中态
    private var skinTiles: [String: SkinSwatch] = [:]
    private var accentDots: [String: AccentDot] = [:]
    private var bgTiles: [String: BgTile] = [:]
    private var accRow: NSStackView?
    private var accentNoteLabel: NSTextField?
    private var colorWell: NSColorWell?

    /// 自测截图用
    var debugWindow: NSWindow? { window }

    // MARK: - 打开

    func show() {
        if window == nil { build() }
        syncControls()
        guard let w = window else { return }
        // App 已经在前台时别再 activate 一遍：新系统里这一下会让 App 重新
        // 整理窗口顺序，主窗口一被提到前面，设置面板就只剩「闪一下」。
        // 顺序也有讲究：先激活、再开窗，否则激活那一下会把 key 抢回主窗口。
        if !NSApp.isActive {
            if #available(macOS 14, *) { NSApp.activate() }
            else { NSApp.activate(ignoringOtherApps: true) }
        }
        w.center()
        w.makeKeyAndOrderFront(nil)
        // 无论刚才谁在最前，面板都再压一次，并明确拿回 key（不然后面点分段控件要点两下）
        w.orderFrontRegardless()
        w.makeKey()
        // AppKit 第一次上屏时会按内容把窗口往回缩（实测 540 → 237），
        // 所以上屏之后再钉一次。用 setFrame 而不是 setContentSize：
        // 后者在这次的时序里被布局覆盖了，前者是直接改 frame。
        let h = max(360, w.frame.height)
        w.setFrame(NSRect(x: w.frame.origin.x, y: w.frame.origin.y, width: 540, height: h),
                   display: true)
    }

    /// 每次打开都按存档摆一遍：外面（托盘/别处）改过的话，别显得没生效
    private func syncControls() {
        let mode = UserDefaults.standard.string(forKey: Self.appearanceKey) ?? "system"
        appSeg?.selectedSegment = ["system": 0, "light": 1, "dark": 2][mode] ?? 0
        cardSeg?.selectedSegment = heightIndex(UserDefaults.standard.double(forKey: BoardStore.defaultHeightKey))
        loginBox?.state = LoginItem.isEnabled ? .on : .off
        syncAppearance()
    }

    /// 换皮肤/强调色之后把这一页整个重搭：label 的 textColor 是当初取到的
    /// NSColor 快照，`T.text` 换了对象之后它们还指着旧的 —— 不重建就会
    /// 「窗口底变了、字还是旧颜色」。
    func refreshLook() {
        guard let w = window else { return }
        let f = w.frame
        w.close()
        window = nil
        build()
        guard let nw = window else { return }
        nw.setFrame(f, display: true)
        syncControls()
        nw.makeKeyAndOrderFront(nil)
    }

    private func heightIndex(_ raw: CGFloat) -> Int {
        // 老版本存的是像素（220/300/420），换算成行数再比
        var h = raw
        if h > CGFloat(CardGridSpec.maxRows) {
            h = ((h + T.gap) / (CardGridSpec.rowH + T.gap)).rounded()
        }
        for (i, v) in Self.heightOptions.enumerated() where abs(CGFloat(v) - h) < 1 { return i }
        return 0
    }

    // MARK: - 装配

    private func build() {
        // 重搭时旧控件已经跟着旧 page 一起丢了，字典得清空，不然会指向僵尸视图
        skinTiles.removeAll()
        accentDots.removeAll()
        bgTiles.removeAll()
        accRow = nil
        accentNoteLabel = nil
        colorWell = nil

        let page = FlippedView()
        page.wantsLayer = true
        page.layer?.backgroundColor = T.page.cgColor
        self.page = page

        // 每一块分组都要跟主列同宽。NSStackView 的 `.width` 对齐在
        // 「栈自身宽度由子视图决定」时会退化成各自按内容宽、靠一边排 ——
        // 现场就是五个卡片宽度各不相同、整体缩到右边。改成显式约束。
        let sections = [appearanceSection(),
                        cardSection(),
                        startupSection(),
                        hubSection(),
                        aboutSection()]
        let col = vstack(sections, spacing: 12, align: .leading)
        col.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(col)

        var cs: [NSLayoutConstraint] = [
            col.topAnchor.constraint(equalTo: page.topAnchor, constant: 18),
            col.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 18),
            col.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -18),
            // 宽度直接钉死：整页宽的来源就是这一条。
            // 只靠 leading/trailing 撑的话，Auto Layout 解得的是「内容最小宽」（191），
            // 窗口跟着缩成 237 —— 文字全被压断就是这么来的。
            col.widthAnchor.constraint(equalToConstant: 504)
        ]
        for s in sections { cs.append(s.widthAnchor.constraint(equalTo: col.widthAnchor)) }
        NSLayoutConstraint.activate(cs)

        // 尺寸由内容撑：col 宽 504 + 两侧 18，正好 540
        page.translatesAutoresizingMaskIntoConstraints = false
        let vc = NSViewController()
        vc.view = page
        page.layoutSubtreeIfNeeded()
        let fit = col.fittingSize.height
        vc.preferredContentSize = NSSize(width: 540, height: min(760, max(360, fit + 36)))

        let w = NSWindow(contentViewController: vc)
        w.title = "设置"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.backgroundColor = T.page
        w.delegate = self
        w.minSize = NSSize(width: 540, height: 320)
        try? "page.fit=\(page.fittingSize) page.cons=\(page.constraints.count) col.fit=\(col.fittingSize) pref=\(vc.preferredContentSize) win=\(w.frame)\n"
            .write(toFile: "/tmp/settings-fit.txt", atomically: true, encoding: .utf8)
        window = w
    }

    /// 一张分组卡：标题 +（可选）一句说明 + 若干行
    private func section(_ title: String, _ sub: String?, _ rows: [NSView]) -> NSView {
        let box = PanelView()
        box.fill = T.cardBg
        box.border = T.line
        box.radius = T.radiusSm + 2
        box.translatesAutoresizingMaskIntoConstraints = false

        var items: [NSView] = [tx(title, size: 12.5, weight: .semibold)]
        if let sub { items.append(tx(sub, size: 11.5, color: T.text3, lines: 2)) }
        items.append(contentsOf: rows)

        let col = vstack(items, spacing: 9, align: .leading)
        col.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(col)
        var cs: [NSLayoutConstraint] = [
            col.topAnchor.constraint(equalTo: box.topAnchor, constant: 13),
            col.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            col.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            col.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -13)
        ]
        // 行里的 spacer 要能拉开，就得让每一行跟内列同宽
        for v in items { cs.append(v.widthAnchor.constraint(equalTo: col.widthAnchor)) }
        NSLayoutConstraint.activate(cs)
        return box
    }

    /// 一行：左边标签，右边控件
    private func row(_ title: String, _ control: NSView) -> NSView {
        let label = tx(title, size: 12.5, color: T.text2)
        // 标签不许被压：窄一点时宁可截控件，也别把它挤成一根竖线
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r = hstack([label, spacer(), control], spacing: 10)
        r.translatesAutoresizingMaskIntoConstraints = false
        return r
    }

    private func small(_ title: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = T.font(11.5)
        return b
    }

    // MARK: - 各分组

    private func appearanceSection() -> NSView {
        let seg = NSSegmentedControl(labels: ["跟随系统", "浅色", "深色"],
                                     trackingMode: .selectOne,
                                     target: self, action: #selector(appChanged(_:)))
        seg.controlSize = .small
        seg.font = T.font(12)
        appSeg = seg

        // —— 皮肤：四张预览卡，每张画成「一块底 + 两张迷你卡」——
        var skins: [NSView] = []
        for info in Appearance.shared.skins {
            let t = SkinSwatch(info: info)
            t.selected = Appearance.shared.skin == info.id
            t.onClick = { [weak self] in self?.pickSkin(info.id) }
            skinTiles[info.id] = t
            skins.append(t)
        }
        let skinRow = hstack(skins, spacing: 9)
        skinRow.translatesAutoresizingMaskIntoConstraints = false

        // —— 强调色：服务端那八个预设 + 取色器 ——
        var dots: [NSView] = []
        for p in Appearance.shared.presets {
            let d = AccentDot(hex: p.hex, tip: p.name)
            d.selected = Appearance.shared.accent.lowercased() == p.hex.lowercased()
            d.onClick = { [weak self] in self?.pickAccent(p.hex) }
            accentDots[p.hex.lowercased()] = d
            dots.append(d)
        }
        let well = NSColorWell()
        well.target = self
        well.action = #selector(colorWellChanged(_:))
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 34).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        well.toolTip = "自定义颜色"
        if let v = T.rgbValue(Appearance.shared.accent) { well.color = NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1) }
        colorWell = well
        dots.append(well)
        let accRow = hstack(dots, spacing: 8)
        accRow.translatesAutoresizingMaskIntoConstraints = false
        self.accRow = accRow

        let accNote = tx(accentNoteText(), size: 11, color: T.text3, lines: 1)
        accentNoteLabel = accNote

        // —— 背景：跟随皮肤 + 六张预设（缩略图拉服务端那张真图）——
        var walls: [NSView] = []
        let auto = BgTile(key: "auto", name: "跟随皮肤", note: "每套用自己的默认底", kind: .auto)
        auto.selected = Appearance.shared.bg == "auto"
        auto.onClick = { [weak self] in self?.pickBg("auto") }
        bgTiles["auto"] = auto
        walls.append(auto)
        for b in Appearance.shared.bgs {
            let t = BgTile(key: b.key, name: b.name, note: b.note, kind: .preset)
            t.selected = Appearance.shared.bg == b.key
            t.onClick = { [weak self] in self?.pickBg(b.key) }
            bgTiles[b.key] = t
            walls.append(t)
        }
        let wallRow = hstack(walls, spacing: 6)
        wallRow.translatesAutoresizingMaskIntoConstraints = false

        return section("外观",
                       "跟网页版共用同一份外观配置（服务端 appearance.json），改完两边都是这个样子。",
                       [row("配色", seg),
                        head("皮肤", "四套皮肤改的是底色 / 圆角 / 卡片质感；经典那套保留原来的靛紫"),
                        skinRow,
                        head("强调色", nil),
                        accRow,
                        accNote,
                        head("背景", "只有非经典皮肤才铺壁纸，卡片在上面会透出来"),
                        wallRow])
    }

    /// 小标题（分组里的一条）
    private func head(_ title: String, _ sub: String?) -> NSView {
        let t = tx(title, size: 12.5, color: T.text2)
        guard let sub else { return t }
        let s = tx(sub, size: 11, color: T.text3, lines: 2)
        let v = vstack([t, s], spacing: 2)
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }

    private func accentNoteText() -> String {
        Appearance.shared.skin == "classic"
            ? "经典皮肤保留原靛紫；选「拟物 / 扁平毛玻璃 / 液态玻璃」后强调色才生效"
            : "四套皮肤共用这一个色，换皮肤颜色跟过去"
    }

    private func cardSection() -> NSView {
        let seg = NSSegmentedControl(labels: ["默认", "3 行", "5 行", "8 行"],
                                     trackingMode: .selectOne,
                                     target: self, action: #selector(cardHeightChanged(_:)))
        seg.controlSize = .small
        seg.font = T.font(12)
        cardSeg = seg
        return section("卡片",
                       "只影响之后加进板里的卡。已经摆好的，用顶栏那颗「卡片大小」一次改完整块板。",
                       [row("新卡片默认高度", seg)])
    }

    private func startupSection() -> NSView {
        let b = NSButton(checkboxWithTitle: "登录时自动打开墨山",
                         target: self, action: #selector(loginChanged(_:)))
        b.font = T.font(12.5)
        b.state = LoginItem.isEnabled ? .on : .off
        loginBox = b
        return section("启动", nil, [b])
    }

    private func hubSection() -> NSView {
        let cfg = MoshanConfig.load()
        let addr = tx("127.0.0.1:\(cfg.localPort) · TLS \(cfg.tlsPort)", size: 11.5, color: T.text2, mono: true)
        let root = tx(dataRootPath(), size: 11.5, color: T.text3)
        root.lineBreakMode = .byTruncatingMiddle
        root.toolTip = dataRootPath()

        let btns = hstack([small("在浏览器打开网页版", #selector(openWeb)),
                           spacer(),
                           small("数据根", #selector(openRoot)),
                           small("隐私权限", #selector(openPrivacy)),
                           small("服务日志", #selector(openLog))], spacing: 8)
        btns.translatesAutoresizingMaskIntoConstraints = false
        // 主页上原来有两颗「网页模式」（顶栏一颗、左栏底部一颗），都撤了，
        // 只在这里留一个 —— 它是过渡口，插件没原生化的部分才用得上。
        return section("中台",
                       "网页版是同一份数据的浏览器界面，插件还没原生化的部分在那里才完整。",
                       [row("服务地址", addr), root, btns])
    }

    private func aboutSection() -> NSView {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let text = v.map { "墨山 \($0) · 原生界面" } ?? "墨山 · 开发版（未打包）"
        return section("关于", nil, [row("版本", tx(text, size: 11.5, color: T.text3))])
    }

    // MARK: - 动作

    // MARK: 外观（皮肤 / 强调色 / 背景）

    private func pickSkin(_ id: String) {
        Appearance.shared.save(skin: id) { [weak self] err in
            self?.syncAppearance()
            if let err { self?.warn(err) }
        }
    }

    private func pickAccent(_ hex: String) {
        guard Appearance.shared.skin != "classic" else { return }   // 经典皮肤不吃强调色
        Appearance.shared.save(accent: hex) { [weak self] err in
            self?.syncAppearance()
            if let err { self?.warn(err) }
        }
    }

    private func pickBg(_ key: String) {
        Appearance.shared.save(bg: key) { [weak self] err in
            self?.syncAppearance()
            if let err { self?.warn(err) }
        }
    }

    @objc private func colorWellChanged(_ well: NSColorWell) {
        guard Appearance.shared.skin != "classic" else { return }
        let c = well.color.usingColorSpace(.sRGB) ?? well.color
        let hex = String(format: "#%02x%02x%02x",
                         Int(round(c.redComponent * 255)),
                         Int(round(c.greenComponent * 255)),
                         Int(round(c.blueComponent * 255)))
        Appearance.shared.save(accent: hex) { [weak self] err in
            self?.syncAppearance()
            if let err { self?.warn(err) }
        }
    }

    /// 选中态回填（换皮肤之后「强调色」是否可用也跟着变）
    private func syncAppearance() {
        let a = Appearance.shared
        for (id, t) in skinTiles { t.selected = a.skin == id }
        for (hex, d) in accentDots { d.selected = a.accent.lowercased() == hex }
        for (key, t) in bgTiles { t.selected = a.bg == key }
        accentNoteLabel?.stringValue = accentNoteText()
        let classic = a.skin == "classic"
        accRow?.alphaValue = classic ? 0.45 : 1
        accRow?.isHidden = false
        colorWell?.isEnabled = !classic
        page?.needsDisplay = true
    }

    private func warn(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "没存上"
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func appChanged(_ seg: NSSegmentedControl) {
        let modes = ["system", "light", "dark"]
        let mode = modes[max(0, min(modes.count - 1, seg.selectedSegment))]
        UserDefaults.standard.set(mode, forKey: Self.appearanceKey)
        switch mode {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        // 面板自己的底色也重设一次，否则只有卡片变了、窗口底还是旧的
        page?.layer?.backgroundColor = T.page.cgColor
        window?.backgroundColor = T.page
        onAppearanceChange?()
    }

    @objc private func cardHeightChanged(_ seg: NSSegmentedControl) {
        let h = Self.heightOptions[max(0, min(Self.heightOptions.count - 1, seg.selectedSegment))]
        UserDefaults.standard.set(Double(h), forKey: BoardStore.defaultHeightKey)
    }

    @objc private func loginChanged(_ box: NSButton) {
        let want = box.state == .on
        if let err = LoginItem.set(want) {
            let a = NSAlert()
            a.messageText = "没能改登录项"
            a.informativeText = err
            a.addButton(withTitle: "好")
            a.runModal()
        }
        box.state = LoginItem.isEnabled ? .on : .off
    }

    @objc private func openWeb() {
        if let url = MoshanConfig.load().dashURL { NSWorkspace.shared.open(url) }
    }

    @objc private func openRoot() {
        let p = dataRootPath()
        guard FileManager.default.fileExists(atPath: p) else { NSSound.beep(); return }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    @objc private func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    @objc private func openLog() {
        let p = ("~/Library/Application Support/Moshan/logs/sidecar.log" as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: p) {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
        } else {
            NSSound.beep()
        }
    }

    /// 数据根以 config.json 的 library_dir 为准（跟服务端同一个口径），读不到才退回默认
    private func dataRootPath() -> String {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: MoshanConfig.configPath)),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let root = obj["library_dir"] as? String, !root.isEmpty {
            return (root as NSString).expandingTildeInPath
        }
        return ("~/Documents/Moshan" as NSString).expandingTildeInPath
    }
}

// MARK: - 外观选择器（皮肤 / 强调色 / 背景）
//
// 三样都是自绘的小块：NSButton 做不出「带缩略图的选中卡」，
// 而这几块的核心就是缩略图 —— 光看「拟物 / 毛玻璃」两个词，谁也分不出差别。

/// 皮肤预览卡：一块该皮肤的底 + 两张迷你卡 + 一颗主色圆点。
final class SkinSwatch: NSView {
    private let info: SkinInfo
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var selected = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    init(info: SkinInfo) {
        self.info = info
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 108).isActive = true
        heightAnchor.constraint(equalToConstant: 78).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        toolTip = info.note ?? info.name
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        let p = SkinSwatch.preview(info.id)
        // 外卡
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        T.cardBg.setFill(); outer.fill()
        (selected ? T.pri : (hovering ? T.priLine : T.line)).setStroke()
        outer.lineWidth = selected ? 2 : 1
        outer.stroke()

        // 预览底
        let pv = NSRect(x: 5, y: 24, width: bounds.width - 10, height: 48)
        let pvPath = NSBezierPath(roundedRect: pv, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        pvPath.addClip()
        p.bg.setFill()
        pvPath.fill()
        // 两张迷你卡
        for r in [NSRect(x: pv.minX + 7, y: pv.maxY - 20, width: 42, height: 13),
                  NSRect(x: pv.minX + 7, y: pv.maxY - 36, width: 30, height: 13)] {
            let c = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            p.card.setFill(); c.fill()
            p.line.setStroke(); c.lineWidth = 1; c.stroke()
        }
        // 主色圆点
        let dot = NSRect(x: pv.maxX - 22, y: pv.minY + 8, width: 13, height: 13)
        p.pri.setFill()
        NSBezierPath(ovalIn: dot).fill()
        NSGraphicsContext.restoreGraphicsState()

        // 名字
        let attrs: [NSAttributedString.Key: Any] = [
            .font: T.font(11.5, selected ? .semibold : .regular),
            .foregroundColor: selected ? T.pri : T.text2
        ]
        let s = NSAttributedString(string: info.name, attributes: attrs)
        let size = s.size()
        s.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: 6))
    }

    /// 预览用的固定配色（浅色）。真身是动态色，缩略图不能跟着系统深浅跳。
    struct Preview { let bg, card, line, pri: NSColor }
    static func preview(_ id: String) -> Preview {
        func c(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                    green: CGFloat((v >> 8) & 0xff) / 255,
                    blue: CGFloat(v & 0xff) / 255, alpha: a)
        }
        switch id {
        case "g1": return Preview(bg: c(0xded9c9), card: c(0xf7f3e7), line: c(0x8f8773), pri: c(0x0a84ff))
        case "g2": return Preview(bg: c(0xd9e2ef), card: .white, line: c(0xdfe6f0), pri: c(0x0a84ff))
        case "g3": return Preview(bg: c(0xdde5f2), card: c(0xffffff, 0.62), line: c(0xffffff, 0.85), pri: c(0x0a84ff))
        default:   return Preview(bg: c(0xf3f4f8), card: .white, line: c(0xe5e8ef), pri: c(0x4f46e5))
        }
    }
}

/// 强调色小圆：24×24，选中的外面套一圈细环（照网页版 `.ac.on::after`）。
final class AccentDot: NSView {
    private let hex: String
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var selected = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    init(hex: String, tip: String) {
        self.hex = hex
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        toolTip = tip
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { onClick?() }

    var color: NSColor {
        guard let v = T.rgbValue(hex) else { return T.pri }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                       green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = selected ? 4 : (hovering ? 3 : 2)
        let r = bounds.insetBy(dx: inset, dy: inset)
        color.setFill()
        NSBezierPath(ovalIn: r).fill()
        if selected {
            color.withAlphaComponent(0.55).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.2, dy: 1.2))
            ring.lineWidth = 1.6
            ring.stroke()
        }
    }
}

/// 壁纸缩略图。缩略图直接拉服务端那张真图（`/__wall/<key>.jpg`），
/// 别处再画一遍预览就会跟真身不一样。`auto` 那张画成三段不同底色。
final class BgTile: NSView {
    enum Kind { case auto, preset }
    private let key: String
    private let label: String
    private let kind: Kind
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var selected = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    init(key: String, name: String, note: String?, kind: Kind) {
        self.key = key
        self.label = name
        self.kind = kind
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 64).isActive = true
        heightAnchor.constraint(equalToConstant: 66).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        toolTip = note ?? name
        if kind == .preset {
            WallCache.shared.image(key) { [weak self] _ in self?.needsDisplay = true }
        }
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: 0, y: 18, width: bounds.width, height: 46)
        let path = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        switch kind {
        case .auto:
            // 三套皮肤的默认底并排 —— 它本来就是「三张」不是一张
            for (i, v) in [UInt32(0xefe9db), UInt32(0xdbe7fb), UInt32(0xcfe2ff)].enumerated() {
                let w = box.width / 3
                NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255,
                        green: CGFloat((v >> 8) & 0xff) / 255,
                        blue: CGFloat(v & 0xff) / 255, alpha: 1).setFill()
                NSRect(x: box.minX + CGFloat(i) * w, y: box.minY, width: w + 0.5, height: box.height).fill()
            }
        case .preset:
            if let img = WallCache.shared.cached(key) {
                // aspectFill
                let s = img.size
                let scale = max(box.width / s.width, box.height / s.height)
                let w = s.width * scale, h = s.height * scale
                img.draw(in: NSRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
            } else {
                T.chip.setFill(); box.fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        (selected ? T.pri : (hovering ? T.priLine : T.line)).setStroke()
        path.lineWidth = selected ? 2 : 1
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: T.font(10.5, selected ? .semibold : .regular),
            .foregroundColor: selected ? T.pri : T.text2
        ]
        let s = NSAttributedString(string: label, attributes: attrs)
        let size = s.size()
        s.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: 2))
    }
}

/// 壁纸图缓存：同一张图在设置面板里可能被画很多次，每次重拉太浪费。
@MainActor
final class WallCache {
    static let shared = WallCache()
    private var imgs: [String: NSImage] = [:]
    private var loading: Set<String> = []

    func cached(_ key: String) -> NSImage? { imgs[key] }

    func image(_ key: String, done: @escaping (NSImage?) -> Void) {
        if let i = imgs[key] { done(i); return }
        guard !loading.contains(key) else { return }
        loading.insert(key)
        let cfg = MoshanConfig.load()
        guard let url = URL(string: "http://127.0.0.1:\(cfg.localPort)/__wall/\(key).jpg") else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let img = data.flatMap { NSImage(data: $0) }
            Task { @MainActor in
                if let img { WallCache.shared.imgs[key] = img }
                WallCache.shared.loading.remove(key)
                done(img)
            }
        }.resume()
    }
}
