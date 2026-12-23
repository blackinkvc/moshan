// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：手机连接页的「桌面机探活」「局域网自动发现」与「进入口袋」三条命令。
// 不做：不存令牌（令牌留在页面 localStorage），不碰口袋页面本身。
//
// 为什么探活必须放在 Rust 侧：Android 上壳页面固定由 `https://tauri.localhost` 提供，
// 页面里的 fetch 打明文 http://<桌面机>:8322 会被 WebView 当**混合内容**直接拦掉 ——
// 之前「填对了也一直提示连不上」就是它，不是网络问题。

use serde::Serialize;
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream, ToSocketAddrs, UdpSocket};
use std::time::{Duration, Instant};
use tauri::Manager;

/// 与桌面端 `pairing.rs` 的发现端口保持一致。
pub const DISCOVERY_PORT: u16 = 5354;
const DISCOVERY_MAGIC: &str = "MOSHAN_DISCOVER";

#[derive(Serialize)]
pub struct ProbeResult {
    pub ok: bool,
    pub status: Option<u16>,
    pub error: String,
}

#[derive(Serialize)]
pub struct Discovered {
    pub name: String,
    /// `host:port` 列表（局域网在前、Tailscale 在后）。
    pub hosts: Vec<String>,
    /// 应答包的来源地址，作为兜底。
    pub ip: String,
}

fn resolve(host: &str, port: u16) -> Vec<SocketAddr> {
    if let Ok(ip) = host.parse::<IpAddr>() {
        return vec![SocketAddr::new(ip, port)];
    }
    match (host, port).to_socket_addrs() {
        Ok(it) => it.collect(),
        Err(_) => Vec::new(),
    }
}

/// TCP 连上再发一个最小 HTTP 请求，看 `/api/ping` 是不是 200。
#[tauri::command]
pub async fn probe_host(host: String, port: u16) -> ProbeResult {
    tauri::async_runtime::spawn_blocking(move || probe_blocking(&host, port))
        .await
        .unwrap_or(ProbeResult {
            ok: false,
            status: None,
            error: "内部错误".into(),
        })
}

fn probe_blocking(host: &str, port: u16) -> ProbeResult {
    let host = host.trim();
    let addrs = resolve(host, port);
    if addrs.is_empty() {
        return ProbeResult {
            ok: false,
            status: None,
            error: "地址解析不了".into(),
        };
    }
    let mut last_err = String::from("连不上");
    for addr in addrs {
        match TcpStream::connect_timeout(&addr, Duration::from_millis(2500)) {
            Ok(mut s) => {
                let _ = s.set_read_timeout(Some(Duration::from_millis(2500)));
                let _ = s.set_write_timeout(Some(Duration::from_millis(2500)));
                let req =
                    format!("GET /api/ping HTTP/1.0\r\nHost: {host}\r\nConnection: close\r\n\r\n");
                if s.write_all(req.as_bytes()).is_err() {
                    last_err = "连上了但发不出请求".into();
                    continue;
                }
                let mut buf = [0u8; 256];
                let n = s.read(&mut buf).unwrap_or(0);
                let text = String::from_utf8_lossy(&buf[..n]);
                let status = text
                    .lines()
                    .next()
                    .and_then(|l| l.split_whitespace().nth(1))
                    .and_then(|c| c.parse::<u16>().ok());
                let ok = status == Some(200);
                return ProbeResult {
                    ok,
                    status,
                    error: if ok {
                        String::new()
                    } else {
                        "对方不是墨山中台（或端口不对）".into()
                    },
                };
            }
            Err(e) => last_err = format!("{e}"),
        }
    }
    ProbeResult {
        ok: false,
        status: None,
        error: last_err,
    }
}

/// 在局域网里广播找桌面机；桌面端的发现应答只给地址与端口，不含令牌。
#[tauri::command]
pub async fn discover_hosts(timeout_ms: Option<u64>) -> Vec<Discovered> {
    let ms = timeout_ms.unwrap_or(1800).clamp(300, 6000);
    tauri::async_runtime::spawn_blocking(move || discover_blocking(ms))
        .await
        .unwrap_or_default()
}

fn discover_blocking(timeout_ms: u64) -> Vec<Discovered> {
    let sock = match UdpSocket::bind("0.0.0.0:0") {
        Ok(s) => s,
        Err(_) => return Vec::new(),
    };
    let _ = sock.set_broadcast(true);
    let _ = sock.set_read_timeout(Some(Duration::from_millis(150)));

    // 255.255.255.255 之外再按本机 /24 广播地址发一份：有些路由/ROM 会吞掉受限广播。
    let mut targets: Vec<SocketAddr> = vec![SocketAddr::new(
        IpAddr::V4(Ipv4Addr::BROADCAST),
        DISCOVERY_PORT,
    )];
    if let Some(IpAddr::V4(ip)) = local_ipv4() {
        let o = ip.octets();
        targets.push(SocketAddr::new(
            IpAddr::V4(Ipv4Addr::new(o[0], o[1], o[2], 255)),
            DISCOVERY_PORT,
        ));
    }
    for t in &targets {
        let _ = sock.send_to(DISCOVERY_MAGIC.as_bytes(), t);
    }

    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    let mut found: Vec<Discovered> = Vec::new();
    let mut buf = [0u8; 1024];
    while Instant::now() < deadline {
        match sock.recv_from(&mut buf) {
            Ok((n, src)) => {
                let Ok(v) = serde_json::from_slice::<serde_json::Value>(&buf[..n]) else {
                    continue;
                };
                if v.get("app").and_then(|x| x.as_str()) != Some("moshan") {
                    continue;
                }
                let name = v
                    .get("name")
                    .and_then(|x| x.as_str())
                    .unwrap_or("墨山桌面机")
                    .to_string();
                let hosts: Vec<String> = v
                    .get("hosts")
                    .and_then(|x| x.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|h| h.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                if hosts.is_empty() || found.iter().any(|f| f.hosts == hosts) {
                    continue;
                }
                found.push(Discovered {
                    name,
                    hosts,
                    ip: src.ip().to_string(),
                });
            }
            Err(_) => continue,
        }
    }
    found
}

fn local_ipv4() -> Option<IpAddr> {
    // UDP connect 不发包，只让系统选出本机出口网卡（Wi-Fi 下就是局域网地址）。
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("223.5.5.5:80").ok()?;
    let ip = s.local_addr().ok()?.ip();
    if ip.is_loopback() || ip.is_unspecified() {
        None
    } else {
        Some(ip)
    }
}

/// 用原生导航进入口袋页（`http://<桌面机>:<端口>/?k=<令牌>`）。
///
/// 比页面里 `location.replace` 稳：Android WebView 的 `shouldOverrideUrlLoading` 可能把
/// 跨源导航交给壳的导航策略，而原生 `loadUrl` 直接走 WebView，不经过那一层。
#[tauri::command]
pub fn open_remote(app: tauri::AppHandle, url: String) -> Result<(), String> {
    let parsed = url
        .parse::<tauri::Url>()
        .map_err(|e| format!("地址不对：{e}"))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err("只允许打开 http/https 地址".into());
    }
    let win = app
        .get_webview_window("main")
        .ok_or_else(|| "窗口不在".to_string())?;
    win.navigate(parsed).map_err(|e| e.to_string())
}
