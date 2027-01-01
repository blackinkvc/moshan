// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：`moshan/brief.py` 的 Rust 版 —— 每日简报的生成 / 读 / 推送入口（3 条路由）。
// 不做：定时器本身（`scheduler_loop` / `_tick` 的抢牌与 sent 账）在
//       `routes/w5d/brief_push.rs`，那里复用本文件的 `build` 与 `push_only`。
//
// 数据文件：`<数据根>/10-系统记录/简报/<日期>.json`（indent=1）与 `<日期>.md`。

use super::dashrs;
use super::hostwork;
use super::util::{self, get, int0, s_or, truthy};
use chrono::Datelike;
use crate::paths::Ctx;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const TEXT_MAX: usize = 900;
const MEM_TTL_SECS: f64 = 120.0;

fn brief_root(ctx: &Ctx) -> PathBuf {
    if let Some(a) = ctx.cfg.get("allowed_roots").and_then(|x| x.as_array()) {
        if let Some(first) = a.first() {
            let s = s_or(first);
            if !s.is_empty() {
                return PathBuf::from(s);
            }
        }
    }
    util::home().join("Documents").join("AI项目")
}

fn brief_dir(root: &Path) -> PathBuf {
    let d = root.join("10-系统记录").join("简报");
    util::ensure_dir(&d);
    d
}

// ---------------------------------------------------------------- 播报选卡

/// 「哪几段真的发到微信」—— 用户 2026-12-02 要的手动勾选。
///
/// 存 `_工作台/brief-push.json`，**没有这个文件 = 全段都播**。默认值必须等于老行为，
/// 否则升级后没点过设置的人会突然少收几条。
/// 存服务端而不是 localStorage：微信是服务端在发，网页和原生两个前端也得看同一份。
fn sel_file(ctx: &Ctx) -> PathBuf {
    ctx.runtime_dir.join("_工作台").join("brief-push.json")
}

pub fn push_sel(ctx: &Ctx) -> Option<Vec<String>> {
    let v = util::load_json(&sel_file(ctx))?;
    let a = v.get("ids").and_then(|x| x.as_array())?;
    Some(a.iter().map(s_or).filter(|x| !x.is_empty()).collect())
}

pub fn set_push_sel(ctx: &Ctx, ids: &[String]) -> Value {
    let p = sel_file(ctx);
    if let Some(d) = p.parent() {
        util::ensure_dir(d);
    }
    let ok = util::write_json(&p, &json!({"ids": ids, "at": util::now_stamp()}), 1).is_ok();
    json!({"ok": ok, "ids": ids})
}

fn in_sel(sel: &Option<Vec<String>>, id: &str) -> bool {
    sel.as_ref().map_or(true, |v| v.iter().any(|x| x == id))
}

/// 把选卡落到一份已生成的简报上：每段补 `push` 真/假，`text` 按**选中**的段重编号。
/// 只发 3 条却写着 1/5、2/5，收的人会以为漏了两条 —— 编号得跟着实际条数走。
pub fn apply_sel(ctx: &Ctx, data: &Value) -> Value {
    let sel = push_sel(ctx);
    let mut d = data.clone();
    let day = s_or(get(&d, "day"));
    let secs = match d.get_mut("sections").and_then(|x| x.as_array_mut()) {
        Some(a) => a,
        None => return d,
    };
    let total = secs.iter().filter(|s| in_sel(&sel, &s_or(get(s, "id")))).count();
    let mut n = 0usize;
    for s in secs.iter_mut() {
        let sid = s_or(get(s, "id"));
        let on = in_sel(&sel, &sid);
        let text = if on {
            n += 1;
            render_text(s, &day, n, total)
        } else {
            String::new()
        };
        if let Some(o) = s.as_object_mut() {
            o.insert("push".to_string(), json!(on));
            o.insert("text".to_string(), json!(text));
        }
    }
    if let Some(o) = d.as_object_mut() {
        o.insert(
            "push_sel".to_string(),
            match &sel {
                Some(v) => json!(v),
                None => Value::Null,
            },
        );
    }
    d
}

// ---------------------------------------------------------------- 手改文字（2026-12-16）

/// 手改的播报文字，单独存 `<日期>.edit.json`，不动当天那份自动产物。
///
/// 为什么不直接改 `<日期>.json`：那份每天 00:00 自动生成一次，重建（`/api/brief/run`）
/// 也会整份重写。覆盖件单独放，重建自动账不会把手改的字冲掉；要恢复自动，删掉这份就行。
/// 存在中台本体而不是虫巢：网页 / 工作台 / 微信播报读的是同一份，改一处三处都变。
fn edit_file(ctx: &Ctx, day: &str) -> PathBuf {
    brief_dir(&ctx.runtime_dir).join(format!("{}.edit.json", day))
}

fn load_edit(ctx: &Ctx, day: &str) -> Value {
    util::load_json(&edit_file(ctx, day)).unwrap_or(json!({}))
}

// ---- 文案 / 数据分段（2026-12-16 二改）----
// 用户定的口径：**数值类数据锁定不可改，文字文案可改**。
// 每段的 title / head / lines 拆成片段：c=文案（可改）、d=数据（自动算，锁定）、s=分隔符（锁定）。
// 自动产物同时带纯文本（老前端 / 微信）和 parts（工作台编辑模式按片段渲染）。

fn seg(k: &str, v: impl Into<String>) -> Value {
    json!({"k": k, "v": v.into()})
}
fn sc(v: impl Into<String>) -> Value {
    seg("c", v)
}
fn sd(v: impl Into<String>) -> Value {
    seg("d", v)
}
fn ss(v: impl Into<String>) -> Value {
    seg("s", v)
}

fn segs_join(segs: &[Value]) -> String {
    let mut out = String::new();
    for s in segs {
        out.push_str(&s_or(get(s, "v")));
    }
    out
}

/// 一段的三件套：纯文本 + 分段。
fn mk_parts(title: Vec<Value>, head: Vec<Value>, lines: Vec<Vec<Value>>) -> Value {
    let t = segs_join(&title);
    let h = segs_join(&head);
    let ls: Vec<String> = lines.iter().map(|l| segs_join(l)).collect();
    let lp: Vec<Value> = lines.iter().map(|l| json!(l)).collect();
    json!({
        "title": t,
        "head": h,
        "lines": ls,
        "parts": {
            "title": json!(title),
            "head": json!(head),
            "lines": Value::Array(lp),
        }
    })
}

fn with_parts(mut base: Value, p: &Value) -> Value {
    if let Some(o) = base.as_object_mut() {
        for k in ["title", "head", "lines"] {
            if let Some(v) = p.get(k) {
                o.insert(k.to_string(), v.clone());
            }
        }
        if let Some(v) = p.get("parts") {
            o.insert("parts".to_string(), v.clone());
        }
    }
    base
}

fn clip_seg(s: &str, n: usize) -> String {
    let clean = s.replace(['\r', '\n'], " ");
    clean.chars().take(n).collect()
}

fn norm_segs(v: &Value, max_chars: usize) -> Option<Vec<Value>> {
    let a = v.as_array()?;
    let mut out: Vec<Value> = Vec::new();
    for sg in a.iter().take(32) {
        let k = match s_or(get(sg, "k")).as_str() {
            "d" => "d",
            "s" => "s",
            _ => "c",
        };
        let txt = s_or(get(sg, "v"));
        out.push(json!({"k": k, "v": clip_seg(&txt, max_chars)}));
    }
    Some(out)
}

fn field_segs(v: &Value, max_chars: usize) -> Option<Vec<Value>> {
    // 老调用方直接发字符串：整段当文案
    if let Some(s) = v.as_str() {
        return Some(vec![sc(clip_seg(s, max_chars))]);
    }
    norm_segs(v, max_chars)
}

fn line_segs(v: &Value) -> Option<Vec<Vec<Value>>> {
    let a = v.as_array()?;
    let mut out: Vec<Vec<Value>> = Vec::new();
    for ln in a.iter() {
        let segs = if ln.is_array() {
            norm_segs(ln, 500)?
        } else {
            // 老格式：一行一个字符串，整行算文案
            let s = s_or(ln);
            vec![sc(clip_seg(s.trim_end(), 500))]
        };
        out.push(segs);
    }
    while out.first().map(|x| x.is_empty()).unwrap_or(false) {
        out.remove(0);
    }
    while out.last().map(|x| x.is_empty()).unwrap_or(false) {
        out.pop();
    }
    out.truncate(16);
    Some(out)
}

/// 叠一个字段：片段种类对得上就按位合并（文案取手改、数据/分隔符取最新自动值）；
/// 对不上（模板改了或老格式整段覆盖）就用存件原样，别把手改的字丢了。
fn merge_segs(auto: &[Value], stored: &[Value]) -> Vec<Value> {
    let same = auto.len() == stored.len()
        && auto
            .iter()
            .zip(stored.iter())
            .all(|(a, b)| s_or(get(a, "k")) == s_or(get(b, "k")));
    if same {
        auto.iter()
            .zip(stored.iter())
            .map(|(a, b)| {
                if s_or(get(a, "k")) == "c" {
                    b.clone()
                } else {
                    a.clone()
                }
            })
            .collect()
    } else {
        stored.to_vec()
    }
}

/// 把这份日期的手改叠在刚算好的播报上，`text` 仍由 `apply_sel` 按覆盖后的段重新拼
/// （微信发出去的就是手改后的字）。
fn apply_edits(ctx: &Ctx, day: &str, data: &Value) -> Value {
    let ed = load_edit(ctx, day);
    let Some(secs) = ed.get("sections").and_then(|x| x.as_object()) else {
        return data.clone();
    };
    if secs.is_empty() {
        return data.clone();
    }
    let mut d = data.clone();
    if let Some(list) = d.get_mut("sections").and_then(|x| x.as_array_mut()) {
        for s in list.iter_mut() {
            let id = s_or(get(s, "id"));
            let Some(e) = secs.get(&id).and_then(|x| x.as_object()) else {
                continue;
            };
            let Some(obj) = s.as_object_mut() else { continue };
            let mut parts = obj.get("parts").cloned().unwrap_or(json!({}));
            let mut touched = false;
            for field in ["title", "head"] {
                let Some(ev) = e.get(field) else { continue };
                let maxc = if field == "title" { 32 } else { 120 };
                let Some(stored) = field_segs(ev, maxc) else { continue };
                let auto: Vec<Value> = parts
                    .get(field)
                    .and_then(|x| x.as_array())
                    .cloned()
                    .unwrap_or_default();
                let merged = if auto.is_empty() {
                    stored
                } else {
                    merge_segs(&auto, &stored)
                };
                obj.insert(field.to_string(), json!(segs_join(&merged)));
                if let Some(po) = parts.as_object_mut() {
                    po.insert(field.to_string(), json!(merged));
                }
                touched = true;
            }
            if let Some(ev) = e.get("lines") {
                if let Some(stored_lines) = line_segs(ev) {
                    let auto_lines: Vec<Vec<Value>> = parts
                        .get("lines")
                        .and_then(|x| x.as_array())
                        .map(|a| {
                            a.iter()
                                .map(|l| l.as_array().cloned().unwrap_or_default())
                                .collect()
                        })
                        .unwrap_or_default();
                    let merged_lines: Vec<Vec<Value>> = if auto_lines.len() == stored_lines.len() {
                        auto_lines
                            .iter()
                            .zip(stored_lines.iter())
                            .map(|(a, b)| merge_segs(a, b))
                            .collect()
                    } else {
                        stored_lines
                    };
                    let txt: Vec<String> = merged_lines.iter().map(|l| segs_join(l)).collect();
                    obj.insert("lines".to_string(), json!(txt));
                    if let Some(po) = parts.as_object_mut() {
                        let lp: Vec<Value> = merged_lines.iter().map(|l| json!(l)).collect();
                        po.insert("lines".to_string(), Value::Array(lp));
                    }
                    touched = true;
                }
            }
            if touched {
                obj.insert("parts".to_string(), parts);
                obj.insert("edited".to_string(), json!(true));
            }
        }
    }
    d
}

/// 存手改（新格式）：`{day, sections:[{id, parts:{title:[seg],head:[seg],lines:[[seg]]}}], reset_ids?, reset?}`。
/// 也兼容老格式 `{id,title:'…',head:'…',lines:['…']}`（虫巢弹窗整段覆盖）。
/// 存的是片段表，纯文本替换，不重新算账。
pub fn set_edit(ctx: &Ctx, b: &Value) -> Value {
    let day = s_or(get(b, "day"));
    if day.is_empty() || day.len() != 10 {
        return json!({"ok": false, "error": "没给有效日期（YYYY-MM-DD）"});
    }
    let p = edit_file(ctx, &day);
    if truthy(get(b, "reset")) {
        let _ = std::fs::remove_file(&p);
        return json!({"ok": true, "day": day, "reset": true, "edited": []});
    }
    let cur = load_edit(ctx, &day);
    let mut map: serde_json::Map<String, Value> = cur
        .get("sections")
        .and_then(|x| x.as_object())
        .cloned()
        .unwrap_or_default();
    if let Some(ids) = b.get("reset_ids").and_then(|x| x.as_array()) {
        for id in ids {
            map.remove(&s_or(id));
        }
    }
    for s in b.get("sections").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        let id = s_or(get(&s, "id"));
        if id.is_empty() {
            continue;
        }
        // 新格式把字段放在 parts 里；老格式直接放在段上
        let src = s.get("parts").unwrap_or(&s);
        let mut e = serde_json::Map::new();
        if let Some(t) = src.get("title") {
            if let Some(v) = field_segs(t, 32) {
                e.insert("title".to_string(), json!(v));
            }
        }
        if let Some(h) = src.get("head") {
            if let Some(v) = field_segs(h, 120) {
                e.insert("head".to_string(), json!(v));
            }
        }
        if let Some(l) = src.get("lines") {
            if let Some(v) = line_segs(l) {
                e.insert("lines".to_string(), json!(v));
            }
        }
        if !e.is_empty() {
            map.insert(id, Value::Object(e));
        }
    }
    if map.is_empty() {
        let _ = std::fs::remove_file(&p);
        return json!({"ok": true, "day": day, "edited": []});
    }
    let out = json!({
        "day": day,
        "at": util::now_stamp(),
        "v": 2,
        "sections": Value::Object(map.clone()),
    });
    let ok = util::write_json(&p, &out, 1).is_ok();
    let ids: Vec<String> = map.keys().cloned().collect();
    json!({"ok": ok, "day": day, "edited": ids})
}

// ---------------------------------------------------------------- 小工具

fn wan(n: i64) -> String {
    if n >= 10000 {
        format!("{} 万", util::f1(n as f64 / 10000.0))
    } else {
        n.to_string()
    }
}

fn cut(s: &str, n: usize) -> String {
    let joined = s.split_whitespace().collect::<Vec<_>>().join(" ");
    let len = joined.chars().count();
    if len <= n {
        joined
    } else {
        format!("{}…", util::cut(&joined, n - 1))
    }
}

fn weekday_cn(day: &str) -> String {
    let Ok(d) = chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d") else {
        return String::new();
    };
    let names = ["一", "二", "三", "四", "五", "六", "日"];
    format!("周{}", names[d.weekday().num_days_from_monday() as usize])
}

fn yest_of(day: &str) -> String {
    let d = util::parse_date(day).unwrap_or_else(|| util::now_local().date_naive());
    (d - chrono::Duration::days(1)).format("%Y-%m-%d").to_string()
}

// ---------------------------------------------------------------- 各段取数

struct Middle {
    svcs: Vec<Value>,
    disk: Value,
    gal: Value,
    /// 08-阅读 那一套（存文章）。「存图」是 04-存图，「存文章」是这里 —— 播报里
    /// 两项分开报，用户看的是「我昨天存了图还是存了文」。
    reader: Value,
    hb: Value,
    g_day: i64,
    img_day: i64,
}

fn middle(ctx: &Ctx, root: &Path) -> Middle {
    let svcs = dashrs::services();
    let disk = dashrs::disk(root);
    let gal = dashrs::gallery(root);
    let reader = crate::routes::w5a::images::reader(root);
    let hb_file = crate::paths::rt_join(ctx, "10-系统记录").join("心跳").join("最新.json");
    let hb = match util::load_json(&hb_file) {
        Some(v) if truthy(&v) => v,
        _ => dashrs::heartbeat(&ctx.runtime_dir),
    };
    let hb = {
        let checks = hb.get("checks").and_then(|x| x.as_array()).cloned().unwrap_or_default();
        let bad: Vec<Value> = checks
            .iter()
            .filter(|c| !truthy(get(c, "ok")))
            .cloned()
            .collect();
        json!({
            "ok": hb.get("ok").cloned().unwrap_or(Value::Null),
            "at": s_or(get(&hb, "at")),
            "bad": bad,
        })
    };
    let _ = ctx;
    Middle { svcs, disk, gal, reader, hb, g_day: 0, img_day: 0 }
}

fn gallery_day(root: &Path, day: &str) -> (i64, i64) {
    let idx = util::load_json(&root.join("04-存图").join("_索引.json")).unwrap_or(json!({}));
    let arts = idx.get("articles").and_then(|a| a.as_array()).cloned().unwrap_or_default();
    let mut g = 0;
    let mut n = 0;
    for a in arts {
        if util::cut(&s_or(get(&a, "archived_at")), 10) != day {
            continue;
        }
        g += 1;
        n += int0(get(&a, "count"));
    }
    (g, n)
}

fn empty_tokens() -> Value {
    json!({
        "in": 0, "out": 0, "cached": 0, "calls": 0, "total": 0,
        "models": [], "sessions": [], "cost": Value::Null, "points": Value::Null,
        "currency": "¥", "unpriced": [], "cache_hit": Value::Null, "ok": false,
    })
}

fn tokens(ctx: &Ctx, day: &str) -> Value {
    let empty = empty_tokens();
    let price_cfg = hostwork::price_config(ctx);
    let mut by_model: Vec<(String, Value)> = Vec::new();
    let mut calls: i64 = 0;
    let mut sess: Vec<Value> = Vec::new();
    for s in hostwork::sessions_snapshot(ctx) {
        let Some(dm) = s.get("days").and_then(|d| d.get(day)) else {
            continue;
        };
        calls += int0(get(dm, "calls"));
        if let Some(Value::Object(models)) = dm.get("models") {
            for (m, v) in models {
                let idx = match by_model.iter().position(|(k, _)| k == m) {
                    Some(i) => i,
                    None => {
                        by_model.push((m.clone(), json!({"in": 0, "out": 0, "cached": 0, "n": 0})));
                        by_model.len() - 1
                    }
                };
                let slot = &mut by_model[idx].1;
                for k in ["in", "out", "cached", "n"] {
                    let cur = int0(get(slot, k)) + int0(get(v, k));
                    if let Some(o) = slot.as_object_mut() {
                        o.insert(k.to_string(), json!(cur));
                    }
                }
            }
        }
        let mut title = s_or(get(&s, "title")).trim().to_string();
        let utt = s.get("utt").and_then(|u| u.as_array()).cloned().unwrap_or_default();
        if title.is_empty() {
            if let Some(last) = utt.last() {
                title = match last {
                    Value::Array(a) => a.get(1).map(util::pystr).unwrap_or_default(),
                    _ => String::new(),
                };
            }
        }
        if !title.is_empty() {
            sess.push(json!({
                "title": title,
                "calls": int0(get(dm, "calls")),
                "tokens": int0(get(dm, "in")) + int0(get(dm, "out")),
                "proj": s_or(get(&s, "proj")),
            }));
        }
    }
    sess.sort_by(|a, b| int0(get(b, "tokens")).cmp(&int0(get(a, "tokens"))));
    let sessions: Vec<Value> = sess.iter().take(10).cloned().collect();
    let mut base = empty.clone();
    if let Some(o) = base.as_object_mut() {
        o.insert("sessions".into(), json!(sessions));
        o.insert("ok".into(), json!(true));
    }
    if by_model.is_empty() {
        return base;
    }
    let tin: i64 = by_model.iter().map(|(_, v)| int0(get(v, "in"))).sum();
    let tout: i64 = by_model.iter().map(|(_, v)| int0(get(v, "out"))).sum();
    let cached: i64 = by_model.iter().map(|(_, v)| int0(get(v, "cached"))).sum();
    let mut cost = 0.0;
    let mut points = 0.0;
    let mut any_cost = false;
    let mut any_pts = false;
    let mut unpriced: Vec<String> = Vec::new();
    let mut rows: Vec<Value> = Vec::new();
    let mut order: Vec<usize> = (0..by_model.len()).collect();
    order.sort_by(|a, b| {
        let sa = int0(get(&by_model[*a].1, "in")) + int0(get(&by_model[*a].1, "out"));
        let sb = int0(get(&by_model[*b].1, "in")) + int0(get(&by_model[*b].1, "out"));
        sb.cmp(&sa)
    });
    for i in order {
        let (m, v) = &by_model[i];
        let price = hostwork::price_for(m, &price_cfg);
        let (pt, ct) = hostwork::cost_of(v, &price);
        if let Some(c) = ct {
            cost += c;
            any_cost = true;
        }
        if let Some(p) = pt {
            points += p;
            any_pts = true;
        }
        if ct.is_none() && pt.is_none() {
            unpriced.push(m.clone());
        }
        rows.push(json!({
            "model": m,
            "in": int0(get(v, "in")),
            "out": int0(get(v, "out")),
            "cached": int0(get(v, "cached")),
            "n": int0(get(v, "n")),
            "cost": ct.map(|x| json!(util::py_round(x, 2))).unwrap_or(Value::Null),
            "points": pt.map(|x| json!(util::py_round(x, 1))).unwrap_or(Value::Null),
        }));
    }
    let cache_hit = if tin != 0 {
        json!(util::py_round(cached as f64 / tin as f64, 3))
    } else {
        Value::Null
    };
    json!({
        "in": tin, "out": tout, "cached": cached, "calls": calls,
        "total": tin + tout,
        "models": rows.iter().take(6).cloned().collect::<Vec<_>>(),
        "sessions": sess.iter().take(10).cloned().collect::<Vec<_>>(),
        "cost": if any_cost { json!(util::py_round(cost, 2)) } else { Value::Null },
        "points": if any_pts { json!(util::py_round(points, 1)) } else { Value::Null },
        "currency": s_or(get(&price_cfg, "currency")),
        "unpriced": unpriced.iter().take(4).cloned().collect::<Vec<_>>(),
        "cache_hit": cache_hit,
        "ok": true,
    })
}

fn works(root: &Path, yest: &str, today: &str, t: &Value) -> Value {
    let mut done: Vec<String> = Vec::new();
    let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();
    let add = |txt: &str, done: &mut Vec<String>, seen: &mut std::collections::HashSet<String>| {
        let txt = cut(txt, 52);
        if !txt.is_empty() && !seen.contains(&txt) {
            seen.insert(txt.clone());
            done.push(txt);
        }
    };
    const FILLER: [&str; 9] = ["继续", "好的", "可以", "对", "嗯", "是的", "行", "OK", "ok"];
    for s in t.get("sessions").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        let title = s_or(get(&s, "title")).trim().to_string();
        if title.is_empty() || FILLER.contains(&title.as_str()) || title.chars().count() < 4 {
            continue;
        }
        add(&title, &mut done, &mut seen);
        if done.len() >= 5 {
            break;
        }
    }
    let flow = util::load_json(&root.join("09-个人工作台").join("流水").join("流水.json"))
        .unwrap_or(json!({}));
    for d in flow.get("days").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        if s_or(get(&d, "date")) != yest {
            continue;
        }
        for it in d.get("items").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
            if int0(get(&it, "level")) > 1 {
                continue;
            }
            add(&s_or(get(&it, "text")), &mut done, &mut seen);
        }
    }
    let notes = util::load_json(&root.join("09-个人工作台").join("notes.json")).unwrap_or(json!({}));
    let mut todo_rows: Vec<(i64, String)> = Vec::new();
    let mut ev_rows: Vec<String> = Vec::new();
    for t2 in notes.get("todos").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        if truthy(get(&t2, "done")) {
            continue;
        }
        let due = s_or(get(&t2, "due"));
        if !due.is_empty() && due.as_str() > today {
            continue;
        }
        let tag = if !due.is_empty() && due.as_str() < today {
            "（逾期）"
        } else if due == today {
            "（今天）"
        } else {
            ""
        };
        let rank = if !due.is_empty() && due.as_str() < today {
            0
        } else if due == today {
            1
        } else {
            2
        };
        todo_rows.push((rank, format!("{}{}", cut(&s_or(get(&t2, "text")), 40), tag)));
    }
    for ev in notes.get("events").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        if s_or(get(&ev, "date")) != today {
            continue;
        }
        let extra = [get(&ev, "time"), get(&ev, "to")]
            .into_iter()
            .filter(|x| truthy(x))
            .map(util::pystr)
            .collect::<Vec<_>>()
            .join(" ");
        let title = {
            let ttl = s_or(get(&ev, "title"));
            if ttl.is_empty() { "行程".to_string() } else { ttl }
        };
        let body = if extra.is_empty() {
            title
        } else {
            format!("{} · {}", title, extra)
        };
        ev_rows.push(cut(&body, 40));
    }
    todo_rows.sort_by_key(|x| x.0);
    let mut plan: Vec<String> = todo_rows.iter().take(5).map(|x| x.1.clone()).collect();
    plan.extend(ev_rows.iter().take(2).cloned());
    json!({
        "done": done.iter().take(6).cloned().collect::<Vec<_>>(),
        "plan": plan.iter().take(7).cloned().collect::<Vec<_>>(),
    })
}

/// `days/` 里日期最新的一份（YYYY-MM-DD.json）。空目录 / 没有 → 空串。
fn latest_news_day(base: &Path) -> String {
    let mut best = String::new();
    if let Ok(rd) = std::fs::read_dir(base) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if let Some(stem) = name.strip_suffix(".json") {
                let b = stem.as_bytes();
                if b.len() == 10
                    && b[4] == b'-'
                    && b[7] == b'-'
                    && stem.bytes().all(|c| c == b'-' || c.is_ascii_digit())
                    && stem > best.as_str()
                {
                    best = stem.to_string();
                }
            }
        }
    }
    best
}

fn news(root: &Path, day: &str) -> Value {
    let base = root.join("10-系统记录").join("新闻").join("days");
    let mut items: Vec<Value> = Vec::new();
    let mut used = String::new();
    for cand in [day.to_string(), util::today()] {
        match util::load_json(&base.join(format!("{}.json", cand))) {
            Some(Value::Array(arr)) if !arr.is_empty() => {
                items = arr;
                used = cand;
                break;
            }
            _ => {}
        }
    }
    if items.is_empty() {
        return json!({"items": [], "n": 0, "ai": 0, "day": "",
                      "last": latest_news_day(&base)});
    }
    let total = items.len() as i64;
    let ai = items.iter().filter(|x| truthy(get(x, "ai_related"))).count() as i64;
    let mut arr = items.clone();
    arr.sort_by(|a, b| {
        let sa = util::as_f64(get(a, "final_score")).unwrap_or(0.0);
        let sb = util::as_f64(get(b, "final_score")).unwrap_or(0.0);
        sb.partial_cmp(&sa).unwrap_or(std::cmp::Ordering::Equal)
    });
    let mut picked: Vec<Value> = Vec::new();
    let mut per_src: Vec<(String, i64)> = Vec::new();
    for x in arr {
        let src = {
            let v = s_or(get(&x, "source"));
            if v.is_empty() { "?".to_string() } else { v }
        };
        let n = per_src.iter().find(|(k, _)| *k == src).map(|(_, v)| *v).unwrap_or(0);
        if n >= 2 {
            continue;
        }
        match per_src.iter_mut().find(|(k, _)| *k == src) {
            Some(slot) => slot.1 += 1,
            None => per_src.push((src, 1)),
        }
        picked.push(x);
        if picked.len() >= 5 {
            break;
        }
    }
    let mut top: Vec<Value> = Vec::new();
    for x in &picked {
        let name = {
            let v = s_or(get(x, "name"));
            if v.is_empty() { s_or(get(x, "title")) } else { v }
        };
        let what = {
            let v = s_or(get(x, "what"));
            if v.is_empty() { s_or(get(x, "why")) } else { v }
        };
        let tier = s_or(get(get(x, "grade"), "tier"));
        top.push(json!({
            "name": cut(&name, 60),
            "what": cut(&what, 68),
            "source": s_or(get(x, "source")),
            "heat": cut(&s_or(get(x, "heat")), 24),
            "tier": tier,
            "url": s_or(get(x, "url")),
        }));
    }
    json!({"items": top, "n": total, "ai": ai, "day": used})
}

/// 关注追踪的昨日账 —— **已退役**（2026-12-02），当前没有调用点。
/// 留着是因为抓取脚本、页面、数据都还在，接回来不用重写一遍取数。
#[allow(dead_code)]
fn follow(root: &Path, day: &str) -> Value {
    let feed = util::load_json(&root.join("11-关注追踪").join("feed.json")).unwrap_or(json!({}));
    let items = feed.get("items").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    let day_items: Vec<Value> = items
        .iter()
        .filter(|x| util::cut(&s_or(get(x, "fetched")), 10) == day)
        .cloned()
        .collect();
    let digest = util::load_json(&root.join("11-关注追踪").join("简报.json")).unwrap_or(json!({}));
    let d = digest.get(day).cloned().unwrap_or(json!({}));

    let mut by: Vec<(String, i64)> = Vec::new();
    for x in &day_items {
        let k = {
            let v = s_or(get(x, "platform"));
            if v.is_empty() { "?".to_string() } else { v }
        };
        match by.iter_mut().find(|(kk, _)| *kk == k) {
            Some(slot) => slot.1 += 1,
            None => by.push((k, 1)),
        }
    }

    let pool: Vec<Value> = if !day_items.is_empty() {
        day_items.clone()
    } else if truthy(&d) {
        items.iter().take(6).cloned().collect()
    } else {
        Vec::new()
    };
    let mut picks: Vec<Value> = Vec::new();
    let mut seen_pl: Vec<(String, i64)> = Vec::new();
    for x in &pool {
        let plat = {
            let v = s_or(get(x, "platform"));
            if v.is_empty() { "?".to_string() } else { v }
        };
        let n = seen_pl.iter().find(|(k, _)| *k == plat).map(|(_, v)| *v).unwrap_or(0);
        if n >= 2 {
            continue;
        }
        match seen_pl.iter_mut().find(|(k, _)| *k == plat) {
            Some(slot) => slot.1 += 1,
            None => seen_pl.push((plat.clone(), 1)),
        }
        picks.push(json!({
            "platform": plat,
            "author": cut(&s_or(get(x, "author")), 16),
            "text": cut(&s_or(get(x, "text")), 48),
            "summary": cut(&s_or(get(x, "summary")), 60),
            "url": s_or(get(x, "url")),
        }));
        if picks.len() >= 4 {
            break;
        }
    }
    let points: Vec<String> = d
        .get("points")
        .and_then(|x| x.as_array())
        .map(|a| a.iter().take(3).map(|p| cut(&util::pystr(p), 40)).collect())
        .unwrap_or_default();
    let stale = !picks.is_empty() && day_items.is_empty();
    json!({
        "n": day_items.len(),
        "by": by.iter().map(|(k, v)| (k.clone(), json!(v))).collect::<serde_json::Map<_, _>>(),
        "picks": picks,
        "stale": stale,
        "text": cut(&s_or(get(&d, "text")), 160),
        "points": points,
        "at": s_or(get(&d, "at")),
        "model": s_or(get(&d, "model")),
    })
}

// ---------------------------------------------------------------- 组装成段

/// 小时数说成人话：`不到 1 分钟` / `45 分钟` / `3.2 小时` / `2.4 天`。
fn span_h(h: f64) -> String {
    if !(h > 0.0) {
        return "—".to_string();
    }
    if h < 1.0 {
        // 中台刚起来时是 0.0006 小时 —— 写「0 分钟」像没算，写「不到 1 分钟」才是人话
        let m = (h * 60.0).round() as i64;
        if m < 1 {
            "不到 1 分钟".to_string()
        } else {
            format!("{} 分钟", m)
        }
    } else if h < 48.0 {
        format!("{} 小时", util::f1(h))
    } else {
        format!("{} 天", util::f1(h / 24.0))
    }
}

/// 中台（本进程）已经跑了多久。
///
/// 不用 `OnceLock<Instant>`：那玩意儿在**第一次调用时**才起表，于是每天第一份
/// 简报永远写「中台已跑 0 分钟」。改成问系统「我这个 pid 是什么时候起的」。
fn proc_up_h() -> f64 {
    #[cfg(all(
        target_os = "macos",
        not(feature = "sim_linux"),
        not(feature = "sim_windows")
    ))]
    {
        let pid = std::process::id() as i32;
        if let Some((_, _, start, _)) = crate::hostwork::platform::proc_bsdinfo(pid) {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs())
                .unwrap_or(0);
            if now > start && start > 0 {
                return (now - start) as f64 / 3600.0;
            }
        }
        0.0
    }
    #[cfg(not(all(
        target_os = "macos",
        not(feature = "sim_linux"),
        not(feature = "sim_windows")
    )))]
    {
        0.0
    }
}

/// 本机中台那一段。
///
/// 播报口径（2026-12-02 用户指定）：日期星期 → 服务 → 磁盘 → 存图（如有）→
/// 存文章（如有）→ 电脑运行时间 → 软件运行时间。
///
/// 以前是五行「服务 / 磁盘 / 存图 / 心跳 / 按需服务没开」，微信上读起来像体检
/// 报告；现在收成三行：第一行「哪天、几台在线、盘还剩多少」，第二行库存，第三行
/// 开了多久。心跳只在真出错时写一句 —— 每天一句「心跳正常」等于没说。
fn sec_middle(m: &Middle, day: &str) -> Value {
    let svcs = &m.svcs;
    let up: Vec<&Value> = svcs.iter().filter(|s| truthy(get(s, "up"))).collect();
    let down: Vec<&Value> = svcs
        .iter()
        .filter(|s| !truthy(get(s, "up")) && !truthy(get(s, "lazy")))
        .collect();
    let lazy: Vec<&Value> = svcs
        .iter()
        .filter(|s| !truthy(get(s, "up")) && truthy(get(s, "lazy")))
        .collect();
    let disk = &m.disk;
    let gal = &m.gal;
    let reader = &m.reader;
    let hb = &m.hb;

    let pct_v = {
        let a = get(disk, "used_pct");
        if truthy(a) { Some(a.clone()) } else { None }
    };
    let free = s_or(get(disk, "free_h"));
    // 正文全是系统算出来的数据：整行锁定（d），不可改
    let mut lp: Vec<Vec<Value>> = Vec::new();

    // 第一行：日期星期 · 服务 · 磁盘
    let day_tail: String = day.chars().skip(5).collect();
    let mut l1 = format!(
        "{} {} · 服务 {}/{} 在线",
        day_tail,
        weekday_cn(day),
        up.len(),
        svcs.len()
    );
    if !down.is_empty() {
        let names: Vec<String> = down.iter().map(|s| s_or(get(s, "name"))).collect();
        l1.push_str(&format!("（离线：{}）", names.join("、")));
    }
    if let Some(pct) = &pct_v {
        l1.push_str(&format!(" · 磁盘 {}%", util::pystr(pct)));
        if !free.is_empty() {
            l1.push_str(&format!("，剩 {}", free));
        }
    }
    lp.push(vec![sd(l1)]);

    // 第二行：存图 / 存文章 —— 都没有就不写这行
    let mut keep: Vec<String> = Vec::new();
    let g_all = int0(get(gal, "articles"));
    if g_all > 0 {
        let bytes_h = {
            let v = s_or(get(gal, "bytes_h"));
            if v.is_empty() { "—".to_string() } else { v }
        };
        keep.push(format!(
            "存图 {} 组 {} 张（{}）",
            g_all,
            int0(get(gal, "images")),
            bytes_h
        ));
    }
    let r_all = int0(get(reader, "total"));
    if r_all > 0 {
        keep.push(format!(
            "存文章 {} 篇（已读 {}）",
            r_all,
            int0(get(reader, "read"))
        ));
    }
    if !keep.is_empty() {
        lp.push(vec![sd(keep.join(" · "))]);
    }

    // 第三行：电脑运行时间 / 软件运行时间
    let mut l3 = format!("电脑已开 {}", span_h(crate::hostwork::machine::uptime_h()));
    let p_h = proc_up_h();
    if p_h > 0.0 {
        l3.push_str(&format!(" · 中台已跑 {}", span_h(p_h)));
    }
    lp.push(vec![sd(l3)]);

    // 心跳：只在异常时占一行
    if truthy(hb) {
        let ok = get(hb, "ok");
        let bad = hb
            .get("bad")
            .and_then(|x| x.as_array())
            .cloned()
            .unwrap_or_default();
        if !ok.is_null() && !truthy(ok) {
            let at = s_or(get(hb, "at"));
            let when: String = if at.chars().count() > 10 {
                at.chars().skip(11).take(5).collect::<String>()
            } else {
                at.clone()
            };
            let when = if when.is_empty() { "—".to_string() } else { when };
            let mut l = format!("心跳异常（{}）", when);
            if !bad.is_empty() {
                let names: Vec<String> = bad
                    .iter()
                    .take(3)
                    .map(|c| cut(&s_or(get(c, "name")), 10))
                    .collect();
                l.push_str(&format!("，待修 {} 项：{}", bad.len(), names.join("、")));
            }
            lp.push(vec![sd(l)]);
        }
    }
    if !lazy.is_empty() {
        let names: Vec<String> = lazy.iter().take(5).map(|s| s_or(get(s, "name"))).collect();
        lp.push(vec![sd(format!("按需服务没开 {} 个：{}", lazy.len(), names.join("、")))]);
    }

    let pct_high = pct_v
        .as_ref()
        .and_then(util::as_f64)
        .map(|p| p >= 92.0)
        .unwrap_or(false);
    // 摘要：文字部分（「全部在线」/「服务都在线」）可改；数量、磁盘百分比是数据锁定
    let pct_txt = pct_v
        .as_ref()
        .map(|v| format!("磁盘 {}%", util::pystr(v)))
        .unwrap_or_default();
    let head_segs: Vec<Value> = if down.is_empty() {
        if pct_txt.is_empty() {
            vec![sd(format!("{} 项", svcs.len())), sc("服务都在线")]
        } else {
            vec![sc("全部在线"), ss(" · "), sd(pct_txt.clone())]
        }
    } else if pct_txt.is_empty() {
        vec![sd(format!("{} 个", down.len())), sc("服务离线")]
    } else {
        vec![
            sd(format!("{} 个", down.len())),
            sc("离线"),
            ss(" · "),
            sd(pct_txt.clone()),
        ]
    };
    let badge = if !down.is_empty() || pct_high { "warn" } else { "ok" };
    let p = mk_parts(vec![sc("中台运行")], head_segs, lp);
    with_parts(json!({"id": "middle", "glyph": "server", "badge": badge}), &p)
}

fn sec_token(t: &Value, _yest: &str) -> Value {
    if !truthy(get(t, "ok")) {
        let p = mk_parts(
            vec![sc("昨日消耗")],
            vec![sc("采集层不可用")],
            vec![vec![sc("Agent 监控的采集层没读到（hostwork 模块不在或报错）")]],
        );
        return with_parts(json!({"id": "token", "glyph": "coin", "badge": "warn"}), &p);
    }
    if int0(get(t, "total")) == 0 {
        let p = mk_parts(
            vec![sc("昨日消耗")],
            vec![sc("昨天没有 AI 会话")],
            vec![vec![sc("昨天这台机器上没有 AI 客户端的用量记录")]],
        );
        return with_parts(json!({"id": "token", "glyph": "coin", "badge": "ok"}), &p);
    }
    let cost = get(t, "cost");
    let points = get(t, "points");
    let cur = s_or(get(t, "currency"));
    let money = if !cost.is_null() {
        format!("{}{}", cur, util::f2(util::as_f64(cost).unwrap_or(0.0)))
    } else if !points.is_null() {
        format!("{} 积分", util::f0(util::as_f64(points).unwrap_or(0.0)))
    } else {
        "—".to_string()
    };
    let cache_hit = get(t, "cache_hit");
    let hit = if cache_hit.is_null() {
        "—".to_string()
    } else {
        format!("{}%", util::f0(util::as_f64(cache_hit).unwrap_or(0.0) * 100.0))
    };
    // 明细行全是数据锁定；只有「约合」「未配单价（未计金额）：」这类句式文案可改
    let mut lp: Vec<Vec<Value>> = vec![
        vec![sd(format!(
            "合计 {} token（入 {} / 出 {}）",
            wan(int0(get(t, "total"))),
            wan(int0(get(t, "in"))),
            wan(int0(get(t, "out")))
        ))],
        vec![sd(format!(
            "{} 次请求 · 缓存命中 {}",
            int0(get(t, "calls")),
            hit
        ))],
        vec![sc("约合"), ss(" "), sd(money.clone())],
    ];
    for r in t.get("models").and_then(|x| x.as_array()).cloned().unwrap_or_default().iter().take(3) {
        let mut l = format!(
            "· {} {}",
            cut(&s_or(get(r, "model")), 26),
            wan(int0(get(r, "in")) + int0(get(r, "out")))
        );
        if !get(r, "cost").is_null() {
            l.push_str(&format!(" ≈ {}{}", cur, util::f2(util::as_f64(get(r, "cost")).unwrap_or(0.0))));
        }
        lp.push(vec![sd(l)]);
    }
    let unpriced = t.get("unpriced").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    if !unpriced.is_empty() {
        let names: Vec<String> = unpriced.iter().map(|x| cut(&util::pystr(x), 18)).collect();
        lp.push(vec![
            sc("未配单价（未计金额）："),
            sd(names.join("、")),
        ]);
    }
    let head = format!("{} token · {}", wan(int0(get(t, "total"))), money);
    let p = mk_parts(vec![sc("昨日消耗")], vec![sd(head)], lp);
    with_parts(json!({"id": "token", "glyph": "coin", "badge": "ok"}), &p)
}

fn sec_work(w: &Value, _yest: &str, _today: &str) -> Value {
    let mut lp: Vec<Vec<Value>> = Vec::new();
    let done = w.get("done").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    let plan = w.get("plan").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    // 句子骨架（昨天完成 / 件：/ 今天待办 / 项：）是文案可改；件数、任务清单是数据锁定
    if !done.is_empty() {
        lp.push(vec![
            sc("昨天完成"),
            ss(" "),
            sd(done.len().to_string()),
            ss(" "),
            sc("件："),
        ]);
        for x in &done {
            lp.push(vec![sd(format!("· {}", util::pystr(x)))]);
        }
    } else {
        lp.push(vec![sc("昨天没有记录到完成的事")]);
    }
    if !plan.is_empty() {
        lp.push(Vec::new());
        lp.push(vec![
            sc("今天待办"),
            ss(" "),
            sd(plan.len().to_string()),
            ss(" "),
            sc("项："),
        ]);
        for x in &plan {
            lp.push(vec![sd(format!("· {}", util::pystr(x)))]);
        }
    } else {
        lp.push(Vec::new());
        lp.push(vec![sc("今天没有待办或行程")]);
    }
    let head = format!("昨 {} 件 · 今 {} 项", done.len(), plan.len());
    let p = mk_parts(vec![sc("工作与计划")], vec![sd(head)], lp);
    with_parts(json!({"id": "work", "glyph": "list", "badge": "ok"}), &p)
}

fn sec_news(n: &Value) -> Value {
    if int0(get(n, "n")) == 0 {
        let last = s_or(get(n, "last"));
        if last.is_empty() {
            let p = mk_parts(
                vec![sc("新闻热点")],
                vec![sc("新闻源还没出过稿")],
                vec![vec![sc("新闻抓取还没产出过文件")]],
            );
            return with_parts(json!({"id": "news", "glyph": "news", "badge": "warn"}), &p);
        }
        let d: String = last.chars().skip(5).collect();
        let p = mk_parts(
            vec![sc("新闻热点")],
            vec![sc("今天没抓到新闻")],
            vec![vec![
                sc("新闻源最近一份停在 "),
                sd(d),
                sc("，之后没再更新"),
            ]],
        );
        return with_parts(json!({"id": "news", "glyph": "news", "badge": "warn"}), &p);
    }
    // 新闻条目是抓来的数据，整行锁定
    let mut lp: Vec<Vec<Value>> = Vec::new();
    for (i, x) in n.get("items").and_then(|v| v.as_array()).cloned().unwrap_or_default().iter().enumerate() {
        lp.push(vec![sd(format!("{}. {}", i + 1, s_or(get(x, "name"))))]);
        let mut bits: Vec<String> = Vec::new();
        for k in ["what", "heat"] {
            let v = s_or(get(x, k));
            if !v.is_empty() {
                bits.push(v);
            }
        }
        let tier = s_or(get(x, "tier"));
        if !tier.is_empty() {
            bits.push(format!("档 {}", tier));
        }
        if !bits.is_empty() {
            lp.push(vec![sd(format!("   {}", bits.join(" · ")))]);
        }
    }
    let head_segs = vec![
        sd(format!("{} 条", int0(get(n, "n")))),
        sc(" · AI 相关 "),
        sd(int0(get(n, "ai")).to_string()),
    ];
    let p = mk_parts(vec![sc("新闻热点")], head_segs, lp);
    with_parts(json!({"id": "news", "glyph": "news", "badge": "ok"}), &p)
}

/// 简报里的「关注更新」段 —— **已退役**（2026-12-02），不再进 sections。
#[allow(dead_code)]
fn sec_follow(f: &Value) -> Value {
    if int0(get(f, "n")) == 0 && s_or(get(f, "text")).is_empty() {
        return json!({
            "id": "follow", "title": "关注更新", "glyph": "follow",
            "head": "昨天没有新更新", "badge": "ok",
            "lines": ["关注的那些人昨天没发新东西（或抓取没跑）"],
        });
    }
    let mut by: Vec<(String, i64)> = f
        .get("by")
        .and_then(|x| x.as_object())
        .map(|m| m.iter().map(|(k, v)| (k.clone(), int0(v))).collect())
        .unwrap_or_default();
    by.sort_by(|a, b| b.1.cmp(&a.1));
    let parts: Vec<String> = by.iter().map(|(k, v)| format!("{} {}", k, v)).collect();
    let mut lines: Vec<String> = Vec::new();
    if !parts.is_empty() {
        lines.push(format!("按平台：{}", parts.join(" · ")));
    }
    let text = s_or(get(f, "text"));
    if !text.is_empty() {
        if !lines.is_empty() {
            lines.push(String::new());
        }
        lines.push(text);
    }
    let points = f.get("points").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    if !points.is_empty() {
        lines.push(String::new());
        for p in &points {
            lines.push(format!("· {}", util::pystr(p)));
        }
    }
    let picks = f.get("picks").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    if !picks.is_empty() {
        lines.push(String::new());
        if truthy(get(f, "stale")) {
            lines.push("（昨天那批已被新一轮覆盖，下面是此刻最新的）".to_string());
        }
        for p in &picks {
            let author = s_or(get(p, "author"));
            let who = if author.is_empty() { s_or(get(p, "platform")) } else { author };
            let body = {
                let t = s_or(get(p, "text"));
                if t.is_empty() { s_or(get(p, "summary")) } else { t }
            };
            lines.push(format!("· [{}] {}：{}", s_or(get(p, "platform")), who, body));
        }
    }
    let head = if int0(get(f, "n")) > 0 {
        format!("{} 条新动态 · {} 个平台", int0(get(f, "n")), by.len())
    } else {
        "昨日摘要 · 原文已翻页".to_string()
    };
    json!({
        "id": "follow", "title": "关注更新", "glyph": "follow",
        "head": head, "badge": "ok", "lines": lines,
    })
}

// ---------------------------------------------------------------- 虫巢思维

/// 虫巢里**除本机以外**的设备，一台一行（本机上面那段「中台运行」已经报过了）。
///
/// 三条数据腿：
///   1) `fleet.db` —— 名字、在线没在线、快照里的磁盘与开机时长；
///   2) nest 服务 `:8782/api/fleet/dash?device=` —— 那台的 服务 / 存图 / 存文章。
///      nest 自己做了端口映射（Windows 中台只听 127.0.0.1，靠 portproxy 转）和
///      降级，这里不重复实现，问它最省事；
///   3) 那台中台 `/api/overview` 的 `tokens.by_day` —— 昨日消耗。
///
/// 「没 agent 的机器不写昨日消耗」是用户定的口径：win798 还没接上、办公室那台
/// 只有读权限的 agent，报 0 token 会被当成「昨天没干活」，比不写更误导。
fn sec_nest(ctx: &Ctx, yest: &str) -> Value {
    let dir = crate::routes::w6a::util::data_dir(ctx);
    let cfg = util::load_json(&dir.join("nest.json")).unwrap_or(json!({}));
    let self_id = {
        let s = s_or(get(&cfg, "fleet_self_id"));
        if s.is_empty() { "mac-mini".to_string() } else { s }
    };
    let probes = get(&cfg, "dash_probe").clone();
    let db = dir.join("fleet.db");

    let rows = crate::routes::w6a::util::query(
        &db,
        "SELECT id,name,alias,os,ip,agent_ver,access,last_seen FROM devices",
    )
    .unwrap_or_default();

    let mut list: Vec<NestOne> = Vec::new();
    for r in rows {
        let id = s_or(get(&r, "id"));
        if id.is_empty() || id == self_id {
            continue;
        }
        // 别名优先：办公室那台在虫巢里叫 NUCBOX_M8，主人认的是「办公室电脑」
        let name = {
            let alias = s_or(get(&r, "alias"));
            let n = s_or(get(&r, "name"));
            if !alias.is_empty() {
                alias
            } else if n.is_empty() {
                id.clone()
            } else {
                n
            }
        };
        let last_seen = s_or(get(&r, "last_seen"));
        let age = age_of(&last_seen);
        let online = age.map(|a| a <= 90).unwrap_or(false);
        let agent = s_or(get(&r, "agent_ver"));
        let has_agent = !agent.is_empty() && agent != "builtin";
        let snap = crate::routes::w6a::util::query(
            &db,
            &format!(
                "SELECT cpu,disk_used,disk_total,uptime,ts FROM snapshots \
                 WHERE device_id={} ORDER BY ts DESC LIMIT 1",
                crate::routes::w6a::util::lit(&id)
            ),
        )
        .unwrap_or_default()
        .into_iter()
        .next()
        .unwrap_or(json!({}));
        let du = util::as_f64(get(&snap, "disk_used")).unwrap_or(0.0);
        let dt = util::as_f64(get(&snap, "disk_total")).unwrap_or(0.0);
        let disk_pct = if dt > 0.0 {
            (du * 100.0 / dt * 10.0).round() / 10.0
        } else {
            0.0
        };
        let uptime_h = util::as_f64(get(&snap, "uptime")).unwrap_or(0.0) / 3600.0;

        // 那台中台：问 nest（它有缓存、会降级），不自己拼端口映射
        let mut dash = json!({});
        let mut base = String::new();
        let mut key = String::new();
        let mut dash_only = String::new();
        let host_vt = s_or(get(&cfg, "view_token"));
        let probe = get(&probes, &id);
        let has_probe = probe.is_object();
        if has_probe {
            key = s_or(get(probe, "key"));
            let mut u = format!("http://127.0.0.1:8782/api/fleet/dash?device={}", id);
            if !host_vt.is_empty() {
                u.push_str(&format!("&k={}", host_vt));
            }
            if let Some(d) = http_get_json(&u, 20) {
                if truthy(get(&d, "ok")) {
                    dash = get(&d, "dash").clone();
                    base = s_or(get(&d, "base"));
                    dash_only = s_or(get(&dash, "only"));
                }
            }
        }

        list.push(NestOne {
            id,
            name,
            online,
            age,
            last_seen,
            has_agent,
            has_probe,
            disk_pct,
            uptime_h,
            dash,
            dash_only,
            base,
            key,
        });
    }
    // 在线的排前面，其余按最后出现时间从近到远
    list.sort_by(|a, b| match (a.online, b.online) {
        (true, false) => std::cmp::Ordering::Less,
        (false, true) => std::cmp::Ordering::Greater,
        _ => a.age.unwrap_or(i64::MAX).cmp(&b.age.unwrap_or(i64::MAX)),
    });

    if list.is_empty() {
        let p = mk_parts(
            vec![sc("虫巢思维")],
            vec![sc("还没接别的机器")],
            vec![vec![sc("虫巢里只有本机；在别的电脑上装 agent 就会出现在这里")]],
        );
        return with_parts(json!({
            "id": "nest", "glyph": "nest", "badge": "ok", "items": [],
        }), &p);
    }

    let online_n = list.iter().filter(|d| d.online).count();
    // 设备状态 / 台数全是数据锁定；这个段没有可改的文案（段名除外）
    let mut lp: Vec<Vec<Value>> = Vec::new();
    let mut items: Vec<Value> = Vec::new();
    for d in &list {
        let run = nest_run_text(d);
        let cost = nest_cost_text(d, yest);
        // 用户定的格式：`虫巢思维·<设备>：中台运行：…；昨日消耗：…`
        let line = if cost.is_empty() {
            format!("虫巢思维·{}：中台运行：{}", d.name, run)
        } else {
            format!("虫巢思维·{}：中台运行：{}；昨日消耗：{}", d.name, run, cost)
        };
        lp.push(vec![sd(line)]);
        items.push(json!({
            "name": d.name, "online": d.online, "run": run, "cost": cost,
            "age": d.age, "last_seen": d.last_seen,
        }));
    }

    let p = mk_parts(
        vec![sc("虫巢思维")],
        vec![sd(format!("{} 台 · {} 在线", list.len(), online_n))],
        lp,
    );
    with_parts(json!({"id": "nest", "glyph": "nest", "badge": "ok", "items": items}), &p)
}

struct NestOne {
    /// 虫巢里的设备 id（问本机 LLM 账本时要用）
    id: String,
    name: String,
    online: bool,
    age: Option<i64>,
    last_seen: String,
    has_agent: bool,
    /// 配了中台入口（`nest.json` 的 dash_probe）—— 配了却拿不到，说明中台没开
    has_probe: bool,
    disk_pct: f64,
    uptime_h: f64,
    /// nest 那边 `/api/fleet/dash` 的 dash 段（有中台才有内容）
    dash: Value,
    /// `dash.only`：`work` 表示中台没连上、nest 退回「本机工作」那份
    dash_only: String,
    /// 那台中台的内网地址（用来补拉 /api/overview 算昨日消耗）
    base: String,
    key: String,
}

/// 这台设备的「中台运行」那半句。
///
/// 两套口径，按「中台通不通」二选一：
///   - 通（nest 拿到整包 dash）：服务 / 磁盘 / 存图 / 存文章 / 开机 —— 跟本机同口径；
///   - 不通（只有 agent 快照）：在线或离线 / 磁盘 / 开机，并注明「中台没开」。
/// 以前把「开机」无条件塞进 bits，结果快照那条永远走不到，盘和在线都没了 ——
/// 2026-12-02 实测 EVO 那行只剩「开机 7.8 天」，就是这个 bug。
fn nest_run_text(d: &NestOne) -> String {
    let ds = d.dash.get("disk").cloned().unwrap_or(json!({}));
    let g = d.dash.get("gallery").cloned().unwrap_or(json!({}));
    let rd = d.dash.get("reader").cloned().unwrap_or(json!({}));
    let svc = d
        .dash
        .get("services")
        .and_then(|x| x.as_array())
        .cloned()
        .unwrap_or_default();

    let mut bits: Vec<String> = Vec::new();
    if !svc.is_empty() {
        let up = svc.iter().filter(|s| truthy(get(s, "up"))).count();
        bits.push(format!("服务 {}/{} 在线", up, svc.len()));
    }
    if truthy(get(&ds, "used_pct")) {
        let p = util::as_f64(get(&ds, "used_pct")).unwrap_or(0.0);
        let free = s_or(get(&ds, "free_h"));
        if free.is_empty() {
            bits.push(format!("磁盘 {}%", util::f1(p)));
        } else {
            bits.push(format!("磁盘 {}%（剩 {}）", util::f1(p), free));
        }
    }
    if int0(get(&g, "articles")) > 0 {
        bits.push(format!(
            "存图 {} 组 {} 张",
            int0(get(&g, "articles")),
            int0(get(&g, "images"))
        ));
    }
    if int0(get(&rd, "total")) > 0 {
        bits.push(format!("存文章 {} 篇", int0(get(&rd, "total"))));
    }

    // ① 中台通了：按本机口径报完，再补开机
    if !bits.is_empty() {
        if d.uptime_h > 0.0 {
            bits.push(format!("开机 {}", span_h(d.uptime_h)));
        }
        return bits.join(" · ");
    }

    // ② 没中台：退回 agent 快照。没 agent 的机器连快照都没有，就直说。
    if !d.has_agent && !d.online {
        return "还没接上（等你在这台装 agent）".to_string();
    }
    let mut b: Vec<String> = Vec::new();
    if d.online {
        b.push("在线".to_string());
    } else {
        let mut off = format!(
            "离线 {}",
            span_h(d.age.map(|a| a as f64 / 3600.0).unwrap_or(0.0))
        );
        if d.last_seen.chars().count() >= 16 {
            let last: String = d.last_seen.chars().skip(5).take(11).collect();
            off.push_str(&format!("（最后 {}）", last.replace('T', " ")));
        }
        b.push(off);
    }
    if d.disk_pct > 0.0 {
        b.push(format!("磁盘 {}%", util::f1(d.disk_pct)));
    }
    if d.uptime_h > 0.0 {
        b.push(format!("开机 {}", span_h(d.uptime_h)));
    }
    let mut out = b.join(" · ");
    // 配了中台入口却只拿到 work 包 = 那台中台没开。说清楚，别让人以为是没数据。
    if d.has_probe && (d.dash_only == "work" || d.dash_only.is_empty()) && d.online {
        out.push_str("（中台没开）");
    }
    out
}

/// 昨日消耗：只认那台中台自己账上的 token。取不到就返回空 —— 接口那半句
/// `；昨日消耗：…` 整段不写，不留个 0 在那儿。
fn nest_cost_text(d: &NestOne, yest: &str) -> String {
    // 一、那台机器自己有中台：问它的 /api/overview，账最全（进出分开、带次数）
    if !d.base.is_empty() && !d.key.is_empty() {
        if let Some(s) = nest_cost_remote(&d.base, &d.key, yest) {
            return s;
        }
    }
    // 二、没中台（EVO / 办公室电脑只跑 agent）：问本机虫巢的 LLM 账本。
    // 那份账是 agent 转发调用时把上游响应里的 usage 抄下来的，不是估的 ——
    // 以前这里直接返回空，远端那几台就永远「昨日消耗：」后面空着。
    nest_cost_local(&d.id, yest)
}

/// 远端中台的账。拿不到（没开 / 没这个字段）返回 None，交给下一层。
fn nest_cost_remote(base: &str, key: &str, yest: &str) -> Option<String> {
    let url = format!("{}/api/overview?range=1d&k={}", base.trim_end_matches('/'), key);
    let ov = http_get_json(&url, 12)?;
    let rows = ov
        .get("tokens")
        .and_then(|t| t.get("by_day"))
        .and_then(|x| x.as_array())
        .cloned()
        .unwrap_or_default();
    for r in rows {
        if s_or(get(&r, "d")) != yest {
            continue;
        }
        let total = int0(get(&r, "in")) + int0(get(&r, "out"));
        if total <= 0 {
            return None;
        }
        let calls = int0(get(&r, "calls"));
        if calls > 0 {
            return Some(format!("{} token · {} 次", wan(total), calls));
        }
        return Some(format!("{} token", wan(total)));
    }
    None
}

/// 本机虫巢的 LLM 账（`/api/fleet/tokens`）。本机端口不看令牌。
fn nest_cost_local(id: &str, yest: &str) -> String {
    if id.is_empty() {
        return String::new();
    }
    let url = format!("http://127.0.0.1:8782/api/fleet/tokens?device={}", id);
    let Some(t) = http_get_json(&url, 6) else {
        return String::new();
    };
    let y = get(get(&t, "tokens"), "yest");
    let by_day = get(&t, "by_day");
    // 接口按自己的「昨天」给 yest；万一跨零点那一秒对不上，退回按日期查
    let (total, calls) = if int0(get(y, "total")) > 0 {
        (int0(get(y, "total")), int0(get(y, "calls")))
    } else {
        let v = get(by_day, yest);
        (int0(get(v, "in")) + int0(get(v, "out")), int0(get(v, "calls")))
    };
    if total <= 0 {
        return String::new();
    }
    if calls > 0 {
        format!("{} token · {} 次", wan(total), calls)
    } else {
        format!("{} token", wan(total))
    }
}

fn age_of(last_seen: &str) -> Option<i64> {
    if last_seen.is_empty() {
        return None;
    }
    let t = chrono::NaiveDateTime::parse_from_str(last_seen, "%Y-%m-%dT%H:%M:%S")
        .or_else(|_| chrono::NaiveDateTime::parse_from_str(last_seen, "%Y-%m-%d %H:%M:%S"))
        .ok()?;
    let now = chrono::Local::now().naive_local();
    Some((now - t).num_seconds().max(0))
}

/// 极简 HTTP/1.1 GET（http / https，一次读完）。
///
/// 不用 reqwest：`build()` 是同步函数（handler 直接调），async 上下文里
/// `block_on` 会 panic；为拉一小段 JSON 单开 runtime 更不划算。这里就握一次手。
/// https 用 rustls 同步包住 TcpStream —— 远端中台（EVO）是自签证书，
/// 且这些都是内网/本机地址，所以跳过证书校验；也正因如此才必须补齐 https，
/// 否则 `nest_cost_remote` 拿到 `https://...` 的 base 会直接返回 None，
/// 播报永远退回虫巢那份只记 agent 转发的小口径账。
fn http_get_json(url: &str, timeout: u64) -> Option<Value> {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    use std::sync::Arc;

    let (is_tls, rest) = if let Some(r) = url.strip_prefix("https://") {
        (true, r)
    } else {
        (false, url.strip_prefix("http://")?)
    };
    let (hostport, path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, "/"),
    };
    let addr = if hostport.contains(':') {
        hostport.to_string()
    } else if is_tls {
        format!("{}:443", hostport)
    } else {
        format!("{}:80", hostport)
    };
    let sa: std::net::SocketAddr = addr.parse().ok()?;
    let mut s = TcpStream::connect_timeout(&sa, Duration::from_secs(timeout.min(4))).ok()?;
    let _ = s.set_read_timeout(Some(Duration::from_secs(timeout)));
    let _ = s.set_write_timeout(Some(Duration::from_secs(timeout)));
    let req = format!(
        "GET {} HTTP/1.1\r\nHost: {}\r\nAccept: application/json\r\nConnection: close\r\n\r\n",
        path, hostport
    );
    if is_tls {
        use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
        use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
        #[derive(Debug)]
        struct SkipVerify;
        impl ServerCertVerifier for SkipVerify {
            fn verify_server_cert(
                &self,
                _end_entity: &CertificateDer<'_>,
                _intermediates: &[CertificateDer<'_>],
                _server_name: &ServerName<'_>,
                _ocsp: &[u8],
                _now: UnixTime,
            ) -> Result<ServerCertVerified, rustls::Error> {
                Ok(ServerCertVerified::assertion())
            }
            fn verify_tls12_signature(
                &self,
                _message: &[u8],
                _cert: &CertificateDer<'_>,
                _dss: &rustls::DigitallySignedStruct,
            ) -> Result<HandshakeSignatureValid, rustls::Error> {
                Ok(HandshakeSignatureValid::assertion())
            }
            fn verify_tls13_signature(
                &self,
                _message: &[u8],
                _cert: &CertificateDer<'_>,
                _dss: &rustls::DigitallySignedStruct,
            ) -> Result<HandshakeSignatureValid, rustls::Error> {
                Ok(HandshakeSignatureValid::assertion())
            }
            fn supported_verify_schemes(&self) -> Vec<rustls::SignatureScheme> {
                rustls::crypto::ring::default_provider()
                    .signature_verification_algorithms
                    .supported_schemes()
            }
        }
        let cfg = rustls::ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::ring::default_provider(),
        ))
        .with_safe_default_protocol_versions()
        .ok()?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(SkipVerify))
        .with_no_client_auth();
        let host = hostport.split(':').next().unwrap_or("");
        let name = ServerName::try_from(host).ok()?.to_owned();
        let mut conn = rustls::ClientConnection::new(Arc::new(cfg), name).ok()?;
        let mut tls = rustls::Stream::new(&mut conn, &mut s);
        http_exchange(&mut tls, &req, timeout)
    } else {
        http_exchange(&mut s, &req, timeout)
    }
}

/// 在已建好的（明文或 TLS）流上发一次 GET 并把响应体解析成 JSON。
fn http_exchange<S: std::io::Read + std::io::Write>(
    s: &mut S,
    req: &str,
    timeout: u64,
) -> Option<Value> {
    use std::io::Read;
    use std::io::Write;
    s.write_all(req.as_bytes()).ok()?;
    let mut buf: Vec<u8> = Vec::new();
    let mut chunk = [0u8; 16384];
    let start = std::time::Instant::now();
    loop {
        match s.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if start.elapsed() > Duration::from_secs(timeout) {
                    break;
                }
            }
            Err(_) => break,
        }
    }
    let idx = find_sub(&buf, b"\r\n\r\n")?;
    let head = String::from_utf8_lossy(&buf[..idx]).to_lowercase();
    let body: Vec<u8> = if head.contains("transfer-encoding: chunked") {
        dechunk(&buf[idx + 4..])
    } else {
        buf[idx + 4..].to_vec()
    };
    serde_json::from_slice::<Value>(&body).ok()
}

fn find_sub(h: &[u8], n: &[u8]) -> Option<usize> {
    if n.is_empty() || h.len() < n.len() {
        return None;
    }
    h.windows(n.len()).position(|w| w == n)
}

fn dechunk(b: &[u8]) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let mut i = 0usize;
    while i < b.len() {
        let Some(j) = find_sub(&b[i..], b"\r\n") else {
            break;
        };
        let line = String::from_utf8_lossy(&b[i..i + j]).to_string();
        let size = usize::from_str_radix(
            line.trim().split(';').next().unwrap_or("0").trim(),
            16,
        )
        .unwrap_or(0);
        i += j + 2;
        if size == 0 {
            break;
        }
        let end = (i + size).min(b.len());
        out.extend_from_slice(&b[i..end]);
        i = (end + 2).min(b.len());
    }
    out
}
/// 一段 = 一条微信。编号按 sections 的顺序走（不按 id 写死）——
/// 2026-12-02 加「虫巢思维」时才发现写死的 1..5 会让所有编号错位。
fn render_text(sec: &Value, day: &str, n: usize, total: usize) -> String {
    let day_tail: String = day.chars().skip(5).collect();
    let mut lines: Vec<String> = vec![format!(
        "{}（{}/{}）· {} {}",
        s_or(get(sec, "title")),
        n,
        total,
        day_tail,
        weekday_cn(day)
    )];
    for l in sec.get("lines").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        lines.push(util::pystr(&l));
    }
    util::cut(&lines.join("\n"), TEXT_MAX)
}

// ---------------------------------------------------------------- 对外

static MEM: Mutex<Option<(String, Instant, Value)>> = Mutex::new(None);

fn mem_get(day: &str) -> Option<Value> {
    let guard = MEM.lock().ok()?;
    let (d, at, data) = guard.as_ref()?;
    if d == day && at.elapsed().as_secs_f64() < MEM_TTL_SECS {
        return Some(data.clone());
    }
    None
}

fn mem_set(day: &str, data: &Value) {
    if let Ok(mut guard) = MEM.lock() {
        *guard = Some((day.to_string(), Instant::now(), data.clone()));
    }
}

pub fn build(ctx: &Ctx, day: &str, force: bool) -> Value {
    let day = if day.is_empty() { util::today() } else { day.to_string() };
    // 缓存里存的是「全播」原始版：选卡是展示层的事（改一下不该重扫会话流水），
    // 所以三个出口都在返回前过一遍 apply_sel。
    if !force {
        if let Some(hit) = mem_get(&day) {
            // 手改件不存进缓存：改一个字立刻生效，不用等 120 秒缓存过期。
            return apply_sel(ctx, &apply_edits(ctx, &day, &hit));
        }
    }
    let root = brief_root(ctx);
    let out_path = brief_dir(&ctx.runtime_dir).join(format!("{}.json", day));
    if !force {
        if let Some(cached) = util::load_json(&out_path) {
            // 旧产物没有文案/数据分段（parts）：当作需要重算，别拿它撑编辑模式
            let has_parts = cached
                .get("sections")
                .and_then(|x| x.as_array())
                .map(|a| !a.is_empty() && a.iter().all(|s| s.get("parts").is_some()))
                .unwrap_or(false);
            if cached.is_object() && truthy(get(&cached, "sections")) && has_parts {
                mem_set(&day, &cached);
                return apply_sel(ctx, &apply_edits(ctx, &day, &cached));
            }
        }
    }

    let yest = yest_of(&day);
    let mut m = middle(ctx, &root);
    let (g, n) = gallery_day(&root, &yest);
    m.g_day = g;
    m.img_day = n;
    let tok = tokens(ctx, &yest);

    let mut sections: Vec<Value> = Vec::new();
    let mut errs: Vec<String> = Vec::new();
    let builders: Vec<(&str, Box<dyn Fn() -> Result<Value, String> + '_>)> = vec![
        ("middle", Box::new(|| Ok(sec_middle(&m, &day)))),
        ("nest", Box::new(|| Ok(sec_nest(ctx, &yest)))),
        ("token", Box::new(|| Ok(sec_token(&tok, &yest)))),
        (
            "work",
            Box::new(|| Ok(sec_work(&works(&root, &yest, &day, &tok), &yest, &day))),
        ),
        ("news", Box::new(|| Ok(sec_news(&news(&ctx.runtime_dir, &yest))))),
        // 「关注更新」这一段已退役（2026-12-02 用户：「先永久停用…也不要播报了」）。
        // `follow()` / `sec_follow()` 原样留着 —— 抓取脚本一停，feed.json 会停在
        // 最后那天，再播就是拿旧料冒充今天的新闻。要接回来只需在这一行取消注释，
        // 并把 `retired::RETIRED` 里的 "follow" 删掉。
    ];
    for (sid, f) in builders {
        match f() {
            Ok(v) => sections.push(v),
            Err(e) => {
                errs.push(format!("{}: {}", sid, e));
                let p = mk_parts(
                    vec![sc(sid)],
                    vec![sc("这一段取数失败")],
                    vec![vec![sd(util::cut(&e, 160))]],
                );
                sections.push(with_parts(json!({"id": sid, "glyph": "pocket", "badge": "warn"}), &p));
            }
        }
    }
    let total = sections.len();
    for (i, s) in sections.iter_mut().enumerate() {
        let text = render_text(s, &day, i + 1, total);
        if let Some(o) = s.as_object_mut() {
            o.insert("text".to_string(), json!(text));
        }
    }

    let data = json!({
        "day": day,
        "yest": yest,
        "weekday": weekday_cn(&day),
        "generated_at": util::now_stamp(),
        "sections": sections,
        "errors": errs,
    });
    let _ = util::write_json(&out_path, &data, 1);
    let _ = write_md(&ctx.runtime_dir, &data);
    mem_set(&day, &data);
    apply_sel(ctx, &apply_edits(ctx, &day, &data))
}

fn write_md(root: &Path, data: &Value) -> std::io::Result<()> {
    let mut lines: Vec<String> = vec![
        format!(
            "# 简报 · {} {}",
            s_or(get(data, "day")),
            s_or(get(data, "weekday"))
        ),
        String::new(),
        format!(
            "> 生成于 {}；覆盖 {} 的账。",
            s_or(get(data, "generated_at")),
            s_or(get(data, "yest"))
        ),
        String::new(),
    ];
    for s in data.get("sections").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        lines.push(format!(
            "## {} — {}",
            s_or(get(&s, "title")),
            s_or(get(&s, "head"))
        ));
        lines.push(String::new());
        for l in s.get("lines").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
            lines.push(util::pystr(&l));
        }
        lines.push(String::new());
    }
    let p = brief_dir(root).join(format!("{}.md", s_or(get(data, "day"))));
    std::fs::write(p, lines.join("\n"))
}

pub fn days(root: &Path, limit: usize) -> Vec<String> {
    let d = brief_dir(root);
    let mut out: Vec<String> = Vec::new();
    if let Ok(rd) = std::fs::read_dir(&d) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if let Some(stem) = name.strip_suffix(".json") {
                let b = stem.as_bytes();
                if b.len() == 10
                    && b[4] == b'-'
                    && b[7] == b'-'
                    && stem.bytes().all(|c| c == b'-' || c.is_ascii_digit())
                {
                    out.push(stem.to_string());
                }
            }
        }
    }
    out.sort_by(|a, b| b.cmp(a));
    out.truncate(limit);
    out
}

pub fn days_for(ctx: &Ctx, limit: usize) -> Vec<String> {
    days(&ctx.runtime_dir, limit)
}

/// `push()`：逐条发微信。**一条一条发**是这个功能的前提，不是优化项。
///
/// 与 Python 同形：`dry` 只回将发的内容；真发时每段之间停 1.2 秒
/// （连着灌五条网关会挤在一起）。失败不让调用方 500 —— 只记进 `fail`。
pub fn push(data: &Value, dry: bool) -> Value {
    push_only(data, dry, None)
}

/// 定时补推用：只发 `only` 里的段（其余已发成功的不重发）。
pub fn push_only(data: &Value, dry: bool, only: Option<&[String]>) -> Value {
    // 两道闸：`push` = 用户勾的「发不发」（选卡关掉的段直接跳过，`only` 也解不开），
    // `only` = 定时补推里已经发成功的段不再重发。
    let sections: Vec<Value> = data
        .get("sections")
        .and_then(|x| x.as_array())
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|s| get(s, "push").as_bool().unwrap_or(true))
        .filter(|s| match only {
            Some(list) => list.iter().any(|x| x == &s_or(get(s, "id"))),
            None => true,
        })
        .collect();
    if dry {
        let sent: Vec<Value> = sections
            .iter()
            .map(|s| json!({"id": s_or(get(s, "id")), "text": s_or(get(s, "text"))}))
            .collect();
        return json!({"ok": true, "dry": true, "sent": sent});
    }
    let mut sent: Vec<String> = Vec::new();
    let mut fail: Vec<Value> = Vec::new();
    let mut first = true;
    for s in &sections {
        let sid = s_or(get(s, "id"));
        if !first {
            // Python 在每段（含失败那段）之后都 sleep(1.2)。
            std::thread::sleep(std::time::Duration::from_millis(1200));
        }
        first = false;
        let ok = crate::wechat::send(&s_or(get(s, "text")));
        if ok {
            sent.push(sid);
        } else {
            let why = crate::wechat::last_error();
            let why = if why.trim().is_empty() { "网关返回失败".to_string() } else { why };
            fail.push(json!({"id": sid, "error": why}));
        }
    }
    json!({
        "ok": fail.is_empty(),
        "sent": sent,
        "fail": fail,
        "day": data.get("day").cloned().unwrap_or(Value::Null),
    })
}
