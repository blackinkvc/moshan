// SPDX-License-Identifier: MIT OR Apache-2.0
#![allow(unreachable_code)]
// 职责：sysinfo.rs 的第二组采集 —— 网络配置（网关/DNS）/ swap / 对外延迟 / Tailscale /
//       每核 CPU 与频率 / TCP 连接数 / 磁盘 IO 与 inode / NTP / 系统更新。
// 口径：三平台同名字段；读不到一律 null / 空数组，不编值。慢命令（ping、系统更新）走
//       后台线程刷新 + TTL，调用方拿旧值或 null，不阻塞 /api/overview。

use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use super::platform;
use super::util::{round1, round2};

fn cached(
    slot: &Mutex<Option<(Instant, Value)>>,
    ttl_secs: u64,
    f: impl FnOnce() -> Value,
) -> Value {
    if let Ok(g) = slot.lock() {
        if let Some((t, v)) = g.as_ref() {
            if t.elapsed() < Duration::from_secs(ttl_secs) {
                return v.clone();
            }
        }
    }
    let v = f();
    if let Ok(mut g) = slot.lock() {
        *g = Some((Instant::now(), v.clone()));
    }
    v
}

/// 慢采集：缓存新鲜就直接回；过期/没有就在后台线程重算并立即返回旧值（或 null）。
fn cached_bg(
    slot: &'static Mutex<Option<(Instant, Value)>>,
    busy: &'static AtomicBool,
    ttl_secs: u64,
    f: fn() -> Value,
) -> Value {
    let old = |slot: &'static Mutex<Option<(Instant, Value)>>| -> Value {
        slot.lock()
            .ok()
            .and_then(|g| g.as_ref().map(|(_, v)| v.clone()))
            .unwrap_or(Value::Null)
    };
    let fresh = slot
        .lock()
        .ok()
        .and_then(|g| g.as_ref().map(|(t, _)| t.elapsed() < Duration::from_secs(ttl_secs)))
        .unwrap_or(false);
    if fresh {
        return old(slot);
    }
    if !busy.swap(true, Ordering::SeqCst) {
        std::thread::spawn(move || {
            let v = f();
            if let Ok(mut g) = slot.lock() {
                *g = Some((Instant::now(), v));
            }
            busy.store(false, Ordering::SeqCst);
        });
    }
    old(slot)
}

static NETCFG_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static NETCFG_BUSY: AtomicBool = AtomicBool::new(false);
static SWAP_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static SWAP_BUSY: AtomicBool = AtomicBool::new(false);
static PING_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static PING_BUSY: AtomicBool = AtomicBool::new(false);
static TS_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static TS_BUSY: AtomicBool = AtomicBool::new(false);
static CORES_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static CORES_BUSY: AtomicBool = AtomicBool::new(false);
static TCP_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static TCP_BUSY: AtomicBool = AtomicBool::new(false);
static DISKIO_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static DISKIO_BUSY: AtomicBool = AtomicBool::new(false);
static NTP_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static NTP_BUSY: AtomicBool = AtomicBool::new(false);
static UPD_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static UPD_BUSY: AtomicBool = AtomicBool::new(false);

/// Windows 上每项采集都要拉起一次 PowerShell（0.5–3 秒），同步刷新会把
/// `/api/overview` 拖到十几秒；所以在 Windows 上跟 ping 一样走后台线程 + 旧值，
/// 其它平台命令很快，维持同步刷新。
fn cached_win_bg(
    slot: &'static Mutex<Option<(Instant, Value)>>,
    busy: &'static AtomicBool,
    ttl_secs: u64,
    f: fn() -> Value,
) -> Value {
    #[cfg(windows)]
    {
        return cached_bg(slot, busy, ttl_secs, f);
    }
    #[allow(unreachable_code)]
    {
        let _ = busy;
        cached(slot, ttl_secs, f)
    }
}

/// 网络配置：`{gw, iface, dns:[...]}`。
pub fn netcfg() -> Value {
    cached_win_bg(&NETCFG_C, &NETCFG_BUSY, 300, netcfg_now)
}

/// swap / 虚拟内存：`{total_gb, used_gb, pct}`，没开 swap 回 null。
pub fn swap() -> Value {
    cached_win_bg(&SWAP_C, &SWAP_BUSY, 60, swap_now)
}

/// 对外连通与延迟：`{ok, ms, gw_ok, gw_ms}`（外网目标 223.5.5.5 + 默认网关各一发）。
pub fn ping() -> Value {
    cached_bg(&PING_C, &PING_BUSY, 60, ping_now)
}

/// Tailscale：`{state, up, ip, host}`，没装回 null。
pub fn tailscale() -> Value {
    cached_win_bg(&TS_C, &TS_BUSY, 30, ts_now)
}

/// 每核 CPU：`{items:[pct...], avg, max, freq_mhz}`。
pub fn cores() -> Value {
    cached_win_bg(&CORES_C, &CORES_BUSY, 10, cores_now)
}

/// TCP 连接：`{established, listen, total}`。
pub fn tcp() -> Value {
    cached_win_bg(&TCP_C, &TCP_BUSY, 30, tcp_now)
}

/// 磁盘 IO 与 inode：`{read_bps, write_bps, inode_pct}`。
pub fn diskio() -> Value {
    cached_win_bg(&DISKIO_C, &DISKIO_BUSY, 10, diskio_now)
}

/// NTP：`{synced, offset_ms, source, detail}`，查不到回 null。
pub fn ntp() -> Value {
    cached_bg(&NTP_C, &NTP_BUSY, 600, ntp_now)
}

/// 系统更新：`{count, items:[...], source}`；慢，后台刷新（首次调用回 null）。
pub fn updates() -> Value {
    cached_bg(&UPD_C, &UPD_BUSY, 21600, updates_now)
}

// ------------------------------------------------------------------ 公共小工具

/// 累计计数对做差分算速率（B/s）。间隔不足 1 秒给 0。
fn rate_pair(
    slot: &Mutex<Option<(Instant, f64, f64)>>,
    cur_in: f64,
    cur_out: f64,
) -> (f64, f64) {
    let now = Instant::now();
    let mut g = slot.lock().unwrap_or_else(|e| e.into_inner());
    let (r, w) = if let Some((t, a, b)) = *g {
        let dt = now.duration_since(t).as_secs_f64();
        if dt >= 1.0 {
            (
                ((cur_in - a).max(0.0) / dt),
                ((cur_out - b).max(0.0) / dt),
            )
        } else {
            (0.0, 0.0)
        }
    } else {
        (0.0, 0.0)
    };
    let refresh = match *g {
        Some((t, _, _)) => now.duration_since(t).as_secs_f64() >= 1.0,
        None => true,
    };
    if refresh {
        *g = Some((now, cur_in, cur_out));
    }
    (r, w)
}

/// 文件系统 inode 使用率（%）；Windows 或不支持时 null。
fn inode_pct(path: &str) -> Value {
    #[cfg(unix)]
    {
        if let Ok(c) = std::ffi::CString::new(path) {
            unsafe {
                let mut st: libc::statvfs = std::mem::zeroed();
                if libc::statvfs(c.as_ptr(), &mut st) == 0 {
                    let total = st.f_files as f64;
                    let free = st.f_ffree as f64;
                    if total > 0.0 {
                        return json!(round1((total - free) * 100.0 / total));
                    }
                }
            }
        }
    }
    let _ = path;
    Value::Null
}

fn parse_bytes_unit(v: f64, unit: &str) -> f64 {
    match unit {
        "K" | "k" => v / 1024.0,
        "M" | "m" => v,
        "G" | "g" => v * 1024.0,
        "T" | "t" => v * 1024.0 * 1024.0,
        _ => v,
    }
}

// ------------------------------------------------------------------ Linux

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn netcfg_now_linux() -> Value {
    let mut gw = String::new();
    let mut iface = String::new();
    if let Ok(text) = std::fs::read_to_string("/proc/net/route") {
        for ln in text.lines().skip(1) {
            let f: Vec<&str> = ln.split_whitespace().collect();
            if f.len() > 2 && f[1] == "00000000" {
                iface = f[0].to_string();
                if let Ok(v) = u32::from_str_radix(f[2], 16) {
                    gw = std::net::Ipv4Addr::from(v.swap_bytes()).to_string();
                }
                break;
            }
        }
    }
    // 优先 systemd-resolved 的 upstream（/etc/resolv.conf 常只写 127.0.0.53）
    let mut dns: Vec<String> = Vec::new();
    let mut loop_dns: Vec<String> = Vec::new();
    for p in ["/run/systemd/resolve/resolv.conf", "/etc/resolv.conf"] {
        let Ok(text) = std::fs::read_to_string(p) else { continue };
        for ln in text.lines() {
            let t = ln.trim();
            let Some(rest) = t.strip_prefix("nameserver") else { continue };
            let ip = rest.trim().split_whitespace().next().unwrap_or("");
            if ip.is_empty() {
                continue;
            }
            let target = if ip.starts_with("127.") { &mut loop_dns } else { &mut dns };
            if !target.iter().any(|x| x == ip) {
                target.push(ip.to_string());
            }
        }
        if !dns.is_empty() {
            break;
        }
    }
    if dns.is_empty() {
        dns = loop_dns;
    }
    dns.truncate(4);
    if gw.is_empty() && dns.is_empty() {
        return Value::Null;
    }
    json!({"gw": gw, "iface": iface, "dns": dns})
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn swap_now_linux() -> Value {
    let Ok(text) = std::fs::read_to_string("/proc/meminfo") else {
        return Value::Null;
    };
    let (mut total_kb, mut free_kb) = (0.0f64, 0.0f64);
    for ln in text.lines() {
        if let Some(v) = ln.strip_prefix("SwapTotal:") {
            total_kb = v.trim().split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0.0);
        } else if let Some(v) = ln.strip_prefix("SwapFree:") {
            free_kb = v.trim().split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0.0);
        }
    }
    if total_kb <= 0.0 {
        return Value::Null;
    }
    let total_gb = total_kb / 1048576.0;
    let used_gb = (total_kb - free_kb).max(0.0) / 1048576.0;
    json!({
        "total_gb": round2(total_gb),
        "used_gb": round2(used_gb),
        "pct": round1(used_gb * 100.0 / total_gb),
    })
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn tcp_now_linux() -> Value {
    let (mut est, mut listen, mut total) = (0i64, 0i64, 0i64);
    for p in ["/proc/net/tcp", "/proc/net/tcp6"] {
        let Ok(text) = std::fs::read_to_string(p) else { continue };
        for ln in text.lines().skip(1) {
            let f: Vec<&str> = ln.split_whitespace().collect();
            if f.len() < 4 {
                continue;
            }
            total += 1;
            match f[3] {
                "01" => est += 1,
                "0A" => listen += 1,
                _ => {}
            }
        }
    }
    json!({"established": est, "listen": listen, "total": total})
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn diskio_now_linux() -> Value {
    static LAST: Mutex<Option<(Instant, f64, f64)>> = Mutex::new(None);
    let (mut rb, mut wb) = (0f64, 0f64);
    if let Ok(text) = std::fs::read_to_string("/proc/diskstats") {
        for ln in text.lines() {
            let f: Vec<&str> = ln.split_whitespace().collect();
            if f.len() < 10 {
                continue;
            }
            // 只算整盘（/sys/block/<name> 存在）；分区会重复计入
            if !std::path::Path::new(&format!("/sys/block/{}", f[2])).exists() {
                continue;
            }
            let sr: f64 = f[5].parse().unwrap_or(0.0);
            let sw: f64 = f[9].parse().unwrap_or(0.0);
            rb += sr * 512.0;
            wb += sw * 512.0;
        }
    }
    let (r, w) = rate_pair(&LAST, rb, wb);
    json!({
        "read_bps": round1(r),
        "write_bps": round1(w),
        "inode_pct": inode_pct("/"),
    })
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn ntp_now_linux() -> Value {
    let out = platform::run_cmd(
        &["timedatectl", "show", "-p", "NTPSynchronized", "-p", "NTP"],
        Duration::from_secs(3),
    );
    let mut synced: Option<bool> = None;
    let mut ntp = String::new();
    for ln in out.lines() {
        let t = ln.trim();
        if let Some(v) = t.strip_prefix("NTPSynchronized=") {
            synced = Some(v.trim() == "yes");
        } else if let Some(v) = t.strip_prefix("NTP=") {
            ntp = v.trim().to_string();
        }
    }
    let Some(s) = synced else { return Value::Null };
    json!({"synced": s, "offset_ms": null, "source": "timedatectl", "detail": ntp})
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn updates_now_linux() -> Value {
    let out = platform::run_cmd(&["apt", "list", "--upgradable"], Duration::from_secs(25));
    if out.trim().is_empty() {
        return Value::Null;
    }
    let mut items: Vec<String> = Vec::new();
    for ln in out.lines() {
        let t = ln.trim();
        if !t.contains('/') || !t.contains("upgradable") {
            continue;
        }
        let name = t.split('/').next().unwrap_or("").trim().to_string();
        if !name.is_empty() && !items.contains(&name) {
            items.push(name);
        }
    }
    let count = items.len() as i64;
    items.truncate(20);
    json!({"count": count, "items": items, "source": "apt"})
}

// ------------------------------------------------------------------ macOS

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn netcfg_now_mac() -> Value {
    let out = platform::run_cmd(&["/sbin/route", "-n", "get", "default"], Duration::from_secs(2));
    let (mut gw, mut iface) = (String::new(), String::new());
    for ln in out.lines() {
        let t = ln.trim();
        if let Some(v) = t.strip_prefix("gateway:") {
            gw = v.trim().to_string();
        } else if let Some(v) = t.strip_prefix("interface:") {
            iface = v.trim().to_string();
        }
    }
    let sc = platform::run_cmd(&["/usr/sbin/scutil", "--dns"], Duration::from_secs(3));
    let mut dns: Vec<String> = Vec::new();
    for ln in sc.lines() {
        let t = ln.trim();
        if let Some(rest) = t.strip_prefix("nameserver[") {
            if let Some((_, v)) = rest.split_once(':') {
                let ip = v.trim();
                if !ip.is_empty() && !ip.contains(':') && !dns.iter().any(|x| x == ip) {
                    dns.push(ip.to_string());
                }
            }
        }
        if dns.len() >= 4 {
            break;
        }
    }
    if gw.is_empty() && dns.is_empty() {
        return Value::Null;
    }
    json!({"gw": gw, "iface": iface, "dns": dns})
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn swap_now_mac() -> Value {
    let out = platform::run_cmd(&["/usr/sbin/sysctl", "-n", "vm.swapusage"], Duration::from_secs(2));
    let re = match regex::Regex::new(r"total = ([\d.]+)([KMGT])[A-Za-z]*\s+used = ([\d.]+)([KMGT])") {
        Ok(r) => r,
        Err(_) => return Value::Null,
    };
    let Some(c) = re.captures(&out) else { return Value::Null };
    let total_mb = parse_bytes_unit(
        c.get(1).and_then(|m| m.as_str().parse::<f64>().ok()).unwrap_or(0.0),
        c.get(2).map(|m| m.as_str()).unwrap_or("M"),
    );
    let used_mb = parse_bytes_unit(
        c.get(3).and_then(|m| m.as_str().parse::<f64>().ok()).unwrap_or(0.0),
        c.get(4).map(|m| m.as_str()).unwrap_or("M"),
    );
    if total_mb <= 0.0 {
        return Value::Null;
    }
    json!({
        "total_gb": round2(total_mb / 1024.0),
        "used_gb": round2(used_mb / 1024.0),
        "pct": round1(used_mb * 100.0 / total_mb),
    })
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn tcp_now_mac() -> Value {
    // app 进程里 `netstat -an` 看不到 Internet 段（sysctl 被拒，只回 UNIX 套接字），
    // 改走 lsof：能列出本机 TCP 且带状态列。
    let out = platform::run_cmd(&["/usr/sbin/lsof", "-nP", "-iTCP"], Duration::from_secs(6));
    let (mut est, mut listen, mut total) = (0i64, 0i64, 0i64);
    for ln in out.lines().skip(1) {
        if !ln.contains(" TCP ") {
            continue;
        }
        total += 1;
        if ln.contains("(ESTABLISHED)") {
            est += 1;
        } else if ln.contains("(LISTEN)") {
            listen += 1;
        }
    }
    json!({"established": est, "listen": listen, "total": total})
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn diskio_now_mac() -> Value {
    static LAST: Mutex<Option<(Instant, f64, f64)>> = Mutex::new(None);
    // ioreg 里的块设备统计（Bytes (Read)/(Write)）是累计值，快且不阻塞
    let out = platform::run_cmd(
        &["/usr/sbin/ioreg", "-r", "-c", "IOBlockStorageDriver", "-d", "1", "-w0"],
        Duration::from_secs(3),
    );
    let re = match regex::Regex::new(r#""Bytes \((Read|Write)\)"=(\d+)"#) {
        Ok(r) => r,
        Err(_) => return Value::Null,
    };
    let (mut rb, mut wb) = (0f64, 0f64);
    for c in re.captures_iter(&out) {
        let kind = c.get(1).map(|m| m.as_str()).unwrap_or("");
        let val = c.get(2).and_then(|m| m.as_str().parse::<f64>().ok()).unwrap_or(0.0);
        if kind == "Read" {
            rb += val;
        } else {
            wb += val;
        }
    }
    let (r, w) = rate_pair(&LAST, rb, wb);
    json!({
        "read_bps": round1(r),
        "write_bps": round1(w),
        "inode_pct": inode_pct("/"),
    })
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn ntp_now_mac() -> Value {
    // macOS 没有免 sudo 的 timed 状态查询；用 sntp 对时看 offset（失败回 null）
    let re = match regex::Regex::new(r"(?m)^\s*([+-]?[\d.]+)\s+\+/-") {
        Ok(r) => r,
        Err(_) => return Value::Null,
    };
    for server in ["time.apple.com", "ntp.aliyun.com", "pool.ntp.org"] {
        let out = platform::run_cmd(&["/usr/bin/sntp", "-t", "2", server], Duration::from_secs(5));
        if let Some(c) = re.captures(&out) {
            let sec = c.get(1).and_then(|m| m.as_str().parse::<f64>().ok()).unwrap_or(0.0);
            return json!({
                "synced": true,
                "offset_ms": round1(sec * 1000.0),
                "source": "sntp",
                "detail": server,
            });
        }
    }
    Value::Null
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn updates_now_mac() -> Value {
    let out = platform::run_cmd(&["/usr/sbin/softwareupdate", "--list"], Duration::from_secs(90));
    if out.trim().is_empty() {
        return Value::Null;
    }
    let mut items: Vec<String> = Vec::new();
    for ln in out.lines() {
        let t = ln.trim();
        if let Some(v) = t.strip_prefix("* Label:") {
            let name = v.trim().to_string();
            if !name.is_empty() {
                items.push(name);
            }
        }
    }
    if items.is_empty() && !out.contains("No new software") && !out.contains("No updates") {
        return Value::Null;
    }
    let count = items.len() as i64;
    items.truncate(20);
    json!({"count": count, "items": items, "source": "softwareupdate"})
}

// ------------------------------------------------------------------ Windows

#[cfg(any(windows, feature = "sim_windows"))]
fn netcfg_now_win() -> Value {
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
$gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1;
$dns = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } | Select-Object -First 1;
if ($gw -or $dns) { "{0}`t{1}`t{2}" -f $gw.NextHop, $gw.InterfaceAlias, (($dns.ServerAddresses) -join ',') }"#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(8),
    );
    let ln = out.lines().map(|x| x.trim()).find(|x| !x.is_empty()).unwrap_or("");
    if ln.is_empty() {
        return Value::Null;
    }
    let f: Vec<&str> = ln.split('\t').collect();
    let gw = f.first().copied().unwrap_or("").trim().to_string();
    let iface = f.get(1).copied().unwrap_or("").trim().to_string();
    let dns: Vec<String> = f
        .get(2)
        .copied()
        .unwrap_or("")
        .split(',')
        .map(|x| x.trim().to_string())
        .filter(|x| !x.is_empty())
        .collect();
    json!({"gw": gw, "iface": iface, "dns": dns})
}

#[cfg(any(windows, feature = "sim_windows"))]
fn swap_now_win() -> Value {
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
$p = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue);
$t = ($p | Measure-Object -Property AllocatedBaseSize -Sum).Sum;
$u = ($p | Measure-Object -Property CurrentUsage -Sum).Sum;
if ($t) { "{0}`t{1}" -f $t, $u }"#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(8),
    );
    let f: Vec<&str> = out.split_whitespace().collect();
    if f.len() < 2 {
        return Value::Null;
    }
    let total_mb: f64 = f[0].parse().unwrap_or(0.0);
    let used_mb: f64 = f[1].parse().unwrap_or(0.0);
    if total_mb <= 0.0 {
        return Value::Null;
    }
    json!({
        "total_gb": round2(total_mb / 1024.0),
        "used_gb": round2(used_mb / 1024.0),
        "pct": round1(used_mb * 100.0 / total_mb),
    })
}

#[cfg(any(windows, feature = "sim_windows"))]
fn tcp_now_win() -> Value {
    let out = platform::run_cmd(&["netstat", "-ano", "-p", "tcp"], Duration::from_secs(5));
    let (mut est, mut listen, mut total) = (0i64, 0i64, 0i64);
    for ln in out.lines() {
        let t = ln.trim();
        if !t.starts_with("TCP") {
            continue;
        }
        total += 1;
        if t.contains("ESTABLISHED") {
            est += 1;
        } else if t.contains("LISTENING") {
            listen += 1;
        }
    }
    json!({"established": est, "listen": listen, "total": total})
}

#[cfg(any(windows, feature = "sim_windows"))]
fn cores_now_win() -> Value {
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
$p = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '_Total' } | Sort-Object { [int]$_.Name };
$c = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1;
"{0}`t{1}" -f (($p | ForEach-Object { [string]$_.PercentProcessorTime }) -join ','), $c.CurrentClockSpeed"#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(8),
    );
    let ln = out.lines().map(|x| x.trim()).find(|x| !x.is_empty()).unwrap_or("");
    if ln.is_empty() {
        return Value::Null;
    }
    let f: Vec<&str> = ln.split('\t').collect();
    let items: Vec<f64> = f
        .first()
        .copied()
        .unwrap_or("")
        .split(',')
        .filter_map(|x| x.trim().parse::<f64>().ok())
        .collect();
    if items.is_empty() {
        return Value::Null;
    }
    let freq: Option<f64> = f.get(1).and_then(|x| x.trim().parse::<f64>().ok()).filter(|v| *v > 0.0);
    make_cores(&items, freq)
}

#[cfg(any(windows, feature = "sim_windows"))]
fn diskio_now_win() -> Value {
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
$d = Get-CimInstance Win32_PerfFormattedData_PerfDisk_LogicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq '_Total' } | Select-Object -First 1;
if ($d) { "{0}`t{1}" -f $d.DiskReadBytesPersec, $d.DiskWriteBytesPersec }"#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(8),
    );
    let f: Vec<&str> = out.split_whitespace().collect();
    if f.len() < 2 {
        return Value::Null;
    }
    json!({
        "read_bps": f[0].parse::<f64>().map(round1).unwrap_or(0.0),
        "write_bps": f[1].parse::<f64>().map(round1).unwrap_or(0.0),
        "inode_pct": Value::Null,
    })
}

#[cfg(any(windows, feature = "sim_windows"))]
fn ntp_now_win() -> Value {
    // w32tm 按系统 OEM 代码页（936）输出；用 GBK 解码后再以 UTF-8 吐给 Rust
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
$old = [Console]::OutputEncoding;
try { [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(936) } catch {}
$o = & w32tm /query /status 2>&1;
[Console]::OutputEncoding = $old;
$o -join "`n""#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(6),
    );
    let (mut src, mut last) = (String::new(), String::new());
    for ln in out.lines() {
        let t = ln.trim();
        let Some((k, v)) = t.split_once(':') else { continue };
        let (k, v) = (k.trim(), v.trim());
        if k == "源" || k.eq_ignore_ascii_case("Source") {
            src = v.to_string();
        }
        if k.contains("上次成功同步") || k.to_lowercase().contains("last successful sync") {
            last = v.to_string();
        }
    }
    if src.is_empty() && last.is_empty() {
        return Value::Null;
    }
    let has_time = last.chars().any(|c| c.is_ascii_digit())
        && (last.contains('/') || last.contains('-') || last.contains(':'));
    let synced = has_time && !src.is_empty() && !src.to_lowercase().contains("local cmos");
    json!({"synced": synced, "offset_ms": null, "source": "w32tm", "detail": src})
}

#[cfg(any(windows, feature = "sim_windows"))]
fn updates_now_win() -> Value {
    let ps = r#"[Console]::OutputEncoding=[Text.Encoding]::UTF8;
try {
  $s = New-Object -ComObject Microsoft.Update.Session;
  $sr = $s.CreateUpdateSearcher();
  $r = $sr.Search("IsInstalled=0 and Type='Software'");
  $t = @(); foreach ($u in $r.Updates) { $t += $u.Title }
  "{0}`t{1}" -f $r.Updates.Count, ($t -join ' || ')
} catch { "ERR`t" + $_.Exception.Message }"#;
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(60),
    );
    let ln = out.lines().map(|x| x.trim()).find(|x| !x.is_empty()).unwrap_or("");
    if ln.is_empty() || ln.starts_with("ERR") {
        return Value::Null;
    }
    let (cnt, rest) = ln.split_once('\t').unwrap_or((ln, ""));
    let count: i64 = cnt.trim().parse().unwrap_or(0);
    let mut items: Vec<String> = rest
        .split(" || ")
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    items.truncate(20);
    json!({"count": count, "items": items, "source": "wu"})
}

// ------------------------------------------------------------------ 跨平台门面

fn ping_one(target: &str) -> (bool, Option<f64>) {
    let out: String;
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        out = platform::run_cmd(
            &["ping", "-n", "1", "-w", "1500", target],
            Duration::from_secs(3),
        );
    }
    #[cfg(all(not(windows), not(feature = "sim_windows"), any(target_os = "linux", feature = "sim_linux")))]
    {
        out = platform::run_cmd(
            &["ping", "-c", "1", "-W", "1", "-n", target],
            Duration::from_secs(3),
        );
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        out = platform::run_cmd(
            &["/sbin/ping", "-c", "1", "-t", "1", "-n", target],
            Duration::from_secs(3),
        );
    }
    let re = regex::Regex::new(r"[=<]\s*(\d+(?:\.\d+)?)\s*ms").ok();
    if let Some(c) = re.and_then(|r| r.captures(&out)) {
        let ms = c.get(1).and_then(|m| m.as_str().parse::<f64>().ok());
        return (true, ms);
    }
    (false, None)
}

fn ping_now() -> Value {
    let (ok, ms) = ping_one("223.5.5.5");
    // ping 本身就在后台线程里跑；Windows 上直接现取 netcfg，别被异步缓存挡成空网关。
    #[cfg(windows)]
    let cfg = netcfg_now();
    #[cfg(not(windows))]
    let cfg = netcfg();
    let gw = cfg.get("gw").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let (gw_ok, gw_ms) = if gw.is_empty() {
        (Value::Null, Value::Null)
    } else {
        let (o, m) = ping_one(&gw);
        (json!(o), m.map(round1).map(|v| json!(v)).unwrap_or(Value::Null))
    };
    json!({
        "ok": ok,
        "ms": ms.map(round1).map(|v| json!(v)).unwrap_or(Value::Null),
        "gw_ok": gw_ok,
        "gw_ms": gw_ms,
        "target": "223.5.5.5",
    })
}

fn ts_bin() -> String {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        let p = r"C:\Program Files\Tailscale\tailscale.exe";
        if std::path::Path::new(p).exists() {
            return p.to_string();
        }
    }
    #[cfg(all(not(windows), not(feature = "sim_windows")))]
    {
        for p in [
            "/usr/local/bin/tailscale",
            "/opt/homebrew/bin/tailscale",
            "/usr/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        ] {
            if std::path::Path::new(p).exists() {
                return p.to_string();
            }
        }
    }
    "tailscale".to_string()
}

fn ts_now() -> Value {
    let bin = ts_bin();
    let out = platform::run_cmd(&[bin.as_str(), "status", "--json"], Duration::from_secs(4));
    let Some(start) = out.find('{') else { return Value::Null };
    let Ok(v) = serde_json::from_str::<Value>(&out[start..]) else {
        return Value::Null;
    };
    let state = v.get("BackendState").and_then(|x| x.as_str()).unwrap_or("").to_string();
    let selfv = v.get("Self").cloned().unwrap_or(Value::Null);
    let mut ip = String::new();
    if let Some(arr) = selfv.get("TailscaleIPs").and_then(|x| x.as_array()) {
        // 优先 IPv4（100.x），没有就取第一个
        let pick = arr
            .iter()
            .filter_map(|x| x.as_str())
            .find(|s| !s.contains(':'))
            .or_else(|| arr.first().and_then(|x| x.as_str()));
        if let Some(p) = pick {
            ip = p.to_string();
        }
    }
    let host = selfv.get("HostName").and_then(|x| x.as_str()).unwrap_or("").to_string();
    json!({"state": state, "up": state == "Running", "ip": ip, "host": host})
}

fn make_cores(items: &[f64], freq_mhz: Option<f64>) -> Value {
    let vals: Vec<Value> = items.iter().map(|v| json!(round1(*v))).collect();
    let n = items.len() as f64;
    let avg = if n > 0.0 { round1(items.iter().sum::<f64>() / n) } else { 0.0 };
    let mx = items.iter().cloned().fold(0.0f64, f64::max);
    json!({
        "items": vals,
        "avg": avg,
        "max": round1(mx),
        "freq_mhz": freq_mhz.map(|v| json!(v.round() as i64)).unwrap_or(Value::Null),
    })
}

fn cpu_each_ticks() -> Vec<(u64, u64)> {
    platform::cpu_ticks_each()
}

fn cores_now_linux_mac() -> Value {
    static LAST: Mutex<Vec<(u64, u64)>> = Mutex::new(Vec::new());
    let mut cur = cpu_each_ticks();
    if cur.is_empty() {
        return Value::Null;
    }
    let prev = LAST.lock().map(|g| g.clone()).unwrap_or_default();
    if prev.len() != cur.len() || prev == cur {
        // 没有可比的上一份：隔 150ms 再采一次（只在首轮/核数变化时发生）
        std::thread::sleep(Duration::from_millis(150));
        let cur2 = cpu_each_ticks();
        if cur2.len() != cur.len() {
            return Value::Null;
        }
        let pcts = delta_pcts(&cur, &cur2);
        if let Ok(mut g) = LAST.lock() {
            *g = cur2.clone();
        }
        return make_cores(&pcts, freq_now());
    }
    let pcts = delta_pcts(&prev, &cur);
    if let Ok(mut g) = LAST.lock() {
        *g = std::mem::take(&mut cur);
    }
    make_cores(&pcts, freq_now())
}

fn delta_pcts(prev: &[(u64, u64)], cur: &[(u64, u64)]) -> Vec<f64> {
    cur.iter()
        .enumerate()
        .map(|(i, (tot, idle))| {
            if let Some((pt, pi)) = prev.get(i) {
                let dt = tot.saturating_sub(*pt) as f64;
                let di = idle.saturating_sub(*pi) as f64;
                if dt > 0.0 {
                    ((dt - di) * 100.0 / dt).clamp(0.0, 100.0)
                } else {
                    0.0
                }
            } else {
                0.0
            }
        })
        .collect()
}

fn freq_now() -> Option<f64> {
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        if let Ok(t) = std::fs::read_to_string("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq") {
            if let Ok(khz) = t.trim().parse::<f64>() {
                if khz > 0.0 {
                    return Some(khz / 1000.0);
                }
            }
        }
        if let Ok(t) = std::fs::read_to_string("/proc/cpuinfo") {
            for ln in t.lines() {
                if let Some((k, v)) = ln.split_once(':') {
                    if k.trim() == "cpu MHz" {
                        if let Ok(mhz) = v.trim().parse::<f64>() {
                            if mhz > 0.0 {
                                return Some(mhz);
                            }
                        }
                    }
                }
            }
        }
    }
    None
}

fn netcfg_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return netcfg_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return netcfg_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return netcfg_now_mac();
    }
    Value::Null
}

fn swap_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return swap_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return swap_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return swap_now_mac();
    }
    Value::Null
}

fn tcp_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return tcp_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return tcp_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return tcp_now_mac();
    }
    json!({"established": 0, "listen": 0, "total": 0})
}

fn diskio_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return diskio_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return diskio_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return diskio_now_mac();
    }
    json!({"read_bps": 0.0, "write_bps": 0.0, "inode_pct": Value::Null})
}

fn ntp_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return ntp_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return ntp_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return ntp_now_mac();
    }
    Value::Null
}

fn updates_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return updates_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return updates_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return updates_now_mac();
    }
    Value::Null
}

fn cores_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return cores_now_win();
    }
    #[cfg(any(
        target_os = "linux",
        feature = "sim_linux",
        all(target_os = "macos", not(feature = "sim_windows"))
    ))]
    {
        return cores_now_linux_mac();
    }
    Value::Null
}
