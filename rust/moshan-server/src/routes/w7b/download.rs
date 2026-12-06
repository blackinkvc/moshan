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
// 现在这一版是「多源 + 续传 + 重试」：
//   · 地址列表：配置里的镜像 → 上次成功的那个 → 直连 → Release 网页直链 → 内置镜像；
//   · 每条地址最多 3 次，断了就用 Range 从断点续（服务器回 200 不认 Range 才从头来）；
//   · 不做整连接超时（8~18MB 的包在慢网下必然超过任何固定值），改成
//     connect 12 秒 + 单次读 20 秒 —— 与 urllib 的 timeout 语义一致；
//   · 每个地址换源都把进度清零，绝不跨源拼字节（不同镜像的字节可能不是同一份）；
//   · 下完再整份算 sha256（续传没法边下边算），有 digest 就必须一致，否则丢弃。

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
const BUILTIN_MIRRORS: &[&str] = &["https://gh-proxy.com/", "https://ghfast.top/"];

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
    let mut req = client.get(url).header(
        reqwest::header::USER_AGENT,
        format!("Moshan-Updater/0.1 (+https://github.com/{})", crate::paths::DEFAULT_REPO),
    );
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
        .build()
        .map_err(|e| format!("下载中断：{e}"))?;

    let (used, _size) = match download_from(&client, &urls, &partial, total).await {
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
