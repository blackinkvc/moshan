import AppKit
import ServiceManagement

/// 菜单栏常驻图标。本体该有的东西：服务在线状态、一键启停、登录自启、随时召回窗口。
/// 没有它，App 关窗之后就没地方点了 —— 用户只能靠 Dock，和「真 App」的手感差一截。
@MainActor
final class Tray: NSObject, NSMenuDelegate {

    private var item: NSStatusItem!
    private var menu: NSMenu!
    private var statusLine: NSMenuItem!
    private var startItem: NSMenuItem!
    private var stopItem: NSMenuItem!
    private var restartItem: NSMenuItem!
    private var loginItem: NSMenuItem!

    /// 由 AppDelegate 注入
    var onShowWindow: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onRestart: (() -> Void)?
    var onOpenLog: (() -> Void)?
    var onWebMode: (() -> Void)?
    var onOpenPrivacy: (() -> Void)?

    private var state: ServiceHost.State = .unknown
    private var hubOnline = false

    func install() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = symbol("square.grid.2x2", filled: false)
            button.image?.isTemplate = true
            button.toolTip = "墨山"
            button.action = #selector(clicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        menu = NSMenu()
        menu.delegate = self

        statusLine = NSMenuItem(title: "中台：未知", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "打开工作台", action: #selector(show), keyEquivalent: "").then { $0.target = self })
        // 墨录是原生窗口，不依赖主窗开着 —— 从菜单栏直接调出来用。
        menu.addItem(NSMenuItem(title: "墨录 · 记账 / 笔记", action: #selector(openMolu), keyEquivalent: "").then { $0.target = self })
        menu.addItem(NSMenuItem(title: "刷新数据", action: #selector(refresh), keyEquivalent: "").then { $0.target = self })
        menu.addItem(.separator())

        startItem = NSMenuItem(title: "启动中台服务", action: #selector(start), keyEquivalent: "").then { $0.target = self }
        stopItem = NSMenuItem(title: "停止中台服务", action: #selector(stop), keyEquivalent: "").then { $0.target = self }
        restartItem = NSMenuItem(title: "重启中台服务", action: #selector(restart), keyEquivalent: "").then { $0.target = self }
        [startItem, stopItem, restartItem].forEach { menu.addItem($0) }
        menu.addItem(NSMenuItem(title: "打开服务日志", action: #selector(openLog), keyEquivalent: "").then { $0.target = self })
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "磁盘访问权限…", action: #selector(openPrivacy), keyEquivalent: "").then { $0.target = self })
        menu.addItem(NSMenuItem(title: "网页模式（系统浏览器）", action: #selector(webMode), keyEquivalent: "").then { $0.target = self })
        loginItem = NSMenuItem(title: "登录时自动打开", action: #selector(toggleLogin), keyEquivalent: "").then { $0.target = self }
        menu.addItem(loginItem)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "退出墨山", action: #selector(quit), keyEquivalent: "").then { $0.target = self })
    }

    // MARK: - 外部更新

    func update(service: ServiceHost.State, online: Bool) {
        state = service
        hubOnline = online
        paint()
    }

    private func paint() {
        guard item != nil else { return }
        let up = state.isUp || hubOnline
        item.button?.image = symbol("square.grid.2x2", filled: up)
        item.button?.image?.isTemplate = true

        var line = "中台：" + state.short
        if !up { line = "中台：未启动" }
        if case .failed(let m) = state { line = "中台：\(m)" }
        statusLine.title = line

        startItem.isEnabled = !up
        stopItem.isEnabled = up
        stopItem.title = "停止中台服务"
        restartItem.isEnabled = up
        loginItem.state = LoginItem.isEnabled ? .on : .off
    }

    private func symbol(_ name: String, filled: Bool) -> NSImage? {
        NSImage(systemSymbolName: filled ? name + ".fill" : name, accessibilityDescription: "墨山")
    }

    // MARK: - 交互

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let isRight = NSApp.currentEvent?.type == .rightMouseUp
        if isRight {
            paint()
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil          // 用完摘掉，左键才回到「打开窗口」
        } else {
            onShowWindow?()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        paint()
    }

    @objc private func show() { onShowWindow?() }
    @objc private func openMolu() { MoluWindowController.shared.show() }
    @objc private func refresh() { onRefresh?() }
    @objc private func start() { onStart?() }
    @objc private func stop() { onStop?() }
    @objc private func restart() { onRestart?() }
    @objc private func openLog() { onOpenLog?() }
    @objc private func webMode() { onWebMode?() }
    @objc private func openPrivacy() { onOpenPrivacy?() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        let want = !LoginItem.isEnabled
        if let err = LoginItem.set(want) {
            let a = NSAlert()
            a.messageText = want ? "没能设置登录自启" : "没能关闭登录自启"
            a.informativeText = err
            a.alertStyle = .warning
            a.runModal()
        }
        paint()
    }
}

// MARK: - 登录自启

/// 优先用系统登录项（SMAppService，macOS 13+）。
/// ad-hoc 签名的 App 走这条路可能被拒，那就退回写一个 LaunchAgent —— 下次登录生效，
/// 至少不是「点了没反应」。
enum LoginItem {
    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled { return true }
        }
        return FileManager.default.fileExists(atPath: plistPath)
    }

    static func set(_ on: Bool) -> String? {
        if #available(macOS 13.0, *) {
            do {
                if on { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                if SMAppService.mainApp.status == .enabled { removeAgent(); return nil }
            } catch {
                Hub.log("登录项：SMAppService \(on ? "注册" : "注销")失败 \(error.localizedDescription)")
            }
        }
        return on ? writeAgent() : (removeAgent() ? nil : "删不掉 \(plistPath)")
    }

    private static var plistPath: String {
        ("~/Library/LaunchAgents/local.moshan.native.plist" as NSString).expandingTildeInPath
    }

    private static func writeAgent() -> String? {
        let exe = Bundle.main.bundlePath
        let plist: [String: Any] = [
            "Label": "local.moshan.native",
            "ProgramArguments": ["/usr/bin/open", "-a", exe],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        guard let data else { return "拼不出 plist" }
        do {
            try FileManager.default.createDirectory(
                atPath: (plistPath as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: plistPath))
            return "已写入登录项，下次登录生效（这台机器上 launchctl 被拦，没法立即装载）"
        } catch {
            return "写 \(plistPath) 失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    private static func removeAgent() -> Bool {
        try? FileManager.default.removeItem(atPath: plistPath)
        return true
    }
}

// MARK: - 小工具

private extension NSMenuItem {
    /// 链式设置，省一堆临时变量
    func then(_ body: (NSMenuItem) -> Void) -> NSMenuItem {
        body(self)
        return self
    }
}
