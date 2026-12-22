// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：控制器壳（Android）的「离线对话」缓存 —— 在线时把桌面机的
//       /api/tasks 与 /api/rounds 拉到 App 私有目录，供随包带的 offline.html 断网阅读。
// 不做：不碰服务端、不改 dash。手机侧只走明文 HTTP（安卓不信任自签证书），所以
//       这里自带一个只够 GET 的最小 HTTP 客户端，不引 reqwest / Tauri HTTP 插件：
//       前者会把 Android 交叉编译拖重，后者那套权限模型面向 WebView 侧 fetch，
//       而我们的数据本来就是由 Rust 侧取回来再落盘的。
//
// 存哪儿：`app_data_dir()`（Android 上在 App 私有 files 目录，卸载才没），
//   remote.json          桌面机地址/端口/令牌（connect.html 保存时同步过来）
//   offline/tasks.json    /api/tasks?range=all   的原始响应（会话 + 逐轮提问）
//   offline/rounds.json   /api/rounds?range=all  的原始响应（逐轮步骤/命令）
//   offline/meta.json     两侧各自的时间戳、字节数与最近一次错误

use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tauri::{AppHandle, Manager};

/// 桌面机上要拉的两个离线数据源（file 名 → 请求路径）。
const SOURCES: [(&str, &str); 2] = [
    ("tasks", "/api/tasks?range=all"),
    ("rounds", "/api/rounds?range=all"),
];

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Remote {
    #[serde(default)]
    pub host: String,
    #[serde(default)]
    pub port: String,
    #[serde(default)]
    pub token: String,
}

/// 同一时刻只跑一份同步：connect.html 点「进入」会 fire-and-forget 一次，
/// 回到前台又会触发一次，撞在一起就是两份请求 + 两次写盘。
static SYNCING: AtomicBool = AtomicBool::new(false);

struct SyncGuard;

impl Drop for SyncGuard {
    fn drop(&mut self) {
        SYNCING.store(false, Ordering::SeqCst);
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn app_root(app: &AppHandle) -> Result<PathBuf, String> {
    let d = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("拿不到 App 数据目录：{e}"))?;
    std::fs::create_dir_all(&d).map_err(|e| format!("建目录失败：{e}"))?;
    Ok(d)
}

fn offline_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let d = app_root(app)?.join("offline");
    std::fs::create_dir_all(&d).map_err(|e| format!("建目录失败：{e}"))?;
    Ok(d)
}

/// 先写同目录临时文件再 rename：写到一半被杀不会留下半截 JSON 冒充完整缓存。
fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, bytes).map_err(|e| format!("写入失败：{e}"))?;
    std::fs::rename(&tmp, path).map_err(|e| format!("替换失败：{e}"))
}

fn read_remote(app: &AppHandle) -> Option<Remote> {
    let p = app_root(app).ok()?.join("remote.json");
    let raw = std::fs::read_to_string(p).ok()?;
    let r: Remote = serde_json::from_str(&raw).ok()?;
    if r.host.trim().is_empty() || r.port.trim().is_empty() {
        return None;
    }
    Some(r)
}

fn write_remote(app: &AppHandle, r: &Remote) -> Result<(), String> {
    let p = app_root(app)?.join("remote.json");
    let raw = serde_json::to_vec(r).map_err(|e| format!("编码失败：{e}"))?;
    write_atomic(&p, &raw)
}

fn read_meta(app: &AppHandle) -> Value {
    let Ok(p) = offline_dir(app).map(|d| d.join("meta.json")) else {
        return json!({});
    };
    match std::fs::read_to_string(&p)
        .ok()
        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
    {
        Some(v) if v.is_object() => v,
        _ => json!({}),
    }
}

// ------------------------------------------------------------------ 最小 HTTP 客户端

/// 发一个 GET，返回响应体。只支持明文 HTTP（手机侧就是走 8322 明文口）。
fn http_get(remote: &Remote, path: &str) -> Result<Vec<u8>, String> {
    let host = remote
        .host
        .trim()
        .trim_start_matches("http://")
        .trim_start_matches("https://")
        .trim_end_matches('/');
    if host.is_empty() {
        return Err("桌面机地址为空".into());
    }
    if host.contains(['/', '\r', '\n']) {
        return Err("桌面机地址不合法".into());
    }
    if remote.token.contains(['\r', '\n']) {
        return Err("令牌不合法（含换行）".into());
    }
    let port: u16 = remote
        .port
        .trim()
        .parse()
        .map_err(|_| "端口应为数字".to_string())?;

    let addrs: Vec<_> = (host, port)
        .to_socket_addrs()
        .map_err(|e| format!("解析地址失败：{e}"))?
        .collect();
    if addrs.is_empty() {
        return Err("解析不到地址".into());
    }
    let mut last_err = String::new();
    let mut stream = None;
    for a in addrs {
        match TcpStream::connect_timeout(&a, Duration::from_secs(4)) {
            Ok(s) => {
                stream = Some(s);
                break;
            }
            Err(e) => last_err = e.to_string(),
        }
    }
    let mut stream = stream.ok_or_else(|| format!("连不上 {host}:{port}（{last_err}）"))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(30)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));

    let req = format!(
        "GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nX-Token: {}\r\nAccept: application/json\r\nConnection: close\r\nUser-Agent: moshan-shell\r\n\r\n",
        remote.token.trim()
    );
    stream
        .write_all(req.as_bytes())
        .map_err(|e| format!("发送请求失败：{e}"))?;

    let mut raw = Vec::new();
    stream
        .read_to_end(&mut raw)
        .map_err(|e| format!("读取响应失败：{e}"))?;

    let (code, body) = parse_response(&raw)?;
    if code != 200 {
        return Err(match code {
            401 => "令牌不对（401）".to_string(),
            _ => format!("桌面机返回 {code}"),
        });
    }
    Ok(body)
}

/// 解析一条完整的 HTTP/1.1 响应（状态码 + 正文）。`Connection: close` 下读到 EOF，
/// 正文可能是 Content-Length 也可能是 chunked —— 两种都要认，后者在 axum 的流式
/// 响应里会出现。
fn parse_response(raw: &[u8]) -> Result<(u16, Vec<u8>), String> {
    let split = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .ok_or_else(|| "响应不完整（没有找到头部分隔）".to_string())?;
    let head = String::from_utf8_lossy(&raw[..split]);
    let mut lines = head.split("\r\n");
    let status = lines.next().ok_or_else(|| "响应为空".to_string())?;
    let code: u16 = status
        .split_whitespace()
        .nth(1)
        .ok_or_else(|| "状态行不对".to_string())?
        .parse()
        .map_err(|_| "状态码不对".to_string())?;

    let mut chunked = false;
    let mut expect_len: Option<usize> = None;
    for l in lines {
        if let Some((k, v)) = l.split_once(':') {
            let k = k.trim().to_ascii_lowercase();
            let v = v.trim();
            if k == "transfer-encoding" && v.to_ascii_lowercase().contains("chunked") {
                chunked = true;
            } else if k == "content-length" {
                expect_len = v.parse().ok();
            }
        }
    }

    let rest = &raw[split + 4..];
    if chunked {
        return Ok((code, decode_chunked(rest)?));
    }
    if let Some(n) = expect_len {
        if rest.len() < n {
            return Err(format!("响应被截断（{} / {n} 字节）", rest.len()));
        }
        return Ok((code, rest[..n].to_vec()));
    }
    Ok((code, rest.to_vec()))
}

fn decode_chunked(mut b: &[u8]) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    loop {
        let pos = b
            .windows(2)
            .position(|w| w == b"\r\n")
            .ok_or_else(|| "分块响应不完整".to_string())?;
        let line = std::str::from_utf8(&b[..pos]).map_err(|_| "分块长度不对".to_string())?;
        let hex = line.split(';').next().unwrap_or("").trim();
        let size = usize::from_str_radix(hex, 16).map_err(|_| "分块长度不对".to_string())?;
        b = &b[pos + 2..];
        if size == 0 {
            break;
        }
        if b.len() < size + 2 {
            return Err("分块响应被截断".into());
        }
        out.extend_from_slice(&b[..size]);
        b = &b[size + 2..];
    }
    Ok(out)
}

// ------------------------------------------------------------------ 同步

/// 同步一次并把结果写盘。返回给前端的汇总：
/// `{ ok, busy?, at_ms, tasks_at_ms, rounds_at_ms, tasks_bytes, rounds_bytes, error }`。
fn sync_blocking(app: &AppHandle) -> Value {
    if SYNCING.compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst).is_err() {
        return json!({"ok": false, "busy": true, "error": "正在同步中"});
    }
    let _guard = SyncGuard;

    let Some(remote) = read_remote(app) else {
        return json!({"ok": false, "error": "还没配置桌面机地址，先在上面填好并点「测试并进入」"});
    };
    let Ok(dir) = offline_dir(app) else {
        return json!({"ok": false, "error": "拿不到 App 数据目录"});
    };

    let now = now_ms();
    let mut meta = read_meta(app);
    let mut errs: Vec<String> = Vec::new();
    let mut any_ok = false;

    for (key, path) in SOURCES {
        match http_get(&remote, path) {
            Ok(bytes) => match serde_json::from_slice::<Value>(&bytes) {
                Ok(v) if v.get("ok").and_then(|x| x.as_bool()) != Some(false) => {
                    match write_atomic(&dir.join(format!("{key}.json")), &bytes) {
                        Ok(()) => {
                            any_ok = true;
                            meta[format!("{key}_at_ms")] = json!(now);
                            meta[format!("{key}_bytes")] = json!(bytes.len());
                        }
                        Err(e) => errs.push(format!("{key} 写盘失败：{e}")),
                    }
                }
                Ok(_) => errs.push(format!("{key} 接口报错")),
                Err(e) => errs.push(format!("{key} 返回不是 JSON：{e}")),
            },
            Err(e) => errs.push(format!("{key}：{e}")),
        }
    }

    meta["host"] = json!(remote.host);
    meta["port"] = json!(remote.port);
    if any_ok {
        meta["at_ms"] = json!(now);
    }
    meta["error"] = json!(errs.join("；"));
    meta["ok"] = json!(errs.is_empty());
    if let Ok(raw) = serde_json::to_vec(&meta) {
        let _ = write_atomic(&dir.join("meta.json"), &raw);
    }
    meta
}

/// 移动端回到前台 / 启动时顺手刷一次（在线自动缓存）。没配过地址就什么都不做。
#[cfg(mobile)]
pub fn spawn_auto_sync(app: AppHandle) {
    std::thread::spawn(move || {
        if read_remote(&app).is_some() {
            let _ = sync_blocking(&app);
        }
    });
}

// ------------------------------------------------------------------ Tauri 命令

#[tauri::command]
pub fn remote_get(app: AppHandle) -> Option<Value> {
    read_remote(&app).map(|r| json!({"host": r.host, "port": r.port, "token": r.token}))
}

#[tauri::command]
pub fn remote_set(app: AppHandle, host: String, port: String, token: String) -> Result<(), String> {
    write_remote(
        &app,
        &Remote {
            host: host.trim().to_string(),
            port: port.trim().to_string(),
            token: token.trim().to_string(),
        },
    )
}

#[tauri::command]
pub fn offline_meta(app: AppHandle) -> Value {
    read_meta(&app)
}

#[tauri::command]
pub fn offline_get(app: AppHandle, which: String) -> Result<String, String> {
    if !SOURCES.iter().any(|(k, _)| *k == which) {
        return Err("未知的离线数据".into());
    }
    let p = offline_dir(&app)?.join(format!("{which}.json"));
    std::fs::read_to_string(&p).map_err(|_| "还没有这份离线数据，先在线同步一次".to_string())
}

#[tauri::command]
pub async fn offline_sync(app: AppHandle) -> Value {
    match tauri::async_runtime::spawn_blocking(move || sync_blocking(&app)).await {
        Ok(v) => v,
        Err(e) => json!({"ok": false, "error": format!("同步失败：{e}")}),
    }
}

// ------------------------------------------------------------------ 测试

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_content_length_response() {
        let raw = b"HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: 11\r\n\r\n{\"ok\":true}";
        let (code, body) = parse_response(raw).unwrap();
        assert_eq!(code, 200);
        assert_eq!(body, b"{\"ok\":true}");
    }

    #[test]
    fn parse_chunked_response() {
        let raw = b"HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n5\r\n{\"ok\"\r\n6\r\n:true}\r\n0\r\n\r\n";
        let (code, body) = parse_response(raw).unwrap();
        assert_eq!(code, 200);
        assert_eq!(body, b"{\"ok\":true}");
    }

    #[test]
    fn truncated_body_is_an_error() {
        let raw = b"HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\nshort";
        assert!(parse_response(raw).is_err());
    }

    #[test]
    fn non_200_status_is_surfaced() {
        let raw = b"HTTP/1.1 401 Unauthorized\r\ncontent-length: 18\r\n\r\n{\"detail\":\"token\"}";
        let (code, body) = parse_response(raw).unwrap();
        assert_eq!(code, 401);
        assert_eq!(body.len(), 18);
    }

    /// 真的打一次本机 TcpListener：验证 http_get 的请求行 / X-Token / 响应读取。
    #[test]
    fn http_get_against_local_listener() {
        use std::net::TcpListener;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let handle = std::thread::spawn(move || {
            let (mut s, _) = listener.accept().unwrap();
            let mut buf = [0u8; 2048];
            let n = s.read(&mut buf).unwrap();
            let req = String::from_utf8_lossy(&buf[..n]).to_string();
            assert!(req.starts_with("GET /api/tasks?range=all HTTP/1.1\r\n"));
            assert!(req.contains("X-Token: tok123"));
            let body = "{\"ok\":true,\"groups\":[]}";
            let resp = format!(
                "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\n\r\n{}",
                body.len(),
                body
            );
            s.write_all(resp.as_bytes()).unwrap();
        });
        let remote = Remote {
            host: "127.0.0.1".into(),
            port: port.to_string(),
            token: "tok123".into(),
        };
        let body = http_get(&remote, "/api/tasks?range=all").unwrap();
        assert_eq!(body, b"{\"ok\":true,\"groups\":[]}");
        handle.join().unwrap();
    }
}
