// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：`updater.py` 的安装段 —— `app_bundle` / `in_place_blocked` /
//       `apply_in_place` / `launch_installer` / `cleanup`。
// 不做：检查与下载（update.rs / download.rs），也不做安装以外的业务判断。
//
// 为什么是三段式（见 updater.py 的模块注释）：运行中的 .app 有一部分文件被系统
// 锁着，替换到一半就崩。所以这里只做「解压 → 验签 → 起 helper」，真正的
// `mv` 旧包 / 复制新包在 HELPER 里，由它等**本进程真的退出**之后动手。
//
// 与 Python 的两处实现差异（都写在汇报里）：
//   1. 解压用 `zip` crate，不再调 `ditto -xk` / `/usr/bin/unzip` —— 那两个在
//      Windows 上根本不存在。代价：不还原 Mac 的扩展属性与资源叉（zip 里本来
//      也不带），签名校验用的是包内文件的字节，够用。
//   2. `cleanup` 的 state 目录从 `paths::state_dir()` 现取（Python 也是每次现取），
//      所以签名保持 `cleanup(keep)`。

#![allow(dead_code)]

use crate::paths::Ctx;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant, SystemTime};

/// `updater.apply_in_place()` 的返回：app / work / hint。
pub struct ApplyInfo {
    pub app: PathBuf,
    pub work: PathBuf,
    pub hint: String,
}

/// 原文，前端直接显示。
pub const APPLY_HINT: &str = "正在更新：程序会自己关掉再打开，约 3 秒。设置和文件都不会动。";

// ---------------------------------------------------------------- app 本体

/// `updater.app_bundle()`：当前进程所在的 .app。
///
/// `MOSHAN_APP_BUNDLE` 只给测试与自动验收用，正常路径读自身位置 —— 测试里绝不能
/// 让 helper 去替换正在运行的服务，所以把它指到一个 /tmp 下的假 bundle。
pub fn app_bundle() -> Option<PathBuf> {
    if let Some(v) = std::env::var_os("MOSHAN_APP_BUNDLE") {
        if !v.is_empty() {
            return Some(PathBuf::from(v));
        }
    }
    let exe = std::env::current_exe().ok()?;
    // Python 侧是 `Path(sys.executable).resolve()`：resolve 失败就当没有。
    let exe = std::fs::canonicalize(&exe).ok()?;
    exe.ancestors()
        .find(|p| p.extension().map(|s| s == "app").unwrap_or(false))
        .map(|p| p.to_path_buf())
}

/// `os.access(dir, os.W_OK)`：按**真实**权限问系统，不看 owner/group 推导。
/// 只读 mode 位（`Permissions::readonly`）在 555 上碰巧也对，但 Windows 的
/// 只读位语义完全不同，所以 unix 走 access、其它平台退回只读位判断。
fn writable(dir: &Path) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        let Ok(c) = std::ffi::CString::new(dir.as_os_str().as_bytes()) else {
            return false;
        };
        unsafe { libc::access(c.as_ptr(), libc::W_OK) == 0 }
    }
    #[cfg(not(unix))]
    {
        std::fs::metadata(dir)
            .map(|m| !m.permissions().readonly())
            .unwrap_or(false)
    }
}

/// Windows 上「这台机器跑的是安装出来的副本」的判据。
///
/// **为什么不直接看 `ctx.frozen`**：那一位判的是「资源目录在 `.app` 包里」，
/// Windows 上永远为 false；它的下游还决定了可写数据落哪儿（`assets/` 还是
/// state_dir），为了更新去动它会把已有的 `pocket.jsonl` 搬到另一个目录。
/// 更新只关心「有没有可替换的安装目录」，所以单独判：
///   · 页面资源目录正好叫 `assets`，且与 sidecar 的 exe 同级（Tauri 的排布
///     `%LOCALAPPDATA%\Moshan\moshan.exe` + `assets\`）；
///   · 或同级有 `uninstall.exe` / `unins*.exe`（安装器留下的痕迹）。
///
/// 开发态从 `target/release` 跑时，`app_dir` 会退回源码目录 `moshan/`，
/// 文件名不是 `assets`，两条都不成立 —— 不会误判成安装版。
pub fn windows_installed(ctx: &Ctx) -> bool {
    if !cfg!(windows) {
        return ctx.frozen;
    }
    let Ok(exe) = std::env::current_exe() else { return false };
    let Ok(exe) = std::fs::canonicalize(&exe) else { return false };
    let Some(dir) = exe.parent() else { return false };
    let assets_ok = ctx
        .app_dir
        .file_name()
        .map(|n| n.eq_ignore_ascii_case("assets"))
        .unwrap_or(false)
        && ctx.app_dir.parent().map(|p| p == dir).unwrap_or(false);
    let uninst_ok = std::fs::read_dir(dir)
        .map(|it| {
            it.flatten().any(|e| {
                let n = e.file_name().to_string_lossy().to_lowercase();
                n.starts_with("unins") && n.ends_with(".exe")
            })
        })
        .unwrap_or(false);
    assets_ok || uninst_ok
}

/// `updater.in_place_blocked()`：不能原地更新的原因；空串表示可以。
///
/// 五道门一道都不能省：平台 / 是否 frozen / 找不找得到 .app / AppTranslocation /
/// /Volumes/ / 父目录可写。文案是前端直接显示的，一个字都别改。
pub fn in_place_blocked(ctx: &Ctx) -> String {
    if cfg!(windows) {
        // Windows 走「静默覆盖安装」：安装包自己会替换程序目录，数据不在那儿。
        // 唯一的前提是找得到要重新拉起的壳，否则装完没人开窗口，等于把程序藏了。
        //
        // 注意判据是 `windows_installed` 而不是 `frozen`：0.3.19/0.3.20 用 `frozen`
        // 判，而 Windows 上它恒为 false，于是装好的机器也一直回「源码运行，装一次
        // 安装包之后就能一键更新」——一键更新在 Windows 上等于没发。
        if !windows_installed(ctx) {
            return "源码运行，没有可替换的安装目录（装一次安装包之后就能一键更新）".into();
        }
        return if app_exe().is_some() {
            String::new()
        } else {
            "找不到安装目录里的启动程序（像是手动解包放的），这个版本要手动装一次".into()
        };
    }
    if !cfg!(target_os = "macos") {
        return "这个平台走安装程序".into();
    }
    if !ctx.frozen {
        return "源码运行，没有 .app 可以替换".into();
    }
    let Some(app) = app_bundle() else {
        return "找不到 .app 本体（可能被改名或挪出了 bundle）".into();
    };
    let s = app.to_string_lossy().to_string();
    if s.contains("/AppTranslocation/") {
        return "这个 app 正从下载目录 / dmg 里直接运行，系统给了临时路径。先把 Moshan 拖进「应用程序」，之后就能一键更新。".into();
    }
    if s.starts_with("/Volumes/") {
        return "这个 app 在 dmg 里运行。先拖进「应用程序」，之后就能一键更新。".into();
    }
    let parent = app.parent().map(|p| p.to_path_buf()).unwrap_or_default();
    if !writable(&parent) {
        return format!(
            "{} 不可写（可能装成了别人的）。重装到自己的应用程序目录再更新。",
            parent.to_string_lossy()
        );
    }
    String::new()
}

// ---------------------------------------------------------------- helper

/// `updater._HELPER` 逐字照抄（含注释里的中文与 `printf '%s %s\n'`）。
/// 改一个字都会让「回滚」这条路径上的日志对不上。
const HELPER: &str = r#"#!/bin/bash
set -u
PID="$1"; APP="$2"; NEW="$3"; WORK="$4"
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$WORK/apply.log"; }
log "helper 起：pid=$PID app=$APP new=$NEW"
for _ in $(seq 1 240); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.25
done
sleep 1
if kill -0 "$PID" 2>/dev/null; then
  log "旧进程 60 秒仍未退出，放弃替换（不冒险做半个）"
  exit 2
fi
BAK="$APP.moshan-old"
rm -rf "$BAK"
if ! mv "$APP" "$BAK" 2>>"$WORK/apply.log"; then
  log "挪走旧 app 失败，放弃"
  exit 3
fi
if ! ditto "$NEW" "$APP" 2>>"$WORK/apply.log"; then
  log "复制新 app 失败，回滚"
  rm -rf "$APP"
  mv "$BAK" "$APP"
  open "$APP"
  exit 4
fi
xattr -dr com.apple.quarantine "$APP" 2>/dev/null
rm -rf "$BAK"
if open "$APP" 2>>"$WORK/apply.log"; then
  log "替换完成，已重新打开"
else
  log "替换完成，但 open 没成功 —— 让用户自己双击一次"
fi
exit 0
"#;

/// 解压到 `dest`。`ditto -xk` 的替身：保留 unix mode（新 app 里的可执行位丢了，
/// `open` 就起不来），挡掉 zip-slip（`enclosed_name` 会拒绝绝对路径与 `..`）。
fn extract_zip(pkg: &Path, dest: &Path) -> Result<(), String> {
    let f = std::fs::File::open(pkg).map_err(|e| format!("解压失败：{e}"))?;
    let mut ar = zip::ZipArchive::new(f).map_err(|e| format!("解压失败：{e}"))?;
    std::fs::create_dir_all(dest).map_err(|e| format!("解压失败：{e}"))?;
    for i in 0..ar.len() {
        let mut zf = ar.by_index(i).map_err(|e| format!("解压失败：{e}"))?;
        let Some(rel) = zf.enclosed_name() else {
            // 越界条目：直接跳过，别让它写到 work 之外。
            continue;
        };
        let out = dest.join(&rel);
        let mode = zf.unix_mode();
        let is_dir = zf.is_dir();
        if is_dir {
            drop(zf);
            if let Err(e) = std::fs::create_dir_all(&out) {
                return Err(format!("解压失败：{e}"));
            }
        } else {
            if let Some(parent) = out.parent() {
                if let Err(e) = std::fs::create_dir_all(parent) {
                    return Err(format!("解压失败：{e}"));
                }
            }
            let mut dst = match std::fs::File::create(&out) {
                Ok(v) => v,
                Err(e) => return Err(format!("解压失败：{e}")),
            };
            if let Err(e) = std::io::copy(&mut zf, &mut dst) {
                return Err(format!("解压失败：{e}"));
            }
            drop(dst);
            drop(zf);
        }
        #[cfg(unix)]
        {
            if let Some(m) = mode {
                use std::os::unix::fs::PermissionsExt;
                // 有些打包工具给目录条目的 mode 是 0：照抄会得到一个 000 的目录，
                // 后面的文件全写不进去。0 当「没给」，目录再补上属主 rwx。
                if m & 0o777 != 0 {
                    let m = if is_dir { (m & 0o7777) | 0o700 } else { m & 0o7777 };
                    let _ = std::fs::set_permissions(&out, std::fs::Permissions::from_mode(m));
                }
            }
        }
        #[cfg(not(unix))]
        {
            let _ = (mode, is_dir);
        }
    }
    Ok(())
}

/// 先看 `new/` 直下（对应 `glob("*.app")`），再递归（对应 `rglob("*.app")`）。
fn find_app(root: &Path) -> Option<PathBuf> {
    let entries = |d: &Path| -> Vec<PathBuf> {
        std::fs::read_dir(d)
            .map(|it| it.flatten().map(|e| e.path()).collect())
            .unwrap_or_default()
    };
    let is_app = |p: &Path| p.extension().map(|s| s == "app").unwrap_or(false);
    let direct = entries(root);
    if let Some(p) = direct.iter().find(|p| is_app(p)) {
        return Some(p.clone());
    }
    // 广度/深度顺序与 pathlib 的 rglob 不完全一致时只影响「多个候选选哪个」，
    // codeload 与 CI 产的包里只有一个 .app。
    fn walk(d: &Path, is_app: &dyn Fn(&Path) -> bool) -> Option<PathBuf> {
        let items: Vec<PathBuf> = std::fs::read_dir(d)
            .map(|it| it.flatten().map(|e| e.path()).collect())
            .unwrap_or_default();
        for p in &items {
            if is_app(p) {
                return Some(p.clone());
            }
        }
        for p in &items {
            if p.is_dir() {
                if let Some(hit) = walk(p, is_app) {
                    return Some(hit);
                }
            }
        }
        None
    }
    walk(root, &is_app)
}

/// `codesign --verify --deep --strict`。签坏的包换上去，用户下次双击就是
/// 「已损坏」，比不更新更糟，所以这道自检是硬门。
///
/// `codesign` 不存在（非 mac、精简系统）→ 跳过，照 Python 的 `v is None`；
/// 180 秒超时同样按「没验成」跳过（Python 把 TimeoutExpired 归进 v=None）。
fn verify_signature(new_app: &Path) -> Result<(), String> {
    let mut child = match Command::new("codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(new_app)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(_) => return Ok(()),
    };
    let deadline = Instant::now() + Duration::from_secs(180);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Ok(());
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(_) => return Ok(()),
        }
    }
    let out = match child.wait_with_output() {
        Ok(o) => o,
        Err(_) => return Ok(()),
    };
    if out.status.success() {
        return Ok(());
    }
    let text = String::from_utf8_lossy(&out.stderr);
    let first = text.trim().lines().next().unwrap_or("").trim().to_string();
    Err(format!(
        "新包的签名验不过，已放弃更新：{}",
        if first.is_empty() { "未知原因".to_string() } else { first }
    ))
}

/// 起 helper 并**脱离会话**：`/bin/bash script pid app new work`。
///
/// 必须 setsid（`Popen(start_new_session=True)` 的等价物）：本进程 1.5 秒后会
/// `exit(0)`，helper 落在同一个会话/进程组里就会被一起收走，替换永远做不成。
fn spawn_helper(script: &Path, app: &Path, new_app: &Path, work: &Path) -> Result<(), String> {
    let mut cmd = Command::new("/bin/bash");
    cmd.arg(script)
        .arg(std::process::id().to_string())
        .arg(app)
        .arg(new_app)
        .arg(work)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(unix)]
    unsafe {
        use std::os::unix::process::CommandExt;
        cmd.pre_exec(|| {
            if libc::setsid() == -1 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
    }
    let child = cmd.spawn().map_err(|e| format!("启动更新程序失败：{e}"))?;
    // 不等它（Popen 的语义）。drop 不会杀子进程；本进程退出后它由 launchd/init 收。
    drop(child);
    Ok(())
}

fn set_mode_755(p: &Path) -> Result<(), String> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o755))
            .map_err(|e| format!("启动更新程序失败：{e}"))
    }
    #[cfg(not(unix))]
    {
        let _ = p;
        Ok(())
    }
}

/// `updater.apply_in_place()`：解压 → 验签 → 起 helper → 等自己退出。
///
/// 五道门（`in_place_blocked`）由调用方在进来之前查过 —— 与 `about.update_apply`
/// 的顺序一致：先 reason，再 `suffix == .zip`，然后才进来。
pub fn apply_in_place(pkg: &Path, state_dir: &Path) -> Result<ApplyInfo, String> {
    let app = app_bundle().ok_or_else(|| "找不到 .app 本体".to_string())?;
    let is_zip = pkg
        .extension()
        .map(|s| s.to_string_lossy().to_lowercase() == "zip")
        .unwrap_or(false);
    if !is_zip {
        return Err("这个包不是 zip，没法原地替换（退回打开安装包）".into());
    }

    let work = state_dir
        .join("updates")
        .join(format!("apply-{}", super::util::now_epoch() as i64));
    std::fs::create_dir_all(&work).map_err(|e| format!("解压失败：{e}"))?;
    let new_root = work.join("new");
    extract_zip(pkg, &new_root)?;

    let new_app = find_app(&new_root).ok_or_else(|| "包里没有 .app，像是下错了资产".to_string())?;

    verify_signature(&new_app)?;

    let script = work.join("apply.sh");
    std::fs::write(&script, HELPER).map_err(|e| format!("启动更新程序失败：{e}"))?;
    set_mode_755(&script)?;
    spawn_helper(&script, &app, &new_app, &work)?;

    Ok(ApplyInfo {
        app,
        work,
        hint: APPLY_HINT.to_string(),
    })
}

// ---------------------------------------------------------------- Windows 原地更新

/// 安装目录里的「桌面壳」可执行文件（Tauri 那条线叫 `moshan-desktop.exe`，
/// PyInstaller/Inno 那条线叫 `Moshan.exe`）。
///
/// sidecar 自己的 exe 就在同一目录，所以不能用「找个 exe」了事：更新完要拉起的
/// 是壳（它负责开窗口/开浏览器），不是再起一个 sidecar。`uninstall.exe` 与自身
/// 都必须排除 —— 前者会把刚装好的东西卸掉，后者只能起一个没有界面的服务。
pub fn app_exe() -> Option<PathBuf> {
    if let Some(v) = std::env::var_os("MOSHAN_APP_EXE") {
        if !v.is_empty() {
            return Some(PathBuf::from(v));
        }
    }
    let self_exe = std::fs::canonicalize(std::env::current_exe().ok()?).ok()?;
    let dir = self_exe.parent()?;
    let me = self_exe.file_name()?.to_string_lossy().to_lowercase();
    let mut named: Vec<PathBuf> = Vec::new();
    let mut any: Vec<(u64, PathBuf)> = Vec::new();
    let it = std::fs::read_dir(dir).ok()?;
    for e in it.flatten() {
        let p = e.path();
        let name = p.file_name().map(|s| s.to_string_lossy().to_lowercase()).unwrap_or_default();
        if !name.ends_with(".exe") || name == me || name.contains("uninstall") || name.contains("unins") {
            continue;
        }
        if name == "moshan-desktop.exe" || name == "moshan.exe" || name == "moshan native.exe" {
            named.push(p.clone());
        }
        let size = e.metadata().map(|m| m.len()).unwrap_or(0);
        any.push((size, p));
    }
    // 名字对得上的优先，顺序按「壳 → 旧命名」；都不认识时取最大的那个 exe
    // （安装目录里 sidecar 与壳之外还有各种 runtime，最大的一般就是主程序）。
    for want in ["moshan-desktop.exe", "moshan.exe", "moshan native.exe"] {
        if let Some(p) = named.iter().find(|p| {
            p.file_name().map(|s| s.to_string_lossy().to_lowercase()) == Some(want.to_string())
        }) {
            return Some(strip_verbatim(p.clone()));
        }
    }
    any.sort_by(|a, b| b.0.cmp(&a.0));
    any.into_iter().next().map(|(_, p)| strip_verbatim(p))
}

/// 去掉 Windows 的 `\\?\` 长路径前缀。
///
/// `std::fs::canonicalize` 在 Windows 上返回的一定是 `\\?\C:\...` 这种 verbatim 形式，
/// 而 `Start-Process -FilePath '\\?\C:\...'` **拉不起来**（PowerShell 不认这个前缀，
/// 报「找不到文件」）。2026-12-06 在 EVO 上看到的就是：静默安装做完了，
/// 壳却一直没回来，用户以为「更新没生效」。
fn strip_verbatim(p: PathBuf) -> PathBuf {
    let s = p.to_string_lossy().to_string();
    if let Some(rest) = s.strip_prefix(r"\\?\") {
        // UNC 得还原成双反斜杠，否则 `\\?\UNC\srv\share` 会被当成相对路径
        if let Some(unc) = rest.strip_prefix("UNC\\") {
            return PathBuf::from(format!("\\\\{unc}"));
        }
        return PathBuf::from(rest);
    }
    p
}

/// 这个安装包里该用哪套静默参数。
///
/// Tauri 的 NSIS 安装器认 `/S`；旧线（PyInstaller + Inno Setup）认
/// `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`。两套互不认识对方的关键字，
/// 但不能混着传就完事：Inno 收到 `/S` 会当未知参数忽略、然后**弹向导**，
/// 静默更新就变成「卡在后台等用户点下一步」。所以按包名先判，再给参数。
pub fn silent_args(pkg: &Path) -> Vec<String> {
    let n = pkg.file_name().map(|s| s.to_string_lossy().to_lowercase()).unwrap_or_default();
    // `Moshan_0.3.19_x64-setup.exe`（Tauri NSIS）
    if n.ends_with("-setup.exe") && n.contains('_') {
        return vec!["/S".into()];
    }
    // `Moshan-0.3.19-windows-x64-Setup.exe`（Inno）
    if n.contains("windows") && n.contains("-setup") {
        return vec![
            "/VERYSILENT".into(),
            "/SUPPRESSMSGBOXES".into(),
            "/NORESTART".into(),
            "/NOCANCEL".into(),
        ];
    }
    // 认不出就两套都给：两边都只认自己那个，另一个被忽略。
    vec!["/S".into(), "/VERYSILENT".into(), "/SUPPRESSMSGBOXES".into(), "/NORESTART".into()]
}

/// Windows 侧的一键更新：起一个脱离的 PowerShell 脚本，等本进程退出 → 关壳 →
/// 静默覆盖安装 → 拉起新版本。
///
/// 为什么不是「直接启动安装包」：安装器要覆盖 `moshan.exe` 自己，而它正被本进程
/// 占用；静默模式下没有「请关闭程序」的对话框可点，安装会直接失败。所以必须由
/// 第三方进程来做，本进程先自杀（与 macOS 的 helper 是同一套思路）。
///
/// 为什么用 PowerShell 而不是 .cmd：安装目录/用户名可能是中文，`cmd.exe` 按 ANSI
/// 解析命令行参数，中文路径到不了 `%~1`。PS1 文件用 UTF-8 **带 BOM** 写，路径
/// 内联在脚本里，避开整个编码问题（PS 5.1 无 BOM 会按 GBK 解，反而更糟）。
const WIN_HELPER: &str = r#"$ErrorActionPreference = 'SilentlyContinue'
$pkg  = '@PKG@'
$app  = '@APP@'
$pid0 = @PID@
$log  = '@LOG@'
$args_ = @ARGS@
function L($m){ "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m" | Out-File -LiteralPath $log -Append -Encoding utf8 }
L "helper 起：pid=$pid0 pkg=$pkg"
for ($i = 0; $i -lt 240; $i++) {
  if (-not (Get-Process -Id $pid0 -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 500
}
Start-Sleep -Seconds 1
if (Get-Process -Id $pid0 -ErrorAction SilentlyContinue) {
  L "旧进程 120 秒仍未退出，强制结束"
  Stop-Process -Id $pid0 -Force
  Start-Sleep -Seconds 1
}
L "关掉桌面壳与残留实例"
Stop-Process -Name 'moshan-desktop' -Force
Stop-Process -Name 'moshan' -Force
Start-Sleep -Seconds 2
L "开始静默安装：$($args_ -join ' ')"
$p = Start-Process -FilePath $pkg -ArgumentList $args_ -PassThru -Wait
L "安装器退出码 = $($p.ExitCode)"
Start-Sleep -Seconds 3
if (Test-Path -LiteralPath $app) {
  Start-Process -FilePath $app
  L "已拉起 $app"
} else {
  L "找不到 $app，让用户自己开一次"
}
exit 0
"#;

fn ps_quote(s: &str) -> String {
    s.replace('\'', "''")
}

/// `updater.apply_in_place()` 的 Windows 版。
pub fn apply_in_place_win(pkg: &Path, state_dir: &Path) -> Result<ApplyInfo, String> {
    let is_exe = pkg
        .extension()
        .map(|s| s.to_string_lossy().to_lowercase() == "exe")
        .unwrap_or(false);
    if !is_exe {
        return Err("这个包不是 .exe 安装程序，没法在 Windows 上原地替换".into());
    }
    let app = app_exe().ok_or_else(|| "找不到安装目录里的启动程序".to_string())?;

    let work = state_dir
        .join("updates")
        .join(format!("apply-{}", super::util::now_epoch() as i64));
    std::fs::create_dir_all(&work).map_err(|e| format!("建更新工作目录失败：{e}"))?;

    let log = work.join("apply.log");
    let args = silent_args(pkg)
        .iter()
        .map(|a| format!("'{}'", ps_quote(a)))
        .collect::<Vec<_>>()
        .join(",");
    let script = WIN_HELPER
        .replace("@PKG@", &ps_quote(&pkg.to_string_lossy()))
        .replace("@APP@", &ps_quote(&app.to_string_lossy()))
        .replace("@LOG@", &ps_quote(&log.to_string_lossy()))
        .replace("@PID@", &std::process::id().to_string())
        .replace("@ARGS@", &args);
    let script_path = work.join("apply.ps1");
    // **带 BOM 写**：PS 5.1 对无 BOM 的 UTF-8 按 ANSI(GBK) 解，中文路径会碎。
    let mut body = String::from("\u{feff}");
    body.push_str(&script);
    std::fs::write(&script_path, body).map_err(|e| format!("写更新脚本失败：{e}"))?;

    // 起法换过一次（2026-12-06）：原来直接 `powershell -File` 并用
    // `DETACHED_PROCESS|CREATE_NEW_PROCESS_GROUP|CREATE_NO_WINDOW` 脱离会话，
    // 实测在 EVO 上**脚本一次都没跑起来** —— `updates/apply-*/` 里只有 apply.ps1，
    // 没有 apply.log，进程退场后安装器压根没启动，壳被拉回旧版本，
    // 用户看到的就是「点了更新，版本号没变」。
    // 现在走 `cmd /C start "" /b powershell ...`：cmd 立刻退出，powershell 留在
    // 它自己的会话里（EVO 上实测三种写法都活），不带 DETACHED 也就不用赌
    // `-WindowStyle Hidden` 在没有 console 时会不会直接失败。
    let script_arg = script_path.to_string_lossy().to_string();
    let mut cmd = Command::new("cmd");
    cmd.args(["/C", "start", "", "/b", "powershell"])
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
        ])
        .arg(&script_arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // 只要「别弹黑框」：`CREATE_NO_WINDOW` 给本 cmd 一个无窗口的控制台，
        // 它再 `start /b` 把 powershell 留在里面。父进程 1.5 秒后 exit(0) 不影响。
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    let child = cmd.spawn().map_err(|e| format!("启动更新脚本失败：{e}"))?;
    drop(child);

    Ok(ApplyInfo { app, work, hint: APPLY_HINT_WIN.to_string() })
}

pub const APPLY_HINT_WIN: &str = "正在更新：程序会自己关掉，静默装完再打开，约 20 秒。设置和文件都不会动。";

// ---------------------------------------------------------------- 打开安装包

/// `updater.launch_installer()`：用系统默认方式打开安装包，返回一句给用户看的说明。
pub fn launch_installer(pkg: &Path) -> Result<String, String> {
    let p = pkg.to_string_lossy().to_string();
    let spawned = if cfg!(target_os = "macos") {
        Command::new("open").arg(&p).spawn().map(|_| ())
    } else if cfg!(windows) {
        // `start` 的第一个参数是窗口标题，给个空串才不会把包名当成标题吃掉。
        Command::new("cmd")
            .args(["/C", "start", "", &p])
            .spawn()
            .map(|_| ())
    } else {
        Command::new("xdg-open").arg(&p).spawn().map(|_| ())
    };
    spawned.map_err(|e| format!("无法打开安装包：{e}（文件在 {p}）"))?;
    Ok(if cfg!(target_os = "macos") {
        "已打开安装包，把 Moshan 拖进「应用程序」即可，原有设置与文件不会丢失。"
    } else if cfg!(windows) {
        "安装程序已启动，按提示覆盖安装即可，原有设置与文件不会丢失。"
    } else {
        "已用系统默认程序打开安装包。"
    }
    .to_string())
}

// ---------------------------------------------------------------- 源码包削壳

/// `about._strip_top`：codeload 的 zip 顶层多一层 `moshan-0.3.1/` 壳。
///
/// 语义逐条对齐（对拍要一致）：顶层集合 = 所有**含 `/`** 的条目名第一段，
/// 不是恰好 1 个就原样返回；输出只留 `top/` 开头的**文件**（目录条目丢弃），
/// 顺序与输入一致；名字去掉 `top/` 前缀。原来靠 `/usr/bin/unzip` +
/// `/usr/bin/zip`，Windows 上根本没有这两条路径。
pub(crate) fn strip_top(raw: &[u8]) -> Result<Vec<u8>, String> {
    use std::io::{Cursor, Read, Write};
    let mut src =
        zip::ZipArchive::new(Cursor::new(raw)).map_err(|_| "不是有效的 zip".to_string())?;
    let names: Vec<String> = {
        let mut v = Vec::with_capacity(src.len());
        for i in 0..src.len() {
            let f = src.by_index_raw(i).map_err(|_| "不是有效的 zip".to_string())?;
            v.push(f.name().to_string());
        }
        v
    };
    let tops: std::collections::BTreeSet<&str> = names
        .iter()
        .filter(|n| n.contains('/'))
        .map(|n| n.split('/').next().unwrap_or(""))
        .collect();
    if tops.len() != 1 {
        return Ok(raw.to_vec());
    }
    let top = format!("{}/", tops.iter().next().unwrap_or(&""));
    let mut out = zip::ZipWriter::new(Cursor::new(Vec::<u8>::new()));
    let opts =
        zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
    for (i, name) in names.iter().enumerate() {
        if !name.starts_with(&top) || name.ends_with('/') {
            continue;
        }
        let mut buf = Vec::new();
        {
            let mut f = src.by_index(i).map_err(|_| "不是有效的 zip".to_string())?;
            f.read_to_end(&mut buf).map_err(|_| "重打包失败".to_string())?;
        }
        out.start_file(&name[top.len()..], opts)
            .map_err(|_| "重打包失败".to_string())?;
        out.write_all(&buf).map_err(|_| "重打包失败".to_string())?;
    }
    let cur = out.finish().map_err(|_| "重打包失败".to_string())?;
    Ok(cur.into_inner())
}

// ---------------------------------------------------------------- 清理

fn mtime(p: &Path) -> Option<SystemTime> {
    std::fs::metadata(p).ok()?.modified().ok()
}

/// `updater.cleanup(keep)`：`updates/` 下旧包与 `apply-*` 目录各留最近 keep 份。
/// 返回删除数量；删不动的静默跳过（Python 里也是 `except OSError: pass`）。
pub fn cleanup(keep: usize) -> usize {
    cleanup_in(&crate::paths::state_dir().join("updates"), keep)
}

/// 同 `cleanup`，但目录由调用方给 —— 测试要在一个临时目录上跑，
/// 不去碰真实的 state 目录（那里面有正在下载的包）。
pub(crate) fn cleanup_in(d: &Path, keep: usize) -> usize {
    if !d.is_dir() {
        return 0;
    }
    let mut removed = 0usize;
    let mut files: Vec<(PathBuf, SystemTime)> = Vec::new();
    let mut dirs: Vec<(PathBuf, SystemTime)> = Vec::new();
    if let Ok(it) = std::fs::read_dir(d) {
        for e in it.flatten() {
            let p = e.path();
            let Some(mt) = mtime(&p) else { continue };
            if p.is_dir() {
                if p.file_name()
                    .map(|n| n.to_string_lossy().starts_with("apply-"))
                    .unwrap_or(false)
                {
                    dirs.push((p, mt));
                }
            } else {
                // Python 比的是 `f.suffix`，大小写敏感（"A.ZIP" 不算）。
                let ext = p.extension().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
                if matches!(ext.as_str(), "dmg" | "exe" | "zip" | "gz") {
                    files.push((p, mt));
                }
            }
        }
    }
    files.sort_by(|a, b| b.1.cmp(&a.1));
    dirs.sort_by(|a, b| b.1.cmp(&a.1));
    for (p, _) in files.iter().skip(keep) {
        if std::fs::remove_file(p).is_ok() {
            let _ = std::fs::remove_file(super::util::append_suffix(p, ".meta"));
            removed += 1;
        }
    }
    for (p, _) in dirs.iter().skip(keep) {
        if std::fs::remove_dir_all(p).is_ok() {
            removed += 1;
        }
    }
    removed
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `canonicalize` 的 verbatim 前缀必须剥掉，否则 helper 的
    /// `Start-Process -FilePath '\\?\C:\...'` 拉不起壳 —— EVO 2026-12-06 现场。
    #[test]
    fn strip_verbatim_handles_drive_and_unc() {
        assert_eq!(
            strip_verbatim(PathBuf::from(r"\\?\C:\Users\x\AppData\Local\Moshan\moshan-desktop.exe")),
            PathBuf::from(r"C:\Users\x\AppData\Local\Moshan\moshan-desktop.exe")
        );
        assert_eq!(
            strip_verbatim(PathBuf::from(r"\\?\UNC\srv\share\a.exe")),
            PathBuf::from(r"\\srv\share\a.exe")
        );
        // 没有前缀的原样返回（mac / linux 路径不会被这个函数碰到）
        assert_eq!(strip_verbatim(PathBuf::from(r"C:\a\b.exe")), PathBuf::from(r"C:\a\b.exe"));
        assert_eq!(strip_verbatim(PathBuf::from("/Applications/A.app")), PathBuf::from("/Applications/A.app"));
    }

    #[test]
    fn silent_args_pick_by_installer_flavour() {
        assert_eq!(silent_args(Path::new("Moshan_0.3.22_x64-setup.exe")), vec!["/S".to_string()]);
        let inno = silent_args(Path::new("Moshan-0.3.22-windows-x64-Setup.exe"));
        assert!(inno.contains(&"/VERYSILENT".to_string()));
        // 认不出就把两套都给（各自只认自己那个）
        let both = silent_args(Path::new("weird.exe"));
        assert!(both.contains(&"/S".to_string()) && both.contains(&"/VERYSILENT".to_string()));
    }
}
