// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：订单列表截图的整理台 —— 存几张图 → 每张抽块 → 合成一份账目 → 看汇总/待核对 → 入账。
//
// 三段对应后端三个接口：
//   POST /molu/api/ai/orders/extract  一张图的 OCR 文字 → orders[]
//   POST /molu/api/ai/orders/ledger   数组 → ledger + summary + review（钱在服务端重算）
//   POST /molu/api/ai/orders/commit   确认后一条订单一条账
//
// 为什么单独一个 store 而不是塞进 MoluModel：这摊状态（图池、订单池、待核对）
// 只在整理台活着，入账完就清空；混进主模型会让「草稿账」和「订单台」两个概念打架。

import AppKit

// MARK: - 结构

struct MoluOrderRow: Decodable, Identifiable {
    let seq: Int
    let date: String?
    let shop: String
    let titleRaw: String
    let itemSummary: String
    let qty: Int
    let amount: Double
    let paid: Double
    let pending: Double
    let status: String
    let payMethod: String
    let category: String
    let sourceImages: [String]
    let truncated: Bool
    let needsReview: Bool

    var id: Int { seq }

    enum CodingKeys: String, CodingKey {
        case seq, date, shop, qty, amount, paid, pending, status, category, truncated
        case titleRaw = "title_raw"
        case itemSummary = "item_summary"
        case payMethod = "pay_method"
        case sourceImages = "source_images"
        case needsReview = "needs_review"
    }

    /// 状态的中文说法（后端给的是归一化 id）
    var statusCN: String {
        switch status {
        case "success": return "交易成功"
        case "signed_pending_confirm": return "已签收待确认"
        case "shipped": return "已发货"
        default: return status
        }
    }
}

struct MoluOrderSummary: Decodable {
    let orderCount: Int
    let total: Double
    let paidTotal: Double
    let pendingTotal: Double

    enum CodingKeys: String, CodingKey {
        case total
        case orderCount = "order_count"
        case paidTotal = "paid_total"
        case pendingTotal = "pending_total"
    }
}

struct MoluOrderReview: Decodable {
    let type: String
    let message: String
    let impactAmount: Double

    enum CodingKeys: String, CodingKey {
        case type, message
        case impactAmount = "impact_amount"
    }
}

private struct MoluExtractResp: Decodable {
    let ok: Bool
    let err: String?
    let count: Int?
    let ms: Int?
}

private struct MoluOrganizeResp: Decodable {
    let ok: Bool
    let ledger: [MoluOrderRow]?
    let summary: MoluOrderSummary?
    let review: [MoluOrderReview]?
    let modelUsed: Int?
    let ms: Int?
    let err: String?

    enum CodingKeys: String, CodingKey {
        case ok, ledger, summary, review, err, ms
        case modelUsed = "model_used"
    }
}

private struct MoluCommitResp: Decodable {
    let ok: Bool
    let count: Int?
    let failed: [String]?
    let err: String?
}

// MARK: - 状态

@MainActor
final class MoluOrderStore {
    private let api: HubAPI

    /// 每张图第①步的原始结果，原样攒着交给第②步（跨图去重就靠它）
    private(set) var pool: [[String: Any]] = []
    /// 图片编号 → 服务端相对路径（入账时挂到条目上）
    private(set) var images: [String: String] = [:]
    /// 这批图共用的草稿壳条目：图都挂在它身上，入账后删掉，不留 0 元空账
    private var shellID = ""

    private(set) var rows: [MoluOrderRow] = []
    private(set) var summary: MoluOrderSummary?
    private(set) var review: [MoluOrderReview] = []
    private(set) var busy: String?
    private(set) var err: String?
    private(set) var shotCount = 0

    var onChange: (() -> Void)?
    /// 入账/取消后刷新主列表
    var afterDone: (() -> Void)?
    /// 这张图不是订单列表（小票、转账）时，交回单张识别那条链路
    var onNotOrder: ((Data, String, String) async -> Void)?

    init(api: HubAPI) {
        self.api = api
    }

    var isOpen: Bool { !rows.isEmpty || busy != nil || !pool.isEmpty }

    func reset() {
        pool = []
        images = [:]
        shellID = ""
        rows = []
        summary = nil
        review = []
        busy = nil
        err = nil
        shotCount = 0
        onChange?()
    }

    // MARK: 第 0 步：存图 + 认字 + 抽块

    func addShot(_ data: Data, name: String, mime: String) async {
        err = nil
        busy = "存图…"
        onChange?()

        var path = ""
        do {
            var fields: [String: String] = [:]
            if !shellID.isEmpty { fields["entry"] = shellID }
            let body = try await api.upload(
                "/molu/api/money/upload", fileName: name, mime: mime, data: data, fields: fields)
            guard let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let id = obj["entry"] as? String, !id.isEmpty
            else {
                busy = nil
                err = "存图失败：返回里没有条目 id"
                onChange?()
                return
            }
            shellID = id
            path = ((obj["files"] as? [[String: Any]]) ?? []).compactMap { $0["path"] as? String }.first ?? ""
        } catch {
            busy = nil
            err = "存图失败：\(error.localizedDescription)"
            onChange?()
            return
        }

        busy = "认字…"
        shotCount += 1
        let idx = String(shotCount)
        if !path.isEmpty { images[idx] = path }
        onChange?()

        var text = ""
        do {
            let img = try await api.data("/molu/api/file", query: ["p": path])
            text = try await MoluOCR.text(from: img)
        } catch {
            err = "认字失败：\(error.localizedDescription)"
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            busy = nil
            if err == nil { err = "这张图没认出字（图留在待整理里）" }
            onChange?()
            return
        }

        // 这一页像不像「全部订单」？小票和转账截图没有这些字样，
        // 硬按订单去抽只会白花二三十秒，还容易抽出半块。
        let looksLikeOrders = ["待收货", "交易成功", "待评价", "退款/售后", "全部订单", "确认收货"]
            .contains { text.contains($0) }
        if !looksLikeOrders && pool.isEmpty {
            await dropShell()
            reset()
            await onNotOrder?(data, name, mime)
            return
        }

        busy = "抽订单…"
        onChange?()
        do {
            let body = try await api.post(
                "/molu/api/ai/orders/extract",
                json: ["text": text, "image_index": idx], timeout: 300)
            let r = try JSONDecoder().decode(MoluExtractResp.self, from: body)
            guard r.ok else {
                busy = nil
                err = r.err ?? "抽块失败"
                onChange?()
                return
            }
            if (r.count ?? 0) == 0 {
                // 不是订单列表（小票、转账截图）：这张退回单票链路，别硬凑。
                busy = nil
                err = "这张不是订单列表（没抽到订单块），换「粘贴」走单张小票识别"
                onChange?()
                await organize()
                return
            }
            // 从返回体里把 data 原样留下
            if let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any],
               let data = obj["data"] {
                pool.append(["image_index": idx, "payload": data])
            }
        } catch {
            busy = nil
            err = "抽块没应答：\(error.localizedDescription)"
            onChange?()
            return
        }
        await organize()
    }

    // MARK: 第 2 步：整理

    func organize() async {
        guard !pool.isEmpty else {
            busy = nil
            onChange?()
            return
        }
        busy = "整理中…"
        err = nil
        onChange?()
        let items = pool.map { $0["payload"] ?? [:] }
        do {
            let body = try await api.post(
                "/molu/api/ai/orders/ledger", json: ["items": items], timeout: 600)
            let r = try JSONDecoder().decode(MoluOrganizeResp.self, from: body)
            busy = nil
            guard r.ok else {
                err = r.err ?? "整理失败"
                onChange?()
                return
            }
            rows = r.ledger ?? []
            summary = r.summary
            review = r.review ?? []
            if rows.isEmpty { err = "整理完一笔都没有，看看图是不是太糊" }
            onChange?()
        } catch {
            busy = nil
            err = "整理没应答：\(error.localizedDescription)"
            onChange?()
        }
    }

    // MARK: 第 3 步：入账

    func commit(ledger: String) async {
        guard !rows.isEmpty else { return }
        busy = "入账…"
        onChange?()
        let payload: [String: Any] = [
            "rows": rows.map { rowPayload($0) },
            "ledger": ledger,
            "images": images,
        ]
        do {
            let body = try await api.post("/molu/api/ai/orders/commit", json: payload, timeout: 120)
            let r = try JSONDecoder().decode(MoluCommitResp.self, from: body)
            guard r.ok else {
                busy = nil
                err = r.err ?? "入账失败"
                onChange?()
                return
            }
            let n = r.count ?? 0
            await dropShell()
            let fails = r.failed ?? []
            busy = nil
            if !fails.isEmpty { err = fails.joined(separator: "；") }
            pool = []
            images = [:]
            rows = []
            summary = nil
            review = []
            shotCount = 0
            _ = n
            afterDone?()
            onChange?()
        } catch {
            busy = nil
            err = "入账没应答：\(error.localizedDescription)"
            onChange?()
        }
    }

    /// 放弃整理：草稿壳留着（图还在，列表里是「待整理」），订单池清空
    func discard() async {
        await dropShell(deleteIt: false)
        pool = []
        images = [:]
        rows = []
        summary = nil
        review = []
        shotCount = 0
        busy = nil
        err = nil
        afterDone?()
        onChange?()
    }

    /// 入账后把只挂图不放钱的壳删掉；删不掉也不影响账目（只是多条 0 元待整理）
    private func dropShell(deleteIt: Bool = true) async {
        let id = shellID
        shellID = ""
        guard deleteIt, !id.isEmpty else { return }
        _ = try? await api.post("/molu/api/money/entry/delete", json: ["id": id])
    }

    private func rowPayload(_ r: MoluOrderRow) -> [String: Any] {
        [
            "seq": r.seq,
            "date": r.date ?? "",
            "shop": r.shop,
            "item_summary": r.itemSummary,
            "amount": r.amount,
            "pending": r.pending,
            "category": r.category,
            "source_images": r.sourceImages,
            "note": "",
        ]
    }
}

// MARK: - 界面

/// 整理台：盖住记账页的一层。上面一行汇总、中间一串订单行、下面待核对。
@MainActor
final class MoluOrderPanel: NSView {
    var store: MoluOrderStore?
    /// 入账用哪个账本（默认待定，用户可改）
    var ledgerID = "pending"
    var ledgerNames: [(String, String)] = []
    var onCommit: ((String) -> Void)?
    var onDiscard: (() -> Void)?

    private let headLabel = NSTextField(labelWithString: "")
    private let sumLabel = NSTextField(labelWithString: "")
    private let ledgerPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let commitBtn = NSButton(frame: .zero)
    private let cancelBtn = NSButton(frame: .zero)
    private let list = MoluListScroll()
    private let foot = NSTextField(labelWithString: "")
    private let busyLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        wantsLayer = true
        layer?.backgroundColor = T.page.cgColor
        build()
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    private func label(_ s: String, _ size: CGFloat, _ color: NSColor,
                       _ weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = T.font(size, weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    private func build() {
        headLabel.font = T.font(13, .semibold)
        headLabel.textColor = T.text
        headLabel.translatesAutoresizingMaskIntoConstraints = false
        sumLabel.font = T.font(12)
        sumLabel.textColor = T.text2
        sumLabel.translatesAutoresizingMaskIntoConstraints = false
        busyLabel.font = T.font(11.5)
        busyLabel.textColor = T.text3
        busyLabel.translatesAutoresizingMaskIntoConstraints = false
        foot.font = T.font(11)
        foot.textColor = T.text3
        foot.lineBreakMode = .byWordWrapping
        foot.maximumNumberOfLines = 3
        foot.translatesAutoresizingMaskIntoConstraints = false

        ledgerPop.font = T.font(12)
        ledgerPop.target = self
        ledgerPop.action = #selector(chooseLedger)
        ledgerPop.translatesAutoresizingMaskIntoConstraints = false

        commitBtn.title = "入账"
        commitBtn.bezelStyle = .rounded
        commitBtn.font = T.font(12.5, .medium)
        commitBtn.bezelColor = T.pri
        commitBtn.contentTintColor = .white
        commitBtn.target = self
        commitBtn.action = #selector(doCommit)
        commitBtn.translatesAutoresizingMaskIntoConstraints = false

        cancelBtn.title = "放弃"
        cancelBtn.bezelStyle = .rounded
        cancelBtn.font = T.font(11.5)
        cancelBtn.isBordered = false
        cancelBtn.contentTintColor = T.text3
        cancelBtn.target = self
        cancelBtn.action = #selector(doDiscard)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false

        list.list.gap = 2
        list.translatesAutoresizingMaskIntoConstraints = false
        list.drawsBackground = false

        for v in [headLabel, sumLabel, busyLabel, ledgerPop, commitBtn, cancelBtn, list, foot] as [NSView] {
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            headLabel.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            headLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),

            sumLabel.centerYAnchor.constraint(equalTo: headLabel.centerYAnchor),
            sumLabel.leadingAnchor.constraint(equalTo: headLabel.trailingAnchor, constant: 12),

            cancelBtn.centerYAnchor.constraint(equalTo: headLabel.centerYAnchor),
            cancelBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            commitBtn.centerYAnchor.constraint(equalTo: headLabel.centerYAnchor),
            commitBtn.trailingAnchor.constraint(equalTo: cancelBtn.leadingAnchor, constant: -8),
            commitBtn.widthAnchor.constraint(equalToConstant: 92),

            ledgerPop.centerYAnchor.constraint(equalTo: headLabel.centerYAnchor),
            ledgerPop.trailingAnchor.constraint(equalTo: commitBtn.leadingAnchor, constant: -8),
            ledgerPop.widthAnchor.constraint(equalToConstant: 104),

            busyLabel.topAnchor.constraint(equalTo: headLabel.bottomAnchor, constant: 6),
            busyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),

            list.topAnchor.constraint(equalTo: busyLabel.bottomAnchor, constant: 8),
            list.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            list.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            foot.topAnchor.constraint(equalTo: list.bottomAnchor, constant: 8),
            foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    @objc private func chooseLedger() {
        let i = ledgerPop.indexOfSelectedItem
        if i >= 0 && i < ledgerNames.count { ledgerID = ledgerNames[i].0 }
    }

    @objc private func doCommit() { onCommit?(ledgerID) }
    @objc private func doDiscard() { onDiscard?() }

    func render() {
        guard let s = store else { return }
        ledgerPop.removeAllItems()
        if ledgerNames.isEmpty {
            ledgerNames = [("pending", "待定")]
        }
        for (_, name) in ledgerNames { ledgerPop.addItem(withTitle: name) }
        if let i = ledgerNames.firstIndex(where: { $0.0 == ledgerID }) {
            ledgerPop.selectItem(at: i)
        }

        if let sm = s.summary {
            headLabel.stringValue = "订单整理 · \(sm.orderCount) 笔"
            var parts = ["合计 " + money(sm.total)]
            if sm.pendingTotal > 0 { parts.append("待付 " + money(sm.pendingTotal)) }
            sumLabel.stringValue = parts.joined(separator: "   ")
        } else {
            headLabel.stringValue = "订单整理"
            sumLabel.stringValue = s.pool.isEmpty ? "" : "整理中…"
        }

        busyLabel.stringValue = s.busy ?? (s.err ?? "")
        busyLabel.textColor = s.err == nil ? T.text3 : T.bad

        commitBtn.isEnabled = !s.rows.isEmpty && s.busy == nil
        commitBtn.title = s.rows.isEmpty ? "入账" : "入账 \(s.rows.count) 笔"

        list.list.clear()
        let rowW = max(200, bounds.width - 32)
        for r in s.rows {
            let v = MoluOrderLine(row: r, width: rowW)
            list.list.add(v, height: 50)
        }

        if s.review.isEmpty {
            foot.stringValue = s.rows.isEmpty ? "" : "没有需要核对的地方。"
            foot.textColor = T.text3
        } else {
            let head = s.review.prefix(3).map { "· " + $0.message }.joined(separator: "\n")
            foot.stringValue = "待核对 \(s.review.count) 条\n" + head
            foot.textColor = T.text2
        }
    }

    private func money(_ v: Double) -> String {
        String(format: "¥%.2f", (v * 100).rounded() / 100)
    }

    // 刻意不在 layout() 里重建行：MoluList.clear/add 会再触发一轮布局，
    // 边界条件没对上就是死循环（这页之前踩过）。行宽由 MoluList 自己按 bounds 排。
}

/// 一行订单：店名 + 明细（一行截断）+ 右侧金额与分类。
private final class MoluOrderLine: NSView {
    private let shop = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let amount = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")

    init(row: MoluOrderRow, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 50))
        wantsLayer = true
        layer?.backgroundColor = T.cardBg.cgColor
        layer?.cornerRadius = T.radiusSm
        layer?.borderWidth = 1
        layer?.borderColor = T.line.cgColor

        shop.stringValue = row.shop
        shop.font = T.font(12.5, .semibold)
        shop.textColor = T.text
        shop.lineBreakMode = .byTruncatingTail

        detail.stringValue = row.itemSummary
        detail.font = T.font(11)
        detail.textColor = T.text3
        detail.lineBreakMode = .byTruncatingTail

        amount.stringValue = String(format: "¥%.2f", (row.amount * 100).rounded() / 100)
        amount.font = T.font(13.5, .semibold)
        amount.textColor = row.pending > 0 ? T.bad : T.text
        amount.alignment = .right

        var bits: [String] = []
        if let d = row.date, d.count >= 10 { bits.append(String(d.suffix(5))) }
        bits.append(row.category)
        if row.pending > 0 { bits.append("先用后付") }
        if row.needsReview { bits.append("待核") }
        meta.stringValue = bits.joined(separator: " · ")
        meta.font = T.font(10.5)
        meta.textColor = T.text3
        meta.alignment = .right
        meta.lineBreakMode = .byTruncatingTail

        for v in [shop, detail, amount, meta] as [NSTextField] {
            v.translatesAutoresizingMaskIntoConstraints = true
            addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError("no nib") }

    override func layout() {
        super.layout()
        let w = bounds.width
        let right: CGFloat = 124
        shop.frame = NSRect(x: 12, y: 26, width: w - right - 20, height: 17)
        detail.frame = NSRect(x: 12, y: 8, width: w - right - 20, height: 15)
        amount.frame = NSRect(x: w - right - 4, y: 26, width: right, height: 17)
        meta.frame = NSRect(x: w - right - 4, y: 9, width: right, height: 14)
    }
}
