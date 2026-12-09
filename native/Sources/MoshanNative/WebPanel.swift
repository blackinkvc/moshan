import AppKit
import WebKit

/// 网页型插件的**内嵌**窗口。
///
/// 2026-12-02 之前，`AppLauncher.present()` 拿到 http 地址只有一句
/// `NSWorkspace.shared.open(url)` —— 点「阅读」「看图」「巡检」全被甩到系统浏览器，
/// 页面上还留一条「还是网页版，临时用浏览器打开」的提示。用户要的是「在墨山里点开」。
///
/// 这扇窗补上这一环：上面一条细工具条（名字 / 地址 / 刷新 / 在浏览器打开），
/// 下面一整块 `WKWebView`。外的壳仍是墨山的皮肤，关窗回工作台，不再切应用。
///
/// 三个决定：
///   · **直连插件端口**，不走中台 `/px/<id>/` 反代 —— 同源了，插件里 `fetch('/api/x')`
///     这种相对路径天然就通，不需要那套 `location.pathname` 前缀补丁。
///   · `target=_blank` / `window.open` 在**本窗**里加载，绝不外开（`createWebViewWith`）。
///   · 只有一个窗口，按插件复用：换插件只换地址，不堆一屏窗口（跟 `RefinedPanel` 一致）。
final class WebPanel: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {

    static let shared = WebPanel()

    private var win: NSWindow?
    private var web: WKWebView?
    private var nameLabel: NSTextField?
    private var addrLabel: NSTextField?
    private var spin: NSProgressIndicator?
    private var errLabel: NSTextField?
    private var app: AppEntry?
    private var base: URL?

    /// 自检用（给截图/探针拿窗口，不参与业务）
    var debugWindow: NSWindow? { win }

    private let W: CGFloat = 1000
    private let H: CGFloat = 720

    // MARK: - 开关

    func show(app: AppEntry, base: URL) {
        self.app = app
        self.base = base

        if let w = win, let web = web {
            w.title = app.name
            nameLabel?.stringValue = app.name
            syncAddr(base)
            // 已经在这个插件上就只前置，换插件才真去拉页面
            if web.url?.absoluteString != base.absoluteString {
                errLabel?.isHidden = true
                web.load(URLRequest(url: base))
            }
            w.makeKeyAndOrderFront(nil)
            return
        }

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = app.name
        w.minSize = NSSize(width: 760, height: 520)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.backgroundColor = T.page
        win = w
        build(w)
        w.center()
        w.makeKeyAndOrderFront(nil)
        web?.load(URLRequest(url: base))
    }

    func windowWillClose(_ notification: Notification) {
        win = nil
        web = nil
    }

    // MARK: - 骨架

    private func build(_ w: NSWindow) {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = T.page.cgColor
        w.contentView = root

        let name = tx("", size: 12.5, weight: .semibold)
        nameLabel = name
        let addr = tx("", size: 10.5, color: T.text3)
        addr.lineBreakMode = .byTruncatingMiddle
        addr.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addrLabel = addr

        let sp = NSProgressIndicator()
        sp.style = .spinning
        sp.controlSize = .small
        sp.isDisplayedWhenStopped = false
        sp.translatesAutoresizingMaskIntoConstraints = false
        sp.widthAnchor.constraint(equalToConstant: 15).isActive = true
        sp.heightAnchor.constraint(equalToConstant: 15).isActive = true
        spin = sp

        let reload = smallBtn("刷新", #selector(reloadTapped))
        let embed = smallBtn("嵌入中台", #selector(embedTapped))
        let out = smallBtn("在浏览器打开", #selector(browserTapped))

        let left = vstack([name, addr], spacing: 1, align: .leading)
        left.translatesAutoresizingMaskIntoConstraints = false
        let bar = hstack([left, NSView(), sp, reload, embed, out], spacing: 8)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let hair = NSView()
        hair.wantsLayer = true
        hair.layer?.backgroundColor = T.line.cgColor
        hair.translatesAutoresizingMaskIntoConstraints = false

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.preferences.isElementFullscreenEnabled = true   // 影音/看图要全屏
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        web.underPageBackgroundColor = T.page
        web.translatesAutoresizingMaskIntoConstraints = false
        self.web = web

        // 打不开时的说明（盖在 webview 上，不替换它的地址，刷新按钮还能重试）
        let err = tx("", size: 12.5, color: T.text3, lines: 3)
        err.alignment = .center
        err.isHidden = true
        err.translatesAutoresizingMaskIntoConstraints = false
        errLabel = err

        for v in [bar, hair, web, err] { root.addSubview(v) }

        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            bar.heightAnchor.constraint(greaterThanOrEqualToConstant: 30),

            hair.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hair.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 9),
            hair.heightAnchor.constraint(equalToConstant: 1),

            web.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            web.topAnchor.constraint(equalTo: hair.bottomAnchor),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            err.centerXAnchor.constraint(equalTo: web.centerXAnchor),
            err.centerYAnchor.constraint(equalTo: web.centerYAnchor),
            err.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
        ])
    }

    private func smallBtn(_ title: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = T.font(11.5)
        return b
    }

    private func syncAddr(_ u: URL) {
        var s = u.absoluteString
        if let r = s.range(of: "?k=") { s = String(s[..<r.lowerBound]) + "?k=…" }
        addrLabel?.stringValue = s
    }

    // MARK: - 按钮

    @objc private func reloadTapped() {
        guard let base, let web else { return }
        errLabel?.isHidden = true
        if web.url == nil { web.load(URLRequest(url: base)) } else { web.reload() }
    }

    @objc private func browserTapped() {
        guard let base else { return }
        NSWorkspace.shared.open(base)
    }

    /// 把这一页搬进主窗（看片看图中途想边翻工作台时用）
    @objc private func embedTapped() {
        guard let base, let app, InHubWeb.shared.available else { return }
        InHubWeb.shared.show(base, title: app.name, note: app.note)
        win?.orderOut(nil)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        spin?.startAnimation(nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spin?.stopAnimation(nil)
        errLabel?.isHidden = true
        if let u = webView.url { syncAddr(u) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spin?.stopAnimation(nil)
        showError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        spin?.stopAnimation(nil)
        showError(error)
    }

    private func showError(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        let name = app?.name ?? "这个页面"
        let addr = base?.absoluteString ?? ""
        guard let err = errLabel else { return }
        err.stringValue = "「\(name)」打不开\n\(ns.localizedDescription)\n\(addr)\n点右上角「刷新」重试；插件可能还没起来。"
        err.isHidden = false
        // 提到最上层，别被 webview 盖住（addSubview 会先摘再挂）
        err.superview?.addSubview(err)
    }

    // MARK: - WKUIDelegate

    /// 页内 `window.open` / `target=_blank`：在**这一扇窗**里打开，不外跳浏览器。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        win?.close()
    }
}
