// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：墨录（记账 + 笔记）的 HTTP 层 —— 页面 `/molu/`、接口 `/molu/api/*`。
// 不做：不做业务判定（在 `molu.rs`）与 prompt（在 `molu_ai.rs`）。
//
// **为什么整页挂在 /molu/ 而不是 /api/molu/**：前端 `const API = "api/"`
// 是相对路径，页面在 `/molu/` 下时请求自然落到 `/molu/api/...`；
// 同源、不用改一行前端，也不会和口袋里那 200 多条 `/api/*` 抢命名。
//
// 鉴权跟口袋里其它接口一致：`?k=` / `moshan_k` cookie / `x-token` 三选一。
// 页面本身不拦（和口袋首页一样），拦的是接口 —— 手机从 `/molu/?k=…` 进来时
// 页面会把 cookie 种下，之后 iframe 里的请求自带身份。

use crate::auth;
use crate::molu;
use crate::molu_ai;
use crate::paths::Ctx;
use axum::body::Bytes;
use axum::extract::{Multipart, Query, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode, Uri};
use axum::response::{IntoResponse, Redirect, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::{Arc, OnceLock};
use std::time::Instant;

type CtxState = State<Arc<Ctx>>;

fn boot() -> Instant {
    static BOOT: OnceLock<Instant> = OnceLock::new();
    *BOOT.get_or_init(Instant::now)
}

fn okj(v: Value) -> Response {
    Json(v).into_response()
}

fn errj(code: u16, msg: &str) -> Response {
    (
        StatusCode::from_u16(code).unwrap_or(StatusCode::BAD_REQUEST),
        Json(json!({"ok": false, "err": msg})),
    )
        .into_response()
}

fn q<'a>(m: &'a HashMap<String, String>, k: &str) -> &'a str {
    m.get(k).map(|s| s.as_str()).unwrap_or("")
}

fn peek(ctx: &Ctx, headers: &HeaderMap, uri: &Uri) -> Option<Response> {
    if auth::token_ok(ctx, headers, uri) {
        None
    } else {
        Some(auth::deny())
    }
}

pub fn router() -> Router<Arc<Ctx>> {
    Router::new()
        .route("/molu", get(page_redirect))
        .route("/molu/", get(page))
        .route("/molu/api/{*tail}", get(api_get))
        .route("/molu/api/{*tail}", post(api_post))
        // 两条吃 multipart 的单开：axum 里它得独占 body，不能和 Bytes 共用一个 handler。
        .route("/molu/api/money/upload", post(money_upload))
        .route("/molu/api/notes/upload", post(notes_upload))
}

async fn page_redirect(uri: Uri) -> Response {
    match uri.query() {
        Some(qs) => Redirect::temporary(&format!("/molu/?{}", qs)).into_response(),
        None => Redirect::temporary("/molu/").into_response(),
    }
}

async fn page(State(ctx): CtxState, headers: HeaderMap, uri: Uri) -> Response {
    let file = ctx.app_dir.join("molu.html");
    let Ok(body) = std::fs::read(&file) else {
        return (
            StatusCode::INTERNAL_SERVER_ERROR,
            [(header::CONTENT_TYPE, "text/plain; charset=utf-8")],
            "molu.html 缺失（打包时没带上）",
        )
            .into_response();
    };
    let mut res = (
        StatusCode::OK,
        [
            (header::CONTENT_TYPE, "text/html; charset=utf-8"),
            (header::CACHE_CONTROL, "no-store"),
        ],
        body,
    )
        .into_response();
    // `?k=正确令牌` → 种 cookie，之后地址栏里可以不带令牌（与口袋首页同一套）。
    let qmap = query_of(&uri);
    let k = q(&qmap, "k");
    if !k.is_empty() && k == ctx.token {
        let secure = if uri.scheme_str() == Some("https") { "; Secure" } else { "" };
        let cookie = format!(
            "moshan_k={}; Path=/; SameSite=strict; Max-Age={}; HttpOnly{}",
            ctx.token,
            180 * 86400,
            secure
        );
        if let Ok(v) = HeaderValue::from_str(&cookie) {
            res.headers_mut().append(header::SET_COOKIE, v);
        }
    }
    let _ = headers;
    res
}

fn query_of(uri: &Uri) -> HashMap<String, String> {
    uri.query()
        .map(|qs| {
            qs.split('&')
                .filter(|p| !p.is_empty())
                .map(|p| match p.split_once('=') {
                    Some((k, v)) => (
                        percent_decode(k),
                        percent_decode(v),
                    ),
                    None => (percent_decode(p), String::new()),
                })
                .collect()
        })
        .unwrap_or_default()
}

fn percent_decode(s: &str) -> String {
    let plus = s.replace('+', " ");
    percent_encoding::percent_decode_str(&plus)
        .decode_utf8_lossy()
        .to_string()
}

// --------------------------------------------------------------------------- GET

async fn api_get(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    Query(qm): Query<HashMap<String, String>>,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let tail = uri
        .path()
        .trim_start_matches("/molu/api/")
        .trim_end_matches('/')
        .to_string();
    match tail.as_str() {
        "ping" => okj(json!({
            "ok": true, "service": "molu", "app": "molu", "version": molu::VERSION,
            "uptime": boot().elapsed().as_secs(),
            "data": molu::data_root(&ctx).to_string_lossy()
        })),
        "bootstrap" => {
            let month = q(&qm, "month");
            okj(json!({
                "ok": true,
                "version": molu::VERSION,
                "summary": molu::summary(&ctx, month),
                "ledgers": molu::ledgers(&ctx),
                "cats": molu::cats(&ctx),
                "bills": molu::bills(&ctx).into_iter().take(6).collect::<Vec<_>>(),
                "recent": molu::entries(&ctx, "", "", "", "", "", 8),
                "drafts": molu::entries(&ctx, "", "", "", "draft", "", 30),
                "llm": molu_ai::status(&ctx).await,
                "data": molu::data_root(&ctx).to_string_lossy()
            }))
        }
        "money/summary" => okj({
            let mut v = molu::summary(&ctx, q(&qm, "month"));
            v["ok"] = json!(true);
            v
        }),
        "money/ledgers" => okj(json!({"ok": true, "items": molu::ledgers(&ctx)})),
        "money/entries" => okj(json!({
            "ok": true,
            "items": molu::entries(&ctx, q(&qm, "month"), q(&qm, "ledger"), q(&qm, "q"),
                                  q(&qm, "status"), q(&qm, "bill"), 500),
            "bills": molu::bills(&ctx)
        })),
        "money/entry" => match molu::entry_get(&ctx, q(&qm, "id")) {
            Some(item) => okj(json!({"ok": true, "item": item})),
            None => errj(400, "没有这条账"),
        },
        "money/bills" => okj(json!({"ok": true, "items": molu::bills(&ctx)})),
        "notes/cats" => okj(json!({"ok": true, "items": molu::cats(&ctx)})),
        "notes/entries" => okj(json!({
            "ok": true,
            "items": molu::note_entries(&ctx, q(&qm, "cat"), q(&qm, "q"), 300),
            "cats": molu::cats(&ctx)
        })),
        "notes/entry" => match molu::note_get(&ctx, q(&qm, "id")) {
            Some(item) => okj(json!({"ok": true, "item": item})),
            None => errj(400, "没有这篇笔记"),
        },
        "ai/status" => {
            let mut v = molu_ai::status(&ctx).await;
            v["ok"] = json!(true);
            okj(v)
        }
        "ai/config" => okj(json!({"ok": true, "llm": molu::llm_public(&ctx)})),
        "file" | "download" => {
            let rel = q(&qm, "p");
            let Some(path) = molu::resolve_rel(&ctx, rel) else {
                return errj(400, "没有这个文件");
            };
            let mime = mime_of(&path);
            let mut res = crate::routes::w4::file_bytes(&path, &mime, "private, max-age=60").await;
            if tail == "download" {
                let name = path
                    .file_name()
                    .map(|x| x.to_string_lossy().to_string())
                    .unwrap_or_else(|| "file".into());
                let disp = format!(
                    "attachment; filename*=UTF-8''{}",
                    percent_encoding::utf8_percent_encode(&name, percent_encoding::NON_ALPHANUMERIC)
                );
                if let Ok(v) = HeaderValue::from_str(&disp) {
                    res.headers_mut().insert(header::CONTENT_DISPOSITION, v);
                }
            }
            res
        }
        other => errj(404, &format!("没有这个接口：/molu/api/{}", other)),
    }
}

fn mime_of(p: &std::path::Path) -> String {
    let ext = p
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "html" | "htm" => "text/html; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "js" => "application/javascript; charset=utf-8",
        "json" => "application/json; charset=utf-8",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        "heic" => "image/heic",
        "pdf" => "application/pdf",
        "txt" | "md" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    }
    .to_string()
}

// --------------------------------------------------------------------------- POST

async fn api_post(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    Query(qm): Query<HashMap<String, String>>,
    body: Bytes,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let tail = uri
        .path()
        .trim_start_matches("/molu/api/")
        .trim_end_matches('/')
        .to_string();
    let payload: Value = if body.is_empty() {
        json!({})
    } else {
        serde_json::from_slice(&body).unwrap_or_else(|_| json!({}))
    };
    let _ = &qm;
    match tail.as_str() {
        "money/ledger" => match molu::ledger_save(&ctx, &payload) {
            Ok(v) => okj(v),
            Err(e) => errj(400, &e),
        },
        "money/ledger/delete" => match molu::ledger_delete(&ctx, &molu::gs(&payload, "id")) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "money/entry" => match molu::entry_save(&ctx, &payload) {
            Ok(item) => okj(json!({"ok": true, "item": item})),
            Err(e) => errj(400, &e),
        },
        "money/entry/delete" => match molu::entry_delete(&ctx, &molu::gs(&payload, "id")) {
            Ok(_) => okj(json!({"ok": true})),
            Err(e) => errj(400, &e),
        },
        "money/bill/make" => match molu::bill_make(&ctx, &payload) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "money/bill/settle" => match molu::bill_settle(&ctx, &payload) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "money/bill/delete" => match molu::bill_delete(&ctx, &payload) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "notes/cat" => match molu::cat_save(&ctx, &payload) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "notes/cat/delete" => match molu::cat_delete(&ctx, &payload) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                okj(v)
            }
            Err(e) => errj(400, &e),
        },
        "notes/entry" => match molu::note_save(&ctx, &payload) {
            Ok(item) => okj(json!({"ok": true, "item": item})),
            Err(e) => errj(400, &e),
        },
        "notes/entry/delete" => match molu::note_delete(&ctx, &payload) {
            Ok(_) => okj(json!({"ok": true})),
            Err(e) => errj(400, &e),
        },
        "notes/block" => match molu::block_save(&ctx, &payload) {
            Ok(block) => okj(json!({"ok": true, "block": block})),
            Err(e) => errj(400, &e),
        },
        "notes/block/delete" => match molu::block_delete(&ctx, &payload) {
            Ok(_) => okj(json!({"ok": true})),
            Err(e) => errj(400, &e),
        },
        "notes/tidy" => {
            let eid = molu::gs(&payload, "entry");
            let Some(row) = molu::note_get(&ctx, &eid) else {
                return errj(400, "没有这篇笔记");
            };
            let blocks = row.get("blocks").and_then(|b| b.as_array()).cloned().unwrap_or_default();
            let bid = molu::gs(&payload, "block");
            let blk = if !bid.is_empty() {
                blocks.iter().find(|b| molu::gs(b, "id") == bid).cloned()
            } else {
                blocks.first().cloned()
            };
            let Some(blk) = blk else {
                return errj(400, "这条笔记还没有内容");
            };
            let mode = {
                let m = molu::gs(&payload, "mode");
                if m.is_empty() { "format".to_string() } else { m }
            };
            let text = molu::gs(&blk, "body");
            let blkid = molu::gs(&blk, "id");
            if mode == "format" {
                let tidy = molu::tidy_format(&text);
                return okj(json!({
                    "ok": true, "mode": "format", "block": blkid,
                    "text": tidy, "outline": molu::outline(&tidy, 12)
                }));
            }
            let title = molu::gs(&row, "title");
            let r = molu_ai::organize(&ctx, &title, &text).await;
            let ok = r.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
            if !ok {
                return okj(json!({"ok": false,
                    "err": r.get("err").and_then(|v| v.as_str()).unwrap_or("模型不可用")}));
            }
            okj(json!({
                "ok": true, "mode": "content", "block": blkid,
                "summary": r.get("summary").cloned().unwrap_or(json!("")),
                "outline": r.get("outline").cloned().unwrap_or(json!([])),
                "clean": r.get("clean").cloned().unwrap_or(json!(""))
            }))
        }
        "notes/tidy/apply" => {
            let eid = molu::gs(&payload, "entry");
            let bid = molu::gs(&payload, "block");
            if eid.is_empty() || bid.is_empty() {
                return errj(400, "缺少 entry / block");
            }
            let patch = json!({"entry": eid, "id": bid, "body": molu::gs(&payload, "text")});
            match molu::block_save(&ctx, &patch) {
                Ok(block) => okj(json!({"ok": true, "block": block})),
                Err(e) => errj(400, &e),
            }
        }
        "ai/config" => {
            let mut cfg = payload.clone();
            if let Some(llm) = cfg.get_mut("llm").and_then(|v| v.as_object_mut()) {
                if let Some(online) = llm.get_mut("online").and_then(|v| v.as_object_mut()) {
                    let blank = online
                        .get("key")
                        .and_then(|v| v.as_str())
                        .map(|s| s.trim().is_empty())
                        .unwrap_or(true);
                    if blank {
                        online.remove("key");
                    }
                }
            }
            let got = molu::config_save(&ctx, &cfg);
            let st = molu_ai::status(&ctx).await;
            okj(json!({"ok": true, "llm": got["llm"].clone(), "status": st}))
        }
        "ai/suggest" => {
            let eid = molu::gs(&payload, "entry");
            let Some(row) = molu::note_get(&ctx, &eid) else {
                return errj(400, "没有这篇笔记");
            };
            let text = row
                .get("blocks")
                .and_then(|b| b.as_array())
                .map(|a| {
                    a.iter()
                        .map(|b| molu::gs(b, "body"))
                        .collect::<Vec<_>>()
                        .join("\n\n")
                })
                .unwrap_or_default();
            let title = molu::gs(&row, "title");
            let kind = {
                let k = molu::gs(&payload, "kind");
                if k.is_empty() { "category".to_string() } else { k }
            };
            if kind == "ask" {
                let r = molu_ai::ask_questions(&ctx, &title, &text).await;
                return okj(json!({
                    "ok": r.get("ok").cloned().unwrap_or(json!(false)),
                    "questions": r.get("questions").cloned().unwrap_or(json!([])),
                    "err": r.get("err").cloned().unwrap_or(json!(""))
                }));
            }
            let cats = molu::cats(&ctx);
            let r = molu_ai::suggest_category(&ctx, &title, &text, &cats).await;
            okj(json!({
                "ok": r.get("ok").cloned().unwrap_or(json!(false)),
                "cat": r.get("cat").cloned().unwrap_or(json!("")),
                "tags": r.get("tags").cloned().unwrap_or(json!([])),
                "reason": r.get("reason").cloned().unwrap_or(json!("")),
                "err": r.get("err").cloned().unwrap_or(json!(""))
            }))
        }
        "ai/receipt" => {
            let images: Vec<String> = payload
                .get("images")
                .and_then(|v| v.as_array())
                .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
                .unwrap_or_default();
            let mut v = molu_ai::receipt(&images);
            v["ok"] = json!(false);
            okj(v)
        }
        // 截图识别的正文入口：原生端用 macOS Vision 认完字，把文字送到这里，
        // 由本地 4B 抽字段 + 归账本。只认文本 —— 4B 没眼睛，看图是白费时间。
        "ai/receipt/text" => {
            let text = molu::gs(&payload, "text");
            let text = text.trim().to_string();
            if text.chars().count() < 4 {
                return errj(400, "认出来的字太少（不到 4 个字），换张清楚的图、或者手填");
            }
            // 账本带上「最近记过什么」：用户自己的历史比任何名字解释都准。
            // 墨禽/墨襄这种自造名，光看名字模型猜不出来，但看它最近记过什么就懂了。
            let mut ledgers = molu::ledgers(&ctx);
            for l in ledgers.iter_mut() {
                let id = molu::gs(l, "id");
                let samples: Vec<String> = molu::entries(&ctx, "", &id, "", "", "", 12)
                    .into_iter()
                    .map(|e| molu::gs(&e, "vendor"))
                    .filter(|s| !s.trim().is_empty())
                    .take(6)
                    .collect();
                l["samples"] = json!(samples);
            }
            let two_step = payload
                .get("two_step")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            okj(molu_ai::parse_receipt_text(&ctx, &text, &ledgers, two_step).await)
        }
        // 订单列表截图 · 第①步：一张图的 OCR 文字 → 若干订单块。
        // 原生端每张图各调一次，把返回的 data 攒成数组，再一次性交给第②步。
        "ai/orders/extract" => {
            let text = molu::gs(&payload, "text");
            if text.trim().chars().count() < 8 {
                return errj(400, "认出来的字太少，换张清楚的图");
            }
            let idx = molu::gs(&payload, "image_index");
            okj(molu_ai::extract_orders(&ctx, &text, &idx).await)
        }
        // 订单列表截图 · 第②步：数组 → 规范账目 + 汇总 + 待核对。
        "ai/orders/ledger" => {
            let items = payload
                .get("items")
                .and_then(|v| v.as_array())
                .cloned()
                .unwrap_or_default();
            if items.is_empty() {
                return errj(400, "没有可整理的订单（items 是空的）");
            }
            okj(molu_ai::organize_orders(&ctx, &items).await)
        }
        // 订单列表截图 · 第③步：确认后真正落账（一条订单一条账）。
        "ai/orders/commit" => {
            // 行数组走 `rows`；`ledger` 只能是账本 id（老前端把它当行数组传也认）。
            let rows = payload
                .get("rows")
                .or_else(|| payload.get("ledger"))
                .and_then(|v| v.as_array())
                .cloned()
                .unwrap_or_default();
            if rows.is_empty() {
                return errj(400, "没有可入账的条目");
            }
            let target = match payload.get("ledger") {
                Some(Value::String(s)) if !s.trim().is_empty() => s.trim().to_string(),
                _ => "pending".to_string(),
            };
            let imgs_map = payload.get("images").cloned().unwrap_or(json!({}));
            let mut added: Vec<Value> = vec![];
            let mut failed: Vec<String> = vec![];
            for r in rows.iter().take(60) {
                let amount = r.get("amount").and_then(|v| v.as_f64()).unwrap_or(0.0);
                if amount <= 0.0 {
                    failed.push(format!("{}：金额为 0，跳过", molu::gs(r, "shop")));
                    continue;
                }
                let mut imgs: Vec<String> = vec![];
                for k in r
                    .get("source_images")
                    .and_then(|v| v.as_array())
                    .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect::<Vec<_>>())
                    .unwrap_or_default()
                {
                    if let Some(p) = imgs_map.get(&k).and_then(|v| v.as_str()) {
                        imgs.push(p.to_string());
                    }
                }
                let mut note = molu::gs(r, "item_summary");
                let pending = r.get("pending").and_then(|v| v.as_f64()).unwrap_or(0.0);
                if pending > 0.0 {
                    note = format!("{}｜先用后付，待付 ¥{:.2}", note, pending);
                }
                let extra = molu::gs(r, "note");
                if !extra.is_empty() && !note.contains(&extra) {
                    note = format!("{}｜{}", note, extra);
                }
                let mut tags: Vec<String> = vec![];
                let c = molu::gs(r, "category");
                if !c.is_empty() {
                    tags.push(c);
                }
                let e = json!({
                    "date": molu::gs(r, "date"),
                    "amount": amount,
                    "dir": "out",
                    "ledger": target,
                    "vendor": molu::gs(r, "shop"),
                    "note": note,
                    "tags": tags,
                    "images": imgs,
                    "status": "booked",
                    "source": "ai_order",
                });
                match molu::entry_save(&ctx, &e) {
                    Ok(item) => added.push(item),
                    Err(err) => failed.push(err),
                }
            }
            okj(json!({
                "ok": true, "count": added.len(),
                "added": added, "failed": failed, "ledger": target
            }))
        }
        other => errj(404, &format!("没有这个接口：/molu/api/{}", other)),
    }
}

// --------------------------------------------------------------------------- 上传

/// 丢图片：给了 entry 就挂到那条账上；没给就先开一条草稿账，
/// 图存进这条账自己的目录 —— 图跟着条目走，删条目时回收站能连图一起收。
async fn money_upload(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    mut mp: Multipart,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let mut fields: HashMap<String, String> = HashMap::new();
    let mut files: Vec<(String, String, Vec<u8>)> = Vec::new(); // name, ctype, data
    loop {
        let field = match mp.next_field().await {
            Ok(Some(f)) => f,
            Ok(None) => break,
            Err(e) => return errj(400, &format!("表单解析失败：{}", e)),
        };
        let name = field.name().unwrap_or("").to_string();
        match field.file_name().map(|s| s.to_string()) {
            Some(fname) => {
                let ctype = field.content_type().unwrap_or("").to_string();
                let data = match field.bytes().await {
                    Ok(b) => b.to_vec(),
                    Err(e) => return errj(400, &format!("读文件失败：{}", e)),
                };
                files.push((fname, ctype, data));
            }
            None => {
                let v = field.text().await.unwrap_or_default();
                fields.insert(name, v);
            }
        }
    }
    if files.is_empty() {
        return errj(400, "没收到图片");
    }
    for (name, ctype, _) in &files {
        if !ctype.starts_with("image/") {
            return errj(400, &format!("只收图片：{}", name));
        }
    }
    let eid0 = fields.get("entry").cloned().unwrap_or_default();
    let eid = if !eid0.is_empty() {
        if molu::entry_get(&ctx, &eid0).is_none() {
            return errj(400, "没有这条账");
        }
        eid0
    } else {
        let ledger = fields.get("ledger").cloned().unwrap_or_default();
        let date = fields.get("date").cloned().unwrap_or_default();
        let payload = json!({
            "status": "draft", "source": "image",
            "ledger": if ledger.is_empty() { "pending".to_string() } else { ledger },
            "date": if date.is_empty() { molu::today() } else { date },
        });
        match molu::entry_save(&ctx, &payload) {
            Ok(row) => molu::gs(&row, "id"),
            Err(e) => return errj(400, &e),
        }
    };
    let mut saved: Vec<Value> = Vec::new();
    for (name, _ctype, data) in &files {
        let got = molu::save_upload(&ctx, "money", &eid, name, data);
        saved.push(json!({"path": got["path"], "name": got["name"]}));
    }
    let row = molu::entry_get(&ctx, &eid).unwrap_or_else(|| json!({}));
    let mut images: Vec<Value> = row
        .get("images")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    for s in &saved {
        images.push(s["path"].clone());
    }
    let row = match molu::entry_save(&ctx, &json!({"id": eid, "images": images})) {
        Ok(r) => r,
        Err(e) => return errj(400, &e),
    };
    okj(json!({"ok": true, "files": saved, "entry": eid, "item": row}))
}

/// 上传附件：md/html/docx/pptx/pdf/图片都收，能取文的顺手取一份文字。
async fn notes_upload(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    mut mp: Multipart,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    const ALLOWED: [&str; 15] = [
        "md", "markdown", "txt", "html", "htm", "docx", "pptx", "pdf", "png", "jpg", "jpeg",
        "gif", "webp", "csv", "json",
    ];
    let mut entry = String::new();
    let mut files: Vec<(String, Vec<u8>)> = Vec::new();
    loop {
        let field = match mp.next_field().await {
            Ok(Some(f)) => f,
            Ok(None) => break,
            Err(e) => return errj(400, &format!("表单解析失败：{}", e)),
        };
        let name = field.name().unwrap_or("").to_string();
        match field.file_name().map(|s| s.to_string()) {
            Some(fname) => {
                let data = match field.bytes().await {
                    Ok(b) => b.to_vec(),
                    Err(e) => return errj(400, &format!("读文件失败：{}", e)),
                };
                files.push((fname, data));
            }
            None => {
                let v = field.text().await.unwrap_or_default();
                if name == "entry" {
                    entry = v.trim().to_string();
                }
            }
        }
    }
    if files.is_empty() {
        return errj(400, "没收到文件");
    }
    if entry.is_empty() {
        return errj(400, "没指定笔记");
    }
    if molu::note_get(&ctx, &entry).is_none() {
        return errj(400, "没有这篇笔记");
    }
    let mut saved: Vec<Value> = Vec::new();
    for (name, data) in &files {
        let ext = name
            .rsplit_once('.')
            .map(|(_, e)| e.to_lowercase())
            .unwrap_or_default();
        if !ALLOWED.contains(&ext.as_str()) {
            return errj(400, &format!("这个格式先不收：.{}（md/html/docx/pptx/pdf/图片）", ext));
        }
        saved.push(molu::ingest_file(&ctx, "note", &entry, name, data));
    }
    // 能取文的（docx/pptx/md/html）顺手落成一块正文，附件挂在同一块下面：
    // 手机上打开就能读，不用先下载再找程序打开。
    let readable: Vec<&Value> = saved
        .iter()
        .filter(|s| {
            let text = molu::gs(s, "text");
            let ext = molu::gs(s, "ext");
            !text.trim().is_empty()
                && matches!(ext.as_str(), "md" | "markdown" | "txt" | "html" | "htm" | "docx" | "pptx")
        })
        .collect();
    let body = if readable.is_empty() {
        String::new()
    } else {
        readable
            .iter()
            .map(|s| format!("### {}\n\n{}", molu::gs(s, "name"), molu::gs(s, "text").trim()))
            .collect::<Vec<_>>()
            .join("\n\n")
    };
    let files_json: Vec<Value> = saved
        .iter()
        .map(|s| {
            json!({"path": s["path"], "name": s["name"], "size": s["size"], "ext": s["ext"]})
        })
        .collect();
    let block = match molu::block_save(
        &ctx,
        &json!({
            "entry": entry,
            "type": if body.is_empty() { "file" } else { "md" },
            "body": body,
            "files": files_json,
        }),
    ) {
        Ok(b) => b,
        Err(e) => return errj(400, &e),
    };
    okj(json!({
        "ok": true, "files": saved, "block": molu::gs(&block, "id"),
        "note": if readable.is_empty() { "只存了文件（这个格式取不了文）" } else { "已取正文" }
    }))
}
