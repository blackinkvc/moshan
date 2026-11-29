import Foundation

/// 一块工作台：名字 + 卡片 id 列表。几何（位置/大小）留到 P1-b，
/// 这一版是「自适应网格 + 卡片顺序」，先把多块板跑通。
struct Board: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var cards: [String]

    static func make(name: String, cards: [String]) -> Board {
        Board(id: "b" + String(UUID().uuidString.prefix(8)).lowercased(), name: name, cards: cards)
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

    private func save() {
        let payload = Saved(boards: boards, active: active)
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
        onChange?()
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

    func add(_ card: String, to boardID: String) {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        guard !boards[i].cards.contains(card) else { return }
        boards[i].cards.append(card)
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
}
