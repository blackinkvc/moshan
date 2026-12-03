import AppKit
import WebKit

/// 盖在**主窗口内容区**上的网页 —— 「在中台里面打开」。
///
/// 三种插件入口，各走各的路（2026-12-02 定的）：
///   · 看图 / 阅读 / 影音：浮窗（`WebPanel`），页面大、要全屏看图看片；浮窗上留一颗
///     「嵌入中台」可以把同一页搬进这里。
///   · 其余网页插件（巡检、关注、评审、虫巢…）：**直接开在这里**，左栏还在，
///     切板 / 切插件不用先关窗。
///   · 墨录 / 存：AppKit 自己画的页面，根本不进网页。
///
/// 只保留一份实例：换插件换地址，不堆一层层的 webview。
@MainActor
final class InHubWebView: NSView, WKNavigationDelegate, WKUIDelegate {

    private let titleLabel = tx("", size: 12.5, weight: .semibold)
    private let addrLabel = tx("", size: 10.5, color: T.text3)
    private let stage = NSView()
    private let web = WKWebView(frame: .zero, configuration: InHubWebView.config())
    private let spin = NSProgressIndicator()
    private var url: URL?
    /// 现在占着 stage 的原生面板（nil = 这一层是网页）
    private var nativeView: NSView?
    private var nativeReload: (() -> Void)?

    private static func config() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.preferences.isElementFullscreenEnabled = true
        return c
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 这一层要透：壁纸铺在主窗最底下，壳子再铺一层 T.page 就把它全挡死了
        // （网页版里顶栏和卡片之间的缝都能看到壁纸，这边得是同一个层次）。
        // 网页自己有 `underPageBackgroundColor`，不影响；原生面板也自己铺透明。
        layer?.backgroundColor = NSColor.clear.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func build() {
        // 「回工作台」不在这一行了 —— 它搬到了左栏头部、跟折叠按钮并排（2026-12-02）。
        // 顶栏从标题开始，插件页第一眼是自己的名字，不再和左栏重复一次「工作台」。
        let reload = btn("刷新", #selector(reloadTapped))
        let out = btn("浏览器", #selector(browserTapped), symbol: "arrow.up.forward.app")

        addrLabel.lineBreakMode = .byTruncatingMiddle
        addrLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        spin.style = .spinning
        spin.controlSize = .small
        spin.isDisplayedWhenStopped = false
        spin.translatesAutoresizingMaskIntoConstraints = false
        spin.widthAnchor.constraint(equalToConstant: 14).isActive = true
        spin.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let bar = hstack([vstack([titleLabel, addrLabel], spacing: 1, align: .leading),
                          spacer(), spin, reload, out], spacing: 10)
        bar.translatesAutoresizingMaskIntoConstraints = false
        let line = hairline(T.line)

        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.underPageBackgroundColor = T.page
        web.translatesAutoresizingMaskIntoConstraints = false

        // stage 是内容区的「舞台」：要么装网页，要么装原生面板。
        // 两者共用同一条顶栏，切插件时不会看到两套外壳。
        stage.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(web)

        addSubview(bar)
        addSubview(line)
        addSubview(stage)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            bar.heightAnchor.constraint(greaterThanOrEqualToConstant: 30),

            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 9),
            line.heightAnchor.constraint(equalToConstant: 1),

            stage.leadingAnchor.constraint(equalTo: leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: trailingAnchor),
            stage.topAnchor.constraint(equalTo: line.bottomAnchor),
            stage.bottomAnchor.constraint(equalTo: bottomAnchor),

            web.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            web.topAnchor.constraint(equalTo: stage.topAnchor),
            web.bottomAnchor.constraint(equalTo: stage.bottomAnchor)
        ])
    }

    private func btn(_ title: String, _ sel: Selector, symbol: String? = nil) -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = T.font(11.5)
        if let symbol { b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        b.imagePosition = symbol == nil ? .noImage : .imageLeading
        return b
    }

    func show(_ url: URL, title: String) {
        self.url = url
        dropNative()
        titleLabel.stringValue = title
        var s = url.absoluteString
        if let r = s.range(of: "?k=") { s = String(s[..<r.lowerBound]) }
        addrLabel.stringValue = s
        if web.url?.absoluteString != url.absoluteString {
            web.load(URLRequest(url: url))
        }
    }

    /// 原生面板接管内容区。
    ///
    /// 顶栏照旧（标题 / 刷新 / 浏览器）：「刷新」转给面板自己的 `reload`，
    /// 「浏览器」打开这一页的网页版 —— 原生化是更好的默认，不是唯一入口。
    func showNative(_ view: NSView, title: String, subtitle: String,
                    webFallback: URL?, reload: @escaping () -> Void) {
        self.url = webFallback
        nativeReload = reload
        titleLabel.stringValue = title
        addrLabel.stringValue = subtitle
        web.stopLoading()
        web.isHidden = true
        nativeView?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            view.topAnchor.constraint(equalTo: stage.topAnchor),
            view.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
        ])
        nativeView = view
    }

    private func dropNative() {
        nativeReload = nil
        nativeView?.removeFromSuperview()
        nativeView = nil
        web.isHidden = false
    }

    @objc private func reloadTapped() {
        if let nativeReload { nativeReload(); return }
        if web.url == nil, let url { web.load(URLRequest(url: url)) } else { web.reload() }
    }

    /// 自测用：插件页往下滚（原生面板才知道怎么滚）
    func selfTestScroll(to y: CGFloat) {
        (nativeView as? PluginPage)?.selfTestScroll(to: y)
    }

    @objc private func browserTapped() {
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: - 导航

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        spin.startAnimation(nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spin.stopAnimation(nil)
        if let u = webView.url, u.absoluteString != url?.absoluteString {
            var s = u.absoluteString
            if let r = s.range(of: "?k=") { s = String(s[..<r.lowerBound]) }
            addrLabel.stringValue = s
        }
        // 自测口子：`MOSHAN_JS=<一段 JS>` → 页面加载完跑一次，把结果写到
        // `MOSHAN_JS_OUT`。插件页的毛病只在 WKWebView 里复现、在 Chromium 里
        // 正常的时候，只能这么看它内部的真实状态（2026-12-03）。
        if let js = ProcessInfo.processInfo.environment["MOSHAN_JS"], !js.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                webView.evaluateJavaScript(js) { v, e in
                    let out = ProcessInfo.processInfo.environment["MOSHAN_JS_OUT"] ?? "/tmp/moshan-js.txt"
                    let text = e != nil ? "ERR: \(e!.localizedDescription)"
                        : (v.map { "\($0)" } ?? "nil")
                    try? text.write(toFile: out, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spin.stopAnimation(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        spin.stopAnimation(nil)
    }

    /// 页内 `window.open` / `target=_blank` 也在这一层里开，不外跳浏览器
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

/// 给 `AppLauncher` 用的转发口：它拿不到 MainViewController，只能通过这里找当前那份。
@MainActor
final class InHubWeb {
    static let shared = InHubWeb()
    weak var host: MainViewController?

    var available: Bool { host != nil }

    func show(_ url: URL, title: String) {
        host?.presentWeb(url: url, title: title)
    }

    func showNative(_ view: NSView, title: String, subtitle: String,
                    webFallback: URL?, reload: @escaping () -> Void) {
        host?.presentNative(view, title: title, subtitle: subtitle,
                            webFallback: webFallback, reload: reload)
    }
}
