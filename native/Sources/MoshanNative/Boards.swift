import Foundation

/// 一块工作台：名字 + 卡片顺序 + 每张卡的尺寸。
/// 尺寸存成 `"2x300"` 这种字符串 —— **v2 起两个数都是「格」**：跨几列 × 跨几行
/// （6 列网格、行高 56）。v1 的旧存档里第一个数是「1=半宽 / 2=整行」、第二个数是像素，
/// 读进来时统一迁移一次（见 `migrate()`），用户看到的版面基本不动。
/// 之所以用字符串而不是嵌套结构：老存档里根本没有这个键，`[String: String]?`
/// 能直接兼容，不用写自定义 `init(from:)`。
struct Board: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var cards: [String]
    var sizes: [String: String]?
    /// 钉住的卡：id → `"列,行"`（0 起，6 列网格）。**位置锁定**——
    /// 别的卡增删 / 改大小重排时绕开这块，它自己不动；滚动照旧跟着走。
    var pins: [String: String]?

    static func make(name: String, cards: [String]) -> Board {
        Board(id: "b" + String(UUID().uuidString.prefix(8)).lowercased(), name: name, cards: cards)
    }
}

/// 一张卡在板上的几何：跨几列 × 跨几行（按 6 列网格算，单位都是「格」）
struct CardGeom: Equatable {
    var w: Int = 3
    /// 0 = 用这张卡自己的默认行数（`CardRows.default`）
    var h: Int = 0
}

/// 网格常量。照网页版的 `--row:56px` / `repeat(6,minmax(0,1fr))`：
/// 卡片的宽高都换成「跨几格」，同一行的卡要么一样高、要么差整数格，
/// 拖的时候也是整格跳 —— 不再有「190/300/420 三个档」那种半像素的中间态。
enum CardGridSpec {
    static let cols = 6
    static let rowH: CGFloat = 56
    static let maxRows = 40
    /// 一列最窄的兜底。网页版是 `minmax(0,1fr)` —— 列宽完全跟着窗口走、不留底，
    /// 但原生这边 1 列卡里还有文字，缩到 100 以下就只剩省略号了。
    /// 1354 宽的窗口（右栏展开）算下来每列约 132，所以底放在 110 不会顶到。
    static let minColW: CGFloat = 110
}

/// 卡片行数档位（右键菜单那三档，也是拖拽松手时吸附的目标）
enum CardH {
    static let compact = 3
    static let normal = 5
    static let tall = 8
    static let all: [Int] = [compact, normal, tall]
    /// 内容再少也留一行，免得一张空卡塌成一条线
    static let floor = 2
}

/// 每张卡的默认行数（没存过尺寸时用）。数值是「原来那版实测高度」换算出来的：
/// 旧版跟着内容走，工作流水约 336、别的约 190~270，换算成 56+14 一格就是下面这些。
enum CardRows {
    static let table: [String: Int] = [
        // —— 工作台 ——（对着网页版 448×488 这种比例定的，不再一律 4 格）
        // pocketwork 7 格：四排筛选 + 按天分组（两三组头）+ 六行，6 格塞不下 ——
        // 少一格 NSStackView 不会滚动，而是把最后一组头压扁成 0 高（2026-12-04 实测）。
        "pocketwork": 7, "hostwork": 7, "flowlog": 7,
        "moon": 6, "uptime": 6, "brief": 6, "aiplan": 8,
        "transfer": 6, "todo": 4, "event": 4, "diary": 4,
        "ledger": 5, "memo": 5, "collect": 6, "read": 5,
        "ops": 8, "svcgrid": 5, "trends": 5, "media": 4,
        "llmcost": 5, "apps": 4,
        // —— 巡检 ——（插件页会按内容自动量，这里只是下限）
        // 插件页是**整行宽**（865）布局，内容比工作台的 418 宽矮一半 ——
        // 高度按这个宽度定，否则底下空一大片（2026-12-04 对着截图一格一格调过）。
        "hwkpi": 6, "mspec": 5, "diskbrowse": 4, "inspLog": 6,
        "sysmap": 5, "fdocs": 4, "storm": 5, "hwproc": 8,
        "hwmemday": 5, "lifecyc": 6,
        // —— Agent 监控 ——
        "wbtasks": 4, "hwtask": 9, "hwtok": 4, "hwbill": 4, "hwptok": 4,
        "hwpsec": 5, "hwagent": 5, "hwprm": 5, "hwphr": 5,
        "hwlink": 5, "hwcal": 6, "hwhod": 5, "hwscreen": 5,
        "hwtime": 5, "hwhour": 5, "hwstrat": 5, "hwindex": 5,
    ]
    static let fallback = 5

    static func `default`(_ card: String) -> Int {
        max(CardH.floor, table[card] ?? fallback)
    }
}

/// 板清单落 UserDefaults。跟网页版那份（localStorage）暂时各存各的 ——
/// 网页版在浏览器里，Swift 进程读不到；等 P2 上服务端再合并。
@MainActor
final class BoardStore {
    private static let key = "moshan.boards.v1"

    /// 任何改动都调它，界面重建左栏
    var onChange: (() -> Void)?

    private(set) var boards: [Board] = []
    private(set) var active: String = ""

    var activeBoard: Board {
        boards.first { $0.id == active } ?? boards[0]
    }

    init() {
        load()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Saved.self, from: data),
           !saved.boards.isEmpty {
            boards = saved.boards.filter { !$0.id.isEmpty && !$0.name.isEmpty }
            active = saved.active
            // v1 → v2：老存档里 w 是「1=半宽 / 2=整行」、h 是像素，这里一次性换成格数
            if (saved.v ?? 1) < 2 { migrate() }
            if (saved.v ?? 1) < 3 { relayout() }
            // v3 → v4：只清「中台在做的事」这一张的存档高度。
            // 它从 6 格涨到 7 格（多了四排筛选），老存档把 6 顶着，新表不生效；
            // 整板 sizes 全清太粗暴 —— 只挑这一张。
            if (saved.v ?? 1) < 5 {
                for i in boards.indices { boards[i].sizes?["pocketwork"] = nil }
            }
            // v3 → v4：只清「中台在做的事」这一张的存档高度。
            // 它从 6 格涨到 7 格（多了四排筛选），老存档把 6 顶着，新表不生效；
            // 整板 sizes 全清太粗暴 —— 只挑这一张。
            // v5 → v6：每日简报补了工具行（日期 / 重建 / 发微信），五段又改成一卡一段，
            // 6 格才装得下 —— 老存档把 5 格顶着，最后一整段会被切在框外。只清这一张。
            if (saved.v ?? 1) < 6 {
                for i in boards.indices { boards[i].sizes?["brief"] = nil }
            }
            // v6 → v7：文件传输助手从「存图的待整理清单」改成真正的对话窗
            // （卡头条数 + 日期分隔 + 微信式气泡 + 能发），5 格装不下一屏对话。只清这一张。
            if (saved.v ?? 1) < 7 {
                for i in boards.indices { boards[i].sizes?["transfer"] = nil }
            }
            // v7 → v8：AI 工作计划补了网页版那三件（工具行 / 左下折叠箭头 / 贴底收件箱），
            // 5 格只够画四行项目 + 一条紫进度条。整版重做，给 8 格（546）。只清这一张。
            if (saved.v ?? 1) < 8 {
                for i in boards.indices { boards[i].sizes?["aiplan"] = nil }
            }
            // v8 → v9：系统巡检从「一句话空卡」改成网页版那一整套（服务胶囊 + 三个
            // 折叠段 + 巡检日志入口 + 使用报告），5 格只够画胶囊。只清这一张的高度。
            if (saved.v ?? 1) < 9 {
                for i in boards.indices { boards[i].sizes?["ops"] = nil }
            }
            // v9 → v10：Token 价格追踪从「两行价格 + 底栏」补成网页版那五行键值
            // （最低价/回本点/核验/价格史/平台）+ 冲突行 + 入口，4 格（266）装不下。只清这一张。
            if (saved.v ?? 1) < 10 {
                for i in boards.indices { boards[i].sizes?["llmcost"] = nil }
            }
            // v10 → v11：机器规格的「硬件」档从 7 行竖排文字改成网页版那张表
            // （芯片方块 + 两列键值 + 显示器 + 三颗入口），4 格（266）装不下。只清这一张。
            if (saved.v ?? 1) < 11 {
                for i in boards.indices { boards[i].sizes?["mspec"] = nil }
            }
            // v11 → v12：巡检日志从「四格数字 + 一句全绿」改成网页版那套
            // （常驻状态 + 中断条 + 每轮一条的流水），4 格（266）只够画三条流水。只清这一张。
            if (saved.v ?? 1) < 12 {
                for i in boards.indices { boards[i].sizes?["inspLog"] = nil }
            }
            // v12 → v13：风暴看门狗从「三行小字」改成网页版那张（狗 + 大数字 + 空状态/风暴流水），
            // 4 格（266）只够摆一行，留不出一条像样的空白区。只清这一张。
            if (saved.v ?? 1) < 13 {
                for i in boards.indices { boards[i].sizes?["storm"] = nil }
            }
            // v13 → v14：进程消耗从「四行条形」改成网页版那四段（维度排 + 五线时序图
            // + 十行带图标的排行 + 口径脚注），4 格（266）连图都摆不下。只清这一张。
            if (saved.v ?? 1) < 14 {
                for i in boards.indices { boards[i].sizes?["hwproc"] = nil }
            }
            // v14 → v15：新增「中台使用」卡（2026-12-17），补到月相后面；
            // 新卡没有存档高度，一并清掉（防止用户旧存档里恰有同名尺寸）。
            if (saved.v ?? 1) < 15 {
                for i in boards.indices {
                    boards[i].sizes?["uptime"] = nil
                    var cards = boards[i].cards
                    guard !cards.contains("uptime") else { continue }
                    let at = cards.firstIndex(of: "moon").map { $0 + 1 } ?? min(2, cards.count)
                    cards.insert("uptime", at: min(at, cards.count))
                    boards[i].cards = cards
                }
            }
        }
        if boards.isEmpty {
            boards = [Board(id: "b1", name: "工作台", cards: CardCatalog.defaultBoardCards)]
        }
        if !boards.contains(where: { $0.id == active }) {
            active = boards[0].id
        }
        save()
    }

    private struct Saved: Codable {
        var boards: [Board]
        var active: String
        /// 存档版本：1 = 两栏 + 像素高度（旧），2 = 6 列 × N 行（现在）
        var v: Int?
    }

    /// v1 → v2。换算规则：
    /// · 宽度：旧 `1`（半宽）≈ 现在的 2 列，旧 `2`（整行）= 现在的 6 列；
    /// · 高度：旧像素 → 行数 = round((px + gap) / (rowH + gap))，0（跟着内容）保持 0。
    /// 换算完立刻落盘，之后不再跑第二遍。
    private func migrate() {
        let step = CardGridSpec.rowH + T.gap
        for i in boards.indices {
            guard var sizes = boards[i].sizes else { continue }
            for (card, raw) in sizes {
                let parts = raw.split(separator: "x")
                guard parts.count == 2, let wOld = Int(parts[0]), let hOld = Double(parts[1]) else { continue }
                let w = wOld <= 1 ? 2 : CardGridSpec.cols
                let h = hOld > 0 ? max(1, min(CardGridSpec.maxRows, Int(((CGFloat(hOld) + T.gap) / step).rounded()))) : 0
                sizes[card] = "\(w)x\(h)"
            }
            boards[i].sizes = sizes
        }
    }

    /// v2 → v3（2026-12-04）：卡片从 2 列（274 宽）改成 3 列（418 宽），高度整档重排，
    /// 顺手把原生一直没摆的月相 / 每日简报 / AI 工作计划补到「Agent 监控」后面。
    /// 尺寸一律清空 —— 用户手拖过的版面这次会被新版式覆盖，这是刻意的一次性重排。
    private func relayout() {
        let extra = ["moon", "brief", "aiplan"]
        for i in boards.indices {
            boards[i].sizes = nil
            var cards = boards[i].cards
            var at = cards.firstIndex(of: "hostwork").map { $0 + 1 } ?? min(3, cards.count)
            for id in extra where !cards.contains(id) {
                cards.insert(id, at: min(at, cards.count))
                at += 1
            }
            boards[i].cards = cards
        }
    }

    /// `notify: false` = 只落盘、不重画。改高度时用得上：
    /// 一旦触发 onChange，BoardArea 会把卡片整个重建，正在跑的高度动画就被换掉了（看着像直接跳）。
    private func save(notify: Bool = true) {
        let payload = Saved(boards: boards, active: active, v: 15)
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
        if notify { onChange?() }
    }

    func select(_ id: String) {
        guard boards.contains(where: { $0.id == id }) else { return }
        active = id
        save()
    }

    @discardableResult
    func create() -> Board? {
        guard boards.count < 12 else { return nil }
        var n = boards.count + 1
        let names = Set(boards.map(\.name))
        while names.contains("工作台\(n)") { n += 1 }
        let b = Board.make(name: "工作台\(n)", cards: [])
        boards.append(b)
        active = b.id
        save()
        return b
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[i].name = String(trimmed.prefix(24))
        save()
    }

    func duplicate(_ id: String) {
        guard boards.count < 12, let src = boards.first(where: { $0.id == id }) else { return }
        var copy = Board.make(name: String((src.name + " 副本").prefix(24)), cards: src.cards)
        copy.id = "b" + String(UUID().uuidString.prefix(8)).lowercased()
        boards.append(copy)
        save()
    }

    func delete(_ id: String) {
        guard boards.count > 1, let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards.remove(at: i)
        if active == id { active = boards[0].id }
        save()
    }

    // MARK: - 卡片归属

    func cards(of id: String) -> [String] {
        boards.first { $0.id == id }?.cards ?? []
    }

    /// 设置里那颗「新卡片默认高度」（磅值，0 = 跟着内容）
    static let defaultHeightKey = "moshan.cardDefaultH"

    func add(_ card: String, to boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        guard !boards[i].cards.contains(card) else { return }
        boards[i].cards.append(card)
        // 设置里选过「新卡片默认行数」的话，新加进来的卡直接用那一档。
        // 没选（0）就什么都不写，走 CardRows.default。
        let d = UserDefaults.standard.double(forKey: Self.defaultHeightKey)
        if d > 0 {
            var sizes = boards[i].sizes ?? [:]
            let w = Self.wideByDefault.contains(card) ? CardGridSpec.cols : 2
            sizes[card] = "\(w)x\(Self.rowsFromSetting(d))"
            boards[i].sizes = sizes
        }
        save()
    }

    func remove(_ card: String, from boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        boards[i].cards.removeAll { $0 == card }
        boards[i].pins?[card] = nil      // 卡没了，钉子不能留着 —— 加回来时不该还是钉着的
        save()
    }

    // MARK: - 钉住

    /// 钉住的卡 → 格坐标（`"列,行"`）。网格先给它们占位，其余卡绕开排。
    func pins(of boardID: String) -> [String: String] {
        boards.first { $0.id == boardID }?.pins ?? [:]
    }

    func isPinned(_ card: String, in boardID: String) -> Bool {
        boards.first { $0.id == boardID }?.pins?[card] != nil
    }

    /// 钉在「它现在待的那一格」——点钉住时由网格按 frame 反算好坐标传进来
    func pin(_ card: String, at cell: (c: Int, r: Int), in boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        var p = boards[i].pins ?? [:]
        p[card] = "\(max(0, cell.c)),\(max(0, cell.r))"
        boards[i].pins = p
        // notify: false —— 钉住只重排一次（调用方 local apply），不走整板重建
        save(notify: false)
    }

    /// 拔钉：位置交回自动紧凑
    func unpin(_ card: String, in boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        boards[i].pins?[card] = nil
        save(notify: false)
    }

    /// 拖动钉住的卡：位置跟着它走（松手时落新的格）
    func movePin(_ card: String, to cell: (c: Int, r: Int), in boardID: String) {
        guard isPinned(card, in: boardID) else { return }
        pin(card, at: cell, in: boardID)
    }

    func move(_ card: String, by delta: Int, in boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }),
              let from = boards[i].cards.firstIndex(of: card) else { return }
        let to = from + delta
        guard boards[i].cards.indices.contains(to) else { return }
        boards[i].cards.swapAt(from, to)
        save()
    }

    /// 板上没有的卡 = 可加的卡（顺序按默认目录，删掉的卡也能加回来）
    func available(for boardID: String) -> [String] {
        let has = Set(cards(of: boardID))
        var out = CardCatalog.defaultBoardCards.filter { !has.contains($0) }
        for id in CardCatalog.titles.keys where !has.contains(id) && !out.contains(id) {
            out.append(id)
        }
        return out
    }

    // MARK: - 卡片尺寸

    /// 整宽更好看的几张：默认就跨两列（网页版「工作流水」也是整宽一张）
    static let wideByDefault: Set<String> = ["flowlog"]

    private static func parse(_ raw: String?) -> CardGeom? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { return nil }
        return CardGeom(w: max(1, min(CardGridSpec.cols, w)),
                        h: max(0, min(CardGridSpec.maxRows, h)))
    }

    func geom(_ card: String, in boardID: String) -> CardGeom {
        if let g = Self.parse(boards.first { $0.id == boardID }?.sizes?[card]) { return g }
        return CardGeom(w: Self.wideByDefault.contains(card) ? CardGridSpec.cols : 3, h: 0)
    }

    /// 这张卡有没有定过尺寸（工作台首次排版的「按内容定高」只动没定过的）
    func hasSize(_ card: String, in boardID: String) -> Bool {
        boards.first { $0.id == boardID }?.sizes?[card] != nil
    }

    /// 实际行数：存档里 0 就取这张卡的默认行数
    func rows(_ card: String, in boardID: String) -> Int {
        let g = geom(card, in: boardID)
        return g.h > 0 ? max(CardH.floor, g.h) : CardRows.default(card)
    }

    /// 设置里那一档存的是行数；老版本存的是像素（>40 一律当像素换算）
    private static func rowsFromSetting(_ d: Double) -> Int {
        if d <= 0 { return 0 }
        if d > Double(CardGridSpec.maxRows) {
            let step = CardGridSpec.rowH + T.gap
            return max(1, min(CardGridSpec.maxRows, Int(((CGFloat(d) + T.gap) / step).rounded())))
        }
        return max(1, min(CardGridSpec.maxRows, Int(d.rounded())))
    }

    func geoms(for boardID: String) -> [String: CardGeom] {
        var out: [String: CardGeom] = [:]
        for id in cards(of: boardID) { out[id] = geom(id, in: boardID) }
        return out
    }

    private func writeGeom(_ card: String, _ g: CardGeom, in boardID: String, notify: Bool = true) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        var sizes = boards[i].sizes ?? [:]
        sizes[card] = "\(max(1, min(CardGridSpec.cols, g.w)))x\(max(0, min(CardGridSpec.maxRows, g.h)))"
        boards[i].sizes = sizes
        save(notify: notify)
    }

    /// 跨几列（1…6）
    func setWidth(_ card: String, to w: Int, in boardID: String) {
        var g = geom(card, in: boardID)
        g.w = max(1, min(CardGridSpec.cols, w))
        writeGeom(card, g, in: boardID)
    }

    /// 拖拽松手一次落定：列 + 行一起写，只落一次盘、只重排一次
    func setGeom(_ card: String, w: Int, rows: Int, in boardID: String) {
        var g = geom(card, in: boardID)
        g.w = max(1, min(CardGridSpec.cols, w))
        g.h = g.h == 0 && rows == CardRows.default(card) ? 0 : max(1, min(CardGridSpec.maxRows, rows))
        writeGeom(card, g, in: boardID)
    }

    /// 行数（右键菜单三档）。默认不重画 —— 调用方自己用动画过渡，
    /// 视觉上才是「拉了一下」而不是「跳了一下」。
    func setRows(_ card: String, to rows: Int, in boardID: String, notify: Bool = false) {
        var g = geom(card, in: boardID)
        g.h = max(0, min(CardGridSpec.maxRows, rows))
        writeGeom(card, g, in: boardID, notify: notify)
    }
}

/// 插件页（巡检 / Agent 监控 / 智能设备）自己的卡片几何。
///
/// 为什么不复用 `BoardStore`：插件页的卡片是**固定的一批**（`cardIDs`），没有「加/删」，
/// 也不该混进某块工作台的版式里 —— 换个思路，它就是「这一页上每张卡多大」，
/// 跟板无关。所以另存一个键，格式跟板上那份一样（`"6:4"` = 跨 6 列 4 行）。
///
/// 存在本机 UserDefaults：插件页不是共享内容，尺寸属于「这台机器看得顺不顺眼」。
@MainActor
enum PluginLayout {
    static func key(_ page: String) -> String { "moshan.pluginGeom.\(page)" }

    /// 版面版本。改动默认行数表（`CardRows.table`）时 +1 ——
    /// 老存档里那批「2 行 / 3 行」的小高度会把新表顶掉，卡里的正文就又被切了。
    /// 每次升版把三个插件页的存档清一次，下次进来按新表重排。
    private static let version = 11
    private static let vkey = "moshan.pluginGeomV"

    static func load(_ page: String) -> [String: CardGeom] {
        let seen = UserDefaults.standard.integer(forKey: vkey)
        if seen < version {
            for p in ["InspectPage", "HostworkPage", "DevicesPage"] {
                UserDefaults.standard.removeObject(forKey: key(p))
            }
            UserDefaults.standard.set(version, forKey: vkey)
        }
        let raw = UserDefaults.standard.dictionary(forKey: key(page)) as? [String: String] ?? [:]
        var out: [String: CardGeom] = [:]
        for (id, s) in raw {
            let p = s.split(separator: ":")
            guard p.count == 2, let w = Int(p[0]), let h = Int(p[1]) else { continue }
            out[id] = CardGeom(w: max(1, min(CardGridSpec.cols, w)),
                               h: max(0, min(CardGridSpec.maxRows, h)))
        }
        return out
    }

    static func save(_ page: String, _ g: [String: CardGeom]) {
        var raw: [String: String] = [:]
        for (id, geom) in g {
            raw[id] = "\(max(1, min(CardGridSpec.cols, geom.w))):\(max(0, min(CardGridSpec.maxRows, geom.h)))"
        }
        UserDefaults.standard.set(raw, forKey: key(page))
    }

    /// 没存过 → 整行宽 + 这张卡在工作台上的默认行数（同一张卡两处高度一致）
    static func geom(_ id: String, _ g: [String: CardGeom]) -> CardGeom {
        g[id] ?? CardGeom(w: CardGridSpec.cols, h: 0)
    }
}
