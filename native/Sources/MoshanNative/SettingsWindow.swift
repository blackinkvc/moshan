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
        return section("外观", "换完主界面会立刻重画一遍。", [row("配色", seg)])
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
