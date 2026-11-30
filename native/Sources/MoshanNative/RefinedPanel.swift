import AppKit

/// 炼化插件的**原生**窗口。
///
/// 装配台把一个本机软件炼化之后，插件只剩两件事：按契约给出 `/api/cards` 与 `/api/items`。
/// 界面由这里画 —— 不装浏览器引擎、不抓屏、也不打开系统浏览器。
///
/// 约定：插件 id 以 `-refined` 结尾就是炼化插件（装配台 transmute.py 生成的都这样），
/// 所以这里不需要跟服务端对暗号，一进门就知道该不该接管。
final class RefinedPanel: NSObject, NSWindowDelegate {

    static let shared = RefinedPanel()
    static let suffix = "-refined"

    static func handles(_ app: AppEntry) -> Bool { app.id.hasSuffix(suffix) }
    static func handles(_ id: String) -> Bool { id.hasSuffix(suffix) }

    private var win: NSWindow?
    private var host: NSView?          // 整页容器（换页时只换它）
    private var app: AppEntry?
    private var base: URL?
    private var busy = false
    private var lastError: String?

    /// 自检用：拿到这扇窗好让 `snap()` 用视图自绘截一张（不走抓屏）
    var debugWindow: NSWindow? { win }

    private let W: CGFloat = 880
    private let H: CGFloat = 640

    // MARK: - 开关

    func show(app: AppEntry, base: URL) {
        self.app = app
        // 去掉尾斜杠，后面一律用 `appendingPathComponent` 拼，避免出现 //api/cards
        self.base = URL(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        if let w = win {
            w.title = app.name
            w.makeKeyAndOrderFront(nil)
            reload()
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                         styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        w.title = app.name
        w.minSize = NSSize(width: 680, height: 460)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.backgroundColor = T.page
        win = w
        build()
        w.center()
        w.makeKeyAndOrderFront(nil)
        reload()
    }

    func windowWillClose(_ notification: Notification) {
        win = nil
        host = nil
    }

    // MARK: - 骨架

    private func build() {
        guard let w = win else { return }
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = T.page.cgColor
        w.contentView = root
        host = root
        renderShell(title: app?.name ?? "", subtitle: "读取中…")
    }

    /// 顶栏 + 滚动区。数据回来只重画滚动区里的内容，顶栏保持不动（不闪）。
    private func renderShell(title: String, subtitle: String) {
        guard let root = host else { return }
        root.subviews.forEach { $0.removeFromSuperview() }

        let name = tx(title, size: 17, weight: .semibold)
        let sub = tx(subtitle, size: 11.5, color: T.text3)
        let head = VStackFill([name, sub], spacing: 2)

        let reloadBtn = NSButton(title: "重新导入", target: self, action: #selector(reimport))
        reloadBtn.bezelStyle = .rounded
        reloadBtn.controlSize = .regular
        let top = hstack([head, NSView(), reloadBtn], spacing: 8)
        top.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(top)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        root.addSubview(scroll)
        bodyStack = VStackFill([], spacing: 12)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(bodyStack)

        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            top.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),

            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            bodyStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            bodyStack.topAnchor.constraint(equalTo: doc.topAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -12),
        ])
    }

    private var bodyStack: VStackFill!

    // MARK: - 数据

    @objc func reload() { fetch(showSpinner: true) }

    private func fetch(showSpinner: Bool) {
        guard !busy, let app else { return }
        busy = true
        if showSpinner { renderShell(title: app.name, subtitle: "读取数据…") }
        let urlBase = base
        DispatchQueue.global(qos: .userInitiated).async {
            // 优先拿整份快照（含 sections 那几段统计）；老插件没有这条路由就退回两条老接口
            if let snap = Self.getJSON(urlBase?.appendingPathComponent("api/snapshot")),
               !snap.isEmpty {
                let cards = Self.list(snap, "cards")
                let items = Self.list(snap, "items")
                let secs = Self.sections(snap)
                DispatchQueue.main.async {
                    self.busy = false
                    self.render(cards: cards, sections: secs, items: items)
                }
                return
            }
            let cards = Self.getJSON(urlBase?.appendingPathComponent("api/cards"))
            let items = Self.getJSON(urlBase.flatMap {
                URL(string: $0.appendingPathComponent("api/items").absoluteString + "?limit=200")
            })
            DispatchQueue.main.async {
                self.busy = false
                if cards == nil, items == nil {
                    self.renderShell(title: app.name, subtitle: "连不上插件（可能没起来）")
                    self.showError("插件没有响应。检查它在中台里是不是「在线」。")
                    return
                }
                self.render(cards: Self.list(cards, "cards"), sections: [], items: Self.list(items, "items"))
            }
        }
    }

    private static func getJSON(_ url: URL?) -> [String: Any]? {
        guard let url, url.scheme?.hasPrefix("http") == true else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let sem = DispatchSemaphore(value: 0)
        var out: [String: Any]?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                out = o
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 7)
        return out
    }

    private static func list(_ o: [String: Any]?, _ key: String) -> [[String: Any]] {
        (o?[key] as? [[String: Any]]) ?? []
    }

    /// 快照里的 sections：[{title, rows:[{k,v}]}]，是「炼化」最值钱的部分（统计/排行）。
    private static func sections(_ o: [String: Any]) -> [(String, [(String, String)])] {
        guard let raw = o["sections"] as? [[String: Any]] else { return [] }
        return raw.map { sec in
            let title = (sec["title"] as? String) ?? ""
            let rows = ((sec["rows"] as? [[String: Any]]) ?? []).map { r -> (String, String) in
                let k = (r["k"] as? String) ?? ""
                var v = ""
                if let s = r["v"] as? String { v = s }
                else if let n = r["v"] as? NSNumber { v = n.stringValue }
                return (k, v)
            }
            return (title, rows)
        }
    }

    // MARK: - 渲染

    private func render(cards: [[String: Any]], sections: [(String, [(String, String)])],
                        items: [[String: Any]]) {
        guard let app, bodyStack != nil else { return }
        renderShell(title: app.name,
                    subtitle: "\(cards.count) 张卡 · \(sections.count) 段统计 · \(items.count) 条记录 · 原生渲染")

        var rows: [NSView] = []

        if !cards.isEmpty {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 10
            row.distribution = .fillEqually
            row.alignment = .top
            for c in cards.prefix(4) { row.addArrangedSubview(cardView(c)) }
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
            rows.append(row)
        }

        // 分段统计：两列并排，省竖向空间（hindsight 有 4 段，一列排下来要滚半天）
        if !sections.isEmpty {
            var i = 0
            while i < sections.count {
                let pair = Array(sections[i..<min(i + 2, sections.count)])
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 10
                row.distribution = .fillEqually
                row.alignment = .top
                for (t, kv) in pair {
                    row.addArrangedSubview(sectionView(t, kv))
                }
                if pair.count == 1 { row.addArrangedSubview(NSView()) }
                row.translatesAutoresizingMaskIntoConstraints = false
                rows.append(row)
                i += 2
            }
        }

        if items.isEmpty && cards.isEmpty {
            rows.append(tx("插件里还没有数据。点「重新导入」，或在装配台里重炼一次。",
                           size: 12.5, color: T.text3, lines: 2))
        } else if !items.isEmpty {
            var lines: [NSView] = [tx("记录", size: 11.5, weight: .semibold, color: T.text3)]
            for (i, it) in items.prefix(200).enumerated() {
                if i > 0 { lines.append(hairline()) }
                lines.append(itemRow(it))
            }
            let box = PanelView()
            box.fill = T.cardBg
            box.border = T.line
            box.radius = 10
            box.translatesAutoresizingMaskIntoConstraints = false
            let inner = VStackFill(lines, spacing: 0)
            inner.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
                inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
                inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
                inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            ])
            rows.append(box)
        }

        // VStackFill 没有 setViews：清空再逐个加（addArrangedSubview 里会自动补「等宽」约束）
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for v in rows { bodyStack.addArrangedSubview(v) }
    }

    private func cardView(_ c: [String: Any]) -> NSView {
        let title = (c["title"] as? String) ?? ""
        let subtitle = (c["subtitle"] as? String) ?? ""
        let status = (c["status"] as? String) ?? "ok"
        var value = ""
        if let v = c["value"] as? String { value = v }
        else if let n = c["value"] as? NSNumber { value = n.stringValue }
        let unit = (c["unit"] as? String) ?? ""

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.layer?.backgroundColor = (status == "warn" ? T.warn : status == "error" ? T.bad
                                      : status == "ok" ? T.ok : T.text3).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let headRow = hstack([dot, tx(title, size: 11.5, color: T.text2), NSView()], spacing: 6)
        // 数值可能是数字（5.4）也可能是短词（WorkBuddy）—— 按长度降字号，
        // 不然 22pt 下「WorkBuddy」会被截成「WorkBu…」。
        let numSize: CGFloat = value.count > 8 ? 14 : (value.count > 5 ? 17 : 22)
        let num = hstack([tx(value, size: numSize, weight: .semibold, mono: true),
                          tx(unit, size: 11, color: T.text3)], spacing: 3, align: .firstBaseline)
        let foot = tx(subtitle, size: 11, color: T.text3, lines: 2)

        let box = PanelView()
        box.fill = T.cardBg
        box.border = T.line
        box.radius = 10
        box.translatesAutoresizingMaskIntoConstraints = false
        let col = VStackFill([headRow, num, foot], spacing: 5)
        col.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 13),
            col.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -13),
            col.topAnchor.constraint(equalTo: box.topAnchor, constant: 11),
            col.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor, constant: -11),
        ])
        return box
    }

    /// 一段 key → value 的统计（「今天 · 各应用」这种）。
    private func sectionView(_ title: String, _ kv: [(String, String)]) -> NSView {
        var lines: [NSView] = [tx(title, size: 11.5, weight: .semibold, color: T.text3)]
        for (k, v) in kv.prefix(12) {
            let left = tx(k, size: 12, color: T.text2)
            let right = tx(v, size: 12, weight: .medium, mono: true)
            right.setContentHuggingPriority(.required, for: .horizontal)
            let r = hstack([left, NSView(), right], spacing: 8)
            r.translatesAutoresizingMaskIntoConstraints = false
            r.heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
            lines.append(r)
        }
        if kv.isEmpty { lines.append(tx("—", size: 12, color: T.text3)) }

        let box = PanelView()
        box.fill = T.cardBg
        box.border = T.line
        box.radius = 10
        box.translatesAutoresizingMaskIntoConstraints = false
        let col = VStackFill(lines, spacing: 4)
        col.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 13),
            col.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -13),
            col.topAnchor.constraint(equalTo: box.topAnchor, constant: 11),
            col.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor, constant: -11),
        ])
        return box
    }

    private func itemRow(_ it: [String: Any]) -> NSView {
        let title = (it["title"] as? String) ?? ""
        let subtitle = (it["subtitle"] as? String) ?? ""
        let meta = (it["meta"] as? String) ?? ""
        let left = tx(title, size: 12.5, weight: .medium)
        let mid = tx(subtitle, size: 11.5, color: T.text3)
        let right = tx(meta, size: 11, color: T.text3, mono: true)
        right.setContentHuggingPriority(.required, for: .horizontal)
        let row = hstack([left, mid, right], spacing: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        return row
    }

    private func showError(_ text: String) {
        guard let root = host else { return }
        let lab = tx(text, size: 12, color: T.bad, lines: 2)
        lab.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(lab)
        NSLayoutConstraint.activate([
            lab.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            lab.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            lab.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if lab.superview === self?.host { lab.removeFromSuperview() }
        }
    }

    // MARK: - 动作

    /// 重新从源应用导一次（插件里那个 export.py），再重拉数据。
    @objc private func reimport() {
        guard !busy, let app else { return }
        busy = true
        renderShell(title: app.name, subtitle: "正在从源应用重新导入…")
        let url = base?.appendingPathComponent("api/refresh")
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            if let url {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 60
                let sem = DispatchSemaphore(value: 0)
                URLSession.shared.dataTask(with: req) { data, _, _ in
                    if let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        ok = (o["ok"] as? Bool) ?? false
                    }
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 65)
            }
            DispatchQueue.main.async {
                self.busy = false
                if !ok { self.showError("重新导入失败，看插件页上的说明。") }
                self.reload()
            }
        }
    }

}
