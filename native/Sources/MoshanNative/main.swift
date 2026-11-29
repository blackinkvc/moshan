import AppKit

// 顶层代码在 Swift 5.9 里不算 MainActor 隔离，而 AppDelegate / 界面都是 @MainActor；
// 这里显式说明「我就在主线程上」，省掉一串跨隔离调用的编译错误。
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
