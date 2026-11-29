import AppKit

/// 卡片网格：**6 列 × N 行**，卡片按 `(跨几列, 跨几行)` 占格子 —— 就是网页版 `<main>`
/// 那套 `grid-template-columns: repeat(6, minmax(0,1fr))` + `grid-auto-rows: 56px`。
///
/// 为什么不用 NSStackView 一行一行摆：那套只能做「一行两张、整行一张」，
/// 卡片宽度是行宽的 1/2 或 1/1，拖不出 3 列 4 列；而且同一行里高度不齐时下面全是空洞。
/// 网格用绝对定位算 frame，跨几列、跨几行都是纯算术，拖拽时还能直接改 frame 做实时预览
/// （不用中途重排，也就不会把正在拖的那张卡拆掉）。
@MainActor
final class CardGrid: NSView {

    /// 松手后算出来的新格子：(卡片 id, 跨几列, 跨几行)
    var onCommit: ((String, Int, Int) -> Void)?

    private(set) var boxes: [String: CardBox] = [:]
    private var ids: [String] = []
    private var geoms: [String: CardGeom] = [:]
    private var rowsOf: [String: Int] = [:]
    /// 整块网格应有的高度（外面那个纵向栈按它排版）
    private var contentHeight: CGFloat = 0
    private var lastLaidWidth: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: contentHeight)
    }

    override var isFlipped: Bool { true }

    /// 一列多宽。窗口太窄时按 `minColW` 兜底，宁可横向挤一点也别把卡片压成一条
    var colW: CGFloat {
        let usable = bounds.width - CGFloat(CardGridSpec.cols - 1) * T.gap
        return max(CardGridSpec.minColW, usable / CGFloat(CardGridSpec.cols))
    }

    var rowH: CGFloat { CardGridSpec.rowH }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    // MARK: - 摆放

    /// 按顺序紧凑排：每张卡从左上开始找第一个装得下的位置，装不下就往下挪一行。
    /// 这样删掉一张卡，后面的会自己补上来（跟网页版的自动紧凑一个道理）。
    private func pack() -> ([String: CGRect], CGFloat) {
        let cw = colW
        let cols = CardGridSpec.cols
        var occ: [[Bool]] = []
        func ensure(_ n: Int) {
            while occ.count < n { occ.append([Bool](repeating: false, count: cols)) }
        }
        func free(_ r: Int, _ c: Int, _ w: Int, _ h: Int) -> Bool {
            for rr in r..<(r + h) {
                for cc in c..<(c + w) where occ[rr][cc] { return false }
            }
            return true
        }

        var out: [String: CGRect] = [:]
        var bottom: CGFloat = 0
        for id in ids {
            let w = max(1, min(cols, geoms[id]?.w ?? 2))
            let h = max(1, min(CardGridSpec.maxRows, rowsOf[id] ?? CardRows.default(id)))
            var r = 0
            var done = false
            while !done {
                ensure(r + h)
                var c = 0
                while c + w <= cols {
                    if free(r, c, w, h) {
                        for rr in r..<(r + h) {
                            for cc in c..<(c + w) { occ[rr][cc] = true }
                        }
                        let rect = CGRect(x: CGFloat(c) * (cw + T.gap),
                                          y: CGFloat(r) * (rowH + T.gap),
                                          width: CGFloat(w) * cw + CGFloat(w - 1) * T.gap,
                                          height: CGFloat(h) * rowH + CGFloat(h - 1) * T.gap)
                        out[id] = rect
                        bottom = max(bottom, rect.maxY)
                        done = true
                        break
                    }
                    c += 1
                }
                if !done { r += 1 }
            }
        }
        return (out, bottom)
    }

    /// 把一张卡按当前几何摆好；返回整块网格应有的高度（BoardArea 拿它设约束）
    @discardableResult
    func apply(ids: [String], geoms: [String: CardGeom], rows: [String: Int], animated: Bool = false) -> CGFloat {
        self.ids = ids
        self.geoms = geoms
        self.rowsOf = rows
        let (rects, bottom) = pack()
        lastLaidWidth = bounds.width
        contentHeight = max(bottom, rowH)
        invalidateIntrinsicContentSize()
        for (id, box) in boxes {
            guard let r = rects[id] else { continue }
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    box.animator().frame = r
                }
            } else {
                box.frame = r
            }
        }
        return bottom
    }

    /// 单张卡拖完之后的落点（像素 → 格）：气泡读数、提交都用这一份
    func snap(pxW: CGFloat, pxH: CGFloat) -> (w: Int, rows: Int) {
        let stepX = colW + T.gap
        let stepY = rowH + T.gap
        let w = Int(((pxW + T.gap) / stepX).rounded())
        let h = Int(((pxH + T.gap) / stepY).rounded())
        return (max(1, min(CardGridSpec.cols, w)), max(1, min(CardGridSpec.maxRows, h)))
    }

    /// 一张卡按格子算出来的像素尺寸
    func size(w: Int, rows: Int) -> NSSize {
        NSSize(width: CGFloat(w) * colW + CGFloat(w - 1) * T.gap,
               height: CGFloat(rows) * rowH + CGFloat(rows - 1) * T.gap)
    }

    // MARK: - 卡片生命周期

    func adopt(_ box: CardBox, id: String) {
        boxes[id] = box
        addSubview(box)
    }

    func drop(_ id: String) {
        boxes[id]?.removeFromSuperview()
        boxes[id] = nil
    }

    /// 窗口宽度变了：列宽跟着变，重新算一遍
    override func layout() {
        super.layout()
        guard !ids.isEmpty, abs(bounds.width - lastLaidWidth) > 0.5 else { return }
        lastLaidWidth = bounds.width
        _ = apply(ids: ids, geoms: geoms, rows: rowsOf)
    }
}
