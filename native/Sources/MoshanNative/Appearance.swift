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
        SkinInfo(id: "classic", name: "经典", note: "工作台原本的靛紫 + 中性 slate"),
        SkinInfo(id: "g1", name: "拟物", note: "Aqua / iOS 6：亚麻底、斜面高光、小圆角"),
        SkinInfo(id: "g2", name: "扁平毛玻璃", note: "iOS 7–18：色块 + vibrancy，密度最高"),
        SkinInfo(id: "g3", name: "液态玻璃", note: "iOS 26：镜面白边、大圆角、字重更粗")
    ]

    static let fallbackPresets = [
        AccentPreset(name: "系统蓝", hex: "#0a84ff"),
        AccentPreset(name: "靛紫", hex: "#5451e8"),
        AccentPreset(name: "青", hex: "#0d8f86"),
        AccentPreset(name: "绿", hex: "#0f8f56"),
        AccentPreset(name: "琥珀", hex: "#a86a04"),
        AccentPreset(name: "朱红", hex: "#cf3a3a"),
        AccentPreset(name: "玫红", hex: "#cc2e76"),
        AccentPreset(name: "石墨", hex: "#3b4252")
    ]

    static let fallbackBgs = [
        BgInfo(key: "dawn", name: "晨光", note: "暖米金主光，拟物默认", has: true, ver: nil),
        BgInfo(key: "mist", name: "冷雾", note: "冷蓝紫雾，毛玻璃默认", has: true, ver: nil),
        BgInfo(key: "glass", name: "玻璃", note: "冷色折射，液态玻璃默认", has: true, ver: nil),
        BgInfo(key: "dusk", name: "暮色", note: "深靛紫，暗色模式最好看", has: true, ver: nil),
        BgInfo(key: "moss", name: "苔原", note: "灰绿米白，低饱和", has: true, ver: nil),
        BgInfo(key: "graphite", name: "石墨", note: "中性灰，最不抢戏", has: true, ver: nil)
    ]

    private(set) var data = AppearanceData()
    /// 皮肤/强调色/背景变了之后喊一声 —— 主界面要重建才看得到（各处 layer 存的是 CGColor 快照）
    var onChange: (() -> Void)?

    var skin: String { data.skin ?? "classic" }
    var accent: String { data.accent ?? "#4f46e5" }
    var bg: String { data.bg ?? "auto" }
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
        default: return nil        // 经典皮肤没有默认壁纸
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

    /// 启动时立刻按缓存画一遍（不等网络）
    func applyCached() { T.applySkin(skin, accentHex: accent) }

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
              done: ((String?) -> Void)? = nil) {
        var patch: [String: String] = [:]
        if let skin { patch["skin"] = skin }
        if let accent { patch["accent"] = accent }
        if let bg { patch["bg"] = bg }
        guard !patch.isEmpty else { return }

        // 先落本地，界面立刻变（失败了再退回去）
        let before = data
        if let skin { data.skin = skin }
        if let accent { data.accent = accent }
        if let bg { data.bg = bg }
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
