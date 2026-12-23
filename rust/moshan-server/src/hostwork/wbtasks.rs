// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：WorkBuddy「后台任务」的采集与落盘，给 Agent 监控页显示与留档。
//       数据源两处：
//         1) ~/.workbuddy/logs/<YYYY-MM-DD>/*.log —— 权威生命周期
//            `[BashTool] background task created | taskId=... | command="..."`
//            `[BashTool] background task finalized/completed/failed | taskId=... | status=...`
//         2) ~/.workbuddy/projects/<slug>/<session>.jsonl —— function_call 的
//            arguments.description（中文短标题）、run_in_background、sessionId
//       两边按 command 归一化后配对，落 `<runtime>/_本机工作/后台任务.jsonl`。
// 不做：不杀进程、不读 WorkBuddy 私有 SQLite、不改 WorkBuddy 任何文件（全程只读）。

use super::util::{now_ymd, str_or};
use crate::paths::Ctx;
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const CACHE_TTL: Duration = Duration::from_secs(15);
const TITLE_TTL: Duration = Duration::from_secs(300);
const LOG_DAYS: i64 = 14;
const MAX_RECENT: usize = 30;

static CACHE: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
/// 会话转录总量几百 MB，标题索引只读历史、单独缓存 5 分钟，
/// 免得每 15 秒重扫一遍把 wbtasks 接口拖到 2 秒。
static TITLES: Mutex<Option<(Instant, Vec<(String, String, String)>)>> = Mutex::new(None);

fn now_secs() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn home() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_default())
}

/// 命令归一化：削掉首尾与连续空白，截前 200 字符当配对键。
/// 日志里 command="..." 只取第一行，多行命令用前缀配对。
fn cmd_key(s: &str) -> String {
    let mut out = String::with_capacity(s.len().min(200));
    let mut prev_space = false;
    for c in s.trim().chars() {
        if c.is_whitespace() {
            if !prev_space {
                out.push(' ');
            }
            prev_space = true;
        } else {
            out.push(c);
            prev_space = false;
        }
        if out.len() >= 200 {
            break;
        }
    }
    out.trim_end().to_string()
}

/// 解析 WorkBuddy 日志行首 `[12/23/2026, 4:03:33 PM.108]` 的本地时间戳（秒）。
/// 小时可能是 1 位也可能是 2 位，按分隔符切，别按固定下标。
fn log_ts(line: &str) -> Option<f64> {
    let rest = line.strip_prefix('[')?;
    let (date, _) = rest.split_once(']')?;
    let (ymd, hms) = date.split_once(", ")?;
    let parts: Vec<&str> = ymd.split('/').collect();
    if parts.len() != 3 {
        return None;
    }
    let mo: i32 = parts[0].parse().ok()?;
    let d: i32 = parts[1].parse().ok()?;
    let y: i32 = parts[2].parse().ok()?;
    let hms = hms.trim();
    let (hms, _) = hms.split_once('.').unwrap_or((hms, ""));
    let (ampm, clock) = if let Some(c) = hms.strip_suffix(" PM") {
        ("PM", c)
    } else if let Some(c) = hms.strip_suffix(" AM") {
        ("AM", c)
    } else {
        ("", hms)
    };
    let t: Vec<&str> = clock.split(':').collect();
    if t.len() < 3 {
        return None;
    }
    let mut h: i32 = t[0].parse().ok()?;
    let mi: i32 = t[1].parse().ok()?;
    let s: i32 = t[2].split('.').next()?.parse().ok()?;
    if ampm == "PM" && h < 12 {
        h += 12;
    } else if ampm == "AM" && h == 12 {
        h = 0;
    }
    use chrono::TimeZone;
    chrono::Local
        .with_ymd_and_hms(y, mo as u32, d as u32, h as u32, mi as u32, s as u32)
        .single()
        .map(|t| t.timestamp() as f64)
}

/// `command="..."` 取到下一个引号或行尾；从 taskId 之后开始找，
/// 免得把别的命令正文里带的 `command="` 当成这一条的命令。
fn extract_cmd(line: &str) -> String {
    let from = line.find("taskId=").unwrap_or(0);
    let Some(p) = line[from..].find("command=\"") else {
        return String::new();
    };
    let rest = &line[from + p + 9..];
    let end = rest.find('"').unwrap_or(rest.len());
    rest[..end].to_string()
}

fn field(line: &str, key: &str) -> String {
    let pat = format!("{key}=");
    let Some(p) = line.find(&pat) else {
        return String::new();
    };
    let rest = &line[p + pat.len()..];
    let end = rest.find(" | ").unwrap_or(rest.len());
    rest[..end].trim().to_string()
}

/// 严格认事件头：时间戳 + `[Info] [pid=...]` 之后紧跟 `[BashTool]` 或
/// `[BackgroundTaskNotifier]`，且位置靠前，排除 `execute start | command="grep ..."`
/// 与 `[SandboxOrchestrator] stdout(...)` 把事件正文回显进日志造成的伪任务。
fn event_kind(line: &str) -> Option<&'static str> {
    const BASH: &str = "] [BashTool] background task ";
    const NOTIFY: &str = "] [BackgroundTaskNotifier] enqueued |";
    let (tag, body_off, is_notify) = if let Some(p) = line.find(BASH) {
        (p, p + BASH.len(), false)
    } else if let Some(p) = line.find(NOTIFY) {
        (p, p + NOTIFY.len(), true)
    } else {
        return None;
    };
    if tag > 80 {
        return None;
    }
    let head = &line[..tag];
    if !head.contains("] [Info] [pid=") || head.contains("stdout(") || head.contains("cmd=") {
        return None;
    }
    if is_notify {
        return Some("finalized");
    }
    let rest = &line[body_off..];
    for k in ["created", "finalized", "completed", "failed"] {
        if rest.starts_with(k) {
            return Some(match k {
                "created" => "created",
                "failed" => "failed",
                _ => "finalized",
            });
        }
    }
    None
}

struct TaskRec {
    id: String,
    title: String,
    cmd: String,
    status: String,
    started_at: f64,
    ended_at: Option<f64>,
    elapsed_sec: f64,
    session: String,
}

/// 扫描最近 LOG_DAYS 天的 WorkBuddy 会话日志，抽出 created / finalized 事件。
fn scan_logs() -> (HashMap<String, (f64, String, String)>, HashMap<String, (f64, String, f64)>) {
    let root = home().join(".workbuddy").join("logs");
    let mut created: HashMap<String, (f64, String, String)> = HashMap::new();
    let mut ended: HashMap<String, (f64, String, f64)> = HashMap::new();
    let today = chrono::Local::now().date_naive();
    let mut dirs: Vec<(String, PathBuf)> = Vec::new();
    if let Ok(rd) = fs::read_dir(&root) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if name.len() != 10 || !name.chars().all(|c| c.is_ascii_digit() || c == '-') {
                continue;
            }
            if let Ok(day) = chrono::NaiveDate::parse_from_str(&name, "%Y-%m-%d") {
                if (today - day).num_days().abs() > LOG_DAYS {
                    continue;
                }
            }
            dirs.push((name, e.path()));
        }
    }
    dirs.sort_by(|a, b| a.0.cmp(&b.0));
    for (_, dir) in dirs {
        let Ok(files) = fs::read_dir(&dir) else { continue };
        for f in files.flatten() {
            let fname = f.file_name().to_string_lossy().to_string();
            if !(fname.ends_with(".log") || fname.ends_with(".old.log")) {
                continue;
            }
            // 主进程 / renderer 日志巨大且没有后台任务行，只扫会话日志（带 __ 的那个）
            if !fname.contains("__") {
                continue;
            }
            let Ok(file) = fs::File::open(f.path()) else { continue };
            for line in BufReader::new(file).lines().map_while(Result::ok) {
                let Some(kind) = event_kind(&line) else { continue };
                let Some(ts) = log_ts(&line) else { continue };
                let id = field(&line, "taskId");
                if id.is_empty() || !id.chars().all(|c| c.is_ascii_alphanumeric()) {
                    continue;
                }
                if kind == "created" {
                    let cmd = extract_cmd(&line);
                    created.insert(id, (ts, cmd, String::new()));
                } else {
                    let st = field(&line, "status");
                    let status = if st.is_empty() {
                        if line.contains("failed") { "failed" } else { "completed" }
                    } else {
                        st.as_str()
                    };
                    let ms = field(&line, "elapsed")
                        .trim_end_matches("ms")
                        .parse::<f64>()
                        .unwrap_or(0.0)
                        / 1000.0;
                    ended.insert(id, (ts, status.to_string(), ms));
                }
            }
        }
    }
    (created, ended)
}

/// 扫会话 jsonl 里 run_in_background=true 的 function_call，取中文短标题与 sessionId。
/// 只尝试含 `run_in_background` 的行，避免把上百 MB 的全文都反序列化。
fn scan_titles() -> Vec<(String, String, String)> {
    let root = home().join(".workbuddy").join("projects");
    let mut out: Vec<(String, String, String)> = Vec::new();
    let mut stack = vec![root];
    let mut files = 0usize;
    while let Some(dir) = stack.pop() {
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            let Ok(ft) = e.file_type() else { continue };
            if ft.is_dir() {
                stack.push(p);
            } else if ft.is_file()
                && p.extension().and_then(|s| s.to_str()) == Some("jsonl")
                && files < 400
            {
                files += 1;
                let Ok(file) = fs::File::open(&p) else { continue };
                for line in BufReader::new(file).lines().map_while(Result::ok) {
                    if !line.contains("run_in_background") || !line.contains("function_call") {
                        continue;
                    }
                    let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
                    if str_or(v.get("type")) != "function_call" {
                        continue;
                    }
                    let args = match v.get("arguments") {
                        Some(Value::String(s)) => serde_json::from_str::<Value>(s).unwrap_or(Value::Null),
                        Some(a) => a.clone(),
                        None => Value::Null,
                    };
                    if !matches!(args.get("run_in_background"), Some(Value::Bool(true))) {
                        continue;
                    }
                    let cmd = str_or(args.get("command"));
                    if cmd.is_empty() {
                        continue;
                    }
                    let title = str_or(args.get("description"));
                    let sess = str_or(v.get("sessionId"));
                    out.push((cmd_key(&cmd), title, sess));
                }
            }
        }
    }
    out
}

fn match_title<'a>(
    cmd: &str,
    titles: &'a [(String, String, String)],
) -> Option<&'a (String, String, String)> {
    let key = cmd_key(cmd);
    if key.is_empty() {
        return None;
    }
    if let Some(x) = titles.iter().find(|t| t.0 == key && !t.1.is_empty()) {
        return Some(x);
    }
    // 日志里的 command 可能被截断到第一行，用最长公共前缀配对（按字符边界，防中文截断 panic）
    let mut best: Option<(&'a (String, String, String), usize)> = None;
    for t in titles {
        let n = key
            .char_indices()
            .zip(t.0.char_indices())
            .take(120)
            .take_while(|((_, a), (_, b))| a.eq_ignore_ascii_case(b))
            .last()
            .map(|((i, a), _)| i + a.len_utf8())
            .unwrap_or(0);
        if n < 24 || t.1.is_empty() {
            continue;
        }
        if best.map(|(_, b)| n > b).unwrap_or(true) {
            best = Some((t, n));
        }
    }
    best.map(|(t, _)| t)
}

fn short_cmd(cmd: &str) -> String {
    let c = cmd_key(cmd);
    if c.len() > 72 {
        let end = c.char_indices().take_while(|(i, _)| *i <= 72).last()
            .map(|(i, ch)| i + ch.len_utf8()).unwrap_or(c.len());
        format!("{}…", &c[..end])
    } else {
        c
    }
}

fn file_path(ctx: &Ctx) -> PathBuf {
    ctx.runtime_dir.join("_本机工作").join("后台任务.jsonl")
}

/// 按 (task_id, status) 去重追加落盘；返回文件里已有的键集合。
fn append_records(ctx: &Ctx, rows: &[TaskRec]) -> String {
    let path = file_path(ctx);
    let mut seen: HashSet<String> = HashSet::new();
    if let Ok(file) = fs::File::open(&path) {
        for line in BufReader::new(file).lines().map_while(Result::ok) {
            if let Ok(v) = serde_json::from_str::<Value>(&line) {
                let k = format!(
                    "{}|{}",
                    str_or(v.get("task_id")),
                    str_or(v.get("status"))
                );
                seen.insert(k);
            }
        }
    }
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let mut added = 0usize;
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&path) {
        for r in rows {
            if r.id.is_empty() || !r.id.chars().all(|c| c.is_ascii_alphanumeric()) {
                continue;
            }
            let k = format!("{}|{}", r.id, r.status);
            if seen.contains(&k) {
                continue;
            }
            seen.insert(k.clone());
            let rec = json!({
                "task_id": r.id,
                "title": r.title,
                "command": r.cmd,
                "status": r.status,
                "started_at": r.started_at,
                "ended_at": r.ended_at,
                "elapsed_sec": r.elapsed_sec,
                "session": r.session,
                "agent": "WorkBuddy",
                "at": now_secs(),
            });
            if writeln!(f, "{}", rec).is_ok() {
                added += 1;
            }
        }
    }
    let _ = added;
    path.to_string_lossy().to_string()
}

fn titles_cached(fresh: bool) -> Vec<(String, String, String)> {
    if !fresh {
        if let Ok(g) = TITLES.lock() {
            if let Some((at, v)) = g.as_ref() {
                if at.elapsed() < TITLE_TTL {
                    return v.clone();
                }
            }
        }
    }
    let v = scan_titles();
    if let Ok(mut g) = TITLES.lock() {
        *g = Some((Instant::now(), v.clone()));
    }
    v
}

fn compute(ctx: &Ctx, fresh: bool) -> Value {
    let (created, ended) = scan_logs();
    let titles = titles_cached(fresh);
    let now = now_secs();
    let mut all: Vec<TaskRec> = Vec::with_capacity(created.len());
    for (id, (started_at, cmd, _)) in created {
        let hit = match_title(&cmd, &titles);
        let title = hit
            .map(|t| t.1.clone())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| short_cmd(&cmd));
        let session = hit.map(|t| t.2.clone()).unwrap_or_default();
        let (status, ended_at, elapsed_sec) = match ended.get(&id) {
            Some((et, st, ms)) => (st.clone(), Some(*et), if *ms > 0.0 { *ms } else { *et - started_at }),
            None => ("running".to_string(), None, (now - started_at).max(0.0)),
        };
        all.push(TaskRec {
            id,
            title,
            cmd: short_cmd(&cmd),
            status,
            started_at,
            ended_at,
            elapsed_sec,
            session,
        });
    }
    all.sort_by(|a, b| b.started_at.partial_cmp(&a.started_at).unwrap_or(std::cmp::Ordering::Equal));
    let total = all.len();
    let file = append_records(ctx, &all);
    let mut running: Vec<Value> = Vec::new();
    let mut recent: Vec<Value> = Vec::new();
    for r in all {
        let mut m = Map::new();
        m.insert("task_id".into(), json!(r.id));
        m.insert("title".into(), json!(r.title));
        m.insert("command".into(), json!(r.cmd));
        m.insert("status".into(), json!(r.status));
        m.insert("started_at".into(), json!(r.started_at));
        m.insert("ended_at".into(), match r.ended_at { Some(x) => json!(x), None => Value::Null });
        m.insert("elapsed_sec".into(), json!(r.elapsed_sec.round()));
        m.insert("session".into(), json!(r.session));
        m.insert("agent".into(), json!("WorkBuddy"));
        if r.status == "running" {
            running.push(Value::Object(m));
        } else if recent.len() < MAX_RECENT {
            recent.push(Value::Object(m));
        }
    }
    running.reverse(); // 运行中的按启动顺序（早的在前，跟 WorkBuddy 面板一致）
    json!({
        "ok": true,
        "running": running,
        "recent": recent,
        "running_n": running.len(),
        "total": total,
        "file": file,
        "day": now_ymd(),
        "at": now,
    })
}

/// `GET /api/wbtasks?fresh=1` —— 15 秒内存缓存，fresh 强制重扫。
pub fn collect(ctx: &Ctx, fresh: bool) -> Value {
    if !fresh {
        if let Ok(g) = CACHE.lock() {
            if let Some((at, v)) = g.as_ref() {
                if at.elapsed() < CACHE_TTL {
                    return v.clone();
                }
            }
        }
    }
    let v = compute(ctx, fresh);
    if let Ok(mut g) = CACHE.lock() {
        *g = Some((Instant::now(), v.clone()));
    }
    v
}
