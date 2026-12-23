// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：给手机配对提供「桌面端」这一半 ——
//   1) 在状态目录（config.json 旁边）写 connect-qr.png / connect-qr.txt：
//      二维码内容是一条 `moshan://pair?h=<host:port,...>&k=<token>`，App 扫了直接连；
//   2) 起一个 UDP 应答线程（5354），App 启动时广播 `MOSHAN_DISCOVER` 就能找到局域网里的桌面机。
// 不做：发现应答里**不带令牌**（局域网广播谁都能听），令牌只走二维码或用户手填一次。

use qrcodegen::{QrCode, QrCodeEcc};
use std::io::Write;
use std::net::UdpSocket;
use std::path::Path;
use std::time::Duration;

/// 局域网发现用的 UDP 端口（5353 是 mDNS，避开）。
pub const DISCOVERY_PORT: u16 = 5354;
const DISCOVERY_MAGIC: &str = "MOSHAN_DISCOVER";

/// 配对链接：`h` 是逗号分隔的 `host:port`（App 逐个试通，先局域网后 Tailscale），`k` 是访问令牌。
pub fn pair_uri(hosts: &[String], token: &str) -> String {
    format!("moshan://pair?h={}&k={}", hosts.join(","), pct(token))
}

/// 只对会破坏 URL 的字符做转义；`host:port,host:port` 原样保留。
fn pct(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn crc32(data: &[u8]) -> u32 {
    let mut c = 0xFFFF_FFFFu32;
    for &b in data {
        c ^= b as u32;
        for _ in 0..8 {
            c = if c & 1 != 0 {
                (c >> 1) ^ 0xEDB8_8320
            } else {
                c >> 1
            };
        }
    }
    !c
}

fn chunk(out: &mut Vec<u8>, kind: &[u8; 4], data: &[u8]) {
    out.extend_from_slice(&(data.len() as u32).to_be_bytes());
    out.extend_from_slice(kind);
    out.extend_from_slice(data);
    let mut crc_in = Vec::with_capacity(4 + data.len());
    crc_in.extend_from_slice(kind);
    crc_in.extend_from_slice(data);
    out.extend_from_slice(&crc32(&crc_in).to_be_bytes());
}

/// 把二维码矩阵画成 8 位灰度 PNG（白底黑块，四周留 `border` 个模块的静区）。
///
/// 不引图像库：PNG 只需要 IHDR/IDAT/IEND 三块，zlib 用已有的 `flate2`，CRC32 自己算。
pub fn qr_png(text: &str, scale: usize, border: usize) -> Result<Vec<u8>, String> {
    let qr = QrCode::encode_text(text, QrCodeEcc::Medium)
        .map_err(|e| format!("二维码编码失败：{e}"))?;
    let n = qr.size() as usize;
    let dim = (n + border * 2) * scale;
    let mut raw = Vec::with_capacity(dim * (dim + 1));
    for y in 0..dim {
        raw.push(0); // 过滤类型 0（None）
        let my = y / scale;
        for x in 0..dim {
            let mx = x / scale;
            let dark = mx >= border
                && my >= border
                && qr.get_module((mx - border) as i32, (my - border) as i32);
            raw.push(if dark { 0 } else { 255 });
        }
    }
    let mut enc = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    enc.write_all(&raw).map_err(|e| e.to_string())?;
    let idat = enc.finish().map_err(|e| e.to_string())?;
    let mut out = Vec::new();
    out.extend_from_slice(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]);
    let mut ihdr = Vec::new();
    ihdr.extend_from_slice(&(dim as u32).to_be_bytes());
    ihdr.extend_from_slice(&(dim as u32).to_be_bytes());
    ihdr.extend_from_slice(&[8, 0, 0, 0, 0]); // 8bit 灰度、无隔行
    chunk(&mut out, b"IHDR", &ihdr);
    chunk(&mut out, b"IDAT", &idat);
    chunk(&mut out, b"IEND", &[]);
    Ok(out)
}

/// 在 config.json 旁边写连接二维码 + 一份纯文本地址（方便手动抄 / 直接点开）。
pub fn write_qr_files(state_dir: &Path, hosts: &[String], token: &str) {
    if hosts.is_empty() {
        return;
    }
    let uri = pair_uri(hosts, token);
    match qr_png(&uri, 8, 4) {
        Ok(png) => {
            let p = state_dir.join("connect-qr.png");
            match std::fs::write(&p, png) {
                Ok(_) => eprintln!(
                    "[配对] 连接二维码 {}（手机 App 里点「扫码连接」）",
                    p.display()
                ),
                Err(e) => eprintln!("[配对] 写 {} 失败：{e}", p.display()),
            }
        }
        Err(e) => eprintln!("[配对] {e}"),
    }
    let mut txt = String::from("墨山口袋 · 手机连接方式\n\n");
    txt.push_str("App：打开后点「扫码连接」，选这张二维码：connect-qr.png\n\n");
    txt.push_str("也可以手动填写：\n");
    for h in hosts {
        let (host, port) = h.split_once(':').unwrap_or((h.as_str(), "8322"));
        txt.push_str(&format!("  桌面机地址 {host}\n  端口 {port}\n"));
    }
    txt.push_str(&format!("  访问令牌 {token}\n\n"));
    txt.push_str("或者直接用手机浏览器打开：\n");
    for h in hosts {
        txt.push_str(&format!("  http://{h}/?k={token}\n"));
    }
    let _ = std::fs::write(state_dir.join("connect-qr.txt"), txt);
}

/// 桌面机名字：发现列表里给用户看，区分多台机器。
pub fn machine_name() -> String {
    for k in ["HOSTNAME", "COMPUTERNAME"] {
        if let Ok(v) = std::env::var(k) {
            let v = v.trim().to_string();
            if !v.is_empty() {
                return v;
            }
        }
    }
    if let Ok(o) = std::process::Command::new("hostname").output() {
        let v = String::from_utf8_lossy(&o.stdout).trim().to_string();
        if !v.is_empty() {
            return v;
        }
    }
    "Moshan 桌面机".to_string()
}

/// 起 UDP 发现应答线程。`hosts` 里是实际绑上的明文口（`ip:port`，局域网在前、Tailscale 在后）。
pub fn spawn_discovery(hosts: Vec<String>, name: String) {
    if hosts.is_empty() {
        return;
    }
    std::thread::spawn(move || {
        let sock = match UdpSocket::bind(("0.0.0.0", DISCOVERY_PORT)) {
            Ok(s) => s,
            Err(e) => {
                eprintln!(
                    "[配对] 发现端口 UDP {DISCOVERY_PORT} 绑定失败（{e}），App 自动发现不可用"
                );
                return;
            }
        };
        let _ = sock.set_read_timeout(Some(Duration::from_secs(2)));
        let payload = serde_json::json!({
            "app": "moshan",
            "name": name,
            "hosts": hosts,
        })
        .to_string();
        let mut buf = [0u8; 256];
        loop {
            match sock.recv_from(&mut buf) {
                Ok((n, src)) => {
                    let msg = String::from_utf8_lossy(&buf[..n]);
                    if msg.trim().starts_with(DISCOVERY_MAGIC) {
                        let _ = sock.send_to(payload.as_bytes(), src);
                    }
                }
                Err(_) => continue,
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pair_uri_keeps_hosts_and_token() {
        let u = pair_uri(
            &["192.168.0.115:8322".into(), "100.117.132.25:8322".into()],
            "abc_DEF-123",
        );
        assert_eq!(
            u,
            "moshan://pair?h=192.168.0.115:8322,100.117.132.25:8322&k=abc_DEF-123"
        );
    }

    #[test]
    fn discovery_replies_with_hosts() {
        spawn_discovery(vec!["192.168.0.115:8322".into()], "test-box".into());
        std::thread::sleep(Duration::from_millis(200));
        let s = UdpSocket::bind("127.0.0.1:0").unwrap();
        s.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        s.send_to(DISCOVERY_MAGIC.as_bytes(), ("127.0.0.1", DISCOVERY_PORT))
            .unwrap();
        let mut buf = [0u8; 512];
        let (n, _) = s.recv_from(&mut buf).unwrap();
        let v: serde_json::Value = serde_json::from_slice(&buf[..n]).unwrap();
        assert_eq!(v["app"], "moshan");
        assert_eq!(v["name"], "test-box");
        assert_eq!(v["hosts"][0], "192.168.0.115:8322");
    }

    #[test]
    fn png_has_signature_and_ihdr() {
        let png = qr_png("moshan://pair?h=127.0.0.1:8322&k=x", 4, 2).unwrap();
        assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]);
        assert_eq!(&png[12..16], b"IHDR");
        let w = u32::from_be_bytes([png[16], png[17], png[18], png[19]]);
        let h = u32::from_be_bytes([png[20], png[21], png[22], png[23]]);
        assert_eq!(w, h);
        assert!(w > 40);
    }
}
