// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：本机 LM Studio 的 `server-logs` → token 账（本地推理，钱恒为 0）。
// 不做：不猜单价、不算钱；也不跨机 —— 每台机器读自己的日志。
//
// 为什么（2026-12-09）：EVO 上的客户端（Cherry Studio、VSCode 插件、LM Studio
// 自己的对话框）连的是那台机器的 `127.0.0.1:1234`，一次都不经过虫巢，中台的
// token 表就只有 WorkBuddy 那一份。LM Studio 会把每次 `/v1/chat/completions`
// 的响应体（含 `usage`）原样打进 server-log 的 DEBUG 行，所以本机自己就能读出来，
// 不依赖虫巢、也不要求接入程序在线。
//
// 口径（宁少勿多，与虫巢那份 `lm_parse_log` 保持一致）：
//   非流式 → `usage` 里的 prompt / completion，准；
//   流式   → 不打 usage，只能拿 llama.cpp 的 `n_gen = N` 当输出 token，
//            输入多少无从得知，记 0。
//
// 记账粒度是「文件」：一份文件里的大小是累计的，所以每个文件解析一次、按天相加就
// 对了，不需要做增量差分；文件变了（还在写）就重解析那一个文件，覆盖掉旧结果。
//
// 目录形状有两种，都得认：
//   macOS：server-logs/2026-12-09.1.log（日志文件直接躺在根下）
//   Windows/EVO：server-logs/2026-12/2026-12-09.1.log（按月分目录，虫巢那边也是
//     这么扫的）。而且 EVO 的中台是 SYSTEM + 计划任务起的，HOME/USERPROFILE 指向
//     systemprofile，真日志在 C:\Users\pamphile 下 —— 必须走 paths::user_homes()。

use super::util::{fnum, round_n};
use crate::paths;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Instant, SystemTime};

/// 一轮最多解析多少个文件（按文件名倒序取最新的）。日志单份能到十几 MB，
/// 全量重读会把 `/api/overview` 拖成几秒；有缓存兜着，冷启动也只扫这么多。
const MAX_FILES: usize = 60;
/// 冷启动一轮最多读多少字节（超过就只保留已经读过的，避免首次打开卡死）。
const MAX_BYTES: u64 = 160 * 1024 * 1024;

#[derive(Clone, Copy, Default)]
struct Parsed {
    calls: i64,
    stream: i64,
    p: i64,
    c: i64,
}

/// LM Studio 的日志根。Windows 在 `%USERPROFILE%\.lmstudio\server-logs`，
/// macOS 除了 `~/.lmstudio` 也见过放进 Application Support 的版本，都排上。
///
/// 用 `user_homes()` 而不是 `home_dir()`：EVO 上中台是 SYSTEM 起的，当前 HOME
/// 里一家客户端都没有，必须去 `C:\Users\*` 找真用户 —— 那是 paths.rs 里已有的
/// 公认做法（Cherry / Trae 的账源也走它）。
pub fn log_roots() -> Vec<PathBuf> {
    let mut out: Vec<PathBuf> = Vec::new();
    let mut push = |p: PathBuf| {
        if !out.contains(&p) {
            out.push(p);
        }
    };
    for home in paths::user_homes() {
        push(home.join(".lmstudio").join("server-logs"));
        #[cfg(target_os = "macos")]
        {
            push(home.join("Library").join("Application Support")
                    .join("LM Studio").join("server-logs"));
        }
    }
    #[cfg(windows)]
    {
        if let Some(app) = std::env::var_os("APPDATA").filter(|v| !v.is_empty()) {
            push(PathBuf::from(app).join("LM Studio").join("server-logs"));
        }
    }
    out
}

/// 从 `"prompt_tokens": 1234` 这种片段里把数字都加起来（键名前面带引号，
/// 后面的空格有没有都认）。
fn sum_key(text: &str, key: &str) -> i64 {
    let mut sum = 0i64;
    let mut from = 0usize;
    while let Some(i) = text[from..].find(key) {
        let mut j = from + i + key.len();
        let bytes = text.as_bytes();
        while j < bytes.len() && (bytes[j] == b' ' || bytes[j] == b'\t') {
            j += 1;
        }
        let start = j;
        while j < bytes.len() && bytes[j].is_ascii_digit() {
            j += 1;
        }
        if j > start {
            if let Ok(v) = text[start..j].parse::<i64>() {
                sum += v;
            }
        }
        from = if j > from { j } else { from + i + key.len() };
        if from >= text.len() {
            break;
        }
        if from <= i + key.len() {
            break; // 空转保护：键名长度为 0 之类的病态输入
        }
    }
    sum
}

fn count_of(text: &str, pat: &str) -> i64 {
    if pat.is_empty() {
        return 0;
    }
    text.matches(pat).count() as i64
}

/// `lm_parse_log` 的 Rust 版：一份日志 → 次数 / 流式次数 / 输入 / 输出。
pub fn parse_log(text: &str) -> (i64, i64, i64, i64) {
    let calls = count_of(text, "POST to /v1/chat/completions");
    // 日志里的 JSON 有时带空格有时不带，两种都数。
    let stream = count_of(text, "\"stream\": true") + count_of(text, "\"stream\":true");
    let p = sum_key(text, "\"prompt_tokens\":");
    let comp = sum_key(text, "\"completion_tokens\":");
    // llama.cpp 的 `n_gen = N`：流式那次实际生成了多少 token。偶尔比 usage
    // 还大（同一 slot 多次计时），所以取较大值兜底，不倒扣。
    let ngen = sum_key(text, "n_gen =");
    (calls, stream, p, comp.max(ngen))
}

fn sig_of(p: &Path) -> (u64, i64) {
    match std::fs::metadata(p) {
        Ok(m) => {
            let ns = m
                .modified()
                .ok()
                .and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok())
                .map(|d| d.as_nanos() as i64)
                .unwrap_or(0);
            (m.len(), ns)
        }
        Err(_) => (0, 0),
    }
}

/// 文件名前缀的 `YYYY-MM-DD`（`2026-12-09.1.log`）；认不出就用空串。
fn day_of(name: &str) -> String {
    let head: String = name.chars().take(10).collect();
    let ok = head.len() == 10
        && head.as_bytes()[4] == b'-'
        && head.as_bytes()[7] == b'-'
        && head
            .chars()
            .enumerate()
            .all(|(i, c)| i == 4 || i == 7 || c.is_ascii_digit());
    if ok { head } else { String::new() }
}

/// 目录名是不是 `YYYY-MM`（EVO 上 LM Studio 按月分目录）。
fn month_dir(name: &str) -> bool {
    if name.chars().count() != 7 {
        return false;
    }
    let b = name.as_bytes();
    b[4] == b'-'
        && b.iter().enumerate().all(|(i, c)| i == 4 || c.is_ascii_digit())
}

/// 把一个目录里的 *.log 收进来（只看这一层，不递归）。
fn scan_dir(dir: &Path, out: &mut Vec<PathBuf>) {
    if let Ok(rd) = std::fs::read_dir(dir) {
        for e in rd.flatten() {
            let p = e.path();
            if !p.is_file() {
                continue;
            }
            let n = p
                .file_name()
                .map(|s| s.to_string_lossy().to_string())
                .unwrap_or_default();
            if n.ends_with(".log") && !n.starts_with('.') {
                out.push(p);
            }
        }
    }
}

/// 所有候选根下的日志文件。每个根扫「根本身」+「YYYY-MM 子目录」。
/// 用完整路径做缓存 key，避免不同根下同名文件串账。
fn all_log_files() -> Vec<PathBuf> {
    let mut files: Vec<PathBuf> = Vec::new();
    for root in log_roots() {
        let mut here: Vec<PathBuf> = Vec::new();
        scan_dir(&root, &mut here);
        if let Ok(rd) = std::fs::read_dir(&root) {
            for e in rd.flatten() {
                let p = e.path();
                if !p.is_dir() {
                    continue;
                }
                let n = p
                    .file_name()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                if month_dir(&n) {
                    scan_dir(&p, &mut here);
                }
            }
        }
        files.extend(here);
    }
    files.sort_by(|a, b| {
        let na = a.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
        let nb = b.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
        nb.cmp(&na)
    });
    files
}

fn file_name_of(p: &Path) -> String {
    p.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default()
}

// (文件签名) → 解析结果。日志一天十几份、单份十几 MB，缓存必须按文件粒度。
static CACHE: Mutex<Option<Instant>> = Mutex::new(None);
static FILES: Mutex<Option<HashMap<String, ((u64, i64), Parsed)>>> = Mutex::new(None);

fn cached_sig() -> Option<Instant> {
    let g = match CACHE.lock() {
        Ok(g) => g,
        Err(e) => e.into_inner(),
    };
    *g
}

fn touch_cache() {
    let mut g = match CACHE.lock() {
        Ok(g) => g,
        Err(e) => e.into_inner(),
    };
    *g = Some(Instant::now());
}

/// `view(days)`：days=0 表示全部。跟 `/api/overview` 的其它段一样按 range 出。
pub fn view(days: i64) -> Value {
    let mut files = all_log_files();
    if files.is_empty() {
        return json!({
            "found": false,
            "root": log_roots().first().map(|p| p.to_string_lossy().to_string()).unwrap_or_default(),
            "files": 0, "calls": 0,
            "tokens": {"in": 0, "out": 0, "total": 0},
            "by_day": [],
            "all": {"calls": 0, "in": 0, "out": 0, "since": "", "until": ""},
            "stream_calls": 0,
            "note": "没有 server-logs 日志文件（LM Studio 没开日志，或这台机器没装）",
        });
    }
    files.truncate(MAX_FILES);
    let shown_root = files
        .iter()
        .find_map(|p| p.parent())
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default();

    // 逐个解析（命中缓存就不读盘）。缓存 key 用完整路径。
    let mut cache = {
        let g = match FILES.lock() {
            Ok(g) => g,
            Err(e) => e.into_inner(),
        };
        g.clone().unwrap_or_default()
    };
    // (缓存key, 文件名, 解析结果)
    let mut parsed_files: Vec<(String, String, Parsed)> = Vec::new();
    let mut read_bytes: u64 = 0;
    for path in &files {
        let key = path.to_string_lossy().to_string();
        let sig = sig_of(path);
        if sig.0 == 0 {
            continue;
        }
        if let Some((s, pv)) = cache.get(&key) {
            if *s == sig {
                parsed_files.push((key, file_name_of(path), *pv));
                continue;
            }
        }
        if read_bytes + sig.0 > MAX_BYTES && !parsed_files.is_empty() {
            continue; // 冷启动别为了旧日志把页面拖死
        }
        let data = match std::fs::read(path) {
            Ok(d) => d,
            Err(_) => continue,
        };
        read_bytes += data.len() as u64;
        let text = String::from_utf8_lossy(&data);
        let (calls, stream, p, c) = parse_log(&text);
        let pv = Parsed { calls, stream, p, c };
        cache.insert(key.clone(), (sig, pv));
        parsed_files.push((key, file_name_of(path), pv));
    }
    // 只留还在盘上的文件，别让缓存无限长（日志会按天轮转）
    let live: Vec<&String> = parsed_files.iter().map(|(k, _, _)| k).collect();
    cache.retain(|k, _| live.iter().any(|n| *n == k));
    {
        let mut g = match FILES.lock() {
            Ok(g) => g,
            Err(e) => e.into_inner(),
        };
        *g = Some(cache);
    }
    touch_cache();

    // 按天汇总
    let today = crate::hostwork::util::now_local().format("%Y-%m-%d").to_string();
    let cutoff: Option<String> = if days > 0 {
        Some(
            (crate::hostwork::util::now_local() - chrono::Duration::days(days - 1))
                .format("%Y-%m-%d")
                .to_string(),
        )
    } else {
        None
    };
    let mut by_day: Vec<(String, i64, i64, i64)> = Vec::new(); // (日, 次数, 输入, 输出)
    let mut all = (0i64, 0i64, 0i64); // (次, 进, 出)
    let mut stream_calls = 0i64;
    let mut since = String::new();
    let mut until = String::new();
    for (_, name, pv) in &parsed_files {
        let d = day_of(name);
        if d.is_empty() {
            continue;
        }
        all.0 += pv.calls;
        all.1 += pv.p;
        all.2 += pv.c;
        stream_calls += pv.stream;
        if since.is_empty() || d < since {
            since = d.clone();
        }
        if until.is_empty() || d > until {
            until = d.clone();
        }
        if let Some(c) = &cutoff {
            if &d < c {
                continue;
            }
        }
        match by_day.iter_mut().find(|(k, _, _, _)| *k == d) {
            Some((_, n, i, o)) => {
                *n += pv.calls;
                *i += pv.p;
                *o += pv.c;
            }
            None => by_day.push((d, pv.calls, pv.p, pv.c)),
        }
    }
    by_day.sort_by(|a, b| a.0.cmp(&b.0));

    let win_calls: i64 = by_day.iter().map(|x| x.1).sum();
    let win_in: i64 = by_day.iter().map(|x| x.2).sum();
    let win_out: i64 = by_day.iter().map(|x| x.3).sum();

    let by_day_out: Vec<Value> = by_day
        .iter()
        .map(|(d, n, i, o)| json!({"d": d, "n": n, "in": i, "out": o}))
        .collect();

    let mut out = Map::new();
    out.insert("found".into(), json!(true));
    out.insert("root".into(), Value::String(shown_root));
    out.insert("files".into(), json!(parsed_files.len()));
    out.insert("calls".into(), json!(win_calls));
    out.insert(
        "tokens".into(),
        json!({"in": win_in, "out": win_out, "total": win_in + win_out}),
    );
    out.insert("by_day".into(), Value::Array(by_day_out));
    out.insert(
        "all".into(),
        json!({"calls": all.0, "in": all.1, "out": all.2,
               "since": since, "until": until}),
    );
    out.insert("stream_calls".into(), json!(stream_calls));
    out.insert("today".into(), json!({
        "calls": by_day.iter().filter(|x| x.0 == today).map(|x| x.1).sum::<i64>(),
        "in": by_day.iter().filter(|x| x.0 == today).map(|x| x.2).sum::<i64>(),
        "out": by_day.iter().filter(|x| x.0 == today).map(|x| x.3).sum::<i64>(),
    }));
    out.insert("at".into(), Value::String(crate::hostwork::util::now_hms()));
    Value::Object(out)
}

/// `/api/overview` 里那一段的降级壳（读日志 panic 时用）。
pub fn empty() -> Value {
    json!({
        "found": false, "root": "", "files": 0, "calls": 0,
        "tokens": {"in": 0, "out": 0, "total": 0},
        "by_day": [],
        "all": {"calls": 0, "in": 0, "out": 0, "since": "", "until": ""},
        "stream_calls": 0, "at": "", "note": "读取失败",
    })
}

#[allow(dead_code)]
fn _unused(v: f64) -> Value {
    fnum(round_n(v, 2))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sums_usage_and_ngen() {
        let log = r#"
[DEBUG] POST to /v1/chat/completions
{"usage":{"prompt_tokens": 120, "completion_tokens": 33}}
[DEBUG] POST to /v1/chat/completions
{"usage":{"prompt_tokens":80,"completion_tokens":7}}
n_gen = 41
"#;
        let (calls, stream, p, c) = parse_log(log);
        assert_eq!(calls, 2);
        assert_eq!(stream, 0);
        assert_eq!(p, 200);
        // completion 33+7=40 < n_gen 41 → 取较大值
        assert_eq!(c, 41);
    }

    #[test]
    fn counts_stream_flag_both_spellings() {
        let log = r#"{"stream": true} {"stream":true} POST to /v1/chat/completions"#;
        let (calls, stream, _, _) = parse_log(log);
        assert_eq!(calls, 1);
        assert_eq!(stream, 2);
    }

    #[test]
    fn day_prefix() {
        assert_eq!(day_of("2026-12-09.1.log"), "2026-12-09");
        assert_eq!(day_of("2026-12-09.log"), "2026-12-09");
        assert_eq!(day_of("random.log"), "");
    }

    #[test]
    fn month_dirs() {
        assert!(month_dir("2026-12"));
        assert!(month_dir("2026-01"));
        assert!(!month_dir("2026-12-09"));
        assert!(!month_dir("logs"));
        assert!(!month_dir("2026/12"));
    }

    /// 把一份日志同时放进「根目录」和「YYYY-MM 子目录」，两者都得被收进来。
    #[test]
    fn scans_root_and_month_subdir() {
        let base = std::env::temp_dir().join(format!(
            "moshan-lmtest-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let month = base.join("2026-12");
        std::fs::create_dir_all(&month).unwrap();
        std::fs::write(base.join("2026-12-01.1.log"), "POST to /v1/chat/completions\n\"prompt_tokens\":10\n").unwrap();
        std::fs::write(month.join("2026-12-09.1.log"), "POST to /v1/chat/completions\n\"prompt_tokens\":20\n").unwrap();
        // 非月份目录不该被扫
        let other = base.join("random");
        std::fs::create_dir_all(&other).unwrap();
        std::fs::write(other.join("2026-12-08.1.log"), "POST to /v1/chat/completions\n\"prompt_tokens\":999\n").unwrap();

        let mut got: Vec<PathBuf> = Vec::new();
        scan_dir(&base, &mut got);
        if let Ok(rd) = std::fs::read_dir(&base) {
            for e in rd.flatten() {
                let p = e.path();
                if p.is_dir() {
                    let n = p.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
                    if month_dir(&n) {
                        scan_dir(&p, &mut got);
                    }
                }
            }
        }
        assert_eq!(got.len(), 2, "根目录 + 月份目录各一份，随机目录不算");
        assert!(got.iter().any(|p| p.file_name().unwrap() == "2026-12-01.1.log"));
        assert!(got.iter().any(|p| p.file_name().unwrap() == "2026-12-09.1.log"));
        let _ = std::fs::remove_dir_all(&base);
    }
}
