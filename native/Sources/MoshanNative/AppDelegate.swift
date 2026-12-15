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
        Lifecycle.note("app_open")        // 启停账：桌面壳打开（跟服务的 boot 分开记）
        Self.applyStoredAppearance()      // 先把外观定下来，第一帧就是对的
        // 预设壁纸随包发：换台机器装完，运行目录里没有那 17 张图，设置里就是一排空格子。
        // 这儿把缺的补齐（已有的不动），服务端起没起都不影响 —— 它按需读文件。
        Wallpapers.ensure()
        buildMenu()
        // 皮肤/强调色先按上次缓存的画一遍，再开窗 —— 否则第一眼是白卡靛紫，
        // 等接口回来才换成你的皮肤，那一下很跳。
        Appearance.shared.applyCached()

        // **先拉服务，再建窗**：spawn 子进程那一下跟 AppKit 搭界面并行跑。
        // 以前是在建完窗、装完托盘之后才 bootUp，白等了几百毫秒到一秒 ——
        // 用户看到的就是「窗口出来了，左栏空的，过一会儿插件才冒出来」。
        host = ServiceHost()
        host.onChange = { [weak self] state in
            guard let self else { return }
            // tray 是后建的，服务状态可能先到（.launching）
            if self.tray != nil {
                self.tray.update(service: state, online: self.main?.isHubOnline ?? false)
            }
            // 端口刚通：立刻叫界面拉数据。否则要等 Hub 的轮询（2 秒），
            // 那一小段空白就是用户说的「插件不刷新就显示没有」。
            if state.isUp { self.main?.serviceCameUp() }
        }
        host.bootUp()

        buildWindow()
        buildTray()
        SettingsWindow.shared.onAppearanceChange = { [weak self] in self?.rebuildMain() }
        Appearance.shared.onChange = { [weak self] in
            self?.rebuildMain()
            SettingsWindow.shared.refreshLook()
        }

        main.onHubChange = { [weak self] online in
            guard let self else { return }
            self.tray.update(service: self.host.state, online: online)
            if !online { self.host.recoverIfNeeded() }
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Hub.log("启动本体：AppKit 界面 + 服务托管（\(host.state.short)）")

        // 墨录窗口的启动口子：MOSHAN_MOLU=1（=notes 直接落在笔记页）时，开完主窗再把墨录调出来。
        // 跟下面 MOSHAN_ADJUST / MOSHAN_TOPMOST 是同一套手法 —— 合成鼠标在这台机器上
        // 发不出 HID 事件，点不了左栏，只能靠环境变量直达。
        if let molu = ProcessInfo.processInfo.environment["MOSHAN_MOLU"],
           !molu.isEmpty, molu != "0" {
            // 0=日程 1=记账 2=摘录（跟三个一级入口一一对应）
            let tab = molu == "notes" ? 0 : (molu == "clip" ? 2 : 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MoluWindowController.shared.show(tab: tab)
            }
            // =clip 且给了 MOSHAN_MOLU_FIRST：摘录页顺带选中第一条，截图能验到右栏
            if molu == "clip",
               ProcessInfo.processInfo.environment["MOSHAN_MOLU_FIRST"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    MoluWindowController.shared.selfTestFirstClip()
                }
            }
            // =clip 且给了 MOSHAN_MOLU_NEW：新建 + 粘一段，验时间戳标题
            if molu == "clip",
               let t = ProcessInfo.processInfo.environment["MOSHAN_MOLU_NEW"], !t.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    MoluWindowController.shared.selfTestNewClip(t)
                }
            }
            // =notes 且给了 MOSHAN_MOLU_NEWNOTE：新建一条笔记，验时间戳标题
            if molu == "notes",
               ProcessInfo.processInfo.environment["MOSHAN_MOLU_NEWNOTE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    MoluWindowController.shared.selfTestNewNote()
                }
            }
            // 自测：截墨录窗口后退出（主窗那张截不到这个独立窗口）
            if let shot = ProcessInfo.processInfo.environment["MOSHAN_MOLU_SHOT"], !shot.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    self?.snap(MoluWindowController.shared.window, shot)
                    NSApp.terminate(nil)
                }
            }
            // =img：再把 MOSHAN_MOLU_IMG 指向的那张图真跑一遍「存图 → 认字 → 归类」。
            // 这台机器点不了按钮（没有辅助功能权限），整条图片链路只能这么验。
            if molu == "img",
               let p = ProcessInfo.processInfo.environment["MOSHAN_MOLU_IMG"],
               !p.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    MoluWindowController.shared.selfTestImage(path: p)
                }
            }
            // =orders：一批订单截图（逗号分隔）走整理台，验「多图 → 多笔 → 汇总 → 待核对」
            if molu == "orders",
               let p = ProcessInfo.processInfo.environment["MOSHAN_MOLU_ORDER"],
               !p.isEmpty {
                let paths = p.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    MoluWindowController.shared.selfTestOrders(paths: paths)
                }
            }
        }

        // 中台可能已经起来了；读一次服务端那一份（换机器 / 网页版改过也能同步过来）
        Appearance.shared.refresh()

        // 这里曾经有一块「屏幕录制权限引导」：没授权就弹面板、每启动查一次。
        // 已经全部拿掉 —— 墨山**不使用屏幕录制**，任何抓别人窗口的功能都不做。
        // 插件预览只走 CDP（Electron 自己的渲染管线，不需要系统权限），取不到就不显示画面。

        // 自测口子：MOSHAN_SELFTEST=1 时进调整模式 + 弹设置面板，各抓一张图后退出。
        // 只在这个环境变量下跑，正常启动什么都不做。
        // 调手感用的口子：MOSHAN_ADJUST=1 直接进调整模式、不退出，
        // 好让外面的合成鼠标去真实地拖一把（自测那套会自己退，拖不动）
        if ProcessInfo.processInfo.environment["MOSHAN_ADJUST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                // 连右栏的编辑态一起进：光进板的调整模式，右栏那两行
                // 「钉住 / 删除」还是看不见，截不到。
                self?.main.selfTestAdjustMode()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                try? self?.main.selfTestReport().write(toFile: "/tmp/handles-rects.txt", atomically: true, encoding: .utf8)
            }
            // MOSHAN_DRAG=1：自己模拟一次「正拖在第一张卡右边中间」，
            // 好截到导轨线 + 尺寸气泡 + 别的卡让位的画面（合成鼠标在这台机器上不稳）
            if ProcessInfo.processInfo.environment["MOSHAN_DRAG"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { [weak self] in
                    self?.main.selfTestDrag()
                }
            }
        }

        // 测试窗口要置顶：主窗口平时被「墨山装配台」和编辑器窗口压着，
        // 合成鼠标的点击会落到别人身上（这台机器的老毛病）
        if ProcessInfo.processInfo.environment["MOSHAN_TOPMOST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.window?.level = .floating
            }
        }

        // 左栏拖动排序 / 右栏 ✕ 命中的逻辑自测（合成鼠标在这台机器上发不出 HID 事件，
        // 只能走「直接调 hitTest / 直接走拖动回调」这条纯逻辑的路）
        if ProcessInfo.processInfo.environment["MOSHAN_SIDETEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
                guard let self else { return }
                var out = "--- rail hit ---\n" + self.main.selfTestRailHit() + "\n"
                out += "--- side drag ---\n" + self.main.selfTestSideDrag() + "\n"
                try? out.write(toFile: "/tmp/sidetest.txt", atomically: true, encoding: .utf8)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let w = self.window {
                        self.snap(w, "/tmp/side-after.png")
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        // 外观自测：MOSHAN_APTEST=g1 / g3 / classic —— 启动后切到那套皮肤，截图，退出。
        // 注意它会真的 POST 到服务端（改 appearance.json），跑完记得改回去。
        if let ap = ProcessInfo.processInfo.environment["MOSHAN_APTEST"], !ap.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                Appearance.shared.save(skin: ap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.6) { [weak self] in
                self?.snap(self?.window, "/tmp/ap-\(ap).png")
            }
            // 默认不退出：外面还要用全屏截图抓真实像素（`snap` 走 cacheDisplay，
            // 拿不到 layer 背景，看不出材质对不对）。要退出就设 MOSHAN_APTEST_EXIT=1。
            if ProcessInfo.processInfo.environment["MOSHAN_APTEST_EXIT"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.4) { NSApp.terminate(nil) }
            }
        }

        // 设置窗口探针：开窗后连采几次状态，判断「闪一下就没」到底是关了、还是被主窗口盖了
        if ProcessInfo.processInfo.environment["MOSHAN_SETTINGS_PROBE"] != nil {
            var log = ""
            func note(_ tag: String) {
                let w = SettingsWindow.shared.debugWindow
                let f = w?.frame ?? .zero
                // 顺序里越靠前离用户越近；设置面板不在第一位就说明被盖了
                let z = w.flatMap { ws in NSApp.orderedWindows.firstIndex(of: ws) } ?? -1
                log += "\(tag) vis=\(w?.isVisible ?? false) key=\(w?.isKeyWindow ?? false) "
                log += "z=\(z)/\(NSApp.orderedWindows.count) f=\(Int(f.width))x\(Int(f.height))\n"
                try? log.write(toFile: "/tmp/settings-probe.txt", atomically: true, encoding: .utf8)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                note("before ")
                SettingsWindow.shared.show()
                note("after  ")
            }
            // MOSHAN_SETTINGS_PROBE=steal：模拟旧版「mouseDown 开窗、紧接着 mouseUp
            // 把主窗口提到最前」那一下（这是「闪一下就没了」的复现口子）
            if ProcessInfo.processInfo.environment["MOSHAN_SETTINGS_PROBE"] == "steal" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.25) { [weak self] in
                    self?.window?.makeKeyAndOrderFront(nil)
                    note("steal  ")
                }
            }
            // MOSHAN_SETTINGS_PROBE=skin：面板开着的时候切一套皮肤，
            // 验证「换肤 → 面板整页重搭」不会把窗口弄没
            if ProcessInfo.processInfo.environment["MOSHAN_SETTINGS_PROBE"] == "skin" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
                    Appearance.shared.save(skin: "g3")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) { [weak self] in
                    note("skinned")
                    self?.snap(SettingsWindow.shared.debugWindow, "/tmp/probe-skin.png")
                }
            }
            for t in [3.4, 4.0, 5.0, 7.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { note("t+\(t) ") }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
                self.snap(SettingsWindow.shared.debugWindow, "/tmp/probe-settings.png")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7.6) { NSApp.terminate(nil) }
        }

        // Agent 工具面板自测：`MOSHAN_TOOLSHOT=/tmp/x.png MOSHAN_TOOLSPANE=config`
        // （config / imp / connect / log）—— 打开那一档，等数据回来截一张再退出。
        if let path = ProcessInfo.processInfo.environment["MOSHAN_TOOLSHOT"], !path.isEmpty {
            let raw = ProcessInfo.processInfo.environment["MOSHAN_TOOLSPANE"] ?? "config"
            let pane = AgentToolsWindow.Pane(rawValue: raw) ?? .config
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                AgentToolsWindow.shared.show(pane)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                if let w = AgentToolsWindow.shared.debugWindow {
                    NSLog("TOOLS frame=%@ content=%@", NSStringFromRect(w.frame),
                          NSStringFromRect(w.contentView?.bounds ?? .zero))
                }
                self?.snap(AgentToolsWindow.shared.debugWindow, path)
                NSApp.terminate(nil)
            }
        }

        // 左栏收起（64px 图标条）自测：收起 → 截图 → 展开 → 截图 → 退出
        if ProcessInfo.processInfo.environment["MOSHAN_SIDEFOLD"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                guard let self else { return }
                self.main.selfTestSidebarFold()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    self.snap(self.window, "/tmp/fold-compact.png")
                    self.main.selfTestSidebarFold()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        self.snap(self.window, "/tmp/fold-open.png")
                        NSApp.terminate(nil)
                    }
                }
            }
        }

        // 自截：`MOSHAN_SHOT=1` 用 App 自己（NSView 渲染）截一张主窗口。
        // 不走系统抓屏：那是录屏权限的地盘，墨山不碰；NSView 自己画自己，颜色也不失真。
        if let inhub = ProcessInfo.processInfo.environment["MOSHAN_INHUB"], !inhub.isEmpty {
            // 合成点击点不了左栏：直接用 id 走一遍「在其中台里打开」（属于自测口子）
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.main.probeOpen(inhub)
            }
            // `MOSHAN_BACK=1`：打开后再点一下左栏那颗「回工作台」，验它真的把面板撤了
            if ProcessInfo.processInfo.environment["MOSHAN_BACK"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
                    let hit = self?.main.selfTestBack() ?? false
                    Hub.log("自测：回工作台按钮 \(hit ? "已点" : "不可点（未显示）")")
                }
            }
        }

        if let tall = ProcessInfo.processInfo.environment["MOSHAN_TALL"], let h = Double(tall) {
            // 自测：把窗口拉高，一屏看全所有卡片（板是滚动区，截图只能拿到可见部分）
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let w = self?.window else { return }
                var f = w.frame
                f.size.height = h
                w.setFrame(f, display: true)
            }
        }

        if let sy = ProcessInfo.processInfo.environment["MOSHAN_SCROLL"], let y = Double(sy) {
            // 自测：把板滚下去，一屏看下半部分的卡。
            // 插件页要等数据铺完再滚（它比板慢：还要等 overview / workstat）。
            let delay: Double = ProcessInfo.processInfo.environment["MOSHAN_INHUB"] != nil ? 9.0 : 3.4
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.main.selfTestScroll(to: CGFloat(y))
            }
        }

        // 自测：卡内跳转（`MOSHAN_JUMP=hwproc`）—— 模拟点「进程榜 ↗」，
        // 验「通知 → 页面滚到那张卡」。合成鼠标在这台机器上发不出事件。
        if let j = ProcessInfo.processInfo.environment["MOSHAN_JUMP"], !j.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 11.0) {
                NotificationCenter.default.post(name: .moshanJumpCard, object: j)
            }
        }

        // 插件页的「卡片大小」：合成点击点不到顶栏那颗按钮，用环境变量直接进调整模式，
        // 好截图验收（`MOSHAN_ADJUST=1` 进模式，`MOSHAN_DRAG=1` 再把第一张拖成半宽）。
        if let adj = ProcessInfo.processInfo.environment["MOSHAN_ADJUST"], !adj.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 11.0) { [weak self] in
                self?.main.selfTestPluginAdjust(on: adj != "off")
            }
        }
        if ProcessInfo.processInfo.environment["MOSHAN_DRAG"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 11.7) { [weak self] in
                self?.main.selfTestPluginDrag()
            }
        }

        // 自测：点顶栏那颗「＋插件」（`MOSHAN_PLUGINS=1`，配合 MOSHAN_SHOT 截图）。
        if ProcessInfo.processInfo.environment["MOSHAN_PLUGINS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.main.selfTestPlugins()
            }
        }

        // 自测：直接进 Agent 监控页（`MOSHAN_HOSTPAGE=1`）。
        //   MOSHAN_CHIP=cost  —— 醒来后按下那颗芯片（验「换档 → 重画正文」）
        //   同时把「知识地层 / 知识指数」两段图例画成 PNG：气泡是独立窗口，主窗截图抓不到。
        if ProcessInfo.processInfo.environment["MOSHAN_HOSTPAGE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.main.selfTestHostPage()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
                mLegendSnapshot(hostIndexLegend, to: "/tmp/legend-index.png")
                mLegendSnapshot(hostStratLegend(["个人中台", "墨山插件", "html编辑器"],
                                                palette: strataPalette()),
                                to: "/tmp/legend-strata.png")
            }
            if let chip = ProcessInfo.processInfo.environment["MOSHAN_CHIP"], !chip.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9.5) { [weak self] in
                    let ok = self?.main.selfTestTapChip(chip) ?? false
                    Hub.log("自测：按芯片 \(chip) \(ok ? "成功" : "没找到")")
                }
            }
        }

        // 自测：设置 → 关于 → 检查更新（`MOSHAN_UPDATE=1`：开面板、按一下、截状态）。
        if ProcessInfo.processInfo.environment["MOSHAN_UPDATE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                SettingsWindow.shared.show()
                Updater.shared.check()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.3) {
                SettingsWindow.shared.selfTestScrollBottom()   // 「关于」在最下面
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in
                self?.snap(SettingsWindow.shared.debugWindow, "/tmp/update.png")
                try? "\(Updater.shared.phase) | \(Updater.shared.message)"
                    .write(toFile: "/tmp/update.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }

        // 逐卡导出：`MOSHAN_CARDSHOT=<dir>` 把当前这页的每张卡片各自画成 PNG，
        // 附一份 index.json（顺序 / 标题 / 尺寸）。
        // 比「滚动 + 抓整窗」可靠：滚动区外的卡也在视图树里，一次就能全导出来，
        // 不用为了看下半页反复重启（一次启动 25 秒，页面上十张卡能耗掉十分钟）。
        if let dir = ProcessInfo.processInfo.environment["MOSHAN_CARDSHOT"], !dir.isEmpty {
            // 导出前把窗口固定到一个宽度：卡片宽度是**跟着窗口走**的，两次导出窗口
            // 不一样，评审台上「宽 93%」和「宽 68%」就全是噪声（2026-12-04 实测
            // 同一条命令一次出 418、一次出 305）。宁可固定成偏宽的尺寸，别让
            // 「这次为什么变窄了」变成每轮都要解释的问题。
            if let w = self.window ?? NSApp.windows.first {
                let vis = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
                // `MOSHAN_CARDSHOT_W=1240` 可以钉死窗宽 —— 评审台要跟网页版 448 宽并排比，
                // 卡宽得先稳住（1620 的窗出来是 551 宽，比网页版宽出一大截）。
                let forcedW = Double(ProcessInfo.processInfo.environment["MOSHAN_CARDSHOT_W"] ?? "") ?? 0
                let wide = forcedW > 300 ? forcedW : min(1620, vis.width - 40)
                let tall = min(900, vis.height - 40)
                w.setFrame(NSRect(x: w.frame.origin.x, y: w.frame.origin.y,
                                  width: wide, height: tall), display: true)
            }
            let d = Double(ProcessInfo.processInfo.environment["MOSHAN_CARDSHOT_DELAY"] ?? "") ?? 22.0
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                self?.dumpCards(to: dir)
                NSApp.terminate(nil)
            }
        }

        // 触发文件版的逐卡导出（2026-12-04）：沙箱里用 `open -g` 起 App 时
        // **环境变量传不进去** —— `open --env` 和 Info.plist 的 LSEnvironment 都被系统挡了，
        // 直接跑二进制又会被沙箱按进程组收掉。所以留一个文件口子：启动前写
        // `/tmp/moshan-cardshot`（第一行 = 输出目录，第二行 = 等几秒，缺省 18），
        // 这里用「跑主循环等一会儿」代替 asyncAfter（那种时钟在被挂起的进程里不走），
        // 导出完直接退出。没有这个文件时一条都不执行，正常启动不受影响。
        if let raw = Self.probeText("moshan-cardshot") {
            let parts = raw.split(separator: "\n").map {
                $0.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            let dir = parts.first ?? ""
            if !dir.isEmpty {
                Hub.log("触发文件导出：\(dir)")
                if let w = self.window ?? NSApp.windows.first {
                    let vis = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
                    let wide = min(1240, vis.width - 40)
                    w.setFrame(NSRect(x: w.frame.origin.x, y: w.frame.origin.y,
                                      width: wide, height: min(900, vis.height - 40)),
                               display: true)
                }
                // 第三行（可选）= 先切到哪个插件页（inspect / hostwork / devices）：
                // 插件页的卡不在板上，不切过去 `dumpCards` 一张也扫不到。
                if parts.count > 2 {
                    let p3 = parts[2]
                    // `web:<插件id>` 走网页插件页（右栏的「关于 + 面板」只在那条路上）
                    if p3.hasPrefix("web:") {
                        self.main.selfTestWeb(String(p3.dropFirst(4)))
                    } else {
                        self.main.selfTestPage(p3)
                    }
                }
                // 第四行（可选）= 直接进某档视图（table / flow / who / tasks / smart）：
                // 逐档截图用，跟 MOSHAN_HWV 一个意思，只是探针这条路才拿得到。
                if parts.count > 3 { Hub.hwView = parts[3] }
                // 第五行（可选）= "adjust" / "pindemo"：
                //   adjust  —— 进工作台调整模式（卡片右上角那两颗「钉住 / 删除」
                //              只有这时候才在），最后多截一张整窗图；
                //   pindemo —— 再钉住第二张、删掉第一张，验钉子吃不吃得住位置。
                let mode5 = parts.count > 4 ? parts[4] : ""
                let wantAdjust = mode5 == "adjust" || mode5 == "pindemo"
                let pinDemo = mode5 == "pindemo"
                // 第六行（可选）= 先展开这些段（逗号分隔的键，如 "brief|middle,brief|nest"），
                // 验「展开内层段把外卡撑高」这类版面用。
                if parts.count > 5 {
                    for k in parts[5].split(separator: ",") where !k.isEmpty {
                        Hub.expanded.insert(String(k))
                    }
                }
                let wait = Double(parts.count > 1 ? parts[1] : "") ?? 18
                let end = Date().addingTimeInterval(wait)
                while Date() < end {
                    _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
                }
                if wantAdjust { self.main.selfTestAdjustMode() }
                if pinDemo { self.main.selfTestPinDemo() }
                if mode5 == "restore" { self.main.selfTestRestoreBoard() }
                dumpCards(to: dir)
                // 第五行给了东西就顺带截一张整窗（"shot" 只截窗，不进编辑态）
                if parts.count > 4 {
                    self.snap(self.window, dir + "/window.png")
                }
                try? FileManager.default.removeItem(atPath: "/tmp/moshan-cardshot")
                exit(0)
            }
        }

        if ProcessInfo.processInfo.environment["MOSHAN_SHOT"] != nil {
            // 截晚了不行（卡片还没来），截早了也不行（加载中）。给个可调的延迟。
            let d = Double(ProcessInfo.processInfo.environment["MOSHAN_SHOT_DELAY"] ?? "") ?? 5.0
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                let path = ProcessInfo.processInfo.environment["MOSHAN_SHOT"]!.isEmpty
                    ? "/tmp/self-shot.png" : ProcessInfo.processInfo.environment["MOSHAN_SHOT"]!
                self?.snap(self?.window, path)
                NSApp.terminate(nil)
            }
        }

        // 视图树探针：`MOSHAN_DUMP=1` 把窗口里 y>760 的那一带（顶栏）打出来。
        // 「图标看不见」这类问题肉眼只能看到"白块"，得知道树里到底有没有那个 NSImageView。
        if ProcessInfo.processInfo.environment["MOSHAN_DUMP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                guard let root = self?.window?.contentView else { NSApp.terminate(nil); return }
                var out = "window=\(root.bounds) appEff=\(NSApp.effectiveAppearance.name.rawValue) "
                    + "appSet=\(NSApp.appearance?.name.rawValue ?? "nil") "
                    + "isDarkNow=\(T.isDarkNow) mode=\(AppMode.current) "
                    + "skin=\(T.skin) surface=\(T.surface) grain=\(T.grain) veil=\(T.veil) "
                    + "model=\(Appearance.shared.skin) bg=\(Appearance.shared.bg) "
                    + "effBg=\(Appearance.shared.effectiveBg ?? "nil") radius=\(T.radius) "
                    + "page=\(Self.describe(T.page)) card=\(Self.describe(T.cardBg))\n"
                func walk(_ v: NSView, _ depth: Int) {
                    let f = v.convert(v.bounds, to: nil)
                    guard f.maxY > 760 else { return }
                    let pad = String(repeating: "  ", count: depth)
                    out += "\(pad)\(type(of: v)) y=\(Int(f.minY)) h=\(Int(f.height)) x=\(Int(f.minX)) w=\(Int(f.width)) hid=\(v.isHidden ? 1 : 0) appr=\(v.effectiveAppearance.name.rawValue.hasSuffix("Dark") ? "D" : "L")\n"
                    if let t = v as? NSTextField {
                        out += "\(pad)  txt=\(t.stringValue.prefix(14)) col=\(t.textColor.map { Self.describe($0) } ?? "-")\n"
                    }
                    if let bg = v.layer?.backgroundColor, let c = NSColor(cgColor: bg) {
                        out += "\(pad)  bg=\(Self.describe(c))\n"
                    }
                    if let i = v as? NSImageView {
                        out += "\(pad)  img=\(i.image != nil) sz=\(i.image?.size ?? .zero) tint=\(i.contentTintColor.map { Self.describe($0) } ?? "-")\n"
                    }
                    for s in v.subviews { walk(s, depth + 1) }
                }
                walk(root, 0)
                try? out.write(toFile: "/tmp/uireport.txt", atomically: true, encoding: .utf8)
                // 只出报告不退：这样还能对同一个实例截图，否则两次跑的不是一个身体
                if ProcessInfo.processInfo.environment["MOSHAN_DUMP_EXIT"] == "1" {
                    NSApp.terminate(nil)
                }
            }
        }

        if ProcessInfo.processInfo.environment["MOSHAN_SELFTEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self else { return }
                self.main.selfTestAdjustMode()
                // 把手平时是隐身的（照网页版，悬停才浮出来），自测时手动点亮，
                // 否则截出来一片干净，看不出四边四角长什么样。
                // 时序上必须等 toggleAdjust 里那一下「闪一下」收完（0.6 + 0.35），
                // 否则点到一半又被它淡回 0 —— 上一版就是这样，图里一个把手都没有。
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                    self.main.selfTestShowHandles()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.snap(self.window, "/tmp/self-board.png")
                    try? self.main.selfTestReport().write(toFile: "/tmp/self-grips.txt", atomically: true, encoding: .utf8)
                    self.main.selfTestTip()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        self.snap(self.window, "/tmp/self-tip.png")
                        SettingsWindow.shared.show()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        self.snap(SettingsWindow.shared.debugWindow, "/tmp/self-settings.png")
                        if let sw = SettingsWindow.shared.debugWindow, let cv = sw.contentView {
                            let s = "window=\(sw.frame)\ncontent=\(cv.frame)\nmin=\(sw.minSize)\n"
                            try? s.write(toFile: "/tmp/self-size.txt", atomically: true, encoding: .utf8)
                        }
                        NSApp.terminate(nil)
                    }
                }
            }
        }

        // 自检探针：直接执行二进制带参数（`open --args` 在这台机器上传不进来，实测 argv 只有可执行路径）：
        //   ~/Applications/MoshanNative.app/Contents/MacOS/MoshanNative --probe reader
        // 用来验证「点插件」整条链路 —— 合成点击事件拿不到辅助功能权限，只能这样走一遍。
        // 只认命令行参数，正常双击/开机自启时零副作用。
        let args = CommandLine.arguments
        var probe: String?
        if let i = args.firstIndex(of: "--probe"), i + 1 < args.count { probe = args[i + 1] }
        if let env = ProcessInfo.processInfo.environment["MOSHAN_PROBE"], !env.isEmpty { probe = env }
        if let probe {
            // 等中台探活 + Hub 首拉完成再点，否则 builtin 列表还是空的（会报「没有这个插件」）
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
                self?.main.probeOpen(probe)
            }
            // 自检：`MOSHAN_PROBESHOT=/tmp/x.png` 截下刚打开的那扇窗再退出。
            // 走视图自绘（snap），不需要任何系统权限。
            if let out = ProcessInfo.processInfo.environment["MOSHAN_PROBESHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8.6) { [weak self] in
                    self?.snap(RefinedPanel.shared.debugWindow, out)
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        Lifecycle.note("app_close")
        sender.orderOut(nil)
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    /// ⌘Q：服务留着（手机那端还要用），退出前只记一行。
    func applicationWillTerminate(_ notification: Notification) {
        Lifecycle.note("app_close")       // 启停账：桌面壳关闭（服务不跟着关，那是另一笔）
        Hub.log("退出本体：服务保持 \(host.state.short)")
    }

    // MARK: - 窗口

    private func buildWindow() {
        let rect = NSRect(x: 0, y: 0, width: 1360, height: 880)
        // fullSizeContentView：内容一直铺到窗口顶上，红绿灯浮在侧栏底色上。
        // 不这么做的话，标题栏是一条独立的灰色带，跟下面的白界面硬切成两层 ——
        // 网页版没有这条带，切回原生版第一眼就是「这不是原来那个东西」。
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "墨山"
        // 窗口自己的外观显式对齐 —— 新建的窗口不会自动继承刚设好的 NSApp.appearance
        window.appearance = NSApp.appearance
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.delegate = self
        // 1180 = 左栏 244 + 主区至少两列 + 右栏 208 + 两道分隔线。再窄就只能单列，
        // 一列 385pt 的卡片连「待办」都排不下，不如不让拖到那么窄。
        window.minSize = NSSize(width: 1180, height: 680)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        main = MainViewController()
        // 用 contentView 而不是 contentViewController：后者会自动把自己的
        // fittingSize 当成 preferredContentSize，窗口被一路拉回到「约束能撑住的最小宽度」
        // （实测 1360 → 925 → 716，三栏挤成一团）。挂 contentView 就不会有这套自动尺寸。
        _ = main.view          // 触发 loadView + viewDidLoad
        window.contentView = main.view
        // contentView 一旦开了 Auto Layout（translates = false），窗口就会跟着「约束能撑住的最小尺寸」
        // 自己缩，minSize 也拦不住。这里明确关掉，让窗口的 frame 说话。
        window.contentView?.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.autoresizingMask = [.width, .height]
        // 存档名带个版本号：旧版存过 721 宽的尺寸，而 `setFrameAutosaveName` 的恢复是
        // 延迟到窗口首次上屏时做的，会把后面所有的兜底纠正都盖掉（现场就是「怎么调都还是窄的」）。
        // 换一个新名字 = 干净的起点；往后有 minSize 兜着，用户也拖不到那么窄。
        window.setFrameAutosaveName("MoshanNativeMain2")
        if !window.setFrameUsingName("MoshanNativeMain2") {
            window.center()
        }
        // 恢复的窗口如果比两列门槛还窄、或者跑到屏幕外，就重摆一次。
        // 用户把窗口拖窄过一次之后，autosave 会一直记着那个尺寸 —— 下次打开就只剩一列，
        // 看着像「右边的内容没了」，其实是窗口太窄被降级成单列。
        if let screen = window.screen ?? NSScreen.main {
            let vis = screen.visibleFrame
            var f = window.frame
            var moved = false
            if f.width < 1180 { f.size.width = min(1360, vis.width - 40); moved = true }
            if f.height < 700 { f.size.height = min(880, vis.height - 40); moved = true }
            if !vis.contains(f) {
                f.origin = NSPoint(x: vis.midX - f.width / 2, y: vis.midY - f.height / 2)
                moved = true
            }
            if moved { window.setFrame(f, display: false) }
        }
    }

    private func showWindow() {
        // 关掉窗口只是藏起来（App 还在托盘），再点开是同一件事的两半 ——
        // 用户看到的「打开 / 关闭」就是这两下，所以也记进启停账。
        Lifecycle.note("app_open")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // 挂 contentViewController 之后，AppKit 会拿 view 的 fittingSize 反过来缩窗口
        // （单列布局的固有宽度只有 700 出头，重启后窗口就一直是那么窄）。
        // 显示完再钉一次尺寸，之后 autosave 记的就是这个宽度。
        if window.frame.width < 1180 || window.frame.height < 700 {
            var f = window.frame
            f.size.width = max(f.width, 1360)
            f.size.height = max(f.height, 880)
            window.setFrame(f, display: true)
        }
    }

    // MARK: - 菜单栏

    /// 启动时按存档套外观。逻辑只有一份，在 `AppMode` 里。
    /// 注意用 `syncAppearance` 而不是 `apply(current)`：暗场皮肤（机甲/岩石/深渊/
    /// 血族/奇幻）要盖掉用户选的浅色，`apply` 只认那个偏好值。
    private static func applyStoredAppearance() {
        AppMode.syncAppearance()
    }

    @objc private func openSettings() {
        SettingsWindow.shared.show()
    }

    /// 自测用：把某个窗口的内容渲染成 PNG。
    /// 用 `cacheDisplay(in:to:)` 让视图**自己画自己**，完全不碰 CGWindowList / ScreenCaptureKit ——
    /// 那些是「抓屏」API，要屏幕录制权限；墨山不申请这个权限，一行都不调。
    /// 逐卡导出（自测口子）。只认「够大的最外层 PanelView」，嵌套的小盒子
    /// （图标底托、药丸）不算卡 —— 判据是宽 ≥ 220 且高 ≥ 110，并且它上面
    /// 没有另一个同样够大的 PanelView。
    private func dumpCards(to dir: String) {
        guard let root = window?.contentView else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        /// 插件页是**叠**在工作台上的一层，工作台那 17 张卡还在视图树里没被拆掉。
        /// 不先缩到当前页，导出会得到「这一页的卡 + 工作台的卡」两份混在一起。
        func topPage(_ v: NSView) -> PluginPage? {
            if let p = v as? PluginPage, !p.isHidden, p.frame.width > 200 { return p }
            for s in v.subviews.reversed() {
                if let f = topPage(s) { return f }
            }
            return nil
        }
        let scope: NSView = topPage(root) ?? root

        func firstText(_ v: NSView) -> String? {
            if let f = v as? NSTextField {
                let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { return s }
            }
            for s in v.subviews { if let t = firstText(s) { return t } }
            return nil
        }
        func big(_ v: NSView) -> Bool {
            v.bounds.width >= 220 && v.bounds.height >= 110
        }

        var found: [(v: PanelView, title: String, f: NSRect)] = []
        func walk(_ v: NSView) {
            if let p = v as? PanelView, big(p) {
                var par = p.superview
                while let q = par {
                    if let pp = q as? PanelView, big(pp) { return }   // 嵌套在另一张卡里
                    par = q.superview
                }
                // frame 换算到窗口坐标，用来还原「先上后下、先左后右」的阅读顺序
                let inWin = p.convert(p.bounds, to: nil)
                found.append((p, firstText(p) ?? "?", inWin))
                return
            }
            for s in v.subviews { walk(s) }
        }
        walk(scope)
        found.sort { a, b in
            if abs(a.f.minY - b.f.minY) > 8 { return a.f.minY < b.f.minY }
            return a.f.minX < b.f.minX
        }

        let page = ProcessInfo.processInfo.environment["MOSHAN_INHUB"] ?? "board"
        // 直启的窗口没上过屏，backingScaleFactor 是 1 —— 导出的图放进对比页里
        // 会比网页版截图糊一半。自己按 2 倍光栅化一遍。
        let scale: CGFloat = 2
        var idx: [[String: Any]] = []
        for (i, it) in found.enumerated() {
            let r = it.v.bounds
            guard r.width > 1, r.height > 1 else { continue }
            let pxW = Int(r.width * scale), pxH = Int(r.height * scale)
            guard let hi = NSBitmapImageRep(bitmapDataPlanes: nil,
                                            pixelsWide: pxW, pixelsHigh: pxH,
                                            bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            hi.size = r.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: hi)
            NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
            // 卡片底下垫一层页面色：毛玻璃卡本身是半透明的，直接导会得到
            // 一张「透明的图」，放进对比页里字会跟背景糊在一起。
            T.page.setFill()
            NSRect(origin: .zero, size: r.size).fill()
            it.v.cacheDisplay(in: r, to: hi)
            NSGraphicsContext.restoreGraphicsState()
            guard let png = hi.representation(using: .png, properties: [:]) else { continue }
            let name = String(format: "%02d_%@.png", i, Self.slug(it.title))
            try? png.write(to: URL(fileURLWithPath: dir + "/" + name))
            idx.append([
                "i": i, "file": name, "title": it.title,
                "id": it.v.identifier?.rawValue ?? "",
                "w": Int(r.width.rounded()), "h": Int(r.height.rounded()),
            ])
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["page": page, "cards": idx],
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: dir + "/index.json"))
        }
        Hub.log("逐卡导出：\(found.count) 张 → \(dir)")
    }

    nonisolated private static func slug(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>| \n\t")
        return s.components(separatedBy: bad).joined(separator: "-").prefix(24).description
    }

    /// 读自测触发文件（沙箱里 `open -g` 起 App 传不进环境变量，只能落到文件）。
    /// 依次找 /tmp、运行目录、配置目录 —— 有的沙箱只放行其中一处。
    nonisolated static func probeText(_ name: String) -> String? {
        let home = NSHomeDirectory()
        let cands = ["/tmp/" + name,
                     home + "/MoshanRT/" + name,
                     home + "/Library/Application Support/Moshan/" + name]
        for p in cands {
            if let s = try? String(contentsOfFile: p, encoding: .utf8), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    private func snap(_ win: NSWindow?, _ path: String) {
        guard let win, let view = win.contentView else { return }
        let rect = view.bounds
        guard rect.width > 1, rect.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    /// 外观切换后整块重建主界面。
    /// 各处 `layer.backgroundColor = T.page.cgColor` 存的是 CGColor 快照，不会跟着 appearance 变，
    /// 只让 PanelView 自己 repaint 的话，会出现「卡片变深、窗口底还是浅的」这种半截状态。
    /// 状态都在 UserDefaults 和 Hub 里，重建一遍代价很小。
    private func rebuildMain() {
        guard window != nil else { return }
        let m = MainViewController()
        m.onHubChange = { [weak self] online in
            guard let self else { return }
            self.tray.update(service: self.host.state, online: online)
            if !online { self.host.recoverIfNeeded() }
        }
        m.onReload = { [weak self] in self?.rebuildMain() }
        _ = m.view
        m.view.translatesAutoresizingMaskIntoConstraints = true
        m.view.autoresizingMask = [.width, .height]
        main = m
        window.contentView = m.view
    }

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
        let settingsItem = appMenu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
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


extension AppDelegate {
    /// 把一个 NSColor 在当前 appearance 下解析成 rgba 字符串。
    /// 动态色（NSColor(name:)）光看名字看不出深浅，必须解析一次。
    nonisolated static func describe(_ c: NSColor) -> String {
        guard let x = c.usingColorSpace(.sRGB) else { return "?" }
        return String(format: "#%02X%02X%02X a%.2f",
                      Int(x.redComponent * 255), Int(x.greenComponent * 255),
                      Int(x.blueComponent * 255), x.alphaComponent)
    }
}
