// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：工作台「中台使用」卡的读数 —— 每台连过中台的设备从什么时候开始用、累计在线多久、
//       累计断开多久。GET /api/uptime。
// 不做：不写任何文件、不改 fleet.db（只读查询）；不做保留/清理。
//
// 数据腿（两条拼一份完整历史）：
//   1) `16-虫巢思维/history/<设备>/<日期>.jsonl[.gz]` —— 永久归档，一天一个文件；
//      旧日子已经 gzip，新的还是明文（history.py 三天后压缩）。
//   2) `16-虫巢思维/fleet.db` 的 `snapshots` 表 —— 最近 7 天热数据（归档还差 24 小时）。
//   两边的 ts 并集去重后排序：相邻两条间隔 ≤ GAP_ONLINE 算这一段时间一直在用，
//   超过就算「断了」；最后一条到此刻的尾巴按同一把尺子算在线或断开。
//
// 性能：一次全量扫要解压 ~19MB gz、读 12 万行。只认每行开头的 `{"ts":"`，不整行
// 反序列化；扫完的按设备汇总缓存 5 分钟（CACHE_TTL），尾巴（last → now）每次请求现算。
//
// 形状照 worklog：先鉴权（peek，401），再干活。

use crate::routes::common::{peek, CtxState};
use axum::extract::State;
use axum::http::{HeaderMap, Uri};
use axum::response::{IntoResponse, Response};
use axum::Json;
use chrono::{Local, NaiveDateTime, TimeZone};
use flate2::read::GzDecoder;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// 两条快照间隔不超过这个秒数 = 这段时间设备一直在线；超过 = 中间断过。
/// 实测 agent 上报间隔：mac-mini 中位 30s、evox2 / nucbox 中位 33–41s、p99 49s，
/// 120s 留出 2.5 倍余量，不会把正常抖动误判成断开。
const GAP_ONLINE: i64 = 120;
/// 扫描结果缓存时长。卡每 2 分钟才拉一次，尾巴另外现算，所以这里给 5 分钟。
const CACHE_TTL: u64 = 300;
const CTX_DIR: &str = "16-虫巢思维";

/// 一台设备在已落盘数据里的汇总（不含 last → now 的尾巴）。
#[derive(Clone)]
struct Span {
    first: i64,
    last: i64,
    online: i64,
    offline: i64,
    outages: i64,
    longest: i64,
    samples: i64,
}

/// 缓存：`(建缓存的时刻, runtime_dir 键, 每台设备的汇总)`。
static CACHE: Mutex<Option<(Instant, String, Vec<(String, Option<Span>)>)>> = Mutex::new(None);

fn parse_ts(s: &str) -> Option<i64> {
    let head: String = s.trim().chars().take(19).collect();
    let norm = head.replace('T', " ");
    NaiveDateTime::parse_from_str(&norm, "%Y-%m-%d %H:%M:%S")
        .ok()
        .and_then(|d| Local.from_local_datetime(&d).single())
        .map(|d| d.timestamp())
}

fn fmt_ts(ts: i64) -> String {
    match Local.timestamp_opt(ts, 0) {
        chrono::LocalResult::Single(t) => t.format("%Y-%m-%d %H:%M:%S").to_string(),
        _ => String::new(),
    }
}

/// 设备 id → 目录名。跟 `history.py:day_path` 的口径一致：只留字母数字与 `-_.`。
fn safe_dev(id: &str) -> String {
    let s: String = id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_' || *c == '.')
        .take(64)
        .collect();
    if s.is_empty() {
        "unknown".to_string()
    } else {
        s
    }
}

/// 只读查询 fleet.db，返回行数组（`sqlite3 -json`）。库不在 / 读失败就是 None。
fn sql_rows(db: &Path, sql: &str) -> Option<Vec<Value>> {
    if !db.exists() {
        return None;
    }
    let out = Command::new("sqlite3")
        .arg("-json")
        .arg("-batch")
        .arg("-cmd")
        .arg(".timeout 4000")
        .arg(db)
        .arg(sql)
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let t = text.trim();
    if t.is_empty() {
        return Some(Vec::new());
    }
    match serde_json::from_str::<Value>(t) {
        Ok(Value::Array(a)) => Some(a),
        Ok(v) if v.is_object() => Some(vec![v]),
        _ => None,
    }
}

/// 从一行快照里抠出 `ts`（行首固定是 `{"ts":"YYYY-MM-DDTHH:MM:SS",…`）。
fn ts_of_line(line: &[u8]) -> Option<i64> {
    const PREFIX: &[u8] = b"{\"ts\":\"";
    let start = if line.starts_with(PREFIX) {
        PREFIX.len()
    } else {
        // 兜底：字段顺序换了的行，仍然只找第一个 "ts":" 标记
        let pos = line.windows(6).position(|w| w == b"\"ts\":\"")?;
        pos + 6
    };
    let rest = &line[start..];
    let end = rest.iter().position(|&b| b == b'"')?;
    let s = std::str::from_utf8(&rest[..end]).ok()?;
    parse_ts(s)
}

/// 把一台设备的全部归档读进 `out`（只读 ts，不解析整行）。
fn read_history_file(path: &Path, out: &mut Vec<i64>) {
    let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("");
    let f = match File::open(path) {
        Ok(f) => f,
        Err(_) => return,
    };
    let reader: Box<dyn Read> = if name.ends_with(".gz") {
        Box::new(GzDecoder::new(f))
    } else {
        Box::new(f)
    };
    let mut br = BufReader::with_capacity(256 * 1024, reader);
    let mut buf: Vec<u8> = Vec::with_capacity(2048);
    loop {
        buf.clear();
        match br.read_until(b'\n', &mut buf) {
            Ok(0) | Err(_) => break,
            Ok(_) => {
                if let Some(ts) = ts_of_line(&buf) {
                    out.push(ts);
                }
            }
        }
    }
}

fn read_history(dir: &Path, dev: &str, out: &mut Vec<i64>) {
    let d = dir.join("history").join(safe_dev(dev));
    let Ok(rd) = std::fs::read_dir(&d) else { return };
    let mut files: Vec<PathBuf> = rd
        .filter_map(|e| e.ok().map(|x| x.path()))
        .filter(|p| {
            let n = p.file_name().and_then(|s| s.to_str()).unwrap_or("");
            !n.starts_with('.') && (n.ends_with(".jsonl") || n.ends_with(".jsonl.gz"))
        })
        .collect();
    files.sort();
    for p in files {
        read_history_file(&p, out);
    }
}

/// 把一串时刻折成汇总：排序去重后按 GAP_ONLINE 分在线 / 断开。
fn summarize(ts: &mut Vec<i64>) -> Option<Span> {
    if ts.is_empty() {
        return None;
    }
    ts.sort_unstable();
    ts.dedup();
    let first = ts[0];
    let last = *ts.last().unwrap();
    let mut online = 0i64;
    let mut offline = 0i64;
    let mut outages = 0i64;
    let mut longest = 0i64;
    for w in ts.windows(2) {
        let gap = (w[1] - w[0]).max(0);
        if gap <= GAP_ONLINE {
            online += gap;
        } else {
            offline += gap;
            outages += 1;
            if gap > longest {
                longest = gap;
            }
        }
    }
    Some(Span {
        first,
        last,
        online,
        offline,
        outages,
        longest,
        samples: ts.len() as i64,
    })
}

/// 每台设备在历史归档 + 热库快照里的全部时刻，折成 Span（带缓存）。
fn all_spans(rt: &Path, dir: &Path, db: &Path, dev_ids: &[String]) -> Vec<(String, Option<Span>)> {
    let key = rt.to_string_lossy().to_string();
    if let Ok(g) = CACHE.lock() {
        if let Some((at, k, v)) = &*g {
            if *k == key && at.elapsed() < Duration::from_secs(CACHE_TTL) {
                // 设备表里新冒出来的 id 也要补算 —— 缓存命中时只补缺的那几台
                let have: std::collections::HashSet<&str> =
                    v.iter().map(|(id, _)| id.as_str()).collect();
                let missing: Vec<String> = dev_ids
                    .iter()
                    .filter(|id| !have.contains(id.as_str()))
                    .cloned()
                    .collect();
                if missing.is_empty() {
                    return v.clone();
                }
            }
        }
    }

    // 热库：一次取回所有设备的 ts
    let mut from_db: BTreeMap<String, Vec<i64>> = BTreeMap::new();
    if let Some(rows) = sql_rows(db, "SELECT device_id, ts FROM snapshots ORDER BY device_id, ts") {
        for r in &rows {
            let id = r.get("device_id").and_then(|v| v.as_str()).unwrap_or("");
            let ts = r.get("ts").and_then(|v| v.as_str()).unwrap_or("");
            if id.is_empty() {
                continue;
            }
            if let Some(t) = parse_ts(ts) {
                from_db.entry(id.to_string()).or_default().push(t);
            }
        }
    }

    let merged = if let Ok(g) = CACHE.lock() {
        match &*g {
            Some((_, k, v)) if *k == key => v.clone(),
            _ => Vec::new(),
        }
    } else {
        Vec::new()
    };
    let mut have: std::collections::HashSet<String> = merged
        .iter()
        .filter(|(_, s)| s.is_some())
        .map(|(id, _)| id.clone())
        .collect();

    // 归档目录里出现、但 devices 表里查不到的设备也要算（表被清过的情况）
    let mut ids: Vec<String> = dev_ids.to_vec();
    if let Ok(rd) = std::fs::read_dir(dir.join("history")) {
        for e in rd.filter_map(|x| x.ok()) {
            if e.path().is_dir() {
                if let Some(n) = e.file_name().to_str() {
                    if !n.starts_with('.') && !ids.iter().any(|x| x == n) {
                        ids.push(n.to_string());
                    }
                }
            }
        }
    }

    let mut out = merged.clone();
    for id in &ids {
        if have.contains(id) {
            continue;
        }
        let mut ts: Vec<i64> = Vec::new();
        if let Some(v) = from_db.get(id) {
            ts.extend(v.iter().copied());
        }
        read_history(dir, id, &mut ts);
        let span = summarize(&mut ts);
        if span.is_some() {
            have.insert(id.clone());
        }
        if let Some(slot) = out.iter_mut().find(|(x, _)| x == id) {
            slot.1 = span;
        } else {
            out.push((id.clone(), span));
        }
    }

    if let Ok(mut g) = CACHE.lock() {
        *g = Some((Instant::now(), key, out.clone()));
    }
    out
}

fn s_of(v: &Value, k: &str) -> String {
    v.get(k).and_then(|x| x.as_str()).unwrap_or("").trim().to_string()
}

/// 纯计算：给定 runtime_dir 与 now（epoch 秒）出整份读数（单测直接调它）。
pub fn payload_at(rt: &Path, now: i64) -> Value {
    let dir = rt.join(CTX_DIR);
    let db = dir.join("fleet.db");

    // 本机（中台宿主）的 id：nest.json 的 fleet_self_id，缺省 mac-mini
    let self_id = std::fs::read_to_string(dir.join("nest.json"))
        .ok()
        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
        .map(|v| s_of(&v, "fleet_self_id"))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "mac-mini".to_string());

    let dev_rows = sql_rows(
        &db,
        "SELECT id,name,alias,os,first_seen,last_seen FROM devices ORDER BY first_seen",
    )
    .unwrap_or_default();
    let mut meta: Vec<(String, String, String, String, Option<i64>)> = Vec::new();
    for r in &dev_rows {
        let id = s_of(r, "id");
        if id.is_empty() {
            continue;
        }
        let alias = s_of(r, "alias");
        let name = s_of(r, "name");
        let display = if !alias.is_empty() {
            alias
        } else if !name.is_empty() {
            name
        } else {
            id.clone()
        };
        let os = s_of(r, "os");
        let fs = parse_ts(&s_of(r, "first_seen"));
        meta.push((id, display, os, s_of(r, "last_seen"), fs));
    }
    let dev_ids: Vec<String> = meta.iter().map(|m| m.0.clone()).collect();
    let spans = all_spans(rt, &dir, &db, &dev_ids);
    let span_of = |id: &str| -> Option<Span> {
        spans.iter().find(|(x, _)| x == id).and_then(|(_, s)| s.clone())
    };
    // 历史目录里有、devices 表里没有的：补成一行
    for (id, span) in &spans {
        if !meta.iter().any(|m| &m.0 == id) && span.is_some() {
            meta.push((id.clone(), id.clone(), String::new(), String::new(), None));
        }
    }

    let mut devices: Vec<Value> = Vec::new();
    let mut start_ts: Option<i64> = None;
    let mut host_val: Option<Value> = None;

    for (id, display, os, _last_seen, fs) in &meta {
        let span = span_of(id);
        let row = match &span {
            Some(sp) => {
                let tail = (now - sp.last).max(0);
                let online_now = tail <= GAP_ONLINE;
                let online = sp.online + if online_now { tail } else { 0 };
                let offline = sp.offline + if online_now { 0 } else { tail };
                let outages = sp.outages + if online_now { 0 } else { 1 };
                let longest = sp.longest.max(if online_now { 0 } else { tail });
                if start_ts.map(|s| sp.first < s).unwrap_or(true) {
                    start_ts = Some(sp.first);
                }
                json!({
                    "id": id,
                    "name": display,
                    "os": os,
                    "self": id == &self_id,
                    "first": fmt_ts(sp.first),
                    "first_ts": sp.first,
                    "last": fmt_ts(sp.last),
                    "samples": sp.samples,
                    "online_secs": online,
                    "offline_secs": offline,
                    "online": online_now,
                    "off_secs": tail,
                    "outages": outages,
                    "longest_secs": longest,
                })
            }
            None => {
                if let Some(t) = fs {
                    if start_ts.map(|s| *t < s).unwrap_or(true) {
                        start_ts = Some(*t);
                    }
                }
                json!({
                    "id": id,
                    "name": display,
                    "os": os,
                    "self": id == &self_id,
                    "first": fs.map(fmt_ts).unwrap_or_default(),
                    "first_ts": fs,
                    "last": Value::Null,
                    "samples": 0,
                    "online_secs": Value::Null,
                    "offline_secs": Value::Null,
                    "online": false,
                    "off_secs": Value::Null,
                    "outages": Value::Null,
                    "longest_secs": Value::Null,
                })
            }
        };
        if row.get("self").and_then(|v| v.as_bool()).unwrap_or(false) {
            host_val = Some(row.clone());
        }
        devices.push(row);
    }

    // 宿主没匹配上（id 改过名）：拿样本最多的那台当宿主（中台就装在它上面）
    if host_val.is_none() {
        host_val = devices
            .iter()
            .max_by_key(|d| d.get("samples").and_then(|v| v.as_i64()).unwrap_or(0))
            .cloned();
    }
    devices.sort_by_key(|d| d.get("first_ts").and_then(|v| v.as_i64()).unwrap_or(i64::MAX));

    let start = start_ts.unwrap_or(now);
    json!({
        "ok": true,
        "now": fmt_ts(now),
        "now_ts": now,
        "gap_secs": GAP_ONLINE,
        "start": fmt_ts(start),
        "start_ts": start,
        "elapsed_secs": (now - start).max(0),
        "host": host_val,
        "devices": devices,
    })
}

pub async fn state(State(ctx): CtxState, headers: HeaderMap, uri: Uri) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let c = ctx.clone();
    match tokio::task::spawn_blocking(move || {
        let now = Local::now().timestamp();
        payload_at(&c.runtime_dir, now)
    })
    .await
    {
        Ok(v) => Json(v).into_response(),
        Err(e) => crate::routes::common::http_err(500, &format!("internal error: {e}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn summarize_splits_online_and_outages() {
        // 30s 间隔两段，中间断 1 小时
        let mut ts = vec![1000, 1030, 1060, 4660, 4690];
        let s = summarize(&mut ts).unwrap();
        assert_eq!(s.first, 1000);
        assert_eq!(s.last, 4690);
        assert_eq!(s.online, 90);
        assert_eq!(s.offline, 3600);
        assert_eq!(s.outages, 1);
        assert_eq!(s.longest, 3600);
        assert_eq!(s.samples, 5);
    }

    #[test]
    fn summarize_dedupes_and_handles_empty() {
        let mut empty: Vec<i64> = vec![];
        assert!(summarize(&mut empty).is_none());
        let mut ts = vec![2000, 1000, 1030, 1030];
        let s = summarize(&mut ts).unwrap();
        assert_eq!(s.samples, 3);
        assert_eq!(s.online, 30);
        assert_eq!(s.offline, 970);
        assert_eq!(s.outages, 1);
    }

    #[test]
    fn ts_of_line_reads_leading_field() {
        let line = b"{\"ts\":\"2026-12-15T00:00:26\",\"cpu\":14.1}";
        let ts = ts_of_line(line).unwrap();
        assert_eq!(fmt_ts(ts), "2026-12-15 00:00:26");
    }

    #[test]
    fn safe_dev_keeps_safe_chars() {
        assert_eq!(safe_dev("mac-mini"), "mac-mini");
        assert_eq!(safe_dev("../x"), "..x");
    }
}
