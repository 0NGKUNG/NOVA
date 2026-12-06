use crate::chat::{
    get_chat_secrets_status, list_local_models, load_chat_threads, save_chat_threads,
    set_chat_secret, start_chat_turn, stop_chat_run, test_chat_provider, ChatSendRequest,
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
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e })),
        ),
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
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
    let settings = core.inner.lock().unwrap().settings.clone();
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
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
    let settings = core.inner.lock().unwrap().settings.clone();
    match list_local_models(req.base_url.as_deref(), &settings).await {
        Ok(models) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "models": models })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}
