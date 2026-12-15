// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：`POST /api/update/download` —— 从 GitHub Release 下载资产、算 sha256、
//       校验、写 `.meta`、更新进度快照、清理旧包。
// 不做：不跑安装（apply 在 update.rs）。
//
// Python 的下载是「一次 urlopen，出错就删半截文件」，Rust 早期照抄了这条，
// 结果在**中国大陆的家宽**上是必然失败：`github.com` 与
// `objects.githubusercontent.com` 拿不到连接（2026-12-06 在 EVO 上实测：
// HEAD 20 秒超时，`api.github.com` 却是 200/1 秒）。当时的绕法是「主机在局域网
// 起个 http.server 让目标机拉」，那不是产品该有的更新方式。
//
// 现在这一版是「多源 + 分段并行 + 续传 + 重试」：
//   · 地址列表：配置里的镜像 → 上次成功的那个 → 直连 → Release 网页直链 → 内置镜像；
//   · 支持 Range 的源按 512 KB 切片、最多 6 路并发拉：慢网下单连接被限速、每段
//     几百 KB 就被掐断，多连接并行 + 每段独立续传才能把整包拖完；
//   · 每个分段只在同一来源内续传，换源就丢掉这半截从 0 重下这一段，绝不跨源拼字节；
//   · 不支持 Range（回 200）的源退回原来的单路续传；每个源都会探一次 0-0 再决定；
//   · 不做整连接超时（8~18MB 的包在慢网下必然超过任何固定值），改成
//     connect 12 秒 + 单次读 20 秒 —— 与 urllib 的 timeout 语义一致；
//   · 拼完整包后算 sha256，有 digest 就必须一致，否则丢弃。

#![allow(dead_code)]

use super::util::{about_gate, upd};
use crate::routes::common::CtxState;
use crate::paths::Ctx;
use axum::extract::State;
use axum::http::{HeaderMap, Uri};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::collections::HashMap;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

fn truncated(msg: &str) -> String {
    msg.chars().take(200).collect()
}

fn set_state(f: impl FnOnce(&mut super::util::Upd)) {
    let mut st = upd().lock().unwrap();
    f(&mut st);
}

// ---------------------------------------------------------------- 下载源

/// 内置镜像，按「2026-12-06 实测能连上」的顺序排。只在前面的都断了才用它们；
/// 写的都是反代前缀形式（`前缀 + 原始 URL`），换别家只要改这张表。
const BUILTIN_MIRRORS: &[&str] = &["https://gh-proxy.com/", "https://gh-proxy.org/"];

/// 分段大小。512 KB 一段：慢网下每段单独续传，丢了只重下这一小段；
/// 大包（AppImage 90 MB）也能分给多个连接一起拉，不至于被单连接限速拖住。
const RANGE_CHUNK_BYTES: i64 = 512 * 1024;
/// 同时拉几段。实测 8 路能把直连聚合到约 2 倍；再多对家宽帮助有限，反而抢带宽。
const PARALLEL_WORKERS: usize = 6;
/// 单个分段在同一个源上最多试多少次（每次断了都会从断点续，不是从头重下）。
const MAX_TRIES_PER_CHUNK: usize = 40;

/// 连接超时。连不上就是连不上，等满 20 秒只是让用户多等。
const CONNECT_SECS: u64 = 12;
/// 单次读超时：这么久一个字节都没来，这条连接已经死了，重连续传比干等强。
const READ_SECS: u64 = 20;
/// 一条地址最多试几次。每次都从断点续，所以这不是「重下 60 次」，而是
/// 「最多分 60 段下完」—— EVO 上实测 gh-proxy 每段约 1 MB 就被中间设备掐断，
/// 8.2 MB 的包要七八段；原来定 3，等于永远下不完。
const TRIES_PER_URL: usize = 60;

/// 上一次真正下成功的地址。EVO 那种环境直连必死，记下来下次就不用先浪费 20 秒。
static LAST_GOOD: Mutex<Option<String>> = Mutex::new(None);

/// `update.mirror`：可以写一个，也可以写多个（逗号 / 分号 / 空格分隔）。
/// 形式支持 `https://gh-proxy.com/`（前缀）或 `https://x/{url}`（模板）。
fn mirrors_from_cfg() -> Vec<String> {
    let d = super::util::read_config();
    let raw = d
        .get("update")
        .and_then(|u| u.get("mirror"))
        .map(super::util::py_str)
        .unwrap_or_default();
    raw.split(|c: char| c == ',' || c == ';' || c == '\n' || c == ' ' || c == '\t')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect()
}

fn proxied(prefix: &str, url: &str) -> String {
    if prefix.contains("{url}") {
        prefix.replace("{url}", url)
    } else if prefix.ends_with('/') {
        format!("{prefix}{url}")
    } else {
        format!("{prefix}/{url}")
    }
}

/// 候选地址列表（去重、保序）。
///
/// 顺序是有讲究的：用户写的镜像最前（写了就代表他最信它），然后是上次成功的，
/// 再直连，最后内置镜像。直连排在「上次成功的」之后，是因为在一台直连不通的
/// 机器上，每次先撞 20 秒墙纯属浪费。
fn candidates(
    asset_url: &str,
    name: &str,
    repo: &str,
    tag: &str,
    mirrors: &[String],
) -> Vec<String> {
    let mut v: Vec<String> = Vec::new();
    let mut push = |u: String| {
        if !u.is_empty() && !v.iter().any(|x| *x == u) {
            v.push(u);
        }
    };
    for m in mirrors {
        if !asset_url.is_empty() {
            push(proxied(&m, asset_url));
        }
    }
    if let Some(last) = LAST_GOOD.lock().map(|g| g.clone()).unwrap_or(None) {
        push(last);
    }
    push(asset_url.to_string());
    // Release 网页直链：`asset.url` 万一给的是 API 形状（需要 Accept 头 + 会 302），
    // 这条是不带任何头的直链，能省掉一层。
    if !repo.is_empty() && !name.is_empty() {
        let t = tag.trim_start_matches(['v', 'V']);
        if !t.is_empty() {
            push(format!("https://github.com/{repo}/releases/download/v{t}/{name}"));
        }
    }
    if asset_url.contains("github.com/") {
        for m in BUILTIN_MIRRORS {
            push(proxied(m, asset_url));
        }
    }
    v
}

fn user_agent() -> String {
    format!(
        "Moshan-Updater/0.1 (+https://github.com/{})",
        crate::paths::DEFAULT_REPO
    )
}

fn sha256_file(p: &Path) -> Result<String, String> {
    let mut f = std::fs::File::open(p).map_err(|e| format!("校验失败：{e}"))?;
    let mut h = Sha256::new();
    std::io::copy(&mut f, &mut h).map_err(|e| format!("校验失败：{e}"))?;
    Ok(format!("{:x}", h.finalize()))
}

// ---------------------------------------------------------------- 入口

pub async fn download(State(ctx): CtxState, headers: HeaderMap, uri: Uri) -> Response {
    if let Some(r) = about_gate(&ctx, &headers, &uri) {
        return r;
    }
    let info = {
        let st = upd().lock().unwrap();
        st.info.clone()
    };
    let info_has = info
        .as_ref()
        .map(|v| super::util::py_truthy(v.get("has_update")))
        .unwrap_or(false);
    if info.is_none() || !info_has {
        return super::util::json_status(
            400,
            json!({"ok": false, "error": "没有可下载的新版本，先检查一次"}),
        );
    }
    let info = info.unwrap();
    let asset = info.get("asset").cloned().unwrap_or(Value::Null);
    if !super::util::py_truthy(Some(&asset)) {
        return super::util::json_status(
            400,
            json!({"ok": false, "error": "这个版本没有当前平台的安装包"}),
        );
    }
    {
        let mut b = super::util::busy().lock().unwrap();
        if *b {
            return Json(json!({"ok": true, "started": false, "note": "已经在下载了"}))
                .into_response();
        }
        *b = true;
    }
    let c = ctx.clone();
    tokio::spawn(async move {
        work(c, info).await;
        *super::util::busy().lock().unwrap() = false;
    });
    Json(json!({"ok": true, "started": true})).into_response()
}

async fn work(ctx: Arc<Ctx>, info: Value) {
    let asset = info.get("asset").cloned().unwrap_or(Value::Null);
    let total0 = asset
        .get("size")
        .map(|v| super::util::int_of(Some(v)))
        .unwrap_or(0);
    set_state(|st| {
        st.phase = "downloading".into();
        st.done = 0;
        st.total = total0;
        st.msg = String::new();
        st.path = String::new();
    });
    match download_asset(&ctx.state_dir, &info).await {
        Ok((p, via)) => {
            let verified = {
                let meta = PathBuf::from(super::util::append_suffix(&p, ".meta"));
                std::fs::read_to_string(meta)
                    .ok()
                    .and_then(|s| serde_json::from_str::<Value>(&s).ok())
                    .map(|v| super::util::py_truthy(v.get("verified")))
                    .unwrap_or(false)
            };
            let mut note = if verified {
                String::new()
            } else {
                "已下载，但 GitHub 未提供校验值，未做完整性校验".to_string()
            };
            // 走的是镜像就说清楚：直连不通的机器上，用户看到「经 gh-proxy.com
            // 下载」才知道自己在依赖第三方反代，而不是以为 GitHub 突然通了。
            let direct = info
                .get("asset")
                .and_then(|a| a.get("url"))
                .map(super::util::py_str)
                .unwrap_or_default();
            if !via.is_empty() && via != direct {
                let host = via
                    .split("://")
                    .nth(1)
                    .and_then(|r| r.split('/').next())
                    .unwrap_or(&via)
                    .to_string();
                note = if note.is_empty() {
                    format!("经镜像 {host} 下载")
                } else {
                    format!("{note}（经镜像 {host}）")
                };
            }
            set_state(|st| {
                st.phase = "done".into();
                st.path = p.to_string_lossy().to_string();
                st.msg = note;
                st.done = if st.total != 0 { st.total } else { st.done };
            });
            let _ = cleanup(&ctx, 2);
        }
        Err(e) => {
            set_state(|st| {
                st.phase = "error".into();
                st.msg = truncated(&format!("UpdateError: {e}"));
            });
        }
    }
}

// ---------------------------------------------------------------- 单次连接

/// 从 `start` 开始拉一次，写到 `partial`。返回「文件现在有多长」。
///
/// 返回 `Err((原因, 已下字节))` 时**不要删半截文件**：调用方会用这个字节数当
/// 下一次的 Range 起点。只有彻底放弃（所有地址都试完）才删。
async fn pull(
    client: &reqwest::Client,
    url: &str,
    partial: &Path,
    start: i64,
    total_hint: i64,
) -> Result<i64, (String, i64)> {
    let mut req = client
        .get(url)
        .header(reqwest::header::USER_AGENT, user_agent());
    if start > 0 {
        req = req.header(reqwest::header::RANGE, format!("bytes={start}-"));
    }
    let mut resp = req
        .send()
        .await
        .map_err(|e| (format!("连不上：{e}"), start))?;
    let code = resp.status().as_u16();
    if code == 416 {
        // 断点已经等于文件长度了：当作这一段已经拉完，交给上层判长度。
        return Err(("服务器说范围越界（416）".into(), start));
    }
    if !resp.status().is_success() {
        return Err((format!("HTTP {code}"), start));
    }
    // 服务器不认 Range（回 200 而不是 206）→ 只能从头来，先截断。
    let append = start > 0 && code == 206;
    let declared = resp
        .headers()
        .get(reqwest::header::CONTENT_LENGTH)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.parse::<i64>().ok())
        .filter(|v| *v != 0)
        .unwrap_or(0);
    let base = if append { start } else { 0 };
    let total = if total_hint > 0 {
        total_hint
    } else if append {
        base + declared
    } else {
        declared
    };
    let mut f = if append {
        std::fs::OpenOptions::new()
            .append(true)
            .open(partial)
            .map_err(|e| (format!("写不了临时文件：{e}"), 0))?
    } else {
        std::fs::File::create(partial).map_err(|e| (format!("写不了临时文件：{e}"), 0))?
    };
    let mut done = base;
    set_state(|st| {
        st.done = done;
        st.total = total;
    });
    loop {
        let chunk = match resp.chunk().await {
            Ok(Some(c)) => c,
            Ok(None) => break,
            Err(e) => return Err((format!("断了：{e}"), done)),
        };
        if chunk.is_empty() {
            continue;
        }
        if let Err(e) = f.write_all(&chunk) {
            return Err((format!("写盘失败：{e}"), done));
        }
        done += chunk.len() as i64;
        // 每块写一次进度：页面 700ms 轮询一次，写稀了进度条会一顿一顿的。
        set_state(|st| {
            st.done = done;
            st.total = total;
        });
    }
    let _ = f.flush();
    drop(f);
    Ok(done)
}

/// 依次试每条地址，每条最多 `TRIES_PER_URL` 次、断了从断点续。
/// 成功返回 `(用的地址, 文件长度)`。
async fn download_from(
    client: &reqwest::Client,
    urls: &[String],
    partial: &Path,
    total_hint: i64,
) -> Result<(String, i64), String> {
    let mut last = "没有可用的下载地址".to_string();
    // 进度**跨源保留**：候选里的每条地址都指向同一个 GitHub 资产（直连或反代），
    // 字节是同一份；换源清零等于把已经下到的几 MB 白扔。正确性由最后的 sha256 兜底
    // —— 拼错了会被校验打回，不会装上一个坏包。
    let mut done = 0i64;
    for u in urls {
        let mut stalls = 0;
        for attempt in 0..TRIES_PER_URL {
            if attempt > 0 {
                // 退避只在「连续没进展」时增长，别让第 20 次续传先睡 12 秒。
                let back = 500 * attempt.min(5) as u64;
                std::thread::sleep(Duration::from_millis(back));
                set_state(|st| {
                    st.msg = truncated(&format!("{last}，从 {done} 字节续传"));
                });
            }
            let before = done;
            match pull(client, u, partial, done, total_hint).await {
                Ok(d) => {
                    done = d;
                    if total_hint <= 0 || done >= total_hint {
                        return Ok((u.clone(), done));
                    }
                    // 服务器干净地收了尾，但字节数不够 —— 多半是被中间设备截了。
                    last = format!("只下到 {done}/{total_hint} 字节");
                }
                Err((msg, d)) => {
                    done = d;
                    last = msg;
                }
            }
            // 这次一点都没往前走 → 计一次「卡住」。连续 4 次毫无进展就换下一条源，
            // 别拿一条死链耗掉全部重试次数。
            if done > before {
                stalls = 0;
            } else {
                stalls += 1;
                if stalls >= 4 {
                    break;
                }
            }
        }
    }
    Err(last)
}

// ---------------------------------------------------------------- 分段并行

/// 探一下这个源支不支持 Range：回 206 才算。只取 1 个字节，代价极小。
async fn range_probe(client: &reqwest::Client, url: &str) -> bool {
    let req = client
        .get(url)
        .header(reqwest::header::USER_AGENT, user_agent())
        .header(reqwest::header::RANGE, "bytes=0-0");
    match req.send().await {
        Ok(resp) => resp.status().as_u16() == 206,
        Err(_) => false,
    }
}

/// 并发探测所有候选源，保序返回支持分段的那些。
async fn range_urls(client: &reqwest::Client, urls: &[String]) -> Vec<String> {
    let mut set = tokio::task::JoinSet::new();
    for (i, u) in urls.iter().enumerate() {
        let c = client.clone();
        let u = u.clone();
        set.spawn(async move { (i, range_probe(&c, &u).await) });
    }
    let mut ok = vec![false; urls.len()];
    while let Some(r) = set.join_next().await {
        if let Ok((i, true)) = r {
            ok[i] = true;
        }
    }
    urls.iter()
        .enumerate()
        .filter(|(i, _)| ok[*i])
        .map(|(_, u)| u.clone())
        .collect()
}

/// 从 `start` 到 `end`（含）拉一次，写入 `file`；返回这次实际写进多少字节。
/// 失败时把已写的字节数一起带回来，调用方据此从断点续。
/// 只接受 206（Partial Content）：回 200 说明服务器不认 Range，不能拿来做分段。
async fn pull_range_once(
    client: &reqwest::Client,
    url: &str,
    start: i64,
    end: i64,
    file: &Path,
    fresh: bool,
) -> Result<i64, (String, i64)> {
    let req = client
        .get(url)
        .header(reqwest::header::USER_AGENT, user_agent())
        .header(reqwest::header::RANGE, format!("bytes={start}-{end}"));
    let mut resp = req.send().await.map_err(|e| (format!("连不上：{e}"), 0))?;
    let code = resp.status().as_u16();
    if code != 206 {
        return Err((format!("不支持分段或拒绝请求（HTTP {code}）"), 0));
    }
    let mut f = if fresh {
        std::fs::File::create(file)
    } else {
        std::fs::OpenOptions::new()
            .append(true)
            .create(true)
            .open(file)
    }
    .map_err(|e| (format!("写不了临时文件：{e}"), 0))?;
    let want = end - start + 1;
    let mut got: i64 = 0;
    while got < want {
        match resp.chunk().await {
            Ok(Some(c)) => {
                if c.is_empty() {
                    continue;
                }
                let take = ((want - got) as usize).min(c.len());
                if let Err(e) = f.write_all(&c[..take]) {
                    return Err((format!("写盘失败：{e}"), got));
                }
                got += take as i64;
            }
            Ok(None) => break,
            Err(e) => {
                let _ = f.flush();
                return Err((format!("断了：{e}"), got));
            }
        }
    }
    let _ = f.flush();
    Ok(got)
}

/// 拉单个分段（`[start, end]` 闭区间），同一源断了续、这个源不行换下一个。
/// 成功返回 `(实际用的源, 分段字节数)`。
#[allow(clippy::too_many_arguments)]
async fn fetch_chunk(
    client: &reqwest::Client,
    urls: &[String],
    dir: &Path,
    idx: usize,
    start: i64,
    end: i64,
    done_atomic: &Arc<AtomicI64>,
    total: i64,
    health: &Arc<Mutex<HashMap<String, u32>>>,
) -> Result<(String, i64), String> {
    let path = dir.join(format!("{idx:06}.part"));
    let want = end - start + 1;
    let mut last = String::from("没有可用的分段下载源");
    let mut order: Vec<String> = urls.to_vec();
    if let Ok(h) = health.lock() {
        order.sort_by_key(|u| *h.get(u).unwrap_or(&0));
    }
    let bump = |delta: i64| {
        done_atomic.fetch_add(delta, Ordering::SeqCst);
        set_state(|st| {
            st.done = done_atomic.load(Ordering::SeqCst);
            st.total = total;
        });
    };
    for u in &order {
        let mut got = 0i64;
        let mut stalls = 0usize;
        let mut tries = 0usize;
        while got < want && tries < MAX_TRIES_PER_CHUNK {
            tries += 1;
            let fresh = got == 0;
            match pull_range_once(client, u, start + got, end, &path, fresh).await {
                Ok(n) => {
                    if n > 0 {
                        got += n;
                        bump(n);
                        stalls = 0;
                    } else {
                        stalls += 1;
                    }
                }
                Err((msg, n)) => {
                    let fatal_http = n == 0 && msg.starts_with("不支持分段");
                    last = msg;
                    if n > 0 {
                        got += n;
                        bump(n);
                        stalls = 0;
                    } else {
                        stalls += 1;
                        if fatal_http {
                            break;
                        }
                    }
                }
            }
            if got < want && stalls >= 4 {
                break;
            }
            if got < want && stalls > 0 {
                tokio::time::sleep(Duration::from_millis(500 * stalls.min(4) as u64)).await;
            }
        }
        if got >= want {
            if let Ok(mut h) = health.lock() {
                h.insert(u.clone(), 0);
            }
            return Ok((u.clone(), want));
        }
        // 这个源没把分段下完：已写的半截丢掉、进度退回去，换下一个源从 0 重下
        // 这一段。绝不跨源拼字节：不同反代可能返回不同的错误页/截断，拼起来
        // 就算 sha 校验能拦，也白下。
        if got > 0 {
            done_atomic.fetch_sub(got, Ordering::SeqCst);
            set_state(|st| {
                st.done = done_atomic.load(Ordering::SeqCst);
                st.total = total;
            });
        }
        let _ = std::fs::remove_file(&path);
        if let Ok(mut h) = health.lock() {
            let e = h.entry(u.clone()).or_insert(0);
            *e = e.saturating_add(1);
        }
    }
    Err(last)
}

/// 分段并行下载器：所有分段齐了以后按序拼成 `partial`。
/// 返回 `(主要贡献字节的源, 总字节数)`。
async fn download_parallel(
    client: &reqwest::Client,
    urls: &[String],
    partial: &Path,
    total: i64,
    chunk_size: i64,
) -> Result<(String, i64), String> {
    if total <= 0 || chunk_size <= 0 || urls.is_empty() {
        return Err("分段下载参数无效".into());
    }
    let dir = PathBuf::from(format!("{}.parts", partial.to_string_lossy()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).map_err(|e| format!("建临时目录失败：{e}"))?;
    let n_chunks = ((total + chunk_size - 1) / chunk_size) as usize;
    let done_atomic = Arc::new(AtomicI64::new(0));
    let health: Arc<Mutex<HashMap<String, u32>>> = Arc::new(Mutex::new(HashMap::new()));
    let next = Arc::new(Mutex::new(0usize));
    let bytes_by_src: Arc<Mutex<HashMap<String, i64>>> = Arc::new(Mutex::new(HashMap::new()));
    let first_err: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));
    let mut set = tokio::task::JoinSet::new();
    for _ in 0..PARALLEL_WORKERS.min(n_chunks) {
        let client = client.clone();
        let urls: Vec<String> = urls.to_vec();
        let dir = dir.clone();
        let done_atomic = done_atomic.clone();
        let health = health.clone();
        let next = next.clone();
        let bytes_by_src = bytes_by_src.clone();
        let first_err = first_err.clone();
        set.spawn(async move {
            loop {
                if first_err.lock().map(|e| e.is_some()).unwrap_or(false) {
                    break;
                }
                let idx = {
                    let Ok(mut n) = next.lock() else { break };
                    if *n >= n_chunks {
                        break;
                    }
                    let i = *n;
                    *n += 1;
                    i
                };
                let start = idx as i64 * chunk_size;
                let end = (start + chunk_size - 1).min(total - 1);
                match fetch_chunk(
                    &client,
                    &urls,
                    &dir,
                    idx,
                    start,
                    end,
                    &done_atomic,
                    total,
                    &health,
                )
                .await
                {
                    Ok((u, len)) => {
                        if let Ok(mut m) = bytes_by_src.lock() {
                            *m.entry(u).or_insert(0) += len;
                        }
                    }
                    Err(e) => {
                        if let Ok(mut fe) = first_err.lock() {
                            if fe.is_none() {
                                *fe = Some(e);
                            }
                        }
                        break;
                    }
                }
            }
        });
    }
    let mut join_err: Option<String> = None;
    while let Some(r) = set.join_next().await {
        if let Err(e) = r {
            join_err = Some(format!("下载任务异常：{e}"));
        }
    }
    let failed = first_err
        .lock()
        .ok()
        .and_then(|g| g.clone())
        .or(join_err);
    if let Some(e) = failed {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(e);
    }
    // 拼装：按分段序号依次写进 partial
    let mut out = std::fs::File::create(partial).map_err(|e| format!("写不了临时文件：{e}"))?;
    let mut assembled = 0i64;
    for idx in 0..n_chunks {
        let p = dir.join(format!("{idx:06}.part"));
        let mut f = std::fs::File::open(&p).map_err(|e| format!("分段文件缺失（{idx}）：{e}"))?;
        let n = std::io::copy(&mut f, &mut out).map_err(|e| format!("拼装失败：{e}"))? as i64;
        assembled += n;
    }
    let _ = out.flush();
    drop(out);
    let _ = std::fs::remove_dir_all(&dir);
    if assembled != total {
        let _ = std::fs::remove_file(partial);
        return Err(format!("分段长度不对：{assembled}/{total} 字节"));
    }
    let used = bytes_by_src
        .lock()
        .ok()
        .and_then(|m| m.iter().max_by_key(|(_, v)| **v).map(|(k, _)| k.clone()))
        .unwrap_or_else(|| urls.first().cloned().unwrap_or_default());
    Ok((used, assembled))
}

/// `updater.download()`：多源 + 续传，见文件头。
async fn download_asset(state_dir: &Path, info: &Value) -> Result<(PathBuf, String), String> {
    let asset = info.get("asset").cloned().unwrap_or(Value::Null);
    let url_s = {
        let u = asset.get("url").cloned().unwrap_or(Value::Null);
        if super::util::py_truthy(Some(&u)) {
            super::util::py_str(&u)
        } else {
            String::new()
        }
    };
    let name = {
        let n = asset.get("name").map(super::util::py_str).unwrap_or_default();
        if n.is_empty() { "moshan-update.bin".to_string() } else { n }
    };
    let tag = info.get("latest").map(super::util::py_str).unwrap_or_default();
    let repo = {
        let r = super::util::repo_from_cfg();
        if r.is_empty() { crate::paths::DEFAULT_REPO.to_string() } else { r }
    };
    let urls = candidates(&url_s, &name, &repo, &tag, &mirrors_from_cfg());
    if urls.is_empty() {
        return Err("该版本没有可下载的安装包".into());
    }

    let dest_dir = state_dir.join("updates");
    let _ = std::fs::create_dir_all(&dest_dir);
    let target = dest_dir.join(&name);
    let partial = super::util::append_suffix(&target, ".part");
    // 上一轮留下的半截文件不可信（可能是别的版本），从这里开始一律重来。
    let _ = std::fs::remove_file(&partial);

    let expected = {
        let d = asset.get("digest").map(super::util::py_str).unwrap_or_default();
        d.replace("sha256:", "").trim().to_lowercase()
    };
    let total = asset.get("size").map(|v| super::util::int_of(Some(v))).unwrap_or(0);
    let started = Instant::now();

    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(CONNECT_SECS))
        .read_timeout(Duration::from_secs(READ_SECS))
        // 分段并行靠的是多条独立 TCP 连接；HTTP/2 会把 6 路复用到一条连接上，
        // 单连接被限速时等于白分。
        .http1_only()
        .build()
        .map_err(|e| format!("下载中断：{e}"))?;

    let result: Result<(String, i64), String> = if total > 0 {
        let range_ok = range_urls(&client, &urls).await;
        if range_ok.is_empty() {
            // 所有源都不认 Range（少见）：退回边下边续的单路下载
            download_from(&client, &urls, &partial, total).await
        } else {
            match download_parallel(&client, &range_ok, &partial, total, RANGE_CHUNK_BYTES).await {
                Ok(v) => Ok(v),
                Err(e) => {
                    // 分段里每个源都没把某一段拉完：再用顺序续传兜一次底
                    match download_from(&client, &urls, &partial, total).await {
                        Ok(v) => Ok(v),
                        Err(e2) => Err(format!("{e}；顺序重试也失败：{e2}")),
                    }
                }
            }
        }
    } else {
        download_from(&client, &urls, &partial, total).await
    };

    let (used, _size) = match result {
        Ok(v) => v,
        Err(e) => {
            let _ = std::fs::remove_file(&partial);
            return Err(if urls.len() > 1 {
                format!("下载中断：{e}（试了 {} 个下载源）", urls.len())
            } else {
                format!("下载中断：{e}")
            });
        }
    };

    let got = sha256_file(&partial)?;
    let verified = !expected.is_empty();
    if verified && got != expected {
        let _ = std::fs::remove_file(&partial);
        return Err(format!(
            "校验失败（期望 {}… 实际 {}…），已丢弃",
            &expected[..expected.len().min(12)],
            &got[..got.len().min(12)]
        ));
    }

    let elapsed = started.elapsed().as_secs_f64().max(0.001);
    let size = std::fs::metadata(&partial).map(|m| m.len()).unwrap_or(0);
    std::fs::rename(&partial, &target).map_err(|e| format!("下载中断：{e}"))?;
    let rate = format!("{:.2}", size as f64 / elapsed / 1048576.0)
        .parse::<f64>()
        .unwrap_or(0.0);
    // 记住这条能用的地址：下次一开始就试它（见 `candidates` 的注释）。
    if let Ok(mut g) = LAST_GOOD.lock() {
        *g = Some(used.clone());
    }
    let mut meta = Map::new();
    meta.insert("name".into(), json!(name));
    meta.insert("size".into(), json!(size));
    meta.insert("sha256".into(), json!(got));
    meta.insert("verified".into(), json!(verified));
    meta.insert("seconds".into(), json!(elapsed));
    meta.insert("rate_mb_s".into(), json!(rate));
    meta.insert("url".into(), json!(used));
    let _ = std::fs::write(
        super::util::append_suffix(&target, ".meta"),
        crate::jsonio::dumps(&Value::Object(meta), 2),
    );
    Ok((target, used))
}

/// `updater.cleanup(keep)`：旧包与 apply-* 目录各留最近 keep 份。
fn cleanup(ctx: &Ctx, keep: usize) -> i64 {
    let d = ctx.state_dir.join("updates");
    if !d.is_dir() {
        return 0;
    }
    let mut removed = 0i64;
    let mut files: Vec<(PathBuf, std::time::SystemTime)> = Vec::new();
    let mut dirs: Vec<(PathBuf, std::time::SystemTime)> = Vec::new();
    if let Ok(it) = std::fs::read_dir(&d) {
        for e in it.flatten() {
            let p = e.path();
            let Ok(md) = p.metadata() else { continue };
            let Ok(mt) = md.modified() else { continue };
            if md.is_dir() {
                if p.file_name()
                    .map(|n| n.to_string_lossy().starts_with("apply-"))
                    .unwrap_or(false)
                {
                    dirs.push((p, mt));
                }
            } else {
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

// ---------------------------------------------------------------- 测试

#[cfg(test)]
mod tests {
    use super::*;

    const U: &str = "https://github.com/a/b/releases/download/v1/x.exe";

    #[test]
    fn proxied_supports_prefix_and_template() {
        assert_eq!(proxied("https://m/", U), format!("https://m/{U}"));
        // 末尾没斜杠也得拼对，不然会得到 `https://mhttps://…`
        assert_eq!(proxied("https://m", U), format!("https://m/{U}"));
        assert_eq!(proxied("https://m/p?u={url}", U), format!("https://m/p?u={U}"));
    }

    #[test]
    fn candidates_put_config_mirror_first_and_dedupe() {
        let v = candidates(U, "x.exe", "a/b", "v1", &["https://mirror.test/".into(), U.into()]);
        assert_eq!(v[0], format!("https://mirror.test/{U}"));
        // 同一个地址（配置里又写了一遍直连）只留一份
        assert_eq!(v.iter().filter(|x| x.as_str() == U).count(), 1);
        // 内置镜像排在直连之后：直连能通时不该先绕一圈境外反代
        let direct = v.iter().position(|x| x.as_str() == U).unwrap();
        let builtin = v
            .iter()
            .position(|x| x.as_str() == proxied(BUILTIN_MIRRORS[0], U))
            .unwrap();
        assert!(builtin > direct);
    }

    #[test]
    fn candidates_do_not_mirror_non_github_hosts() {
        let v = candidates("https://example.test/x.exe", "x.exe", "", "", &[]);
        assert_eq!(v, vec!["https://example.test/x.exe".to_string()]);
    }

    #[test]
    fn candidates_fall_back_to_release_url_when_asset_url_empty() {
        let v = candidates("", "x.exe", "a/b", "v1", &[]);
        assert_eq!(v, vec![U.to_string()]);
    }
}

#[cfg(test)]
mod net_tests {
    use super::*;
    use std::io::{Read as _, Write as _};
    use std::net::TcpListener;

    /// 本地假源：第一次连接故意在 2000 字节处断掉，第二次认 `Range` 把剩下的补齐。
    /// 这条盯的是「断了能续」—— 真机上 8~18MB 的包就是断在这条路上。
    #[tokio::test]
    async fn resumes_after_mid_stream_drop() {
        let body: Vec<u8> = (0..200_000u32).map(|i| (i % 251) as u8).collect();
        let total = body.len() as i64;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let b2 = body.clone();
        let srv = std::thread::spawn(move || {
            for attempt in 0..2 {
                let Ok((mut s, _)) = listener.accept() else { return };
                let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
                let mut req = Vec::new();
                let mut buf = [0u8; 1024];
                loop {
                    let n = s.read(&mut buf).unwrap_or(0);
                    if n == 0 {
                        break;
                    }
                    req.extend_from_slice(&buf[..n]);
                    if String::from_utf8_lossy(&req).contains("\r\n\r\n") {
                        break;
                    }
                }
                let text = String::from_utf8_lossy(&req).to_string();
                let start = text
                    .lines()
                    .find(|l| l.to_lowercase().starts_with("range:"))
                    .and_then(|l| l.split("bytes=").nth(1))
                    .and_then(|r| r.split('-').next())
                    .and_then(|x| x.trim().parse::<usize>().ok())
                    .unwrap_or(0);
                let slice = &b2[start.min(b2.len())..];
                let head = if start > 0 {
                    format!(
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {}-{}/{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        start,
                        b2.len() - 1,
                        b2.len(),
                        slice.len()
                    )
                } else {
                    format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        b2.len()
                    )
                };
                let _ = s.write_all(head.as_bytes());
                if attempt == 0 {
                    // 报的长度是全长，实际只给 2000 字节就关 —— 和中间设备截断一个样
                    let _ = s.write_all(&slice[..slice.len().min(2000)]);
                    let _ = s.flush();
                    drop(s);
                    continue;
                }
                let _ = s.write_all(slice);
                let _ = s.flush();
            }
        });

        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(5))
            .read_timeout(Duration::from_secs(5))
            .build()
            .unwrap();
        let dir = std::env::temp_dir().join(format!("moshan-dl-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let partial = dir.join("x.part");
        let url = format!("http://{addr}/x.exe");
        let ok = download_from(&client, &[url], &partial, total)
            .await
            .expect("断了应该能续上");
        assert_eq!(ok.1, total, "续传后的长度应等于整包");
        assert_eq!(std::fs::read(&partial).unwrap(), body, "续传不能拼错字节");
        srv.join().ok();
        std::fs::remove_dir_all(&dir).ok();
    }
}

#[cfg(test)]
mod parallel_tests {
    use super::*;
    use std::io::Read as _;
    use std::net::TcpListener;
    use std::sync::atomic::AtomicBool;

    fn spawn_range_server(body: Vec<u8>, cut: usize) -> (String, Arc<AtomicBool>, std::thread::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let stop = Arc::new(AtomicBool::new(false));
        let stop2 = stop.clone();
        let h = std::thread::spawn(move || {
            let _ = listener.set_nonblocking(true);
            while !stop2.load(Ordering::Relaxed) {
                let (mut s, _) = match listener.accept() {
                    Ok(x) => x,
                    Err(_) => {
                        std::thread::sleep(Duration::from_millis(10));
                        continue;
                    }
                };
                let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
                let body = body.clone();
                std::thread::spawn(move || {
                    let mut req = Vec::new();
                    let mut buf = [0u8; 1024];
                    loop {
                        let n = s.read(&mut buf).unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        req.extend_from_slice(&buf[..n]);
                        if String::from_utf8_lossy(&req).contains("\r\n\r\n") {
                            break;
                        }
                    }
                    let text = String::from_utf8_lossy(&req).to_string();
                    let Some(range) = text.lines().find(|l| l.to_lowercase().starts_with("range:")) else {
                        let _ = s.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                        return;
                    };
                    let spec = range.split("bytes=").nth(1).unwrap_or("0-0").trim().to_string();
                    let mut parts = spec.split('-');
                    let start: usize = parts.next().and_then(|x| x.parse().ok()).unwrap_or(0);
                    let end: usize = parts.next().and_then(|x| x.parse().ok()).unwrap_or(start);
                    let end = end.min(body.len().saturating_sub(1));
                    if start >= body.len() || start > end {
                        let _ = s.write_all(b"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                        return;
                    }
                    let slice = &body[start..=end];
                    let head = format!(
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {}-{}/{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        start, end, body.len(), slice.len()
                    );
                    let _ = s.write_all(head.as_bytes());
                    let give = slice.len().min(cut);
                    let _ = s.write_all(&slice[..give]);
                    let _ = s.flush();
                });
            }
        });
        (format!("http://{addr}/pkg"), stop, h)
    }

    #[tokio::test]
    async fn parallel_chunks_survive_cuts_and_reassemble() {
        let body: Vec<u8> = (0..120_000u32).map(|i| (i % 233) as u8).collect();
        let (url, stop, h) = spawn_range_server(body.clone(), 700);
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(5))
            .read_timeout(Duration::from_secs(5))
            .http1_only()
            .build()
            .unwrap();
        assert!(range_probe(&client, &url).await, "服务器应支持 Range");
        let dir = std::env::temp_dir().join(format!("moshan-par-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let partial = dir.join("pkg.part");
        let (used, size) = download_parallel(&client, &[url.clone()], &partial, body.len() as i64, 5000)
            .await
            .expect("分片应能断点续传拼齐");
        assert_eq!(used, url);
        assert_eq!(size, body.len() as i64);
        assert_eq!(std::fs::read(&partial).unwrap(), body, "分片拼装不能错位");
        assert!(!std::path::Path::new(&format!("{}.parts", partial.to_string_lossy())).exists());
        stop.store(true, Ordering::Relaxed);
        h.join().ok();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn range_probe_rejects_plain_200() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let h = std::thread::spawn(move || {
            if let Ok((mut s, _)) = listener.accept() {
                let mut buf = [0u8; 512];
                let _ = s.read(&mut buf);
                let _ = s.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            }
        });
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(5))
            .read_timeout(Duration::from_secs(5))
            .build()
            .unwrap();
        let url = format!("http://{addr}/pkg");
        assert!(!range_probe(&client, &url).await, "回 200 的服务器不能算支持分段");
        h.join().ok();
    }

    #[tokio::test]
    async fn parallel_fails_over_to_second_source() {
        // 第一个源一律 503；第二个源正常。应该自己换到第二个源并下完整。
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let bad_addr = listener.local_addr().unwrap();
        let bad = std::thread::spawn(move || {
            for _ in 0..20 {
                match listener.accept() {
                    Ok((mut s, _)) => {
                        let mut buf = [0u8; 512];
                        let _ = s.read(&mut buf);
                        let _ = s.write_all(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    }
                    Err(_) => break,
                }
            }
        });
        let body: Vec<u8> = (0..30_000u32).map(|i| (i % 197) as u8).collect();
        let (good, stop, gh) = spawn_range_server(body.clone(), 100_000);
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(5))
            .read_timeout(Duration::from_secs(5))
            .http1_only()
            .build()
            .unwrap();
        let dir = std::env::temp_dir().join(format!("moshan-par2-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let partial = dir.join("pkg.part");
        let bad_url = format!("http://{bad_addr}/pkg");
        let (used, size) = download_parallel(&client, &[bad_url, good.clone()], &partial, body.len() as i64, 4000)
            .await
            .expect("应换到可用的源");
        assert_eq!(used, good);
        assert_eq!(size, body.len() as i64);
        assert_eq!(std::fs::read(&partial).unwrap(), body);
        stop.store(true, Ordering::Relaxed);
        gh.join().ok();
        drop(bad);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

/// 真网络的冒烟测试，默认不跑（`cargo test -- --ignored` 或
/// `cargo test -p moshan-server real_github_download -- --ignored --nocapture`）。
///
/// 它盯的是「这台机器现在到底能不能自己下包」：直连被挡时应该自己走到镜像上去，
/// 并且 sha256 与 Release 给的 digest 一致。写进 CI 会拖慢且不稳，所以标 ignore，
/// 发版前手动跑一次。
#[cfg(test)]
mod live_tests {
    use super::*;

    #[tokio::test]
    #[ignore]
    async fn real_github_download() {
        let name = "Moshan-0.3.20-macos-arm64.zip";
        let info = json!({
            "latest": "0.3.20",
            "asset": {
                "name": name,
                "url": format!("https://github.com/blackinkvc/moshan/releases/download/v0.3.20/{name}"),
                "size": 14600101,
                "digest": "sha256:0af9a75c5ff76fa0f076499f0a6bd285237c08e6d0796c892ea1de9643095c79",
            }
        });
        let dir = std::env::temp_dir().join(format!("moshan-live-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (got, via) = download_asset(&dir, &info).await.expect("真网络下载应该成功");
        println!("via = {via}");
        let meta = std::fs::read_to_string(super::super::util::append_suffix(&got, ".meta")).unwrap();
        println!("meta = {meta}");
        assert!(meta.contains("\"verified\": true"), "digest 对不上：{meta}");
        std::fs::remove_dir_all(&dir).ok();
    }
}

#[cfg(test)]
mod harder_net_tests {
    use super::*;
    use std::io::{Read as _, Write as _};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    /// 每次只给 30 KB 就断，模拟大陆家宽上「每段 1 MB 左右被中间设备掐掉」。
    /// 8.2 MB 的安装包在这种网络上要七八段，原来 `TRIES_PER_URL=3` 必然失败。
    #[tokio::test]
    async fn survives_many_drops_in_a_row() {
        let body: Vec<u8> = (0..200_000u32).map(|i| (i % 97) as u8).collect();
        let total = body.len() as i64;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let b2 = body.clone();
        let stop = Arc::new(AtomicBool::new(false));
        let stop2 = stop.clone();
        let srv = std::thread::spawn(move || {
            // 非阻塞 accept + 停止标志：下完之后不会把 join() 永远吊在 accept 上，
            // 也不用靠「等满 N 秒」来收尾（那会让整个测试白等）。
            let _ = listener.set_nonblocking(true);
            let mut served = 0;
            while served < 40 && !stop2.load(Ordering::Relaxed) {
                let (mut s, _) = match listener.accept() {
                    Ok(x) => x,
                    Err(_) => {
                        std::thread::sleep(Duration::from_millis(20));
                        continue;
                    }
                };
                served += 1;
                let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
                let mut req = Vec::new();
                let mut buf = [0u8; 1024];
                loop {
                    let n = s.read(&mut buf).unwrap_or(0);
                    if n == 0 {
                        break;
                    }
                    req.extend_from_slice(&buf[..n]);
                    if String::from_utf8_lossy(&req).contains("\r\n\r\n") {
                        break;
                    }
                }
                let text = String::from_utf8_lossy(&req).to_string();
                let start = text
                    .lines()
                    .find(|l| l.to_lowercase().starts_with("range:"))
                    .and_then(|l| l.split("bytes=").nth(1))
                    .and_then(|r| r.split('-').next())
                    .and_then(|x| x.trim().parse::<usize>().ok())
                    .unwrap_or(0);
                if start >= b2.len() {
                    let _ = s.write_all(b"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    continue;
                }
                let slice = &b2[start..];
                let head = if start > 0 {
                    format!(
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {}-{}/{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        start, b2.len() - 1, b2.len(), slice.len()
                    )
                } else {
                    format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", b2.len())
                };
                let _ = s.write_all(head.as_bytes());
                // 一次只喂 30 KB，然后关连接
                let _ = s.write_all(&slice[..slice.len().min(30_000)]);
                let _ = s.flush();
                drop(s);
            }
        });

        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(5))
            .read_timeout(Duration::from_secs(5))
            .build()
            .unwrap();
        let dir = std::env::temp_dir().join(format!("moshan-dl2-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let partial = dir.join("y.part");
        let url = format!("http://{addr}/y.exe");
        let (via, got) = download_from(&client, &[url.clone()], &partial, total)
            .await
            .expect("多次中断也应该续完");
        assert_eq!(via, url);
        assert_eq!(got, total);
        assert_eq!(std::fs::read(&partial).unwrap(), body, "多段续传不能拼错字节");
        stop.store(true, Ordering::Relaxed);
        srv.join().ok();
        std::fs::remove_dir_all(&dir).ok();
    }
}
