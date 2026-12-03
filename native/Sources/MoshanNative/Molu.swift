import AppKit
import UniformTypeIdentifiers

// 墨录 · 原生窗口（记账 + 笔记）
//
// 为什么不再是网页：整条链路（口袋 / 中台 / 墨录数据层）都已经在 Rust 里了，
// 前端再套一层 WKWebView 只会多一份要同步的 HTML。这个窗口直接走
// `127.0.0.1:<local_port>/molu/api/*`（`x-token` 鉴权，跟 HubAPI 同一口径），
// 排版用 AppKit，跟中台其它面板共享 Theme 的颜色与字体。
//
// 这一版有：记账（合计 / 记一笔 / 列表 / 删除）、笔记（分类筛选 / 列表 / 打开 /
// 追加内容块 / 改标题与分类 / 新建 / 删除）。没有：附件上传、AI 整理
// （接口都在 `/molu/api/*` 里，界面下一轮接）。

// MARK: - 模型

struct MoluLedger: Decodable {
    let id: String
    let name: String
    let color: String?
    let monthOut: Double?
    let n: Int?
    enum CodingKeys: String, CodingKey {
        case id, name, color, n
        case monthOut = "month_out"
    }
}

struct MoluSummary: Decodable {
    let month: String
    let out: Double
    let incoming: Double
    let net: Double
    let todayOut: Double
    let nMonth: Int
    let draft: Int
    let nAll: Int
    enum CodingKeys: String, CodingKey {
        case month, out, net, draft
        case incoming = "in"
        case todayOut = "today_out"
        case nMonth = "n_month"
        case nAll = "n_all"
    }
}

struct MoluEntry: Decodable {
    let id: String
    let date: String
    let vendor: String
    let amount: Double
    let dir: String
    let ledger: String
    let status: String
    /// 草稿账里可能挂着图片：列表上点一下能接着整理
    let images: [String]?
    let note: String?
}

struct MoluCat: Decodable {
    let id: String
    let name: String
    let n: Int?
}

struct MoluNoteBrief: Decodable {
    let id: String
    let title: String
    let cat: String
    let excerpt: String
    let nBlocks: Int?
    let nFiles: Int?
    enum CodingKeys: String, CodingKey {
        case id, title, cat, excerpt
        case nBlocks = "n_blocks"
        case nFiles = "n_files"
    }
}

struct MoluBlock: Decodable {
    let id: String
    let type: String
    let body: String
}

struct MoluNote: Decodable {
    let id: String
    let title: String
    let cat: String
    let blocks: [MoluBlock]
}

struct MoluItems<T: Decodable>: Decodable { let items: [T] }
struct MoluItem<T: Decodable>: Decodable { let item: T }

/// 一次「图 → 账」的中间态：图片已经存进一条草稿账（`entryID`），字段是识别出来的。
/// 用户在表单里改完按回车才真正入账 —— 识别永远不直接落库，账错一笔比没记更麻烦。
struct MoluDraft {
    let entryID: String
    var amount: Double
    var vendor: String
    var ledger: String
    var ledgerName: String
    var date: String
    var dir: String
    var tags: [String]
    var note: String
    /// 这条草稿挂着的图（相对路径，取图走 /molu/api/file）
    var images: [String]
    var reason: String
    /// 4B 有没有认出字段。false 时只是「图存好了」，金额商家要手填。
    var parsed: Bool

    var imageCount: Int { images.count }
}

private struct MoluParseResp: Decodable {
    let ok: Bool
    let err: String?
    let reason: String?
    let ms: Int?
    let item: Item?

    struct Item: Decodable {
        let amount: Double
        let dir: String
        let vendor: String
        let date: String
        let ledger: String
        let tags: [String]
        let note: String
        let ledgerName: String?
        enum CodingKeys: String, CodingKey {
            case amount, dir, vendor, date, ledger, tags, note
            case ledgerName = "ledger_name"
        }
    }
}

extension HubAPI {
    func postDecoding<T: Decodable>(_ path: String, json: Any, as type: T.Type) async throws -> T {
        let body = try await post(path, json: json)
        do { return try JSONDecoder().decode(T.self, from: body) }
        catch { throw HubAPI.Failure.decode("\(path): \(error)") }
    }
}

// MARK: - 数据源

@MainActor
final class MoluModel {
    let api = HubAPI(cfg: .load())

    private(set) var ledgers: [MoluLedger] = []
    private(set) var summary: MoluSummary?
    private(set) var entries: [MoluEntry] = []
    private(set) var cats: [MoluCat] = []
    private(set) var notes: [MoluNoteBrief] = []
    private(set) var note: MoluNote?

    var month: String = MoluModel.thisMonth()
    var ledgerFilter: String = ""
    var catFilter: String = ""

    var onChange: (() -> Void)?
    var errorText: String?

    /// 识别出来的待入账草稿（nil = 表单是干净的手记）
    private(set) var draft: MoluDraft?
    /// 图片这条链路走到哪一步了（给 UI 显示「认字中…」这类状态）
    private(set) var busy: String?
    /// 最近一次识别出的原文，出错时能让用户看见「到底认成了什么」
    private(set) var ocrPreview: String = ""

    /// 订单列表截图那一摊（多图多单）。跟单张草稿是两条独立的链路：
    /// 一条订单截图里可能有四笔，硬塞进「一条草稿账」只会记错。
    lazy var orders = MoluOrderStore(api: api)

    static func thisMonth() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f.string(from: Date())
    }

    static func today() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// 新建条目的默认标题：`2026-12-02-周三-21:05`。
    /// 不用 `EEE` 交给 locale —— 中文环境下它可能给「周三」也可能给「星期三」，
    /// 自己拼死，格式才是稳的。
    static func stamp() -> String {
        let now = Date()
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = Calendar.current.component(.weekday, from: now)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let t = DateFormatter()
        t.dateFormat = "HH:mm"
        let name = names.indices.contains(wd - 1) ? names[wd - 1] : ""
        return "\(f.string(from: now))-\(name)-\(t.string(from: now))"
    }

    func ledgerName(_ id: String) -> String {
        ledgers.first { $0.id == id }?.name ?? (id.isEmpty ? "待定" : id)
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String], as: T.Type) async throws -> T {
        let body = try await api.data("/molu/api/" + path, query: query)
        do { return try JSONDecoder().decode(T.self, from: body) }
        catch { throw HubAPI.Failure.decode("\(path): \(error)") }
    }

    /// 首屏一次拿全（跟网页版 bootstrap 同一个理由：少几个来回）
    func loadAll() async {
        struct Boot: Decodable {
            let summary: MoluSummary
            let ledgers: [MoluLedger]
            let cats: [MoluCat]
        }
        do {
            let boot: Boot = try await get("bootstrap", ["month": month], as: Boot.self)
            summary = boot.summary
            ledgers = boot.ledgers
            if !ledgerFilter.isEmpty && !ledgers.contains(where: { $0.id == ledgerFilter }) {
                ledgerFilter = ""
            }
            cats = boot.cats
            let list: MoluItems<MoluEntry> = try await get(
                "money/entries", ["month": month, "ledger": ledgerFilter], as: MoluItems<MoluEntry>.self)
            entries = list.items
            let ns: MoluItems<MoluNoteBrief> = try await get(
                "notes/entries", ["cat": catFilter], as: MoluItems<MoluNoteBrief>.self)
            notes = ns.items
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    func reloadEntries() async {
        do {
            let list: MoluItems<MoluEntry> = try await get(
                "money/entries", ["month": month, "ledger": ledgerFilter], as: MoluItems<MoluEntry>.self)
            entries = list.items
            summary = try await get("money/summary", ["month": month], as: MoluSummary.self)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    func addEntry(amount: Double, vendor: String, ledger: String) async {
        do {
            try await api.post("/molu/api/money/entry", json: [
                "amount": amount, "dir": "out", "vendor": vendor,
                "ledger": ledger, "date": Self.today(),
            ])
            await reloadEntries()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    // MARK: 图 → 账（macOS 认字 + 本地 4B 归类）

    private func finish(_ err: String? = nil) {
        busy = nil
        if let err { errorText = err }
        onChange?()
    }

    /// 一条龙：存图 → macOS Vision 认字 → 4B 抽字段+归账本 → 填进表单等人确认。
    ///
    /// 任何一步失败都不丢图：草稿账已经建好了（`status=draft`，算进「待整理」），
    /// 用户手填金额照样能入账。识别是省事，不是前置条件。
    func addByImage(_ data: Data, name: String, mime: String = "image/png") async {
        busy = "存图…"
        onChange?()

        var eid = ""
        var paths: [String] = []
        do {
            let body = try await api.upload(
                "/molu/api/money/upload", fileName: name, mime: mime, data: data)
            guard let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let id = obj["entry"] as? String, !id.isEmpty
            else { return finish("存图失败：返回里没有条目 id") }
            eid = id
            paths = ((obj["files"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String }
            // 草稿账一建出来就让它露头：用户能立刻看见「待整理 +1」和图已经进来了，
            // 后面认字、归类慢一点也不会以为没反应。
            await reloadEntries()
        } catch {
            return finish("存图失败：\(error.localizedDescription)")
        }

        busy = "认字…"
        onChange?()
        var text = ""
        var ocrErr: String?
        for p in paths.prefix(3) {
            do {
                let img = try await api.data("/molu/api/file", query: ["p": p])
                let t = try await MoluOCR.text(from: img)
                if !t.isEmpty { text += (text.isEmpty ? "" : "\n") + t }
            } catch {
                ocrErr = error.localizedDescription
            }
        }
        ocrPreview = String(text.prefix(800))

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft = MoluDraft(
                entryID: eid, amount: 0, vendor: "", ledger: "pending", ledgerName: "待定",
                date: Self.today(), dir: "out", tags: [], note: "",
                images: paths, reason: "", parsed: false)
            return finish(ocrErr ?? "图存好了，但没认出字 —— 手填金额就能入账。")
        }

        busy = "归类中…"
        onChange?()
        do {
            let body = try await api.post(
                "/molu/api/ai/receipt/text", json: ["text": text], timeout: 180)
            let r = try JSONDecoder().decode(MoluParseResp.self, from: body)
            guard r.ok, let it = r.item else {
                draft = MoluDraft(
                    entryID: eid, amount: 0, vendor: "", ledger: "pending", ledgerName: "待定",
                    date: Self.today(), dir: "out", tags: [], note: "",
                    images: paths, reason: "", parsed: false)
                return finish("图已存好，没认出金额：\(r.err ?? "未知原因")")
            }
            draft = MoluDraft(
                entryID: eid, amount: it.amount, vendor: it.vendor, ledger: it.ledger,
                ledgerName: it.ledgerName ?? ledgerName(it.ledger), date: it.date,
                dir: it.dir, tags: it.tags, note: it.note,
                images: paths, reason: r.reason ?? "", parsed: true)
            finish()
        } catch {
            draft = MoluDraft(
                entryID: eid, amount: 0, vendor: "", ledger: "pending", ledgerName: "待定",
                date: Self.today(), dir: "out", tags: [], note: "",
                images: paths, reason: "", parsed: false)
            finish("图已存好，模型没应答：\(error.localizedDescription)")
        }
    }

    /// 确认入账：把草稿账补成正式账（图片留在条目里，状态从 draft 变 booked）
    func commitDraft(amount: Double, vendor: String, ledger: String) async {
        guard let d = draft else { return }
        var json: [String: Any] = [
            "id": d.entryID, "amount": amount, "dir": d.dir, "vendor": vendor,
            "ledger": ledger, "date": d.date, "status": "booked", "source": "image",
        ]
        if !d.note.isEmpty { json["note"] = d.note }
        if !d.tags.isEmpty { json["tags"] = d.tags }
        do {
            try await api.post("/molu/api/money/entry", json: json)
            draft = nil
            errorText = nil
            ocrPreview = ""
            await reloadEntries()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    /// 放弃这次识别：草稿账留着（图还在），下次从「待整理」里能找回来
    func discardDraft() {
        draft = nil
        ocrPreview = ""
        errorText = nil
        onChange?()
    }

    /// 从列表里点回一条草稿账（认字失败 / 中途放弃留下的），接着整理。
    /// 金额和商家照原样带回来，用户补完按回车就入账。
    func resumeDraft(_ e: MoluEntry) {
        guard e.status == "draft" else { return }
        draft = MoluDraft(
            entryID: e.id, amount: e.amount, vendor: e.vendor, ledger: e.ledger,
            ledgerName: ledgerName(e.ledger), date: e.date, dir: e.dir,
            tags: [], note: e.note ?? "", images: e.images ?? [],
            reason: "", parsed: e.amount > 0)
        errorText = nil
        onChange?()
    }

    /// 取一张图（草稿预览用）。走同源 /molu/api/file，不依赖磁盘布局。
    func image(_ path: String) async -> NSImage? {
        guard !path.isEmpty,
              let data = try? await api.data("/molu/api/file", query: ["p": path])
        else { return nil }
        return NSImage(data: data)
    }

    func deleteEntry(_ id: String) async {
        do {
            try await api.post("/molu/api/money/entry/delete", json: ["id": id])
            await reloadEntries()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    // MARK: 笔记

    func loadNotes() async {
        do {
            let ns: MoluItems<MoluNoteBrief> = try await get(
                "notes/entries", ["cat": catFilter], as: MoluItems<MoluNoteBrief>.self)
            notes = ns.items
            cats = try await get("notes/cats", [:], as: MoluItems<MoluCat>.self).items
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    func openNote(_ id: String) async {
        do {
            note = try await get("notes/entry", ["id": id], as: MoluItem<MoluNote>.self).item
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    func newNote(title: String) async {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            note = try await api.postDecoding(
                "/molu/api/notes/entry",
                json: ["title": t.isEmpty ? Self.stamp() : t,
                       "cat": catFilter.isEmpty ? "inbox" : catFilter],
                as: MoluItem<MoluNote>.self).item
            await loadNotes()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    func appendBlock(_ body: String) async {
        guard let note, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try await api.post("/molu/api/notes/block",
                               json: ["entry": note.id, "type": "md", "body": body])
            await openNote(note.id)
            await loadNotes()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    func saveNote(title: String, cat: String) async {
        guard let note else { return }
        do {
            try await api.post("/molu/api/notes/entry",
                               json: ["id": note.id, "title": title, "cat": cat])
            await openNote(note.id)
            await loadNotes()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    func deleteNote() async {
        guard let note else { return }
        do {
            try await api.post("/molu/api/notes/entry/delete", json: ["id": note.id])
            self.note = nil
            await loadNotes()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    // MARK: 摘录

    /// 摘录先按「日程的一个分类」落地：同一套 notes 接口、同一个 `notes.json`，
    /// 只是 cat 钉死成 clip。理由跟日程一样 —— 现在要的是「能存能翻」，
    /// 剪藏规则（选中就存 / 整页再筛）还没定，先把管道通起来。
    static let clipCat = "clip"

    private(set) var clips: [MoluNoteBrief] = []
    private(set) var clip: MoluNote?

    func loadClips() async {
        do {
            let ns: MoluItems<MoluNoteBrief> = try await get(
                "notes/entries", ["cat": Self.clipCat], as: MoluItems<MoluNoteBrief>.self)
            clips = ns.items
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    func openClip(_ id: String) async {
        do {
            clip = try await get("notes/entry", ["id": id], as: MoluItem<MoluNote>.self).item
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        onChange?()
    }

    /// 新建一条空白摘录并选中。正文靠 `appendClip` 写 —— 摘录十有八九是
    /// 「先粘一段」，直接给一个能粘的框比让人填标题再填正文顺。
    func newClip() async {
        do {
            clip = try await api.postDecoding(
                "/molu/api/notes/entry",
                json: ["title": Self.stamp(), "cat": Self.clipCat],
                as: MoluItem<MoluNote>.self).item
            await loadClips()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    /// 追加一段正文。标题就是建条目那一刻的时间戳，正文不回头改标题 ——
    /// 想要好认的名字，在标题框里自己改（回车即存）。
    func appendClip(_ body: String) async {
        guard let clip else { return }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            try await api.post("/molu/api/notes/block",
                               json: ["entry": clip.id, "type": "md", "body": text])
            await openClip(clip.id)
            await loadClips()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    func renameClip(_ title: String) async {
        guard let clip else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != clip.title else { return }
        do {
            try await api.post("/molu/api/notes/entry",
                               json: ["id": clip.id, "title": t, "cat": Self.clipCat])
            await openClip(clip.id)
            await loadClips()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }

    func deleteClip() async {
        guard let clip else { return }
        do {
            try await api.post("/molu/api/notes/entry/delete", json: ["id": clip.id])
            self.clip = nil
            await loadClips()
        } catch {
            errorText = error.localizedDescription
            onChange?()
        }
    }
}

// MARK: - 小件

/// 自测开关：`MOSHAN_MOLU=dump` 启动时把模型/视图状态显示在顶栏小字上。
/// 排「列表有数据却看不见」这类只在真机上出现的问题时用，正常启动不显示。
/// 带闭包的按钮。注意 target/action 必须在 `init(frame:)` 里设死 ——
/// 用 NSButton 的便利构造器会被它自己再覆盖一次，点了没反应。
final class MoluButton: NSButton {
    var onClick: (() -> Void)?

    convenience init(_ title: String) {
        self.init(frame: .zero)
        self.title = title
        self.bezelStyle = .rounded
        self.font = T.font(12)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(fire)
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    @objc private func fire() { onClick?() }
}

/// 可点的整行（左栏那种）
final class MoluRow: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }

    /// 行里的 NSTextField 会先接到点击（它们自己不吃这个事件，也不往上转），
    /// 结果点文字没反应。整行当一块砖 —— 但**要把按钮放过去**，
    /// 否则行上的「×」永远点不到。命中自己就把子视图挡掉。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit is NSButton { return hit }
        return self
    }
}

private func moluLabel(_ text: String, _ size: CGFloat, _ color: NSColor,
                       _ weight: NSFont.Weight = .regular) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = T.font(size, weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    return l
}

private func moluMoney(_ v: Double) -> String {
    String(format: "¥%.2f", (v * 100).rounded() / 100)
}

/// 一列「行高固定、从上往下排」的列表。
///
/// **为什么不用 NSStackView**：把 NSStackView 当 NSScrollView 的文档视图、再让每行
/// `widthAnchor == 栈宽` 时，AppKit 会陷进反复布局 —— 实测一加行主线程就锁死，
/// 窗口画完第一帧之后再也不响应。行高本来就是固定的，自己算 frame 最稳。
final class MoluList: NSView {
    override var isFlipped: Bool { true }

    var gap: CGFloat = 4
    private var items: [(view: NSView, height: CGFloat)] = []

    var count: Int { items.count }
    func view(at i: Int) -> NSView? { i < items.count ? items[i].view : nil }

    func clear() {
        for it in items { it.view.removeFromSuperview() }
        items = []
        needsLayout = true
        superview?.needsLayout = true
    }

    func add(_ v: NSView, height: CGFloat) {
        v.translatesAutoresizingMaskIntoConstraints = true
        v.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        addSubview(v)
        items.append((v, height))
        needsLayout = true
        superview?.needsLayout = true
    }

    /// 内容总高（滚动条按它算）
    var contentHeight: CGFloat {
        var h: CGFloat = 0
        for (i, it) in items.enumerated() {
            h += it.height + (i == 0 ? 0 : gap)
        }
        return h
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for (i, it) in items.enumerated() {
            if i > 0 { y += gap }
            it.view.frame = NSRect(x: 0, y: y, width: bounds.width, height: it.height)
            y += it.height
        }
    }
}

/// 把 `MoluList` 包成可滚动区域：宽度跟着可视区走，高度跟内容走。
final class MoluListScroll: NSScrollView {
    let list = MoluList()

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = list
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func layout() {
        super.layout()
        let w = contentSize.width
        let h = max(list.contentHeight, contentSize.height)
        if list.frame.width != w || list.frame.height != h {
            list.frame = NSRect(x: 0, y: 0, width: w, height: h)
        }
    }
}

private func moluTextView(_ editable: Bool) -> NSTextView {
    // 初值 frame 不能是 .zero：NSTextView 靠自己的宽度换行，宽为 0 时整段文字
    // 会被排成一列竖着的单字。给个够用的初始宽高，之后靠 autoresizing 跟着 clipView。
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 420))
    tv.minSize = NSSize(width: 0, height: 0)
    tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                        height: CGFloat.greatestFiniteMagnitude)
    tv.isEditable = editable
    tv.isRichText = false
    tv.drawsBackground = false
    tv.font = T.font(13)
    tv.textColor = T.text
    tv.textContainerInset = NSSize(width: 4, height: 8)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.textContainer?.widthTracksTextView = true
    return tv
}

/// 文本滚动区：把 `NSTextView` 的宽度钉在可视宽度上。
/// 少这一步，正文会按初始 frame（520pt）排版 —— 长段落直接顶出右边界被裁掉，
/// 看着像「不会折行」，其实是排到框外面去了。
final class MoluTextScroll: NSScrollView {
    let textView: NSTextView

    init(textView: NSTextView) {
        self.textView = textView
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = textView
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func layout() {
        super.layout()
        let w = contentSize.width
        guard let tc = textView.textContainer else { return }
        let used = textView.layoutManager?.usedRect(for: tc).height ?? 0
        let h = max(used + textView.textContainerInset.height * 2 + 6, contentSize.height)
        if textView.frame.width != w || textView.frame.height != h {
            textView.frame = NSRect(x: 0, y: 0, width: w, height: h)
        }
    }
}

// MARK: - 窗口

@MainActor
final class MoluWindowController: NSWindowController {
    static let shared = MoluWindowController()

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        win.title = "墨录"
        win.minSize = NSSize(width: 860, height: 560)
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.contentView = MoluRootView()
        win.setFrameAutosaveName("moshan.molu.window")
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    /// `tab` 只有显式给了才切页 —— 从菜单栏再点一次「墨录」时，
    /// 应该留在用户自己选的那一页，而不是被摁回记账。
    func show(tab: Int? = nil) {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let tab { (window?.contentView as? MoluRootView)?.select(tab) }
    }

    /// 自测用（`MOSHAN_MOLU=img` + `MOSHAN_MOLU_IMG=/path`）：
    /// 真跑一遍「存图 → macOS 认字 → 4B 归类」，结果留在表单里等人看清。
    /// 这台机器没有辅助功能权限，合成点击进不来，整条链路只能这样验。
    func selfTestImage(path: String) {
        guard let root = window?.contentView as? MoluRootView else { return }
        root.runImage(path: path)
    }

    /// 自测：多张订单截图走整理台（MOSHAN_MOLU_ORDER 里用 , 分隔）
    func selfTestOrders(paths: [String]) {
        guard let root = window?.contentView as? MoluRootView else { return }
        root.runOrders(paths: paths)
    }

    /// 自测：摘录页打开第一条
    func selfTestFirstClip() {
        guard let root = window?.contentView as? MoluRootView else { return }
        root.selfTestOpenFirstClip()
    }

    /// 自测：新建一条摘录并粘正文
    func selfTestNewClip(_ text: String) {
        guard let root = window?.contentView as? MoluRootView else { return }
        root.selfTestNewClip(text)
    }

    /// 自测：新建一条笔记
    func selfTestNewNote() {
        guard let root = window?.contentView as? MoluRootView else { return }
        root.selfTestNewNote()
    }
}

// MARK: - 根视图

@MainActor
final class MoluRootView: NSView {

    private let model = MoluModel()
    private let seg = NSSegmentedControl(labels: ["日程", "记账", "摘录"], trackingMode: .selectOne,
                                        target: nil, action: nil)
    private let body = NSView()
    private let money = MoluMoneyView()
    private let notes = MoluNotesView()
    private let clip = MoluClipView()
    private let errLabel = moluLabel("", 11, T.bad)

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 1060, height: 720))
        wantsLayer = true
        layer?.backgroundColor = T.page.cgColor
        money.model = model
        notes.model = model
        clip.model = model
        build()
        model.onChange = { [weak self] in self?.render() }
        // 订单台自己的状态变化也要重画；入账完再刷一遍主列表
        model.orders.onChange = { [weak self] in self?.money.render() }
        model.orders.afterDone = { [weak self] in
            guard let self else { return }
            Task { await self.model.reloadEntries() }
        }
        // 不是订单列表（小票 / 转账截图）：退回收单张的那条老链路
        model.orders.onNotOrder = { [weak self] data, name, mime in
            guard let self else { return }
            await self.model.addByImage(data, name: name, mime: mime)
        }
        Task { await model.loadAll() }
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    private func build() {
        seg.selectedSegment = 0
        seg.target = self
        seg.action = #selector(switchTab)
        seg.segmentStyle = .rounded
        let head = NSStackView()
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 10
        head.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        let title = moluLabel("墨录", 15, T.text, .semibold)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let refresh = MoluButton("刷新")
        refresh.onClick = { [weak self] in
            guard let self else { return }
            Task {
                await self.model.loadAll()
                if let id = self.model.note?.id { await self.model.openNote(id) }
            }
        }

        for v in [title, seg, spacer, errLabel, refresh] as [NSView] {
            head.addArrangedSubview(v)
        }

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = T.line.cgColor

        for v in [head, line, body] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: topAnchor),
            head.leadingAnchor.constraint(equalTo: leadingAnchor),
            head.trailingAnchor.constraint(equalTo: trailingAnchor),
            head.heightAnchor.constraint(equalToConstant: 44),

            line.topAnchor.constraint(equalTo: head.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),

            body.topAnchor.constraint(equalTo: line.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for v in [notes, money, clip] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: body.topAnchor),
                v.leadingAnchor.constraint(equalTo: body.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: body.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            ])
        }
        money.isHidden = true
        clip.isHidden = true
    }

    @objc private func switchTab() {
        let i = seg.selectedSegment
        notes.isHidden = i != 0
        money.isHidden = i != 1
        clip.isHidden = i != 2
        if i == 0 { Task { await model.loadNotes() } }
        if i == 2 { Task { await model.loadClips() } }
    }

    /// 外面直接切到某一页（三个入口各对应一页）
    func select(_ index: Int) {
        guard (0...2).contains(index) else { return }
        seg.selectedSegment = index
        switchTab()
    }

    /// 自测：打开摘录页并选中第一条（合成点击进不来，验收只能这么走）
    func selfTestOpenFirstClip() {
        Task {
            await model.loadClips()
            if let first = model.clips.first { await model.openClip(first.id) }
        }
    }

    /// 自测：新建一条笔记（验时间戳默认标题）
    func selfTestNewNote() {
        Task { await model.newNote(title: "") }
    }

    /// 自测：新建一条摘录并粘一段正文
    func selfTestNewClip(_ text: String) {
        Task {
            await model.newClip()
            await model.appendClip(text)
        }
    }

    /// 自测：从一张图开始走完整条记账链路
    func runImage(path: String) {
        seg.selectedSegment = 1
        switchTab()
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty else {
            errLabel.stringValue = "自测图读不到：\(path)"
            return
        }
        let name = (path as NSString).lastPathComponent
        let mime = MoluMoneyView.mime((path as NSString).pathExtension)
        Task { await model.addByImage(data, name: name, mime: mime) }
    }

    /// 自测：一批订单截图 → 整理台
    func runOrders(paths: [String]) {
        seg.selectedSegment = 1
        switchTab()
        let urls = paths.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else {
            errLabel.stringValue = "自测图读不到"
            return
        }
        money.runOrderShots(urls)
    }

    private func render() {
        errLabel.stringValue = model.errorText ?? ""
        money.render()
        notes.render()
        clip.render()
    }
}

// MARK: - 记账

@MainActor
final class MoluMoneyView: NSView {
    var model: MoluModel?

    private let outValue = moluLabel("¥0.00", 19, T.text, .semibold)
    private let inValue = moluLabel("¥0.00", 19, T.ok, .semibold)
    private let netValue = moluLabel("¥0.00", 19, T.text, .semibold)
    private let draftValue = moluLabel("0", 19, T.text, .semibold)

    private let amountField = NSTextField(string: "")
    private let vendorField = NSTextField(string: "")
    private let ledgerPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let list = MoluListScroll()
    private let monthLabel = moluLabel("", 12, T.text2)
    private let statusLabel = moluLabel("", 11.5, T.text3)
    private let dropHint = moluLabel("把订单截图拖进这个窗口也行（或 ⌘V 粘贴）", 11, T.text3)
    private let discardBtn = MoluButton("放弃")
    private let submitBtn = MoluButton("记一笔")
    /// 已经为哪条草稿预填过表单。同一条只填一次 —— 不然用户改完金额，
    /// 一次列表刷新又会被识别结果盖回去。
    private var filledFor: String?
    /// 草稿的图。识别失败时这是唯一的线索（不然得去 Finder 里翻）
    private let thumb = NSImageView()
    private var thumbPath: String?
    /// 订单整理台（盖住整页）。有订单时自动翻上来，入账或放弃后收起。
    private let orderPanel = MoluOrderPanel()

    init() {
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func statCard(_ title: String, _ value: NSTextField) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = T.cardBg.cgColor
        box.layer?.cornerRadius = T.radiusSm
        box.layer?.borderWidth = 1
        box.layer?.borderColor = T.line.cgColor
        let t = moluLabel(title, 11, T.text3)
        for v in [t, value] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        NSLayoutConstraint.activate([
            t.topAnchor.constraint(equalTo: box.topAnchor, constant: 9),
            t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            value.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 2),
            value.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            value.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),
        ])
        return box
    }

    private func build() {
        let stats = NSStackView(views: [
            statCard("本月支出", outValue), statCard("本月收入", inValue),
            statCard("结余", netValue), statCard("待整理", draftValue),
        ])
        stats.orientation = .horizontal
        stats.distribution = .fillEqually
        stats.spacing = 10

        amountField.placeholderString = "金额"
        amountField.font = T.font(15, .semibold)
        amountField.alignment = .right
        amountField.target = self
        amountField.action = #selector(submit)

        vendorField.placeholderString = "买了什么 / 在哪花的"
        vendorField.font = T.font(13)
        vendorField.target = self
        vendorField.action = #selector(submit)

        ledgerPop.font = T.font(12)

        // 图片入口：「存图片」选文件，「粘贴」读剪贴板（截图工具截完直接 ⌘V 最顺手）
        let pick = MoluButton("存图片")
        pick.font = T.font(12)
        pick.onClick = { [weak self] in self?.pickImage() }
        let paste = MoluButton("粘贴")
        paste.font = T.font(12)
        paste.onClick = { [weak self] in self?.pasteImage() }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let imageRow = NSStackView(views: [pick, paste, dropHint, spacer])
        imageRow.orientation = .horizontal
        imageRow.spacing = 8
        imageRow.alignment = .centerY

        discardBtn.font = T.font(11.5)
        discardBtn.isBordered = false
        discardBtn.contentTintColor = T.text3
        discardBtn.onClick = { [weak self] in
            self?.model?.discardDraft()
            self?.amountField.stringValue = ""
            self?.vendorField.stringValue = ""
        }
        discardBtn.isHidden = true
        statusLabel.isHidden = true

        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.isHidden = true
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.widthAnchor.constraint(equalToConstant: 44).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let statusRow = NSStackView(views: [statusLabel, discardBtn, NSView(), thumb])
        statusRow.orientation = .horizontal
        statusRow.spacing = 6
        statusRow.alignment = .centerY

        let add = submitBtn
        add.font = T.font(12.5, .medium)
        add.bezelColor = T.pri
        add.contentTintColor = .white
        add.onClick = { [weak self] in self?.submit() }

        let addRow = NSStackView(views: [amountField, vendorField, ledgerPop, add])
        addRow.orientation = .horizontal
        addRow.spacing = 8
        addRow.alignment = .centerY
        amountField.widthAnchor.constraint(equalToConstant: 96).isActive = true
        ledgerPop.widthAnchor.constraint(equalToConstant: 104).isActive = true

        list.list.gap = 4
        list.translatesAutoresizingMaskIntoConstraints = false
        list.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        let stack = NSStackView(views: [stats, imageRow, addRow, statusRow, monthLabel, list])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stats.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            imageRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            addRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            statusRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            list.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
        ])

        orderPanel.translatesAutoresizingMaskIntoConstraints = false
        orderPanel.isHidden = true
        orderPanel.onCommit = { [weak self] ledger in
            guard let self, let store = self.model?.orders else { return }
            Task { await store.commit(ledger: ledger) }
        }
        orderPanel.onDiscard = { [weak self] in
            guard let self, let store = self.model?.orders else { return }
            Task { await store.discard() }
        }
        addSubview(orderPanel)
        NSLayoutConstraint.activate([
            orderPanel.topAnchor.constraint(equalTo: topAnchor),
            orderPanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            orderPanel.trailingAnchor.constraint(equalTo: trailingAnchor),
            orderPanel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 拖放：整个记账页收图片文件
        registerForDraggedTypes([.fileURL, .tiff, .png])
    }

    @objc private func submit() {
        guard let model else { return }
        let amt = Double(amountField.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
        guard amt > 0 else {
            NSSound.beep()
            amountField.becomeFirstResponder()
            return
        }
        let vendor = vendorField.stringValue.trimmingCharacters(in: .whitespaces)
        let idx = max(0, ledgerPop.indexOfSelectedItem)
        let ledger = idx < model.ledgers.count ? model.ledgers[idx].id : "pending"
        amountField.stringValue = ""
        vendorField.stringValue = ""
        filledFor = nil
        // 有识别草稿时这一下是「确认入账」：补的是那条已经存了图的草稿账，
        // 而不是新开一条 —— 否则图留在草稿里、账又多一条，等于记了两次。
        if model.draft != nil {
            Task { await model.commitDraft(amount: amt, vendor: vendor, ledger: ledger) }
        } else {
            Task { await model.addEntry(amount: amt, vendor: vendor, ledger: ledger) }
        }
    }

    // MARK: 图片入口

    static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "heic": return "image/heic"
        case "tiff", "tif": return "image/tiff"
        case "gif": return "image/gif"
        default: return "image/png"
        }
    }

    private func pickImage() {
        guard model != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "选订单 / 支付截图（可多选，滚动重叠的会自动合并）"
        panel.prompt = "识别"
        panel.begin { [weak self] resp in
            guard resp == .OK else { return }
            self?.sendShots(Array(panel.urls.prefix(6)))
        }
    }

    /// 一批图逐张走：存图 → 认字 → 抽块，最后合成一份账目。
    /// 串行是故意的：本地模型一次只能吃一个请求，并发只会互相排队还乱序。
    private func sendShots(_ urls: [URL]) {
        guard let store = model?.orders, !urls.isEmpty else { return }
        orderPanel.ledgerID = currentLedger()
        orderPanel.isHidden = false
        Task {
            for u in urls {
                guard let data = try? Data(contentsOf: u), !data.isEmpty else { continue }
                await store.addShot(data, name: u.lastPathComponent, mime: Self.mime(u.pathExtension))
            }
        }
    }

    private func sendImage(_ url: URL) {
        sendShots([url])
    }

    /// 自测入口（这台机器点不了按钮，只能从环境变量喂图）
    func runOrderShots(_ urls: [URL]) {
        sendShots(urls)
    }

    /// 表单上选的那个账本 —— 整理台默认和它一致，省得再选一次
    private func currentLedger() -> String {
        guard let model, ledgerPop.numberOfItems > 0 else { return "pending" }
        let i = max(0, ledgerPop.indexOfSelectedItem)
        return i < model.ledgers.count ? model.ledgers[i].id : "pending"
    }

    private func pasteImage() {
        guard let model else { return }
        let pb = NSPasteboard.general
        var data: Data?
        var mime = "image/png"
        var name = "paste.png"

        // 从 Finder 复制的图是文件 URL：读原图，比剪贴板里的 TIFF 清楚
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL], let u = urls.first {
            data = try? Data(contentsOf: u)
            mime = Self.mime(u.pathExtension)
            name = u.lastPathComponent
        } else if let png = pb.data(forType: .png) {
            data = png
        } else if let tiff = pb.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
            data = png
        }

        guard let data, !data.isEmpty else {
            NSSound.beep()
            model.errorText = "剪贴板里没有图片。先截图（⇧⌘4）再按这里。"
            return
        }
        let f = DateFormatter()
        f.dateFormat = "HHmmss"
        name = "shot-\(f.string(from: Date())).png"
        guard let store = model.orders as MoluOrderStore? else { return }
        orderPanel.ledgerID = currentLedger()
        orderPanel.isHidden = false
        Task { await store.addShot(data, name: name, mime: mime) }
    }

    // 拖放：把截图直接甩进窗口
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL], !urls.isEmpty {
            for u in urls.prefix(3) { sendImage(u) }
            return true
        }
        if pb.data(forType: .tiff) != nil || pb.data(forType: .png) != nil {
            pasteImage()
            return true
        }
        return false
    }

    func render() {
        guard let model else { return }
        monthLabel.stringValue = "\(model.month) · 共 \(model.entries.count) 条"
        if let s = model.summary {
            outValue.stringValue = moluMoney(s.out)
            outValue.textColor = s.out > 0 ? T.text : T.text
            inValue.stringValue = moluMoney(s.incoming)
            netValue.stringValue = moluMoney(s.net)
            draftValue.stringValue = "\(s.draft)"
        }
        let cur = ledgerPop.numberOfItems > 0 ? ledgerPop.indexOfSelectedItem : 0
        ledgerPop.removeAllItems()
        for l in model.ledgers { ledgerPop.addItem(withTitle: l.name) }
        if cur >= 0 && cur < ledgerPop.numberOfItems { ledgerPop.selectItem(at: cur) }

        // ---- 识别草稿 / 进行中 ----
        if let d = model.draft {
            if filledFor != d.entryID {
                filledFor = d.entryID
                amountField.stringValue = d.amount > 0 ? String(format: "%.2f", d.amount) : ""
                vendorField.stringValue = d.vendor
                if let i = model.ledgers.firstIndex(where: { $0.id == d.ledger }) {
                    ledgerPop.selectItem(at: i)
                }
            }
            discardBtn.isHidden = false
            statusLabel.isHidden = false
            submitBtn.title = "入账"
            if let p = d.images.first, thumbPath != p {
                thumbPath = p
                thumb.isHidden = false
                thumb.image = nil
                Task { [weak self] in
                    guard let self else { return }
                    let img = await self.model?.image(p)
                    if self.thumbPath == p { self.thumb.image = img }
                }
            }
            if d.parsed {
                let why = d.reason.isEmpty ? "" : " · \(d.reason)"
                statusLabel.stringValue = "已识别 \(d.ledgerName)\(why) · 图 \(d.imageCount) 张 · 确认后回车入账"
                statusLabel.textColor = T.text2
            } else {
                statusLabel.stringValue = "图已存好（\(d.imageCount) 张），手填金额再入账"
                statusLabel.textColor = T.warn
            }
        } else {
            filledFor = nil
            discardBtn.isHidden = true
            thumb.isHidden = true
            thumbPath = nil
            thumb.image = nil
            submitBtn.title = "记一笔"
            if let b = model.busy {
                statusLabel.isHidden = false
                statusLabel.stringValue = b
                statusLabel.textColor = T.text2
            } else {
                statusLabel.isHidden = true
            }
        }

        // ---- 订单整理台 ----
        let store = model.orders
        orderPanel.store = store
        if store.isOpen {
            let names = model.ledgers.map { ($0.id, $0.name) }
            if !orderPanel.ledgerNames.elementsEqual(names, by: { $0 == $1 }) {
                orderPanel.ledgerNames = names
            }
            orderPanel.isHidden = false
            orderPanel.render()
        } else {
            orderPanel.isHidden = true
        }

        list.list.clear()
        if model.entries.isEmpty {
            let e = moluLabel("这个月还没有账。上面记一笔。", 12.5, T.text3)
            e.alignment = .center
            list.list.add(e, height: 60)
            return
        }
        for e in model.entries { list.list.add(row(e), height: 40) }
    }

    private func row(_ e: MoluEntry) -> NSView {
        let box = MoluRow()
        box.wantsLayer = true
        box.layer?.backgroundColor = T.cardBg.cgColor
        box.layer?.cornerRadius = 9
        box.layer?.borderWidth = 1
        box.layer?.borderColor = T.lineSoft.cgColor

        let isDraft = e.status == "draft"
        let day = moluLabel(String(e.date.suffix(5)), 11.5, T.text3)
        let vendor = moluLabel(
            e.vendor.isEmpty ? (isDraft ? "（图待整理）" : "（没写说明）") : e.vendor,
            13, isDraft ? T.text2 : T.text)
        let led = moluLabel(isDraft ? "待整理" : (model?.ledgerName(e.ledger) ?? e.ledger),
                            11, isDraft ? T.warn : T.text2)
        let sign = e.dir == "in" ? "+" : "−"
        let amt = moluLabel(
            isDraft ? "待填" : sign + moluMoney(e.amount),
            13.5, isDraft ? T.text3 : (e.dir == "in" ? T.ok : T.text), .medium)
        amt.alignment = .right

        let del = MoluButton("×")
        del.font = T.font(12, .medium)
        del.isBordered = false
        del.contentTintColor = T.text3
        del.onClick = { [weak self] in
            Task { await self?.model?.deleteEntry(e.id) }
        }

        // 草稿行点一下接着整理（正式账点了不做事，免得误触把表单顶掉）
        if isDraft {
            box.onClick = { [weak self] in self?.model?.resumeDraft(e) }
        }

        let views: [NSView] = [day, vendor, led, amt, del]
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        NSLayoutConstraint.activate([
            day.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            day.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            day.widthAnchor.constraint(equalToConstant: 40),

            vendor.leadingAnchor.constraint(equalTo: day.trailingAnchor, constant: 8),
            vendor.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            vendor.trailingAnchor.constraint(lessThanOrEqualTo: led.leadingAnchor, constant: -12),

            led.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            led.trailingAnchor.constraint(equalTo: amt.leadingAnchor, constant: -12),

            amt.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            amt.trailingAnchor.constraint(equalTo: del.leadingAnchor, constant: -6),
            amt.widthAnchor.constraint(equalToConstant: 92),

            del.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            del.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            del.widthAnchor.constraint(equalToConstant: 22),

            box.heightAnchor.constraint(equalToConstant: 40),
        ])
        return box
    }
}

// MARK: - 笔记

@MainActor
final class MoluNotesView: NSView {
    var model: MoluModel?

    private let list = MoluListScroll()
    private let catPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let titleField = NSTextField(string: "")
    private let catPick = NSPopUpButton(frame: .zero, pullsDown: false)
    private let bodyText = moluTextView(false)
    private let appendText = moluTextView(true)
    private let hint = moluLabel("左边选一条，或者新建。", 12.5, T.text3)
    private let delBtn = MoluButton("删除")
    private let appendBox = NSView()
    private let footBar = NSStackView()
    /// 正文：宽度要跟着可视区走，否则按初始 frame 排版、长段落直接跑出右边界
    private lazy var bodyScroll = MoluTextScroll(textView: bodyText)
    private lazy var appendScroll = MoluTextScroll(textView: appendText)

    init() {
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func build() {
        // 左栏
        let left = NSView()
        left.wantsLayer = true
        left.layer?.backgroundColor = T.side.cgColor

        catPop.font = T.font(12)
        catPop.target = self
        catPop.action = #selector(catChanged)

        let newBtn = MoluButton("新笔记")
        newBtn.onClick = { [weak self] in
            // 不弹窗问标题：直接按时间戳建一条，标题在右边改。
            // 跟摘录页的新建保持同一个手感 —— 先有东西，再命名。
            guard let self, let model = self.model else { return }
            Task { await model.newNote(title: "") }
        }

        let bar = NSStackView(views: [catPop, newBtn])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.alignment = .centerY

        list.list.gap = 1
        list.translatesAutoresizingMaskIntoConstraints = false
        let scroll = list

        for v in [bar, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            left.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: left.topAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: left.bottomAnchor),
        ])

        // 右侧
        titleField.placeholderString = "标题"
        titleField.font = T.font(17, .semibold)
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.target = self
        titleField.action = #selector(saveTitle)

        catPick.font = T.font(12)
        catPick.target = self
        catPick.action = #selector(saveCat)

        let delBtn = self.delBtn
        delBtn.font = T.font(11.5)
        delBtn.contentTintColor = T.bad
        delBtn.onClick = { [weak self] in
            guard let self, let model = self.model, model.note != nil else { return }
            let a = NSAlert()
            a.messageText = "删掉这篇笔记？"
            a.informativeText = "会进回收站，附件也跟着走。"
            a.addButton(withTitle: "删")
            a.addButton(withTitle: "算了")
            if a.runModal() == .alertFirstButtonReturn {
                Task { await model.deleteNote() }
            }
        }

        let head = NSStackView(views: [titleField, catPick, delBtn])
        head.orientation = .horizontal
        head.spacing = 8
        head.alignment = .centerY

        let bodyScroll = self.bodyScroll
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false

        // 追加框：外面套一层自己会画的盒子。NSScrollView 自己那层边框经常被
        // clipView 的底色盖掉，看起来像「没有输入框」。
        let appendBox = self.appendBox
        appendBox.wantsLayer = true
        appendBox.layer?.backgroundColor = T.card2.cgColor
        appendBox.layer?.cornerRadius = 9
        appendBox.layer?.borderWidth = 1
        appendBox.layer?.borderColor = T.line.cgColor
        appendBox.translatesAutoresizingMaskIntoConstraints = false

        appendText.textContainerInset = NSSize(width: 8, height: 7)
        let appendScroll = self.appendScroll
        appendScroll.translatesAutoresizingMaskIntoConstraints = false
        appendBox.addSubview(appendScroll)

        let addBtn = MoluButton("追加到笔记")
        addBtn.font = T.font(12)
        addBtn.bezelColor = T.pri
        addBtn.contentTintColor = .white
        addBtn.onClick = { [weak self] in
            guard let self, let model = self.model else { return }
            let text = self.appendText.string
            self.appendText.string = ""
            Task { await model.appendBlock(text) }
        }
        let tipLabel = moluLabel("Markdown 直接写，追加成一块", 11, T.text3)
        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footBar = self.footBar
        footBar.orientation = .horizontal
        footBar.alignment = .centerY
        footBar.spacing = 8
        for v in [tipLabel, sp, addBtn] as [NSView] { footBar.addArrangedSubview(v) }

        let right = NSView()
        for v in [head, bodyScroll, appendBox, footBar, hint] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            right.addSubview(v)
        }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: right.topAnchor, constant: 10),
            head.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            head.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),

            bodyScroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 6),
            bodyScroll.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 14),
            bodyScroll.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -14),

            appendBox.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor, constant: 10),
            appendBox.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            appendBox.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),
            appendBox.heightAnchor.constraint(equalToConstant: 96),

            appendScroll.topAnchor.constraint(equalTo: appendBox.topAnchor, constant: 1),
            appendScroll.leadingAnchor.constraint(equalTo: appendBox.leadingAnchor, constant: 1),
            appendScroll.trailingAnchor.constraint(equalTo: appendBox.trailingAnchor, constant: -1),
            appendScroll.bottomAnchor.constraint(equalTo: appendBox.bottomAnchor, constant: -1),

            footBar.topAnchor.constraint(equalTo: appendBox.bottomAnchor, constant: 8),
            footBar.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            footBar.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),
            footBar.bottomAnchor.constraint(equalTo: right.bottomAnchor, constant: -14),

            hint.centerXAnchor.constraint(equalTo: bodyScroll.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: bodyScroll.centerYAnchor),
        ])

        for v in [left, right] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let mid = NSView()
        mid.wantsLayer = true
        mid.layer?.backgroundColor = T.line.cgColor
        mid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mid)

        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: topAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.bottomAnchor.constraint(equalTo: bottomAnchor),
            left.widthAnchor.constraint(equalToConstant: 268),

            mid.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            mid.topAnchor.constraint(equalTo: topAnchor),
            mid.bottomAnchor.constraint(equalTo: bottomAnchor),
            mid.widthAnchor.constraint(equalToConstant: 1),

            right.leadingAnchor.constraint(equalTo: mid.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: topAnchor),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @objc private func catChanged() {
        guard let model else { return }
        let i = catPop.indexOfSelectedItem
        model.catFilter = i <= 0 ? "" : (i - 1 < model.cats.count ? model.cats[i - 1].id : "")
        Task { await model.loadNotes() }
    }

    @objc private func saveTitle() {
        guard let model, model.note != nil else { return }
        let t = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Task { await model.saveNote(title: t, cat: model.note?.cat ?? "inbox") }
    }

    @objc private func saveCat() {
        guard let model, let note = model.note else { return }
        let i = max(0, catPick.indexOfSelectedItem)
        let cat = i < model.cats.count ? model.cats[i].id : note.cat
        let t = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await model.saveNote(title: t.isEmpty ? note.title : t, cat: cat) }
    }

    func render() {
        guard let model else { return }

        let cur = catPop.numberOfItems > 0 ? catPop.indexOfSelectedItem : 0
        catPop.removeAllItems()
        catPop.addItem(withTitle: "全部")
        for c in model.cats { catPop.addItem(withTitle: "\(c.name)  \(c.n ?? 0)") }
        if cur >= 0 && cur < catPop.numberOfItems { catPop.selectItem(at: cur) }

        // 摘录跟日程存在同一个 notes.json 里（cat=clip）。这里滤掉，
        // 否则「全部」会把摘录也列出来，两个 tab 看着就是同一堆东西。
        let rows = model.notes.filter { $0.cat != MoluModel.clipCat }
        list.list.clear()
        if rows.isEmpty {
            let e = moluLabel("还没有笔记", 12, T.text3)
            e.alignment = .center
            list.list.add(e, height: 40)
        }
        for n in rows {
            let row = MoluRow()
            let on = model.note?.id == n.id
            if on {
                row.wantsLayer = true
                row.layer?.backgroundColor = T.priSoft.cgColor
            }
            let t = moluLabel(n.title, 13, T.text, on ? .semibold : .regular)
            let ex = moluLabel(n.excerpt.isEmpty ? "（空）" : n.excerpt, 11, T.text3)
            for v in [t, ex] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                row.addSubview(v)
            }
            NSLayoutConstraint.activate([
                t.topAnchor.constraint(equalTo: row.topAnchor, constant: 7),
                t.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
                t.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
                ex.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
                ex.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
                ex.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            ])
            row.onClick = { [weak self] in
                Task { await self?.model?.openNote(n.id) }
            }
            list.list.add(row, height: 46)
        }

        let has = model.note != nil
        hint.isHidden = has
        titleField.isHidden = !has
        catPick.isHidden = !has
        delBtn.isHidden = !has
        appendBox.isHidden = !has
        footBar.isHidden = !has
        appendText.isEditable = has
        if let note = model.note {
            if titleField.currentEditor() == nil { titleField.stringValue = note.title }
            catPick.removeAllItems()
            for c in model.cats { catPick.addItem(withTitle: c.name) }
            if let i = model.cats.firstIndex(where: { $0.id == note.cat }) { catPick.selectItem(at: i) }
            let text = note.blocks
                .filter { $0.type != "file" }
                .map { $0.body }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            bodyText.string = text.isEmpty ? "（这篇还没有正文）" : text
        } else {
            bodyText.string = ""
        }
    }
}

// MARK: - 摘录

/// 摘录：2026-12-02 从占位卡换成跟日程同构的双栏 —— 左边一条条，
/// 右边看正文、粘新的。数据落在 notes 体系的 `clip` 分类里（同一个
/// `notes.json`），剪藏规则（选中就存 / 整页再筛）等定了再往上加。
@MainActor
final class MoluClipView: NSView {
    var model: MoluModel?

    private let list = MoluListScroll()
    private let countLabel = moluLabel("", 11.5, T.text3)
    private let titleField = NSTextField(string: "")
    private let metaLabel = moluLabel("", 11, T.text3)
    private let bodyText = moluTextView(false)
    private let pasteText = moluTextView(true)
    private let hint = moluLabel("左边选一条，或者点「新摘录」开始。", 12.5, T.text3)
    private let delBtn = MoluButton("删除")
    private let saveBtn = MoluButton("存进这条")
    private let pasteTip = moluLabel("粘一段文字，存进这条", 11, T.text3)
    private let pasteBox = NSView()
    private lazy var bodyScroll = MoluTextScroll(textView: bodyText)
    private lazy var pasteScroll = MoluTextScroll(textView: pasteText)

    init() {
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    private func build() {
        // 左栏
        let left = NSView()
        left.wantsLayer = true
        left.layer?.backgroundColor = T.side.cgColor

        let newBtn = MoluButton("新摘录")
        newBtn.font = T.font(12)
        newBtn.onClick = { [weak self] in
            guard let self, let model = self.model else { return }
            Task {
                await model.newClip()
                // 建完直接把光标放进粘贴框：摘录十有八九就是「粘一段」，
                // 少点一次比多一个必填项值钱。
                self.pasteText.window?.makeFirstResponder(self.pasteText)
            }
        }

        let sp0 = NSView()
        sp0.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [countLabel, sp0, newBtn])
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 8

        list.list.gap = 1
        for v in [bar, list] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            left.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: left.topAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            bar.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -12),

            list.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            list.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: left.bottomAnchor),
        ])

        // 右栏
        titleField.placeholderString = "摘录标题"
        titleField.font = T.font(17, .semibold)
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.target = self
        titleField.action = #selector(saveTitle)

        let delBtn = self.delBtn
        delBtn.font = T.font(11.5)
        delBtn.contentTintColor = T.bad
        delBtn.onClick = { [weak self] in
            guard let self, let model = self.model, model.clip != nil else { return }
            let a = NSAlert()
            a.messageText = "删掉这条摘录？"
            a.informativeText = "会进回收站。"
            a.addButton(withTitle: "删")
            a.addButton(withTitle: "算了")
            if a.runModal() == .alertFirstButtonReturn {
                Task { await model.deleteClip() }
            }
        }

        let head = NSStackView(views: [titleField, delBtn])
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 8

        let bodyScroll = self.bodyScroll
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false

        // 粘贴框：跟日程的「追加框」同一个套路 —— 外面套一层自己画的盒子，
        // 不然 NSScrollView 的边框会被 clipView 底色盖掉，看着不像输入框。
        let pasteBox = self.pasteBox
        pasteBox.wantsLayer = true
        pasteBox.layer?.backgroundColor = T.card2.cgColor
        pasteBox.layer?.cornerRadius = 9
        pasteBox.layer?.borderWidth = 1
        pasteBox.layer?.borderColor = T.line.cgColor
        pasteBox.translatesAutoresizingMaskIntoConstraints = false

        pasteText.textContainerInset = NSSize(width: 8, height: 7)
        let pasteScroll = self.pasteScroll
        pasteScroll.translatesAutoresizingMaskIntoConstraints = false
        pasteBox.addSubview(pasteScroll)

        let saveBtn = self.saveBtn
        saveBtn.font = T.font(12)
        saveBtn.bezelColor = T.pri
        saveBtn.contentTintColor = .white
        saveBtn.onClick = { [weak self] in
            guard let self, let model = self.model else { return }
            let text = self.pasteText.string
            self.pasteText.string = ""
            Task { await model.appendClip(text) }
        }

        let sp1 = NSView()
        sp1.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let foot = NSStackView(views: [pasteTip, sp1, saveBtn])
        foot.orientation = .horizontal
        foot.alignment = .centerY
        foot.spacing = 8

        let right = NSView()
        for v in [head, metaLabel, bodyScroll, pasteBox, foot, hint] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            right.addSubview(v)
        }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: right.topAnchor, constant: 10),
            head.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            head.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),

            metaLabel.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 20),
            metaLabel.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),

            bodyScroll.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 8),
            bodyScroll.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 14),
            bodyScroll.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -14),

            pasteBox.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor, constant: 10),
            pasteBox.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            pasteBox.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),
            pasteBox.heightAnchor.constraint(equalToConstant: 96),

            pasteScroll.topAnchor.constraint(equalTo: pasteBox.topAnchor, constant: 1),
            pasteScroll.leadingAnchor.constraint(equalTo: pasteBox.leadingAnchor, constant: 1),
            pasteScroll.trailingAnchor.constraint(equalTo: pasteBox.trailingAnchor, constant: -1),
            pasteScroll.bottomAnchor.constraint(equalTo: pasteBox.bottomAnchor, constant: -1),

            foot.topAnchor.constraint(equalTo: pasteBox.bottomAnchor, constant: 8),
            foot.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 18),
            foot.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -18),
            foot.bottomAnchor.constraint(equalTo: right.bottomAnchor, constant: -14),

            hint.centerXAnchor.constraint(equalTo: bodyScroll.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: bodyScroll.centerYAnchor),
        ])

        for v in [left, right] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let mid = NSView()
        mid.wantsLayer = true
        mid.layer?.backgroundColor = T.line.cgColor
        mid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mid)

        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: topAnchor),
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.bottomAnchor.constraint(equalTo: bottomAnchor),
            left.widthAnchor.constraint(equalToConstant: 268),

            mid.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            mid.topAnchor.constraint(equalTo: topAnchor),
            mid.bottomAnchor.constraint(equalTo: bottomAnchor),
            mid.widthAnchor.constraint(equalToConstant: 1),

            right.leadingAnchor.constraint(equalTo: mid.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: topAnchor),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @objc private func saveTitle() {
        guard let model, model.clip != nil else { return }
        let t = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Task { await model.renameClip(t) }
    }

    func render() {
        guard let model else { return }
        countLabel.stringValue = model.clips.isEmpty ? "还没有摘录" : "\(model.clips.count) 条"

        list.list.clear()
        if model.clips.isEmpty {
            let e = moluLabel("还没有摘录", 12, T.text3)
            e.alignment = .center
            list.list.add(e, height: 40)
        }
        for c in model.clips {
            let row = MoluRow()
            let on = model.clip?.id == c.id
            if on {
                row.wantsLayer = true
                row.layer?.backgroundColor = T.priSoft.cgColor
            }
            let t = moluLabel(c.title, 13, T.text, on ? .semibold : .regular)
            let ex = moluLabel(c.excerpt.isEmpty ? "（空）" : c.excerpt, 11, T.text3)
            for v in [t, ex] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                row.addSubview(v)
            }
            NSLayoutConstraint.activate([
                t.topAnchor.constraint(equalTo: row.topAnchor, constant: 7),
                t.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
                t.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
                ex.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
                ex.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
                ex.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            ])
            row.onClick = { [weak self] in
                Task { await self?.model?.openClip(c.id) }
            }
            list.list.add(row, height: 46)
        }

        let has = model.clip != nil
        hint.isHidden = has
        titleField.isHidden = !has
        metaLabel.isHidden = !has
        delBtn.isHidden = !has
        pasteBox.isHidden = !has
        saveBtn.isHidden = !has
        pasteTip.isHidden = !has
        pasteText.isEditable = has

        if let c = model.clip {
            if titleField.currentEditor() == nil { titleField.stringValue = c.title }
            let text = c.blocks
                .filter { $0.type != "file" }
                .map { $0.body }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            bodyText.string = text.isEmpty ? "（还没有正文，往下面粘一段）" : text
            let n = text.count
            metaLabel.stringValue = "\(n) 字" + (c.blocks.isEmpty ? "" : " · \(c.blocks.count) 段")
        } else {
            titleField.stringValue = ""
            bodyText.string = ""
            metaLabel.stringValue = ""
        }
    }
}
