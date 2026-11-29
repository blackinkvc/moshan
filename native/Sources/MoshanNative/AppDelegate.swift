import AppKit

/// 墨山的本体：开窗、装菜单、**托管中台服务**、常驻菜单栏。
///
/// 跟旧壳（`moshan-desktop`，Tauri）干的是同一件事：
///   - 探活 8325，没在跑就把 `moshan` 拉起来，崩了重启；
///   - 关窗只收起、点 Dock 回来、⌘Q 才真退；
///   - 常驻菜单栏，随时能看服务状态、一键启停。
/// 区别只是：界面是 AppKit 写的，不再套一层网页。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private var window: NSWindow!
    private var main: MainViewController!
    private var host: ServiceHost!
    private var tray: Tray!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
        buildTray()

        host = ServiceHost()
        host.onChange = { [weak self] state in
            guard let self else { return }
            self.tray.update(service: state, online: self.main?.isHubOnline ?? false)
        }
        main.onHubChange = { [weak self] online in
            guard let self else { return }
            self.tray.update(service: self.host.state, online: online)
            if !online { self.host.recoverIfNeeded() }
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        host.bootUp()
        Hub.log("启动本体：AppKit 界面 + 服务托管（\(host.state.short)）")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    /// ⌘Q：服务留着（手机那端还要用），退出前只记一行。
    func applicationWillTerminate(_ notification: Notification) {
        Hub.log("退出本体：服务保持 \(host.state.short)")
    }

    // MARK: - 窗口

    private func buildWindow() {
        let rect = NSRect(x: 0, y: 0, width: 1360, height: 880)
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "墨山"
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.delegate = self
        window.minSize = NSSize(width: 920, height: 620)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        main = MainViewController()
        window.contentViewController = main
        if !window.setFrameUsingName("MoshanNativeMain") {
            window.center()
        }
        window.setFrameAutosaveName("MoshanNativeMain")
    }

    private func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - 菜单栏

    private func buildTray() {
        tray = Tray()
        tray.onShowWindow = { [weak self] in self?.showWindow() }
        tray.onRefresh = { [weak self] in self?.refreshData() }
        tray.onStart = { [weak self] in self?.host.userStart() }
        tray.onStop = { [weak self] in self?.confirmStopService() }
        tray.onRestart = { [weak self] in self?.host.restart() }
        tray.onOpenLog = { [weak self] in self?.openSidecarLog() }
        tray.onWebMode = { [weak self] in self?.openWebMode() }
        tray.onOpenPrivacy = { [weak self] in self?.openPrivacySettings() }
        tray.install()
        tray.update(service: .unknown, online: false)
    }

    // MARK: - 动作

    @objc private func refreshData() {
        main?.refreshFromMenu()
    }

    @objc private func startService() {
        host.userStart()
    }

    @objc private func stopService() {
        confirmStopService()
    }

    @objc private func restartService() {
        host.restart()
    }

    /// 停服务会断掉手机那端，问一句
    private func confirmStopService() {
        guard host.isMine else {
            let a = NSAlert()
            a.messageText = "这个中台不是墨山拉起来的"
            a.informativeText = "它由别的进程托管（旧版 App 或 launchd），在那边停才管用，这边硬停会两边抢。"
            a.addButton(withTitle: "好")
            a.runModal()
            return
        }
        let a = NSAlert()
        a.messageText = "停止中台服务？"
        a.informativeText = "停下来之后这个窗口就连不上了，手机那端也打不开，随时可以再启动。"
        a.addButton(withTitle: "停止")
        a.addButton(withTitle: "取消")
        if a.runModal() == .alertFirstButtonReturn {
            host.userStop()
        }
    }

    @objc private func openWebMode() {
        if let url = MoshanConfig.load().dashURL {
            NSWorkspace.shared.open(url)
        }
    }

    /// 新装的 App（尤其每次重签过）要读「文稿」和外挂卷，都得主人点一次授权。
    /// 没授权时服务不是崩，而是在 open() 上卡住 —— 表现就是「界面一直转圈」。
    func openPrivacySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
        let a = NSAlert()
        a.messageText = "把「墨山」加进「完全磁盘访问权限」"
        a.informativeText = """
        系统设置已经打开了。点左下角「+」，选：
        \(Bundle.main.bundlePath)
        然后把它右边的开关打开，再重启墨山。

        为什么要这一步：中台要读的资料库在外挂卷上，新签名的 App 首次访问会被系统拦在 open() 里，
        表现是界面一直转圈、服务看着在跑却不回话。授权一次就好。
        """
        a.addButton(withTitle: "知道了")
        a.runModal()
    }

    private func openSidecarLog() {
        let p = ("~/Library/Application Support/Moshan/logs/sidecar.log" as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: p) {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
        }
    }

    @objc private func menuOpenLog() { openSidecarLog() }
    @objc private func menuOpenPrivacy() { openPrivacySettings() }

    // MARK: - 菜单

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于墨山", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏墨山", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出墨山", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "显示")
        viewMenu.addItem(withTitle: "刷新数据", action: #selector(refreshData), keyEquivalent: "r")
        viewMenu.addItem(withTitle: "实际大小", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "0")
        viewMenu.addItem(.separator())
        let web = viewMenu.addItem(withTitle: "网页模式（系统浏览器）", action: #selector(openWebMode), keyEquivalent: "w")
        web.keyEquivalentModifierMask = [.command, .shift]
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        let svcItem = NSMenuItem()
        let svcMenu = NSMenu(title: "服务")
        svcMenu.addItem(withTitle: "启动中台", action: #selector(startService), keyEquivalent: "")
        svcMenu.addItem(withTitle: "停止中台", action: #selector(stopService), keyEquivalent: "")
        svcMenu.addItem(withTitle: "重启中台", action: #selector(restartService), keyEquivalent: "")
        svcMenu.addItem(.separator())
        svcMenu.addItem(withTitle: "磁盘访问权限…", action: #selector(menuOpenPrivacy), keyEquivalent: "")
        svcMenu.addItem(withTitle: "打开服务日志", action: #selector(menuOpenLog), keyEquivalent: "")
        svcItem.submenu = svcMenu
        main.addItem(svcItem)

        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        winItem.submenu = winMenu
        main.addItem(winItem)

        NSApp.mainMenu = main
    }
}
