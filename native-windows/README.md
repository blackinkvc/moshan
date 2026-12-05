# Windows 客户端（SwiftCrossUI）

中台的 Windows 桌面端。一套 SwiftUI 风格的 Swift 代码，Windows 上由 **WinUI 3**
原生控件渲染（SwiftCrossUI 的 `WinUIBackend`）；同一份代码在 macOS 上编出来是
AppKit 后端 —— 所以本机也能先编一遍看排布，不用等 Windows 机器。

## 跟 `native/` 是什么关系

| | `native/`（macOS） | `native-windows/`（这里） |
|---|---|---|
| UI | 手写 AppKit（`NSView` 子类，25k 行） | SwiftCrossUI（声明式） |
| 复用 | — | 只复用「HTTP + JSON 模型」这一层（`MoshanCore`） |
| 数据源 | `/api/dash` | `/api/dash`（同一份） |

`native/` 的包声明是 `platforms: [.macOS(.v13)]`，且几乎每个文件都 `import AppKit`，
没有可移植余地 —— 换后端等于重写，所以这里是独立包，不是那个包的一个 target。

## 怎么编

### Windows（真正的目标平台）

需要：Windows 10 1809+ / Windows 11、**Swift 6.1 for Windows**、Visual Studio 2022
生成工具（C++ 桌面负载 + Windows SDK）。

```powershell
# 管理员 PowerShell（一次性）
winget install --id Swift.Toolchain -e

# 编译
cd native-windows
swift build -c release
# 产物：.build\release\MoshanWindows.exe
```

推上去由 CI（`.github/workflows/windows-app.yml`）在 `windows-latest` 上编，
省得本地装环境。

### macOS / Linux（只用来快速看代码编不编得过）

```bash
cd native-windows
swift build          # macOS 上 DefaultBackend = AppKitBackend
swift run MoshanWindows
```

⚠️ macOS 上跑起来是 AppKit 后端，只用于验证「这份 UI 代码本身是通的」，观感以
Windows 上 WinUI 为准。

## 连的是谁

跟服务端读同一份 `config.json`，顺序照 `rust/moshan-server/src/paths.rs::state_dir`：

1. `%MOSHAN_HOME%\state\config.json`
2. `%APPDATA%\Moshan\config.json`
3. `~/Library/Application Support/Moshan/config.json`（macOS 调试用）

读不到就退回 `127.0.0.1:8325` + 空令牌，界面显示「未连接」而不是崩。

## 这一版有什么 / 没有什么

有：

- 左栏（概览 / 插件与网页 / 设置），244 宽，跟 mac 版同一套信息架构
- 概览八张卡：磁盘、存图、阅读、影音、巡检、插件服务、最近日报、工作日志
- 插件列表：每个服务的端口、在线状态，一键用系统浏览器打开
- 设置：端口 / 令牌 / 配置文件路径 / 数据根 / 本体版本与运行时长

没有（下一轮再说）：

- **窗口内嵌网页**：SwiftCrossUI 的 WinUI 后端没实现 `BackendFeatures.WebViews`
  （只有 AppKit 后端有），`WebView` 在 Windows 上不可用。现在走系统浏览器；
  要内嵌得自己接 WebView2 的 WinUI interop。
- **表格**：`BackendFeatures.Tables` 同样只在部分后端有，所以卡片里没有 `Table`。
- **托盘、窗口拖拽改布局、皮肤/材质**：mac 版那套 `ResizeHandles` / `Surface` 是
  AppKit 自绘，SwiftCrossUI 里没有对应物，重做要单独设计。
- **服务的启停**：`POST /api/apps/stop|launch` 要走主 token，客户端目前只读。
