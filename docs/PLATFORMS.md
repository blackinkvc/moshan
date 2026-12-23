# 多端形态：桌面壳、网页版、Android

本文件说明「一套服务，多种外壳」的分工与构建方式。**业务只有一份**：
`rust/moshan-server`（Rust 重写，220/220 条路由）。外壳只决定「谁把窗口开出来、连到哪里」。
`moshan/` 里的 Python 实现保留为逐字节对拍的对照组，不再是运行路径。

---

## 一、五个目标

| 目标 | 形态 | 业务在哪 | 启动方式 |
|---|---|---|---|
| macOS | Tauri 壳（`.app` / `.dmg`） | 本机 sidecar | 双击 → 壳拉起 sidecar → 窗口导航到 `127.0.0.1:<local_port>` |
| Windows | Tauri 壳（NSIS 安装包） | 本机 sidecar | 同上 |
| Linux | Tauri 壳（`.deb` / `.AppImage`） | 本机 sidecar | 同上 |
| 网页版 | 无壳 | 本机服务 | 服务跑起来后浏览器直接开 `http://127.0.0.1:<local_port>` |
| Android | Tauri 壳（APK，**控制器**） | 远端桌面机 | 填地址/端口/令牌 → 加载对方页面 |

关键点：**桌面壳与网页版共用同一个服务进程**。壳启动时先探 `/api/ping`，已经有实例在跑
就直接复用，不再起第二个（否则两个实例会各写各的账，端口还会顺延到别的机器看不懂的号码）。

---

## 二、为什么 Android 是「控制器」

Android 跑不了桌面 sidecar：Linux 二进制依赖 glibc，Android 是 bionic，二者不兼容；
即便交叉编译成功，`launcher.py` 依赖的本机探测（libproc/psutil 采样、openssl 证书生成）
在 Android 沙箱里也不成立。三条路里选最省的一条：

| 方案 | 代价 | 结论 |
|---|---|---|
| Chaquopy 内嵌 CPython | 插件生态（`extplugins.py` 动态 import）基本作废，包体 +50 MB | 不做 |
| 核心重写成 Rust | 见 `MIGRATION-ASSESSMENT.md`：212 路由 + 双平台采样，数周且期间不可用 | 不做 |
| **远端控制器** | 需要桌面机可达（Tailscale 或 `allow_lan`） | **采用** |

因此 APK 装完先显示 `connect.html`：填地址、端口、令牌，探测可达后跳到
`http://<桌面机>:<端口>/?k=<令牌>` —— 根路径 `/` 是**口袋页**（`ui.html`：AI 对话 / 墨录 / 存），
不是整个中台 `/dash`。手机侧一律明文 HTTP（安卓不信任自签证书），
所以桌面机的 `plain_port`（默认 8322，同时绑局域网 IP 与 Tailscale 地址）就是给它的入口。

**免手填连接（2026-12-23）**：
- **桌面端二维码**：服务端每次启动在状态目录（`config.json` 旁）写 `connect-qr.png` 与
  `connect-qr.txt`。二维码内容 `moshan://pair?h=<局域网ip:8322>,<tailscale-ip:8322>&k=<令牌>`，
  App 里点「扫码连接」拍这张图（`jsQR` 本地解码，不需要相机权限）→ 自动填地址/端口/令牌并逐个试通进入。
- **局域网自动发现**：桌面端起 UDP 5354 应答（`MOSHAN_DISCOVER` → `{"app":"moshan","name","hosts"}`，
  **不含令牌**）；App 启动（`discover_hosts`）向 `255.255.255.255` 与本机 `/24` 广播，找到后自动填地址，
  令牌只需手填一次并记在 `localStorage`。下次打开若上次地址还能连，直接进口袋。
- **探活放 Rust 侧**（`probe_host`）：Android 上壳页面固定是 `https://tauri.localhost`，
  页面里 `fetch('http://…/api/ping')` 会被混合内容策略直接拦掉——这是之前「填对了也一直提示连不上」的真因；
  进口袋也改走原生导航 `open_remote`，不依赖页面跨源跳转。

**APK 从哪下（不走 GitHub）**：口袋页右上角 `⋯` →「安卓 App · 下载 APK」是**相对地址**
`/api/android/apk`，由桌面机的中台直接发给同一局域网 / Tailscale 下的手机，不绕外网。
服务端在 `<状态目录>/updates/` 里找安装包：优先 `Moshan-android.apk`，否则取最新的 `*.apk`；
支持 Range 断点续传，和别的接口一样要令牌（口袋页链接自带 `?k=`）。文件不存在时回 404 JSON。
部署新 APK 只需把文件拷到该目录并覆盖（macOS 状态目录是
`~/Library/Application Support/Moshan/updates/`），无需重启服务。
当前包（2026-12-22 起）：release · 仅 arm64-v8a · strip + LTO，约 **7.1 MB**（7,477,501 字节；
此前 debug 通用包 4 ABI 未剥符号是 463 MB）。

**口袋 AI 对话的离线存档（2026-12-22）**：口袋页的 AI 对话只存在页面
`localStorage`（`pocket_ai_msgs`，最近 24 条），服务端没有历史接口；断网时远端页面
根本加载不出来，所以壳随包带一份本地阅读页 `frontend/pocket-offline.html`。

- **数据怎么进壳**：口袋页在壳的 WebView 里每次 `aiSave()` 后调
  `pocket_chat_save { messages, host }`；Rust 侧 `src-tauri/src/pocket_chat.rs` 清洗
  （只留 user/assistant，assistant 另留 reasoning/sources/finish_reason，单条截 12000 字，
  最多 200 条）后原子写到 `app_data_dir()/pocket/chat.json`。页面 `localStorage` 为空时
  （清过站点数据 / 换设备）会反过来调 `pocket_chat_get` 从壳里恢复最近 24 条。
- **远端来源怎么拿到命令权限**：口袋页是 `http://<桌面机>:<端口>/`，属于 Tauri 的远端
  origin，默认调不到自定义命令。`build.rs` 用 `AppManifest` 登记 `pocket_chat_save/get/meta`
  三条命令生成 `allow-pocket-chat-*` 权限，`capabilities/pocket-remote.json` 用
  `remote.urls: ["http://*", "http://*:*"]` 只对 http 远端放行这三条（`http://*` 只匹配
  默认端口，带端口的 8322 必须靠 `http://*:*`，有单测钉着）。本地页（connect / 离线页）
  的权限加在 `capabilities/default.json`。
- **离线页看什么**：`pocket-offline.html` 按口袋气泡样式还原对话（含思考过程折叠、
  来源链接、长度截断提示），顶部显示保存时间与条数；连接页显示「保存于 … · N 条」。
- **浏览器（没有壳）**：AI 面板的「保存」改为导出 `.md` 文件（`<a download>`，手机 Chrome
  也能下），不依赖壳。
- **范围**：只做口袋这一件事，不缓存 `/api/tasks` / `/api/rounds` 之类中台数据。
- 注意：`tauri::mobile_entry_point` 之前一直缺，Android CI 的 `rustBuild*` 会报
  「does not include required runtime symbols」；本次已在 `lib.rs` 的 `run()` 上补
  `#[cfg_attr(mobile, tauri::mobile_entry_point)]`。

---

## 三、为什么 Windows 不做 Swift 原生

2026-12-05 走过一次弯路，记在这里免得再走。

背景：为了让 Windows 也拿到「原生控件观感」，试过用 SwiftCrossUI（一套 SwiftUI 风格代码
同时出 macOS 的 AppKit 和 Windows 的 WinUI 3）重写一遍工作台。**结论：不划算，已废弃。**

| 做法 | 要写的 UI | 实况 |
|---|---|---|
| **Tauri 壳 + `dash.html`** | **1 套**（`dash-src/` → 单文件） | 壳 538 行 Rust；Windows 已出包，`desktop (windows-x64)` 绿 |
| SwiftCrossUI 双原生 | 2 套 | macOS 那套 25,837 行要看齐，Windows 得再写一遍同等体量 |

三个决定性理由：

1. **mac 的卡片本来就是自绘的。** `cardShell` / `TapChip` / `CardGrid.pack` 全是 AppKit
   手工排布，不是系统控件。既然两边都在自绘，「原生观感」这个理由就不成立了 ——
   用 HTML/CSS 自绘反而改一版不用重编译。
2. **WinUI 后端缺件。** SwiftCrossUI 0.11 的 `WinUIBackend` 没实现
   `BackendFeatures.WebViews` 和 `Tables`：插件内嵌页、表格在 Windows 上直接没有。
3. **Windows 二进制只能在 Windows / CI 上编。** 交叉编译要 Windows SDK + MSVC，
   本机改一行就得推一次 CI 等二十分钟，迭代速度差一个量级。

所以形态定为：**mac 保留 `native/`**（真·玻璃材质、托盘、启动速度是真实收益，值得写两遍），
**Windows / Linux 走 Tauri 壳 + 同一份 `dash.html`**。

历史目录 `native-windows/` 与 `.github/workflows/windows-app.yml` 已于 2026-12-05 删除。
将来若要重启这条路，前提是 SwiftCrossUI 补上 WebViews/Tables 且发 1.0 —— 只补一项不够。

## 四、sidecar 的命名规则（最容易踩的一条）

Tauri 的 `externalBin` 只认「带目标三元组后缀」的文件名，打包时自动去掉后缀：

```
src-tauri/binaries/moshan-aarch64-apple-darwin
src-tauri/binaries/moshan-x86_64-apple-darwin
src-tauri/binaries/moshan-x86_64-pc-windows-msvc.exe
src-tauri/binaries/moshan-x86_64-unknown-linux-gnu
```

名字不对的报错是 `binary not found for target ...`，看起来像配置问题，其实是文件名少了后缀。
生成方式一条命令（会顺带做 macOS 的 ad-hoc 签名，内层没签外层必坏）：

```bash
bash scripts/stage-sidecar.sh
```

**为什么 sidecar 现在是 Rust 单二进制**：`externalBin` 只复制一个可执行文件。服务端全量
Rust 之后，拷进去的就是 `moshan-server` 本身 —— 没有解释器、没有 `_internal/` 目录、
没有首启解包，冷启动是毫秒级。需要对照旧实现时才用 `bash scripts/stage-sidecar.sh --python`
打一次 PyInstaller onefile。

---

## 五、构建

### 本地（macOS，已实测）

```bash
bash scripts/tauri-build.sh            # 完整打包
bash scripts/tauri-build.sh --debug    # 开发构建
```

脚本做三件事：缺 sidecar 就补 → 检测文件系统（exFAT 时把 `target/` 挪到本机盘）→ 调
`cargo tauri build`。

**为什么必须检查文件系统**：仓库常放在 exFAT 移动硬盘上，macOS 会在 `target/`、`capabilities/`
里撒 `._xxx` 元数据文件。tauri 的构建脚本读到这些非 UTF-8 文件会报
`stream did not contain valid UTF-8`，位置指向权限生成，容易误判成配置写错。

### CI

`.github/workflows/tauri.yml`，三个桌面目标跑同一套步骤（装 CLI → 装系统依赖 →
打 sidecar → 服务端冒烟 → 构建 → 壳冒烟），Android 单独一个 job。

冒烟判据与 `build.yml` 一致：**进程起来不算数，要拿到 `/api/ping` 的 200**。
打 sidecar 那一步已经在 Linux/Windows 上 `cargo build` 过服务端，紧接着的「服务端冒烟」
直接跑这个二进制（`MOSHAN_HOME` 指到临时目录、`MOSHAN_RS_PORT=18400`、关调度），
把「能编译」推进到「能应答」。它和壳的冒烟分开：服务端挂了不该被壳的 GUI 问题掩盖。
Linux runner 没有显示服务，GUI 起不来，所以壳那一侧只验证两件事：`ldd` 无 `not found`
（壳的依赖完整）+ sidecar 能应答。GUI 由 macOS / Windows 两个 job 覆盖。

---

## 六、三平台差异表（服务端行为）

macOS 以外没有 `open` / `sips` / `unzip` 这些系统命令，服务端把这几类动作收敛到了两个
crate 级模块：`src/sysopen.rs`（打开路径/网址）与 `src/imaging.rs`（缩略图/格式转换），
解压打包走 `zip` crate。下表是**当前代码的真实行为**，不是计划：

| 动作 | macOS | Linux | Windows | 降级 / 说明 |
|---|---|---|---|---|
| 打开目录或文件（`/api/inbox/open`、`/api/ledger/open`、`/api/report/open`、`/api/reveal`） | `open <路径>` | `xdg-open <路径>` | `cmd /C start "" <路径>` | Linux 没装 `xdg-open` 时起进程就失败：`/api/ledger/open` 回 `{"ok":false,"error":…}`，`/api/inbox/open` 静默（与 Python 的返回形状一致） |
| 在文件管理器里**定位选中**某个文件（`sysopen::reveal_path`） | `open -R <路径>` | `xdg-open <父目录>` | `explorer /select,<路径>` | Linux 没有 `-R` 等价物，只能打开父目录；当前没有路由调用它（Python 也没有「定位到某文件」的接口） |
| 用默认浏览器打开网址（`MOSHAN_OPEN=1` 时自举打开 `/welcome`） | `open <url>` | `xdg-open <url>` | `cmd /C start "" <url>` | Windows 的 `start` 第一个引号参数是窗口标题，代码固定传空串，否则带空格的 URL 会被当标题吞掉 |
| 缩略图（`/api/thumb`、`/api/ledger/img`、`/api/browse?inline=1`、账本换图 `replace_image`） | `sips -Z`（与 Python 逐字节一致） | `magick` → `convert` → `ffmpeg` 依次探测 | 同 Linux（`magick.exe` / `convert.exe` / `ffmpeg.exe`） | 四个入口现在都收敛到 `storage::make_thumb` → `imaging`；三个外挂都没有就返回失败，调用方退回原图。**Python 在非 mac 上直接 `return None`**，这里是比 Python 好，不是必须 —— 判「Linux 有缩略图」前先确认机器上真装了这三个之一 |
| heic/heif → jpg（图集入库） | `sips -s format jpeg` | 跳过这张图 | 跳过这张图 | Python 的 `linkbox.SIPS` 也写死 `/usr/bin/sips`，失败路径相同；跳过不会让整个图集失败 |
| 打包下载（`/api/zip`） | 自写 zlib FFI，与 `zipfile` **逐字节一致** | `zip` crate | `zip` crate | 非 mac 的容器头（version made by 等）可能与 `zipfile` 不同；**条目名、顺序、内容一致**，解压结果相同 |
| 推送包解包（`/api/update/push`） | `zip` crate | `zip` crate | `zip` crate | 三平台同一份实现；zip-slip（`../`）与后缀白名单在解包前逐条判定，与 Python `pushupd._safe_name` 同口径 |
| 证书 / 日志 / 版本目录 | `~/Library/Application Support/Moshan/{certs,logs,versions}` | `$XDG_STATE_HOME/moshan/…`（缺省 `~/.local/state/moshan/…`） | `%APPDATA%\Moshan\…` | 由 `paths.rs` 与 `boot.rs` 建目录，位置与 `moshan/paths.py` 一致 |
| 进程存活 / 终止（心跳、灰测取消） | `kill(pid, 0)` / `SIGTERM` | 同 macOS | `OpenProcess` / `TerminateProcess` | 原来散在几个文件里直接调 `libc::kill`，Windows 编不过；现在统一在 `hostwork::platform::{proc_alive, terminate}` |
| 「这个文件能不能跑」（`which`、找 CLI） | `mode & 0o111` | 同 macOS | 扩展名在 `PATHEXT` 里 | `platform::is_exec_file`；`shutil.which()` 的对位实现 |
| `chmod +x`（生成的脚本、解包出来的二进制） | 真改权限位 | 同 macOS | 空实现 | `platform::add_exec_bits` |
| 负载（`os.getloadavg`） | 有 | 有 | **没有这个口径**，返回 `null` | `platform::load_avg()`。返回 `None` 而不是 `[0,0,0]`：0 看起来像「机器很闲」，与「没这个指标」是两件事 |
| 文件 inode（增量扫判「换文件了没」） | `st_ino` | `st_ino` | NTFS 文件索引号（`file_index()`） | `platform::file_inode`；`sim_windows` 在 mac 上取不到 Windows 的 `MetadataExt`，退化成 0（每次当新文件重扫，只影响缓存命中率） |
| 开机时刻 / 物理内存 / CPU 计数 | `sysctl` + `mach` | `/proc` + `sysconf` | `GetTickCount64` + `GetSystemInfo` | 都在 `hostwork::platform` 里按 `target_os` 分派；`sim_linux` / `sim_windows` 两个 feature 用 `all(unix, not(feature = "sim_windows"))` 这种写法把分支翻到对面，好在 mac 上过类型 |
| 数据根（媒体） | `~/Documents/Moshan` | 同 macOS | 同 macOS | 可用 `MOSHAN_HOME` 或 `config.json` 的 `library_dir` 覆盖；**位置与格式都不许动**，否则用户已有数据会「消失」 |
| 数据根（运行） | `~/Library/Application Support/Moshan/data` | `$XDG_STATE_HOME/moshan/data`（缺省 `~/.local/state/moshan/data`） | `%APPDATA%\Moshan\data` | `paths::runtime_dir`；可用 `config.json` 的 `runtime_dir` 覆盖。**账目 / 日志 / 缓存 / 工作台 / 虫巢 / 传输**这些高频小文件归这里，媒体与文章留在上面那个根。首次启动会把老用户媒体根里的这些目录搬过来（先复制、校验文件数与字节数、一致才删源；`.runtime-migrated.json` 写过就不再搬） |
| 自启动 / 服务安装 | 不做 | 不做 | 不做 | 服务端不写 launchd plist、systemd unit 或计划任务；自启由安装包 / 桌面壳负责（mac `.app`、Windows NSIS、Linux `.deb`/AppImage 的桌面项）。代码里对 `LaunchAgents` 的读取只用于「某个外部插件有没有注册」，不是安装逻辑 |

---

## 七、已验证 / 未验证

| 项 | 状态 | 说明 |
|---|---|---|
| macOS 壳编译 | ✅ `cargo check` 通过 | 在 APFS 构建目录下 |
| macOS 壳端到端（起服务、导航、签名） | ⚠️ 待跑 | 需要完整 `tauri build` + 真实 sidecar |
| Windows 壳 | ✅ CI 出包并冒烟 | `desktop (windows-x64)` 已绿，产物 `moshan-desktop-windows-x64`（7.8 MB）。冒烟链路：起 exe → 等 `config.json` → `/api/ping` 返回 200 |
| Linux 壳 | ⚠️ 仅配置正确 | 本机无 Linux，CI 只验依赖与 sidecar |
| Android APK | ✅ CI 出包（release · 仅 arm64-v8a · strip + LTO） | `tauri.yml` 的 `android` job：`tauri android build --apk --target aarch64`（Tauri 默认即 release，没有 `--release` 参数），release 签名走 Secrets（`ANDROID_KEY_*`）；产物经桌面机 `/api/android/apk` 直发（不走 GitHub）。本机无 Android SDK/NDK；真机上的远端 IPC 放行与离线阅读待验 |
| 网页版 | ✅ 未受影响 | 与改造前完全一致，没有改任何路由或端口逻辑 |
| 三平台「打开」/ 缩略图 / 解压 / 进程 | ⚠️ 仅 macOS 实跑 | macOS 上逐个调过（`open` 打点、缩略图字节、zip 逐字节）；Linux/Windows 分支按源码实现，由 CI 冒烟（`cargo build` + `/api/ping` 200）覆盖，未在真机点过 UI |

### 本地怎么验「另外两个平台能编」

本机只有一个 target（Homebrew 的 rustc，没有 rustup），交叉 `cargo check --target x86_64-pc-windows-msvc`
也过不去：`ring` 的 build.rs 要为该 target 调 cc/nasm，本机没有 Windows 交叉 C 工具链。
所以「Windows/Linux 能编过」拆成两条本地可查的判据：

```bash
cd rust
# 1) 把平台分支翻到对面，让对面那份代码参与类型检查
CARGO_TARGET_DIR=/tmp/rs-lin cargo check --features sim_linux   --message-format short
CARGO_TARGET_DIR=/tmp/rs-win cargo check --features sim_windows --message-format short

# 2) 反向静态检查：每处平台专有 API 是否真落在「对面平台会被编掉」的 cfg 块里
python3 scripts/rust-portability.py            # 加 --ci 则命中即退出 1
```

第二条是必要的：`sim_windows` 在 mac 上 `unix` 恒真，裸 `#[cfg(unix)]` 里的
`std::os::unix` / `libc::` 照样能编过 —— 编译器看不出问题，静态检查能。当前基线是
`74 处平台专有 API，全部已隔离，未隔离 0`。真正的三平台编译在 CI 的 matrix 上用原生
`cargo build` 完成。

---

## 八、许可证落地

| 项 | 位置 |
|---|---|
| MIT 全文 | `LICENSE-MIT`（由原 `LICENSE` 改名，内容未改） |
| Apache-2.0 全文 | `LICENSE-APACHE`（取自 cargo registry 的标准文本，含 APPENDIX） |
| 包元数据 | `src-tauri/Cargo.toml` 的 `license = "MIT OR Apache-2.0"` |
| 安装包展示 | `tauri.conf.json` 的 `bundle.licenseFile`，并把两份全文打进 `bundle.resources` |
| 新增 Rust 源码 | 每个文件头两行：`SPDX-License-Identifier: MIT OR Apache-2.0` + 职责/不做 |
| README / 关于页 | 徽章与结尾改为 `MIT OR Apache-2.0`，链接分别指向两份全文 |

---

## 九、macOS 隐私授权与「静默卡死」

媒体根默认在 `~/Documents/Moshan`，用户常把 `02-媒体` / `04-存图` 软链到外挂卷。
这两处都在 macOS 的 TCC 管辖下（「文稿」文件夹、可移除宗卷）。**没授权的进程拿到的
不是 `EPERM`，而是 `open()` 直接停在核心里等授权结果** —— 表现为接口一直不返回、
超时也拿不到错误，而不是报错。

2026-11-27 实测：一个没授权的 `.app` 进程里 10 条线程同时停在内核 `open()` 上，
`/api/dash`、`/api/notes`、`/api/worklog` 全部无响应，只读运行数据根的 `/api/ledger`、
`/api/brief` 却毫秒级返回。用同一份 sidecar 二进制从终端起（终端早有授权）跑同样的
路径，全部 200 —— 所以「是不是文件太大 / 卷坏了 / 代码死锁」都排除掉了，就是对进程
身份的授权问题。

两条应对，缺一不可：

1. **用户侧**：系统设置 → 隐私与安全性 → 完全磁盘访问权限，勾上 `Moshan.app`，重启 app。
   走「完全磁盘访问权限」而不是等弹窗，是因为 ad-hoc 签名每次重签都会换 cdhash，
   弹窗那条授权在重签后会失效，而 FDA 可以一次给到底。
2. **代码侧**：`paths::spawn_library_probe` 在后台探媒体根（4 秒超时），探不通就置
   `blocked`；所有要读媒体根的入口（`images::{gallery,reader,media,files}`、`notes`、
   `pending` 的读写、`worklog`、日报 `report::run`、趋势 `read_run`）先问
   `library_ready()`，不通就返回同形状的空块 / 跳过写盘。**写盘入口跳过是关键**：
   读空后再落盘会把用户真数据覆盖成空清单。

改这里的红线：不要为了「让它先跑起来」把 `library_ready()` 的默认值改成 `false`，
也不要删掉写盘那道闸。看门线程重试 10 次后停止，授权后需重启 app。
