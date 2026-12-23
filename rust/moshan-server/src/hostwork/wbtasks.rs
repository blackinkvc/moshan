// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：WorkBuddy「后台任务」的采集与落盘，给 Agent 监控页显示与留档。
//       数据源四处（全程只读 WorkBuddy 任何文件）：
//         1) ~/.workbuddy/projects/*/*.jsonl —— 全量历史主源（1600 次调用 / ~1019 条独立任务），
//            function_call 且 arguments.run_in_background=true，取 description（中文标题）、
//            command、sessionId、cwd（项目）、timestamp（起始时刻）。
//         2) ~/.workbuddy/logs/<YYYY-MM-DD>/*.log* —— 权威生命周期（近几日）：
//            `[BashTool] background task created|finalized|completed|failed | taskId=...`
//            与 `[BackgroundTaskNotifier] enqueued |`，按 command 归一化配对到 1)。
//         3) ~/.workbuddy/workbuddy.db —— sessions 表，把 sessionId 翻成对话框标题。
//         4) hostwork::procs::collect_procs() —— libproc 进程表，按 command 特征匹配运行中
//            后台任务的真实进程，取 RSS（内存占用 MB）。
//       落盘并入 <runtime>/_本机工作/Agent自述.jsonl（跟 agent 自述同一套账，
//       兼容 at/agent/task/summary/project/source 字段，另加 kind=background_task 等扩展），
//       不再单独写 后台任务.jsonl。卡片仍由 /api/wbtasks 独立供给。

use super::procs;
use super::util::{now_ymd, str_or};
use super::platform;
use crate::paths::Ctx;
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const CACHE_TTL: Duration = Duration::from_secs(15);
const IDX_TTL: Duration = Duration::from_secs(300);
const LOG_DAYS: i64 = 60;
const MAX_RECENT: usize = 60;
const RSS_TTL: Duration = Duration::from_secs(8);

static CACHE: Mutex<Option<(Instant, Value)>> = Mutex::new(None);
/// 转录 + 日志 + 对话框标题索引，只读历史，单独缓存 5 分钟。
static INDEX: Mutex<Option<(Instant, Index)>> = Mutex::new(None);
/// 运行中任务的内存采样，8 秒一刷，免得每次请求都扫全进程表。
static RSS_CACHE: Mutex<Option<(Instant, HashMap<String, f64>)>> = Mutex::new(None);

#[derive(Clone, Default)]
struct Index {
    /// 全量历史清单（按 cmd_key + session 去重），每条：(cmd_key, title, short_cmd, session, project, cwd, started_ms)
    items: Vec<(String, String, String, String, String, String, f64)>,
    /// 日志 created：taskId -> (ts, cmd)
    created: HashMap<String, (f64, String)>,
    /// 日志 ended：taskId -> (ts, status, elapsed_ms)
    ended: HashMap<String, (f64, String, f64)>,
    /// sessionId -> 对话框标题
    titles: HashMap<String, String>,
}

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

/// 解析 WorkBuddy 日志行首 `[12/23/2026, 4:03:33 PM.108]` 的本地时间戳（秒）。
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

/// `command="..."` 取到下一个引号或行尾；从 taskId 之后开始找。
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

/// 严格认事件头，排除沙箱回显与正文里的关键词。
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

/// 扫全部会话转录，取全量后台任务清单（描述、命令、session、cwd、起始时刻）。
fn scan_transcripts() -> Vec<(String, String, String, String, String, String, f64)> {
    let root = home().join(".workbuddy").join("projects");
    let mut out: Vec<(String, String, String, String, String, String, f64)> = Vec::new();
    let mut seen: HashSet<(String, String, i64)> = HashSet::new();
    let mut stack = vec![root];
    while let Some(dir) = stack.pop() {
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            let Ok(ft) = e.file_type() else { continue };
            if ft.is_dir() {
                stack.push(p);
            } else if ft.is_file() && p.extension().and_then(|s| s.to_str()) == Some("jsonl") {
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
                    let k = cmd_key(&cmd);
                    let title = str_or(args.get("description"));
                    let sess = str_or(v.get("sessionId"));
                    let cwd = str_or(v.get("cwd"));
                    let project = PathBuf::from(&cwd)
                        .file_name()
                        .map(|s| s.to_string_lossy().to_string())
                        .unwrap_or_default();
                    let ts = str_or(v.get("timestamp")).parse::<u64>().unwrap_or(0) as f64 / 1000.0;
                    // 同一 (命令, 对话框, 秒级时刻) 去重，避免重试/重放重复计条
                    let dedup = (k.clone(), sess.clone(), (ts as i64) / 2);
                    if !seen.insert(dedup) {
                        continue;
                    }
                    out.push((k, title, short_cmd(&cmd), sess, project, cwd, ts));
                }
            }
        }
    }
    out.sort_by(|a, b| a.6.partial_cmp(&b.6).unwrap_or(std::cmp::Ordering::Equal));
    out
}

/// 扫最近 LOG_DAYS 天的 WorkBuddy 会话日志，抽 created / finalized 事件。
fn scan_logs() -> (HashMap<String, (f64, String)>, HashMap<String, (f64, String, f64)>) {
    let root = home().join(".workbuddy").join("logs");
    let mut created: HashMap<String, (f64, String)> = HashMap::new();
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
                    created.insert(id, (ts, extract_cmd(&line)));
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

/// 从 workbuddy.db 只读 sessionId -> 对话框标题。
fn scan_session_titles() -> HashMap<String, String> {
    let db = home().join(".workbuddy").join("workbuddy.db");
    if !db.exists() {
        return HashMap::new();
    }
    let mut out = HashMap::new();
    let sql = "select id, coalesce(nullif(custom_title,''), title) nm from sessions";
    if let Some(rows) = platform::sqlite_rows(&db, sql, Duration::from_secs(2)) {
        for r in rows {
            let id = str_or(r.get("id"));
            let nm = str_or(r.get("nm")).trim().to_string();
            if !id.is_empty() && !nm.is_empty() {
                out.insert(id, nm);
            }
        }
    }
    out
}

fn index_cached(fresh: bool) -> Index {
    if !fresh {
        if let Ok(g) = INDEX.lock() {
            if let Some((at, v)) = g.as_ref() {
                if at.elapsed() < IDX_TTL {
                    return v.clone();
                }
            }
        }
    }
    let items = scan_transcripts();
    let (created, ended) = scan_logs();
    let titles = scan_session_titles();
    let v = Index { items, created, ended, titles };
    if let Ok(mut g) = INDEX.lock() {
        *g = Some((Instant::now(), v.clone()));
    }
    v
}

/// 用最长字符安全公共前缀把日志 created 的 command 配对到转录清单。
fn match_item<'a>(cmd: &str, items: &'a [(String, String, String, String, String, String, f64)])
    -> Option<&'a (String, String, String, String, String, String, f64)>
{
    let key = cmd_key(cmd);
    if key.is_empty() {
        return None;
    }
    if let Some(x) = items.iter().find(|t| t.0 == key && !t.1.is_empty()) {
        return Some(x);
    }
    let mut best: Option<(&'a _, usize)> = None;
    for t in items {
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

/// 从 command 里抽「强特征」：脚本/可执行文件名、python -m 模块、监听端口。
/// 这些才会出现在真正干活进程的 argv 里；不能用通用路径/参数词，否则多个任务会误配同一进程。
fn cmd_features(cmd: &str) -> Vec<String> {
    let mut feats: Vec<String> = Vec::new();
    let toks: Vec<&str> = cmd
        .split(|c: char| c.is_whitespace() || c == ';' || c == '&' || c == '|' || c == '"' || c == '\'')
        .filter(|t| !t.is_empty())
        .collect();
    for (i, tok) in toks.iter().enumerate() {
        let base = tok.rsplit('/').next().unwrap_or(tok).trim_start_matches('-');
        let script = base.ends_with(".py")
            || base.ends_with(".sh")
            || base.ends_with(".js")
            || base.ends_with(".mjs")
            || base.ends_with(".gguf")
            || base.contains("llama-server")
            || base.contains("http.server")
            || base.contains("notes_server")
            || base.contains("gen_zimage")
            || base.contains("run_exp");
        if script && base.len() >= 5 {
            feats.push(base.to_string());
        }
        // python3 -m http.server 8899 → 模块名 + 端口
        if (base == "python3" || base == "python" || base == "python3.13") && i + 2 < toks.len() && toks[i + 1] == "-m" {
            let m = toks[i + 2].rsplit('/').next().unwrap_or(toks[i + 2]);
            if m.len() >= 5 {
                feats.push(m.to_string());
            }
            if let Ok(port) = toks[i + 3].parse::<u32>() {
                if port >= 1000 && port <= 65535 {
                    feats.push(toks[i + 3].to_string());
                }
            }
        }
        // --port 8089 / --port=8089
        if base == "port" || base.starts_with("port=") {
            let p = if base.starts_with("port=") { &base[5..] } else { toks.get(i + 1).copied().unwrap_or("") };
            if let Ok(port) = p.parse::<u32>() {
                if port >= 1000 && port <= 65535 {
                    feats.push(p.to_string());
                }
            }
        }
    }
    feats.sort_by_key(|s| std::cmp::Reverse(s.len()));
    feats.dedup();
    feats.truncate(10);
    feats
}

/// 扫进程表，按运行中任务的 command 强特征匹配真实进程，返回 cmd_key -> RSS(MB)。
fn running_rss(keys: &HashMap<String, String>) -> HashMap<String, f64> {
    if keys.is_empty() {
        return HashMap::new();
    }
    if let Ok(g) = RSS_CACHE.lock() {
        if let Some((at, v)) = g.as_ref() {
            if at.elapsed() < RSS_TTL {
                return v.clone();
            }
        }
    }
    let procs = procs::collect_procs();
    let mut out: HashMap<String, f64> = HashMap::new();
    for (key, cmd) in keys {
        let feats = cmd_features(cmd);
        if feats.is_empty() {
            continue;
        }
        // 打分：命中特征数优先，其次命中特征总长度；取最高分进程的 RSS
        let mut best: (usize, usize, f64) = (0, 0, 0.0);
        for p in &procs {
            // 跳过 WorkBuddy 沙箱 zsh 包装壳：它的 argv 含整条命令但不是实际干活的进程
            let argv = p.argv.join(" ");
            if argv.contains("sandbox-center-runtime-kit") && p.name.to_lowercase().contains("zsh") {
                continue;
            }
            let mut hit = 0usize;
            let mut w = 0usize;
            for f in &feats {
                if argv.contains(f.as_str()) {
                    hit += 1;
                    w += f.len();
                }
            }
            if hit == 0 {
                continue;
            }
            let mb = p.rss as f64 / 1048576.0;
            if (hit, w) > (best.0, best.1) || ((hit, w) == (best.0, best.1) && mb > best.2) {
                best = (hit, w, mb);
            }
        }
        if best.2 > 0.0 {
            out.insert(key.clone(), (best.2 * 10.0).round() / 10.0);
        }
    }
    if let Ok(mut g) = RSS_CACHE.lock() {
        *g = Some((Instant::now(), out.clone()));
    }
    out
}

struct TaskRec {
    id: String,
    title: String,
    cmd: String,
    cmd_key: String,
    status: String,
    started_at: f64,
    ended_at: Option<f64>,
    elapsed_sec: f64,
    session: String,
    session_title: String,
    project: String,
    cwd: String,
    rss_mb: Option<f64>,
}

fn self_note_path(ctx: &Ctx) -> PathBuf {
    ctx.runtime_dir.join("_本机工作").join("Agent自述.jsonl")
}

/// 并入 Agent自述.jsonl：兼容既有 at/agent/task/summary/project/source 字段，
/// 另加 kind=background_task 与 task_id/session/... 扩展；按稳定键去重追加。
fn append_records(ctx: &Ctx, rows: &[TaskRec]) -> String {
    let path = self_note_path(ctx);
    let mut seen: HashSet<String> = HashSet::new();
    if let Ok(file) = fs::File::open(&path) {
        for line in BufReader::new(file).lines().map_while(Result::ok) {
            if let Ok(v) = serde_json::from_str::<Value>(&line) {
                if str_or(v.get("kind")) == "background_task" {
                    let k = str_or(v.get("bg_key"));
                    if !k.is_empty() {
                        seen.insert(k);
                    }
                }
            }
        }
    }
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let now = now_secs();
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&path) {
        for r in rows {
            let key = if !r.id.is_empty() {
                format!("t:{}|{}", r.id, r.status)
            } else {
                format!("s:{}|{}|{}", r.session, r.cmd_key, r.started_at.round() as i64)
            };
            if seen.contains(&key) {
                continue;
            }
            seen.insert(key.clone());
            let rec = json!({
                "at": now,
                "agent": "WorkBuddy",
                "kind": "background_task",
                "bg_key": key,
                "task_id": r.id,
                "task": r.title,
                "summary": r.cmd,
                "command": r.cmd,
                "status": r.status,
                "started_at": r.started_at,
                "ended_at": r.ended_at,
                "elapsed_sec": r.elapsed_sec.round(),
                "rss_mb": r.rss_mb,
                "session": r.session,
                "session_title": r.session_title,
                "project": r.project,
                "cwd": r.cwd,
                "source": "WorkBuddy 后台任务",
            });
            if writeln!(f, "{}", rec).is_ok() {
                // 继续
            }
        }
    }
    path.to_string_lossy().to_string()
}

fn compute(ctx: &Ctx, fresh: bool) -> Value {
    let idx = index_cached(fresh);
    let now = now_secs();
    let mut all: Vec<TaskRec> = Vec::with_capacity(idx.items.len() + idx.created.len());

    // 1) 全量转录清单为底，按日志补 task_id / 运行态 / 结束时刻
    //    先把每条日志 created 配对到转录下标，避免清单×日志×清单的三重扫描
    let mut created_by_item: HashMap<usize, Vec<(String, f64)>> = HashMap::new();
    for (id, (ts, cmd)) in &idx.created {
        if let Some(t) = match_item(cmd, &idx.items) {
            if let Some(pos) = idx.items.iter().position(|x| std::ptr::eq(x, t)) {
                created_by_item.entry(pos).or_default().push((id.clone(), *ts));
            }
        }
    }
    let mut used_ids: HashSet<String> = HashSet::new();
    for (pos, (key, title, short, sess, project, cwd, started)) in idx.items.iter().enumerate() {
        // 找与该转录条目配对且时刻最接近的日志 created
        let mut hit_id: Option<String> = None;
        let mut hit_start: f64 = *started;
        let mut best_dt: f64 = 3600.0; // 转录 timestamp 与日志 created 容许 1 小时偏差
        if let Some(cands) = created_by_item.get(&pos) {
            for (id, ts) in cands {
                if used_ids.contains(id) {
                    continue;
                }
                let dt = (ts - started).abs();
                if dt < best_dt {
                    best_dt = dt;
                    hit_id = Some(id.clone());
                    hit_start = *ts;
                }
            }
        }
        let id = hit_id.unwrap_or_default();
        if !id.is_empty() {
            used_ids.insert(id.clone());
        }
        let (status, ended_at, elapsed_sec) = if !id.is_empty() {
            match idx.ended.get(&id) {
                Some((et, st, ms)) => (st.clone(), Some(*et), if *ms > 0.0 { *ms } else { *et - hit_start }),
                None => ("running".to_string(), None, (now - hit_start).max(0.0)),
            }
        } else {
            // 历史任务（日志已轮转）：按已完成处理
            ("completed".to_string(), None, 0.0)
        };
        let rss_mb = if status == "running" { Some(-1.0) } else { None }; // 占位，下面统一填充
        all.push(TaskRec {
            id, title: if title.is_empty() { short.clone() } else { title.clone() },
            cmd: short.clone(), cmd_key: key.clone(), status,
            started_at: hit_start, ended_at, elapsed_sec,
            session: sess.clone(),
            session_title: idx.titles.get(sess).cloned().unwrap_or_default(),
            project: project.clone(), cwd: cwd.clone(), rss_mb,
        });
    }

    // 2) 日志里 created 但转录里没配上的（极少），补进来
    for (id, (started, cmd)) in &idx.created {
        if used_ids.contains(id) {
            continue;
        }
        let hit = match_item(cmd, &idx.items);
        let (status, ended_at, elapsed_sec) = match idx.ended.get(id) {
            Some((et, st, ms)) => (st.clone(), Some(*et), if *ms > 0.0 { *ms } else { *et - started }),
            None => ("running".to_string(), None, (now - started).max(0.0)),
        };
        let title = hit.map(|t| t.1.clone()).filter(|s| !s.is_empty()).unwrap_or_else(|| short_cmd(cmd));
        let sess = hit.map(|t| t.3.clone()).unwrap_or_default();
        let project = hit.map(|t| t.4.clone()).unwrap_or_default();
        let cwd = hit.map(|t| t.5.clone()).unwrap_or_default();
        let rss_mb = if status == "running" { Some(-1.0) } else { None };
        all.push(TaskRec {
            id: id.clone(), title, cmd: short_cmd(cmd), cmd_key: cmd_key(cmd), status,
            started_at: *started, ended_at, elapsed_sec,
            session_title: idx.titles.get(&sess).cloned().unwrap_or_default(),
            session: sess, project, cwd, rss_mb,
        });
    }

    // 3) 运行中任务按 command 特征匹配进程 RSS
    let mut rss_keys: HashMap<String, String> = HashMap::new();
    for r in &all {
        if r.status == "running" {
            // 用完整归一化命令（cmd_key）做特征匹配，不能用截断的展示用 cmd
            rss_keys.insert(r.cmd_key.clone(), r.cmd_key.clone());
        }
    }
    let rss = running_rss(&rss_keys);
    for r in &mut all {
        if r.status == "running" {
            r.rss_mb = rss.get(&r.cmd_key).copied();
        }
    }

    all.sort_by(|a, b| b.started_at.partial_cmp(&a.started_at).unwrap_or(std::cmp::Ordering::Equal));
    let total = all.len();
    let file = append_records(ctx, &all);
    let mut running: Vec<Value> = Vec::new();
    let mut recent: Vec<Value> = Vec::new();
    let mut history: Vec<Value> = Vec::with_capacity(total);
    let mut projects: HashSet<String> = HashSet::new();
    for r in &all {
        if !r.project.is_empty() {
            projects.insert(r.project.clone());
        }
        let mut m = Map::new();
        m.insert("task_id".into(), json!(r.id));
        m.insert("title".into(), json!(r.title));
        m.insert("command".into(), json!(r.cmd));
        m.insert("status".into(), json!(r.status));
        m.insert("started_at".into(), json!(r.started_at.round()));
        m.insert("ended_at".into(), match r.ended_at { Some(x) => json!(x.round()), None => Value::Null });
        m.insert("elapsed_sec".into(), json!(r.elapsed_sec.round()));
        m.insert("session".into(), json!(r.session));
        m.insert("session_title".into(), json!(r.session_title));
        m.insert("project".into(), json!(r.project));
        m.insert("cwd".into(), json!(r.cwd));
        m.insert("rss_mb".into(), match r.rss_mb { Some(x) => json!(x), None => Value::Null });
        m.insert("agent".into(), json!("WorkBuddy"));
        let v = Value::Object(m);
        if r.status == "running" {
            running.push(v.clone());
        } else if recent.len() < MAX_RECENT {
            recent.push(v.clone());
        }
        if history.len() < 1200 {
            history.push(v);
        }
    }
    running.reverse(); // 运行中的按启动顺序（早的在前，跟 WorkBuddy 面板一致）
    let mut project_list: Vec<String> = projects.into_iter().collect();
    project_list.sort();
    let projects_n = project_list.len();
    json!({
        "ok": true,
        "running": running,
        "recent": recent,
        "history": history,
        "running_n": running.len(),
        "total": total,
        "projects": project_list,
        "projects_n": projects_n,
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
