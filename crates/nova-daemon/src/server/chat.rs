use super::http::err_response;
use crate::chat::{
    add_gemini_pool_key, delete_gemini_pool_key, get_chat_secrets_status,
    get_gemini_pool_status_json, list_local_models, load_chat_threads, load_voice_runtime_config,
    move_gemini_pool_key, reset_all_gemini_cooldowns, reset_gemini_usage, save_chat_threads,
    save_voice_runtime_config, set_chat_secret, start_chat_turn, stop_chat_run, test_chat_provider,
    test_gemini_pool_key, update_gemini_pool_key, ChatSendRequest, VoiceRuntimeConfig,
};
use crate::models::ChatThread;
use crate::state::AppCore;
use axum::extract::State;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SaveChatThreadsReq {
    threads: Vec<ChatThread>,
}

pub(super) async fn api_get_chat_threads() -> Json<Value> {
    Json(json!({ "ok": true, "threads": load_chat_threads() }))
}

pub(super) async fn api_save_chat_threads(
    Json(req): Json<SaveChatThreadsReq>,
) -> impl IntoResponse {
    match save_chat_threads(&req.threads) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::INTERNAL_SERVER_ERROR, e),
    }
}

pub(super) async fn api_chat_send(
    State(core): State<AppCore>,
    Json(req): Json<ChatSendRequest>,
) -> impl IntoResponse {
    match start_chat_turn(core, req) {
        Ok(started) => (
            StatusCode::OK,
            Json(serde_json::to_value(started).unwrap_or_else(|_| json!({ "ok": true }))),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ChatStopReq {
    run_id: String,
}

pub(super) async fn api_chat_stop(Json(req): Json<ChatStopReq>) -> Json<Value> {
    let stopped = stop_chat_run(&req.run_id);
    Json(json!({ "ok": true, "stopped": stopped }))
}

pub(super) async fn api_chat_secrets_status() -> Json<Value> {
    Json(json!({ "ok": true, "status": get_chat_secrets_status() }))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ChatSecretSetReq {
    provider: String,
    #[serde(default)]
    api_key: String,
}

pub(super) async fn api_chat_set_secret(Json(req): Json<ChatSecretSetReq>) -> impl IntoResponse {
    match set_chat_secret(&req.provider, &req.api_key) {
        Ok(status) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "status": status })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ChatTestReq {
    provider: String,
    #[serde(default)]
    model: Option<String>,
    #[serde(default)]
    base_url: Option<String>,
}

pub(super) async fn api_chat_test(
    State(core): State<AppCore>,
    Json(req): Json<ChatTestReq>,
) -> impl IntoResponse {
    let settings = crate::lock_unpoisoned(&core.inner).settings.clone();
    match test_chat_provider(
        &req.provider,
        req.model.as_deref(),
        req.base_url.as_deref(),
        &settings,
    )
    .await
    {
        Ok((latency_ms, message)) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "latencyMs": latency_ms, "message": message })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ChatLocalModelsReq {
    #[serde(default)]
    base_url: Option<String>,
}

pub(super) async fn api_chat_local_models(
    State(core): State<AppCore>,
    Json(req): Json<ChatLocalModelsReq>,
) -> impl IntoResponse {
    let settings = crate::lock_unpoisoned(&core.inner).settings.clone();
    match list_local_models(req.base_url.as_deref(), &settings).await {
        Ok(models) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "models": models })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_get_gemini_pool() -> impl IntoResponse {
    (StatusCode::OK, Json(get_gemini_pool_status_json()))
}

pub(super) async fn api_mutate_gemini_pool(Json(body): Json<Value>) -> impl IntoResponse {
    let action = body
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    let res = match action.as_str() {
        "add" => {
            let label = body.get("label").and_then(Value::as_str).unwrap_or("");
            let tier = body.get("tier").and_then(Value::as_str).unwrap_or("free");
            let key = body.get("key").and_then(Value::as_str).unwrap_or("");
            add_gemini_pool_key(label, tier, key)
        }
        "update" => {
            let id = body.get("id").and_then(Value::as_str).unwrap_or("");
            let label = body.get("label").and_then(Value::as_str);
            let tier = body.get("tier").and_then(Value::as_str);
            let enabled = body.get("enabled").and_then(Value::as_bool);
            update_gemini_pool_key(id, label, tier, enabled)
        }
        "delete" => {
            let id = body.get("id").and_then(Value::as_str).unwrap_or("");
            delete_gemini_pool_key(id)
        }
        "move" => {
            let id = body.get("id").and_then(Value::as_str).unwrap_or("");
            let delta = body.get("delta").and_then(Value::as_i64).unwrap_or(0) as i32;
            move_gemini_pool_key(id, delta)
        }
        "reset_cooldowns" => {
            reset_all_gemini_cooldowns();
            Ok(get_gemini_pool_status_json())
        }
        "reset_usage" => {
            let id = body
                .get("id")
                .and_then(Value::as_str)
                .filter(|s| !s.trim().is_empty());
            Ok(reset_gemini_usage(id))
        }
        "test" => {
            let id = body.get("id").and_then(Value::as_str).unwrap_or("");
            test_gemini_pool_key(id).await
        }
        other => Err(format!("Unsupported gemini pool action '{other}'.")),
    };
    match res {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_get_voice_config() -> impl IntoResponse {
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "config": load_voice_runtime_config() })),
    )
}

pub(super) async fn api_save_voice_config(
    Json(body): Json<VoiceRuntimeConfig>,
) -> impl IntoResponse {
    match save_voice_runtime_config(&body) {
        Ok(cfg) => (StatusCode::OK, Json(json!({ "ok": true, "config": cfg }))),
        Err(e) => err_response(StatusCode::INTERNAL_SERVER_ERROR, e),
    }
}
