import Foundation

/// 一块工作台：名字 + 卡片顺序 + 每张卡的尺寸。
/// 尺寸存成 `"2x300"`（跨 2 列、最小高 300），缺省 = 1 列 / 自适应高度。
/// 之所以用字符串而不是嵌套结构：老存档里根本没有这个键，`[String: String]?`
/// 能直接兼容，不用写自定义 `init(from:)`。
struct Board: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var cards: [String]
    var sizes: [String: String]?

    static func make(name: String, cards: [String]) -> Board {
        Board(id: "b" + String(UUID().uuidString.prefix(8)).lowercased(), name: name, cards: cards)
    }
}

/// 一张卡在板上的几何：跨几列 + 最小高度（0 = 跟着内容走）
struct CardGeom: Equatable {
    var w: Int = 1
    var h: CGFloat = 0
}

/// 卡片高度的档位（右键菜单里那三档，也是拖拽松手时吸附的目标）
enum CardH {
    static let compact: CGFloat = 220
    static let normal: CGFloat = 300
    static let tall: CGFloat = 420
    static let all: [CGFloat] = [compact, normal, tall]
    /// 内容再少也留这么高，免得一张空卡塌成一条线
    static let floor: CGFloat = 190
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
        }
        if boards.isEmpty {
            boards = [Board(id: "b1", name: "工作台", cards: CardCatalog.defaultBoardCards)]
        }
        if !boards.contains(where: { $0.id == active }) {
            active = boards[0].id
        }
        save()
    }

    private struct Saved: Codable { var boards: [Board]; var active: String }

    /// `notify: false` = 只落盘、不重画。改高度时用得上：
    /// 一旦触发 onChange，BoardArea 会把卡片整个重建，正在跑的高度动画就被换掉了（看着像直接跳）。
    private func save(notify: Bool = true) {
        let payload = Saved(boards: boards, active: active)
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
        // 设置里选过「新卡片默认高度」的话，新加进来的卡直接用那一档。
        // 没选（0）就什么都不写，跟以前一样跟着内容走。
        let d = UserDefaults.standard.double(forKey: Self.defaultHeightKey)
        if d > 0 {
            var sizes = boards[i].sizes ?? [:]
            sizes[card] = "\(Self.wideByDefault.contains(card) ? 2 : 1)x\(Int(d))"
            boards[i].sizes = sizes
        }
        save()
    }

    func remove(_ card: String, from boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        boards[i].cards.removeAll { $0 == card }
        save()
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
        guard parts.count == 2, let w = Int(parts[0]), let h = Double(parts[1]) else { return nil }
        return CardGeom(w: max(1, w), h: max(0, CGFloat(h)))
    }

    func geom(_ card: String, in boardID: String) -> CardGeom {
        if let g = Self.parse(boards.first { $0.id == boardID }?.sizes?[card]) { return g }
        return CardGeom(w: Self.wideByDefault.contains(card) ? 2 : 1, h: 0)
    }

    func geoms(for boardID: String) -> [String: CardGeom] {
        var out: [String: CardGeom] = [:]
        for id in cards(of: boardID) { out[id] = geom(id, in: boardID) }
        return out
    }

    private func writeGeom(_ card: String, _ g: CardGeom, in boardID: String, notify: Bool = true) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        var sizes = boards[i].sizes ?? [:]
        sizes[card] = "\(max(1, g.w))x\(Int(g.h.rounded()))"
        boards[i].sizes = sizes
        save(notify: notify)
    }

    /// 宽度档位：1 = 一栏，2 = 整行（窗口太窄时由 BoardArea 自己降到 1）
    func setWidth(_ card: String, to w: Int, in boardID: String) {
        var g = geom(card, in: boardID)
        g.w = w
        writeGeom(card, g, in: boardID)
    }

    /// 高度：0 = 自适应（跟着内容），其余是最小高度磅值。
    /// 默认不重画 —— 调用方自己用 CardBox 的动画过渡，视觉上才是「拉了一下」而不是「跳了一下」。
    func setHeight(_ card: String, to h: CGFloat, in boardID: String, notify: Bool = false) {
        var g = geom(card, in: boardID)
        g.h = h
        writeGeom(card, g, in: boardID, notify: notify)
    }
}
