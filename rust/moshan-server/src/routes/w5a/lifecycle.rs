// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：「本体启停」这张卡的两条口子 —— 读账（GET）与桌面壳补记（POST）。
// 不做：不做重启/守护（那是本体的活，这里只记账）；也不保留历史版本接口，
//       卡要的口径全在 `lifecycle::payload` 里一次给完。
//
// GET  /api/lifecycle?days=30
// POST /api/lifecycle  {"ev":"app_open"|"app_close"}
//
// 形状照 worklog：先鉴权（401/403），再校验体（422），最后干活。

use crate::lifecycle;
use crate::routes::common::{peek, q, CtxState};
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode, Uri};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::{json, Map, Value};

pub async fn state(State(ctx): CtxState, headers: HeaderMap, uri: Uri) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    let days = q(&uri, "days").parse::<i64>().unwrap_or(30).clamp(1, 3650);
    let c = ctx.clone();
    match tokio::task::spawn_blocking(move || lifecycle::payload(&c, days)).await {
        Ok(v) => Json(v).into_response(),
        Err(e) => crate::routes::common::http_err(500, &format!("internal error: {e}")),
    }
}

pub async fn note(
    State(ctx): CtxState,
    headers: HeaderMap,
    uri: Uri,
    body: axum::body::Bytes,
) -> Response {
    if let Some(r) = peek(&ctx, &headers, &uri) {
        return r;
    }
    // 用 `Bytes` 不用 `Json` 抽取器：抽取器在进函数体前就跑，
    // 「没带令牌 + 畸形体」会先拿到 400 而不是 401（Python 是先鉴权）。
    let b = match serde_json::from_slice::<Value>(&body) {
        Ok(v @ Value::Object(_)) => v,
        _ => {
            return (
                StatusCode::UNPROCESSABLE_ENTITY,
                Json(json!({"detail": [{
                    "type": "missing", "loc": ["body"],
                    "msg": "Field required", "input": null
                }]})),
            )
                .into_response()
        }
    };
    let ev = b.get("ev").and_then(|v| v.as_str()).unwrap_or("");
    if ev != "app_open" && ev != "app_close" {
        return (
            StatusCode::UNPROCESSABLE_ENTITY,
            Json(json!({"detail": [{
                "type": "literal_error", "loc": ["body", "ev"],
                "msg": "Input should be 'app_open' or 'app_close'",
                "input": ev
            }]})),
        )
            .into_response();
    }
    let mut extra = Map::new();
    if let Some(pid) = b.get("pid").and_then(|v| v.as_i64()) {
        extra.insert("pid".into(), json!(pid));
    }
    // 记账是同步小写，别丢在线程池里排队 —— 关闭那一刻进程随时会没。
    lifecycle::note_app(&ctx, ev, extra);
    Json(json!({"ok": true, "ev": ev})).into_response()
}
