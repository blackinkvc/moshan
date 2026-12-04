import AppKit
import ObjectiveC

/// 卡内「栏目」构件（2026-12-04）。
///
/// 起因：网页版一张卡里有筛选胶囊、分组小标题（今天 / 昨天 + 条数）、
/// 彩色插件标签 + 两行条目（标题 / 灰色链接）、底部汇总条；原生这边
/// 只有几行同色同字号的纯文字。数据是同一份，看上去却像「没做完」。
///
/// 这里把这四件做成公用件，所有卡共用 —— 以后加新卡也照这套拼，
/// 不再一张卡一种排版。

// MARK: - 插件标签

/// 圆角小标签：浅底 + 同色字，比 `MChip` 轻一档（不可点，只用来认「这是谁干的」）。
@MainActor
func tagView(_ text: String, tone: NSColor) -> NSView {
    let l = tx(text, size: 9.5, color: tone)
    l.setContentHuggingPriority(.required, for: .horizontal)
    let box = NSView()
    box.wantsLayer = true
    box.layer?.backgroundColor = tone.withAlphaComponent(0.11).cgColor
    box.layer?.borderColor = tone.withAlphaComponent(0.20).cgColor
    box.layer?.borderWidth = 0.5
    box.layer?.cornerRadius = 4
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(l)
    l.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 5),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5),
        l.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
        l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        box.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
        box.heightAnchor.constraint(equalToConstant: 15),
    ])
    box.setContentHuggingPriority(.required, for: .horizontal)
    box.setContentCompressionResistancePriority(.required, for: .horizontal)
    return box
}

/// 插件 id → 人话。工作流水 / 分组统计都用它。
let pluginCN: [String: String] = [
    "pocket": "口袋", "gallery": "看图", "reader": "阅读", "media": "影音",
    "inspect": "巡检", "follow": "关注", "review": "评审", "llmcost": "算价",
    "nest": "虫巢", "molu": "墨录", "transfer": "传输", "trends": "趋势",
    "devices": "设备", "work": "中台", "ai": "AI", "apps": "应用",
    "brief": "简报", "moon": "月相", "ops": "巡检", "sys": "系统",
]

// MARK: - 分组小标题

/// 「今天 ······ 1 条」这种小节头。分组是网页版最明显的栏目感来源。
@MainActor
func groupHead(_ title: String, _ count: String = "") -> NSView {
    let l = tx(title, size: 10, weight: .medium, color: T.text3)
    let r = tx(count, size: 9.5, color: T.text3, mono: true)
    let row = hstack([l, spacer(), r], spacing: 6)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 17).isActive = true
    return row
}

// MARK: - 两行条目

/// 一条流水 / 一条记录：`[标签] 标题 ×N ····· 12:30` + 第二行灰色副文本。
///
/// 行高按内容走（没副文本 20、有副文本 34），所以同一条卡里混排不乱。
@MainActor
final class EntryRow: NSView {
    init(plugin: String?, title: String, sub: String? = nil,
         right: String = "", count: Int = 0,
         tone: NSColor? = nil, titleTint: NSColor? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let ink = tone ?? Who.color(pluginCN[plugin ?? ""] ?? (plugin ?? ""))
        var top: [NSView] = []
        if let plugin, !plugin.isEmpty {
            top.append(tagView(pluginCN[plugin] ?? plugin, tone: ink))
        }
        // 标题吃掉剩余宽度：长标题截尾，不被右侧时间挤成两行
        let t = tx(title, size: 11.5, color: titleTint ?? T.text2, lines: 1)
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        top.append(t)
        if count > 1 {
            top.append(tx("×\(count)", size: 9.5, color: ink, mono: true))
        }
        top.append(spacer())
        if !right.isEmpty {
            top.append(tx(right, size: 9.5, color: T.text3, mono: true))
        }
        var rows: [NSView] = [hstack(top, spacing: 6)]
        if let sub, !sub.isEmpty {
            let s = tx(sub, size: 10, color: T.text3, lines: 1)
            s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            rows.append(s)
        }
        let col = VStackFill(rows, spacing: 2)
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: leadingAnchor),
            col.trailingAnchor.constraint(equalTo: trailingAnchor),
            col.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            col.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
}

// MARK: - 底部汇总条

/// 卡片最底下那条：左边一句说明，右边「展开全部 N 条」。
/// 网页版每张列表卡的收尾都是这一条，原生缺了它就"戛然而止"。
@MainActor
func footBar(_ left: String, right: String = "") -> NSView {
    let l = tx(left, size: 9.5, color: T.text3, lines: 1)
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    var views: [NSView] = [l, spacer()]
    if !right.isEmpty {
        views.append(tx(right + " ›", size: 9.5, color: T.accent))
    }
    let row = hstack(views, spacing: 6)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
    return row
}

// MARK: - 胶囊行（静态展示）

/// 一排「全部 61 / 口袋 6 / 影音 2」的胶囊，第一颗（全部）实心。
///
/// 没用 `MChips`：那套会在**布局宽度还是 0 的瞬间**把整排芯片判成放不下、
/// 全设成 `isHidden`，之后宽度回来了也不再复检 —— 工作台那张卡上整排胶囊
/// 直接消失（2026-12-04 实测）。这里改成固定高度 + 右端裁剪：
/// 宁可最后一颗被切掉半颗，也不能整排不见。
@MainActor
func statChips(_ items: [(String, String, Int)],
               dots: [String: NSColor] = [:]) -> NSView {
    var views: [NSView] = []
    for (i, it) in items.enumerated() {
        let tone = dots[it.0] ?? T.accent
        let text = it.1 + (it.2 > 0 ? " \(it.2)" : "")
        views.append(chipView(text, tone: tone, on: i == 0))
    }
    let row = hstack(views, spacing: 4)
    row.translatesAutoresizingMaskIntoConstraints = false
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.wantsLayer = true
    box.layer?.masksToBounds = true
    box.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: box.leadingAnchor),
        row.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        box.heightAnchor.constraint(equalToConstant: 20),
    ])
    let fit = row.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor)
    fit.priority = .defaultHigh
    fit.isActive = true
    return box
}

/// 一颗胶囊：选中是实心底 + 白字，没选是浅底 + 同色字。
@MainActor
func chipView(_ text: String, tone: NSColor, on: Bool) -> NSView {
    let l = tx(text, size: 10, color: on ? .white : tone, mono: true)
    l.setContentHuggingPriority(.required, for: .horizontal)
    let box = NSView()
    box.wantsLayer = true
    box.layer?.backgroundColor = (on ? tone : tone.withAlphaComponent(0.10)).cgColor
    box.layer?.cornerRadius = 9
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(l)
    l.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
        l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
        l.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        box.heightAnchor.constraint(equalToConstant: 19),
    ])
    box.setContentHuggingPriority(.required, for: .horizontal)
    box.setContentCompressionResistancePriority(.required, for: .horizontal)
    return box
}

// MARK: - 可点胶囊行 / 搜索框

/// 一行**能点**的胶囊（tab、筛选条、视图切换都用它）。
///
/// `statChips` 是纯展示的（数数用），这一个是控件：点谁就把 key 交给回调。
/// 内部每一颗都用 `TapBox` 包一层 —— `NSTextField` 当标签时会自己吃掉
/// mouseDown，不包的话点字没反应、只有点空白才行。
@MainActor
func pickRow(_ items: [(String, String)], current: String,
             dots: [String: NSColor] = [:], height: CGFloat = 20,
             onPick: @escaping (String) -> Void) -> NSView {
    var views: [NSView] = []
    for it in items {
        let tone = dots[it.0] ?? T.accent
        let inner = chipView(it.1, tone: tone, on: it.0 == current)
        let box = TapBox()
        box.onTap = { onPick(it.0) }
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)
        inner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            inner.topAnchor.constraint(equalTo: box.topAnchor),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        views.append(box)
    }
    let row = hstack(views, spacing: 4)
    let shell = NSView()
    shell.translatesAutoresizingMaskIntoConstraints = false
    shell.wantsLayer = true
    shell.layer?.masksToBounds = true
    shell.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: shell.leadingAnchor),
        row.centerYAnchor.constraint(equalTo: shell.centerYAnchor),
        shell.heightAnchor.constraint(equalToConstant: height),
    ])
    let fit = row.trailingAnchor.constraint(lessThanOrEqualTo: shell.trailingAnchor)
    fit.priority = .defaultHigh
    fit.isActive = true
    return shell
}

/// 只负责接点击的透明盒子。
@MainActor
final class TapBox: NSView {
    var onTap: (() -> Void)?
    override func mouseDown(with e: NSEvent) { onTap?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    /// 子视图（文字标签）会把事件抢走，这里统一收回自己
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return bounds.contains(p) ? self : nil
    }
}

/// 卡片里的搜索框：带放大镜、无边框、**边敲边过滤**（不等回车）。
///
/// 网页版那颗 `#wlSearch` 就是这样。原生不能每敲一个字就整板重建 ——
/// 那样输入框会失焦、第二个字打在空处。所以调用方只重填列表容器，不动输入框。
@MainActor
final class SearchBox: NSView {
    private let field = NSSearchField()
    private let sink = SearchSink()

    init(placeholder: String, text: String = "",
         onChange: @escaping (String) -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = T.card2.cgColor
        layer?.cornerRadius = 7

        field.placeholderString = placeholder
        field.stringValue = text
        field.font = T.font(10.5)
        field.textColor = T.text
        field.controlSize = .small
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.sendsWholeSearchString = false       // 每次改动都回调
        field.sendsSearchStringImmediately = true
        field.translatesAutoresizingMaskIntoConstraints = false
        sink.onChange = onChange
        field.delegate = sink
        addSubview(field)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("no nib") }
}

@MainActor
private final class SearchSink: NSObject, NSSearchFieldDelegate {
    var onChange: ((String) -> Void)?
    func controlTextDidChange(_ n: Notification) {
        guard let f = n.object as? NSTextField else { return }
        onChange?(f.stringValue)
    }
}

// MARK: - 输入行（卡内直接写一条）

/// 卡片底部的输入行：圆角输入框 + 一颗主色小按钮。
///
/// 网页版的「行程 / 备忘 / 传输」卡里都能直接写一条，原生原来只有列表 ——
/// 想加东西得点开侧栏。这里补一个够用的输入行：回车或点按钮都提交，
/// 提交后自己清空。
@MainActor
func inputRow(placeholder: String, action: String,
              onSubmit: @escaping (String) -> Void) -> NSView {
    let box = NSView()
    box.wantsLayer = true
    box.layer?.backgroundColor = T.card2.cgColor
    box.layer?.cornerRadius = 8
    box.layer?.borderWidth = 0.5
    box.layer?.borderColor = T.line.cgColor
    box.translatesAutoresizingMaskIntoConstraints = false

    let field = NSTextField()
    field.placeholderString = placeholder
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = T.font(11)
    field.textColor = T.text
    field.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(field)

    let btn = NSButton(title: action, target: nil, action: nil)
    btn.bezelStyle = .inline
    btn.isBordered = false
    btn.wantsLayer = true
    btn.layer?.backgroundColor = T.accent.cgColor
    btn.layer?.cornerRadius = 6
    btn.attributedTitle = NSAttributedString(string: action, attributes: [
        .font: T.font(10.5, .semibold), .foregroundColor: NSColor.white
    ])
    btn.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(btn)

    // 回车提交：NSTextField 的 action 就是回车触发的
    final class Sink: NSObject {
        var fire: (() -> Void)?
        @objc func go() { fire?() }
    }
    let sink = Sink()
    sink.fire = {
        let t = field.stringValue
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        field.stringValue = ""
        onSubmit(t)
    }
    field.target = sink
    field.action = #selector(Sink.go)
    btn.target = sink
    btn.action = #selector(Sink.go)
    // sink 得活着：挂到按钮上（NSButton 的 target 是 weak，这里借用关联对象）
    objc_setAssociatedObject(btn, "moshan.inputSink", sink, .OBJC_ASSOCIATION_RETAIN)

    NSLayoutConstraint.activate([
        box.heightAnchor.constraint(equalToConstant: 30),
        field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
        field.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        field.trailingAnchor.constraint(equalTo: btn.leadingAnchor, constant: -6),
        btn.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
        btn.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        btn.widthAnchor.constraint(equalToConstant: 44),
        btn.heightAnchor.constraint(equalToConstant: 22),
    ])
    return box
}

// MARK: - 月相

enum Moon {
    static let synodic = 29.530588853
    /// 2000-01-06 18:14 UTC 的新月
    static let ref = Date(timeIntervalSince1970: 947182440)

    static func age(_ d: Date = Date()) -> Double {
        var a = (d.timeIntervalSince(ref) / 86400).truncatingRemainder(dividingBy: synodic)
        if a < 0 { a += synodic }
        return a
    }
    static func phase(_ d: Date = Date()) -> Double { age(d) / synodic }
    static func lit(_ d: Date = Date()) -> Double { (1 - cos(2 * .pi * phase(d))) / 2 }

    static let names = ["新月", "娥眉月", "上弦月", "盈凸月", "满月", "亏凸月", "下弦月", "残月"]
    static func name(_ d: Date = Date()) -> String {
        names[Int((phase(d) * 8 + 0.5).rounded(.down)) % 8]
    }
}

/// 月历：七列，每格一颗小月相 + 日期。
/// 网页版月相卡就是这一张（原生原来只有三行字，下面空一大片）。
@MainActor
final class MoonGrid: NSView {
    /// 只看当月，不翻页 —— 翻月要重排整块板，先不接。
    var month: Date = Date()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 让月历吃掉卡片多出来的高度（卡高是整档，内容常常差半格）
        setContentHuggingPriority(.defaultLow, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("no nib") }

    override var intrinsicContentSize: NSSize {
        let cal = Calendar.current
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month
        let days = cal.range(of: .day, in: .month, for: first)?.count ?? 31
        let lead = (cal.component(.weekday, from: first) + 5) % 7
        let rows = (lead + days + 6) / 7
        return NSSize(width: NSView.noIntrinsicMetric,
                      height: headH + baseCellH * CGFloat(rows))
    }

    private let headH: CGFloat = 16
    /// 兜底格高；真正画的时候按 bounds 摊开（卡高整档，硬编码容易裁掉最后一行）
    private let baseCellH: CGFloat = 36

    override func draw(_ dirtyRect: NSRect) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: month)),
              let range = cal.range(of: .day, in: .month, for: first) else { return }
        let weekday = cal.component(.weekday, from: first)      // 1 = 周日
        let lead = (weekday + 5) % 7                            // 周一为第 0 列
        let cols = 7
        let cw = bounds.width / CGFloat(cols)
        let rows = max(1, (lead + range.count + 6) / 7)
        let cellH = max(24, (bounds.height - headH) / CGFloat(rows))

        // 列头：一 二 三 四 五 六 日
        let heads = ["一", "二", "三", "四", "五", "六", "日"]
        let hAttr: [NSAttributedString.Key: Any] = [
            .font: T.font(9.5), .foregroundColor: T.text3
        ]
        for (i, h) in heads.enumerated() {
            let s = NSAttributedString(string: h, attributes: hAttr)
            let sz = s.size()
            s.draw(at: NSPoint(x: cw * CGFloat(i) + (cw - sz.width) / 2, y: 0))
        }

        let dAttr: [NSAttributedString.Key: Any] = [
            .font: T.mono(9), .foregroundColor: T.text3
        ]
        let dTodayAttr: [NSAttributedString.Key: Any] = [
            .font: T.mono(9, .semibold), .foregroundColor: T.text
        ]

        for day in range {
            guard let d = cal.date(byAdding: .day, value: day - 1, to: first) else { continue }
            let slot = lead + day - 1
            let col = slot % cols, row = slot / cols
            let x = cw * CGFloat(col)
            let y = headH + cellH * CGFloat(row)
            let isToday = cal.isDate(d, inSameDayAs: today)

            if isToday {
                let box = NSRect(x: x + 2, y: y + 1, width: cw - 4, height: cellH - 3)
                let p = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
                T.accent.withAlphaComponent(0.10).setFill()
                p.fill()
                T.accent.withAlphaComponent(0.30).setStroke()
                p.lineWidth = 1
                p.stroke()
            }

            // 月相圆
            let dia: CGFloat = 16
            let cx = x + (cw - dia) / 2
            let cy = y + 4
            drawMoon(in: NSRect(x: cx, y: cy, width: dia, height: dia), phase: Moon.phase(d))

            // 日期
            let s = NSAttributedString(string: "\(day)", attributes: isToday ? dTodayAttr : dAttr)
            let sz = s.size()
            s.draw(at: NSPoint(x: x + (cw - sz.width) / 2, y: cy + dia + 1))
        }
    }

    /// 亮部 = 朝亮侧的半圆，± 中间的椭圆（宽 = |cos| × 直径）。
    /// k>0（新月→上弦）用暗色椭圆挖掉中间，k<0（上弦→满月）用亮色椭圆补上。
    private func drawMoon(in rect: NSRect, phase: Double) {
        let r = rect.width / 2
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let dark = T.lineSoft
        let lit = T.text3.blended(withFraction: 0.35, of: T.accent) ?? T.text3

        // 底盘（暗）
        let base = NSBezierPath(ovalIn: rect)
        dark.setFill(); base.fill()

        let k = cos(2 * .pi * phase)
        let waxing = phase < 0.5        // 右半边亮
        let half = NSBezierPath()
        half.appendArc(withCenter: c, radius: r,
                       startAngle: waxing ? -90 : 90,
                       endAngle: waxing ? 90 : 270,
                       clockwise: false)
        half.close()
        lit.setFill(); half.fill()

        let ew = max(0, min(rect.width, abs(k) * rect.width))
        if ew > 0.4 {
            let e = NSRect(x: c.x - ew / 2, y: rect.minY, width: ew, height: rect.height)
            (k > 0 ? dark : lit).setFill()
            NSBezierPath(ovalIn: e).fill()
        }
    }
}


/// 一个纯色小圆点（分组段首 / 状态行用）。`DotView` 只有「亮/灰」两态，
/// 简报那种每段一色的地方需要任意色。
@MainActor
func dotView(_ color: NSColor, size: CGFloat = 5) -> NSView {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.backgroundColor = color.cgColor
    v.layer?.cornerRadius = size / 2
    v.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        v.widthAnchor.constraint(equalToConstant: size),
        v.heightAnchor.constraint(equalToConstant: size),
    ])
    v.setContentHuggingPriority(.required, for: .horizontal)
    return v
}
