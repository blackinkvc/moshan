import AppKit

/// 「检查更新」—— 走中台已有的那一套（`/api/update/check|download|state|apply`），
/// 原生这边只负责按钮、进度和最后那一下退出。
///
/// 为什么不自己拉 GitHub：服务端那段已经把「挑哪个资产（mac / win、arm64 / x64、
/// 优先 zip）」、`digest` 校验、下载进度、`ditto` 解包、`codesign` 验签、以及
/// **等进程退出再替换 .app 的 helper** 全写好了。原生重写一遍只会让两边的
/// 规则慢慢跑偏（比如不校验就安装，签坏的包装上去下次双击就是「已损坏」）。
///
/// 就地更新对 App 的要求（服务端 `in_place_blocked` 的五道门）：跑在 /Applications
/// 或 ~/Applications 里、不是从 dmg / 下载目录直接打开的、父目录可写。有一条不满足
/// 它就如实退回「打开安装包」，这里照原话显示，不假装更新成功。
@MainActor
final class Updater {

    static let shared = Updater()

    enum Phase {
        case idle          // 还没查过
        case checking
        case latest        // 已是最新
        case found         // 有新版本，等下载
        case downloading
        case downloaded    // 包在本地，等安装
        case installing
        case failed
    }

    private(set) var phase: Phase = .idle
    /// 一行状态字：给人看的那句
    private(set) var message = ""
    /// 有新版本时的具体信息
    private(set) var latest = ""
    private(set) var current = ""
    private(set) var page = ""
    /// 下载进度（0…1），拿不到总量时是 nil
    private(set) var progress: Double?
    /// 这个包能不能原地替换；不能时 reason 就是服务端那句原话
    private(set) var inPlace = true
    private(set) var inPlaceReason = ""
    /// 包没校验值，第一次 apply 被 409 挡下 —— 再点一次才带 force
    private(set) var needForce = false

    /// 状态变了叫一声：设置面板在的话重画那两行
    var onChange: (() -> Void)?

    private init() {}

    /// 按钮上的字：同一颗按钮随状态换语义，省得摆四颗互相打架
    var actionTitle: String {
        switch phase {
        case .idle: return "检查更新"
        case .checking: return "检查中…"
        case .latest: return "再查一次"
        case .found: return "下载并安装"
        case .downloading: return "下载中…"
        case .downloaded: return needForce ? "仍要安装" : "安装并重启"
        case .installing: return "正在安装…"
        case .failed: return "重试"
        }
    }

    var actionEnabled: Bool {
        switch phase {
        case .checking, .downloading, .installing: return false
        default: return true
        }
    }

    // MARK: - 一颗按钮走完全程

    func press() {
        switch phase {
        case .found: download()
        case .downloaded: install()
        default: check()
        }
    }

    // MARK: - 检查

    func check() {
        phase = .checking
        message = "正在问 GitHub…"
        progress = nil
        notify()
        Task {
            do {
                let (code, d) = try await call("/api/update/check")
                guard code == 200 else { return fail(errText(d, code)) }
                if (d["ok"] as? Bool) == false { return fail(errText(d, code)) }
                // 主机推送模式：这台机器的更新由主机推，不走 GitHub
                if (d["mode"] as? String) == "push" {
                    phase = .latest
                    message = (d["note"] as? String) ?? "本机更新由主机推送"
                    return notify()
                }
                current = d["current"] as? String ?? current
                latest = d["latest"] as? String ?? ""
                page = d["page"] as? String ?? ""
                if (d["has_update"] as? Bool) == true {
                    phase = .found
                    message = "发现新版本 \(latest)（当前 \(current)）"
                } else {
                    phase = .latest
                    message = "已是最新版本 \(current)"
                }
                notify()
            } catch {
                fail("连不上中台：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 下载

    private func download() {
        phase = .downloading
        message = "准备下载…"
        progress = 0
        notify()
        Task {
            do {
                let (code, d) = try await call("/api/update/download")
                guard code == 200, (d["ok"] as? Bool) != false else {
                    return fail(errText(d, code))
                }
                if (d["started"] as? Bool) != true {
                    message = (d["note"] as? String) ?? "已经在下载了"
                }
                await pollDownload()
            } catch {
                fail("下载没起来：\(error.localizedDescription)")
            }
        }
    }

    /// 下载是服务端后台任务，`/download` 立刻返回；进度只能问 `/state`。
    private func pollDownload() async {
        for _ in 0..<1500 {                       // 0.5s × 1500 ≈ 12 分钟
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard phase == .downloading else { return }
            do {
                let (_, s) = try await call("/api/update/state", method: "GET")
                let ph = s["phase"] as? String ?? ""
                let done = num(s["done"]), total = num(s["total"])
                if ph == "error" {
                    return fail(s["msg"] as? String ?? s["error"] as? String ?? "下载失败")
                }
                if ph == "done" {
                    inPlace = (s["in_place"] as? Bool) ?? false
                    inPlaceReason = s["in_place_reason"] as? String ?? ""
                    progress = 1
                    phase = .downloaded
                    message = inPlace
                        ? "下载完成，点「安装并重启」就换新（墨山会自己重开）"
                        : "下载完成，但没法自动换：\(inPlaceReason)"
                    return notify()
                }
                if total > 0 {
                    progress = min(1, Double(done) / Double(total))
                    message = "正在下载 \(Int(min(1, Double(done) / Double(total)) * 100))%"
                        + "（\(mb(done)) / \(mb(total))）"
                } else if done > 0 {
                    message = "正在下载 \(mb(done))"
                }
                notify()
            } catch {
                // 单次问不到不算失败，下一轮接着问（中台可能正忙）
            }
        }
        fail("下载超时（十几分钟没结束）")
    }

    // MARK: - 安装

    private func install() {
        phase = .installing
        message = "正在替换程序…"
        notify()
        let force = needForce
        Task {
            do {
                let (code, d) = try await call("/api/update/apply", force: force)
                if code == 409, (d["need_confirm"] as? Bool) == true {
                    needForce = true
                    phase = .downloaded
                    message = (d["error"] as? String) ?? "这个包没有校验值"
                    return notify()
                }
                guard code == 200, (d["ok"] as? Bool) != false else {
                    phase = .downloaded
                    return fail(errText(d, code))
                }
                if (d["in_place"] as? Bool) == true {
                    message = "程序正在替换，墨山会自己重开…"
                    notify()
                    // 服务端起好 helper 之后 1.5 秒让中台退出；这边等 helper 把
                    // .app 换完还要 ~2 秒，宿主先退会留个「空壳窗口」，所以等 2.6 秒。
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    NSApp.terminate(nil)
                } else {
                    // 不能原地替换：服务端已经按系统默认方式打开安装包了，如实说
                    phase = .latest
                    message = (d["hint"] as? String) ?? "已打开安装包，按提示装完再打开墨山"
                    notify()
                }
            } catch {
                phase = .downloaded
                fail("安装失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 工具

    private func notify() { onChange?() }

    private func fail(_ text: String) {
        phase = .failed
        message = text
        notify()
    }

    private func errText(_ d: [String: Any], _ code: Int) -> String {
        if let e = d["error"] as? String, !e.isEmpty { return e }
        return "HTTP \(code)"
    }

    private func num(_ v: Any?) -> Int {
        if let n = v as? Int { return n }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }

    private func mb(_ bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    /// 直接对中台发请求：这条路要拿 409 的 `need_confirm`，`HubAPI` 那种
    /// 「非 200 一律抛」的封装会把它丢掉。
    private func call(_ path: String, method: String = "POST",
                      force: Bool = false) async throws -> (Int, [String: Any]) {
        let cfg = MoshanConfig.load()
        var comps = URLComponents(string: "http://127.0.0.1:\(cfg.localPort)\(path)")!
        if force { comps.queryItems = [URLQueryItem(name: "force", value: "1")] }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = 25
        if !cfg.token.isEmpty { req.setValue(cfg.token, forHTTPHeaderField: "x-token") }
        if method == "POST" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, obj)
    }
}
