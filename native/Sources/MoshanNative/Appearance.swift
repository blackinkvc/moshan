import AppKit

/// 外观（皮肤 + 强调色 + 背景）—— 跟网页版共用同一份配置。
///
/// 唯一真源是服务端的 `_工作台/appearance.json`（`moshan/appearance.py` 生成 css）。
/// 原生这边**不重新发明一套**：读 `/api/appearance` 拿当前值和清单，改的时候
/// POST 回去，网页版和插件页会一并用上。本地只留一份缓存（UserDefaults），
/// 为的是启动那一瞬就能按上次的皮肤画，不用等网络回来再闪一下。
///
/// 原生只认三样东西：`skin`（四套里的一个）、`accent`（十六进制）、`bg`（壁纸 key）。
/// 皮肤在网页那边是一整套 CSS 变量，这里映射成 `T` 的十几个 token —— 见 applySkin。

struct SkinInfo: Codable, Identifiable {
    let id: String
    let name: String
    let note: String?
}

struct AccentPreset: Codable {
    let name: String
    let hex: String
}

struct BgInfo: Codable {
    let key: String
    let name: String
    let note: String?
    let has: Bool?
    let ver: String?
}

struct AppearanceData: Codable {
    var skin: String?
    var accent: String?
    var bg: String?
    var glass: GlassParams?
    var skins: [SkinInfo]?
    var presets: [AccentPreset]?
    var bgs: [BgInfo]?
}

@MainActor
final class Appearance {

    static let shared = Appearance()

    private static let cacheKey = "moshan.appearance.v1"

    /// 服务端没连上时也要能显示清单 —— 这四项在 `appearance.py` 里是常量，抄一份兜底
    static let fallbackSkins = [
        SkinInfo(id: "classic", name: "经典", note: "中性 slate 底 + 细描边卡；主色跟强调色"),
        SkinInfo(id: "g1", name: "拟物", note: "Aqua / iOS 6：亚麻底、斜面高光、小圆角"),
        SkinInfo(id: "g2", name: "扁平毛玻璃", note: "iOS 7–18：色块 + vibrancy，密度最高"),
        SkinInfo(id: "g3", name: "液态玻璃", note: "iOS 26：镜面白边、大圆角、字重更粗"),
        SkinInfo(id: "mecha", name: "太空机甲", note: "透明聚碳酸酯壳 + 拉丝金属边 + 青色 HUD 角标"),
        SkinInfo(id: "stone", name: "岩石", note: "哑光砂砾、凹陷内阴影、苔绿"),
        SkinInfo(id: "cthulhu", name: "深渊", note: "克苏鲁：墨绿深水、油膜虹彩边、有机半径"),
        SkinInfo(id: "vampire", name: "吸血鬼", note: "黑红丝绒、铜线描边、衬线标题、锐角"),
        SkinInfo(id: "fantasy", name: "奇幻", note: "暮紫底、金线双描边、四角符点")
    ]

    static let fallbackPresets = [
        AccentPreset(name: "系统蓝", hex: "#0a84ff"),
        AccentPreset(name: "靛紫", hex: "#5451e8"),
        AccentPreset(name: "青", hex: "#0d8f86"),
        AccentPreset(name: "绿", hex: "#0f8f56"),
        AccentPreset(name: "琥珀", hex: "#a86a04"),
        AccentPreset(name: "朱红", hex: "#cf3a3a"),
        AccentPreset(name: "玫红", hex: "#cc2e76"),
        AccentPreset(name: "石墨（默认）", hex: "#3b4252")
    ]

    static let fallbackBgs = [
        BgInfo(key: "dawn", name: "晨光", note: "暖米金主光，拟物默认", has: true, ver: nil),
        BgInfo(key: "mist", name: "冷雾", note: "冷蓝紫雾，毛玻璃默认", has: true, ver: nil),
        BgInfo(key: "glass", name: "玻璃", note: "冷色折射，液态玻璃默认", has: true, ver: nil),
        BgInfo(key: "dusk", name: "暮色", note: "深靛紫，暗色模式最好看", has: true, ver: nil),
        BgInfo(key: "moss", name: "苔原", note: "灰绿米白，低饱和", has: true, ver: nil),
        BgInfo(key: "graphite", name: "石墨", note: "中性灰，最不抢戏", has: true, ver: nil),
        BgInfo(key: "clay", name: "陶土", note: "赤陶暖橙，晒过的墙", has: true, ver: nil),
        BgInfo(key: "sakura", name: "樱雾", note: "淡粉起雾，柔和不腻", has: true, ver: nil),
        BgInfo(key: "olive", name: "橄榄", note: "黄绿低饱和，比苔原更暖", has: true, ver: nil),
        BgInfo(key: "ember", name: "余烬", note: "深橙褐，暗色模式压得住", has: true, ver: nil),
        BgInfo(key: "linen", name: "亚麻", note: "暖米灰，比石墨暖一档", has: true, ver: nil),
        BgInfo(key: "lilies", name: "睡莲", note: "莫奈：浮在水面的紫与青", has: true, ver: nil),
        BgInfo(key: "bridge", name: "日本桥", note: "莫奈：幽绿拱影，奇幻默认", has: true, ver: nil),
        BgInfo(key: "poppies", name: "罂粟田", note: "莫奈：绿野里的一串红", has: true, ver: nil),
        BgInfo(key: "sunrise", name: "日出·印象", note: "莫奈：雾港里的一枚橘点，机甲默认", has: true, ver: nil),
        BgInfo(key: "haystack", name: "干草堆", note: "莫奈：金色夕照与长影", has: true, ver: nil),
        BgInfo(key: "snow", name: "雪村", note: "莫奈：蓝白雪道，冷而安静", has: true, ver: nil)
    ]

    private(set) var data = AppearanceData()
    /// 皮肤/强调色/背景变了之后喊一声 —— 主界面要重建才看得到（各处 layer 存的是 CGColor 快照）
    var onChange: (() -> Void)?

    var skin: String { data.skin ?? "classic" }
    /// 没存过就用石墨灰（跟服务端 `DEFAULT_ACCENT` 同一个值）
    var accent: String { data.accent ?? "#3b4252" }
    var bg: String { data.bg ?? "auto" }
    var glass: GlassParams { data.glass ?? GlassParams() }
    var skins: [SkinInfo] { (data.skins?.isEmpty == false) ? data.skins! : Self.fallbackSkins }
    var presets: [AccentPreset] { (data.presets?.isEmpty == false) ? data.presets! : Self.fallbackPresets }
    var bgs: [BgInfo] { (data.bgs?.isEmpty == false) ? data.bgs! : Self.fallbackBgs }

    /// `bg=auto` 时每套皮肤用自己的默认底（跟 `appearance.py` 的 SKIN_DEFAULT_BG 一致）
    var effectiveBg: String? {
        if bg != "auto" { return bg.isEmpty ? nil : bg }
        switch skin {
        case "g1": return "dawn"
        case "g2": return "mist"
        case "g3": return "glass"
        case "mecha": return "sunrise"
        case "cthulhu": return "lilies"
        case "fantasy": return "bridge"
        case "stone", "vampire": return nil   // 哑光岩石和黑红丝绒压不住彩色的画
        default: return nil                   // 经典皮肤没有默认壁纸
        }
    }

    private init() { restore() }

    // MARK: - 本地缓存

    private func restore() {
        guard let raw = UserDefaults.standard.data(forKey: Self.cacheKey),
              let d = try? JSONDecoder().decode(AppearanceData.self, from: raw) else { return }
        data = d
    }

    private func persist() {
        guard let raw = try? JSONEncoder().encode(data) else { return }
        UserDefaults.standard.set(raw, forKey: Self.cacheKey)
    }

    /// 启动时立刻按缓存画一遍（不等网络）。
    /// **顺序有讲究**：先定深浅外观（暗场皮肤要强制深色），再落毛玻璃四参数，
    /// 最后 `applySkin` —— 它读 `isDark` 和 `glass.alpha`。
    func applyCached() {
        AppMode.syncAppearance(skin: skin)
        T.glass = glass
        T.applySkin(skin, accentHex: accent)
    }

    // MARK: - 网络

    func refresh() {
        Task { await fetch() }
    }

    private func fetch() async {
        let cfg = MoshanConfig.load()
        guard let url = URL(string: "http://127.0.0.1:\(cfg.localPort)/api/appearance") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        guard let (body, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let d = try? JSONDecoder().decode(AppearanceData.self, from: body) else { return }

        let changed = d.skin != data.skin || d.accent != data.accent || d.bg != data.bg
            || (d.glass ?? GlassParams()) != glass
        // 清单字段服务端一定带回来；万一没有就留住本地那份
        var merged = d
        if merged.skins?.isEmpty ?? true {
            merged.skins = data.skins
            merged.presets = data.presets
            merged.bgs = data.bgs
        }
        data = merged
        persist()
        if changed { applyCached(); onChange?() }
    }

    /// 改一项就 POST 回去。服务端会重写 appearance.css，网页版刷新即见。
    /// `done` 传 nil 表示成功、传字符串表示失败原因。
    func save(skin: String? = nil, accent: String? = nil, bg: String? = nil,
              glass: GlassParams? = nil, done: ((String?) -> Void)? = nil) {
        var patch: [String: Any] = [:]
        if let skin { patch["skin"] = skin }
        if let accent { patch["accent"] = accent }
        if let bg { patch["bg"] = bg }
        if let glass {
            patch["glass"] = ["alpha": glass.alpha, "blur": glass.blur,
                              "grain": glass.grain, "sat": glass.sat]
        }
        guard !patch.isEmpty else { return }

        // 先落本地，界面立刻变（失败了再退回去）
        let before = data
        if let skin { data.skin = skin }
        if let accent { data.accent = accent }
        if let bg { data.bg = bg }
        if let glass { data.glass = glass.clamped() }
        persist()
        applyCached()
        onChange?()

        Task {
            let cfg = MoshanConfig.load()
            guard let url = URL(string: "http://127.0.0.1:\(cfg.localPort)/api/appearance") else {
                self.rollback(before, "地址拼不出来", done); return
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 8
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
            req.httpBody = try? JSONSerialization.data(withJSONObject: patch)

            guard let (body, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else {
                let code = "存不上（接口不通）"
                self.rollback(before, code, done); return
            }
            if let d = try? JSONDecoder().decode(AppearanceData.self, from: body) {
                var merged = d
                if merged.skins?.isEmpty ?? true {
                    merged.skins = before.skins; merged.presets = before.presets; merged.bgs = before.bgs
                }
                // 服务端认可的值跟本地已经画上去的一样，就不用再重建一次界面
                let same = merged.skin == self.data.skin
                    && merged.accent == self.data.accent
                    && merged.bg == self.data.bg
                    && (merged.glass ?? GlassParams()) == self.glass
                self.data = merged
                self.persist()
                self.applyCached()
                if !same { self.onChange?() }
            }
            done?(nil)
        }
    }

    private func rollback(_ before: AppearanceData, _ why: String, _ done: ((String?) -> Void)?) {
        data = before
        persist()
        applyCached()
        onChange?()
        done?(why)
    }
}

// MARK: - 深浅模式
//
// 跟「皮肤」是两回事，别混：皮肤决定底色和圆角（g1 亚麻、mecha 机舱……），
// 深浅决定每个 token 取哪一半（`T.hex(浅, 深)` 里那两个值）。
// 顶栏那颗月亮/太阳按钮、设置里的分段控件、菜单栏，改的都是这里。

enum AppMode {
    static let key = "moshan.appearance"

    /// **只做暗场的皮肤**：这五套的主色是材质本身（机甲青 HUD、岩石苔绿、深渊荧绿、
    /// 血族朱红、奇幻金），设计稿里就没有浅版。浅色模式下壁纸压的是**白纱**
    /// （见 `WallpaperView.draw`），整幅画被冲成惨白，字也读不清 —— 所以选中它们时
    /// 一律按深色渲染，顶栏那颗切换按钮置灰（点了也不会有变化，不如明说）。
    static let darkOnlySkins: Set<String> = ["mecha", "stone", "cthulhu", "vampire", "fantasy"]

    static func forcesDark(_ skin: String) -> Bool { darkOnlySkins.contains(skin) }

    static var current: String { UserDefaults.standard.string(forKey: key) ?? "system" }

    /// 当前**实际**是深还是浅。
    ///
    /// 先看 `NSApp.appearance` 这个显式设置：刚设完的那一瞬间
    /// `effectiveAppearance` 还没跟上（要过一轮 runloop），启动时会因此
    /// 拿到「深的设置 + 浅的实际」，整张颜色表就是反的。
    /// 显式没设（system 模式）才去问系统。
    static var isDark: Bool {
        if let a = NSApp.appearance {
            return a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    @MainActor static func apply(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: key)
        syncAppearance()
    }

    /// 把「当前皮肤 + 用户选的深浅」合成成一次真实的 `NSAppearance`，并同步到所有窗口。
    ///
    /// 顺序很重要：**先同步外观、再跑 `applySkin`**。`applySkin` 里 `T.isDarkNow`
    /// 取的是 `isDark`，外观还没落定的话颜色表就整张反着来。
    @MainActor static func syncAppearance(skin: String? = nil) {
        let s = skin ?? Appearance.shared.skin
        let mode = current
        let dark = forcesDark(s) || mode == "dark"
        if mode == "system" && !forcesDark(s) {
            NSApp.appearance = nil
        } else {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        // **必须逐个窗口设一遍。** 只设 NSApp.appearance 时，已经存在的窗口
        // 要到下一轮 runloop 才跟上 —— 启动时「先设外观、紧接着建窗口」的时序里，
        // 窗口拿到的是旧的（系统的浅色），于是整屏按浅色画，而颜色表是按深色算的。
        // 这条是「明明设了深色、界面还是白的」的根因。
        for w in NSApp.windows { w.appearance = NSApp.appearance }
    }

    /// 顶栏那颗按钮：在深浅之间来回切。
    /// `system` 模式下按「当前实际」的反面走 —— 点一下总能看见变化，不会出现
    /// 「本来是 system + 浅色，点一下变 light 还是浅色」那种「点了没反应」。
    @MainActor static func toggle() {
        guard !forcesDark(Appearance.shared.skin) else { return }   // 暗场皮肤不给切
        apply(isDark ? "light" : "dark")
    }
}
