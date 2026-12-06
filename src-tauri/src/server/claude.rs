use super::codex::{CodexAdminQuery, CodexCustomizationReq};
use crate::state::AppCore;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;

pub(super) fn active_claude_config_dir(core: &AppCore) -> Option<std::path::PathBuf> {
    let settings = core.inner.lock().unwrap().settings.clone();
    crate::agents::claude_cli::resolve_active_claude_config_dir(&settings)
}

pub(super) async fn api_claude_admin(
    State(core): State<AppCore>,
    Query(q): Query<CodexAdminQuery>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    match tokio::task::spawn_blocking(move || {
        crate::claude_admin::inspect_with_workspace(
            config_dir.as_deref(),
            q.workspace_path.as_deref(),
        )
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r)
    {
        Ok(v) => (StatusCode::OK, Json(json!({ "ok": true, "overview": v }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_claude_customization_read(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    match tokio::task::spawn_blocking(move || {
        crate::claude_admin::read_customization(
            config_dir.as_deref(),
            req.workspace_path.as_deref(),
            &req.kind,
            &req.scope,
            req.name.as_deref(),
        )
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r)
    {
        Ok(content) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "content": content })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_claude_customization_write(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::write_customization(
            config_dir.as_deref(),
            req.workspace_path.as_deref(),
            &req.kind,
            &req.scope,
            req.name.as_deref(),
            req.content.as_deref().unwrap_or(""),
        )
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_claude_customization_delete(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::delete_customization(
            config_dir.as_deref(),
            req.workspace_path.as_deref(),
            &req.kind,
            &req.scope,
            req.name.as_deref(),
        )
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_claude_permissions(
    State(core): State<AppCore>,
    Json(req): Json<crate::claude_admin::ClaudePermissions>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::save_permissions(config_dir.as_deref(), req)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ClaudeMcpReq {
    action: String,
    server: Option<crate::claude_admin::ClaudeMcpServer>,
}

pub(super) async fn api_claude_mcp(
    State(core): State<AppCore>,
    Json(req): Json<ClaudeMcpReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::manage_mcp(config_dir.as_deref(), &req.action, req.server)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ClaudePluginReq {
    name: String,
    enabled: bool,
}

pub(super) async fn api_claude_plugin(
    State(core): State<AppCore>,
    Json(req): Json<ClaudePluginReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::toggle_plugin(config_dir.as_deref(), &req.name, req.enabled)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ClaudeStorageDeleteReq {
    session_id: String,
}

pub(super) async fn api_claude_storage_delete(
    State(core): State<AppCore>,
    Json(req): Json<ClaudeStorageDeleteReq>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::claude_admin::remove_storage_session(config_dir.as_deref(), &req.session_id)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ClaudeHooksReq {
    install: bool,
}

pub(super) async fn api_claude_hooks(
    State(core): State<AppCore>,
    Json(req): Json<ClaudeHooksReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let config_dir = crate::agents::claude_cli::resolve_active_claude_config_dir(&settings);
    match crate::claude_admin::set_hooks(req.install, config_dir.as_deref()) {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok":false,"error":e}))),
    }
}

pub(super) async fn api_claude_hooks_preview(
    State(core): State<AppCore>,
    Json(req): Json<ClaudeHooksReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let config_dir = crate::agents::claude_cli::resolve_active_claude_config_dir(&settings);
    match crate::claude_admin::preview_hooks(req.install, config_dir.as_deref()) {
        Ok(diff) => (StatusCode::OK, Json(json!({"ok":true,"diff":diff}))),
        Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok":false,"error":e}))),
    }
}
