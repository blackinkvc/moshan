// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：墨录的大模型层 —— 对齐 `_插件/molu/ai.py`。
// 不做：不碰 HTTP 路由、不碰数据文件（配置从 `molu::config` 读）。
//
// 两条通道：
//   本地 —— ollama 的 /api/chat。**必须 think=false**：Qwen3.5 默认思考，
//          num_predict 烧满还回空 content，看着像模型死了。
//   线上 —— 任何 OpenAI 兼容的 /v1/chat/completions（官方、DeepSeek、中转都算）。
//
// 这一版只做「能用纯文本做的事」：分类建议、反问、内容整理。
// 「认订单截图」要视觉模型，本地 4B 没有眼睛，接口留着但明确回 need=vision。

use crate::molu;
use crate::paths::Ctx;
use regex::Regex;
use serde_json::{json, Value};
use std::sync::OnceLock;
use std::time::Duration;

/// 送进去的正文上限：4B 上下文够，但太长的中文会明显变慢。
const MAX_IN: usize = 6000;

fn llm_cfg(ctx: &Ctx) -> Value {
    molu::config(ctx)["llm"].clone()
}

fn f_of(v: &Value, k: &str, def: f64) -> f64 {
    v.get(k).and_then(|x| x.as_f64()).unwrap_or(def)
}

fn s_of(v: &Value, k: &str) -> String {
    v.get(k).and_then(|x| x.as_str()).unwrap_or("").trim().to_string()
}

fn client(timeout: u64) -> reqwest::Client {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(timeout.max(1)))
        .build()
        .unwrap_or_else(|_| reqwest::Client::new())
}

pub async fn local_models(base: &str) -> Vec<String> {
    let url = format!("{}/api/tags", base.trim_end_matches('/'));
    let Ok(r) = client(4).get(&url).send().await else {
        return vec![];
    };
    let Ok(v) = r.json::<Value>().await else {
        return vec![];
    };
    v.get("models")
        .and_then(|m| m.as_array())
        .map(|a| a.iter().map(|m| s_of(m, "name")).filter(|s| !s.is_empty()).collect())
        .unwrap_or_default()
}

pub async fn status(ctx: &Ctx) -> Value {
    let c = llm_cfg(ctx);
    let mode = {
        let m = s_of(&c, "mode");
        if m.is_empty() { "off".to_string() } else { m }
    };
    let mut out = json!({"mode": mode, "ok": false, "models": [], "model": "", "base": "", "note": ""});
    if mode == "local" {
        let local = c.get("local").cloned().unwrap_or(json!({}));
        let base = s_of(&local, "base");
        let model = s_of(&local, "model");
        let models = local_models(&base).await;
        let mut note = String::new();
        if models.is_empty() {
            note = format!("本地 ollama 没应答（{}）", base);
        } else if !model.is_empty() && !models.contains(&model) {
            note = format!("配置的模型 {} 不在本地清单里，先 ollama pull", model);
        }
        out = json!({
            "mode": mode, "ok": !models.is_empty(), "models": models,
            "model": model, "base": base, "note": note
        });
        return out;
    }
    if mode == "online" {
        let online = c.get("online").cloned().unwrap_or(json!({}));
        let base = s_of(&online, "base").trim_end_matches('/').to_string();
        let model = s_of(&online, "model");
        let key = s_of(&online, "key");
        if key.is_empty() {
            out = json!({"mode": mode, "ok": false, "models": [], "model": model,
                         "base": base, "note": "没有填 API Key"});
            return out;
        }
        let url = format!("{}/models", base);
        let res = client(8)
            .get(&url)
            .header("Authorization", format!("Bearer {}", key))
            .send()
            .await;
        match res {
            Ok(r) => match r.json::<Value>().await {
                Ok(v) => {
                    let models: Vec<String> = v
                        .get("data")
                        .and_then(|d| d.as_array())
                        .map(|a| a.iter().map(|m| s_of(m, "id")).take(60).collect())
                        .unwrap_or_default();
                    out = json!({"mode": mode, "ok": true, "models": models,
                                 "model": model, "base": base, "note": ""});
                }
                Err(e) => {
                    out = json!({"mode": mode, "ok": false, "models": [], "model": model,
                                 "base": base, "note": format!("线上接口没应答：{}", cut(&e.to_string(), 80))});
                }
            },
            Err(e) => {
                out = json!({"mode": mode, "ok": false, "models": [], "model": model,
                             "base": base, "note": format!("线上接口没应答：{}", cut(&e.to_string(), 80))});
            }
        }
        return out;
    }
    json!({"mode": mode, "ok": false, "models": [], "model": "", "base": "",
           "note": "大模型已关（settings 里选 local 或 online）"})
}

fn cut(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

/// 一次对话。返回 (ok, text, err)，绝不 panic —— 调用方是 HTTP 层。
pub async fn chat(ctx: &Ctx, messages: &[Value], json_mode: bool) -> (bool, String, String) {
    let c = llm_cfg(ctx);
    let mode = s_of(&c, "mode");
    let temp = f_of(&c, "temperature", 0.2);
    let timeout = f_of(&c, "timeout", 120.0) as u64;
    if mode == "local" {
        let local = c.get("local").cloned().unwrap_or(json!({}));
        let base = s_of(&local, "base").trim_end_matches('/').to_string();
        let model = s_of(&local, "model");
        if base.is_empty() || model.is_empty() {
            return (false, String::new(), "本地模型没配（base / model）".into());
        }
        let mut payload = json!({
            "model": model,
            "messages": messages,
            "stream": false,
            "think": c.get("think").and_then(|v| v.as_bool()).unwrap_or(false),
            "options": {"temperature": temp}
        });
        if json_mode {
            payload["format"] = json!("json");
        }
        let url = format!("{}/api/chat", base);
        let res = client(timeout).post(&url).json(&payload).send().await;
        let body = match res {
            Ok(r) => {
                let status = r.status();
                let text = r.text().await.unwrap_or_default();
                if !status.is_success() {
                    return (
                        false,
                        String::new(),
                        format!("本地模型 HTTP {}：{}", status.as_u16(), cut(&text, 160)),
                    );
                }
                text
            }
            Err(e) => {
                return (false, String::new(), format!("本地模型连不上：{}", cut(&e.to_string(), 100)))
            }
        };
        let Ok(v) = serde_json::from_str::<Value>(&body) else {
            return (false, String::new(), "本地模型返回的不是 JSON".into());
        };
        let msg = v
            .get("message")
            .map(|m| s_of(m, "content"))
            .unwrap_or_default();
        if msg.trim().is_empty() {
            return (false, String::new(), "模型返回空内容（think 没关？）".into());
        }
        return (true, msg.trim().to_string(), String::new());
    }
    if mode == "online" {
        let o = c.get("online").cloned().unwrap_or(json!({}));
        let base = s_of(&o, "base").trim_end_matches('/').to_string();
        let key = s_of(&o, "key");
        let model = s_of(&o, "model");
        if base.is_empty() || key.is_empty() || model.is_empty() {
            return (false, String::new(), "线上模型没配全（base / key / model）".into());
        }
        let mut payload = json!({"model": model, "messages": messages, "temperature": temp});
        if json_mode {
            payload["response_format"] = json!({"type": "json_object"});
        }
        let url = format!("{}/chat/completions", base);
        let res = client(timeout)
            .post(&url)
            .header("Authorization", format!("Bearer {}", key))
            .json(&payload)
            .send()
            .await;
        let body = match res {
            Ok(r) => {
                let status = r.status();
                let text = r.text().await.unwrap_or_default();
                if !status.is_success() {
                    return (
                        false,
                        String::new(),
                        format!("线上接口 HTTP {}：{}", status.as_u16(), cut(&text, 160)),
                    );
                }
                text
            }
            Err(e) => return (false, String::new(), format!("线上接口连不上：{}", cut(&e.to_string(), 100))),
        };
        let Ok(v) = serde_json::from_str::<Value>(&body) else {
            return (false, String::new(), "线上返回的不是 JSON".into());
        };
        let msg = v
            .get("choices")
            .and_then(|c| c.as_array())
            .and_then(|a| a.first())
            .and_then(|c| c.get("message"))
            .map(|m| s_of(m, "content"))
            .unwrap_or_default();
        if msg.trim().is_empty() {
            return (false, String::new(), "线上返回空内容".into());
        }
        return (true, msg.trim().to_string(), String::new());
    }
    (false, String::new(), "大模型已关，先去设置里打开".into())
}

/// 模型爱在 JSON 外面裹一层 ```json 或几句废话，剥掉再解析。
fn json_of(text: &str) -> Value {
    static FENCE: OnceLock<Regex> = OnceLock::new();
    let fence = FENCE.get_or_init(|| Regex::new(r"(?m)^```(?:json)?|```$").unwrap());
    let t = fence.replace_all(text.trim(), "").trim().to_string();
    let t = match (t.find('{'), t.rfind('}')) {
        (Some(i), Some(j)) if j > i => t[i..=j].to_string(),
        _ => t,
    };
    serde_json::from_str::<Value>(&t).unwrap_or_else(|_| json!({}))
}

const SYS: &str = "你是一个中文个人知识助理，回答简短、具体，不解释自己在做什么。不确定就说不确定，不要编。";

fn sys_msg() -> Value {
    json!({"role": "system", "content": SYS})
}

/// AI 帮选分类 + 打标签。返回 {ok, cat, tags, reason}。
pub async fn suggest_category(ctx: &Ctx, title: &str, text: &str, cats: &[Value]) -> Value {
    let names = if cats.is_empty() {
        "随手记(inbox)".to_string()
    } else {
        cats.iter()
            .map(|c| format!("{}({})", c.get("name").and_then(|v| v.as_str()).unwrap_or(""), c.get("id").and_then(|v| v.as_str()).unwrap_or("")))
            .collect::<Vec<_>>()
            .join("、")
    };
    let prompt = format!(
        "标题：{}\n正文（截断）：{}\n\n可选分类：{}\n\n\
         挑一个最合适的分类，并给 1-3 个中文标签。只输出 JSON：\
         {{\"cat\":\"分类id\",\"tags\":[\"标签\"],\"reason\":\"十个字以内的理由\"}}",
        cut(title, 80),
        cut(text, 1500),
        names
    );
    let msgs = vec![sys_msg(), json!({"role": "user", "content": prompt})];
    let (ok, out, err) = chat(ctx, &msgs, true).await;
    if !ok {
        return json!({"ok": false, "err": err});
    }
    let d = json_of(&out);
    let ids: Vec<String> = cats.iter().map(|c| s_of(c, "id")).collect();
    let mut cat = s_of(&d, "cat");
    if !ids.contains(&cat) {
        cat = if ids.iter().any(|i| i == "inbox") {
            "inbox".to_string()
        } else {
            ids.first().cloned().unwrap_or_else(|| "inbox".to_string())
        };
    }
    let tags: Vec<String> = d
        .get("tags")
        .and_then(|t| t.as_array())
        .map(|a| a.iter().map(|x| cut(&x.as_str().unwrap_or("").to_string(), 12)).filter(|x| !x.is_empty()).take(3).collect())
        .unwrap_or_default();
    json!({
        "ok": true, "cat": cat, "tags": tags,
        "reason": cut(&s_of(&d, "reason"), 40),
        "raw": cut(&out, 300)
    })
}

/// 「AI 问我」：落笔之后反问几个具体问题，问题写进笔记里等人回答。
pub async fn ask_questions(ctx: &Ctx, title: &str, text: &str) -> Value {
    let prompt = format!(
        "我刚写了一条笔记，标题：{}\n内容：{}\n\n\
         提 3 个能让我把这件事想清楚的问题，每个不超过 20 字，\
         要针对内容里的具体空白，不要「你怎么看」这种空话。\
         只输出 JSON：{{\"q\":[\"问题1\",\"问题2\",\"问题3\"]}}",
        cut(title, 80),
        cut(text, 1500)
    );
    let msgs = vec![sys_msg(), json!({"role": "user", "content": prompt})];
    let (ok, out, err) = chat(ctx, &msgs, true).await;
    if !ok {
        return json!({"ok": false, "err": err});
    }
    let d = json_of(&out);
    let qs: Vec<String> = d
        .get("q")
        .and_then(|q| q.as_array())
        .map(|a| a.iter().map(|x| cut(&x.as_str().unwrap_or("").to_string(), 40)).filter(|x| !x.is_empty()).take(5).collect())
        .unwrap_or_default();
    json!({"ok": true, "questions": qs})
}

/// 内容整理：出一份摘要 + 结构大纲 + 清洗后的正文，由用户决定要不要替换。
pub async fn organize(ctx: &Ctx, title: &str, text: &str) -> Value {
    let prompt = format!(
        "整理下面这条笔记。要求：只保留原文的信息，不许补充新内容；\
         合并重复、理顺顺序、去掉口水话。\n标题：{}\n正文：\n{}\n\n\
         只输出 JSON：{{\"summary\":\"一句话摘要，40字内\",\
         \"outline\":[\"小标题\"],\"clean\":\"整理后的正文(markdown)\"}}",
        cut(title, 80),
        cut(text, MAX_IN)
    );
    let msgs = vec![sys_msg(), json!({"role": "user", "content": prompt})];
    let (ok, out, err) = chat(ctx, &msgs, true).await;
    if !ok {
        return json!({"ok": false, "err": err});
    }
    let d = json_of(&out);
    let outline: Vec<String> = d
        .get("outline")
        .and_then(|o| o.as_array())
        .map(|a| a.iter().map(|x| cut(&x.as_str().unwrap_or("").to_string(), 40)).take(12).collect())
        .unwrap_or_default();
    json!({
        "ok": true,
        "summary": cut(&s_of(&d, "summary"), 120),
        "outline": outline,
        "clean": s_of(&d, "clean"),
        "raw": cut(&out, 400)
    })
}

/// 认订单截图。本地 4B 没眼睛，这里诚实返回 need=vision。
///
/// 「图片 → 文字」这一步交给 macOS 自己（Vision 框架，原生端调用，本地跑、不联网、
/// 一张图零点几秒），拿到文字后再走 [`parse_receipt_text`] —— 4B 只处理纯文本。
/// 这个分工比让 4B 硬看图靠谱得多：它没眼睛，而系统级的 OCR 认中文账单几乎是满分的。
pub fn receipt(_images: &[String]) -> Value {
    json!({
        "ok": false, "need": "vision",
        "err": "先把图里的字认出来再送来：原生端用 macOS Vision 识别后调 \
                POST /molu/api/ai/receipt/text（{text}）。本地 4B 只处理文字，不看图。"
    })
}

// --------------------------------------------------------------------------- 截图 → 账单
//
// 两条 prompt 分工：
//   ① 抽字段（prompt_extract）—— 只看文字，把金额/商家/日期/明细抽出来，缺就留空。
//   ② 归账本（prompt_classify）—— 只看①的结果和自己的账本清单，挑一个账本、打标签。
//
// 拆成两条的理由：这两件事的失败方式完全不同。①错在「把原价当实付」「把订单号当金额」，
// ②错在「归错账本」。分开写规则才能各自立规矩，也方便线上模型分两步跑得更准。
// 本地 4B 默认走 one_shot（两条规则合进一次请求）：多一次推理就多七八秒，
// 而 4B 对「一次输出十个字段」这种结构化任务还算稳。要两步就在请求里带 two_step。

/// 账本的内置含义。用户自己建的账本没有提示，靠 `samples`（最近几笔的商家）让模型自己学。
fn ledger_hint(id: &str) -> &'static str {
    match id {
        "moqin" => "固定/家里的大开销（房租水电、大件、给家里）",
        "moxiang" => "自己的钱（收入、稿费、转账、个人用品）",
        "moshi" => "吃进嘴里的（三餐、咖啡、外卖、买菜）",
        "daily" => "日常琐碎（交通、话费、日用、剪发）",
        "pending" => "拿不准、先放着",
        _ => "",
    }
}

const SYS_FIN: &str =
    "你是记账助手。只输出一个 JSON 对象，不要解释、不要 markdown 代码块、不要多余文字。";

fn sys_fin() -> Value {
    json!({"role": "system", "content": SYS_FIN})
}

/// 第 ① 步的规则（不含 schema，方便和 ② 拼在一起）。
const RULES_EXTRACT: &str = "\
【第一步 · 抽字段】
你在读一张支付/购物截图被 macOS 识别出来的文字。文字可能有错字、乱序、重复，还夹着界面按钮和广告。
把「这一笔钱」抽出来：
- amount：实际支付或收到的那个总额（实付 / 实收款 / 合计 / 总计 / 应付 / 已支付 / 支付金额 / 到账）。
  不是原价、不是优惠减免、不是找零、不是余额、不是单价乘数量。
  去掉 ¥ ￥ 元 CNY 和千分位逗号，只留数字。
  货币符号常被 OCR 认成 · ? 、 这类怪符号，忽略它们，只看紧跟在后面的数字。
- dir：出现「收款 / 已到账 / 退款 / 收入 / 入账」才填 in，其余一律 out。
- vendor：商家或店名，最多 12 字，照抄原文；看不出来就留空字符串，不要编一个「某商家」。
- date：原文明确写了年月日才填 YYYY-MM-DD；写「今天」就填 today；「昨天」往前推一天；都没有留空。
- items：商品明细，最多 8 条，name 照抄原文，price 没有就写 null。
- note：把最能说明这笔钱的一行原文抄进来（支付方式、订单尾号之类），最多 30 字。
原文里没有的，一律留空。宁可空着，绝对不许猜。";

/// 第 ② 步的规则。`ledgers` 每项可带 `samples`（该账本最近几笔记过什么）。
fn rules_classify(ledgers: &[Value]) -> String {
    let mut lines = String::new();
    for l in ledgers {
        let id = s_of(l, "id");
        if id.is_empty() {
            continue;
        }
        let name = s_of(l, "name");
        let hint = ledger_hint(&id);
        let samples: Vec<String> = l
            .get("samples")
            .and_then(|v| v.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.as_str())
                    .map(|x| cut(x, 14))
                    .filter(|x| !x.trim().is_empty())
                    .take(6)
                    .collect()
            })
            .unwrap_or_default();
        let mut line = format!("- {} {}", id, name);
        if !hint.is_empty() {
            line.push_str(&format!(" —— {}", hint));
        }
        if !samples.is_empty() {
            line.push_str(&format!("；最近记过「{}」", samples.join("、")));
        }
        lines.push_str(&line);
        lines.push('\n');
    }
    format!(
        "【第二步 · 归账本】\n\
         把这笔账放进用户自己的某一个账本。只能从下面这些 id 里选，不许新造：\n{}\
         判断只看商家和明细，不看金额大小。拿不准就填 pending。\n\
         reason：十个字以内说依据（例：咖啡店消费）。\n\
         tags：1-2 个中文短词（例：咖啡、外卖）。",
        lines
    )
}

const SCHEMA_EXTRACT: &str = r#"{"amount":0,"dir":"out","vendor":"","date":"","items":[{"name":"","price":null}],"note":""}"#;
const SCHEMA_ONE_SHOT: &str = r#"{"amount":0,"dir":"out","vendor":"","date":"","items":[{"name":"","price":null}],"note":"","ledger":"pending","tags":[],"reason":""}"#;

/// 第 1 条 prompt：OCR 原文 → 账单字段。
pub fn prompt_extract(text: &str, today: &str) -> String {
    format!(
        "{}\n（today = {}）\n\n识别文字：\n\"\"\"\n{}\n\"\"\"\n\n只输出这个 JSON：{}",
        RULES_EXTRACT,
        today,
        cut(text, MAX_IN),
        SCHEMA_EXTRACT
    )
}

/// 第 2 条 prompt：已抽好的字段 → 账本 + 标签。
pub fn prompt_classify(item: &Value, ledgers: &[Value]) -> String {
    let amount = item.get("amount").and_then(|v| v.as_f64()).unwrap_or(0.0);
    let dir = if s_of(item, "dir") == "in" { "收入" } else { "支出" };
    let vendor = s_of(item, "vendor");
    let names: Vec<String> = item
        .get("items")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .map(|x| s_of(x, "name"))
                .filter(|x| !x.is_empty())
                .take(8)
                .collect()
        })
        .unwrap_or_default();
    let note = s_of(item, "note");
    let reason_hint = note.lines().next().unwrap_or("");
    format!(
        "{}\n\n这笔账：金额 {:.2}，方向 {}，商家「{}」，明细「{}」，备注「{}」。\n\n只输出这个 JSON：{{\"ledger\":\"pending\",\"tags\":[],\"reason\":\"\"}}",
        rules_classify(ledgers),
        amount,
        dir,
        vendor,
        names.join("、"),
        cut(reason_hint, 60)
    )
}

/// 本地 4B 的省时版：两条规则合成一次请求，一次吐出两段结果。
fn prompt_one_shot(text: &str, today: &str, ledgers: &[Value]) -> String {
    format!(
        "{}\n\n{}\n\n（today = {}）\n\n识别文字：\n\"\"\"\n{}\n\"\"\"\n\n\
         把两步的结果合进一个 JSON 输出：{}",
        RULES_EXTRACT,
        rules_classify(ledgers),
        today,
        cut(text, MAX_IN),
        SCHEMA_ONE_SHOT
    )
}

/// 从任意形状里抠出一个钱数：`38.5` / `"¥38.50"` / `"1,280.00"` / `"38元"` 都认。
fn money_of(v: Option<&Value>) -> f64 {
    static NUM: OnceLock<Regex> = OnceLock::new();
    let re = NUM.get_or_init(|| Regex::new(r"\d+(?:,\d{3})*(?:\.\d{1,2})?|\d+\.\d{1,2}").unwrap());
    let raw = match v {
        Some(Value::Number(n)) => return n.as_f64().unwrap_or(0.0).abs(),
        Some(Value::String(s)) => s.clone(),
        _ => return 0.0,
    };
    // 逗号千分位在匹配里，去掉再解析。
    re.find(&raw)
        .map(|m| m.as_str().replace(',', ""))
        .and_then(|s| s.parse::<f64>().ok())
        .map(|x| x.abs())
        .unwrap_or(0.0)
}

/// 文字兜底：模型没给金额（或给了 0）时，自己按「实付/合计」这类关键词捞一遍。
/// 只认带关键词的那一行 —— 没有关键词就宁可留 0 让人手填，也别猜成原价。
fn money_in_text(text: &str) -> f64 {
    static KEY: OnceLock<Regex> = OnceLock::new();
    let re = KEY.get_or_init(|| {
        Regex::new(
            r"(?:实付|实收|合计|总计|应付|支付金额|付款金额|订单金额|已支付)\D{0,8}(\d+(?:,\d{3})*(?:\.\d{1,2})?)",
        )
        .unwrap()
    });
    re.captures(text)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().replace(',', "").parse::<f64>().ok())
        .map(|x| x.abs())
        .unwrap_or(0.0)
}

fn date_ok(s: &str) -> bool {
    if s.len() != 10 {
        return false;
    }
    let b = s.as_bytes();
    if b[4] != b'-' || b[7] != b'-' {
        return false;
    }
    let (Ok(m), Ok(d)) = (s[5..7].parse::<u32>(), s[8..10].parse::<u32>()) else {
        return false;
    };
    (1..=12).contains(&m) && (1..=31).contains(&d)
}

/// 文字里的日期兜底：`2026-11-30` / `2026/11/30` / `2026年11月30日`。
fn date_in_text(text: &str) -> String {
    static D: OnceLock<Regex> = OnceLock::new();
    let re = D.get_or_init(|| {
        Regex::new(r"(20\d{2})[-/年](\d{1,2})[-/月](\d{1,2})").unwrap()
    });
    match re.captures(text) {
        Some(c) => {
            let s = format!(
                "{}-{:02}-{:02}",
                &c[1],
                c[2].parse::<u32>().unwrap_or(0),
                c[3].parse::<u32>().unwrap_or(0)
            );
            if date_ok(&s) { s } else { String::new() }
        }
        None => String::new(),
    }
}

/// OCR 文本 → 结构化账单。
///
/// 一次调用（默认）或两次调用（`two_step`）。**任何一步失败都如实回 ok=false**，
/// 不做「猜一个金额先存进去」这种事 —— 记账错一笔比没记更麻烦。
pub async fn parse_receipt_text(
    ctx: &Ctx,
    text: &str,
    ledgers: &[Value],
    two_step: bool,
) -> Value {
    let t0 = std::time::Instant::now();
    let today = molu::today();
    let ids: Vec<String> = ledgers.iter().map(|l| s_of(l, "id")).filter(|s| !s.is_empty()).collect();

    let mut raw = String::new();
    let mut d = json!({});

    if two_step {
        let msgs = vec![
            sys_fin(),
            json!({"role": "user", "content": prompt_extract(text, &today)}),
        ];
        let (ok, out, err) = chat(ctx, &msgs, true).await;
        if !ok {
            return json!({"ok": false, "err": err, "stage": "extract"});
        }
        raw = out.clone();
        d = json_of(&out);
        let part1 = json!({
            "amount": d.get("amount").cloned().unwrap_or(json!(0)),
            "dir": d.get("dir").cloned().unwrap_or(json!("out")),
            "vendor": d.get("vendor").cloned().unwrap_or(json!("")),
            "items": d.get("items").cloned().unwrap_or(json!([])),
            "note": d.get("note").cloned().unwrap_or(json!("")),
        });
        let msgs2 = vec![
            sys_fin(),
            json!({"role": "user", "content": prompt_classify(&part1, ledgers)}),
        ];
        let (ok2, out2, _err2) = chat(ctx, &msgs2, true).await;
        if ok2 {
            let d2 = json_of(&out2);
            for k in ["ledger", "tags", "reason"] {
                if let Some(v) = d2.get(k) {
                    obj_set(&mut d, k, v.clone());
                }
            }
            raw = format!("{}\n---\n{}", raw, out2);
        }
        // 第二步失败不算整体失败：账本先落 pending，人眼一眼就能改。
    } else {
        let msgs = vec![
            sys_fin(),
            json!({"role": "user", "content": prompt_one_shot(text, &today, ledgers)}),
        ];
        let (ok, out, err) = chat(ctx, &msgs, true).await;
        if !ok {
            return json!({"ok": false, "err": err, "stage": "one_shot"});
        }
        raw = out.clone();
        d = json_of(&out);
    }

    // ---- 后处理：模型说的数字和日期都要过一遍机器校验，别让 4B 的笔误落库 ----
    let mut amount = money_of(d.get("amount"));
    let mut src = "model";
    if amount <= 0.0 {
        amount = money_in_text(text);
        src = "text";
    }
    if amount <= 0.0 {
        return json!({
            "ok": false, "stage": "amount",
            "err": "没认出金额（截图里没有「实付/合计」这类字眼）。手填一下金额，或者换张更清楚的图。",
            "raw": cut(&raw, 400),
            "ms": t0.elapsed().as_millis() as u64
        });
    }

    let mut date = s_of(&d, "date");
    if !date_ok(&date) {
        let guess = date_in_text(text);
        date = if guess.is_empty() { today.clone() } else { guess };
    }

    let dir = if s_of(&d, "dir").eq_ignore_ascii_case("in") { "in" } else { "out" };

    let mut ledger = s_of(&d, "ledger");
    if !ids.contains(&ledger) {
        ledger = if ids.iter().any(|i| i == "pending") {
            "pending".to_string()
        } else {
            ids.first().cloned().unwrap_or_else(|| "pending".to_string())
        };
    }

    let tags: Vec<String> = d
        .get("tags")
        .and_then(|t| t.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_str())
                .map(|x| cut(x.trim(), 8))
                .filter(|x| !x.is_empty())
                .take(3)
                .collect()
        })
        .unwrap_or_default();

    let items: Vec<Value> = d
        .get("items")
        .and_then(|t| t.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| {
                    let name = cut(&s_of(x, "name"), 40);
                    if name.is_empty() {
                        return None;
                    }
                    Some(json!({"name": name, "price": money_of(x.get("price"))}))
                })
                .take(8)
                .collect()
        })
        .unwrap_or_default();

    let mut vendor = cut(&s_of(&d, "vendor"), 60);
    if vendor.is_empty() {
        // 商家没认出来就用第一条明细顶上 —— 列表里一行「（没写说明）」很难认。
        vendor = items
            .first()
            .map(|x| s_of(x, "name"))
            .unwrap_or_default();
    }
    if vendor.is_empty() {
        // 转账、红包这类没有店名的，备注里那行（人名 / 事由）就是最好的说明。
        vendor = cut(&s_of(&d, "note"), 16);
    }

    let ledger_name = ledgers
        .iter()
        .find(|l| s_of(l, "id") == ledger)
        .map(|l| s_of(l, "name"))
        .unwrap_or_default();

    json!({
        "ok": true,
        "item": {
            "amount": (amount * 100.0).round() / 100.0,
            "dir": dir,
            "vendor": vendor,
            "date": date,
            "ledger": ledger,
            "ledger_name": ledger_name,
            "tags": tags,
            "note": cut(&s_of(&d, "note"), 200),
            "items": items,
        },
        "reason": cut(&s_of(&d, "reason"), 40),
        "amount_from": src,
        "two_step": two_step,
        "raw": cut(&raw, 600),
        "ms": t0.elapsed().as_millis() as u64
    })
}

fn obj_set(v: &mut Value, k: &str, val: Value) {
    if let Some(o) = v.as_object_mut() {
        o.insert(k.to_string(), val);
    }
}

// --------------------------------------------------------------- 订单列表截图（淘宝/天猫）
//
// 两步，对齐用户给的两条 prompt：
//   ① 逐图抽块 `prompt_orders`：一张订单截图的 OCR 文字 → {image_index,page_ym,orders[],uncertain[]}
//   ② 多图整理 `prompt_ledger`：①的数组 → 账目 + 汇总 + 待核对
//
// **钱和算术不交给模型。** 日期补全、跨图去重、多件合并、金额口径这四条全部在 Rust 里
// 重算一遍（[`canon_rows`]），模型只贡献两样东西：分类名、item_summary 的措辞。
// 理由是实测出来的：9B 会把 113.76 算成 113.80、会把滚动重叠的两块当成两笔、
// 会在「先用后付」上把 ¥0 当实付。模型自报的 summary 只拿来对账，差额写进 review。
// 这样「每个数字都能回溯」才立得住。

const SYS_ORDERS: &str = "你是订单截图的信息抽取器。只输出一个 JSON 对象，不解释、不输出 Markdown、不加代码块。";

const RULES_ORDERS: &str = r#"【输入】
你在读一张淘宝/天猫「购物-全部订单」列表截图被 macOS 识别出来的文字。文字可能有错字、乱序、重复，
还夹着界面按钮、广告和浮层提示。请逐订单块抽取原始信息，不做任何推断、补全、去重或计算。

【页面结构】
- 顶部有年月筛选（如「2026年10月」「2026年11月」），这是该页所有订单的年月，必须单独记进 page_ym。
- 订单块一般含：店铺名、平台标识（天猫/企业店）、订单状态、商品标题、规格副标题、单价、数量「×N」、
  服务标签、日期「MM.DD」、「合计 / 实付款」金额。
- 文字可能被裁断：一张里 1~4 块，末尾可能只露出半块。

【逐字段】
1. page_ym：顶部年月原样记录，如「2026年11月」；没有就空字符串。
2. shop：店铺名，保留原文和省略号。
3. platform：只能填 天猫 / 企业店 / 其他 / 看不清。
4. order_status：状态原文，如「交易成功」「已签收,待确认收货」「卖家已发货」。
5. items：每个商品一项。title 原样（含「...」）；spec 规格副标题原样；unit_price 只取数字（元），
   没有填 null；qty 是「×N」里的数字，没有填 1。
6. tags：绿色服务标签原文数组（退货宝、7天价保、假一赔四、极速退款、商家安装……）。
7. date_md：订单日期原文，如「10.05」；有的块把日期放在金额那一行左侧。
8. amount_label：金额字样原文，只能是「合计」「实付款」「实付款 ¥0」这类截图原文。
9. amount：该订单实付/合计的数字（不带 ¥、不带千分位逗号），没有填 null。
10. payment_note：出现「先用后付」「确认收货后再付¥67」「实付款 ¥0」「可提前付款」时，把整句原文抄进来。
11. notices：粉色「买后必看 xxx」、已签收说明「您的快件已由【门口】收取」「[自提柜]已签收」、
    评价返现条等，原文抄成数组。
12. overlays：截图上的浮层/弹窗/按钮文字（「删除订单成功」toast、「反馈」「顶部」悬浮图标、
    底部「闲鱼转卖/加入购物车/再买一单/评价/延长收货/查看物流/确认收货」）。这些不是订单内容，单独列出。
13. truncated：标题、规格、店铺名带「...」或末尾被切掉就填 true。
14. partial_block：这块在图片边缘被裁断、信息不全就填 true。

【硬性禁止】
- 禁止把不同订单块合并，禁止跨图去重。
- **一个订单块里第二个商品不会重新出现店铺名，也没有自己的日期和「合计」**：
  遇到「没店铺行 / 没日期 / 没金额，只有标题和单价」的一段，那是上一单的第二件商品，
  必须并进同一个 orders 项的 items 数组，不要单独立一个订单块。
- 禁止按商品名脑补完整型号、品牌、规格。
- 禁止把「¥0」改成真实金额，禁止把「确认收货后再付¥67」折进 amount。
- 禁止四舍五入，禁止把截图里的小数位改写。
- 禁止把浮层文字、服务标签、买后必看内容拼进 title。
- 看不清的字段填 null（数组填空数组），并在 uncertain 里写「哪个字段 + 看不清的原因」，不要猜。"#;

const SCHEMA_ORDERS: &str = r#"{"image_index":"","page_ym":"","orders":[{"shop":"","platform":"","order_status":"","items":[{"title":"","spec":"","unit_price":null,"qty":1}],"tags":[],"date_md":"","amount_label":"","amount":null,"payment_note":"","notices":[],"overlays":[],"truncated":false,"partial_block":false}],"uncertain":[]}"#;

fn prompt_orders(text: &str, image_index: &str) -> String {
    let mut p = String::new();
    p.push_str(RULES_ORDERS);
    p.push_str("\n\n图片编号：");
    p.push_str(image_index);
    p.push_str("\n\n识别文字：\n\"\"\"\n");
    p.push_str(&cut(text, MAX_IN));
    p.push_str("\n\"\"\"\n\n只输出这个 JSON（字段一个都不能少，没有的填空字符串 / null / [] / false）：\n");
    p.push_str(SCHEMA_ORDERS);
    p
}

// ---- 整理器（第二条 prompt）。规则照抄用户的版本，只把输入位置留出来。 ----

const RULES_LEDGER_A: &str = r#"你是订单账本整理器。输入是若干张截图各自的识别 JSON 组成的数组。请把它清洗成一份可入账的规范记录，
并输出汇总与待核对清单。只输出 JSON，不输出解释、不输出 Markdown、不输出代码。

【输入】
"#;

const RULES_LEDGER_B: &str = r#"

【清洗规则，按顺序执行】
1. 日期补全：用该条所属识别结果里的 page_ym 的年份+月份，拼接 date_md，得到 YYYY-MM-DD。
   缺 page_ym 或缺 date_md 时，date 填 null，并进待核对清单。
2. 跨图去重（滚动重叠）：判定为同一笔的条件是 shop + 首个 item.title + date + amount + order_status 全部一致。
   命中只保留一条，并把被合并的 image_index 记入 source_images。不许静默删除：只要发生过合并，
   必须在 review 里追加一条「疑似重复已按 1 笔计，来源图 X / Y，若确为两笔需加回 ¥金额」。
3. 同一订单多件商品合并：items 长度 > 1 时合并成一条账目，item_summary 写「商品A ¥价 + 商品B ¥价」，
   amount 取订单级的「合计/实付款」，并把各件单价之和与 amount 校验；不一致进待核对。
4. 金额口径（最关键）：
   - amount = 订单应付总额，优先取 amount_label 为「合计」「实付款」的数字；不要拿 items 单价当订单金额。
   - 若 payment_note 含「先用后付」「实付款 ¥0」「确认收货后再付¥N」：amount 取「确认收货后再付」里的 N
     （或单价×数量），paid 填 0，pending 填 N，pay_method 填「先用后付」，并在 review 记一条「确认收货后扣款」。
   - 其余情况：paid = amount，pending = 0，pay_method 填「已支付」。
   - 交易成功与「已签收,待确认收货」都计入账本，用 status 字段区分，不要因为没确认收货就排除。
   - 全部金额保留两位小数语义，单位元；禁止四舍五入、禁止凑整。
5. 状态归一化：「交易成功」→ success；「已签收,待确认收货」→ signed_pending_confirm；
   「卖家已发货」→ shipped；其他原样保留并进待核对。
6. 标题与店铺：保留识别原文（含「...」），另存 title_raw；不要补全、不要改成商品全称。
   truncated 为 true 的条目标记 needs_review=true。
7. 浮层干扰：若某条来源图的 overlays 含「删除订单成功」，但该订单块本身仍完整显示金额与「交易成功」，
   照常入账，同时在 review 追加一条「截图带删除订单成功提示，若该单确已删除需整条剔除，影响金额 ¥X」。
   overlays 里的按钮、反馈、顶部图标一律不进账目。
8. 分类映射（按商品标题关键词，命中不到填「其他」并进待核对）：
   数码/电竞外设：电竞椅、键盘、鼠标、相机、Insta360、GO Ultra、ROG、插座/快充、公牛
   厨房小电与餐具：干果机、烘干箱、料理机、recolte、剪刀、菜刀、砧板、托盘、餐盒、一次性饭盒、张小泉、苏泊尔、炊大皇
   香氛/食品：散香器、香薰、蜂蜜、果汁蜜、柚子柠檬
   宠物用品：宠物碗、狗碗、防打翻、猫狗相关用品
   家居/日用：其余托盘、收纳、插排以外的小件
9. 汇总计算口径：total = Σ amount（含先用后付待付）；paid_total = Σ paid；pending_total = Σ pending；
   by_month / by_status / by_category 分别按 date 的 YYYY-MM、status、category 分组求和，
   by_category 同时给占比 = 该类金额 / total。分组合计必须等于 total，不等就把差额写进 review。

【输出结构】
{"ledger":[{"seq":1,"date":"YYYY-MM-DD","month":"YYYY-MM","shop":"","title_raw":"","item_summary":"","qty":1,
"amount":0.00,"paid":0.00,"pending":0.00,"status":"","pay_method":"","category":"","source_images":[],
"truncated":false,"needs_review":false,"note":""}],
"summary":{"order_count":0,"total":0.00,"paid_total":0.00,"pending_total":0.00,
"by_month":[{"month":"","count":0,"amount":0.00,"paid":0.00,"pending":0.00}],
"by_status":[{"status":"","count":0,"amount":0.00}],
"by_category":[{"category":"","amount":0.00,"share":0.0000}]},
"review":[{"type":"duplicate|deleted_toast|pay_later|amount_mismatch|truncated|uncertain_date|unclassified|other",
"seq_ref":null,"message":"","impact_amount":0.00}]}

【自检后再输出】ledger 条数 = summary.order_count；Σ amount = total；每个 by_* 分组金额加总 = total；
review 每条都要写清「若用户确认后，总额会怎么变」；不臆造截图里没有的字段。"#;

fn prompt_ledger(items_json: &str) -> String {
    let mut p = String::new();
    p.push_str(RULES_LEDGER_A);
    p.push_str(items_json);
    p.push_str(RULES_LEDGER_B);
    p
}

// ---- 小工具 ----

fn r2(v: f64) -> f64 {
    let x = (v * 100.0).round() / 100.0;
    if x == 0.0 { 0.0 } else { x }
}

fn cents(v: f64) -> i64 {
    (v * 100.0).round() as i64
}

fn arr_str(v: Option<&Value>, max: usize) -> Vec<String> {
    v.and_then(|x| x.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_str())
                .map(|s| cut(s.trim(), 60))
                .filter(|s| !s.is_empty())
                .take(max)
                .collect()
        })
        .unwrap_or_default()
}

fn s_list(v: &Value, k: &str, max: usize) -> Vec<String> {
    arr_str(v.get(k), max)
}

/// 字符串里出现过的年月：`2026年11月` / `2026-11` / `2026/11`。取第一个。
fn ym_in_text(text: &str) -> Option<String> {
    static YM: OnceLock<Regex> = OnceLock::new();
    let re = YM.get_or_init(|| Regex::new(r"(20\d{2})\s*[-/年.]\s*(\d{1,2})").unwrap());
    let c = re.captures(text)?;
    let m: u32 = c[2].parse().ok()?;
    if !(1..=12).contains(&m) {
        return None;
    }
    Some(format!("{}年{}月", &c[1], m))
}

/// `2026年11月` + `11.25` → `2026-11-25`。date_md 已经是完整日期就直接用。
fn ym_join(page_ym: &str, date_md: &str) -> Option<String> {
    static YM: OnceLock<Regex> = OnceLock::new();
    static MD: OnceLock<Regex> = OnceLock::new();
    static FULL: OnceLock<Regex> = OnceLock::new();
    let full = FULL.get_or_init(|| Regex::new(r"(20\d{2})\D{1,2}(\d{1,2})\D{1,2}(\d{1,2})").unwrap());
    if let Some(c) = full.captures(date_md) {
        let s = format!("{}-{:02}-{:02}", &c[1], c[2].parse::<u32>().ok()?, c[3].parse::<u32>().ok()?);
        return if date_ok(&s) { Some(s) } else { None };
    }
    let ym = YM.get_or_init(|| Regex::new(r"(20\d{2})\D{0,3}(\d{1,2})").unwrap());
    let c = ym.captures(page_ym)?;
    let year = c[1].to_string();
    let md = MD.get_or_init(|| Regex::new(r"(\d{1,2})\s*[.\-/月]\s*(\d{1,2})").unwrap());
    let d = md.captures(date_md)?;
    let s = format!(
        "{}-{:02}-{:02}",
        year,
        d[1].parse::<u32>().ok()?,
        d[2].parse::<u32>().ok()?
    );
    if date_ok(&s) { Some(s) } else { None }
}

/// 「确认收货后再付¥67.9」里的钱。
fn pay_later_amount(text: &str) -> f64 {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"(?:确认收货后再付|收货后再付|再付)\s*[¥￥]?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)").unwrap()
    });
    re.captures(text)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().replace(',', "").parse::<f64>().ok())
        .unwrap_or(0.0)
}

/// 这个数字在原文里有没有出现过（容忍 2,298.00 / 2298 / 76.9 三种写法）。
fn num_in_text(text: &str, v: f64) -> bool {
    if v <= 0.0 {
        return true;
    }
    // OCR 原文里的千分位和空格先抹掉，再比 —— 否则 ¥2,298.00 会被判成「找不到」。
    let hay: String = text.chars().filter(|c| *c != ',' && !c.is_whitespace()).collect();
    let mut s = format!("{:.2}", v);
    while s.ends_with('0') {
        s.pop();
    }
    if s.ends_with('.') {
        s.pop();
    }
    hay.contains(&s)
}

/// 去重用的标题键：只取第一行、去掉所有空白、小写。
/// 同一笔在两张图里，一张把规格并进标题、一张单列，第一行仍然相同。
fn title_key(s: &str) -> String {
    s.split('\n')
        .next()
        .unwrap_or("")
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect::<String>()
        .to_lowercase()
}

// ---- 分类 ----

const CAT_NAMES: [&str; 6] = [
    "数码/电竞外设",
    "厨房小电与餐具",
    "香氛/食品",
    "宠物用品",
    "家居/日用",
    "其他",
];

fn cat_of(text: &str) -> String {
    let t = text.to_lowercase();
    const TABLE: [(&str, &[&str]); 5] = [
        (
            "数码/电竞外设",
            &["电竞椅", "键盘", "鼠标", "相机", "insta360", "go ultra", "rog", "插座", "快充", "公牛", "充电头", "数据线"],
        ),
        (
            "厨房小电与餐具",
            &["干果机", "烘干箱", "料理机", "recolte", "剪刀", "菜刀", "砧板", "托盘", "餐盒", "一次性饭盒", "张小泉", "苏泊尔", "炊大皇", "锅", "水杯"],
        ),
        ("香氛/食品", &["散香器", "香薰", "蜂蜜", "果汁蜜", "柚子柠檬", "精油"]),
        ("宠物用品", &["宠物碗", "狗碗", "猫碗", "防打翻", "猫砂", "狗粮", "猫粮", "宠物"]),
        ("家居/日用", &["收纳", "纸巾", "垃圾袋", "毛巾", "衣架", "床品", "枕", "拖鞋", "插排"]),
    ];
    for (name, kws) in TABLE.iter() {
        if kws.iter().any(|k| t.contains(k)) {
            return name.to_string();
        }
    }
    "其他".to_string()
}

fn status_norm(s: &str) -> String {
    let t = s.replace(' ', "");
    if t.contains("交易成功") {
        "success".into()
    } else if t.contains("待确认收货") || (t.contains("已签收") && t.contains("确认")) {
        "signed_pending_confirm".into()
    } else if t.contains("卖家已发货") || t.contains("已发货") {
        "shipped".into()
    } else if t.is_empty() {
        "unknown".into()
    } else {
        s.trim().to_string()
    }
}

// ---- ① 抽块 ----

pub async fn extract_orders(ctx: &Ctx, text: &str, image_index: &str) -> Value {
    let t0 = std::time::Instant::now();
    let mut data = extract_once(ctx, text, image_index, false).await;
    // 小模型偶尔会吐一个空数组就收工（同一张图重跑又对了）。空结果重试一次 ——
    // 只有失败才多花这二十秒，比让用户对着一张正常的图看到「没抽到订单」强。
    if data.get("orders").and_then(|v| v.as_array()).map(|a| a.is_empty()).unwrap_or(true) {
        let again = extract_once(ctx, text, image_index, true).await;
        if again.get("orders").and_then(|v| v.as_array()).map(|a| !a.is_empty()).unwrap_or(false) {
            data = again;
        }
    }
    let n = data.get("orders").and_then(|v| v.as_array()).map(|a| a.len()).unwrap_or(0);
    json!({
        "ok": true, "data": data, "count": n,
        "ms": t0.elapsed().as_millis() as u64
    })
}

async fn extract_once(ctx: &Ctx, text: &str, image_index: &str, retry: bool) -> Value {
    let mut prompt = prompt_orders(text, image_index);
    if retry {
        prompt.push_str("\n\n上一轮没抽出任何订单块。这次请务必逐块抽全，orders 不能是空数组。");
    }
    let msgs = vec![
        json!({"role": "system", "content": SYS_ORDERS}),
        json!({"role": "user", "content": prompt}),
    ];
    let (ok, out, _err) = chat(ctx, &msgs, true).await;
    if !ok {
        return json!({"image_index": image_index, "page_ym": "", "orders": [], "uncertain": []});
    }
    let d = json_of(&out);
    orders_fix(&d, text, image_index)
}

/// 把模型吐出来的块修成固定形状，并做一次「数字必须在原文里出现」的追溯检查。
fn orders_fix(d: &Value, text: &str, image_index: &str) -> Value {
    let page_ym = {
        let p = s_of(d, "page_ym");
        if p.is_empty() { ym_in_text(text).unwrap_or_default() } else { p }
    };
    let mut uncertain: Vec<String> = arr_str(d.get("uncertain"), 20);
    let mut orders: Vec<Value> = vec![];

    for (i, o) in d
        .get("orders")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default()
        .iter()
        .take(12)
        .enumerate()
    {
        let mut items: Vec<Value> = vec![];
        for it in o
            .get("items")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default()
            .iter()
            .take(12)
        {
            let mut title = cut(&s_of(it, "title"), 120);
            let mut spec = cut(&s_of(it, "spec"), 120);
            // 模型常把规格副标题并进 title 的第二行。拆开，别让列表里挤成一坨，
            // 也让「跨图去重」能只比第一行。
            if spec.is_empty() {
                if let Some((a, b)) = title.split_once('\n').map(|(a, b)| (a.to_string(), b.to_string())) {
                    title = cut(a.trim(), 120);
                    spec = cut(b.trim(), 120);
                }
            }
            let title = title.replace('\n', " ");
            let spec = spec.replace('\n', " ");
            if title.is_empty() && spec.is_empty() {
                continue;
            }
            let mut up = money_of(it.get("unit_price"));
            if up <= 0.0 {
                up = 0.0;
            }
            let qty = it.get("qty").and_then(|q| q.as_i64()).unwrap_or(1).clamp(0, 999);
            items.push(json!({
                "title": title, "spec": spec,
                "unit_price": if up > 0.0 { json!(r2(up)) } else { Value::Null },
                "qty": if qty <= 0 { 1 } else { qty }
            }));
        }
        if items.is_empty() {
            continue;
        }
        let amount = money_of(o.get("amount"));
        let amount = if amount > 0.0 { json!(r2(amount)) } else { Value::Null };
        let pnote = s_of(o, "payment_note");
        if amount.is_null() {
            if pnote.contains("再付") || pnote.contains("先用后付") || pnote.contains("实付款") {
                // 这不是错误：先享后付的块本来就写着 ¥0，钱在「确认收货后再付」那句里。
                uncertain.push(format!(
                    "第 {} 块显示 ¥0，是先用后付；按「{}」里的金额入账",
                    i + 1,
                    cut(&pnote, 40)
                ));
            } else {
                uncertain.push(format!("第 {} 块的 amount 没认出来（原文里没有可用的合计/实付数字）", i + 1));
            }
        } else if let Some(a) = amount.as_f64() {
            if !num_in_text(text, a) {
                uncertain.push(format!("第 {} 块金额 ¥{} 在识别文字里找不到，可能是模型推的", i + 1, a));
            }
        }
        let platform = {
            let p = s_of(o, "platform");
            match p.as_str() {
                "天猫" | "企业店" => p,
                "其他" => p,
                _ => "看不清".to_string(),
            }
        };
        orders.push(json!({
            "shop": cut(&s_of(o, "shop"), 60),
            "platform": platform,
            "order_status": cut(&s_of(o, "order_status"), 40),
            "items": items,
            "tags": s_list(o, "tags", 12),
            "date_md": cut(&s_of(o, "date_md"), 16),
            "amount_label": cut(&s_of(o, "amount_label"), 24),
            "amount": amount,
            "payment_note": cut(&s_of(o, "payment_note"), 120),
            "notices": s_list(o, "notices", 8),
            "overlays": s_list(o, "overlays", 12),
            "truncated": o.get("truncated").and_then(|v| v.as_bool()).unwrap_or(false),
            "partial_block": o.get("partial_block").and_then(|v| v.as_bool()).unwrap_or(false),
        }));
    }
    if orders.is_empty() {
        uncertain.push("这一张没抽到完整订单块（可能整张都是半块或不是订单页）".into());
    }
    // 兜底：模型常把「同一订单的第二件商品」单列成一块 —— 那块没有店铺行、没有日期、
    // 没有合计，只有标题和单价。真正的订单块这两样必有一样，所以规则很硬：
    // 无日期 + 无金额 + 不是被裁断的半块 → 认定为上一单的续行，并回 items。
    let mut merged: Vec<Value> = vec![];
    let mut folded = 0;
    for o in orders {
        let no_date = s_of(&o, "date_md").is_empty();
        let no_amt = o.get("amount").map(|v| v.is_null()).unwrap_or(true);
        let partial = o.get("partial_block").and_then(|v| v.as_bool()).unwrap_or(false);
        if no_date && no_amt && !partial {
            if let Some(prev) = merged.last_mut() {
                let extra = o.get("items").and_then(|v| v.as_array()).cloned().unwrap_or_default();
                if !extra.is_empty() {
                    if let Some(items) = prev.get_mut("items").and_then(|v| v.as_array_mut()) {
                        for it in extra {
                            items.push(it);
                        }
                        folded += 1;
                        continue;
                    }
                }
            }
        }
        merged.push(o);
    }
    if folded > 0 {
        uncertain.push(format!("有 {} 段没有日期和金额，已按「同一订单的第二件商品」并回上一单", folded));
    }
    json!({
        "image_index": image_index,
        "page_ym": page_ym,
        "orders": merged,
        "uncertain": uncertain,
    })
}

// ---- ② 整理（Rust 重算 + 模型只给分类/措辞） ----

#[derive(Clone)]
struct LRow {
    seq: usize,
    date: String,
    shop: String,
    title: String,
    summary: String,
    qty: i64,
    amount: f64,
    paid: f64,
    pending: f64,
    status: String,
    pay: String,
    cat: String,
    imgs: Vec<String>,
    truncated: bool,
    needs_review: bool,
    note: String,
}

fn row_json(r: &LRow) -> Value {
    json!({
        "seq": r.seq,
        "date": if r.date.is_empty() { Value::Null } else { json!(r.date) },
        "month": if r.date.len() >= 7 { json!(&r.date[..7]) } else { Value::Null },
        "shop": r.shop,
        "title_raw": r.title,
        "item_summary": r.summary,
        "qty": r.qty,
        "amount": r2(r.amount),
        "paid": r2(r.paid),
        "pending": r2(r.pending),
        "status": r.status,
        "pay_method": r.pay,
        "category": r.cat,
        "source_images": r.imgs,
        "truncated": r.truncated,
        "needs_review": r.needs_review,
        "note": r.note,
    })
}

fn rv(kind: &str, seq: Option<usize>, msg: String, impact: f64) -> Value {
    json!({
        "type": kind,
        "seq_ref": seq,
        "message": msg,
        "impact_amount": r2(impact)
    })
}

/// 从①的结果机械地算出账目：日期补全、跨图去重、多件合并、金额口径。
fn canon_rows(items: &[Value], review: &mut Vec<Value>) -> Vec<LRow> {
    let mut rows: Vec<LRow> = vec![];
    for (pos, it) in items.iter().enumerate() {
        let img = {
            let s = s_of(it, "image_index");
            if s.is_empty() { format!("{}", pos + 1) } else { s }
        };
        // ①里没消掉的不确定，直接抬到整理层的待核对。
        for u in arr_str(it.get("uncertain"), 40) {
            review.push(rv("other", None, format!("图 {}：{}", img, u), 0.0));
        }
        let page_ym = s_of(it, "page_ym");
        for o in it
            .get("orders")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default()
        {
            let shop = cut(&s_of(&o, "shop"), 60);
            let its = o.get("items").and_then(|v| v.as_array()).cloned().unwrap_or_default();
            if its.is_empty() {
                continue;
            }
            let title = cut(&s_of(&its[0], "title"), 120);
            let date_md = s_of(&o, "date_md");
            let date = ym_join(&page_ym, &date_md).unwrap_or_default();

            // 金额口径
            let note = s_of(&o, "payment_note");
            let raw_amount = money_of(o.get("amount"));
            let later = pay_later_amount(&note);
            let sum_units: f64 = its
                .iter()
                .map(|x| money_of(x.get("unit_price")) * x.get("qty").and_then(|q| q.as_i64()).unwrap_or(1) as f64)
                .sum();
            let is_later = !note.trim().is_empty()
                && (note.contains("先用后付")
                    || note.contains("确认收货后再付")
                    || note.contains("可提前付款")
                    || (note.contains("实付款") && note.contains("0")));
            let (amount, paid, pending, pay) = if is_later {
                let n = if later > 0.0 {
                    later
                } else if raw_amount > 0.0 {
                    raw_amount
                } else if sum_units > 0.0 {
                    sum_units
                } else {
                    0.0
                };
                (n, 0.0, n, "先用后付".to_string())
            } else if raw_amount > 0.0 {
                (raw_amount, raw_amount, 0.0, "已支付".to_string())
            } else if sum_units > 0.0 {
                (sum_units, sum_units, 0.0, "已支付".to_string())
            } else {
                (0.0, 0.0, 0.0, "已支付".to_string())
            };

            // 多件合并的措辞
            let qty: i64 = its
                .iter()
                .map(|x| x.get("qty").and_then(|q| q.as_i64()).unwrap_or(1))
                .sum::<i64>()
                .max(1);
            let mut summary = if its.len() > 1 {
                its.iter()
                    .map(|x| {
                        let p = money_of(x.get("unit_price"));
                        let n = s_of(x, "title");
                        let n = if n.is_empty() { s_of(x, "spec") } else { n };
                        if p > 0.0 {
                            format!("{} ¥{:.2}", cut(&n, 24), p)
                        } else {
                            cut(&n, 24)
                        }
                    })
                    .collect::<Vec<_>>()
                    .join(" + ")
            } else {
                let t = title.clone();
                if qty > 1 {
                    format!("{} ×{}", t, qty)
                } else {
                    t.clone()
                }
            };
            summary = cut(&summary, 120);

            let truncated = o.get("truncated").and_then(|v| v.as_bool()).unwrap_or(false)
                || o.get("partial_block").and_then(|v| v.as_bool()).unwrap_or(false)
                || shop.contains("...")
                || title.contains("...");
            let status = status_norm(&s_of(&o, "order_status"));
            let cat = cat_of(&format!(
                "{} {} {}",
                title,
                its.iter().map(|x| s_of(x, "spec")).collect::<Vec<_>>().join(" "),
                summary
            ));

            // 跨图去重（滚动重叠）。标题只比第一行：模型有时把规格塞进第二行。
            let tkey = title_key(&title);
            let dup = rows.iter().position(|r| {
                r.shop == shop
                    && title_key(&r.title) == tkey
                    && r.date == date
                    && cents(r.amount) == cents(amount)
                    && r.status == status
            });
            if let Some(i) = dup {
                let already = rows[i].imgs.contains(&img);
                if !already {
                    rows[i].imgs.push(img.clone());
                }
                let from = rows[i].imgs.join(" / ");
                let seq = rows[i].seq;
                review.push(rv(
                    "duplicate",
                    Some(seq),
                    format!(
                        "疑似重复已按 1 笔计，来源图 {}，若确为两笔需加回 ¥{:.2}",
                        from, amount
                    ),
                    amount,
                ));
                continue;
            }

            // 多件单价之和 vs 订单金额
            if its.len() > 1 && sum_units > 0.0 && amount > 0.0 && (cents(sum_units) - cents(amount)).abs() > 0 {
                review.push(rv(
                    "amount_mismatch",
                    Some(rows.len() + 1),
                    format!(
                        "{}：各件单价合计 ¥{:.2} 与订单金额 ¥{:.2} 差 ¥{:.2}，已按订单金额入账（差额可能是运费/优惠）",
                        cut(&summary, 30),
                        sum_units,
                        amount,
                        sum_units - amount
                    ),
                    sum_units - amount,
                ));
            }
            if date.is_empty() {
                review.push(rv(
                    "uncertain_date",
                    Some(rows.len() + 1),
                    format!("{}：日期补不出来（缺 page_ym 或 date_md），暂不入月统计，确认后总额不变但月汇总会变", shop),
                    0.0,
                ));
            }
            if status == "unknown" || !["success", "signed_pending_confirm", "shipped"].contains(&status.as_str()) {
                review.push(rv(
                    "other",
                    Some(rows.len() + 1),
                    format!("{}：状态「{}」没见过的写法，按原文保留，核对时看一眼要不要计入", shop, s_of(&o, "order_status")),
                    0.0,
                ));
            }
            if cat == "其他" {
                review.push(rv(
                    "unclassified",
                    Some(rows.len() + 1),
                    format!("{}：分类没命中关键词，先归「其他」，改对分类只影响分类占比、不影响总额", cut(&title, 24)),
                    0.0,
                ));
            }
            if is_later {
                review.push(rv(
                    "pay_later",
                    Some(rows.len() + 1),
                    format!("{}：先用后付，已付 ¥0、待付 ¥{:.2}，确认收货后扣款；总额里算的是这笔待付", shop, pending),
                    pending,
                ));
            }
            // 「删除订单成功」浮层
            let ov = arr_str(o.get("overlays"), 12).join(" ");
            if ov.contains("删除订单成功") {
                review.push(rv(
                    "deleted_toast",
                    Some(rows.len() + 1),
                    format!("截图带「删除订单成功」提示，但该块金额与状态完整；若该单确已删除需整条剔除，影响金额 ¥{:.2}", amount),
                    amount,
                ));
            }

            rows.push(LRow {
                seq: rows.len() + 1,
                date,
                shop,
                title: title.clone(),
                summary,
                qty,
                amount,
                paid,
                pending,
                status,
                pay,
                cat,
                imgs: vec![img.clone()],
                truncated,
                needs_review: truncated,
                note: if note.trim().is_empty() { String::new() } else { cut(&note, 120) },
            });
        }
    }
    rows
}

/// 汇总全在 Rust 里算，保证三个 Σ 和各分组一定自洽。
fn sum_ledger(rows: &[LRow]) -> Value {
    let total = r2(rows.iter().map(|r| r.amount).sum::<f64>());
    let paid = r2(rows.iter().map(|r| r.paid).sum::<f64>());
    let pending = r2(rows.iter().map(|r| r.pending).sum::<f64>());

    let mut months: Vec<(String, i64, f64, f64, f64)> = vec![];
    for r in rows {
        let m = if r.date.len() >= 7 { r.date[..7].to_string() } else { String::new() };
        match months.iter_mut().find(|x| x.0 == m) {
            Some(x) => {
                x.1 += 1;
                x.2 += r.amount;
                x.3 += r.paid;
                x.4 += r.pending;
            }
            None => months.push((m, 1, r.amount, r.paid, r.pending)),
        }
    }
    months.sort_by(|a, b| a.0.cmp(&b.0));

    let mut stats: Vec<(String, i64, f64)> = vec![];
    for r in rows {
        match stats.iter_mut().find(|x| x.0 == r.status) {
            Some(x) => {
                x.1 += 1;
                x.2 += r.amount;
            }
            None => stats.push((r.status.clone(), 1, r.amount)),
        }
    }
    stats.sort_by(|a, b| b.2.partial_cmp(&a.2).unwrap_or(std::cmp::Ordering::Equal));

    let mut cats: Vec<(String, i64, f64)> = vec![];
    for r in rows {
        match cats.iter_mut().find(|x| x.0 == r.cat) {
            Some(x) => {
                x.1 += 1;
                x.2 += r.amount;
            }
            None => cats.push((r.cat.clone(), 1, r.amount)),
        }
    }
    cats.sort_by(|a, b| b.2.partial_cmp(&a.2).unwrap_or(std::cmp::Ordering::Equal));

    json!({
        "order_count": rows.len(),
        "total": total,
        "paid_total": paid,
        "pending_total": pending,
        "by_month": months.iter().map(|m| json!({
            "month": m.0, "count": m.1, "amount": r2(m.2), "paid": r2(m.3), "pending": r2(m.4)
        })).collect::<Vec<_>>(),
        "by_status": stats.iter().map(|s| json!({
            "status": s.0, "count": s.1, "amount": r2(s.2)
        })).collect::<Vec<_>>(),
        "by_category": cats.iter().map(|c| json!({
            "category": c.0, "count": c.1, "amount": r2(c.2),
            "share": if total > 0.0 { ((c.2 / total) * 10000.0).round() / 10000.0 } else { 0.0 }
        })).collect::<Vec<_>>(),
    })
}

/// 模型只借两样东西：分类名、item_summary 的措辞。对不上的行一律以 Rust 为准。
fn merge_model(rows: &mut [LRow], m: &Value, review: &mut Vec<Value>) -> usize {
    let mut used = 0;
    for mr in m.get("ledger").and_then(|v| v.as_array()).cloned().unwrap_or_default() {
        let seq = mr.get("seq").and_then(|v| v.as_i64()).unwrap_or(0) as usize;
        let shop = s_of(&mr, "shop");
        let pos = rows
            .iter()
            .position(|r| r.seq == seq && (shop.is_empty() || r.shop == shop))
            .or_else(|| rows.iter().position(|r| !shop.is_empty() && r.shop == shop));
        let Some(i) = pos else { continue };
        used += 1;
        let cat = s_of(&mr, "category");
        if CAT_NAMES.contains(&cat.as_str()) && cat != "其他" && rows[i].cat == "其他" {
            rows[i].cat = cat;
            rows[i].needs_review = false;
        }
        let sm = s_of(&mr, "item_summary");
        // 措辞只在机械整理为空时才采纳：模型爱写「¥2298.0」这种尾巴，
        // 而单件的 title 本身就是最干净的 summary。
        if rows[i].summary.is_empty() && !sm.is_empty() && sm.chars().count() <= 80 {
            rows[i].summary = sm;
        }
        let note = s_of(&mr, "note");
        // 「跨图去重」「合并」这类是模型自己的推理旁白，不该写进账的备注。
        let noisy = note.contains("去重") || note.contains("合并") || note.contains("来源图");
        if rows[i].note.is_empty() && !note.is_empty() && !noisy {
            rows[i].note = cut(&note, 120);
        }
    }
    let _ = review;
    used
}

pub async fn organize_orders(ctx: &Ctx, items: &[Value]) -> Value {
    let t0 = std::time::Instant::now();
    let mut review: Vec<Value> = vec![];
    let mut rows = canon_rows(items, &mut review);

    let payload = serde_json::to_string(items).unwrap_or_else(|_| "[]".to_string());
    let msgs = vec![
        sys_fin(),
        json!({"role": "user", "content": prompt_ledger(&cut(&payload, MAX_IN * 3))}),
    ];
    let (ok, out, err) = chat(ctx, &msgs, true).await;
    let mut used = 0;
    let mut model_total: Option<f64> = None;
    if ok {
        let m = json_of(&out);
        used = merge_model(&mut rows, &m, &mut review);
        model_total = m
            .get("summary")
            .and_then(|s| s.get("total"))
            .and_then(|v| v.as_f64());
    } else {
        review.push(rv(
            "other",
            None,
            format!("模型没应答（{}），账目已按规则机械整理，可照常入账", cut(&err, 60)),
            0.0,
        ));
    }
    if ok && used == 0 {
        review.push(rv(
            "other",
            None,
            "模型没给出可用账目，已按规则机械整理（分类可能更粗）".into(),
            0.0,
        ));
    }

    let summary = sum_ledger(&rows);
    let total = summary.get("total").and_then(|v| v.as_f64()).unwrap_or(0.0);
    if let Some(mt) = model_total {
        if (cents(mt) - cents(total)).abs() > 0 {
            review.push(rv(
                "amount_mismatch",
                None,
                format!(
                    "模型自报合计 ¥{:.2}，按明细重算 ¥{:.2}，已以重算为准（差 ¥{:.2}）",
                    mt,
                    total,
                    mt - total
                ),
                mt - total,
            ));
        }
    }

    let ledger: Vec<Value> = rows.iter().map(row_json).collect();
    json!({
        "ok": true,
        "ledger": ledger,
        "summary": summary,
        "review": review,
        "model_used": used,
        "ms": t0.elapsed().as_millis() as u64
    })
}
