import AppKit

/// 主界面装配：左栏 + 主区 + 右栏（卡片抽屉），一本 Hub 一份 BoardStore，数据变了就重画。
/// 注意：**这里没有任何 WebView** —— P0 那个壳里嵌的网页已经拿掉了。
@MainActor
final class MainViewController: NSViewController {

    /// 一份数据源，左栏 / 板 / 右栏 / 插件页共用。
    /// 插件页（`PluginPage`）也要读它 —— 同一批卡片在两处显示，数据只该有一份。
    let hub = Hub()
    private let store = BoardStore()
    private let sidebar = SidebarView()
    private let board = BoardArea()
    private let rail = CardRail()
    private var railDivider = NSView()
    private var railWidth: NSLayoutConstraint!
    private var railOpen = true
    /// 「在中台里面打开」的那层网页（见 InHubWeb.swift）
    private var webHost: InHubWebView?
    /// 正在内嵌的是中台自己的哪一页（`?v=ops` / `?v=host`）：右栏要按它列卡。
    /// 60 秒轮询会走 `render()`，那边不看这个就会把右栏刷回当前板的 17 条。
    /// 网页那一层现在给右栏的清单（页面自述，见 `InHubWebView.cardsJS`）。
    /// 存一份是因为 hub 每 30 秒刷一次会走 `render()`，那条路不能把右栏退回「当前板的卡」。
    /// 网页页右栏的完整内容：**关于这个插件** + 只读面板 + 本页卡片。
    ///
    /// 三段分开存是因为它们从两条通道来（`onRail` / `onCards`），
    /// 而且来得有先后：先到的那份不能被后到的覆盖成空。
    /// 原生插件页的「这个插件是干嘛的」（来自 `/api/apps` 的 note）
    private var pluginAbout = ""

    private struct WebRailState {
        var name = ""
        var about = ""
        var panels: [RailPanel] = []
        var items: [(id: String, title: String)] = []
    }
    private var webRail: WebRailState?
    /// 当前占着内容区的原生插件页（nil = 板 / 网页）。右栏与顶栏按钮按它分派。
    private weak var currentPlugin: PluginPage?
    /// 最底下的壁纸层（外观设置里的「背景」）
    private var wallpaper: WallpaperView?
    /// 整窗重建（换深浅要重跑颜色表，光重绘不够）—— 由 AppDelegate 接上
    var onReload: (() -> Void)?

    /// 左栏：整列 244 ↔ 图标条 64（网页版 `body.side-off` 那条路数）。
    /// 收起不是消失 —— 品牌位、功能图标、齿轮都还在，点左上那颗折叠按钮就展开。
    private var sidebarWidth: NSLayoutConstraint!
    private var sidebarCompact = UserDefaults.standard.bool(forKey: MainViewController.sideCompactKey)
    static let sideCompactKey = "moshan.sideCompact"

    /// 托盘要跟着「连上没连上」变色，这里把状态透出去
    var onHubChange: ((Bool) -> Void)?
    var isHubOnline: Bool { hub.status.isOnline }

    override func loadView() {
        // 根视图必须带初始尺寸：`contentViewController` 会拿它的 frame 定窗口大小，
        // 给个 zero 的话窗口会被 Auto Layout 的 fittingSize 缩成 720 宽（三栏挤成一团）。
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1360, height: 880))
        root.wantsLayer = true
        // 底色交给最底下的壁纸层（WallpaperView）：它没图时自己填 T.page。
        // 这里再铺一层不透明色，壁纸就永远看不见了。
        root.layer?.backgroundColor = NSColor.clear.cgColor
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        build()
        wire()
        render()
        InHubWeb.shared.host = self     // 插件入口找不到控制器时从这里进来
        hub.start()
    }

    private func build() {
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = T.line.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        railDivider.wantsLayer = true
        railDivider.layer?.backgroundColor = T.line.cgColor
        railDivider.translatesAutoresizingMaskIntoConstraints = false

        for v in [sidebar, divider, board, railDivider, rail] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        // 壁纸层最后加、再沉到最底：卡片区是透明的，图从缝里透出来（网页版就是这个层次）
        let wall = WallpaperView()
        wall.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(wall, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            wall.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wall.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            wall.topAnchor.constraint(equalTo: view.topAnchor),
            wall.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        wall.show(Appearance.shared.effectiveBg)
        self.wallpaper = wall

        railWidth = rail.widthAnchor.constraint(equalToConstant: T.railWidth)
        sidebarWidth = sidebar.widthAnchor.constraint(
            equalToConstant: sidebarCompact ? T.sideCompactWidth : T.sidebarWidth)

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebarWidth,

            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: view.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            board.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            board.topAnchor.constraint(equalTo: view.topAnchor),
            board.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            railDivider.leadingAnchor.constraint(equalTo: board.trailingAnchor),
            railDivider.topAnchor.constraint(equalTo: view.topAnchor),
            railDivider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            railDivider.widthAnchor.constraint(equalToConstant: 1),

            rail.leadingAnchor.constraint(equalTo: railDivider.trailingAnchor),
            rail.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rail.topAnchor.constraint(equalTo: view.topAnchor),
            rail.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            railWidth,

            // 下面这两条是「窗口自己缩成一团」的解药：AppKit 会按约束把窗口
            // 缩到能撑住内容的最小尺寸（实测一路 1360 → 919 → 716），
            // 而我们的约束全是下限，等于没有下限。把主区的最小尺寸写死，
            // 它就只能缩到这里为止 —— 也顺便成了窗口的合理最小尺寸。
            board.widthAnchor.constraint(greaterThanOrEqualToConstant: 900),
            board.heightAnchor.constraint(greaterThanOrEqualToConstant: 800)
        ])

        // 上次退出时是收起的，这次照样收着起来（不带动画）
        if sidebarCompact { sidebar.setCompact(true) }
    }

    private func wire() {
        hub.onChange = { [weak self] in self?.render() }
        store.onChange = { [weak self] in self?.render() }

        sidebar.onSelectBoard = { [weak self] id in
            guard let self else { return }
            // 点左栏的板 = 回工作台：插件页还盖着的话，换的那块板在底下没人看得见
            if self.webHost != nil { self.closeWebHost() }
            self.store.select(id)
        }
        sidebar.onNewBoard = { [weak self] in
            guard let self else { return }
            if self.store.create() != nil { self.presentAddCards() }
        }
        sidebar.onRenameBoard = { [weak self] b in self?.presentRename(b) }
        sidebar.onDuplicateBoard = { [weak self] b in self?.store.duplicate(b.id) }
        sidebar.onDeleteBoard = { [weak self] b in
            guard let self, self.store.boards.count > 1 else { return }
            self.store.delete(b.id)
        }
        sidebar.onOpenApp = { [weak self] app in
            guard let self else { return }
            // 掉线的插件要先让中台拉起来；起来之后刷一次，左栏的灰点才会变绿
            AppLauncher.open(app, in: self.view.window) { [weak self] in
                Task { await self?.hub.refresh() }
            }
        }
        sidebar.onStopApp = { [weak self] app in
            guard let self else { return }
            AppLauncher.stop(app, in: self.view.window) { [weak self] in
                Task { await self?.hub.refresh() }
            }
        }
        sidebar.onUninstallApp = { [weak self] app in
            guard let self else { return }
            AppLauncher.uninstall(app, in: self.view.window) { [weak self] in
                Task { await self?.hub.refresh() }
            }
        }

        board.onAddCards = { [weak self] in self?.presentAddCards() }
        // 加插件：直接落到网页版那个「插件」面板（装包 / 插件仓库 / 第三方 / 外部应用
        // 四种装法 + 已装列表 + 更新）。原生不重造这一套 —— 拖包、选文件、粘网址
        // 在网页里都现成，重画一遍只会两边规则慢慢跑偏。
        board.onAddPlugin = { [weak self] in self?.openPluginManager() }
        board.onRefresh = { [weak self] in Task { await self?.hub.refresh() } }
        board.onToggleRail = { [weak self] in self?.toggleRail() }
        board.onSettings = { SettingsWindow.shared.show() }
        board.onToggleDark = { [weak self] in
            AppMode.toggle()
            // 颜色表是静态的（见 `T.isDarkNow`），换深浅必须重算一遍再重建，
            // 否则所有 layer 还举着上一套 CGColor 快照。
            Appearance.shared.applyCached()
            self?.onReload?()
            SettingsWindow.shared.refreshLook()
        }
        sidebar.onToggleCompact = { [weak self] in self?.toggleSidebar() }
        sidebar.onBack = { [weak self] in self?.closeWebHost() }
        sidebar.onSettings = { SettingsWindow.shared.show() }
        board.needsRender = { [weak self] in self?.render() }

        rail.onAdd = { [weak self] id in
            guard let self else { return }
            self.store.add(id, to: self.store.active)
        }
        rail.onRemove = { [weak self] id in
            guard let self else { return }
            self.store.remove(id, from: self.store.active)
        }
        rail.onPin = { [weak self] id in
            self?.board.togglePin(id)
        }
        board.onRailRefresh = { [weak self] in
            guard let self else { return }
            self.rail.render(store: self.store)
        }
        board.onRefreshPlugin = { [weak self] in self?.currentPlugin?.reload() }
        board.onToggleAdjustPlugin = { [weak self] in self?.currentPlugin?.toggleAdjust() }
    }

    // MARK: - 左栏开合

    /// 244 ↔ 64 的宽度动画。内容换形态（文字隐/现）跟宽度是分开的：
    /// 收起先换形态再滑窄（不然文字在 0.22 秒里被一路挤扁）；
    /// 展开反过来，等宽度到位才长回文字。
    private func toggleSidebar() {
        sidebarCompact.toggle()
        UserDefaults.standard.set(sidebarCompact, forKey: Self.sideCompactKey)
        let toCompact = sidebarCompact
        if toCompact { sidebar.setCompact(true) }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sidebarWidth.animator().constant = toCompact ? T.sideCompactWidth : T.sidebarWidth
            view.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            guard let self, !self.sidebarCompact else { return }
            self.sidebar.setCompact(false)
        })
    }

    // MARK: - 右栏开合

    /// 宽度约束动画：200ms 里把 208 滑成 0，主区自己跟着变宽
    /// （BoardArea.layout 里会看到列数跨过断点，再重排一次网格）。
    private func toggleRail() {
        railOpen.toggle()
        let open = railOpen
        if open { rail.alphaValue = 0; railDivider.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            railWidth.animator().constant = open ? T.railWidth : 0
            rail.animator().alphaValue = open ? 1 : 0
            railDivider.animator().alphaValue = open ? 1 : 0
            view.layoutSubtreeIfNeeded()
        }
    }

    func refreshFromMenu() {
        Task { await hub.refresh() }
    }

    /// 服务端口刚通（ServiceHost 报告 running）：立刻拉一轮，不要等轮询间隔。
    /// 冷启动时这一下能把「插件不出现」的空白从 5 秒压到 1 秒内。
    func serviceCameUp() {
        Task { await hub.refresh() }
    }

    /// 在中台里面打开一个网页：盖住「左栏右侧」整块，左栏还留着，顺手能切板/切插件。
    /// 看图 / 阅读 / 影音不走这里（它们用浮窗，页面大；浮窗上那颗「嵌入中台」也落到这儿）。
    private func ensureWebHost() -> InHubWebView {
        if let cur = webHost { return cur }
        let n = InHubWebView()
        view.addSubview(n)
        NSLayoutConstraint.activate([
            n.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            // 只占「板」那块：右边那列「本页卡片」要一直留着 —— 插件页开着的时候
            // 同样要能看这一页有哪些卡（2026-12-03 起显示的是**这一页**的卡）。
            n.trailingAnchor.constraint(equalTo: railDivider.leadingAnchor),
            // 上沿压在「问候 / 日期 / 在线 / 那排图标」下面：这条顶栏是常驻的，
            // 进插件页也不该消失（原来从 view.top 铺，一开插件整条被盖掉）。
            n.topAnchor.constraint(equalTo: board.topRowBottom, constant: 12),
            n.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        webHost = n
        return n
    }

    /// 加插件 = 打开网页版插件面板。
    ///
    /// `#plugins` 是给原生留的深链：dash 里那段脚本看到它就把面板摊开
    /// （和 `#card=` 同一套办法，不额外加接口）。装完插件左栏会在下一轮
    /// 轮询里自己冒出来，不用手动刷新。
    private func openPluginManager() {
        // 地址里塞一个时间戳：同一个 URL 再点一次时 WKWebView 不会重载，
        // 面板早被关掉就什么都不发生。换个 query 就重走一遍页面加载。
        let n = Int(Date().timeIntervalSince1970)
        guard let dash = hub.api.cfg.dashURL,
              let url = URL(string: dash.absoluteString + "&pn=\(n)#plugins") else { return }
        presentWeb(url: url, title: "插件")
    }

    /// 「回工作台」= 把盖在内容区上的那一层撤掉，露出下面的板。
    private func closeWebHost() {
        webHost?.removeFromSuperview()
        webHost = nil
        sidebar.setShowsBack(false)
        currentPlugin = nil
        webRail = nil
        pluginAbout = ""
        board.setPluginMode(false)
        rail.render(store: store)
    }

    /// `note` 是插件清单里那句「这个插件是干嘛的」，页面自己没自述 `about` 时兜底用。
    func presentWeb(url: URL, title: String, note: String? = nil) {
        sidebar.setShowsBack(true)
        currentPlugin = nil
        pluginAbout = ""
        // 这一层壳现在是透明的（壁纸要透上来），底下那排工作台卡片必须收起来，
        // 否则顶栏那 30px 会从缝里露出别人的卡。跟原生插件页同一个处理。
        board.setPluginMode(true)
        // 右栏不复用「当前板的 17 条」，也不在这里按 URL 猜。
        // 三样东西都由页面自己报（2026-12-09 起）：
        //   · `onRail`  → 关于这个插件 + 只读面板（设备状态、显示设置…）
        //   · `onCards` → 这一页有哪几块，点一行滚过去
        // 页面没报时，`note` 至少让右栏有一句人话，而不是「这一页没有自述卡片」。
        webRail = WebRailState(name: title, about: note ?? "")
        // 加载期间先写「正在读」：这时候退回「当前板的卡」正是用户抱怨的那个错
        rail.render(web: title, about: note ?? "", panels: [], ids: [], onPick: nil, loading: true)
        let host = ensureWebHost()
        host.onCards = { [weak self, weak host] name, items in
            guard let self, let host else { return }
            var w = self.webRail ?? WebRailState()
            w.name = name
            w.items = items
            self.webRail = w
            self.rail.render(web: w.name, about: w.about, panels: w.panels, ids: w.items,
                             onPick: { [weak host] id in host?.focusCard(id) })
        }
        host.onRail = { [weak self, weak host] name, about, panels in
            guard let self, let host else { return }
            var w = self.webRail ?? WebRailState()
            w.name = name
            // 页面自己写了就说页面这份；没写才留 `note` 那句
            if !about.isEmpty { w.about = about }
            w.panels = panels
            self.webRail = w
            self.rail.render(web: w.name, about: w.about, panels: w.panels, ids: w.items,
                             onPick: { [weak host] id in host?.focusCard(id) })
        }
        host.show(url, title: title)
    }

    /// 原生面板走同一条通道：同一块内容区、同一条顶栏，只是舞台里换成 AppKit 视图。
    func presentNative(_ panel: NSView, title: String, subtitle: String,
                       webFallback: URL?, reload: @escaping () -> Void,
                       about: String = "") {
        sidebar.setShowsBack(true)
        let page = panel as? PluginPage
        currentPlugin = page
        pluginAbout = about
        webRail = nil
        board.setPluginMode(page != nil)
        if let page {
            // 卡是异步铺的：铺完让右栏跟着更新（进来时它还只有 0 张）
            page.onCardsChanged = { [weak self] in
                guard let self, let p = self.currentPlugin else { return }
                self.rail.render(plugin: p, about: self.pluginAbout)
            }
            rail.render(plugin: page, about: pluginAbout)
        } else {
            rail.render(store: store)
        }
        ensureWebHost().showNative(panel, title: title, subtitle: subtitle,
                                   webFallback: webFallback, reload: reload)
    }

    /// 自测用：进调整模式（验证手柄是否常显）
    func selfTestAdjust() { board.toggleAdjust() }


    /// 自测用：点顶栏那颗「＋插件」（看面板是否真的摊开）
    func selfTestPlugins() { openPluginManager() }

    /// 自测用：直接进 Agent 监控页（看芯片与图例）
    func selfTestHostPage() {
        let page = HostworkPage()
        presentNative(page, title: "Agent 监控", subtitle: "本机 · agent 账本 / 流水",
                      webFallback: nil, reload: { [weak page] in page?.reload() })
        page.reload()
    }

    /// 自测用：直接进某个原生插件页（`inspect` / `hostwork` / `devices`）。
    /// 卡片导出探针靠它切页 —— 工作台那十几张卡一直在板上，插件页的卡得先切过去
    /// 才会进视图树（`dumpCards` 只扫当前页）。
    func selfTestPage(_ id: String) {
        switch id {
        case "hostwork":
            selfTestHostPage()
        case "inspect", "devices":
            let page: PluginPage = (id == "inspect") ? InspectPage() : DevicesPage()
            let name = (id == "inspect") ? "系统巡检" : "设备"
            let sub = (id == "inspect") ? "本机 · 巡检状态 / 服务网格" : "127.0.0.1:8778 · 设备台账"
            let note = AppLauncher.nativeAbout(id: id)
            presentNative(page, title: name, subtitle: sub,
                          webFallback: nil, reload: { [weak page] in page?.reload() },
                          about: note)
            page.reload()
        default:
            return
        }
    }

    /// 自测用：直接进某个**网页**插件页（`web:kindle`）。
    ///
    /// 原生那三个有 `selfTestPage`，网页插件页没有 —— 右栏新长的「关于 + 信息面板」
    /// 只有在网页页才生效，验收得能直接把它打开再把窗口截下来。
    ///
    /// 插件列表是启动后异步拉的，探针跑得比它早 —— 找不到就等一会儿再来，
    /// 别像第一次那样静默退出、截出来还是工作台。
    func selfTestWeb(_ id: String, tries: Int = 0) {
        let all = hub.builtin + hub.custom
        if let app = all.first(where: { $0.id == id }),
           let url = AppLauncher.address(app) {
            InHubWeb.shared.show(url, title: app.name, note: app.note)
            return
        }
        guard tries < 24 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.selfTestWeb(id, tries: tries + 1)
        }
    }

    /// 自测用：进工作台的调整模式 —— 卡片右上角那两颗「钉住 / 删除」只有
    /// 这时候才在，右栏的编辑态（钉住 / 删除两行按钮）也一样。
    func selfTestAdjustMode() {
        board.selfTestAdjustOn()
        rail.selfTestEditing()
    }

    /// 自测用：钉住第一张卡 + 拿掉第二张（看钉子是否吃住位置）
    func selfTestPinDemo() {
        board.selfTestPinDemo()
    }

    /// 自测用：还原被自测改坏的板（清钉子 / 补回卡 / 恢复顺序）
    func selfTestRestoreBoard() {
        board.selfTestRestoreBoard()
    }

    /// 自测用：按下某一颗芯片（合成鼠标点不到这些小组件）。
    /// 走的是真正的回调，所以也顺带验了「换档 → 重画正文」这条链。
    @discardableResult
    func selfTestTapChip(_ key: String) -> Bool {
        guard let p = currentPlugin else { return false }
        return Self.walk(p) { v in
            guard let c = v as? MChip, c.key == key else { return false }
            c.onTap?(c.key)
            return true
        }
    }

    private static func walk(_ v: NSView, _ f: (NSView) -> Bool) -> Bool {
        if f(v) { return true }
        for s in v.subviews where walk(s, f) { return true }
        return false
    }

    /// 自测用：每张卡的手柄可见度
    func selfTestReport() -> String { board.debugGripReport() }

    /// 自测用：左栏拖动排序 / 右栏 ✕ 命中
    func selfTestSideDrag() -> String { sidebar.selfTestDrag() }
    func selfTestRailHit() -> String { rail.selfTestHit() }

    /// 自测用：左栏收成图标条 / 展开回整列
    func selfTestSidebarFold() { toggleSidebar() }

    /// 自测用：点左栏那颗「回工作台」（验证它确实把面板撤掉）
    @discardableResult
    func selfTestBack() -> Bool { sidebar.selfTestBackButton() }

    /// 自测用：插件页进/出调整模式、把第一张卡拖成半宽，验证尺寸真的落到存储
    func selfTestPluginAdjust(on: Bool) {
        guard let p = currentPlugin else { return }
        if p.isAdjusting != on { p.toggleAdjust() }
    }

    func selfTestPluginDrag() {
        guard let p = currentPlugin, let (id, box) = p.selfTestFirstBox() else { return }
        p.selfTestResize(id: id, box: box, w: 3, rows: 4)
    }

    /// 自测用：把板滚到某个位置（看下面的卡）
    func selfTestScroll(to y: CGFloat) {
        // 插件页开着的时候滚的是插件页 —— 那一页有十几张卡，一屏看不完
        if let host = webHost { host.selfTestScroll(to: y); return }
        board.selfTestScroll(to: y)
    }

    /// 自测用：把手全点亮 / 弹尺寸气泡
    func selfTestShowHandles() { board.selfTestShowHandles() }
    func selfTestTip() { board.selfTestTip() }
    func selfTestDrag() { board.selfTestDrag() }

    private func render() {
        sidebar.render(boards: store.boards,
                       active: store.active,
                       apps: hub.builtin + hub.custom,
                       status: hub.status,
                       lastRefresh: hub.lastRefresh)
        board.render(hub: hub, store: store)
        // 右栏跟着页面走：插件页开着就列这一页的卡，否则列当前板的卡。
        // 一直挂着板的 17 条，就等于告诉用户「巡检页也有待办和记账」。
        if let p = currentPlugin { rail.render(plugin: p, about: pluginAbout) }
        else if let w = webRail {
            // 网页页：三段都是页面自己报的，别因为一次轮询就把右栏换回「当前板的卡」
            rail.render(web: w.name, about: w.about, panels: w.panels, ids: w.items,
                        onPick: { [weak self] id in self?.webHost?.focusCard(id) })
        }
        else { rail.render(store: store) }
        onHubChange?(hub.status.isOnline)
    }

    // MARK: - 打开插件

    /// 自检入口（见 AppDelegate 的 `--probe`），只在命令行验证时用
    func probeOpen(_ id: String) {
        let all = hub.builtin + hub.custom
        guard let app = all.first(where: { $0.id == id }) else {
            try? "没有这个插件：\(id)".write(toFile: "/tmp/probe.log", atomically: true, encoding: .utf8)
            return
        }
        let line = "\(app.name) up=\(app.up ?? false) url=\(app.url ?? "") port=\(app.port.map(String.init) ?? "-") target=\(AppLauncher.address(app)?.absoluteString ?? "nil")"
        try? line.write(toFile: "/tmp/probe.log", atomically: true, encoding: .utf8)
        AppLauncher.open(app, in: view.window) {}
    }

    // MARK: - 加卡片

    private func presentAddCards() {
        let boardID = store.active
        let available = store.available(for: boardID)
        let name = store.activeBoard.name

        guard !available.isEmpty else {
            let a = NSAlert()
            a.messageText = "这张板已经把全部卡片都摆上了"
            a.informativeText = "想换一批，可以右键卡片「从这块板移除」。"
            a.addButton(withTitle: "好")
            a.runModal()
            return
        }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        var boxes: [NSButton] = []
        for id in available {
            let title = CardCatalog.title(id) + (CardCatalog.native.contains(id) ? "" : "（待迁移）")
            let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            b.identifier = NSUserInterfaceItemIdentifier(id)
            b.font = T.font(12)
            b.state = .off
            boxes.append(b)
            stack.addArrangedSubview(b)
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 430, height: 320))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = stack
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        let alert = NSAlert()
        alert.messageText = "往「\(name)」加卡片"
        alert.informativeText = "勾选后点「添加」，卡片会加在这块板的末尾。"
        alert.accessoryView = scroll
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            for b in boxes where b.state == .on {
                if let id = b.identifier?.rawValue { store.add(id, to: boardID) }
            }
        }
    }

    // MARK: - 改名

    private func presentRename(_ b: Board) {
        let alert = NSAlert()
        alert.messageText = "重命名工作台"
        alert.informativeText = "名字会显示在左上角和左栏里。"
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = b.name
        field.placeholderString = "工作台"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            store.rename(b.id, to: field.stringValue)
        }
    }
}

// MARK: - 背景壁纸

/// 主窗口最底下一层：壁纸 + 罩子。
///
/// 外观设置里那七张「背景」就落在这儿。图从服务端 `/__wall/<key>.jpg` 拉，
/// 铺满裁切（cover），上面压一层薄膜 —— 浅色给白纱、暗色给暗罩，
/// 跟 `appearance.py` 里 VEIL_LIGHT / VEIL_DARK 是一个意思：
/// 壁纸太抢会把卡片的字压下去，压一层就服帖了。
///
/// 没有壁纸时（经典皮肤 + 跟随皮肤）自己填 `T.page`，
/// 所以主窗口的底色其实是这一层在管，root 和 BoardArea 都得是透明的。
final class WallpaperView: NSView {

    private var key: String?
    /// 原图（从服务端拉的、没调过饱和的）
    private var raw: NSImage?
    /// 调过饱和的成品。饱和滑杆一拖就要重算，所以缓存住当前这张
    private var image: NSImage?
    private var tunedSat: CGFloat = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.needsDisplayOnBoundsChange = true
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true       // 换窗口大小时重新算 cover 裁切
    }

    override var isFlipped: Bool { true }

    func show(_ key: String?) {
        guard key != self.key else { return }
        self.key = key
        tunedSat = -1
        guard let key else {
            raw = nil; image = nil
            needsDisplay = true
            return
        }
        raw = WallCache.shared.cached(key)
        retune()
        if raw == nil {
            WallCache.shared.image(key) { [weak self] img in
                guard let self, self.key == key else { return }
                self.raw = img
                self.tunedSat = -1
                self.retune()
            }
        }
    }

    /// 换皮肤 / 拖饱和滑杆之后要重调一遍。两个值都没变就只重画。
    func refresh() {
        if abs(T.glass.sat - tunedSat) > 0.001 { tunedSat = -1 }
        retune()
    }

    /// 饱和度作用在**壁纸**上，不是卡片上。
    ///
    /// 语义上这就是「背景的颜色有多浓」—— 毛玻璃后面透出来的正是它。
    /// 不用 `layer.filters`（macOS 的 layer-backed view 上那个基本不生效），
    /// 而是在 CoreImage 里把图本身调一遍，结果缓存住。
    private func retune() {
        let sat = T.glass.sat
        if let raw, abs(sat - tunedSat) > 0.001 {
            tunedSat = sat
            image = sat > 1.01 || sat < 0.99 ? Self.saturate(raw, sat) : raw
        } else if raw == nil {
            image = nil
        }
        needsDisplay = true
    }

    private static func saturate(_ img: NSImage, _ sat: CGFloat) -> NSImage {
        guard let tiff = img.tiffRepresentation,
              let ci = CIImage(data: tiff),
              let f = CIFilter(name: "CIColorControls") else { return img }
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(sat, forKey: kCIInputSaturationKey)
        guard let out = f.outputImage,
              let cg = CIContext().createCGImage(out, from: out.extent) else { return img }
        return NSImage(cgImage: cg, size: img.size)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let img = image, img.size.width > 0, img.size.height > 0 else {
            T.page.setFill()
            bounds.fill()
            return
        }
        // cover：按比例放大到铺满，多出来的裁掉
        let s = img.size
        let scale = max(bounds.width / s.width, bounds.height / s.height)
        let w = s.width * scale, h = s.height * scale
        img.draw(in: NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h))

        // 暗罩：皮肤自己带（`T.veil`）就按它的来，否则按深浅给默认
        // ——「白纱」和「暗罩」是两件事：浅色压白让画变淡，深色压黑让它退到后面去
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let a: CGFloat = T.veil > 0.001 ? T.veil : (dark ? 0.46 : 0.20)
        (dark ? NSColor(srgbRed: 0.024, green: 0.039, blue: 0.071, alpha: a)
              : NSColor(white: 1, alpha: a)).setFill()
        bounds.fill()
    }
}
