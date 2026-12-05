// swift-tools-version:5.10
import PackageDescription

// Windows 客户端：SwiftCrossUI 一套 SwiftUI 风格代码，Windows 上走 WinUI 3 原生控件。
//
// 为什么不直接扩 `native/`：那个包 `platforms: [.macOS(.v13)]`，且通篇 AppKit
// （NSView / NSWindow / CGWindowList），换后端等于重写。这里单独开包，只共用
// 「HTTP + JSON 模型」这一层（`MoshanCore`），UI 全部重写。
//
// 本机（macOS）也能 `swift build`：DefaultBackend 在 mac 上解析成 AppKitBackend，
// 所以这份 UI 代码可以先在 Mac 上编过、跑起来看排布，再交给 Windows 编 WinUI。
let package = Package(
    name: "MoshanWindows",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MoshanWindows", targets: ["MoshanWindows"])
    ],
    dependencies: [
        // 上游已从 stackotter 迁到 moreSwift；旧 URL 会 301，写新的省一次跳转。
        .package(url: "https://github.com/moreSwift/swift-cross-ui", exact: "0.11.0")
    ],
    targets: [
        .target(
            name: "MoshanCore",
            path: "Sources/MoshanCore"
        ),
        .executableTarget(
            name: "MoshanWindows",
            dependencies: [
                "MoshanCore",
                .product(name: "SwiftCrossUI", package: "swift-cross-ui"),
                .product(name: "DefaultBackend", package: "swift-cross-ui"),
            ],
            path: "Sources/MoshanWindows"
        ),
    ]
)
