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
    /// 钉住的卡：id → 锁定格坐标。pack 时**先**给它们占位，其余卡绕开 ——
    /// 用户要的就是「别的卡怎么动，它都待在这个位置」。
    private var pinOf: [String: (c: Int, r: Int)] = [:]
    /// 整块网格应有的高度（外面那个纵向栈按它排版）
    private var contentHeight: CGFloat = 0
    private var lastLaidWidth: CGFloat = 0
    /// 宽度变了以后重算行数的口子（BoardArea 接上：简报展开段的换行数跟列宽有关，
    /// 窗口拉宽/收窄后要重新算卡高）。返回 nil 就沿用上一份 rowsOf。
    var rowsProvider: (() -> [String: Int]?)?

    /// 调整模式下的方格纸：点阵常显，导轨线一上手拖才淡进来
    private let paper = GridPaper()
    private let guides = GridGuides()
    private(set) var editing = false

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
        // 纸在最底下，卡片后来才 addSubview，自然压在它上面
        addSubview(paper)
        addSubview(guides)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    /// 进/出调整模式：方格纸淡进来（网页版 `body.editing` 时 `::before` 常显）。
    func setEditing(_ on: Bool) {
        guard editing != on else { return }
        editing = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            paper.animator().alphaValue = on ? 1 : 0
        }
        if !on { setGuides(false) }
    }

    /// 拖动中把导轨线淡进来 —— 网页版 `body.rszing` 干的就是这个。
    /// 平时只留点阵（安静），一上手就要准，线跟着淡入，松手淡出。
    func setGuides(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            guides.animator().alphaValue = on ? 1 : 0
        }
    }

    // MARK: - 摆放

    /// 按顺序紧凑排：每张卡从左上开始找第一个装得下的位置，装不下就往下挪一行。
    /// 这样删掉一张卡，后面的会自己补上来（跟网页版的自动紧凑一个道理）。
    ///
    /// **钉住的卡先占位**：它们待在存档里的那一格，别的卡只能从剩下的空格里找位置。
    /// 先放钉子再排其余，是因为后放的卡若占了钉子的位置，钉子就被挤走了 ——
    /// 顺序反过来才对（这也是「他固定在这个位置」的唯一实现方式）。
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
        func rect(_ c: Int, _ r: Int, _ w: Int, _ h: Int) -> CGRect {
            CGRect(x: CGFloat(c) * (cw + T.gap),
                   y: CGFloat(r) * (rowH + T.gap),
                   width: CGFloat(w) * cw + CGFloat(w - 1) * T.gap,
                   height: CGFloat(h) * rowH + CGFloat(h - 1) * T.gap)
        }

        var out: [String: CGRect] = [:]
        var bottom: CGFloat = 0

        // ① 钉子落位（位置被夹进 6 列之内：窗口怎么变，列数不变，只有列宽变）
        var pinned: [String: (c: Int, r: Int)] = [:]
        for id in ids {
            guard let p = pinOf[id], ids.contains(id) else { continue }
            let w = max(1, min(cols, geoms[id]?.w ?? 3))
            let h = max(1, min(CardGridSpec.maxRows, rowsOf[id] ?? CardRows.default(id)))
            let c = max(0, min(cols - w, p.c))
            let r = max(0, p.r)
            ensure(r + h)
            for rr in r..<(r + h) {
                for cc in c..<(c + w) { occ[rr][cc] = true }
            }
            let rc = rect(c, r, w, h)
            out[id] = rc
            pinned[id] = (c, r)
            bottom = max(bottom, rc.maxY)
        }

        // ② 其余卡按顺序找第一个空位
        for id in ids {
            if pinned[id] != nil { continue }
            let w = max(1, min(cols, geoms[id]?.w ?? 3))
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
                        let rc = rect(c, r, w, h)
                        out[id] = rc
                        bottom = max(bottom, rc.maxY)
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

    /// 这张卡现在占的是哪一格（点「钉住」时用它把 frame 反算成格坐标）。
    /// 拖到一半 frame 还跟手，也能算出最近的格。
    func cell(of id: String) -> (c: Int, r: Int) {
        guard let box = boxes[id] else { return (0, 0) }
        let stepX = colW + T.gap
        let stepY = rowH + T.gap
        return (max(0, min(CardGridSpec.cols - 1, Int((box.frame.minX / stepX).rounded()))),
                max(0, Int((box.frame.minY / stepY).rounded())))
    }

    /// 把一张卡按当前几何摆好；返回整块网格应有的高度（BoardArea 拿它设约束）
    ///
    /// `skip`：这张卡自己正被手拖着，frame 已经由 `CardBox` 按指尖设好了，
    /// 这里别去动它 —— 一动就跟手打架。
    /// `pins` 传 nil = 沿用上一次那份（窗口改宽时 layout 重排，
    /// 不该因为忘传就把钉子全拔了）。
    @discardableResult
    func apply(ids: [String], geoms: [String: CardGeom], rows: [String: Int],
               pins: [String: String]? = nil, animated: Bool = false,
               skip: String? = nil) -> CGFloat {
        self.ids = ids
        self.geoms = geoms
        self.rowsOf = rows
        if let pins {
            self.pinOf = [:]
            for (id, raw) in pins {
                let p = raw.split(separator: ",")
                guard p.count == 2, let c = Int(p[0]), let r = Int(p[1]) else { continue }
                pinOf[id] = (c, r)
            }
        }
        let (rects, bottom) = pack()
        lastLaidWidth = bounds.width
        setContentHeight(max(bottom, rowH))
        for (id, box) in boxes {
            guard id != skip, let r = rects[id] else { continue }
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
        layoutPaper()
        return bottom
    }

    /// 拖动中：只改「这张卡占几列几行」，让别的卡实时让位。
    ///
    /// 网页版 `setCardSize()` 每个 pointermove 都调一次 `resolveCollisions + applyPositions(true)`，
    /// 所以别的卡是**边拖边滑开**的，松手不会看到二次跳动 —— 这就是「丝滑」的来源。
    /// 这里照做：被拖的那张不动（skip），其余带 0.16s 缓动让位。
    func previewResize(id: String, w: Int, rows: Int) {
        geoms[id] = CardGeom(w: max(1, min(CardGridSpec.cols, w)),
                             h: max(0, min(CardGridSpec.maxRows, rows)))
        rowsOf[id] = max(1, min(CardGridSpec.maxRows, rows))
        let (rects, bottom) = pack()
        setContentHeight(max(bottom, rowH))
        for (other, box) in boxes where other != id {
            guard let r = rects[other], box.frame != r else { continue }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                box.animator().frame = r
            }
        }
        layoutPaper()
    }

    private func setContentHeight(_ h: CGFloat) {
        guard abs(h - contentHeight) > 0.5 else { return }
        contentHeight = h
        invalidateIntrinsicContentSize()
    }

    /// 纸和导轨铺满整个网格（含滚动出来的部分）
    private func layoutPaper() {
        let r = NSRect(x: 0, y: 0, width: bounds.width, height: max(contentHeight, bounds.height))
        if paper.frame != r { paper.frame = r }
        paper.colW = colW
        paper.rowH = rowH
        paper.gap = T.gap
        if guides.frame != r { guides.frame = r }
        guides.colW = colW
        guides.rowH = rowH
        guides.gap = T.gap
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

    var firstID: String? { ids.first }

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
        layoutPaper()
        guard !ids.isEmpty, abs(bounds.width - lastLaidWidth) > 0.5 else { return }
        lastLaidWidth = bounds.width
        if let fresh = rowsProvider?() { rowsOf = fresh }
        _ = apply(ids: ids, geoms: geoms, rows: rowsOf)
    }
}
