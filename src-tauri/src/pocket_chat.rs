// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：口袋页「AI 对话」的离线存档 —— 口袋页在壳的 WebView 里每轮对话后把
//       `aiMsgs` 交给 Rust，落到 App 私有目录 `pocket/chat.json`；断网时随包的
//       `pocket-offline.html` 读出来看。浏览器里没有壳时，页面的「保存」改为下载 .md。
// 不做：不拉 /api/tasks、/api/rounds 之类中台数据，也不缓存整页 —— 范围只有
//       「口袋 · AI 对话」这一件事；口袋页本身仍由桌面机提供。
//
// 为什么数据从页面传进来而不是 Rust 去桌面机拉：口袋 AI 的对话只存在前端的
// `localStorage`（`pocket_ai_msgs`），服务端没有历史接口，页面才是唯一有数据的一方。
// 口袋页是远端来源（`http://<桌面机>:<端口>/`），默认拿不到自定义命令 —— 所以
// `build.rs` 声明了 app_manifest、`capabilities/pocket-remote.json` 只对 http 远端
// 放行下面三条命令（见该文件注释）。

use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};
use tauri::{AppHandle, Manager};

/// 存档最多保留的消息条数。口袋页只留最近 24 条，这里放宽到 200，
/// 让「服务端换了设备 / 页面清空」之后还能从壳里找回更早的部分。
const MAX_MESSAGES: usize = 200;
/// 单条正文 / 思考过程截断上限（按字符，不按字节）。
const MAX_TEXT: usize = 12000;

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn clip(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        return s.to_string();
    }
    let mut out: String = s.chars().take(max.saturating_sub(1)).collect();
    out.push('…');
    out
}

fn dir(app: &AppHandle) -> Result<PathBuf, String> {
    let d = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("拿不到 App 数据目录：{e}"))?
        .join("pocket");
    std::fs::create_dir_all(&d).map_err(|e| format!("建目录失败：{e}"))?;
    Ok(d)
}

/// 先写同目录临时文件再 rename：写到一半被杀不会留下半截 JSON 冒充完整存档。
fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, bytes).map_err(|e| format!("写入失败：{e}"))?;
    std::fs::rename(&tmp, path).map_err(|e| format!("替换失败：{e}"))
}

fn chat_path(app: &AppHandle) -> Result<PathBuf, String> {
    Ok(dir(app)?.join("chat.json"))
}

fn read_saved(app: &AppHandle) -> Value {
    let Ok(p) = chat_path(app) else {
        return json!({"messages": [], "at_ms": 0, "host": ""});
    };
    match std::fs::read_to_string(&p)
        .ok()
        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
    {
        Some(v) if v.is_object() => {
            let mut out = v;
            if !out.get("messages").map(|m| m.is_array()).unwrap_or(false) {
                out["messages"] = json!([]);
            }
            if !out.get("at_ms").map(|m| m.is_u64()).unwrap_or(false) {
                out["at_ms"] = json!(0);
            }
            out
        }
        _ => json!({"messages": [], "at_ms": 0, "host": ""}),
    }
}

/// 把页面传来的消息清洗成固定形状：只留 user / assistant；assistant 另留
/// reasoning / sources / finish_reason（离线页原样还原「思考过程」和来源）。
fn sanitize(messages: &[Value]) -> Vec<Value> {
    let mut clean: Vec<Value> = Vec::new();
    for m in messages {
        let role = m.get("role").and_then(|v| v.as_str()).unwrap_or("");
        if role != "user" && role != "assistant" {
            continue;
        }
        let content = m
            .get("content")
            .and_then(|v| v.as_str())
            .map(|s| clip(s, MAX_TEXT))
            .unwrap_or_default();
        let mut item = json!({"role": role, "content": content});
        if role == "assistant" {
            if let Some(r) = m.get("reasoning").and_then(|v| v.as_str()) {
                if !r.is_empty() {
                    item["reasoning"] = json!(clip(r, MAX_TEXT));
                }
            }
            if let Some(arr) = m.get("sources").and_then(|v| v.as_array()) {
                let src: Vec<Value> = arr
                    .iter()
                    .filter_map(|s| {
                        let url = s.get("url").and_then(|v| v.as_str()).unwrap_or("");
                        if url.is_empty() {
                            return None;
                        }
                        let title = s
                            .get("title")
                            .and_then(|v| v.as_str())
                            .filter(|t| !t.is_empty())
                            .unwrap_or(url);
                        Some(json!({"title": clip(title, 200), "url": clip(url, 1000)}))
                    })
                    .take(12)
                    .collect();
                if !src.is_empty() {
                    item["sources"] = json!(src);
                }
            }
            if let Some(f) = m.get("finish_reason").and_then(|v| v.as_str()) {
                if !f.is_empty() {
                    item["finish_reason"] = json!(f);
                }
            }
        }
        clean.push(item);
    }
    if clean.len() > MAX_MESSAGES {
        clean = clean[clean.len() - MAX_MESSAGES..].to_vec();
    }
    clean
}

// ------------------------------------------------------------------ Tauri 命令

/// 口袋页每次消息变化后调用（自动存档）。返回 `{ok, at_ms, count}`。
#[tauri::command]
pub fn pocket_chat_save(
    app: AppHandle,
    messages: Vec<Value>,
    host: Option<String>,
) -> Result<Value, String> {
    let clean = sanitize(&messages);
    let at = now_ms();
    let prev = read_saved(&app);
    let host_s = host
        .unwrap_or_default()
        .trim()
        .chars()
        .take(120)
        .collect::<String>();
    let host_final = if host_s.is_empty() {
        prev.get("host")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string()
    } else {
        host_s
    };
    let doc = json!({"messages": clean, "at_ms": at, "host": host_final});
    let raw = serde_json::to_vec(&doc).map_err(|e| format!("编码失败：{e}"))?;
    write_atomic(&chat_path(&app)?, &raw)?;
    Ok(json!({"ok": true, "at_ms": at, "count": clean.len()}))
}

/// 离线页 / 口袋页（本地存储为空时）读取整份存档。
#[tauri::command]
pub fn pocket_chat_get(app: AppHandle) -> Value {
    read_saved(&app)
}

/// 连接页 / 离线页只关心「存过没有、什么时候、多少条」。
#[tauri::command]
pub fn pocket_chat_meta(app: AppHandle) -> Value {
    let v = read_saved(&app);
    let count = v
        .get("messages")
        .and_then(|m| m.as_array())
        .map(|a| a.len())
        .unwrap_or(0);
    json!({
        "at_ms": v.get("at_ms").cloned().unwrap_or(json!(0)),
        "count": count,
        "host": v.get("host").cloned().unwrap_or(json!("")),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_keeps_only_user_and_assistant_and_fields() {
        let raw = vec![
            json!({"role": "system", "content": "dropped"}),
            json!({"role": "user", "content": "问一句"}),
            json!({"role": "assistant", "content": "答一句", "reasoning": "想一下",
                   "sources": [{"title": "来源", "url": "http://example.com/a"}],
                   "finish_reason": "stop"}),
            json!({"role": "assistant", "content": "坏来源", "sources": [{"title": "无链接"}]}),
        ];
        let out = sanitize(&raw);
        assert_eq!(out.len(), 3);
        assert_eq!(out[0]["role"], "user");
        assert_eq!(out[1]["reasoning"], "想一下");
        assert_eq!(out[1]["sources"][0]["url"], "http://example.com/a");
        assert_eq!(out[1]["finish_reason"], "stop");
        assert!(out[2].get("sources").is_none());
    }

    #[test]
    fn sanitize_caps_length_and_count() {
        let long = "字".repeat(MAX_TEXT + 50);
        let one = sanitize(&[json!({"role": "user", "content": long})]);
        assert_eq!(one[0]["content"].as_str().unwrap().chars().count(), MAX_TEXT);

        let many: Vec<Value> = (0..MAX_MESSAGES + 10)
            .map(|i| json!({"role": "user", "content": format!("m{i}")}))
            .collect();
        let out = sanitize(&many);
        assert_eq!(out.len(), MAX_MESSAGES);
        assert_eq!(out[0]["content"], "m10");
    }

    /// 远端能力模式必须覆盖手机实际会访问的口袋页地址（host 任意、端口任意）。
    /// 记一笔坑：「http://*」只匹配默认端口，带端口的 8322 必须靠「http://*:*」。
    #[test]
    fn capability_remote_urls_cover_pocket_page() {
        let samples = [
            "http://192.168.0.115:8322/",
            "http://100.117.132.25:8322/?k=tok",
            "http://127.0.0.1:8323/",
        ];
        let any: Vec<tauri::utils::acl::RemoteUrlPattern> = ["http://*", "http://*:*"]
            .iter()
            .filter_map(|p| p.parse::<tauri::utils::acl::RemoteUrlPattern>().ok())
            .collect();
        for s in samples {
            let u: tauri::Url = s.parse().unwrap();
            assert!(
                any.iter().any(|p| p.test(&u)),
                "capabilities/pocket-remote.json 的 remote.urls 没覆盖 {s}"
            );
        }
    }
}
