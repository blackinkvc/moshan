import AppKit

// 插件页的**原生**实现（2026-12-02 起）。
//
// 此前点「巡检 / Agent 监控 / 智能设备」是在主窗里塞一张网页。这几页的数据本来
// 就是 JSON（`/api/inspect/state`、`/api/workstat`、`8778/api/state`），所以界面
// 可以自己画：不装浏览器引擎、不跳浏览器，也不必让用户先等一页 HTML 加载完。
//
// 每个页面一个 `PluginPage` 子类，只做三件事：拉 JSON、拼卡片、失败时说人话。
// 顶栏（工作台 / 刷新 / 浏览器）由 `InHubWebView` 提供，这里不重复造。

// MARK: - 取值小件
//
// 手取而不是 Decodable：这些接口的字段是随业务长的，多一个少一个不该让整页空白。

private func jd(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
private func ja(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }

private func js(_ d: [String: Any], _ k: String, _ def: String = "") -> String {
    if let s = d[k] as? String, !s.isEmpty { return s }
    if let n = d[k] as? NSNumber { return n.stringValue }
    return def
}

private func jn(_ d: [String: Any], _ k: String) -> Double? {
    if let n = d[k] as? NSNumber { return n.doubleValue }
    if let s = d[k] as? String { return Double(s) }
    return nil
}

private func jb(_ d: [String: Any], _ k: String) -> Bool {
    if let b = d[k] as? Bool { return b }
    if let n = d[k] as? NSNumber { return n.boolValue }
    return false
}

/// 本机另一个端口（插件服务不在中台上）：没有 token，只读。
private func getJSON(_ url: String) async -> [String: Any]? {
    guard let u = URL(string: url) else { return nil }
    var req = URLRequest(url: u)
    req.timeoutInterval = 8
    guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

// MARK: - 骨架

@MainActor
class PluginPage: NSView, CardFitHost {
    let api = HubAPI(cfg: .load())

    /// 浏览器兜底地址（相对中台）。顶栏「浏览器」用的就是它。
    var webPath: String { "/" }

    /// 这一页按顺序铺哪些卡（id 与网页版 `data-card` 一一对应）。
    /// 非空就由基类统一「拉数据 → 逐张 makeCard」，页面自己不拼卡片 ——
    /// 同一张卡在工作台和插件页长的是同一个东西，不会一边有三张、另一边三十张。
    var cardIDs: [String] { [] }

    private let scroll = NSScrollView()
    private let doc = FlippedView()
    /// 卡片网格：跟工作台同一套（6 列 × N 行，跨列跨行）。插件页原本是一列 VStack，
    /// 卡片高度全由内容撑，用户没法调 —— 这一版按「这一页也有版面」来处理（2026-12-03）。
    private let grid = CardGrid()
    private var ids: [String] = []
    private var geoms: [String: CardGeom] = [:]
    private var seq = 0
    private var dragging = false
    private(set) var adjusting = false
    private let spin = NSProgressIndicator()
    private let note = tx("", size: 11.5, color: T.text3)

    /// 这一页的身份，用来存布局。用类名：改标题不会把用户调好的尺寸弄丢。
    var pageKey: String { String(describing: type(of: self)) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 不铺底色：壁纸在主窗最底下，这一页要让它透出来（跟网页版的层次一致）。
        // 滚动区、网格也都是透明的，只有卡片是白的。
        layer?.backgroundColor = NSColor.clear.cgColor

        doc.translatesAutoresizingMaskIntoConstraints = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(grid)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false

        spin.style = .spinning
        spin.controlSize = .small
        spin.isDisplayedWhenStopped = false
        spin.translatesAutoresizingMaskIntoConstraints = false
        note.translatesAutoresizingMaskIntoConstraints = false

        for v in [scroll, note, spin] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            note.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            note.trailingAnchor.constraint(lessThanOrEqualTo: spin.leadingAnchor, constant: -8),

            spin.centerYAnchor.constraint(equalTo: note.centerYAnchor),
            spin.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),

            scroll.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            // 网格四边钉在 doc 上（18 左右、16/26 上下留白，跟工作台一个数）：
            // doc 的高度就由「网格算出来的内容高度」决定，滚动区自己就对了。
            grid.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 18),
            grid.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -18),
            grid.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -26),
        ])
        geoms = PluginLayout.load(pageKey)
        // 「进程榜 ↗」这类卡内跳转：只有本页真有那张卡才动（同一张卡在工作台和
        // 插件页都长一样，通知是全局的，别的页面不该跟着滚）
        NotificationCenter.default.addObserver(
            self, selector: #selector(onJumpCard(_:)),
            name: .moshanJumpCard, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 滚到某张卡。卡片可能还在建（`reload` 是异步的），所以落到下一轮 runloop
    /// 再量位置；量不到就再来一次，最多几次。
    @objc private func onJumpCard(_ n: Notification) {
        guard let id = n.object as? String, ids.contains(id) else { return }
        jump(to: id, tries: 6)
    }

    private func jump(to id: String, tries: Int) {
        guard let box = grid.boxes[id] else {
            guard tries > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.jump(to: id, tries: tries - 1)
            }
            return
        }
        let r = box.convert(box.bounds, to: doc)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, r.minY - 14)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func reload() {
        guard !cardIDs.isEmpty else { return }
        busy(true)
        setNote("读取中…")
        guard let hub = InHubWeb.shared.host?.hub else {
            busy(false)
            setNote("拿不到数据源（主窗还没建好）")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if hub.overviewRaw.isEmpty {
                await hub.refresh()
                // `refresh()` 撞上主窗启动那一轮时是「排队后立刻返回」——
                // overview 还在路上。这里等它落地再画，否则这一页会先画成
                // 一排 0（用户看到的就是「卡片又丢了」）。
                var waited = 0.0
                while hub.overviewRaw.isEmpty && waited < 10 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    waited += 0.25
                }
            }
            await hub.loadExtras()
            self.clear()
            for id in self.cardIDs { self.add(makeCard(id: id, hub: hub), id: id) }
            self.setNote(self.summary(hub))
            self.busy(false)
        }
    }

    /// 顶上那一行小字（「上次巡检 …」「今天 … token」这种）。子类自己给。
    func summary(_ hub: Hub) -> String { "" }

    func setNote(_ s: String) { note.stringValue = s }

    func busy(_ on: Bool) {
        if on { spin.startAnimation(nil) } else { spin.stopAnimation(nil) }
    }

    func clear() {
        for id in ids { grid.drop(id) }
        ids.removeAll()
        labels.removeAll()
        seq = 0
        didAutoSize = false
        queueRailUpdate()
        // 尺寸（geoms）故意不清：同一页的卡片 id 是固定的，刷新一次不该把
        // 用户拖好的大小打回默认。自动编号的临时卡（设备分组）对不上就算了。
    }

    /// 右栏要列「这一页有哪些卡」：卡片是**异步铺进来**的（reload 走网络），
    /// 所以铺的过程中要通知一次外层，否则右栏会停在「0 张」。
    /// 用一次异步合并：一页十几张卡进来只重建右栏一次，不会连着闪十几下。
    var onCardsChanged: (() -> Void)?
    private var railQueued = false
    private func queueRailUpdate() {
        guard !railQueued else { return }
        railQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.railQueued = false
            self.onCardsChanged?()
        }
    }

    /// 往这一页加一张卡。`id` 是布局的键：固定卡传 `cardIDs` 里的那个 id，
    /// 动态卡不传就按顺序编号。
    func add(_ v: NSView, id: String? = nil) {
        let key = id ?? "auto\(seq)"
        seq += 1
        guard !ids.contains(key) else { return }
        ids.append(key)
        // 右栏要列「这一页有哪些卡」：固定卡查目录，动态卡（设备分组这种）
        // 名字只有 `card(title:)` 知道，借 toolTip 带出来。
        labels[key] = (v.toolTip?.isEmpty == false ? v.toolTip : nil) ?? CardCatalog.title(key)
        let box = CardBox(card: v)
        wire(box, key)
        grid.adopt(box, id: key)
        layoutGrid(animated: false)
        queueRailUpdate()
    }

    private var labels: [String: String] = [:]

    /// 右栏用：这一页的卡（顺序就是版面顺序）+ 每张叫什么
    var cardKeys: [String] { ids }
    func label(_ id: String) -> String {
        let t = labels[id] ?? ""
        if !t.isEmpty { return t }
        let c = CardCatalog.title(id)
        return c.isEmpty ? "卡片" : c
    }

    /// 这一页的几何：没存过 = 整行宽 + 这张卡在工作台上的默认行数。
    private func geomOf(_ id: String) -> CardGeom {
        PluginLayout.geom(id, geoms)
    }

    private func rowsOf(_ id: String) -> Int {
        let h = geomOf(id).h
        return h > 0 ? min(CardGridSpec.maxRows, h) : CardRows.default(id)
    }

    private func rowsMap() -> [String: Int] {
        var out: [String: Int] = [:]
        for id in ids { out[id] = rowsOf(id) }
        return out
    }

    private func layoutGrid(animated: Bool) {
        var geomsOut: [String: CardGeom] = [:]
        for id in ids { geomsOut[id] = geomOf(id) }
        grid.apply(ids: ids, geoms: geomsOut, rows: rowsMap(), animated: animated)
        grid.setEditing(adjusting)
    }

    /// 拖拽接线：跟 `BoardArea.makeBox` 同一套手感 —— 整格跳、别人让位、松手落盘。
    private func wire(_ box: CardBox, _ id: String) {
        box.onResizeBegan = { [weak self] _ in
            self?.dragging = true
            self?.grid.setGuides(true)
        }
        box.onSnap = { [weak self] w, h in
            guard let self else { return NSSize(width: w, height: h) }
            let s = self.grid.snap(pxW: w, pxH: h)
            return self.grid.size(w: s.w, rows: s.rows)
        }
        box.onResizeMove = { [weak self] w, h in
            guard let self else { return }
            let s = self.grid.snap(pxW: w, pxH: h)
            self.grid.previewResize(id: id, w: s.w, rows: s.rows)
        }
        box.onResizeEnd = { [weak self] w, h in
            guard let self else { return }
            self.dragging = false
            self.grid.setGuides(false)
            let s = self.grid.snap(pxW: w, pxH: h)
            self.geoms[id] = CardGeom(w: s.w, h: s.rows)
            // 这是用户亲手定的尺寸：之后内容变少也不许自动缩回去
            self.manual.insert(id)
            PluginLayout.save(self.pageKey, self.geoms)
            self.layoutGrid(animated: true)
        }
        box.setAdjusting(adjusting)
    }

    /// 进/出调整模式：方格纸淡进来、八向把手浮出来（工作台那颗「卡片大小」同一套）。
    func toggleAdjust() {        if !adjusting { noteBeforeAdjust = note.stringValue }
        adjusting.toggle()
        for box in grid.boxes.values { box.setAdjusting(adjusting) }
        grid.setEditing(adjusting)
        if adjusting {
            for box in grid.boxes.values { box.flashHandles() }
            setNote("调整模式：拖四边改一边、拖四角同时改；松手落到整格，尺寸会记住")
        } else {
            setNote(noteBeforeAdjust)
        }
    }

    /// 进调整模式前那句摘要先存着，退出时还回去
    private var noteBeforeAdjust = ""
    var isAdjusting: Bool { adjusting }

    // MARK: - 默认高度

    /// 默认高度一律走 `CardRows.default(id)`（跟工作台同一张表）。
    ///
    /// 2026-12-04 之前这里是「布局完成时 `fittingSize` 量一次」。量不准：
    /// 插件页的卡是 `cardShell` 拼的（正文有 `bottom <= bottom-13` 的下限），
    /// 量出来永远贴着最小高度 —— 巡检日志只剩 3 行、进程消耗只剩表头、
    /// 计费账号只剩一个标题，全是这一处造成的。固定档位虽然不完美（个别卡
    /// 底下会多一格空白），但**不会把正文切掉**，这是更要紧的一条。
    private var didAutoSize = false

    override func layout() {
        super.layout()
        guard !didAutoSize, !ids.isEmpty, grid.bounds.width > 200 else { return }
        didAutoSize = true
        var changed = false
        for id in ids where geoms[id] == nil {
            geoms[id] = CardGeom(w: CardGridSpec.cols, h: CardRows.default(id))
            changed = true
        }
        if changed { layoutGrid(animated: false) }
    }

    /// 自测：拿第一张卡，好让外部走一遍真实的拖拽路径
    func selfTestFirstBox() -> (String, CardBox)? {
        guard let id = ids.first, let box = grid.boxes[id] else { return nil }
        return (id, box)
    }

    /// 自测：把一张卡拖成 3 列 4 行（吸附 → 让位 → 落盘，跟手拖同一条路）
    func selfTestResize(id: String, box: CardBox, w: Int, rows: Int) {
        let sz = grid.size(w: w, rows: rows)
        box.selfTestResize(to: sz.width, sz.height)
        box.selfTestResizeEnd()
    }

    private func naturalRows(_ box: CardBox, _ id: String) -> Int {        let w = grid.size(w: CardGridSpec.cols, rows: 1).width
        let old = box.frame
        // 临时撑到整行宽量一次 —— box 是 frame 驱动的（不参与 Auto Layout），
        // 改它的 frame 不会跟网格的约束打架。
        box.frame = NSRect(x: old.minX, y: old.minY, width: w, height: 400)
        box.layoutSubtreeIfNeeded()
        let h = (box.subviews.first ?? box).fittingSize.height
        box.frame = old
        guard h > 24 else { return CardRows.default(id) }
        let rows = Int(ceil((h + T.gap) / (CardGridSpec.rowH + T.gap)))
        return max(CardH.floor, min(CardGridSpec.maxRows, rows))
    }

    /// 卡里换了档、内容变高了：把这张卡的行数撑上去。
    /// 只往上长、不往下缩 —— 用户拖过的高度不该被一次换档打回去。
    ///
    /// 用户**没**拖过的卡（默认尺寸、自动量的）反过来：内容少了就该矮下来。
    /// 母任务那张六个视角里，甘特 10 行、排行 9 行，`build` 出来的高度差一倍，
    /// 一律只长不缩的话，从甘特切到排行底下就是一整块白 —— 网页版没这个白。
    func ensureFit(_ card: NSView) {
        guard let id = ids.first(where: { grid.boxes[$0]?.subviews.first === card }),
              let box = grid.boxes[id], box.frame.width > 100 else { return }
        // 量出来的高度只当**下限之上**的参考：`fittingSize` 对 cardShell 拼的卡
        // 永远贴着最小值（正文有 bottom <= bottom-13），照它设高就会把正文切掉。
        // 所以先抬到行数表的档位，量出来更高才继续加。
        let need = max(CardRows.default(id), naturalRows(box, id))
        let cur = rowsOf(id)
        if manual.contains(id) {
            guard need > cur else { return }   // 手拖过的：只长不缩
        } else {
            guard need != cur else { return }  // 自动的：跟着内容走，长了缩了都跟
        }
        // 宽度保留（用户只改高度的卡别被拉成整行）
        geoms[id] = CardGeom(w: geomOf(id).w, h: need)
        PluginLayout.save(pageKey, geoms)
        layoutGrid(animated: true)
    }

    /// 用户亲手拖过尺寸的卡。有这一条才守「只长不缩」——
    /// 否则换个视角回来，用户调好的高度会被自动量打回去。
    private var manual: Set<String> {
        get {
            Set(UserDefaults.standard.stringArray(forKey: "moshan.pluginManual.\(pageKey)") ?? [])
        }
        set { UserDefaults.standard.set(Array(newValue), forKey: "moshan.pluginManual.\(pageKey)") }
    }

    /// 一张卡：标题 + 若干行，白底圆角描边。
    func card(_ title: String, _ rows: [NSView], pad: CGFloat = 14) -> NSView {
        let head = tx(title, size: 11.5, weight: .semibold, color: T.text2)
        let inner = VStackFill([head] + rows, spacing: 9)
        let box = PanelView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.toolTip = title   // 右栏拿它当卡片名（见 `add`）
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: box.topAnchor, constant: pad),
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: pad),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -pad),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -pad),
        ])
        return box
    }

    /// 一个大数字 + 下面一行小字（卡片顶上那排）。
    func kpi(_ label: String, _ value: String, tone: NSColor = T.text, hint: String = "") -> NSView {
        var rows: [NSView] = [tx(value, size: 19, weight: .semibold, color: tone),
                              tx(label, size: 10.5, color: T.text3)]
        if !hint.isEmpty { rows.append(tx(hint, size: 10, color: T.text3)) }
        return vstack(rows, spacing: 1)
    }

    /// 一排等宽的 KPI
    func kpiRow(_ items: [NSView]) -> NSView {
        let s = NSStackView(views: items)
        s.orientation = .horizontal
        s.spacing = 18
        s.alignment = .top
        s.distribution = .fillEqually
        return s
    }

    /// 细进度条（磁盘 / 内存百分比）
    func meter(_ pct: Double, _ tone: NSColor) -> NSView {
        let track = NSView()
        track.wantsLayer = true
        track.layer?.backgroundColor = T.lineSoft.cgColor
        track.layer?.cornerRadius = 3
        track.translatesAutoresizingMaskIntoConstraints = false
        track.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.backgroundColor = tone.cgColor
        fill.layer?.cornerRadius = 3
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        let k = max(0.002, min(1, pct / 100))
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: k),
        ])
        return track
    }

    /// 一行「名字 …… 右侧小字」，左边可带状态点。
    func line(_ name: String, right: String = "", dot: Bool? = nil, tone: NSColor? = nil) -> NSView {
        var left: [NSView] = []
        if let dot {
            let d = DotView(on: dot)
            d.translatesAutoresizingMaskIntoConstraints = false
            d.widthAnchor.constraint(equalToConstant: 7).isActive = true
            d.heightAnchor.constraint(equalToConstant: 7).isActive = true
            left.append(d)
        }
        left.append(tx(name, size: 12, color: tone ?? T.text))
        let r = tx(right, size: 11, color: T.text3)
        let row = hstack(left + [spacer(), r], spacing: 7)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
        return row
    }

    /// 空/错误时的一句话，别让整页空白
    func emptyNote(_ s: String, tone: NSColor = T.text3) -> NSView {
        let l = tx(s, size: 12, color: tone, lines: 0)
        l.alignment = .left
        return l
    }

    /// 自测用：把这一页滚到某个位置（截图能看到下半部分的卡）
    func selfTestScroll(to y: CGFloat) {
        // 只给确切位置用。想滚到底就自己算 —— 这里量不到可靠的内容高度
        // （documentView 的 frame 在这一刻还是旧的），试图 clamp 会直接滚回顶部。
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        needsLayout = true
    }
}

// MARK: - 巡检

/// 巡检页 = 网页版 `?v=ops` 那一套卡，一张不少。
///
/// 之前这里只画了「这台机器 / 服务网格 / 巡检项」三张，用户一看就知道
/// 「很多卡片丢了」—— 网页版这一页有 12 张。现在按 `PAGES.ops` 的顺序铺，
/// 卡本身复用 `makeCard`，跟工作台是同一份实现。
@MainActor
final class InspectPage: PluginPage {
    override var webPath: String { "/dash?v=ops" }

    /// 网页内嵌是现在的主路径，右栏还得靠这份清单列「这一页的卡」。
    static let pageIDs = ["ops", "svcgrid", "hwkpi", "mspec", "diskbrowse", "inspLog",
                          "sysmap", "fdocs", "storm", "hwproc", "hwmemday", "pocketwork",
                          "lifecyc"]

    override var cardIDs: [String] { Self.pageIDs }

    override func summary(_ hub: Hub) -> String {
        let r = (hub.inspectRaw["repair"] as? [String: Any])?["result"] as? [String: Any] ?? [:]
        let at = r["at"] as? String ?? "—"
        let pass = (r["checks_passed"] as? NSNumber)?.intValue ?? 0
        let total = (r["checks_total"] as? NSNumber)?.intValue ?? 0
        let up = (r["services_up"] as? NSNumber)?.intValue ?? 0
        let stot = (r["services_total"] as? NSNumber)?.intValue ?? 0
        guard total > 0 else { return "还没跑过巡检" }
        return "上次巡检 \(at) · 通过 \(pass)/\(total) · 服务 \(up)/\(stot)"
    }
}

// MARK: - Agent 监控

/// Agent 监控页 = 网页版 `?v=host` 那一套（18 张）。
@MainActor
final class HostworkPage: PluginPage {
    override var webPath: String { "/dash?v=host" }

    static let pageIDs = ["hostwork", "wbtasks", "hwtask", "hwtok", "hwbill", "hwptok", "hwpsec", "hwagent",
                          "hwprm", "hwphr", "hwlink", "hwcal", "hwhod", "hwscreen", "hwtime",
                          "hwhour", "hwstrat", "hwindex"]

    override var cardIDs: [String] { Self.pageIDs }

    override func summary(_ hub: Hub) -> String {
        let rows = hub.workstatRaw["rows"] as? [[String: Any]] ?? []
        guard let last = rows.last else { return "没读到 agent 账本" }
        let d = last["d"] as? String ?? ""
        let tok = (last["tok"] as? NSNumber)?.doubleValue ?? 0
        let reqs = (last["reqs"] as? NSNumber)?.intValue ?? 0
        let tokText = tok >= 1_000_000 ? String(format: "%.2fM", tok / 1_000_000)
            : (tok >= 10_000 ? String(format: "%.1fk", tok / 1000) : String(format: "%.0f", tok))
        return "今天（\(d)）· \(tokText) token · \(reqs) 次请求"
    }
}


/// 近 N 天柱状图。自己画，不引图表库。
final class BarChart: NSView {
    var values: [(String, Double)] = []
    private let tone = T.pri

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 96)
    }

    override func draw(_ dirtyRect: NSRect) {
        let maxV = max(values.map { $0.1 }.max() ?? 0, 1)
        let n = max(values.count, 1)
        let gap: CGFloat = 8
        let w = max(4, (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n))
        let base = bounds.height - 14

        for (i, it) in values.enumerated() {
            let h = CGFloat(it.1 / maxV) * (base - 8)
            let x = CGFloat(i) * (w + gap)
            let r = NSRect(x: x, y: base - max(h, 2), width: w, height: max(h, 2))
            let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            tone.withAlphaComponent(it.1 > 0 ? 0.85 : 0.18).setFill()
            p.fill()

            let attr: [NSAttributedString.Key: Any] = [
                .font: T.font(9), .foregroundColor: T.text3,
            ]
            NSAttributedString(string: it.0, attributes: attr)
                .draw(at: NSPoint(x: x, y: base + 1))
        }
    }
}

// MARK: - 智能设备

@MainActor
final class DevicesPage: PluginPage {
    override var webPath: String { "" }   // 8778 是独立服务，浏览器直接开它
    private let base = "http://127.0.0.1:8778"

    override func reload() {
        busy(true)
        setNote("读取设备台账…")
        Task { [weak self] in
            guard let self else { return }
            let st = await getJSON(self.base + "/api/state")
            self.render(st)
            self.busy(false)
        }
    }

    private func render(_ st: [String: Any]?) {
        clear()
        guard let st, !st.isEmpty else {
            setNote("设备服务没在跑（127.0.0.1:8778）")
            add(card("智能设备", [
                emptyNote("读不到台账。先确认 8778 那个插件服务在跑；"
                          + "它不归中台管，顶栏「浏览器」可以试直接打开。", tone: T.bad),
            ]))
            return
        }

        let stats = jd(st["stats"])
        let total = Int(jn(stats, "total") ?? 0)
        let online = Int(jn(stats, "online") ?? 0)
        let on = Int(jn(stats, "on") ?? 0)
        let pending = Int(jn(stats, "pending") ?? 0)
        let at = js(st, "at")
        setNote("台账 \(total) 台 · 在线 \(online) · 开着 \(on) · \(at)")


        // 分组：一个分类一张卡。全列出来（15 类 29 台），滚动区本来就是干这个的
        let groups = ja(st["groups"])
        for g in groups {
            let cat = js(g, "cat", "未分类")
            let items = ja(g["items"])
            guard !items.isEmpty else { continue }
            var rows: [NSView] = []
            for d in items.prefix(14) {
                let name = js(d, "name", "未命名")
                // 右边：房间 + 状态。房间名优先，place 只在没房间时补位 ——
                // 两段都塞进去会把名字挤没（一列 268 宽放不下）
                let room = js(d, "room", js(d, "place"))
                var bits: [String] = []
                if jb(d, "power") { bits.append("开着") }
                if jb(d, "online") { bits.append("在线") }
                if jb(d, "readonly") { bits.append("只读") }
                if let b = jn(d, "battery") { bits.append("\(Int(b))%") }
                let right = ([room] + bits).filter { !$0.isEmpty }.joined(separator: " · ")
                rows.append(line(name, right: right))
            }
            if items.count > 14 {
                rows.append(tx("还有 \(items.count - 14) 台", size: 10.5, color: T.text3))
            }
            add(card("\(cat)（\(items.count)）", rows))
        }

        // 网格是从下往上铺的（`CardGrid` 第一个加进去的落在最底下），所以
        // 「顶部」= 最后加。先放最近动作，再放台账 —— 进来先看台账，
        // 第二张就是刚发生了什么，跟网页版那两块面板同一顺序。
        let recent2 = ja(st["recent"]).prefix(6)
        if !recent2.isEmpty {
            var rows: [NSView] = []
            for r in recent2 {
                // at 是 ISO 串（2026-12-01T05:00:16）：只留「12-01 05:00」，
                // 光截 HH:mm 会看不出是哪天的动作
                let t = js(r, "at").replacingOccurrences(of: "T", with: " ")
                let right = t.count >= 16 ? String(t.dropFirst(5).prefix(11)) : t
                rows.append(line("\(js(r, "name", "—")) · \(js(r, "action", ""))", right: right))
            }
            add(card("最近动作", rows))
        }

        // 设备空间：网页版最上面那块「空间 + 拓扑」的浓缩版 —— 按房间数设备，
        // 一眼看出「客厅 8 台、书房 6 台」。类别卡再往下摊。
        var byRoom: [String: Int] = [:]
        var byCat: [String: Int] = [:]
        for g in ja(st["groups"]) {
            let cat = js(g, "cat", "未分类")
            for d in ja(g["items"]) {
                let room = js(d, "room", js(d, "place", "没写房间"))
                byRoom[room.isEmpty ? "没写房间" : room, default: 0] += 1
                byCat[cat, default: 0] += 1
            }
        }
        if !byRoom.isEmpty {
            var rows: [NSView] = [
                kpiRow([
                    kpi("设备", "\(total)"),
                    kpi("房间", "\(byRoom.count)"),
                    kpi("类别", "\(byCat.count)"),
                    kpi("在线", "\(online)", tone: online > 0 ? T.ok : T.text3),
                ])
            ]
            let maxN = Double(byRoom.values.max() ?? 1)
            for (room, n) in byRoom.sorted(by: { $0.value > $1.value }).prefix(6) {
                rows.append(mBarRow(room, Double(n), maxN, right: "\(n) 台"))
            }
            if byRoom.count > 6 {
                rows.append(tx("还有 \(byRoom.count - 6) 个房间没列", size: 10, color: T.text3))
            }
            add(card("设备空间", rows))
        }

        add(card("台账", [
            kpiRow([
                kpi("总数", "\(total)"),
                kpi("在线", "\(online)", tone: online > 0 ? T.ok : T.text3),
                kpi("开着", "\(on)"),
                kpi("待接入", "\(pending)", tone: pending > 0 ? T.warn : T.text3),
            ]),
        ]))

    }
}
