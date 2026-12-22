// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：组装 Tauri 应用；桌面端负责拉起本机服务并把窗口导航到它。
// 不做：不承载业务逻辑，所有数据仍由 Rust 服务端提供（网页版与桌面版共用同一端口）。

#[cfg(desktop)]
mod paths;
#[cfg(desktop)]
mod sidecar;
/// 离线对话缓存：两端都编（方便本机 cargo check/test 看着），自动同步只在移动端跑。
mod offline;

#[cfg(desktop)]
use std::sync::Mutex;
#[cfg(desktop)]
use std::time::{Duration, Instant};
use tauri::Manager;

/// 关窗时记下的落地页：点 Dock 重开直接回这一页，不用再走一遍自举。
///
/// 只记 http/https——`loading.html` 落在 `tauri://` 上，那是「服务还没起来」的意思，
/// 存下来会让重开永远停在加载页。
#[cfg(desktop)]
static LAST_URL: Mutex<Option<String>> = Mutex::new(None);

/// 「刚才是我们自己关的窗」。
///
/// 销毁窗口会让 Tauri 认为「用户可以退出」，紧跟着发一次 `ExitRequested`；
/// 那一次必须吞掉，否则关窗等于退程序。1.5 秒之后这个戳就没用了 ——
/// 那时收到的一定是 ⌘Q，得老实退出（并顺手收掉 sidecar）。
#[cfg(desktop)]
static SOFT_CLOSE: Mutex<Option<Instant>> = Mutex::new(None);

#[cfg(desktop)]
const SOFT_CLOSE_WINDOW: Duration = Duration::from_millis(1500);

/// 起服务 → 等到真的应答 → 把窗口导航过去。窗口不在就什么都不做（用户可能已经关掉了）。
///
/// `stale` 是关窗时记下的落地页。**不去问窗口当前 URL**：`WebviewWindow::url()`
/// 会读 `[WKWebView URL]`，这一路在后台线程调用会撞 AppKit 的主线程要求，
/// 实测直接 NSException → abort。所以拿两个字符串自己比 origin 就够了：
/// 服务换了端口才把窗口导到新地址，否则窗口（已经建在落地页上）一个字节都不动。
#[cfg(desktop)]
fn boot_then_ensure(handle: tauri::AppHandle, stale: Option<String>) {
    std::thread::spawn(move || match sidecar::boot() {
        Ok(url) => {
            let Some(win) = handle.get_webview_window("main") else {
                return;
            };
            // 落地页与服务同源 → 窗口已经是活的，别再导航一次（会白闪 + 丢 ?v=/#锚点）
            if let Some(c) = stale.as_deref() {
                if same_origin(c, &url) {
                    return;
                }
            }
            if let Ok(parsed) = url.parse::<tauri::Url>() {
                let _ = win.navigate(parsed);
            }
        }
        Err(e) => {
            // 失败也要让人看见原因：白窗口什么信息都不给，是最难排查的形态。
            let payload = serde_json::to_string(&e)
                .unwrap_or_else(|_| r#"{"stage":"boot","message":"启动失败","log_tail":""}"#.to_string());
            if let Some(win) = handle.get_webview_window("main") {
                let _ = win.eval(&format!(
                    "window.__moshanFail && window.__moshanFail({payload})"
                ));
            }
        }
    });
}

/// 两个地址是不是同一个服务（scheme + host + port）。
#[cfg(desktop)]
fn same_origin(a: &str, b: &str) -> bool {
    match (a.parse::<tauri::Url>(), b.parse::<tauri::Url>()) {
        (Ok(x), Ok(y)) => x.origin() == y.origin(),
        _ => false,
    }
}

/// 按 `tauri.conf.json` 里那份窗口配置重建 `main`。
///
/// 关窗时窗口是**真的销毁**（WebView 一起没了，渲染进程随之退出），所以重开必须
/// 从配置重新 build 一扇，不能指望 `show()` 把旧窗口叫回来。
#[cfg(desktop)]
fn reopen_window(app: &tauri::AppHandle) {
    if app.get_webview_window("main").is_some() {
        return;
    }
    let Some(mut wc) = app.config().app.windows.first().cloned() else {
        eprintln!("[moshan-shell] 配置里没有窗口，无法重开");
        return;
    };
    let cached = LAST_URL.lock().unwrap().clone();
    // 先建成不可见，等 webview 装好再 show：否则会闪一下白底。
    wc.visible = false;
    if let Some(u) = cached.as_deref().and_then(|s| s.parse::<tauri::Url>().ok()) {
        wc.url = tauri::WebviewUrl::External(u);
    }
    match tauri::WebviewWindowBuilder::from_config(app, &wc).and_then(|b| b.build()) {
        Ok(win) => {
            let _ = win.show();
            let _ = win.set_focus();
        }
        Err(e) => {
            eprintln!("[moshan-shell] 重开窗口失败：{e}");
            return;
        }
    }
    // 不管有没有落地页都探一次活：服务要是中途挂过，`boot()` 会把它拉起来并给新地址。
    boot_then_ensure(app.clone(), cached);
}

pub fn run() {
    let app = tauri::Builder::default().invoke_handler(tauri::generate_handler![
        offline::remote_get,
        offline::remote_set,
        offline::offline_meta,
        offline::offline_get,
        offline::offline_sync,
    ]);

    // 关窗 ≠ 退出。红叉只把窗口（连带 WebView、渲染进程）销毁，服务继续跑，
    // 手机端、插件、命令行都不受影响；再次点 Dock 由 `RunEvent::Reopen` 重建窗口。
    #[cfg(desktop)]
    let app = app.on_window_event(|window, event| {
        let tauri::WindowEvent::CloseRequested { api, .. } = event else {
            return;
        };
        api.prevent_close();
        let label = window.label().to_string();
        if let Some(wv) = window.app_handle().get_webview_window(&label) {
            if let Ok(u) = wv.url() {
                if matches!(u.scheme(), "http" | "https") {
                    *LAST_URL.lock().unwrap() = Some(u.to_string());
                }
            }
        }
        *SOFT_CLOSE.lock().unwrap() = Some(Instant::now());
        // 不在 close 回调里同步销毁：tao 正在处理这扇窗的事件，重入会崩。
        let handle = window.app_handle().clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(30));
            if let Some(w) = handle.get_webview_window(&label) {
                let _ = w.destroy();
            }
        });
    });

    // 桌面：起服务 → 等到真的应答 → 把窗口导航过去。
    #[cfg(desktop)]
    let app = app.setup(|app| {
        // 首次启动窗口停在 loading.html：没有落地页可比，boot 完直接导过去
        boot_then_ensure(app.handle().clone(), None);
        Ok(())
    });

    // 移动端：不拉 sidecar（Android 跑不了桌面二进制），窗口停在 connect.html，
    // 由用户填写已配对的桌面机地址。业务页面由远端服务提供，壳只做窗口。
    // 启动时若已配过地址，顺手在后台同步一次离线对话缓存。
    #[cfg(mobile)]
    let app = app.setup(|app| {
        offline::spawn_auto_sync(app.handle().clone());
        Ok(())
    });

    app.build(tauri::generate_context!())
        .expect("failed to build Moshan shell")
        .run(|app, event| match event {
            // 销毁窗口后的那一次「想退出」要吞掉；⌘Q 产生的（超出时间窗）放行。
            #[cfg(desktop)]
            tauri::RunEvent::ExitRequested { api, .. } => {
                if let Some(t) = SOFT_CLOSE.lock().unwrap().take() {
                    if t.elapsed() < SOFT_CLOSE_WINDOW {
                        api.prevent_exit();
                        return;
                    }
                }
                // 真退出：`RunEvent::Exit` 会跟着来，sidecar 在那边收
            }
            #[cfg(target_os = "macos")]
            tauri::RunEvent::Reopen {
                has_visible_windows,
                ..
            } => {
                if has_visible_windows {
                    if let Some(w) = app.get_webview_window("main") {
                        let _ = w.set_focus();
                    }
                } else {
                    reopen_window(app);
                }
            }
            #[cfg(desktop)]
            tauri::RunEvent::Exit => sidecar::shutdown(),
            // 移动端回到前台也刷一次（在线自动缓存）：用户在电脑上干了活，
            // 切回手机时不用手动点「立即同步」也能拿到新对话。
            #[cfg(mobile)]
            tauri::RunEvent::Resumed => offline::spawn_auto_sync(app.clone()),
            // 其余变体一律不管。`RunEvent` 是 non_exhaustive，穷举不了；
            // 这一臂同时兜住移动端（那边一个变体都没匹配）。
            _ => {
                let _ = &app;
            }
        });
}
