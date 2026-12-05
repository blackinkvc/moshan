// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：中台本体自己的「启停账」—— 启动、退出、崩溃、换版本各落一行，
//       落在 `_本机工作/本体事件.jsonl`，供「本体启停」卡读。
// 不做：不判断「该不该重启」、不做守护；这里是**只记账**，决策留给外面。
//
// 为什么单独记：中台一天要开关、换包、重启很多次，但运行时数据（会话、
// token、心跳）只记「干了什么」，没有「机器什么时候不在」。出了问题先问
// 的恰恰是「几点断的、断了多久、是不是换了版本」—— 这三件从别处都推不出来：
//   · 心跳/会话按分钟聚合，短时间断线在里面看不出来；
//   · 版本号只留最后一次，换过几回不知道；
//   · 崩溃与正常关机的区别，只有启动时回头看一眼才知道（见 `payload` 的
//     crash 推断：boot 后面没跟 quit 就又 boot 了 = 上一段没善终）。
//
// 格式：一行一条，追加写；`ev` 取值
//   boot      服务起来（含 ver / pid / prev = 上次那段跑了多久）
//   quit      正常退出（含 secs = 这一段跑了多久）
//   app_open  桌面壳打开
//   app_close 桌面壳关闭
// 崩溃不单独写行 —— 推断出来的，别在文件里造二份真相。

use crate::paths::{self, Ctx};
use chrono::{Local, NaiveDateTime, TimeZone};
use serde_json::{json, Map, Value};
use std::io::Write;
use std::path::PathBuf;
use std::sync::OnceLock;

/// 本次进程的启动时刻（epoch 秒）。`quit` 用它算这一段跑了多久。
static BOOT_AT: OnceLock<i64> = OnceLock::new();

fn dir(ctx: &Ctx) -> PathBuf {
    ctx.runtime_dir.join("_本机工作")
}

pub fn log_file(ctx: &Ctx) -> PathBuf {
    dir(ctx).join("本体事件.jsonl")
}

fn now_ts() -> i64 {
    Local::now().timestamp()
}

fn fmt_ts(ts: i64) -> String {
    match Local.timestamp_opt(ts, 0) {
        chrono::LocalResult::Single(t) => t.format("%Y-%m-%d %H:%M:%S").to_string(),
        _ => String::new(),
    }
}

fn parse_ts(s: &str) -> Option<i64> {
    let head: String = s.chars().take(19).collect();
    NaiveDateTime::parse_from_str(&head, "%Y-%m-%d %H:%M:%S")
        .ok()
        .and_then(|d| Local.from_local_datetime(&d).single())
        .map(|d| d.timestamp())
}

/// 追加一行。目录不存在就建；**绝不因为记账失败把启动带崩**（磁盘满、外挂卷
/// 掉了都会走到这儿，那时服务更该起来）。
fn append(ctx: &Ctx, ev: &str, role: &str, extra: Map<String, Value>) {
    let f = log_file(ctx);
    if let Some(p) = f.parent() {
        let _ = std::fs::create_dir_all(p);
    }
    let mut m = Map::new();
    m.insert("t".into(), json!(fmt_ts(now_ts())));
    m.insert("ev".into(), json!(ev));
    m.insert("role".into(), json!(role));
    m.insert("ver".into(), json!(paths::VERSION));
    for (k, v) in extra {
        m.insert(k, v);
    }
    let line = serde_json::to_string(&Value::Object(m)).unwrap_or_default();
    if let Ok(mut fh) = std::fs::OpenOptions::new().create(true).append(true).open(&f) {
        let _ = writeln!(fh, "{line}");
        let _ = fh.flush();
    }
    trim(ctx);
}

/// 文件别无限长：超过 4000 行只留最后 2000 行。
/// 一年 500 次启停也就 1500 行，正常永远碰不到；碰到就是有东西在反复重启，
/// 那时候留最近 2000 行足够看，别让它把盘写满。
fn trim(ctx: &Ctx) {
    let f = log_file(ctx);
    let Ok(raw) = std::fs::read_to_string(&f) else { return };
    if raw.lines().count() <= 4000 {
        return;
    }
    let lines: Vec<&str> = raw.lines().collect();
    let keep = &lines[lines.len() - 2000..];
    let tmp = f.with_extension("jsonl.tmp");
    if std::fs::write(&tmp, format!("{}\n", keep.join("\n"))).is_ok() {
        let _ = std::fs::rename(&tmp, &f);
    }
}

/// 读全部事件（按文件顺序，即时间顺序）。坏行跳过 —— 崩溃那一刻可能写了一半。
fn read_all(ctx: &Ctx) -> Vec<Value> {
    let Ok(raw) = std::fs::read_to_string(log_file(ctx)) else {
        return Vec::new();
    };
    raw.lines()
        .filter(|l| !l.trim().is_empty())
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|v| v.get("ev").and_then(|x| x.as_str()).is_some())
        .collect()
}

/// 服务起来时记账。顺手把「上一段怎么结束的」带进来（前端不用自己推）。
pub fn on_boot(ctx: &Ctx) {
    let _ = BOOT_AT.set(now_ts());
    let all = read_all(ctx);
    let mut prev_boot: Option<(&str, i64)> = None;
    let mut closed = false;
    for e in &all {
        let ev = e.get("ev").and_then(|v| v.as_str()).unwrap_or("");
        let t = e.get("t").and_then(|v| v.as_str()).unwrap_or("");
        let role = e.get("role").and_then(|v| v.as_str()).unwrap_or("server");
        if role != "server" {
            continue;
        }
        match ev {
            "boot" => {
                prev_boot = Some((t, parse_ts(t).unwrap_or(0)));
                closed = false;
            }
            "quit" => closed = true,
            _ => {}
        }
    }
    let mut extra = Map::new();
    extra.insert("pid".into(), json!(std::process::id()));
    extra.insert("port".into(), json!(std::env::var("MOSHAN_RS_PORT").unwrap_or_default()));
    if let Some((t, ts)) = prev_boot {
        let secs = (now_ts() - ts).max(0);
        extra.insert("prev_secs".into(), json!(secs));
        extra.insert("prev_at".into(), json!(t));
        extra.insert("prev_ok".into(), json!(closed));
        // 上一段同一版本、且没善终 → 崩溃；不同版本 → 是换包，不算崩溃。
        let prev_ver = all
            .iter()
            .rev()
            .find(|e| {
                e.get("ev").and_then(|v| v.as_str()) == Some("boot")
                    && e.get("role").and_then(|v| v.as_str()).unwrap_or("server") == "server"
            })
            .and_then(|e| e.get("ver").and_then(|v| v.as_str()).map(|s| s.to_string()))
            .unwrap_or_default();
        extra.insert("prev_ver".into(), json!(prev_ver));
    }
    append(ctx, "boot", "server", extra);
}

/// 正常退出时记账。跑了多久从 `BOOT_AT` 算 —— 主循环那边不用再记一次。
pub fn on_quit(ctx: &Ctx) {
    let secs = BOOT_AT.get().map(|t| (now_ts() - t).max(0)).unwrap_or(0);
    let mut extra = Map::new();
    extra.insert("secs".into(), json!(secs));
    extra.insert("pid".into(), json!(std::process::id()));
    append(ctx, "quit", "server", extra);
}

/// 桌面壳（Swift 侧）也能写：`POST /api/lifecycle {"ev":"app_open"}`。
pub fn note_app(ctx: &Ctx, ev: &str, extra: Map<String, Value>) {
    let ok = matches!(ev, "app_open" | "app_close");
    if !ok {
        return;
    }
    append(ctx, ev, "app", extra);
}

/// 一段一段地读出来：启动次数、崩溃、平均在线、每天在线分钟、最近事件。
///
/// 崩溃是**推**出来的：boot 后面没跟 quit 就又 boot 了 → 上一段没善终。
/// 换版本的那种断开不算崩溃（`prev_ver` 与当前不同）。
pub fn payload(ctx: &Ctx, days: i64) -> Value {
    let all = read_all(ctx);
    let now = now_ts();
    let span = days.max(1) * 86400;
    let since = now - span;

    // 逐段收：每遇一次 boot 开一段，遇 quit 收尾。文件里可能有很久以前的，
    // 但「上一次启动」无论如何要读 —— 首页那句「从 X 起」靠它。
    struct Seg {
        role: String,
        boot: i64,
        ver: String,
        pid: i64,
        end: Option<i64>,
        ok: bool,
    }
    // 两条轨各开各的：服务的 boot/quit 与桌面壳的 app_open/app_close 是**两个进程**，
    // 互相不能收尾。第一版只用一个 slot，结果 app_open 把服务的段落判成「没善终」，
    // 一启动就显示崩溃 1 次 —— 这里按 role 分开。
    let mut segs: Vec<Seg> = Vec::new();
    let mut open: std::collections::HashMap<String, Seg> = Default::default();
    for e in &all {
        let ts = e.get("t").and_then(|v| v.as_str()).and_then(parse_ts).unwrap_or(0);
        let ev = e.get("ev").and_then(|v| v.as_str()).unwrap_or("");
        let role = e.get("role").and_then(|v| v.as_str()).unwrap_or("server").to_string();
        let ver = e
            .get("ver")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let pid = e.get("pid").and_then(|v| v.as_i64()).unwrap_or(0);
        match ev {
            "boot" | "app_open" => {
                if let Some(mut prev) = open.remove(&role) {
                    prev.end = Some(ts);
                    prev.ok = false;
                    segs.push(prev);
                }
                open.insert(role.clone(), Seg { role, boot: ts, ver, pid, end: None, ok: false });
            }
            "quit" | "app_close" => {
                if let Some(mut cur) = open.remove(&role) {
                    cur.end = Some(ts);
                    cur.ok = true;
                    segs.push(cur);
                }
            }
            _ => {}
        }
    }
    let running = open.remove("server").map(|s| json!({
        "since": fmt_ts(s.boot),
        "secs": (now - s.boot).max(0),
        "ver": s.ver,
        "pid": s.pid,
    }));

    let in_win: Vec<&Seg> = segs.iter().filter(|s| s.boot >= since || s.end.unwrap_or(now) >= since).collect();
    let boots = in_win.iter().filter(|s| s.role == "server").count();
    let app_opens = in_win.iter().filter(|s| s.role == "app").count();
    let crashes = in_win
        .iter()
        .filter(|s| s.role == "server" && !s.ok && s.end.is_some())
        .count();
    let done: Vec<&&Seg> = in_win.iter().filter(|s| s.end.is_some()).collect();
    let spans: Vec<i64> = done
        .iter()
        .map(|s| (s.end.unwrap_or(now) - s.boot).max(0))
        .collect();
    let avg = if spans.is_empty() { 0 } else { spans.iter().sum::<i64>() / spans.len() as i64 };
    let max = spans.iter().copied().max().unwrap_or(0);
    let online: i64 = spans.iter().sum();

    // 换版本：窗口内 boot 的 ver 去重，倒序
    let mut vers: Vec<(i64, String)> = in_win
        .iter()
        .filter(|s| s.role == "server" && !s.ver.is_empty())
        .map(|s| (s.boot, s.ver.clone()))
        .collect();
    vers.sort_by_key(|x| x.0);
    let mut uniq: Vec<String> = Vec::new();
    for (_, v) in &vers {
        if uniq.last().map(|l| l != v).unwrap_or(true) {
            uniq.push(v.clone());
        }
    }
    let updates = uniq.len().saturating_sub(1);

    // 每天在线分钟：把每段按天切开累加（跨天的那段两天各算各的）
    let mut per_day: std::collections::BTreeMap<String, (i64, i64)> = Default::default();
    for s in &in_win {
        if s.role != "server" {
            continue;
        }
        let end = s.end.unwrap_or(now).min(now);
        let mut t = s.boot.max(since);
        // 上限 40 天：假数据（比如上次启动时间被写成 1970）不至于把整条带涂满
        if end - t > 40 * 86400 {
            t = end - 40 * 86400;
        }
        while t < end {
            let day = fmt_ts(t);
            let day = day.chars().take(10).collect::<String>();
            let next_mid = day_end(t);
            let seg_end = end.min(next_mid);
            let e = per_day.entry(day).or_insert((0, 0));
            e.0 += 1; // 这天起过几次（只在该段的起始日累，下面 start 判过）
            e.1 += (seg_end - t).max(0);
            if seg_end <= t {
                break;
            }
            t = seg_end;
        }
    }
    // 上面按「段跨到哪天」累启动次数会重复，重算一遍：按 boot 的日期数
    let mut boot_day: std::collections::BTreeMap<String, i64> = Default::default();
    for s in &in_win {
        if s.role == "server" {
            let d = fmt_ts(s.boot).chars().take(10).collect::<String>();
            *boot_day.entry(d).or_insert(0) += 1;
        }
    }
    let mut days_out: Vec<Value> = Vec::new();
    for (d, (_, secs)) in per_day {
        // 有在线就至少记 1 分钟：差 20 秒的一次重启，显示成「0 分钟」会让人以为没开过
        let m = if secs > 0 { ((secs as f64) / 60.0).round().max(1.0) as i64 } else { 0 };
        days_out.push(json!({
            "d": d,
            "n": boot_day.get(&d).copied().unwrap_or(0),
            "mins": m,
        }));
    }

    // 最近事件：倒序，带这一段跑了多久
    let mut evs: Vec<Value> = Vec::new();
    // 当前还开着的那段也进列表（secs = null，前端显示「在跑」）——
    // 不然刚起来那一刻，第一行还是上一次退出，看着像服务没起。
    if let Some(s) = open.get("server") {
        evs.push(json!({
            "t": fmt_ts(s.boot), "ev": "boot", "ver": s.ver,
            "secs": Value::Null, "ok": false, "end": Value::Null, "role": "server",
        }));
    }
    for s in segs.iter().rev().take(80) {
        let dur = s.end.map(|e| (e - s.boot).max(0));
        evs.push(json!({
            "t": fmt_ts(s.boot),
            "ev": if s.role == "app" { "app_open" } else { "boot" },
            "ver": s.ver,
            "secs": dur,
            "ok": s.ok,
            "end": s.end.map(fmt_ts),
            "role": s.role,
        }));
    }

    json!({
        "days": days,
        "ver": paths::VERSION,
        "boots": boots,
        "app_opens": app_opens,
        "crashes": crashes,
        "updates": updates,
        "uptime_avg": avg,
        "uptime_max": max,
        "online_secs": online,
        "running": running,
        "versions": uniq,
        "days_arr": days_out,
        "events": evs,
        "file": log_file(ctx).to_string_lossy(),
        "total": segs.len(),
    })
}

/// 当天 24:00 的 epoch（本地时区）。
fn day_end(ts: i64) -> i64 {
    let d = fmt_ts(ts);
    let head: String = d.chars().take(10).collect();
    let base = NaiveDateTime::parse_from_str(&format!("{head} 00:00:00"), "%Y-%m-%d %H:%M:%S")
        .ok()
        .and_then(|x| Local.from_local_datetime(&x).single())
        .map(|x| x.timestamp())
        .unwrap_or(ts);
    base + 86400
}
