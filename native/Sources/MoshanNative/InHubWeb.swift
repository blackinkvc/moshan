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
    /// 页面自述的卡片清单（见 `cardsJS`）：变了才回调一次
    var onCards: ((String, [(id: String, title: String)]) -> Void)?
    /// 页面自述的右栏内容（见 `railJS`）：关于这个插件 + 只读信息面板
    var onRail: ((String, String, [RailPanel]) -> Void)?
    private var curTitle = ""
    private var cardsSig = ""
    private var railSig = ""

    /// 扫页面里「这一页有哪几块、各叫什么」。
    ///
    /// 约定：块带 `data-card="id"` 与 `data-title="名字"`（网页版和插件页都用这套；
    /// 块的 CSS 类不强求 —— 巡检写 `<section class="card">`，设备页是 `<section class="pane">`）。
    /// 宿主不猜名字、也不维护第二份表 —— 页面改了，右栏自己跟着变。
    private static let cardsJS = """
    (function(){
      var out=[], seen={};
      var els=document.querySelectorAll('[data-card]');
      for(var i=0;i<els.length;i++){
        var el=els[i];
        if(el.offsetParent===null) continue;
        if(el.hasAttribute('hidden')) continue;
        var id=el.getAttribute('data-card');
        if(!id || seen[id]) continue;          // 同一块在多台设备/多份板里重复出现，只列一次
        var r=el.getBoundingClientRect();
        if(r.height<2) continue;
        var t=(el.getAttribute('data-title')||'').trim();
        if(!t){var h=el.querySelector('.card-h'); if(h) t=(h.textContent||'').replace(/\\s+/g,' ').trim();}
        seen[id]=1;
        out.push([id, t || id, r.top+window.scrollY]);
      }
      out.sort(function(a,b){return a[2]-b[2];});
      var res=[]; for(var j=0;j<out.length;j++) res.push([out[j][0],out[j][1]]);
      return JSON.stringify(res);
    })()
    """

    /// 扫页面自述的右栏内容。
    ///
    /// 约定：`<script type="application/json" id="moshan-rail">` 里放
    /// `{"about":"…","panels":[{"title":"…","rows":[["键","值"],…]}]}`。
    /// 直接把原文交回 Swift 解析 —— 在 JS 里拼结构反而更容易出错，而且
    /// 页面写 JSON 时不用担心引号转义（`textContent` 拿到的就是原文）。
    ///
    /// 为什么用 JSON 块而不是 `data-*` 属性：右栏要的是「一组键值 + 一段说明」，
    /// 塞进属性会变成一长串难读的东西，插件作者也不好写。
    private static let railJS = """
    (function(){
      var el=document.getElementById('moshan-rail');
      if(!el) return '';
      var s=(el.textContent||'').trim();
      if(!s) return '';
      try{ JSON.parse(s); return s; }catch(e){ return ''; }
    })()
    """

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
        curTitle = title
        cardsSig = ""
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
        curTitle = title
        cardsSig = ""
        onCards = nil                    // 原生面板自己管右栏，别让网页那套插进来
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
        // 新的一页：上一页的清单作废，重新扫
        cardsSig = ""
        railSig = ""
        for d in [0.35, 1.4, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.scanCards() }
        }
        scheduleRailScan()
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

    // MARK: - 页面自述的卡片

    /// 扫一次；清单没变就不打扰右栏（数据还在铺的时候会扫三次，别闪）。
    private func scanCards() {
        guard nativeView == nil else { return }
        web.evaluateJavaScript(Self.cardsJS) { [weak self] v, _ in
            guard let self, let s = v as? String, let data = s.data(using: .utf8),
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String]] else { return }
            let items: [(id: String, title: String)] = arr.compactMap { p in
                guard p.count >= 2, !p[0].isEmpty else { return nil }
                return (p[0], p[1])
            }
            let sig = self.curTitle + "|" + items.map { "\($0.id)=\($0.title)" }.joined(separator: ",")
            guard sig != self.cardsSig else { return }
            self.cardsSig = sig
            self.onCards?(self.curTitle, items)
        }
    }

    /// 右栏的「关于 + 面板」是活的（设备在线、帧数、模板名都在变），
    /// 一次 `didFinish` 扫一遍不够。4 秒轮一次；self 释放后自动停，不额外持有 timer。
    private var railTicking = false

    private func scheduleRailScan() {
        guard !railTicking else { return }
        railTicking = true
        tickRail()
    }

    private func tickRail() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            self.scanRail()
            self.tickRail()
        }
    }

    /// 扫一次右栏自述；内容没变就不打扰右栏（不然每 4 秒重建一次，滚动位置会跳）。
    private func scanRail() {
        guard nativeView == nil else { return }
        web.evaluateJavaScript(Self.railJS) { [weak self] v, _ in
            guard let self, let s = v as? String, !s.isEmpty,
                  let d = s.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            else { return }

            let about = (obj["about"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var panels: [RailPanel] = []
            for p in (obj["panels"] as? [[String: Any]] ?? []) {
                let title = (p["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { continue }
                let rows: [(String, String)] = (p["rows"] as? [[String]] ?? []).compactMap {
                    $0.count >= 2 ? ($0[0], $0[1]) : nil
                }
                panels.append(RailPanel(title: title, rows: rows))
            }

            let sig = self.curTitle + "|" + about + "|"
                + panels.map { $0.title + ":" + $0.rows.map { "\($0.0)=\($0.1)" }.joined(separator: ";") }
                        .joined(separator: "//")
            guard sig != self.railSig else { return }
            self.railSig = sig
            self.onRail?(self.curTitle, about, panels)
        }
    }

    /// 右栏点一行：让页面上那块滚到眼前、闪一下边框。id 只允许这几种字符，别拼进 JS 里冒险。
    func focusCard(_ id: String) {
        guard !id.isEmpty, id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return }
        let js = """
        (function(){
          var el=document.querySelector('[data-card="\(id)"]');
          if(!el) return false;
          el.scrollIntoView({behavior:'smooth',block:'start'});
          var b=el.style.outline, t=el.style.transition;
          el.style.transition='outline-color .35s ease';
          el.style.outline='2px solid #2f8f6a'; el.style.outlineOffset='3px';
          setTimeout(function(){ el.style.outline=b; el.style.transition=t; }, 1200);
          return true;
        })()
        """
        web.evaluateJavaScript(js, completionHandler: nil)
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

    func show(_ url: URL, title: String, note: String? = nil) {
        host?.presentWeb(url: url, title: title, note: note)
    }

    func showNative(_ view: NSView, title: String, subtitle: String,
                    webFallback: URL?, reload: @escaping () -> Void,
                    about: String = "") {
        host?.presentNative(view, title: title, subtitle: subtitle,
                            webFallback: webFallback, reload: reload, about: about)
    }
}
