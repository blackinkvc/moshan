import Foundation

/// 预设壁纸随安装包走。
///
/// 背景那 17 张图存在 `<runtime_dir>/_工作台/wallpapers/<key>.jpg`，服务端
/// `/__wall/<key>.jpg` 直接读文件。以前这些图是**手工放进运行目录**的，于是
/// 换一台机器装完打开设置，背景那一排全是空格子（服务端 404、缩略图画不出来），
/// 皮肤卡却都正常 —— 看起来像「这台机器少了很多壁纸」（2026-12-03 用户报）。
///
/// 现在图在 `Contents/Resources/wallpapers/`，启动时把**缺的那几张**补进运行目录：
///   · 已经有同名文件就跳过 —— 用户可能换过 `custom.jpg` 之类，别覆盖；
///   · 运行目录拿不到（配置没初始化、不是第一次启动）就安静返回，不挡启动。
enum Wallpapers {

    /// 启动早期调一次。失败不抛、不提示：壁纸缺了顶多不好看，不能影响中台起来。
    static func ensure() {
        let fm = FileManager.default
        guard let src = Bundle.main.url(forResource: "wallpapers", withExtension: nil),
              let dst = target() else { return }
        let names = (try? fm.contentsOfDirectory(atPath: src.path)) ?? []
        guard !names.isEmpty else { return }

        var made = false
        for n in names where n.lowercased().hasSuffix(".jpg") {
            let to = dst.appendingPathComponent(n)
            if fm.fileExists(atPath: to.path) { continue }
            if !made {
                try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
                made = true
            }
            try? fm.copyItem(at: src.appendingPathComponent(n), to: to)
        }
    }

    /// `<runtime_dir>/_工作台/wallpapers` —— 跟服务端 `paths::workbench_dir_for` 同一口径。
    /// 注意不是 `library_dir`（那是媒体根），`_工作台` 归运行数据。
    static func target() -> URL? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: MoshanConfig.configPath)),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rt = obj["runtime_dir"] as? String, !rt.isEmpty
        else { return nil }
        let root = (rt as NSString).expandingTildeInPath
        return URL(fileURLWithPath: root).appendingPathComponent("_工作台/wallpapers")
    }
}
