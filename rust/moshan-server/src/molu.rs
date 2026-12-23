// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：墨录（记账 + 笔记）的数据层 —— 逐条对齐 `_插件/molu/store.py`。
// 不做：不碰 HTTP、不调模型（分别在同目录的 `routes/molu.rs` 与 `molu_ai.rs`）。
//
// 为什么还是 JSON 文件：一个人一年几千条账、几百篇笔记，一个文件 + 原子写够了，
// 而且用户能直接打开看、直接手改 —— 跟中台其他格子（账本.json / 计划.json）一个路数。
// 真到十万条再换 sqlite，接口这一层不用动。
//
// 目录（默认 <library_dir>/21-墨录，`MOLU_DIR` 可覆盖）：
//
//     记账/账本.json        账本 · 条目 · 账单，三张表一个文件
//     记账/图片/<条目id>/   订单截图，原图不裁不缩，留着追溯
//     笔记/库.json          分类 · 条目 · 内容块
//     笔记/附件/<条目id>/   上传的 md / html / docx / pptx / pdf
//     config.json           大模型配置（本地 / 线上）
//
// 写盘一律「同目录临时文件 + rename」（见 `jsonio::atomic_write`）：直接写一半断电
// 会留个空文件，下一次读就整个库没了。

use crate::jsonio;
use crate::paths::Ctx;
use crate::storage;
use chrono::Local;
use regex::Regex;
use serde_json::{json, Map, Value};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};

pub const VERSION: &str = "0.2.0";

// --------------------------------------------------------------------------- 路径

/// 数据根。`MOLU_DIR` 优先（对拍/测试指到临时目录），否则落在媒体根下的 21-墨录。
pub fn data_root(ctx: &Ctx) -> PathBuf {
    let raw = std::env::var("MOLU_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(|s| PathBuf::from(storage::expanduser(&s)))
        .unwrap_or_else(|| ctx.library_dir.join("21-墨录"));
    for sub in ["记账/图片", "笔记/附件", "_回收站"] {
        let _ = std::fs::create_dir_all(raw.join(sub));
    }
    raw
}

pub fn money_file(ctx: &Ctx) -> PathBuf {
    data_root(ctx).join("记账").join("账本.json")
}

pub fn notes_file(ctx: &Ctx) -> PathBuf {
    data_root(ctx).join("笔记").join("库.json")
}

pub fn config_file(ctx: &Ctx) -> PathBuf {
    data_root(ctx).join("config.json")
}

pub fn today() -> String {
    Local::now().format("%Y-%m-%d").to_string()
}

pub fn now() -> String {
    Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn now_month() -> String {
    Local::now().format("%Y-%m").to_string()
}

fn nid(prefix: &str) -> String {
    // 4 位十六进制，够这一天里撞不上；比引一个随机数库划算。
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.subsec_nanos() as u64)
        .unwrap_or(0);
    let mix = ns.wrapping_mul(2654435761) ^ ((std::process::id() as u64) << 16) ^ ns.rotate_left(7);
    format!("{}-{}-{:04x}", prefix, Local::now().format("%Y%m%d"), mix & 0xffff)
}

fn save_json(p: &Path, v: &Value) {
    if let Some(parent) = p.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let mut text = jsonio::dumps(v, 1);
    if !text.ends_with('\n') {
        text.push('\n');
    }
    let _ = jsonio::atomic_write(p, &text);
}

// --------------------------------------------------------------------------- 取值

fn obj_mut(v: &mut Value) -> &mut Map<String, Value> {
    if !v.is_object() {
        *v = json!({});
    }
    v.as_object_mut().expect("刚补成 object")
}

/// 取字符串（trim 过）。数字/布尔也转成字面量 —— 前端时不时把 id 发成数字。
pub fn gs(v: &Value, k: &str) -> String {
    match v.get(k) {
        Some(Value::String(s)) => s.trim().to_string(),
        Some(Value::Number(n)) => n.to_string(),
        Some(Value::Bool(b)) => b.to_string(),
        _ => String::new(),
    }
}

fn gs_limit(v: &Value, k: &str, limit: usize) -> String {
    let s = gs(v, k);
    if limit == 0 {
        return s;
    }
    s.chars().take(limit).collect()
}

fn gf(v: &Value, k: &str) -> f64 {
    match v.get(k) {
        Some(Value::Number(n)) => n.as_f64().unwrap_or(0.0),
        Some(Value::String(s)) => s.trim().parse::<f64>().unwrap_or(0.0),
        Some(Value::Bool(_)) => 0.0,
        _ => 0.0,
    }
}

fn round2(x: f64) -> f64 {
    let r = (x * 100.0).round() / 100.0;
    // 空数组的 `sum::<f64>()` 是 -0.0（std 特意这么定），直接落进 JSON 会变成
    // `-0.0`，前端 toLocaleString 出来是 "-¥0.00"。归一回正零。
    if r == 0.0 { 0.0 } else { r }
}

fn garr(v: &Value, k: &str) -> Vec<Value> {
    v.get(k)
        .and_then(|x| x.as_array())
        .cloned()
        .unwrap_or_default()
}

fn truthy(v: Option<&Value>) -> bool {
    match v {
        Some(Value::Null) | None => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::String(s)) => !s.is_empty(),
        Some(Value::Number(n)) => n.as_f64().unwrap_or(0.0) != 0.0,
        Some(Value::Array(a)) => !a.is_empty(),
        Some(Value::Object(o)) => !o.is_empty(),
    }
}

fn split_tags(t: &str) -> Vec<String> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| Regex::new(r"[,，\s]+").unwrap());
    re.split(t)
        .map(|x| x.trim().to_string())
        .filter(|x| !x.is_empty())
        .collect()
}

// --------------------------------------------------------------------------- 账本

/// 用户点名的五个账本。id 用拼音，改名不牵连数据。
const SEED_LEDGERS: [(&str, &str, &str); 5] = [
    ("moqin", "墨禽", "#7d6cf0"),
    ("moxiang", "墨襄", "#3f8f8f"),
    ("pending", "待定", "#8a8f98"),
    ("daily", "日常", "#c08a3e"),
    ("moshi", "墨食", "#c0504d"),
];

fn seed_ledgers() -> Value {
    json!(SEED_LEDGERS
        .iter()
        .map(|(id, name, color)| json!({"id": id, "name": name, "color": color, "builtin": true}))
        .collect::<Vec<_>>())
}

fn money_load(ctx: &Ctx) -> Value {
    let mut d = jsonio::read_json(&money_file(ctx)).unwrap_or(Value::Null);
    if !d.is_object() {
        d = json!({});
    }
    {
        let o = obj_mut(&mut d);
        let empty = o
            .get("ledgers")
            .and_then(|v| v.as_array())
            .map(|a| a.is_empty())
            .unwrap_or(true);
        if empty {
            o.insert("ledgers".into(), seed_ledgers());
        }
        o.entry("entries").or_insert_with(|| json!([]));
        o.entry("bills").or_insert_with(|| json!([]));
    }
    d
}

fn money_save(ctx: &Ctx, d: &mut Value) {
    obj_mut(d).insert("updated_at".into(), json!(now()));
    save_json(&money_file(ctx), d);
}

pub fn ledgers(ctx: &Ctx) -> Vec<Value> {
    let d = money_load(ctx);
    let month = now_month();
    let entries = garr(&d, "entries");
    let mut out = Vec::new();
    for l in garr(&d, "ledgers") {
        let lid = gs(&l, "id");
        let month_out: f64 = entries
            .iter()
            .filter(|e| {
                gs(e, "ledger") == lid
                    && gs(e, "month_hint").is_empty() // 占位，真正的月份用下面算
                    && entry_month(e) == month
                    && gs(e, "dir") == "out"
            })
            .map(|e| gf(e, "amount"))
            .sum();
        let n = entries.iter().filter(|e| gs(e, "ledger") == lid).count();
        let mut x = l.clone();
        let o = obj_mut(&mut x);
        o.insert("month_out".into(), json!(round2(month_out)));
        o.insert("n".into(), json!(n));
        out.push(x);
    }
    out
}

/// 条目的月份：优先存着的 month，没有就从 date 前 7 位取。
fn entry_month(e: &Value) -> String {
    let m = gs(e, "month");
    if !m.is_empty() {
        return m;
    }
    let d = gs(e, "date");
    if d.len() >= 7 {
        d[..7].to_string()
    } else {
        String::new()
    }
}

pub fn ledger_save(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let pid = gs(payload, "id");
    let name = gs_limit(payload, "name", 20);
    if name.is_empty() {
        return Err("账本没有名字".into());
    }
    let mut ledgers = garr(&d, "ledgers");
    if !pid.is_empty() {
        let Some(row) = ledgers.iter_mut().find(|l| gs(l, "id") == pid) else {
            return Err("没有这个账本".into());
        };
        let color = gs(payload, "color");
        let color = if color.is_empty() {
            gs(row, "color").is_empty().then(|| "#8a8f98".to_string()).unwrap_or_else(|| gs(row, "color"))
        } else {
            color
        };
        obj_mut(row).insert("name".into(), json!(name));
        obj_mut(row).insert("color".into(), json!(color));
        d["ledgers"] = json!(ledgers);
        money_save(ctx, &mut d);
        return Ok(json!({"id": pid, "name": name}));
    }
    let base = {
        static RE: OnceLock<Regex> = OnceLock::new();
        let re = RE.get_or_init(|| Regex::new(r"[^a-z0-9]+").unwrap());
        let b = re.replace_all(&name.to_lowercase(), "").to_string();
        if b.is_empty() { "book".to_string() } else { b }
    };
    let mut pid = base.clone();
    let mut i = 2;
    while ledgers.iter().any(|l| gs(l, "id") == pid) {
        pid = format!("{}{}", base, i);
        i += 1;
    }
    let color = {
        let c = gs(payload, "color");
        if c.is_empty() { "#8a8f98".to_string() } else { c }
    };
    ledgers.push(json!({"id": pid, "name": name, "color": color, "builtin": false}));
    d["ledgers"] = json!(ledgers);
    money_save(ctx, &mut d);
    Ok(json!({"id": pid, "name": name}))
}

/// 删账本不删条目：条目落到「待定」，免得账目凭空少一截。
pub fn ledger_delete(ctx: &Ctx, pid: &str) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let mut ledgers = garr(&d, "ledgers");
    ledgers.retain(|l| gs(l, "id") != pid);
    let fallback = if ledgers.iter().any(|l| gs(l, "id") == "pending") {
        "pending".to_string()
    } else {
        "pending".to_string()
    };
    let mut entries = garr(&d, "entries");
    let mut moved = 0;
    for e in entries.iter_mut() {
        if gs(e, "ledger") == pid {
            let o = obj_mut(e);
            o.insert("ledger".into(), json!(fallback));
            o.insert("updated_at".into(), json!(now()));
            moved += 1;
        }
    }
    d["ledgers"] = json!(ledgers);
    d["entries"] = json!(entries);
    money_save(ctx, &mut d);
    Ok(json!({"moved": moved}))
}

// --------------------------------------------------------------------------- 记账条目

const ENTRY_FIELDS: [&str; 11] = [
    "date", "amount", "dir", "ledger", "vendor", "note", "tags", "images", "status", "bill",
    "source",
];

fn entry_fix(e: &mut Value) {
    let date = {
        let d = gs(e, "date");
        if d.is_empty() { today() } else { d }
    };
    let month = if date.len() >= 7 { date[..7].to_string() } else { date.clone() };
    let amount = round2(gf(e, "amount"));
    let dir = if gs(e, "dir") == "in" { "in" } else { "out" };
    let status = {
        let s = gs(e, "status");
        if s.is_empty() { "booked".to_string() } else { s }
    };
    let vendor = gs_limit(e, "vendor", 60);
    let note = gs_limit(e, "note", 400);
    let ledger = {
        let l = gs(e, "ledger");
        if l.is_empty() { "pending".to_string() } else { l }
    };
    let o = obj_mut(e);
    o.insert("date".into(), json!(date));
    o.insert("month".into(), json!(month));
    o.insert("amount".into(), json!(amount));
    o.insert("dir".into(), json!(dir));
    o.insert("status".into(), json!(status));
    o.insert("ledger".into(), json!(ledger));
    o.insert("vendor".into(), json!(vendor));
    o.insert("note".into(), json!(note));
    o.entry("tags").or_insert_with(|| json!([]));
    o.entry("images").or_insert_with(|| json!([]));
    o.entry("bill").or_insert(Value::Null);
    o.entry("source").or_insert_with(|| json!("manual"));
}

/// 条目列表。排序：日期倒序，同日按创建时间倒序（与 Python 的 tuple 排序一致）。
pub fn entries(
    ctx: &Ctx,
    month: &str,
    ledger: &str,
    q: &str,
    status: &str,
    bill: &str,
    limit: usize,
) -> Vec<Value> {
    let d = money_load(ctx);
    let mut rows: Vec<Value> = garr(&d, "entries")
        .into_iter()
        .map(|mut e| {
            entry_fix(&mut e);
            e
        })
        .collect();
    if !month.is_empty() {
        rows.retain(|e| gs(e, "month") == month);
    }
    if !ledger.is_empty() {
        rows.retain(|e| gs(e, "ledger") == ledger);
    }
    if !status.is_empty() {
        rows.retain(|e| gs(e, "status") == status);
    }
    if !bill.is_empty() {
        rows.retain(|e| gs(e, "bill") == bill);
    }
    if !q.is_empty() {
        let kw = q.to_lowercase();
        rows.retain(|e| {
            let tags = garr(e, "tags")
                .iter()
                .map(|t| t.as_str().unwrap_or("").to_string())
                .collect::<Vec<_>>()
                .join(" ");
            format!("{}{}{}", gs(e, "vendor"), gs(e, "note"), tags)
                .to_lowercase()
                .contains(&kw)
        });
    }
    rows.sort_by(|a, b| {
        let ka = (gs(a, "date"), gs(a, "created_at"));
        let kb = (gs(b, "date"), gs(b, "created_at"));
        kb.cmp(&ka)
    });
    rows.truncate(limit.max(0));
    rows
}

pub fn entry_get(ctx: &Ctx, eid: &str) -> Option<Value> {
    let d = money_load(ctx);
    garr(&d, "entries").into_iter().find(|e| gs(e, "id") == eid).map(|mut e| {
        entry_fix(&mut e);
        e
    })
}

/// 新增或修改一条账。只认白名单字段，patch 语义（没传的保持原样）。
pub fn entry_save(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let eid = gs(payload, "id");
    let mut entries = garr(&d, "entries");
    let pos = if eid.is_empty() {
        None
    } else {
        Some(
            entries
                .iter()
                .position(|e| gs(e, "id") == eid)
                .ok_or_else(|| "没有这条账".to_string())?,
        )
    };
    let idx = match pos {
        Some(i) => i,
        None => {
            entries.push(json!({
                "id": nid("m"), "created_at": now(), "status": "booked", "source": "manual"
            }));
            entries.len() - 1
        }
    };
    {
        let row = &mut entries[idx];
        for k in ENTRY_FIELDS {
            if let Some(v) = payload.get(k) {
                obj_mut(row).insert(k.to_string(), v.clone());
            }
        }
        if let Some(Value::String(t)) = payload.get("tags") {
            obj_mut(row).insert("tags".into(), json!(split_tags(t)));
        }
        if let Some(Value::String(t)) = payload.get("images") {
            let list: Vec<String> = t
                .split(',')
                .map(|x| x.trim().to_string())
                .filter(|x| !x.is_empty())
                .collect();
            obj_mut(row).insert("images".into(), json!(list));
        }
        obj_mut(row).insert("updated_at".into(), json!(now()));
        entry_fix(row);
    }
    let row = entries[idx].clone();
    d["entries"] = json!(entries);
    money_save(ctx, &mut d);
    Ok(row)
}

/// 进回收站，不真删。图片跟着走，后悔了还能捡回来。
pub fn entry_delete(ctx: &Ctx, eid: &str) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let mut entries = garr(&d, "entries");
    let Some(pos) = entries.iter().position(|e| gs(e, "id") == eid) else {
        return Err("没有这条账".into());
    };
    let row = entries.remove(pos);
    let root = data_root(ctx);
    let trash = root.join("_回收站");
    let _ = std::fs::create_dir_all(&trash);
    save_json(
        &trash.join(format!("{}.json", eid)),
        &json!({"kind": "entry", "at": now(), "entry": row}),
    );
    let src = root.join("记账").join("图片").join(eid);
    if src.exists() {
        let _ = std::fs::rename(&src, trash.join(format!("img-{}", eid)));
    }
    d["entries"] = json!(entries);
    money_save(ctx, &mut d);
    Ok(json!({"ok": true}))
}

pub fn summary(ctx: &Ctx, month: &str) -> Value {
    let d = money_load(ctx);
    let month = if month.is_empty() { now_month() } else { month.to_string() };
    let rows: Vec<Value> = garr(&d, "entries")
        .into_iter()
        .map(|mut e| {
            entry_fix(&mut e);
            e
        })
        .collect();
    let booked: Vec<&Value> = rows.iter().filter(|e| gs(e, "status") == "booked").collect();
    let m: Vec<&&Value> = booked.iter().filter(|e| gs(e, "month") == month).collect();
    let out = round2(m.iter().filter(|e| gs(e, "dir") == "out").map(|e| gf(e, "amount")).sum());
    let inc = round2(m.iter().filter(|e| gs(e, "dir") == "in").map(|e| gf(e, "amount")).sum());
    let day = today();
    let d_out = round2(
        booked
            .iter()
            .filter(|e| gs(e, "date") == day && gs(e, "dir") == "out")
            .map(|e| gf(e, "amount"))
            .sum(),
    );
    let drafts: Vec<&Value> = rows.iter().filter(|e| gs(e, "status") == "draft").collect();
    json!({
        "month": month,
        "out": out, "in": inc, "net": round2(inc - out),
        "today_out": d_out, "n_month": m.len(),
        "draft": drafts.len(),
        "draft_amount": round2(drafts.iter().map(|e| gf(e, "amount")).sum::<f64>()),
        "n_all": booked.len(),
    })
}

// --------------------------------------------------------------------------- 账单

pub fn bills(ctx: &Ctx) -> Vec<Value> {
    let d = money_load(ctx);
    let entries: Vec<Value> = garr(&d, "entries")
        .into_iter()
        .map(|mut e| {
            entry_fix(&mut e);
            e
        })
        .collect();
    let mut out = Vec::new();
    for b in garr(&d, "bills") {
        let bid = gs(&b, "id");
        let rows: Vec<&Value> = entries.iter().filter(|e| gs(e, "bill") == bid).collect();
        let mut x = b.clone();
        let o = obj_mut(&mut x);
        o.insert("count".into(), json!(rows.len()));
        o.insert(
            "sum_out".into(),
            json!(round2(
                rows.iter().filter(|e| gs(e, "dir") == "out").map(|e| gf(e, "amount")).sum::<f64>()
            )),
        );
        o.insert(
            "sum_in".into(),
            json!(round2(
                rows.iter().filter(|e| gs(e, "dir") == "in").map(|e| gf(e, "amount")).sum::<f64>()
            )),
        );
        out.push(x);
    }
    out.sort_by(|a, b| {
        let ka = (gs(a, "month"), gs(a, "created_at"));
        let kb = (gs(b, "month"), gs(b, "created_at"));
        kb.cmp(&ka)
    });
    out
}

/// 把「某月 × 某账本」里还没归账单的条目收进一张账单。
/// 已经归过的不动，所以月底点两次不会重复收账。
pub fn bill_make(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let month = {
        let m = gs(payload, "month");
        if m.is_empty() { now_month() } else { m }
    };
    let ledger = gs(payload, "ledger");
    let title = {
        let t = gs_limit(payload, "title", 40);
        if t.is_empty() { format!("{} 账单", month) } else { t }
    };
    let bid = gs(payload, "id");
    let mut bills_v = garr(&d, "bills");
    let idx = if bid.is_empty() {
        None
    } else {
        bills_v.iter().position(|b| gs(b, "id") == bid)
    };
    let id = match idx {
        Some(i) => gs(&bills_v[i], "id"),
        None => {
            let new_id = nid("b");
            bills_v.push(json!({
                "id": new_id, "month": month, "ledger": ledger, "title": title,
                "status": "open", "created_at": now()
            }));
            new_id
        }
    };
    let mut entries = garr(&d, "entries");
    let mut picked = 0;
    for e in entries.iter_mut() {
        if truthy(e.get("bill")) {
            continue;
        }
        if gs(e, "status") == "draft" {
            continue;
        }
        let date = gs(e, "date");
        if date.len() < 7 || &date[..7] != month {
            continue;
        }
        if !ledger.is_empty() && gs(e, "ledger") != ledger {
            continue;
        }
        let o = obj_mut(e);
        o.insert("bill".into(), json!(id));
        o.insert("updated_at".into(), json!(now()));
        picked += 1;
    }
    d["bills"] = json!(bills_v);
    d["entries"] = json!(entries);
    money_save(ctx, &mut d);
    Ok(json!({"id": id, "picked": picked}))
}

pub fn bill_settle(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let bid = gs(payload, "id");
    let mut bills_v = garr(&d, "bills");
    let Some(bill) = bills_v.iter_mut().find(|b| gs(b, "id") == bid) else {
        return Err("没有这张账单".into());
    };
    let settled = gs(payload, "status") != "open";
    let status = if settled { "settled" } else { "open" };
    let o = obj_mut(bill);
    o.insert("status".into(), json!(status));
    o.insert(
        "settled_at".into(),
        json!(if settled { now() } else { String::new() }),
    );
    d["bills"] = json!(bills_v);
    money_save(ctx, &mut d);
    Ok(json!({"id": bid, "status": status}))
}

/// 散掉账单：条目退回「未归账单」，条目本身一条不丢。
pub fn bill_delete(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = money_load(ctx);
    let bid = gs(payload, "id");
    let mut bills_v = garr(&d, "bills");
    bills_v.retain(|b| gs(b, "id") != bid);
    let mut entries = garr(&d, "entries");
    let mut released = 0;
    for e in entries.iter_mut() {
        if gs(e, "bill") == bid {
            let o = obj_mut(e);
            o.insert("bill".into(), Value::Null);
            o.insert("updated_at".into(), json!(now()));
            released += 1;
        }
    }
    d["bills"] = json!(bills_v);
    d["entries"] = json!(entries);
    money_save(ctx, &mut d);
    Ok(json!({"released": released}))
}

// --------------------------------------------------------------------------- 笔记分类

const SEED_CATS: [(&str, &str, &str); 4] = [
    ("inbox", "随手记", "#8a8f98"),
    ("idea", "想法", "#c08a3e"),
    ("read", "阅读", "#3f8f8f"),
    ("work", "工作", "#7d6cf0"),
];

fn notes_load(ctx: &Ctx) -> Value {
    let mut d = jsonio::read_json(&notes_file(ctx)).unwrap_or(Value::Null);
    if !d.is_object() {
        d = json!({});
    }
    {
        let o = obj_mut(&mut d);
        let empty = o
            .get("cats")
            .and_then(|v| v.as_array())
            .map(|a| a.is_empty())
            .unwrap_or(true);
        if empty {
            o.insert(
                "cats".into(),
                json!(SEED_CATS
                    .iter()
                    .enumerate()
                    .map(|(k, (id, name, color))| json!({
                        "id": id, "name": name, "color": color, "parent": "", "order": k
                    }))
                    .collect::<Vec<_>>()),
            );
        }
        o.entry("entries").or_insert_with(|| json!([]));
    }
    // 「每日工作流水」这类笔记（`source: "flow"`）正文不认库里的旧快照：
    // 每次读都从底稿现算，底稿改了这里立刻跟上（最新日期在上）。底稿读不到就沿用旧正文。
    if let Some(body) = crate::routes::w5b::flow::note_body(ctx) {
        if let Some(entries) = d.get_mut("entries").and_then(|v| v.as_array_mut()) {
            for e in entries.iter_mut() {
                if gs(e, "source") != "flow" {
                    continue;
                }
                if let Some(blocks) = e.get_mut("blocks").and_then(|v| v.as_array_mut()) {
                    if let Some(b) = blocks.first_mut() {
                        obj_mut(b).insert("body".into(), json!(body.clone()));
                    } else {
                        blocks.push(json!({
                            "id": nid("b"), "type": "md", "body": body.clone(),
                            "files": [], "created_at": now()
                        }));
                    }
                }
            }
        }
    }
    d
}

fn notes_save(ctx: &Ctx, d: &mut Value) {
    obj_mut(d).insert("updated_at".into(), json!(now()));
    save_json(&notes_file(ctx), d);
}

pub fn cats(ctx: &Ctx) -> Vec<Value> {
    let d = notes_load(ctx);
    let entries = garr(&d, "entries");
    let mut rows = garr(&d, "cats");
    rows.sort_by(|a, b| {
        let oa = a.get("order").and_then(|v| v.as_i64()).unwrap_or(0);
        let ob = b.get("order").and_then(|v| v.as_i64()).unwrap_or(0);
        (oa, gs(a, "name")).cmp(&(ob, gs(b, "name")))
    });
    for c in rows.iter_mut() {
        let cid = gs(c, "id");
        let n = entries.iter().filter(|e| gs(e, "cat") == cid).count();
        obj_mut(c).insert("n".into(), json!(n));
    }
    rows
}

pub fn cat_save(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let cid = gs(payload, "id");
    let name = gs_limit(payload, "name", 20);
    if name.is_empty() {
        return Err("分类没有名字".into());
    }
    let mut cats_v = garr(&d, "cats");
    if !cid.is_empty() {
        let Some(row) = cats_v.iter_mut().find(|c| gs(c, "id") == cid) else {
            return Err("没有这个分类".into());
        };
        let color = {
            let c = gs(payload, "color");
            if c.is_empty() {
                let old = gs(row, "color");
                if old.is_empty() { "#8a8f98".to_string() } else { old }
            } else {
                c
            }
        };
        let parent = payload.get("parent").map(|_| gs(payload, "parent"));
        let o = obj_mut(row);
        o.insert("name".into(), json!(name));
        o.insert("color".into(), json!(color));
        if let Some(p) = parent {
            o.insert("parent".into(), json!(p));
        }
        d["cats"] = json!(cats_v);
        notes_save(ctx, &mut d);
        return Ok(json!({"id": cid, "name": name}));
    }
    let base = {
        static RE: OnceLock<Regex> = OnceLock::new();
        let re = RE.get_or_init(|| Regex::new(r"[^a-z0-9]+").unwrap());
        let b = re.replace_all(&name.to_lowercase(), "").to_string();
        if b.is_empty() { "cat".to_string() } else { b }
    };
    let mut cid = base.clone();
    let mut i = 2;
    while cats_v.iter().any(|c| gs(c, "id") == cid) {
        cid = format!("{}{}", base, i);
        i += 1;
    }
    let color = {
        let c = gs(payload, "color");
        if c.is_empty() { "#8a8f98".to_string() } else { c }
    };
    let order = cats_v.len();
    cats_v.push(json!({
        "id": cid, "name": name, "color": color,
        "parent": gs(payload, "parent"), "order": order
    }));
    d["cats"] = json!(cats_v);
    notes_save(ctx, &mut d);
    Ok(json!({"id": cid, "name": name}))
}

/// 删分类：条目移到「随手记」，绝不连带删内容。
pub fn cat_delete(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let cid = gs(payload, "id");
    let mut cats_v = garr(&d, "cats");
    cats_v.retain(|c| gs(c, "id") != cid);
    let fallback = if cats_v.iter().any(|c| gs(c, "id") == "inbox") {
        "inbox".to_string()
    } else {
        cats_v
            .first()
            .map(|c| gs(c, "id"))
            .unwrap_or_else(|| "inbox".to_string())
    };
    let mut entries = garr(&d, "entries");
    let mut moved = 0;
    for e in entries.iter_mut() {
        if gs(e, "cat") == cid {
            let o = obj_mut(e);
            o.insert("cat".into(), json!(fallback));
            o.insert("updated_at".into(), json!(now()));
            moved += 1;
        }
    }
    d["cats"] = json!(cats_v);
    d["entries"] = json!(entries);
    notes_save(ctx, &mut d);
    Ok(json!({"moved": moved}))
}

// --------------------------------------------------------------------------- 笔记条目

fn block_fix(b: &mut Value) {
    let ty = {
        let t = gs(b, "type");
        if t.is_empty() { "md".to_string() } else { t }
    };
    let o = obj_mut(b);
    o.insert("type".into(), json!(ty));
    o.entry("body").or_insert_with(|| json!(""));
    o.entry("files").or_insert_with(|| json!([]));
    o.entry("created_at").or_insert_with(|| json!(now()));
}

fn note_fix(e: &mut Value) {
    let title = {
        let t = gs_limit(e, "title", 120);
        if t.is_empty() { "未命名".to_string() } else { t }
    };
    let blocks: Vec<Value> = garr(e, "blocks")
        .into_iter()
        .map(|mut b| {
            block_fix(&mut b);
            b
        })
        .collect();
    let created = {
        let c = gs(e, "created_at");
        if c.is_empty() { now() } else { c }
    };
    let o = obj_mut(e);
    o.insert("title".into(), json!(title));
    o.entry("cat").or_insert_with(|| json!("inbox"));
    o.entry("tags").or_insert_with(|| json!([]));
    o.insert("blocks".into(), json!(blocks));
    o.entry("created_at").or_insert_with(|| json!(created.clone()));
    o.entry("updated_at").or_insert_with(|| json!(created));
    o.entry("pinned").or_insert_with(|| json!(false));
}

fn excerpt(e: &Value, limit: usize) -> String {
    static TAGS: OnceLock<Regex> = OnceLock::new();
    static HEAD: OnceLock<Regex> = OnceLock::new();
    static BULLET: OnceLock<Regex> = OnceLock::new();
    static WS: OnceLock<Regex> = OnceLock::new();
    let tags = TAGS.get_or_init(|| Regex::new(r"<[^>]+>").unwrap());
    let head = HEAD.get_or_init(|| Regex::new(r"(?m)^\s{0,3}#{1,6}\s*").unwrap());
    let bullet = BULLET.get_or_init(|| Regex::new(r"(?m)^\s*[-*+]\s+").unwrap());
    let ws = WS.get_or_init(|| Regex::new(r"\s+").unwrap());
    for b in garr(e, "blocks") {
        let mut body = gs(&b, "body");
        if gs(&b, "type") == "html" {
            body = tags.replace_all(&body, " ").to_string();
        }
        let body = head.replace_all(&body, "").to_string();
        let body = bullet.replace_all(&body, "").to_string();
        let body = ws.replace_all(&body, " ").trim().to_string();
        if !body.is_empty() {
            return body.chars().take(limit).collect();
        }
    }
    let files: Vec<Value> = garr(e, "blocks")
        .iter()
        .flat_map(|b| garr(b, "files"))
        .collect();
    if !files.is_empty() {
        let names: Vec<String> = files.iter().take(2).map(|f| gs(f, "name")).collect();
        return format!("附件 {}", names.join("、"));
    }
    String::new()
}

pub fn note_entries(ctx: &Ctx, cat: &str, q: &str, limit: usize) -> Vec<Value> {
    let d = notes_load(ctx);
    let mut rows: Vec<Value> = garr(&d, "entries")
        .into_iter()
        .map(|mut e| {
            note_fix(&mut e);
            e
        })
        .collect();
    if !cat.is_empty() {
        rows.retain(|e| gs(e, "cat") == cat);
    }
    if !q.is_empty() {
        let kw = q.to_lowercase();
        rows.retain(|e| {
            let tags = garr(e, "tags")
                .iter()
                .map(|t| t.as_str().unwrap_or("").to_string())
                .collect::<Vec<_>>()
                .join(" ");
            let body = garr(e, "blocks")
                .iter()
                .map(|b| gs(b, "body"))
                .collect::<Vec<_>>()
                .join(" ");
            format!("{} {} {}", gs(e, "title"), tags, body)
                .to_lowercase()
                .contains(&kw)
        });
    }
    rows.sort_by(|a, b| {
        let pa = truthy(a.get("pinned"));
        let pb = truthy(b.get("pinned"));
        (pa, gs(a, "updated_at")).cmp(&(pb, gs(b, "updated_at")))
    });
    rows.reverse();
    rows.truncate(limit.max(0));
    // 列表不需要全文，摘要就够了 —— 几千字正文搬到列表页会把手机拖死
    rows.into_iter()
        .map(|e| {
            let blocks = garr(&e, "blocks");
            let n_files: usize = blocks.iter().map(|b| garr(b, "files").len()).sum();
            json!({
                "id": gs(&e, "id"),
                "title": gs(&e, "title"),
                "cat": gs(&e, "cat"),
                "tags": e.get("tags").cloned().unwrap_or(json!([])),
                "created_at": gs(&e, "created_at"),
                "updated_at": gs(&e, "updated_at"),
                "pinned": truthy(e.get("pinned")),
                "n_blocks": blocks.len(),
                "n_files": n_files,
                "excerpt": excerpt(&e, 90),
            })
        })
        .collect()
}

pub fn note_get(ctx: &Ctx, eid: &str) -> Option<Value> {
    let d = notes_load(ctx);
    garr(&d, "entries").into_iter().find(|e| gs(e, "id") == eid).map(|mut e| {
        note_fix(&mut e);
        e
    })
}

/// 新建 / 改标题 / 挪分类 / 打标签。内容块走 block_save，不在这里。
pub fn note_save(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let eid = gs(payload, "id");
    let mut entries = garr(&d, "entries");
    let idx = if eid.is_empty() {
        let first_body = gs(payload, "body");
        let ty = {
            let t = gs(payload, "type");
            if t.is_empty() { "md".to_string() } else { t }
        };
        let mut blocks = Vec::new();
        if !first_body.is_empty() {
            blocks.push(json!({
                "id": nid("b"), "type": ty, "body": first_body,
                "files": [], "created_at": now()
            }));
        }
        entries.push(json!({
            "id": nid("n"), "created_at": now(), "blocks": blocks
        }));
        entries.len() - 1
    } else {
        entries
            .iter()
            .position(|e| gs(e, "id") == eid)
            .ok_or_else(|| "没有这篇笔记".to_string())?
    };
    {
        let row = &mut entries[idx];
        for k in ["title", "cat", "pinned"] {
            if let Some(v) = payload.get(k) {
                obj_mut(row).insert(k.to_string(), v.clone());
            }
        }
        if let Some(t) = payload.get("tags") {
            let list = match t {
                Value::String(s) => json!(split_tags(s)),
                Value::Array(a) => json!(a
                    .iter()
                    .map(|x| x.as_str().unwrap_or("").to_string())
                    .filter(|x| !x.is_empty())
                    .collect::<Vec<_>>()),
                _ => json!([]),
            };
            obj_mut(row).insert("tags".into(), list);
        }
        obj_mut(row).insert("updated_at".into(), json!(now()));
        note_fix(row);
    }
    let row = entries[idx].clone();
    d["entries"] = json!(entries);
    notes_save(ctx, &mut d);
    Ok(row)
}

pub fn note_delete(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let eid = gs(payload, "id");
    let mut entries = garr(&d, "entries");
    let Some(pos) = entries.iter().position(|e| gs(e, "id") == eid) else {
        return Err("没有这篇笔记".into());
    };
    let row = entries.remove(pos);
    let root = data_root(ctx);
    let trash = root.join("_回收站");
    let _ = std::fs::create_dir_all(&trash);
    save_json(
        &trash.join(format!("{}.json", eid)),
        &json!({"kind": "note", "at": now(), "entry": row}),
    );
    let src = root.join("笔记").join("附件").join(&eid);
    if src.exists() {
        let _ = std::fs::rename(&src, trash.join(format!("files-{}", eid)));
    }
    d["entries"] = json!(entries);
    notes_save(ctx, &mut d);
    Ok(json!({"ok": true}))
}

pub fn block_save(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let eid = gs(payload, "entry");
    let mut entries = garr(&d, "entries");
    let idx = entries
        .iter()
        .position(|e| gs(e, "id") == eid)
        .ok_or_else(|| "没有这篇笔记".to_string())?;
    if gs(&entries[idx], "source") == "flow" {
        return Err("这篇笔记跟随工作流水实时同步，正文请改工作流水底稿".to_string());
    }
    let bid = gs(payload, "id");
    let row = &mut entries[idx];
    let mut blocks = garr(row, "blocks");
    let bpos = if bid.is_empty() {
        blocks.push(json!({"id": nid("b"), "created_at": now(), "files": []}));
        blocks.len() - 1
    } else {
        blocks
            .iter()
            .position(|b| gs(b, "id") == bid)
            .ok_or_else(|| "没有这块内容".to_string())?
    };
    {
        let blk = &mut blocks[bpos];
        if payload.get("type").is_some() {
            let ty = {
                let t = gs(payload, "type");
                if t.is_empty() { "md".to_string() } else { t }
            };
            obj_mut(blk).insert("type".into(), json!(ty));
        }
        if payload.get("body").is_some() {
            let body = match payload.get("body") {
                Some(Value::String(s)) => s.clone(),
                Some(Value::Null) | None => String::new(),
                Some(other) => other.to_string(),
            };
            obj_mut(blk).insert("body".into(), json!(body));
        }
        if payload.get("files").is_some() {
            obj_mut(blk).insert("files".into(), payload.get("files").cloned().unwrap_or(json!([])));
        }
        block_fix(blk);
    }
    let blk = blocks[bpos].clone();
    obj_mut(row).insert("blocks".into(), json!(blocks));
    obj_mut(row).insert("updated_at".into(), json!(now()));
    d["entries"] = json!(entries);
    notes_save(ctx, &mut d);
    Ok(blk)
}

pub fn block_delete(ctx: &Ctx, payload: &Value) -> Result<Value, String> {
    let mut d = notes_load(ctx);
    let eid = gs(payload, "entry");
    let bid = gs(payload, "id");
    let mut entries = garr(&d, "entries");
    let idx = entries
        .iter()
        .position(|e| gs(e, "id") == eid)
        .ok_or_else(|| "没有这篇笔记".to_string())?;
    let row = &mut entries[idx];
    let mut blocks = garr(row, "blocks");
    blocks.retain(|b| gs(b, "id") != bid);
    obj_mut(row).insert("blocks".into(), json!(blocks));
    obj_mut(row).insert("updated_at".into(), json!(now()));
    d["entries"] = json!(entries);
    notes_save(ctx, &mut d);
    Ok(json!({"ok": true}))
}

// --------------------------------------------------------------------------- 文件

fn safe_name(name: &str, limit: usize) -> String {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| Regex::new(r"[^\w\u4e00-\u9fff.\-]+").unwrap());
    let raw = if name.trim().is_empty() { "file" } else { name };
    let n = raw
        .replace('/', "_")
        .replace('\\', "_")
        .trim_matches(|c: char| c == ' ' || c == '.')
        .to_string();
    let mut n = re.replace_all(&n, "_").to_string();
    if n.is_empty() {
        n = "file".into();
    }
    match n.rsplit_once('.') {
        Some((stem, ext)) => {
            let stem: String = stem.chars().take(limit).collect();
            format!("{}.{}", stem, ext.chars().take(12).collect::<String>())
        }
        None => n.chars().take(limit).collect(),
    }
}

fn kind_dir(ctx: &Ctx, kind: &str, eid: &str) -> PathBuf {
    let p = if kind == "money" {
        data_root(ctx).join("记账").join("图片").join(eid)
    } else {
        data_root(ctx).join("笔记").join("附件").join(eid)
    };
    let _ = std::fs::create_dir_all(&p);
    p
}

/// 落盘一张图 / 一个附件，返回可存进 JSON 的相对路径。
pub fn save_upload(ctx: &Ctx, kind: &str, eid: &str, name: &str, data: &[u8]) -> Value {
    let dir = kind_dir(ctx, kind, eid);
    let fn0 = safe_name(name, 80);
    let mut p = dir.join(&fn0);
    let mut i = 2;
    while p.exists() {
        // 同名就加序号，不覆盖别人的图
        let (stem, ext) = match fn0.rsplit_once('.') {
            Some((s, e)) => (s.to_string(), format!(".{}", e)),
            None => (fn0.clone(), String::new()),
        };
        p = dir.join(format!("{}-{}{}", stem, i, ext));
        i += 1;
    }
    let _ = std::fs::write(&p, data);
    let root = data_root(ctx);
    let rel = p
        .strip_prefix(&root)
        .map(|x| x.to_string_lossy().to_string())
        .unwrap_or_else(|_| p.to_string_lossy().to_string());
    json!({"path": rel, "name": p.file_name().map(|x| x.to_string_lossy().to_string()).unwrap_or_default(), "size": data.len()})
}

/// 相对路径 → 真路径，越界一律拒绝（`?p=../../` 这种）。
pub fn resolve_rel(ctx: &Ctx, rel: &str) -> Option<PathBuf> {
    let root = std::fs::canonicalize(data_root(ctx)).ok()?;
    let joined = root.join(rel);
    let p = std::fs::canonicalize(&joined).ok()?;
    if !p.starts_with(&root) {
        return None;
    }
    p.is_file().then_some(p)
}

// --------------------------------------------------------------------------- 文档取文

fn unescape_xml(s: &str) -> String {
    let mut out = s
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'");
    out = out.replace("&amp;", "&");
    out
}

pub fn docx_text(path: &Path) -> String {
    static PARA: OnceLock<Regex> = OnceLock::new();
    static RUN: OnceLock<Regex> = OnceLock::new();
    let para = PARA.get_or_init(|| Regex::new(r"(?s)<w:p[ >].*?</w:p>|<w:p/>").unwrap());
    let run = RUN.get_or_init(|| Regex::new(r"(?s)<w:t[^>]*>(.*?)</w:t>").unwrap());
    let Ok(f) = std::fs::File::open(path) else {
        return String::new();
    };
    let Ok(mut ar) = zip::ZipArchive::new(f) else {
        return String::new();
    };
    let Ok(mut z) = ar.by_name("word/document.xml") else {
        return String::new();
    };
    let mut buf = Vec::new();
    if z.read_to_end(&mut buf).is_err() {
        return String::new();
    }
    let xml = String::from_utf8_lossy(&buf).to_string();
    let mut lines: Vec<String> = Vec::new();
    for m in para.find_iter(&xml) {
        let mut line = String::new();
        for c in run.captures_iter(m.as_str()) {
            if let Some(t) = c.get(1) {
                line.push_str(t.as_str());
            }
        }
        lines.push(unescape_xml(&line).trim().to_string());
    }
    lines.join("\n").trim().to_string()
}

pub fn pptx_text(path: &Path) -> String {
    static SLIDE: OnceLock<Regex> = OnceLock::new();
    static PARA: OnceLock<Regex> = OnceLock::new();
    static RUN: OnceLock<Regex> = OnceLock::new();
    static NUM: OnceLock<Regex> = OnceLock::new();
    let slide = SLIDE.get_or_init(|| Regex::new(r"^ppt/slides/slide(\d+)\.xml$").unwrap());
    let para = PARA.get_or_init(|| Regex::new(r"(?s)<a:p[ >].*?</a:p>").unwrap());
    let run = RUN.get_or_init(|| Regex::new(r"(?s)<a:t[^>]*>(.*?)</a:t>").unwrap());
    let num = NUM.get_or_init(|| Regex::new(r"(\d+)").unwrap());
    let Ok(f) = std::fs::File::open(path) else {
        return String::new();
    };
    let Ok(mut ar) = zip::ZipArchive::new(f) else {
        return String::new();
    };
    let mut slides: Vec<(i64, String)> = ar
        .file_names()
        .filter(|n| slide.is_match(n))
        .map(|n| {
            let idx = slide
                .captures(n)
                .and_then(|c| c.get(1))
                .and_then(|m| m.as_str().parse::<i64>().ok())
                .unwrap_or(0);
            (idx, n.to_string())
        })
        .collect();
    slides.sort_by_key(|(i, _)| *i);
    let mut out: Vec<String> = Vec::new();
    for (idx, name) in slides {
        let Ok(mut z) = ar.by_name(&name) else { continue };
        let mut buf = Vec::new();
        if z.read_to_end(&mut buf).is_err() {
            continue;
        }
        let xml = String::from_utf8_lossy(&buf).to_string();
        let mut paras: Vec<String> = Vec::new();
        for m in para.find_iter(&xml) {
            let mut txt = String::new();
            for c in run.captures_iter(m.as_str()) {
                if let Some(t) = c.get(1) {
                    txt.push_str(t.as_str());
                }
            }
            let txt = unescape_xml(&txt).trim().to_string();
            if !txt.is_empty() {
                paras.push(txt);
            }
        }
        if !paras.is_empty() {
            out.push(format!("## 第 {} 页\n\n{}", idx, paras.join("\n\n")));
        }
    }
    let _ = num;
    out.join("\n\n").trim().to_string()
}

pub fn html_text(raw: &str) -> String {
    static SCRIPT: OnceLock<Regex> = OnceLock::new();
    static BREAK: OnceLock<Regex> = OnceLock::new();
    static TAGS: OnceLock<Regex> = OnceLock::new();
    static SPACE: OnceLock<Regex> = OnceLock::new();
    let script = SCRIPT.get_or_init(|| {
        Regex::new(r"(?is)<(script|style)[^>]*>.*?</(script|style)>").unwrap()
    });
    let brk = BREAK.get_or_init(|| Regex::new(r"(?i)<br\s*/?>|</p>|</div>|</h[1-6]>").unwrap());
    let tags = TAGS.get_or_init(|| Regex::new(r"<[^>]+>").unwrap());
    let space = SPACE.get_or_init(|| Regex::new(r"[ \t]+").unwrap());
    let s = script.replace_all(raw, " ");
    let s = brk.replace_all(&s, "\n");
    let s = tags.replace_all(&s, " ");
    let s = s
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"");
    space.replace_all(&s, " ").trim().to_string()
}

/// 存附件 + 顺手取一份文字。能取文的（md/html/docx/pptx）取出来，
/// 取不了的（pdf/图片）留着原文件，界面按类型给对应预览。
pub fn ingest_file(ctx: &Ctx, kind: &str, eid: &str, name: &str, data: &[u8]) -> Value {
    let mut saved = save_upload(ctx, kind, eid, name, data);
    let ext = name
        .rsplit_once('.')
        .map(|(_, e)| e.to_lowercase())
        .unwrap_or_default();
    let text = if matches!(ext.as_str(), "md" | "markdown" | "txt") {
        String::from_utf8_lossy(data).to_string()
    } else if matches!(ext.as_str(), "html" | "htm") {
        html_text(&String::from_utf8_lossy(data))
    } else if ext == "docx" || ext == "pptx" {
        let path = data_root(ctx).join(saved.get("path").and_then(|v| v.as_str()).unwrap_or(""));
        if ext == "docx" {
            docx_text(&path)
        } else {
            pptx_text(&path)
        }
    } else {
        String::new()
    };
    let o = obj_mut(&mut saved);
    o.insert("ext".into(), json!(ext));
    o.insert("text".into(), json!(text.chars().take(20000).collect::<String>()));
    saved
}

// --------------------------------------------------------------------------- 整理

pub fn tidy_format(text: &str) -> String {
    static HEAD: OnceLock<Regex> = OnceLock::new();
    static BULLET: OnceLock<Regex> = OnceLock::new();
    static BLANK: OnceLock<Regex> = OnceLock::new();
    let head = HEAD.get_or_init(|| Regex::new(r"^(#{1,6})\s*(.+)$").unwrap());
    let bullet = BULLET.get_or_init(|| Regex::new(r"^[\s]*[•·*+]\s+").unwrap());
    let blank = BLANK.get_or_init(|| Regex::new(r"\n{3,}").unwrap());
    let s = text
        .replace("\r\n", "\n")
        .replace('\r', "\n")
        .replace('\u{3000}', " ")
        .replace('\t', "  ");
    let mut out: Vec<String> = Vec::new();
    for line in s.split('\n') {
        let line = line.trim_end();
        if let Some(c) = head.captures(line) {
            let h = c.get(1).map(|m| m.as_str()).unwrap_or("");
            let t = c.get(2).map(|m| m.as_str().trim()).unwrap_or("");
            out.push(format!("{} {}", h, t));
            continue;
        }
        out.push(bullet.replace(line, "- ").to_string());
    }
    let s = out.join("\n");
    format!("{}\n", blank.replace_all(&s, "\n\n").trim())
}

pub fn outline(text: &str, max_items: usize) -> Vec<String> {
    static HEAD: OnceLock<Regex> = OnceLock::new();
    static STRIP: OnceLock<Regex> = OnceLock::new();
    static WS: OnceLock<Regex> = OnceLock::new();
    static PARA: OnceLock<Regex> = OnceLock::new();
    static SENT: OnceLock<Regex> = OnceLock::new();
    let head = HEAD.get_or_init(|| Regex::new(r"^#{1,6}\s+\S").unwrap());
    let strip = STRIP.get_or_init(|| Regex::new(r"^#+\s*").unwrap());
    let ws = WS.get_or_init(|| Regex::new(r"\s+").unwrap());
    let para = PARA.get_or_init(|| Regex::new(r"\n\s*\n").unwrap());
    let sent = SENT.get_or_init(|| Regex::new(r"[。！？.!?]").unwrap());
    let heads: Vec<String> = text
        .split('\n')
        .filter(|l| head.is_match(l))
        .map(|l| strip.replace(l, "").trim().to_string())
        .take(max_items)
        .collect();
    if !heads.is_empty() {
        return heads;
    }
    let mut out: Vec<String> = Vec::new();
    for p in para.split(text) {
        let p = ws.replace_all(p, " ").trim().to_string();
        if p.is_empty() {
            continue;
        }
        let first = sent.split(&p).next().unwrap_or("");
        out.push(first.chars().take(40).collect());
        if out.len() >= max_items {
            break;
        }
    }
    out
}

// --------------------------------------------------------------------------- 配置

fn default_llm() -> Value {
    json!({
        "mode": "local",
        "local": {"base": "http://127.0.0.1:11434", "model": "qwen3.5:4b-q4_K_M"},
        "online": {"base": "https://api.openai.com/v1", "model": "", "key": ""},
        "temperature": 0.2,
        "think": false,
        "timeout": 120
    })
}

pub fn config(ctx: &Ctx) -> Value {
    let mut d = jsonio::read_json(&config_file(ctx)).unwrap_or(Value::Null);
    if !d.is_object() {
        d = json!({});
    }
    let mut llm = default_llm();
    if let Some(got) = d.get("llm").and_then(|v| v.as_object()) {
        let target = obj_mut(&mut llm);
        for (k, v) in got {
            let nested = target.get(k).map(|x| x.is_object()).unwrap_or(false);
            if v.is_object() && nested {
                let mut merged = target.get(k).cloned().unwrap_or(json!({}));
                for (k2, v2) in v.as_object().unwrap() {
                    obj_mut(&mut merged).insert(k2.clone(), v2.clone());
                }
                target.insert(k.clone(), merged);
            } else {
                target.insert(k.clone(), v.clone());
            }
        }
    }
    obj_mut(&mut d).insert("llm".into(), llm);
    d
}

pub fn config_save(ctx: &Ctx, payload: &Value) -> Value {
    let mut d = config(ctx);
    if let Some(llm) = payload.get("llm").and_then(|v| v.as_object()) {
        let mut cur = d.get("llm").cloned().unwrap_or(json!({}));
        for (k, v) in llm {
            let nested = cur.get(k).map(|x| x.is_object()).unwrap_or(false);
            if v.is_object() && nested {
                let mut merged = cur.get(k).cloned().unwrap_or(json!({}));
                for (k2, v2) in v.as_object().unwrap() {
                    obj_mut(&mut merged).insert(k2.clone(), v2.clone());
                }
                obj_mut(&mut cur).insert(k.clone(), merged);
            } else if cur.get(k).is_some() {
                obj_mut(&mut cur).insert(k.clone(), v.clone());
            }
        }
        obj_mut(&mut d).insert("llm".into(), cur);
    }
    save_json(&config_file(ctx), &d);
    d
}

/// 给前端用的配置视图：**不回 key 本身**，只说有没有。
pub fn llm_public(ctx: &Ctx) -> Value {
    let c = config(ctx)["llm"].clone();
    let online = c.get("online").cloned().unwrap_or(json!({}));
    json!({
        "mode": gs(&c, "mode"),
        "local": c.get("local").cloned().unwrap_or(json!({})),
        "online": {
            "base": gs(&online, "base"),
            "model": gs(&online, "model"),
            "has_key": !gs(&online, "key").is_empty(),
        }
    })
}
