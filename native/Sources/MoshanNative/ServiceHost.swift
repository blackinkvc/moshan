import Foundation
import Darwin

/// 中台本体（sidecar）的托管者。
///
/// 旧壳 `moshan-desktop`（Tauri）干的就是这件事：探活 → 没有就拉起 `moshan` → 崩了重启。
/// 这一层搬到 Swift 里，App 才是「本体」，而不是一个只能连别人的网页壳。
///
/// 两条硬规矩（都是之前踩出来的）：
///  1. **绝不按进程名 kill**：同机有好几个 python，只认自己 spawn 的 PID。
///  2. **先探端口再谈其它**：端口在听就连别人起的（旧壳 / launchd 起的），不抢、不重启。
@MainActor
final class ServiceHost {

    enum State: Equatable {
        case unknown                 // 还没探过
        case stopped                 // 端口不通，也没在起
        case launching               // 自己拉的进程在起，等端口
        case running(external: Bool) // 端口通了；external = 不是本 App 拉起的
        case failed(String)

        var short: String {
            switch self {
            case .unknown: return "未知"
            case .stopped: return "未启动"
            case .launching: return "启动中"
            case .running(let ext): return ext ? "在线（外部托管）" : "在线（墨山托管）"
            case .failed: return "启动失败"
            }
        }
        var isUp: Bool { if case .running = self { return true }; return false }
    }

    /// 状态变了（托盘、界面都看这个）
    var onChange: ((State) -> Void)?
    private(set) var state: State = .unknown { didSet { if state != oldValue { onChange?(state) } } }

    let cfg: MoshanConfig
    private var proc: Process?
    private var ownPID: pid_t = 0
    private var doneStarting = false      // 手动停止时用，别让 terminationHandler 又拉起来
    private var failStreak = 0
    private var watchdog: Task<Void, Never>?

    init(cfg: MoshanConfig = .load()) {
        self.cfg = cfg
    }

    // MARK: - 二进制在哪

    /// 找 sidecar：先看自己包里（打包时拷进来的），再退回旧 App 里那份。
    /// 这样即使旧 App 被删，本体照样能起服务。
    static func locateSidecar() -> URL? {
        var candidates: [String] = []
        // 首选 Contents/MacOS/moshan：服务端要从「可执行文件旁边」认出 Resources/assets
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(exeDir.appendingPathComponent("moshan").path)
        }
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("moshan").path)
        }
        candidates.append(("~/Applications/Moshan.app/Contents/MacOS/moshan" as NSString).expandingTildeInPath)
        candidates.append(("/Applications/Moshan.app/Contents/MacOS/moshan" as NSString).expandingTildeInPath)
        for p in candidates where FileManager.default.isExecutableFile(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        return nil
    }

    // MARK: - 端口探活（同步 connect，不依赖 ps / lsof）

    /// 端口上有人听 → true。纯 socket，50ms 内出结果，不会像 HTTP 那样卡住。
    static func portOpen(_ port: Int, host: String = "127.0.0.1", timeoutMS: Int32 = 400) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr(host)

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r == 0 { return true }
        if errno != EINPROGRESS { return false }

        var wfds = fd_set()
        fdZero(&wfds)
        fdSet(fd, &wfds)
        var tv = timeval(tv_sec: 0, tv_usec: timeoutMS * 1000)
        let sel = select(fd + 1, nil, &wfds, nil, &tv)
        guard sel > 0 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }

    private static func fdZero(_ set: inout fd_set) {
        withUnsafeMutablePointer(to: &set) { p in
            memset(p, 0, MemoryLayout<fd_set>.size)
        }
    }

    private static func fdSet(_ fd: Int32, _ set: inout fd_set) {
        withUnsafeMutablePointer(to: &set) { p in
            let raw = UnsafeMutableRawPointer(p)
            let off = Int(fd) / 32
            let bit = Int32(1) << (Int(fd) % 32)
            let slot = raw.assumingMemoryBound(to: Int32.self)
            slot[off] = slot[off] | bit
        }
    }

    // MARK: - 启动

    /// App 起来时调：端口通了就直接用（不抢），不通就自己拉。
    func bootUp(autoStart: Bool = true) {
        watch()
        if Self.portOpen(cfg.localPort) {
            state = .running(external: true)
            Hub.log("本体：端口 \(cfg.localPort) 已在听，连现有的（不是我拉的）")
            return
        }
        guard autoStart else {
            state = .stopped
            return
        }
        start()
    }

    func start() {
        if Self.portOpen(cfg.localPort) {
            state = .running(external: true)
            return
        }
        if let p = proc, p.isRunning {
            Hub.log("本体：进程已在跑（pid \(p.processIdentifier)），等端口")
            return
        }
        guard let bin = Self.locateSidecar() else {
            state = .failed("找不到 moshan 二进制")
            Hub.log("本体：找不到 sidecar 二进制，放弃启动")
            return
        }

        let p = Process()
        p.executableURL = bin
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        var env = ProcessInfo.processInfo.environment
        // 只加旧壳自己也加的那两个，别自作聪明设 MOSHAN_HOME ——
        // 那是「数据根」不是「配置目录」，指错了服务会当自己是全新安装，
        // 自举出一份默认配置、挑别的端口，于是客户端连 8325 连了个寂寞。
        env["MOSHAN_SIDECAR"] = "1"
        env["MOSHAN_NO_BROWSER"] = "1"
        // 关键：别让服务自己「自举」（boot::prepare）。
        // 自举会建目录骨架 —— 在 ~/Documents 下 create_dir 撞 TCC，同步 open 一卡就是
        // 几十秒起不来；它还会在端口被占时自己换个口写回配置，客户端就连了个寂寞。
        // 配置由主人（这个 App / 用户）管，服务只管照着配置监听。
        env["MOSHAN_NO_BOOT"] = "1"
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
        // 明确告诉它页面资源在哪。不给的话它会自己猜，猜不到就退回编译机上的源码路径
        // （/Volumes/… 外挂卷），然后同步 open 卡住、端口永远绑不上。
        if let assets = Bundle.main.resourceURL?.appendingPathComponent("assets"),
           FileManager.default.fileExists(atPath: assets.appendingPathComponent("dash.html").path) {
            env["MOSHAN_APP_DIR"] = assets.path
        }
        p.environment = env
        // 输出不能丢黑洞：本体起不来的时候，唯一能看的就是这几行。
        // 也不能用管道（没人读会塞满把服务憋死）—— 直接落到文件。
        let logURL = URL(fileURLWithPath: ("~/Library/Application Support/Moshan/logs/sidecar-host.log" as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(Data("\n=== \(Date()) 由墨山拉起 \(bin.path) ===\n".utf8))
            p.standardOutput = h
            p.standardError = h
        }

        doneStarting = false
        p.terminationHandler = { [weak self] finished in
            let code = finished.terminationStatus
            Task { @MainActor in self?.childExited(code: code) }
        }

        do {
            try p.run()
        } catch {
            state = .failed("起不来：\(error.localizedDescription)")
            Hub.log("本体：spawn 失败 \(error)")
            return
        }

        proc = p
        ownPID = p.processIdentifier
        state = .launching
        Hub.log("本体：已拉起 \(bin.path) pid \(ownPID)")

        waitForPort(timeout: 25)
    }

    /// 端口通了算成功；超时算失败（但进程还在的话不杀，留着看日志）
    private func waitForPort(timeout: TimeInterval) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if Task.isCancelled { return }
                if Self.portOpen(self.cfg.localPort) {
                    self.failStreak = 0
                    self.state = .running(external: false)
                    Hub.log("本体：端口 \(self.cfg.localPort) 就绪（用时 \(String(format: "%.1f", timeout - deadline.timeIntervalSinceNow))s）")
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if !Task.isCancelled {
                self.state = .failed("25 秒内端口没起来")
                Hub.log("本体：25 秒还没监听 \(self.cfg.localPort)，看一眼 sidecar.log")
            }
        }
    }

    // MARK: - 停止 / 重启

    /// 只杀自己拉的那个 PID，绝不按名字杀。
    func stop() {
        doneStarting = true
        watchdog?.cancel()
        watchdog = nil

        guard let p = proc, p.isRunning else {
            // 不是自己拉的：只能提示，不擅自动别人起的服务
            if Self.portOpen(cfg.localPort) {
                state = .running(external: true)
                Hub.log("本体：这个服务不是我拉起的，不乱停")
            } else {
                state = .stopped
            }
            return
        }

        let pid = p.processIdentifier
        Hub.log("本体：停止 pid \(pid)")
        p.terminate()   // SIGTERM，让服务自己收尾
        let deadline = Date().addingTimeInterval(6)
        while p.isRunning && Date() < deadline {
            usleep(120_000)
        }
        if p.isRunning {
            kill(pid, SIGKILL)
            Hub.log("本体：6 秒没收尾，SIGKILL \(pid)")
        }
        proc = nil
        ownPID = 0
        state = .stopped
    }

    func restart() {
        stop()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self.start()
        }
    }

    // MARK: - 掉线兜底

    private var lastRecover = Date.distantPast
    private var watcher: Task<Void, Never>?
    /// 用户手动点了「停止」就不再自动拉起（否则永远停不下来）
    private var autoHeal = true

    /// 界面发现「连不上」时叫它。本体不能只在自己冷启动那一次探活 ——
    /// 服务可能中途被别处停掉（旧壳退出、手动 kill），这时候该由墨山顶上。
    /// 15 秒节流，避免网络抖一下就反复 spawn。
    func recoverIfNeeded() {
        guard autoHeal else { return }
        guard Date().timeIntervalSince(lastRecover) > 15 else { return }
        lastRecover = Date()
        if Self.portOpen(cfg.localPort) { return }
        Hub.log("本体：界面报连不上，尝试把服务拉起来")
        bootUp()
    }

    /// 常驻看门：每 4 秒看一眼端口。
    /// 这条比「等界面报错」可靠 —— 界面 60 秒才轮询一次，服务死半分钟都没人管。
    func watch() {
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4 * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let up = Self.portOpen(self.cfg.localPort)
                switch (up, self.state) {
                case (true, .running):
                    break
                case (true, _):
                    // 端口回来了（可能是我刚拉起的，也可能是别人重启的）
                    self.state = .running(external: !(self.proc?.isRunning ?? false))
                case (false, .running):
                    Hub.log("本体：端口 \(self.cfg.localPort) 掉了")
                    self.state = .stopped
                    if self.autoHeal { self.start() }
                case (false, .launching):
                    break
                case (false, .failed):
                    break
                case (false, _):
                    if self.autoHeal { self.start() }
                }
            }
        }
    }

    /// 手动停止（托盘/菜单），停止自动拉起
    func userStop() {
        autoHeal = false
        stop()
    }

    func userStart() {
        autoHeal = true
        start()
    }

    // MARK: - 子进程退出

    private func childExited(code: Int32) {
        let pid = ownPID
        Hub.log("本体：子进程退出 pid \(pid) code \(code)")
        proc = nil
        ownPID = 0
        if doneStarting { return }

        // 自己拉起的服务非正常退出：连败 3 次就停手，别把机器拖死
        guard !Self.portOpen(cfg.localPort) else {
            state = .running(external: true)
            return
        }
        failStreak += 1
        if failStreak > 3 {
            state = .failed("连续 \(failStreak) 次退出（code \(code)），不再自动重启")
            return
        }
        state = .launching
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self.start()
        }
    }

    /// 给托盘/界面用的一句人话
    var detail: String {
        if case .running(let ext) = state {
            return ext ? "由其它进程托管（pid 未知）" : "墨山托管中（pid \(ownPID)）"
        }
        if case .failed(let m) = state { return m }
        return "端口 \(cfg.localPort)"
    }

    /// 现在这个服务是不是我拉起来的（决定「停止」能不能点）
    var isMine: Bool { if case .running(let ext) = state { return !ext }; return proc?.isRunning == true }
}
