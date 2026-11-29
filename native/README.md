# native/ · macOS 原生本体

**这个目录不是独立项目，它就是主仓 Moshan 的 macOS 应用。** 在仓库根跑
`bash native/Tools/build-app.sh` 一条命令出包，装到 `~/Applications/MoshanNative.app`。

Swift + AppKit，**不嵌任何网页**。旧壳（`src-tauri/`，Tauri + WKWebView）2026-11-29 起在 macOS 上
退役，只剩 Windows / Linux / Android 还在用；macOS 这条线由本目录接管。它不只是「壳」——
自己就是本体：探活中台、没起来就拉起、崩了重启、菜单栏常驻。中台服务（`rust/`，220 条路由）
继续跑，浏览器与手机端的网页模式完全不受影响。

```
MoshanNative.app
├── Contents/MacOS/MoshanNative    Swift 界面 + 服务托管（约 930 KB）
├── Contents/MacOS/moshan          中台 sidecar（Rust，约 21 MB）
└── Contents/Resources/assets/     dash.html / ui.html / hostwork_ui.html（网页模式仍用）
```

## 界面

- **左栏**：「工作台」组（多块板，右键改名 / 复制 / 删除）＋「功能」组（插件列表，带在线圆点）
- **顶栏**：问候、日期、四个数（待办 / 行程 / 流水 / 入库）、服务状态胶囊、刷新
- **主区**：两列 masonry 卡片；卡片右键上移 / 下移 / 从这块板移除
- 关窗只是收起，点 Dock 回来；⌘Q 退出但**不停服务**（手机那端还要用）
- 菜单栏图标：状态、启停重启服务、服务日志、磁盘权限、登录自启、退出

已原生化 6 张卡（真数据，不是占位）：待办（可勾选，`POST /api/notes` 整份覆盖）、行程、
工作流水、服务与磁盘、看图与阅读、Agent 监控。其余卡是「待迁移」占位，带一个
「在浏览器打开网页版」的次要入口，功能不断链。

## 代码结构

| 文件 | 干什么 |
|---|---|
| `ServiceHost.swift` | 中台进程托管：探活 → spawn → 4 秒看门 → 崩溃重启（连败 3 次停手）→ 手动停不自愈 |
| `Tray.swift` | 菜单栏常驻；登录自启优先 `SMAppService`，被拒则退回写 LaunchAgent |
| `MainWindow.swift` | 窗口装配，左栏 + 顶栏 + 主区，60 秒轮询 + 窗口激活重拉 |
| `Sidebar.swift` | 左栏：工作台组 + 功能组 + 右键菜单 |
| `BoardArea.swift` | 两列 masonry；宽度跨 1020pt 才分两列 |
| `Cards.swift` | 六张原生卡 |
| `Hub.swift` / `API.swift` | 数据层：URLSession + `x-token`，失败落 `/tmp/moshan-native.log` |
| `Boards.swift` | 板清单，存 UserDefaults `moshan.boards.v1` |
| `MoshanConfig.swift` | 只读 `~/Library/Application Support/Moshan/config.json`（token / 端口） |
| `Theme.swift` | 颜色与共享控件（`CardBox` / `FlippedView` / 自绘选中态） |

## 构建

在**仓库根**执行（脚本会把 `rust/target` 与 swift 的 `.build` 都挪到本机缓存盘，别在 exFAT 上硬编）：

```bash
bash native/Tools/build-app.sh     # 编译 + 组装 + sidecar/页面/图标 + ad-hoc 签名 + 装到 ~/Applications
open ~/Applications/MoshanNative.app
```

包里的 sidecar 取 `~/Library/Caches/moshan-tauri-target/release/moshan-server`（有就优先），
没有才回落到 `rust/target/release/`。所以改完 Rust 先 `cargo build --release -p moshan-server`，
再跑一次上面的命令，包里才是新的中台。

装到**固定路径** `~/Applications/MoshanNative.app` 是有意的：用户要在「系统设置 → 隐私与安全性
→ 完全磁盘访问」里指认它，路径每次都变的话，授权过一次也会丢。

环境限制：

- 本机只有 Command Line Tools，没有 Xcode → `swift build` 必须带 `--disable-sandbox`，否则
  `sandbox_apply: Operation not permitted`
- **没有 Xcode 就用不了 SwiftUI**：`@State` / `@StateObject` 是宏，依赖 `SwiftUIMacros` 插件，
  CLT 的 `usr/lib/swift/host/plugins/` 里只有 ObservationMacros 和 SwiftMacros，一写就报
  `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`。
  **所以界面是纯 AppKit**（NSStackView + Auto Layout + 自绘），别再试 SwiftUI

## 三条硬规矩（都是踩出来的）

1. **sidecar 必须放 `Contents/MacOS/moshan`，不能放 `Contents/Resources/`** —— 服务端靠
   「可执行文件旁边找 `../Resources/assets/dash.html`」认 `app_dir`；认不出就退回
   `CARGO_MANIFEST_DIR`（外挂卷上的源码路径），第一个同步 `open` 直接卡死、端口永远绑不上
2. **spawn 必须带 `MOSHAN_NO_BOOT=1`** —— 否则 `boot::prepare()` 会去 `~/Documents` 建目录
   （撞 TCC，同步 open 一卡几十秒），还会在端口被占时自己换口写回 config
3. **不要设 `MOSHAN_HOME`** —— 那是「数据根」不是「配置目录」，指错等于全新安装

## AppKit 的四个坑

- 系统「强调色」是石墨灰（`AppleAccentColor=-1`），直接用 `controlAccentColor` 整个界面发灰 →
  主色写死 `#4f46e5` / 深色 `#a49dfb`（跟网页版 `--pri` 一套）
- 约束要在 `addArrangedSubview` **之后**加：之前两边没有共同祖先，AppKit 静默丢弃，
  行会按内容宽度缩着排
- `NSScrollView.documentView` 要套一层 `isFlipped` 的容器，否则栈贴到底部
- `.fullSizeContentView` 会让内容钻到标题栏底下

## 实测对比（2026-11-29，同一份中台）

| | 旧（Tauri + WKWebView） | 新（AppKit） |
|---|---|---|
| App 体积 | 33 MB（壳 10 MB） | 24 MB（壳 934 KB） |
| 壳进程内存 | 37 MB | 46 MB |
| WebKit 辅助进程 | 97 + 9 + 401 = 507 MB | 0 |
| 界面层合计 | 约 544 MB | 46 MB |
| 空闲 CPU | 约 1.0% | 0.0% |
| 线程 | 18 | 6 |
| 冷启动到出窗 | — | 1.0–2.0 s |

中台那个进程两边同一个二进制（90 MB 稳态 / 峰值 488 MB），不计入界面层对比。

## 排查

- `/tmp/moshan-native.log` —— 每次探测、拉起、失败原因
- `~/Library/Application Support/Moshan/logs/sidecar-host.log` —— 由本 App 拉起的 sidecar 的 stdout
- 界面显示「需要磁盘权限」= 端口在听但 HTTP 不回话，多半是 TCC 把 `open()` 卡住了；
  菜单栏 →「磁盘访问权限…」有引导

## 待办

1. 剩下十余张卡逐张原生化（记账 / 日记 / 备忘优先），加拖动排序、改卡片大小
2. 板清单与板布局上服务端（现在只存 UserDefaults，手机端看到的是另一份）
3. 插件页原生化（阅读器用 TextKit、看图用原生图库）
4. Windows：壳换 WinUI 3 / WPF + WebView2，Rust 里四五处 macOS 专有调用加 `#[cfg]`
