import AppKit

/// 点插件之后发生什么 —— 和网页版 `launchEntry()` 同一套判断。
/// 「在线」的交给 `PluginWindow` 在自己窗口里打开，「没在线」的先让中台把它拉起来再开。
///
/// 更早这里只有一句 `NSWorkspace.open("http://127.0.0.1:<port>/")`，两种点法都会失败：
///   · 掉线的插件（看图 / 阅读 / 影音 / Token / 关注 / 评审 / 游戏 / GitHub）→ 连不上；
///   · 中台自己的页面（巡检 8774 的 url 是 `/dash?v=ops`、月相是 `/dash?v=more#card=moon`）
///     被拼成「插件端口 + /dash」—— 可那是中台的路径，插件根本没有这条路由，绿点也 404。
/// 现在按服务端给的 `url` 走：绝对地址直接开，`/` 开头的拼回中台并补令牌。
/// 而且不管哪条，都开在墨山自己的窗口里（见 `present`）。
@MainActor
enum AppLauncher {

    static func open(_ app: AppEntry, in window: NSWindow?,
                     onFinished: (() -> Void)? = nil) {
        if app.soon == true {
            Toast.show("「\(app.name)」先占个位，还没做", in: window)
            return
        }
        // 墨录：界面是 AppKit 自己画的（Molu.swift），不装引擎、不开浏览器。
        // 后端仍然是中台里的 `/molu/api/*`，跟网页版共用一份数据。
        // 2026-12-01 拆成三个入口：墨录（日程）/ 记账 / 摘录，都落同一个窗口的不同页。
        if app.id == "molu" || app.id.hasPrefix("molu-") {
            let tab: Int
            switch app.id {
            case "molu-notes": tab = 0
            case "molu-clip":  tab = 2
            default:           tab = 1     // molu / molu-money
            }
            MoluWindowController.shared.show(tab: tab)
            onFinished?()
            return
        }
        // 第三方桌面程序（scope=ext）：它没有我们的 web 端口，点一下就是「把它启动起来」。
        // 不能拿 port 去拼 http 地址 —— LocalSend 的 53317 是它自己的协议口，浏览器只会报无法连接。
        let isExternal = (app.scope ?? "") == "ext" || app.ext?.isEmpty == false
        if isExternal && app.installed == false {
            Toast.show("「\(app.name)」还没装：加插件 → 第三方插件", in: window)
            return
        }
        if isExternal {
            if app.up == true, let raw = app.url, !raw.isEmpty, let u = URL(string: raw) {
                present(app, u, in: window)
                return
            }
            if app.up == true {
                Toast.show("\(app.name) 正在运行", in: window)
                return
            }
        }

        if app.up == true, let target = address(app) {
            present(app, target, in: window)
            return
        }

        Toast.show("正在启动 \(app.name)…", in: window, sticky: true)
        Task {
            await start(app, in: window, onFinished: onFinished)
        }
    }

    // MARK: - 打开
    //
    // 两类插件走两条路：
    //   · 炼化插件（id 以 `-refined` 结尾，装配台 transmute 出来的）→ `RefinedPanel`：
    //     拉 `/api/cards` 与 `/api/items`，**AppKit 自己画**，不装引擎、不碰录屏。
    //   · 其余（看图 / 阅读 / 影音 / 巡检…）→ `WebPanel`：**墨山自己的窗口**里装一页
    //     WKWebView，关窗回工作台。2026-12-02 之前这里是 `NSWorkspace.open`，一点就跳浏览器
    //     （页面上还留「还是网页版，临时用浏览器打开」的提示），用户明确不要那样。
    static func present(_ app: AppEntry, _ url: URL, in window: NSWindow?) {
        // 智能设备：数据本来就是 JSON，界面自己画（8778 是独立服务，页面上没有中台那份卡）。
        if let page = nativePage(app) {
            let cfg = MoshanConfig.load()
            let back: URL? = app.id == "devices"
                ? URL(string: "http://127.0.0.1:8778/")
                : hubURL(page.webPath, cfg: cfg)
            InHubWeb.shared.showNative(
                page, title: app.name, subtitle: nativeSubtitle(app),
                webFallback: back,
                reload: { [weak page] in page?.reload() },
                about: nativeAbout(app))
            page.reload()
            return
        }

        // 炼化插件（装配台 transmute 出来的，id 以 `-refined` 结尾）：界面由墨山自己画。
        // 它只给 `/api/cards` 与 `/api/items` 两段 JSON，不装浏览器引擎、不跳浏览器。
        if RefinedPanel.handles(app) {
            RefinedPanel.shared.show(app: app, base: url)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            // 看图 / 阅读 / 影音：页面是全屏看图看片的，浮窗合适（浮窗上有「嵌入中台」）。
            // 其余网页插件（巡检 / 关注 / 评审 / 虫巢…）：直接开在中台主窗里，左栏不丢。
            let floating: Set<String> = ["gallery", "reader", "media"]
            if floating.contains(app.id) || !InHubWeb.shared.available {
                WebPanel.shared.show(app: app, base: url)
            } else {
                // 中台自己的页面（/dash?v=ops 这种）要补 embed=1：页面会把左栏与顶栏收掉，
                // 否则外面一层原生左栏、里面又一条网页左栏，看着像开了两个 App。
                let cfg = MoshanConfig.load()
                let hubPage = url.host == "127.0.0.1" && url.port == cfg.localPort
                InHubWeb.shared.show(hubPage ? withEmbed(url) : url, title: app.name,
                                     note: app.note)
            }
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// 已经原生化过的插件页。加新的只加一条 case —— 分流、顶栏、兜底都自动接上。
    ///
    /// 2026-12-03 晚：巡检 / Agent 监控**回到原生**。
    ///
    /// 白天那次退回网页版，理由写的是「原生只能一张张复刻，网页每加一个视图就少一块」——
    /// 这话是错的：甘特、热图、排行、成本、效率、合表这些视图，`PluginCards.swift` 里
    /// 本来就是自己画的（`DayMatrix` 一天一格、`mSwitchCard` 六个视角），一张不缺。
    /// 当时真正的差别只有一条：原生页底下铺的是 `T.page` 纯色，**壁纸被挡死了**。
    /// 壁纸在主窗最底下（`WallpaperView`），把这一层壳改成透明就透出来了，
    /// 不用为此把整页换成网页。
    static func nativePage(_ app: AppEntry) -> PluginPage? {
        switch app.id {
        case "inspect":  return InspectPage()
        case "hostwork": return HostworkPage()
        case "devices":  return DevicesPage()
        default:         return nil
        }
    }

    /// 原生插件页的「这个插件是干嘛的」。
    /// 内置页没有 plugin.json 的 `note`（巡检 / Agent 监控是 AppKit 自己画的），
    /// 右栏顶上那栏不能空着，这里按页给一句话。
    static func nativeAbout(id: String) -> String {
        switch id {
        case "inspect":
            return "给这台机器做体检：端口、服务、磁盘、外设一条条过一遍，红的就是该处理的。"
        case "hostwork":
            return "看 agent 在干什么：谁在跑、干了多少活、花了多少 token，按天和按项目都能翻。"
        case "devices":
            return "局域网里的智能设备台账：在线状态、型号、控制入口，都在这一页。"
        default:
            return ""
        }
    }

    static func nativeAbout(_ app: AppEntry) -> String {
        let byID = nativeAbout(id: app.id)
        if !byID.isEmpty { return byID }
        let n = (app.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? nativeSubtitle(app) : n
    }

    private static func nativeSubtitle(_ app: AppEntry) -> String {
        switch app.id {
        case "inspect":  return "本机 · 巡检状态 / 服务网格"
        case "hostwork": return "本机 · agent 账本 / 流水"
        case "devices":  return "127.0.0.1:8778 · 设备台账"
        default:         return ""
        }
    }

    // MARK: - 地址

    /// 把服务端的 `url` 翻译成一个能交给浏览器的真实地址。
    /// 顺序很重要：先看是不是绝对地址，再判断是不是中台的页面（`/` 开头），
    /// 最后才退回「插件端口 + /」。
    static func address(_ app: AppEntry) -> URL? {
        let cfg = MoshanConfig.load()
        // 外部程序没有 web 端口，拼出来的地址一定是废的
        if (app.scope ?? "") == "ext" { return nil }
        if let raw = app.url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                return URL(string: raw)
            }
            if raw.hasPrefix("/") {
                return hubURL(raw, cfg: cfg)
            }
        }
        if let port = app.port, port > 0 {
            var c = URLComponents()
            c.scheme = "http"
            c.host = (app.host?.isEmpty == false) ? app.host : "127.0.0.1"
            c.port = port
            return c.url
        }
        // 既没地址也没端口（口袋那种 `url:/`）—— 直接开中台首页
        if app.url != nil { return hubURL("/", cfg: cfg) }
        return nil
    }

    /// 给中台自己的页面补 `embed=1`：页面据此收掉左栏与顶栏（外面已经有了）。
    /// 插件自己的页面不吃这个参数，所以只对 host=本机中台 的地址用。
    private static func withEmbed(_ u: URL) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        var q = c.queryItems ?? []
        q.removeAll { $0.name == "embed" }
        q.append(URLQueryItem(name: "embed", value: "1"))
        c.queryItems = q
        return c.url ?? u
    }

    /// `/dash?v=ops` 这类是**中台自己**的路径，要拼回中台端口并补上 `k`，
    /// 不然 Safari 打开只会看到「令牌无效」。
    private static func hubURL(_ raw: String, cfg: MoshanConfig) -> URL? {
        guard var c = URLComponents(string: "http://127.0.0.1:\(cfg.localPort)"),
              let sub = URLComponents(string: raw) else { return nil }
        c.path = sub.path.isEmpty ? "/" : sub.path
        var items = sub.queryItems ?? []
        if !cfg.token.isEmpty, !items.contains(where: { $0.name == "k" }) {
            items.append(URLQueryItem(name: "k", value: cfg.token))
        }
        c.queryItems = items.isEmpty ? nil : items
        c.fragment = sub.fragment
        return c.url
    }

    // MARK: - 拉起

    private static func start(_ app: AppEntry, in window: NSWindow?,
                              onFinished: (() -> Void)?) async {
        let builtin = (app.kind ?? "") == "builtin"
        do {
            let res = try await launch(app.id, builtin: builtin)

            if (res["ok"] as? Bool) != true {
                Toast.show((res["error"] as? String) ?? "「\(app.name)」没启动起来", in: window)
                onFinished?()
                return
            }
            // 影音室要扫盘：端口还没通，这时候开浏览器只会看到连接失败
            if (res["pending"] as? Bool) == true {
                Toast.show("\(app.name) 正在扫盘，稍等再点", in: window)
                onFinished?()
                return
            }
            // 服务端回的 url 最可信（跨机器的插件、炼化代出的桌面应用都靠它）
            var target: URL?
            if let raw = res["url"] as? String, !raw.isEmpty {
                if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                    target = URL(string: raw)
                } else if raw.hasPrefix("/") {
                    target = hubURL(raw, cfg: MoshanConfig.load())
                }
            }
            if target == nil { target = address(app) }
            if target == nil, (app.scope ?? "") == "ext" {
                Toast.show("\(app.name) 已启动", in: window)
                onFinished?()
                return
            }
            if let target {
                present(app, target, in: window)
                Toast.show("\(app.name) 已启动", in: window)
            } else {
                Toast.show("「\(app.name)」起来了，但没给出地址", in: window)
            }
        } catch {
            Toast.show("启动失败：\(error.localizedDescription)", in: window)
        }
        onFinished?()
    }

    // MARK: - 左栏右键：停止 / 卸载（网页版 13-appbar.js 的 bindSideMenu）

    /// 「停止服务」—— `POST /api/apps/stop {id}`。
    /// 服务端按端口反查 PID 再 TERM，不按进程名杀：同一台机器上跑着好几个 python，
    /// 按名字杀一定误杀（网页版注释里也是这么写的）。
    static func stop(_ app: AppEntry, in window: NSWindow?, onFinished: (() -> Void)? = nil) {
        Task { @MainActor in
            do {
                let r = try await post("/api/apps/stop", body: ["id": app.id], timeout: 20)
                if r["ok"] as? Bool == true {
                    let already = r["already"] as? Bool ?? false
                    Toast.show(already ? "\(app.name) 本来就没在跑" : "已停止「\(app.name)」", in: window)
                } else {
                    Toast.show("没停掉：" + (r["error"] as? String ?? "服务没应答"), in: window)
                }
            } catch {
                Toast.show("没停掉：" + error.localizedDescription, in: window)
            }
            onFinished?()
        }
    }

    /// 「卸载插件」—— 先停服务再 `POST /api/pack/uninstall {id}`。
    /// 原生没有网页版那个「再点一次删除」的二次确认（NSMenu 项没法就地改字），
    /// 改用 NSAlert，说得更清楚一点：目录进 _插件/.history，数据不动。
    static func uninstall(_ app: AppEntry, in window: NSWindow?, onFinished: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.messageText = "卸载「\(app.name)」？"
        alert.informativeText = "插件目录会挪进 _插件/.history，数据目录不动。"
        alert.addButton(withTitle: "卸载")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task { @MainActor in
            _ = try? await post("/api/apps/stop", body: ["id": app.id], timeout: 20)
            do {
                let r = try await post("/api/pack/uninstall", body: ["id": app.id], timeout: 40)
                if r["ok"] as? Bool == true {
                    Toast.show("已卸载「\(app.name)」", in: window)
                } else {
                    Toast.show("没卸掉：" + (r["error"] as? String ?? "服务没应答"), in: window)
                }
            } catch {
                Toast.show("没卸掉：" + error.localizedDescription, in: window)
            }
            onFinished?()
        }
    }

    /// 打中台的一个 POST，回字典（`launch` 那套的通用版）
    private static func post(_ path: String, body: [String: Any],
                             timeout: TimeInterval) async throws -> [String: Any] {
        let cfg = MoshanConfig.load()
        guard let url = URL(string: "http://127.0.0.1:\(cfg.localPort)\(path)") else {
            return ["ok": false, "error": "地址拼不出来"]
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            return ["ok": false, "error": "HTTP \(code) \(text.prefix(120))"]
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func launch(_ id: String, builtin: Bool) async throws -> [String: Any] {
        let cfg = MoshanConfig.load()
        guard let url = URL(string: "http://127.0.0.1:\(cfg.localPort)/api/apps/launch") else {
            return ["ok": false, "error": "地址拼不出来"]
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        // 普通插件要等 14 秒、影音要等 100 秒；这里必须比服务端的等待更宽
        req.timeoutInterval = 130
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["id": id, "builtin": builtin])

        let (body, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let text = String(data: body, encoding: .utf8) ?? ""
            return ["ok": false, "error": "HTTP \(code) \(text.prefix(120))"]
        }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }
}

// MARK: - 浮层提示

/// 原生侧没有 toast：启动一个插件要十几秒，没反馈用户会以为「点了没反应」。
/// 一个不抢焦点的无边浮层，贴在窗口上沿中间，淡入、2 秒后淡出；
/// `sticky` 的常驻到下一次调用替换（启动中的那种，等结果回来再改成「已启动」）。
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(_ text: String, in window: NSWindow?, sticky: Bool = false) {
        guard let win = window, let content = win.contentView else { return }
        hideTask?.cancel()
        panel?.orderOut(nil)

        let padH: CGFloat = 14, padV: CGFloat = 9
        let label = NSTextField(labelWithString: text)
        label.font = T.font(12.5, .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byClipping
        label.sizeToFit()
        // 宽度必须按**文字真实宽度**算：早先用 (text as NSString).size 再减去内边距，
        // 结果比真渲染窄一截，一句话被截成「LocalSend 已…」，等于没提示。
        let maxW = max(240, content.bounds.width - 80)
        let w = min(label.frame.width + padH * 2 + 8, maxW)
        let h = label.frame.height + padV * 2

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.transient, .ignoresCycle]

        let box = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.86).cgColor
        box.layer?.cornerRadius = 9
        box.layer?.cornerCurve = .continuous
        label.frame = NSRect(x: padH, y: (h - label.frame.height) / 2,
                             width: w - padH * 2, height: label.frame.height)
        box.addSubview(label)
        p.contentView = box

        // 贴在窗口上沿中间（contentView 未翻转，原点在左下）
        let inWindow = NSRect(x: (content.bounds.width - w) / 2,
                              y: content.bounds.height - h - 24,
                              width: w, height: h)
        p.setFrame(win.convertToScreen(content.convert(inWindow, to: nil)), display: false)
        p.alphaValue = 0
        p.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 1
        }
        panel = p

        guard !sticky else { return }
        hideTask = Task { [weak p] in
            try? await Task.sleep(nanoseconds: UInt64(2.2 * 1_000_000_000))
            guard !Task.isCancelled, let p else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                p.animator().alphaValue = 0
            } completionHandler: {
                p.orderOut(nil)
            }
        }
    }
}
