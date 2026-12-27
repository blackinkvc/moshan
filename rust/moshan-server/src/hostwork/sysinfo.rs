// SPDX-License-Identifier: MIT OR Apache-2.0
#![allow(unreachable_code)]
// 职责：温度 / 网卡 IP / WiFi / 常驻服务 的跨平台采集，供 /api/overview 的 machine
//       与使用报告快照（快照.jsonl）共用同一份口径。
// 不做：不落盘（落盘由 w5d/report.rs 负责）；读不到一律返回 null / 空数组，不编值。

use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use super::platform;
use super::util::round1;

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

static TEMP_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static TEMP_BUSY: AtomicBool = AtomicBool::new(false);
static IPS_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static IPS_BUSY: AtomicBool = AtomicBool::new(false);
static WIFI_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static WIFI_BUSY: AtomicBool = AtomicBool::new(false);
static SVC_C: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
static SVC_BUSY: AtomicBool = AtomicBool::new(false);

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

/// Windows 上这四项都要拉起 PowerShell（1–4 秒），同步刷新会让 /api/overview 卡十几秒；
/// 所以在 Windows 上走后台刷新 + 旧值，其它平台命令很快，维持同步。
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

/// 温度：`{c, src, items:[{name,c}]}`，读不到 `null`。
pub fn temp() -> Value {
    cached_win_bg(&TEMP_C, &TEMP_BUSY, 5, temp_now)
}

/// 本机 IPv4：`[{if, ip, prefix, primary}]`。
pub fn ips() -> Value {
    cached_win_bg(&IPS_C, &IPS_BUSY, 20, ips_now)
}

/// 当前 WiFi：`{if, ssid, channel, band, signal_dbm, signal_pct, tx_mbps}`，无 WiFi 或未连 `null`。
pub fn wifi() -> Value {
    cached_win_bg(&WIFI_C, &WIFI_BUSY, 300, wifi_now)
}

/// 常驻服务：`{items:[{name, state, running}], failed}`。
pub fn services() -> Value {
    cached_win_bg(&SVC_C, &SVC_BUSY, 60, services_now)
}

// ------------------------------------------------------------------ Linux

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn default_iface_linux() -> String {
    if let Ok(text) = std::fs::read_to_string("/proc/net/route") {
        for ln in text.lines().skip(1) {
            let f: Vec<&str> = ln.split_whitespace().collect();
            if f.len() > 2 && f[1] == "00000000" {
                return f[0].to_string();
            }
        }
    }
    String::new()
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn temp_now_linux() -> Value {
    let mut items: Vec<Value> = Vec::new();
    // thermal_zone：soc / gpu / 板卡
    if let Ok(rd) = std::fs::read_dir("/sys/class/thermal") {
        let mut zones: Vec<_> = rd.flatten().collect();
        zones.sort_by_key(|e| e.file_name());
        for e in zones {
            let name = e.file_name().to_string_lossy().to_string();
            if !name.starts_with("thermal_zone") {
                continue;
            }
            let p = e.path();
            let Ok(raw) = std::fs::read_to_string(p.join("temp")) else { continue };
            let Ok(mt) = raw.trim().parse::<f64>() else { continue };
            let c = mt / 1000.0;
            if !(0.0..=150.0).contains(&c) {
                continue;
            }
            let typ = std::fs::read_to_string(p.join("type"))
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            items.push(json!({"name": if typ.is_empty() { name } else { typ }, "c": round1(c)}));
        }
    }
    // hwmon：nvme / 主板（只在 thermal 不够时补，最多补 8 项）
    if items.len() < 8 {
        if let Ok(rd) = std::fs::read_dir("/sys/class/hwmon") {
            for e in rd.flatten() {
                if items.len() >= 8 {
                    break;
                }
                let p = e.path();
                let hname = std::fs::read_to_string(p.join("name"))
                    .map(|s| s.trim().to_string())
                    .unwrap_or_default();
                let Ok(rd2) = std::fs::read_dir(&p) else { continue };
                for f in rd2.flatten() {
                    let fnm = f.file_name().to_string_lossy().to_string();
                    if !fnm.starts_with("temp") || !fnm.ends_with("_input") {
                        continue;
                    }
                    let Ok(raw) = std::fs::read_to_string(f.path()) else { continue };
                    let Ok(mt) = raw.trim().parse::<f64>() else { continue };
                    let c = mt / 1000.0;
                    if !(0.0..=150.0).contains(&c) {
                        continue;
                    }
                    let label = std::fs::read_to_string(
                        p.join(fnm.replace("_input", "_label")),
                    )
                    .map(|s| s.trim().to_string())
                    .unwrap_or_default();
                    let name = if label.is_empty() {
                        hname.clone()
                    } else {
                        format!("{}:{}", hname, label)
                    };
                    // hwmon 常把 thermal_zone 的同一个传感器再报一遍（soc_thermal / soc-thermal），按归一化名去重
                    let norm = |s: &str| s.to_lowercase().replace('_', "-");
                    let cand = norm(&name);
                    let dup = items.iter().any(|x| {
                        let n = x.get("name").and_then(|v| v.as_str()).unwrap_or("");
                        norm(n) == cand || norm(hname.as_str()) == norm(n)
                    });
                    if dup {
                        continue;
                    }
                    items.push(json!({"name": name, "c": round1(c)}));
                    if items.len() >= 8 {
                        break;
                    }
                }
            }
        }
    }
    if items.is_empty() {
        return Value::Null;
    }
    let named = |pat: &str| -> Option<Value> {
        items
            .iter()
            .find(|x| {
                x.get("name")
                    .and_then(|v| v.as_str())
                    .map(|s| s.contains(pat))
                    .unwrap_or(false)
            })
            .cloned()
    };
    let pick = named("soc")
        .or_else(|| named("cpu"))
        .or_else(|| named("package"))
        .or_else(|| items.first().cloned())
        .unwrap_or(Value::Null);
    json!({
        "c": pick.get("c").cloned().unwrap_or(Value::Null),
        "src": pick.get("name").cloned().unwrap_or(Value::Null),
        "items": items,
    })
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn ips_now_linux() -> Value {
    let out = platform::run_cmd(&["ip", "-4", "-o", "addr", "show"], Duration::from_secs(3));
    let def = default_iface_linux();
    let mut items: Vec<Value> = Vec::new();
    for ln in out.lines() {
        let f: Vec<&str> = ln.split_whitespace().collect();
        let Some(pos) = f.iter().position(|x| *x == "inet") else { continue };
        if pos == 0 || f.len() < pos + 2 {
            continue;
        }
        let iface = f[pos - 1].split('@').next().unwrap_or("").to_string();
        if iface == "lo" || iface.is_empty() {
            continue;
        }
        let addr = f[pos + 1];
        let (ip, prefix) = addr.split_once('/').unwrap_or((addr, ""));
        items.push(json!({
            "if": iface,
            "ip": ip,
            "prefix": prefix.parse::<i64>().unwrap_or(0),
            "primary": if !def.is_empty() { iface == def } else { false },
        }));
    }
    if !items.is_empty()
        && !items
            .iter()
            .any(|x| x.get("primary").and_then(|v| v.as_bool()).unwrap_or(false))
    {
        if let Some(o) = items[0].as_object_mut() {
            o.insert("primary".into(), json!(true));
        }
    }
    Value::Array(items)
}

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn wifi_now_linux() -> Value {
    let iface = default_iface_linux();
    if iface.is_empty() {
        return Value::Null;
    }
    if !std::path::Path::new(&format!("/sys/class/net/{}/wireless", iface)).exists() {
        return Value::Null;
    }
    let link = platform::run_cmd(&["iw", "dev", &iface, "link"], Duration::from_secs(2));
    let info = platform::run_cmd(&["iw", "dev", &iface, "info"], Duration::from_secs(2));
    let mut ssid = String::new();
    let mut freq = 0.0f64;
    let mut sig: Option<f64> = None;
    let mut tx: Option<f64> = None;
    for ln in link.lines() {
        let t = ln.trim();
        if let Some(v) = t.strip_prefix("SSID:") {
            ssid = v.trim().to_string();
        } else if let Some(v) = t.strip_prefix("freq:") {
            freq = v.split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0.0);
        } else if let Some(v) = t.strip_prefix("signal:") {
            sig = v.split_whitespace().next().and_then(|x| x.parse().ok());
        } else if t.starts_with("tx bitrate:") {
            // 有的固件写 "tx bitrate: 72.2 MBit/s"，有的写 "tx bitrate: 72200 KBit/s"
            let f: Vec<&str> = t.split_whitespace().collect();
            if f.len() >= 3 {
                if let Ok(n) = f[2].parse::<f64>() {
                    tx = Some(if f.get(3).map(|u| u.starts_with('K')).unwrap_or(false) {
                        round1(n / 1000.0)
                    } else {
                        round1(n)
                    });
                }
            }
        }
    }
    if ssid.is_empty() {
        return Value::Null;
    }
    let mut channel = 0i64;
    let mut band = String::new();
    for ln in info.lines() {
        let t = ln.trim();
        if let Some(rest) = t.strip_prefix("channel ") {
            channel = rest.split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0);
            if rest.contains("2.4") || (1..=14).contains(&channel) {
                band = "2.4GHz".into();
            } else if rest.contains("6 GHz") {
                band = "6GHz".into();
            } else {
                band = "5GHz".into();
            }
        }
    }
    if band.is_empty() {
        band = if freq > 0.0 && freq < 2500.0 {
            "2.4GHz".into()
        } else if freq >= 5925.0 {
            "6GHz".into()
        } else {
            "5GHz".into()
        };
    }
    if channel == 0 && freq > 0.0 {
        channel = if (2412.0..=2484.0).contains(&freq) {
            ((freq - 2407.0) / 5.0).round() as i64
        } else {
            ((freq - 5000.0) / 5.0).round() as i64
        };
    }
    json!({
        "if": iface,
        "ssid": ssid,
        "channel": channel,
        "band": band,
        "freq_mhz": round1(freq),
        "signal_dbm": sig.map(round1),
        "signal_pct": Value::Null,
        "tx_mbps": tx.map(round1),
    })
}

const LINUX_UNITS: &[&str] = &[
    "moshan",
    "nest",
    "pocket-agent",
    "smbd",
    "nmbd",
    "sshd",
    "tailscaled",
];

#[cfg(any(target_os = "linux", feature = "sim_linux"))]
fn services_now_linux() -> Value {
    let mut argv: Vec<&str> = vec!["systemctl", "is-active"];
    argv.extend_from_slice(LINUX_UNITS);
    let out = platform::run_cmd(&argv, Duration::from_secs(3));
    let states: Vec<&str> = out.lines().map(|l| l.trim()).filter(|l| !l.is_empty()).collect();
    let mut items: Vec<Value> = Vec::new();
    for (i, u) in LINUX_UNITS.iter().enumerate() {
        let st = states.get(i).copied().unwrap_or("unknown");
        items.push(json!({"name": u, "state": st, "running": st == "active"}));
    }
    let failed_out = platform::run_cmd(
        &["systemctl", "--failed", "--no-legend", "--plain"],
        Duration::from_secs(3),
    );
    let failed = failed_out
        .lines()
        .filter(|l| !l.trim().is_empty())
        .count() as i64;
    json!({"items": items, "failed": failed})
}

// ------------------------------------------------------------------ macOS

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn mac_default_iface() -> String {
    let out = platform::run_cmd(
        &["/sbin/route", "-n", "get", "default"],
        Duration::from_secs(2),
    );
    for ln in out.lines() {
        let t = ln.trim();
        if let Some(v) = t.strip_prefix("interface:") {
            return v.trim().to_string();
        }
    }
    String::new()
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn parse_temp(out: &str) -> Option<f64> {
    for ln in out.lines() {
        let t = ln.trim();
        if let Ok(v) = t.parse::<f64>() {
            if (0.0..=150.0).contains(&v) {
                return Some(v);
            }
        }
        if let Some(i) = t.find(':') {
            let rest = t[i + 1..].trim().trim_end_matches("°C").trim();
            if let Ok(v) = rest.parse::<f64>() {
                if (0.0..=150.0).contains(&v) {
                    return Some(v);
                }
            }
        }
    }
    None
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn temp_now_mac() -> Value {
    // Apple Silicon：powermetrics 只有热压力等级，度数靠 smctemp 读 SMC（免 sudo）。
    let mut bin = String::new();
    for p in ["/opt/homebrew/bin/smctemp", "/usr/local/bin/smctemp"] {
        if std::path::Path::new(p).exists() {
            bin = p.to_string();
            break;
        }
    }
    if bin.is_empty() {
        if let Ok(home) = std::env::var("HOME") {
            let p = format!("{}/bin/smctemp", home);
            if std::path::Path::new(&p).exists() {
                bin = p;
            }
        }
    }
    let (cpu, gpu) = if bin.is_empty() {
        (
            parse_temp(&platform::run_cmd(&["smctemp", "-c"], Duration::from_secs(2))),
            parse_temp(&platform::run_cmd(&["smctemp", "-g"], Duration::from_secs(2))),
        )
    } else {
        (
            parse_temp(&platform::run_cmd(&[bin.as_str(), "-c"], Duration::from_secs(2))),
            parse_temp(&platform::run_cmd(&[bin.as_str(), "-g"], Duration::from_secs(2))),
        )
    };
    let Some(c) = cpu else { return Value::Null };
    let mut items = vec![json!({"name": "cpu", "c": round1(c)})];
    if let Some(g) = gpu {
        items.push(json!({"name": "gpu", "c": round1(g)}));
    }
    json!({"c": round1(c), "src": "smctemp", "items": items})
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn ips_now_mac() -> Value {
    let def = mac_default_iface();
    let out = platform::run_cmd(&["/sbin/ifconfig", "-a"], Duration::from_secs(3));
    let mut items: Vec<Value> = Vec::new();
    let mut cur = String::new();
    for ln in out.lines() {
        if !ln.starts_with(char::is_whitespace) && ln.contains(':') {
            cur = ln.split(':').next().unwrap_or("").trim().to_string();
            continue;
        }
        let t = ln.trim();
        if let Some(rest) = t.strip_prefix("inet ") {
            let f: Vec<&str> = rest.split_whitespace().collect();
            let ip = f.first().copied().unwrap_or("");
            if ip.is_empty() || ip.starts_with("127.") {
                continue;
            }
            let mut prefix = 0i64;
            if let Some(pos) = f.iter().position(|x| *x == "netmask") {
                if let Some(hex) = f.get(pos + 1) {
                    if let Some(h) = hex.strip_prefix("0x") {
                        prefix = u32::from_str_radix(h, 16).map(|v| v.count_ones() as i64).unwrap_or(0);
                    }
                }
            }
            items.push(json!({
                "if": cur,
                "ip": ip,
                "prefix": prefix,
                "primary": !def.is_empty() && cur == def,
            }));
        }
    }
    if !items.is_empty()
        && !items
            .iter()
            .any(|x| x.get("primary").and_then(|v| v.as_bool()).unwrap_or(false))
    {
        if let Some(o) = items[0].as_object_mut() {
            o.insert("primary".into(), json!(true));
        }
    }
    Value::Array(items)
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn wifi_now_mac() -> Value {
    let out = platform::run_cmd(
        &["/usr/sbin/system_profiler", "SPAirPortDataType"],
        Duration::from_secs(10),
    );
    if out.is_empty() {
        return Value::Null;
    }
    let lines: Vec<&str> = out.lines().collect();
    let mut i = 0usize;
    let mut ssid = String::new();
    let mut ch: i64 = 0;
    let mut band = String::new();
    let mut sig: Option<f64> = None;
    let mut tx: Option<f64> = None;
    let mut found = false;
    while i < lines.len() {
        if lines[i].trim() == "Current Network Information:" {
            found = true;
            if i + 1 < lines.len() {
                let s = lines[i + 1].trim().trim_end_matches(':');
                if !s.is_empty() && !s.starts_with('<') {
                    ssid = s.to_string();
                }
            }
            i += 2;
            while i < lines.len() {
                let t = lines[i].trim();
                if t.is_empty() || !lines[i].starts_with("            ") {
                    break;
                }
                if let Some(v) = t.strip_prefix("Channel:") {
                    let v = v.trim();
                    ch = v.split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0);
                    if let Some(p1) = v.find('(') {
                        let inner = &v[p1 + 1..];
                        if let Some(comma) = inner.find(',') {
                            band = inner[..comma].trim().to_string();
                        } else if let Some(rp) = inner.find(')') {
                            band = inner[..rp].trim().to_string();
                        }
                    }
                } else if let Some(v) = t.strip_prefix("Signal / Noise:") {
                    sig = v.trim().split_whitespace().next().and_then(|x| x.parse().ok());
                } else if let Some(v) = t.strip_prefix("Transmit Rate:") {
                    tx = v.trim().split_whitespace().next().and_then(|x| x.parse().ok());
                }
                i += 1;
            }
            break;
        }
        i += 1;
    }
    if !found || (ssid.is_empty() && ch == 0) {
        return Value::Null;
    }
    json!({
        "if": mac_default_iface(),
        "ssid": ssid,
        "channel": ch,
        "band": band,
        "signal_dbm": sig.map(round1),
        "signal_pct": Value::Null,
        "tx_mbps": tx.map(round1),
    })
}

#[cfg(all(
    not(windows),
    not(feature = "sim_windows"),
    not(feature = "sim_linux"),
    not(target_os = "linux")
))]
fn services_now_mac() -> Value {
    let out = platform::run_cmd(&["/bin/launchctl", "list"], Duration::from_secs(3));
    let mut items: Vec<Value> = Vec::new();
    let mut failed = 0i64;
    for ln in out.lines().skip(1) {
        let f: Vec<&str> = ln.split_whitespace().collect();
        if f.len() < 3 {
            continue;
        }
        let label = f[2].trim();
        if !label.starts_with("com.local-ai.") && !label.starts_with("homebrew.mxcl.") {
            continue;
        }
        let pid = f[0].trim().parse::<i64>().unwrap_or(-1);
        let status = f[1].trim().parse::<i64>().unwrap_or(0);
        let running = pid > 0;
        if !running && status != 0 {
            failed += 1;
        }
        let name = label
            .trim_start_matches("com.local-ai.")
            .trim_start_matches("homebrew.mxcl.")
            .to_string();
        items.push(json!({
            "name": name,
            "state": if running { "active" } else { "idle" },
            "running": running,
            "pid": if pid > 0 { pid } else { 0 },
        }));
    }
    items.sort_by(|a, b| {
        a.get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .cmp(b.get("name").and_then(|v| v.as_str()).unwrap_or(""))
    });
    json!({"items": items, "failed": failed})
}

// ------------------------------------------------------------------ Windows

#[cfg(any(windows, feature = "sim_windows"))]
fn temp_now_win() -> Value {
    // Windows 没有免管理员权限的通用温度来源（MSAcpi_ThermalZoneTemperature 拒绝访问）。
    Value::Null
}

#[cfg(any(windows, feature = "sim_windows"))]
fn ips_now_win() -> Value {
    let ps = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; \
              $def=(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |\
              Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex; \
              Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |\
              Where-Object {$_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*'} |\
              ForEach-Object { \"{0}`t{1}`t{2}`t{3}\" -f $_.InterfaceAlias,$_.IPAddress,$_.PrefixLength,([int]($_.InterfaceIndex -eq $def)) }";
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(6),
    );
    let mut items: Vec<Value> = Vec::new();
    for ln in out.lines() {
        let f: Vec<&str> = ln.split('\t').collect();
        if f.len() < 4 {
            continue;
        }
        let ip = f[1].trim();
        if ip.is_empty() {
            continue;
        }
        items.push(json!({
            "if": f[0].trim(),
            "ip": ip,
            "prefix": f[2].trim().parse::<i64>().unwrap_or(0),
            "primary": f[3].trim() == "1",
        }));
    }
    if !items.is_empty()
        && !items
            .iter()
            .any(|x| x.get("primary").and_then(|v| v.as_bool()).unwrap_or(false))
    {
        if let Some(o) = items[0].as_object_mut() {
            o.insert("primary".into(), json!(true));
        }
    }
    Value::Array(items)
}

#[cfg(any(windows, feature = "sim_windows"))]
fn wifi_now_win() -> Value {
    let out = platform::run_cmd(
        &["netsh", "wlan", "show", "interfaces"],
        Duration::from_secs(4),
    );
    if out.is_empty() {
        return Value::Null;
    }
    let mut iface = String::new();
    let mut ssid = String::new();
    let mut state = String::new();
    let mut channel = 0i64;
    let mut sig: Option<f64> = None;
    let mut rx: Option<f64> = None;
    let mut tx: Option<f64> = None;
    for ln in out.lines() {
        let Some((k, v)) = ln.split_once(':') else { continue };
        let key = k.trim().to_lowercase();
        let val = v.trim();
        if key == "name" || key == "名称" {
            if iface.is_empty() {
                iface = val.to_string();
            }
        } else if (key == "state" || key == "状态") && state.is_empty() {
            state = val.to_lowercase();
        } else if key == "ssid" && ssid.is_empty() {
            ssid = val.to_string();
        } else if (key == "channel" || key == "信道") && channel == 0 {
            channel = val.split_whitespace().next().and_then(|x| x.parse().ok()).unwrap_or(0);
        } else if (key == "signal" || key == "信号") && sig.is_none() {
            sig = val.trim_end_matches('%').trim().parse::<f64>().ok();
        } else if (key.contains("receive rate") || key.contains("接收速率")) && rx.is_none() {
            rx = val.split_whitespace().next().and_then(|x| x.parse().ok());
        } else if (key.contains("transmit rate") || key.contains("传输速率")) && tx.is_none() {
            tx = val.split_whitespace().next().and_then(|x| x.parse().ok());
        }
    }
    if ssid.is_empty() {
        return Value::Null;
    }
    let band = if channel <= 14 {
        "2.4GHz"
    } else if channel <= 177 {
        "5GHz"
    } else {
        "6GHz"
    };
    json!({
        "if": iface,
        "ssid": ssid,
        "channel": channel,
        "band": band,
        "signal_dbm": Value::Null,
        "signal_pct": sig.map(round1),
        "rx_mbps": rx,
        "tx_mbps": tx,
        "state": state,
    })
}

#[cfg(any(windows, feature = "sim_windows"))]
fn services_now_win() -> Value {
    let ps = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; \
              $o=@(); \
              Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match 'Moshan|Pocket|Nest' } |\
              ForEach-Object { $o += (\"{0}`t{1}`t{2}\" -f $_.TaskName,[string]$_.State,'task') }; \
              Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(Tailscale|sshd|moshan|pocket)' } |\
              ForEach-Object { $o += (\"{0}`t{1}`t{2}\" -f $_.Name,[string]$_.Status,'service') }; \
              $o -join \"`n\"";
    let out = platform::run_cmd(
        &["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
        Duration::from_secs(6),
    );
    let mut items: Vec<Value> = Vec::new();
    for ln in out.lines() {
        let f: Vec<&str> = ln.split('\t').collect();
        if f.len() < 3 {
            continue;
        }
        let name = f[0].trim();
        let state = f[1].trim();
        let kind = f[2].trim();
        if name.is_empty() {
            continue;
        }
        let running = state.eq_ignore_ascii_case("Running");
        items.push(json!({"name": name, "state": state, "running": running, "kind": kind}));
    }
    json!({"items": items, "failed": 0})
}

// ------------------------------------------------------------------ 门面

fn temp_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return temp_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return temp_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return temp_now_mac();
    }
    Value::Null
}

fn ips_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return ips_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return ips_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return ips_now_mac();
    }
    Value::Array(Vec::new())
}

fn wifi_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return wifi_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return wifi_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return wifi_now_mac();
    }
    Value::Null
}

fn services_now() -> Value {
    #[cfg(any(windows, feature = "sim_windows"))]
    {
        return services_now_win();
    }
    #[cfg(any(target_os = "linux", feature = "sim_linux"))]
    {
        return services_now_linux();
    }
    #[cfg(all(
        not(windows),
        not(feature = "sim_windows"),
        not(feature = "sim_linux"),
        not(target_os = "linux")
    ))]
    {
        return services_now_mac();
    }
    json!({"items": [], "failed": 0})
}
