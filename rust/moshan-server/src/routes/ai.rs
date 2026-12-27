// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：口袋页的 AI 入口 —— 「对话」与「上网」。
//   两种上游（config 的 ai.upstream 选）：
//   · "nest"（EVO 路线）：虫巢 LLM 转发 POST {nest}/llm/v1/chat/completions?device=<id>，
//     模型跑在 EVO X2 上（无审查 qwen3.6-35b…）。EVO 掉线时这条会报离线。
//   · "cherry"（Cherry Studio 路线）：直连本机 Cherry Studio 的 API 网关
//     POST {base_url}/chat/completions（默认 http://127.0.0.1:23333/v1，Bearer api_key），
//     模型写网关 /v1/models 里的 id（如 dashscope:qwen3.5-plus）。不依赖 EVO。
//   · 「上网」= 先 cn.bing.com 搜，再抓前 3 个网页正文喂给模型作答，并附来源（两条路线共用）
// 不做：不直连 EVO 的 11434（那台不开入站口，走虫巢出站 poll）；不存对话记录
//       （对话在手机浏览器 localStorage 里）；不绕过虫巢/Cherry 的鉴权。
//
// 配置（可选，写在 Moshan/config.json 的 "ai" 对象里）：
//   { "upstream": "cherry", "base_url": "http://127.0.0.1:23333/v1", "api_key": "cs-sk-…",
//     "model": "dashscope:qwen3.5-plus", "label": "Cherry · Qwen3.5 Plus",
//     "max_tokens": 4096, "temperature": 0.6 }
//   nest 路线另用：{ "upstream": "nest", "nest": "http://127.0.0.1:8782", "device": "evox2",
//     "model": "qwen3.6-35b-a3b-uncensored-hauhaucs-aggressive", "label": "EVO · Qwen3.6 无审查" }

use crate::paths::Ctx;
use crate::routes::common::{body_obj, peek};
use axum::extract::State;
use axum::http::{HeaderMap, Uri};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use futures_util::future::join_all;
use futures_util::StreamExt;
use regex::Regex;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

type CtxState = State<Arc<Ctx>>;

const DEF_UPSTREAM: &str = "nest";
const DEF_NEST: &str = "http://127.0.0.1:8782";
const DEF_DEVICE: &str = "evox2";
const DEF_MODEL: &str = "qwen3.6-35b-a3b-uncensored-hauhaucs-aggressive";
const DEF_LABEL: &str = "EVO · Qwen3.6 无审查";
const DEF_CHERRY_URL: &str = "http://127.0.0.1:23333/v1";
const DEF_CHERRY_MODEL: &str = "dashscope:qwen3.5-plus";
const DEF_CHERRY_LABEL: &str = "Cherry · Qwen3.5 Plus";
const DEF_MAX_TOKENS: u64 = 4096;
const DEF_TEMP: f64 = 0.6;
/// 虫巢服务端自己阻塞等 300 秒；这边多留 20 秒拿它的错误原文。
const WAIT_SECS: u64 = 320;
const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

pub fn router() -> Router<Arc<Ctx>> {
    Router::new()
        .route("/api/ai/status", get(status))
        .route("/api/ai/chat", post(chat))
}

struct AiConf {
    upstream: String,
    nest: String,
    device: String,
    model: String,
    label: String,
    max_tokens: u64,
    temp: f64,
    base_url: String,
    api_key: String,
}

impl AiConf {
    fn is_cherry(&self) -> bool {
        self.upstream == "cherry"
    }
    /// 报错里对上游的称呼。
    fn who(&self) -> &'static str {
        if self.is_cherry() {
            "Cherry 网关"
        } else {
            "EVO 模型"
        }
    }
}

fn conf(ctx: &Ctx) -> AiConf {
    let ai = ctx.cfg.get("ai").cloned().unwrap_or(Value::Null);
    let s = |k: &str, d: &str| {
        ai.get(k)
            .and_then(|v| v.as_str())
            .map(|x| x.trim().to_string())
            .filter(|x| !x.is_empty())
            .unwrap_or_else(|| d.to_string())
    };
    let upstream = s("upstream", DEF_UPSTREAM).to_lowercase();
    let cherry = upstream == "cherry";
    let nest = s("nest", DEF_NEST).trim_end_matches('/').to_string();
    let device = s("device", DEF_DEVICE);
    let model = s("model", if cherry { DEF_CHERRY_MODEL } else { DEF_MODEL });
    let label = s("label", if cherry { DEF_CHERRY_LABEL } else { DEF_LABEL });
    let base_url = s("base_url", DEF_CHERRY_URL)
        .trim_end_matches('/')
        .to_string();
    let api_key = ai
        .get("api_key")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let max_tokens = ai
        .get("max_tokens")
        .and_then(|v| v.as_u64())
        .unwrap_or(DEF_MAX_TOKENS)
        .clamp(256, 16384);
    let temp = ai
        .get("temperature")
        .and_then(|v| v.as_f64())
        .unwrap_or(DEF_TEMP);
    AiConf {
        upstream,
        nest,
        device,
        model,
        label,
        max_tokens,
        temp,
        base_url,
        api_key,
    }
}

/// 调虫巢的客户端：模型可能要跑好几分钟，超时必须盖过虫巢自己的等待。
fn nest_client() -> &'static reqwest::Client {
    static C: OnceLock<reqwest::Client> = OnceLock::new();
    C.get_or_init(|| {
        reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(4))
            .timeout(Duration::from_secs(WAIT_SECS))
            .build()
            .unwrap_or_else(|_| reqwest::Client::new())
    })
}

/// 查设备状态 / 搜网页 / 抓正文用的客户端：要快，不能拖住整轮对话。
fn quick_client() -> &'static reqwest::Client {
    static C: OnceLock<reqwest::Client> = OnceLock::new();
    C.get_or_init(|| {
        reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(4))
            .timeout(Duration::from_secs(12))
            .build()
            .unwrap_or_else(|_| reqwest::Client::new())
    })
}

fn cut(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

async fn nest_overview(nest: &str) -> Result<Value, String> {
    let url = format!("{}/api/fleet/overview", nest);
    let r = quick_client()
        .get(&url)
        .send()
        .await
        .map_err(|e| format!("连不上虫巢（{}）", e))?;
    if !r.status().is_success() {
        return Err(format!("虫巢回 HTTP {}", r.status().as_u16()));
    }
    r.json::<Value>()
        .await
        .map_err(|e| format!("虫巢返回的不是 JSON：{}", e))
}

fn find_device(ov: &Value, id: &str) -> Option<Value> {
    ov.get("devices")?
        .as_array()?
        .iter()
        .find(|d| d.get("id").and_then(|v| v.as_str()) == Some(id))
        .cloned()
}

/// "2026-12-16T23:00:02" -> "12-16 23:00"。
fn friendly_seen(s: &str) -> String {
    match (s.get(5..10), s.get(11..16)) {
        (Some(md), Some(hm)) => format!("{} {}", md, hm),
        _ => s.to_string(),
    }
}

/// Cherry 网关的模型清单（GET {base_url}/models）；返 (是否 200, 模型 id 列表, 错误说明)。
async fn cherry_models(c: &AiConf) -> (bool, Vec<String>, String) {
    if c.api_key.is_empty() {
        return (
            false,
            vec![],
            "config 的 ai.api_key 没填（Cherry Studio → 设置 → API 网关的密钥）".to_string(),
        );
    }
    let url = format!("{}/models", c.base_url);
    let r = quick_client()
        .get(&url)
        .bearer_auth(&c.api_key)
        .send()
        .await;
    match r {
        Ok(x) => {
            let st = x.status();
            let raw = x.text().await.unwrap_or_default();
            let v: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
            if !st.is_success() {
                return (
                    false,
                    vec![],
                    format!("Cherry 网关回 HTTP {}：{}", st.as_u16(), cut(&err_text(&v, &raw), 120).as_str()),
                );
            }
            let ids = v
                .get("data")
                .and_then(|d| d.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|m| m.get("id").and_then(|i| i.as_str()).map(|s| s.to_string()))
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            (true, ids, String::new())
        }
        Err(e) => (
            false,
            vec![],
            format!("连不上 Cherry 网关（{}）：{}", c.base_url, e),
        ),
    }
}

/// 手机上的状态条：上游通不通、模型在不在、用哪个模型。
pub async fn status(State(ctx): CtxState, headers: HeaderMap, uri: Uri) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let c = conf(&ctx);
    let mut out = json!({
        "ok": true,
        "upstream": c.upstream,
        "device": c.device,
        "device_name": c.device,
        "online": false,
        "last_seen": "",
        "last_seen_text": "",
        "model": c.model,
        "label": c.label,
        "nest_ok": false,
        "note": ""
    });
    if c.is_cherry() {
        out["device"] = json!("cherry");
        out["device_name"] = json!("Cherry 网关");
        let (reachable, ids, why) = cherry_models(&c).await;
        if !reachable {
            out["note"] = json!(why);
            return Json(out).into_response();
        }
        out["models_count"] = json!(ids.len());
        if ids.iter().any(|m| m == &c.model) {
            out["online"] = json!(true);
        } else {
            out["note"] = json!(format!(
                "Cherry 网关在线，但清单里没有模型 {}（config 的 ai.model 要写 /v1/models 里的 id）",
                c.model
            ));
        }
        return Json(out).into_response();
    }
    let (nest, device) = (c.nest.clone(), c.device.clone());
    match nest_overview(&nest).await {
        Ok(ov) => {
            out["nest_ok"] = json!(true);
            match find_device(&ov, &device) {
                Some(d) => {
                    let online = d.get("online").and_then(|v| v.as_bool()).unwrap_or(false);
                    let ls = d
                        .get("last_seen")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .to_string();
                    let name = d
                        .get("name")
                        .and_then(|v| v.as_str())
                        .unwrap_or(&device)
                        .to_string();
                    out["online"] = json!(online);
                    out["device_name"] = json!(name);
                    out["last_seen_text"] = json!(friendly_seen(&ls));
                    out["last_seen"] = json!(ls);
                    if !online {
                        out["note"] = json!(format!(
                            "{} 不在线（上次心跳 {}），要等它上线才能对话",
                            name,
                            friendly_seen(&ls)
                        ));
                    }
                }
                None => {
                    out["note"] = json!(format!(
                        "虫巢设备清单里没有 {}，检查 config 的 ai.device",
                        device
                    ));
                }
            }
        }
        Err(e) => {
            out["note"] = json!(e);
        }
    }
    Json(out).into_response()
}

/// POST /api/ai/chat  { messages: [{role, content}], web?: bool }
/// 成功：{ ok, content, reasoning, finish_reason, sources:[{title,url}], took_ms, usage }
/// 失败：{ ok:false, error, offline?, ... }（HTTP 一律 200，前端只看 ok）
pub async fn chat(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    body: Option<Json<Value>>,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    Json(run_chat(&ctx, body_obj(body)).await).into_response()
}

fn err_text(v: &Value, raw: &str) -> String {
    let pick = |s: &str| {
        let t = s.trim();
        if t.is_empty() {
            None
        } else {
            Some(t.to_string())
        }
    };
    let from_v = v
        .pointer("/error/message")
        .and_then(|x| x.as_str())
        .and_then(pick)
        .or_else(|| v.get("error").and_then(|x| x.as_str()).and_then(pick))
        .or_else(|| v.get("detail").and_then(|x| x.as_str()).and_then(pick))
        .or_else(|| v.get("error").map(|x| x.to_string()))
        .or_else(|| pick(raw));
    cut(from_v.unwrap_or_else(|| "（没有错误信息）".to_string()).as_str(), 320)
}

async fn run_chat(ctx: &Arc<Ctx>, b: Value) -> Value {
    let t0 = Instant::now();
    let c = conf(ctx);
    let (nest, device, model, label, max_tokens, temp) = (
        c.nest.clone(),
        c.device.clone(),
        c.model.clone(),
        c.label.clone(),
        c.max_tokens,
        c.temp,
    );
    let web = b.get("web").and_then(|v| v.as_bool()).unwrap_or(false);

    // 只收 user / assistant 两种；system 由服务端自己拼（上网资料要拼进去）。
    let mut msgs: Vec<(String, String)> = Vec::new();
    let raw = b
        .get("messages")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    for m in raw.iter().rev().take(16).collect::<Vec<_>>().into_iter().rev() {
        let role = m.get("role").and_then(|v| v.as_str()).unwrap_or("");
        if role != "user" && role != "assistant" {
            continue;
        }
        let content = m.get("content").and_then(|v| v.as_str()).unwrap_or("");
        let content = cut(content.trim(), 6000);
        if content.is_empty() {
            continue;
        }
        msgs.push((role.to_string(), content));
    }
    let last_user = msgs
        .iter()
        .rev()
        .find(|(r, _)| r == "user")
        .map(|(_, c)| c.clone())
        .unwrap_or_default();
    if last_user.is_empty() {
        return json!({ "ok": false, "error": "先写一句想问的话" });
    }
    // 只保留最后 12 条（避免把很久以前的上下文也塞给 35B）。
    if msgs.len() > 12 {
        msgs = msgs[msgs.len() - 12..].to_vec();
    }

    // nest 路线：设备不在线就快返，别让虫巢白等 300 秒。cherry 路线不走这里。
    let mut device_name = if c.is_cherry() {
        "Cherry 网关".to_string()
    } else {
        device.clone()
    };
    let mut device_online = false;
    if !c.is_cherry() {
        match nest_overview(&nest).await {
        Ok(ov) => match find_device(&ov, &device) {
            Some(d) => {
                device_online = d.get("online").and_then(|v| v.as_bool()).unwrap_or(false);
                device_name = d
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or(&device)
                    .to_string();
                if !device_online {
                    let ls = d.get("last_seen").and_then(|v| v.as_str()).unwrap_or("");
                    return json!({
                        "ok": false,
                        "offline": true,
                        "error": format!("{} 不在线（上次心跳 {}），等它上线再试", device_name, friendly_seen(ls)),
                        "device": device,
                        "device_name": device_name,
                        "last_seen": ls,
                    });
                }
            }
            None => {
                return json!({
                    "ok": false,
                    "offline": true,
                    "error": format!("虫巢设备清单里找不到 {}，检查 config 的 ai.device", device),
                    "device": device,
                });
            }
        },
        Err(e) => {
            return json!({
                "ok": false,
                "offline": true,
                "error": format!("连不上虫巢服务 {}：{}", nest, e),
                "device": device,
            });
        }
        }
    }

    // 上网：搜 + 抓正文，拼进 system。
    let mut sources: Vec<Value> = Vec::new();
    let mut sys = String::from(
        "你是口袋里的 AI 助手，用简体中文回答。先给结论，再给必要说明；回答简洁、具体，不要编造。不确定就直说。",
    );
    if web {
        let (srcs, note) = web_research(&last_user).await;
        sources = srcs
            .iter()
            .map(|s| json!({"title": s.title, "url": s.url}))
            .collect();
        if srcs.is_empty() {
            let why = note.unwrap_or_else(|| "没有搜到可用结果".to_string());
            sys.push_str(&format!(
                "\n\n这次启用了联网搜索，但{}。请基于你已有的知识回答，并在开头明确说「这次没搜到最新的网页资料」。",
                why
            ));
        } else {
            let mut ctx_txt = String::new();
            for (i, s) in srcs.iter().enumerate() {
                ctx_txt.push_str(&format!(
                    "\n[{}] {}\n链接：{}\n{}\n",
                    i + 1,
                    s.title,
                    s.url,
                    s.text
                ));
            }
            sys.push_str(
                "\n\n这次启用了联网搜索。下面是针对用户问题的搜索结果和网页摘录（可能不全或有错）。回答时优先依据这些资料，并在相应句子后用 [1][2] 标注来源编号；资料不足以回答时明确说资料里没有，再补充一般性知识并提醒这一点。\n\n【联网资料】",
            );
            sys.push_str(&ctx_txt);
        }
    }

    let mut final_msgs: Vec<Value> = vec![json!({
        "role": "system",
        "content": cut(&sys, 16000)
    })];
    for (role, content) in &msgs {
        final_msgs.push(json!({"role": role, "content": content}));
    }

    let payload = json!({
        "model": model,
        "messages": final_msgs,
        "max_tokens": max_tokens,
        "temperature": temp,
        "stream": false
    });
    let nest_url = format!("{}/llm/v1/chat/completions?device={}", nest, device);
    let r = if c.is_cherry() {
        if c.api_key.is_empty() {
            return json!({
                "ok": false,
                "error": "config 的 ai.api_key 没填（Cherry Studio → 设置 → API 网关的密钥）",
                "took_ms": t0.elapsed().as_millis() as u64,
            });
        }
        let url = format!("{}/chat/completions", c.base_url);
        nest_client()
            .post(&url)
            .bearer_auth(&c.api_key)
            .json(&payload)
            .send()
            .await
    } else {
        // 虫巢被重启 / 连接被重置（error sending request）是一过性的：隔 1 秒再发一次就过，
        // 别让用户对着「在问模型…」干等一分钟后才看到一句英文报错。
        let mut last = None;
        let mut got = None;
        for attempt in 0..2 {
            match nest_client().post(&nest_url).json(&payload).send().await {
                Ok(x) => {
                    got = Some(x);
                    break;
                }
                Err(e) => last = Some(e),
            }
            if attempt == 0 {
                tokio::time::sleep(Duration::from_millis(1000)).await;
            }
        }
        match got {
            Some(x) => Ok(x),
            None => Err(last.unwrap()),
        }
    };
    let mut took = t0.elapsed().as_millis() as u64;
    let resp = match r {
        Ok(x) => x,
        Err(e) => {
            return json!({
                "ok": false,
                "error": format!("调用 {} 没回包：{}", c.who(), e),
                "took_ms": took,
                "sources": sources,
            });
        }
    };
    let mut st = resp.status();
    let mut raw = resp.text().await.unwrap_or_default();
    let mut v: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
    // EVO 那边偶发「拉起任务进程失败：…访问被拒绝」：任务根本没跑起来，重发不会重复跑模型。
    // 只对这种一过性启动失败重试一次；「执行超时」不重试（模型可能已经在算）。
    if !c.is_cherry() && !st.is_success() && err_text(&v, &raw).contains("拉起任务进程失败") {
        tokio::time::sleep(Duration::from_millis(1200)).await;
        if let Ok(resp2) = nest_client().post(&nest_url).json(&payload).send().await {
            st = resp2.status();
            raw = resp2.text().await.unwrap_or_default();
            v = serde_json::from_str(&raw).unwrap_or(Value::Null);
            took = t0.elapsed().as_millis() as u64;
        }
    }
    if !st.is_success() {
        return json!({
            "ok": false,
            "error": format!("{} 没答上：{}", c.who(), err_text(&v, &raw)),
            "took_ms": took,
            "sources": sources,
        });
    }
    let msg = v
        .pointer("/choices/0/message")
        .cloned()
        .unwrap_or(Value::Null);
    let content = msg
        .get("content")
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let reasoning = msg
        .get("reasoning_content")
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let finish = v
        .pointer("/choices/0/finish_reason")
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_string();
    if content.is_empty() {
        let why = if finish == "length" {
            "模型把额度都花在思考上了，正文被截断（finish_reason=length）"
        } else {
            "模型只回了空内容"
        };
        return json!({
            "ok": false,
            "error": why,
            "reasoning": reasoning,
            "finish_reason": finish,
            "took_ms": took,
            "sources": sources,
        });
    }
    json!({
        "ok": true,
        "upstream": c.upstream,
        "content": content,
        "reasoning": reasoning,
        "finish_reason": finish,
        "sources": sources,
        "model": v.get("model").cloned().unwrap_or(json!(model)),
        "device": if c.is_cherry() { json!("cherry") } else { json!(device) },
        "device_name": device_name,
        "label": label,
        "took_ms": took,
        "usage": v.get("usage").cloned().unwrap_or(Value::Null),
    })
}

struct Source {
    title: String,
    url: String,
    text: String,
}

struct Hit {
    title: String,
    url: String,
    snippet: String,
}

async fn web_research(query: &str) -> (Vec<Source>, Option<String>) {
    let q = cut(query.trim(), 160);
    let enc = percent_encoding::utf8_percent_encode(&q, percent_encoding::NON_ALPHANUMERIC).to_string();
    let url = format!(
        "https://cn.bing.com/search?q={}&setlang=zh-hans&cc=cn",
        enc
    );
    let c = quick_client();
    let sr = c
        .get(&url)
        .header("User-Agent", UA)
        .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.6")
        .header("Accept", "text/html,application/xhtml+xml")
        .send()
        .await;
    let html = match sr {
        Ok(r) if r.status().is_success() => r.text().await.unwrap_or_default(),
        Ok(r) => {
            return (
                vec![],
                Some(format!("搜索页返回 HTTP {}", r.status().as_u16())),
            )
        }
        Err(e) => return (vec![], Some(format!("搜索页打不开（{}）", e))),
    };
    let hits = parse_bing(&html, 5);
    if hits.is_empty() {
        return (vec![], Some("搜索页里没解析出结果".to_string()));
    }
    let fetch_n = hits.len().min(3);
    let bodies = join_all(hits.iter().take(fetch_n).map(|h| fetch_page(c, &h.url))).await;
    let mut out = Vec::new();
    for (i, h) in hits.iter().enumerate() {
        let mut text = String::new();
        if i < fetch_n {
            if let Some(Some(t)) = bodies.get(i) {
                text = t.clone();
            }
        }
        if text.trim().is_empty() {
            text = h.snippet.clone();
        }
        out.push(Source {
            title: h.title.clone(),
            url: h.url.clone(),
            text: cut(&text, 2200),
        });
    }
    (out, None)
}

fn parse_bing(html: &str, max: usize) -> Vec<Hit> {
    static ITEM: OnceLock<Regex> = OnceLock::new();
    static H2: OnceLock<Regex> = OnceLock::new();
    static A: OnceLock<Regex> = OnceLock::new();
    static P: OnceLock<Regex> = OnceLock::new();
    let item = ITEM.get_or_init(|| {
        Regex::new(r#"(?is)<li[^>]*class="[^"]*\bb_algo\b[^"]*"[^>]*>"#).unwrap()
    });
    let h2 = H2.get_or_init(|| Regex::new(r"(?is)<h2[^>]*>(.*?)</h2>").unwrap());
    let a = A.get_or_init(|| Regex::new(r#"(?is)<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#).unwrap());
    let p = P.get_or_init(|| Regex::new(r"(?is)<p[^>]*>(.*?)</p>").unwrap());

    let starts: Vec<(usize, usize)> = item.find_iter(html).map(|m| (m.start(), m.end())).collect();
    let mut out: Vec<Hit> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for (i, (_, end)) in starts.iter().enumerate() {
        let stop = starts.get(i + 1).map(|x| x.0).unwrap_or(html.len());
        if *end >= stop {
            continue;
        }
        let chunk = &html[*end..stop];
        let Some(h2c) = h2.captures(chunk) else { continue };
        let h2s = h2c.get(1).map(|m| m.as_str()).unwrap_or("");
        let Some(ac) = a.captures(h2s) else { continue };
        let href = decode_entities(ac.get(1).map(|m| m.as_str()).unwrap_or(""));
        let title = clean_inline(ac.get(2).map(|m| m.as_str()).unwrap_or(""));
        if href.is_empty() || title.is_empty() {
            continue;
        }
        if !(href.starts_with("http://") || href.starts_with("https://")) {
            continue;
        }
        if href.contains("bing.com/ck/a")
            || href.contains("bing.com/search")
            || href.contains("cn.bing.com")
        {
            continue;
        }
        if !seen.insert(href.clone()) {
            continue;
        }
        let snippet = p
            .captures(chunk)
            .map(|c| clean_inline(c.get(1).map(|m| m.as_str()).unwrap_or("")))
            .unwrap_or_default();
        out.push(Hit {
            title,
            url: href,
            snippet,
        });
        if out.len() >= max {
            break;
        }
    }
    out
}

fn decode_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        let tail = &rest[i..];
        let mut consumed = 0usize;
        if let Some(e) = tail.find(';').filter(|e| *e <= 10) {
            let ent = &tail[1..e];
            let rep: Option<String> = match ent {
                "amp" => Some("&".to_string()),
                "lt" => Some("<".to_string()),
                "gt" => Some(">".to_string()),
                "quot" => Some("\"".to_string()),
                "apos" => Some("'".to_string()),
                "nbsp" | "ensp" | "emsp" | "thinsp" => Some(" ".to_string()),
                "mdash" => Some("—".to_string()),
                "ndash" => Some("–".to_string()),
                "hellip" => Some("…".to_string()),
                _ => {
                    let code = if let Some(h) = ent
                        .strip_prefix("#x")
                        .or_else(|| ent.strip_prefix("#X"))
                    {
                        u32::from_str_radix(h, 16).ok()
                    } else if let Some(d) = ent.strip_prefix('#') {
                        d.parse::<u32>().ok()
                    } else {
                        None
                    };
                    code.and_then(char::from_u32).map(|c| c.to_string())
                }
            };
            if let Some(rep) = rep {
                out.push_str(&rep);
                consumed = e + 1;
            }
        }
        if consumed > 0 {
            rest = &tail[consumed..];
        } else {
            out.push('&');
            rest = &tail[1..];
        }
    }
    out.push_str(rest);
    out
}

fn clean_inline(s: &str) -> String {
    static TAG: OnceLock<Regex> = OnceLock::new();
    let tag = TAG.get_or_init(|| Regex::new(r"(?is)<[^>]+>").unwrap());
    let no = tag.replace_all(s, " ");
    let t = decode_entities(&no);
    t.split_whitespace().collect::<Vec<_>>().join(" ")
}

async fn fetch_page(client: &reqwest::Client, url: &str) -> Option<String> {
    let r = client
        .get(url)
        .header("User-Agent", UA)
        .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.6")
        .header("Accept", "text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.5")
        .timeout(Duration::from_secs(10))
        .send()
        .await
        .ok()?;
    if !r.status().is_success() {
        return None;
    }
    let ct = r
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();
    if !(ct.is_empty() || ct.contains("text/html") || ct.contains("text/plain") || ct.contains("xhtml"))
    {
        return None;
    }
    let mut buf: Vec<u8> = Vec::new();
    let mut st = r.bytes_stream();
    while let Some(chunk) = st.next().await {
        let Ok(c) = chunk else { break };
        if buf.len() + c.len() > 800_000 {
            let take = 800_000 - buf.len();
            buf.extend_from_slice(&c[..take]);
            break;
        }
        buf.extend_from_slice(&c);
    }
    let html = String::from_utf8_lossy(&buf).to_string();
    let text = page_text(&html);
    if text.chars().count() < 40 {
        return None;
    }
    Some(text)
}

fn page_text(html: &str) -> String {
    static DROP: OnceLock<Regex> = OnceLock::new();
    static BRK: OnceLock<Regex> = OnceLock::new();
    static TAG: OnceLock<Regex> = OnceLock::new();
    let drop = DROP.get_or_init(|| {
        Regex::new(r"(?is)<script[^>]*>.*?</script>|<style[^>]*>.*?</style>|<noscript[^>]*>.*?</noscript>|<svg[^>]*>.*?</svg>|<!--.*?-->").unwrap()
    });
    let brk = BRK.get_or_init(|| {
        Regex::new(r"(?i)<br\s*/?>|</p>|</div>|</li>|</h[1-6]>|</tr>|</section>|</article>|</blockquote>|</pre>").unwrap()
    });
    let tag = TAG.get_or_init(|| Regex::new(r"(?is)<[^>]+>").unwrap());

    let cleaned = drop.replace_all(html, " ");
    let s = brk.replace_all(&cleaned, "\n");
    let s = tag.replace_all(&s, " ");
    let s = decode_entities(&s);
    let mut lines: Vec<String> = Vec::new();
    for line in s.lines() {
        let t = line.split_whitespace().collect::<Vec<_>>().join(" ");
        if t.chars().count() >= 2 {
            lines.push(t);
        }
    }
    lines.join("\n")
}
