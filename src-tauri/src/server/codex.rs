use crate::state::AppCore;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;

pub(super) async fn api_codex_hooks(State(core): State<AppCore>) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let home = crate::agents::codex_cli::resolve_active_codex_home(&settings);
    match crate::codex_hooks::inspect(home.as_deref()) {
        Ok(status) => (StatusCode::OK, Json(json!({"ok": true, "status": status}))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexHooksReq {
    enabled: bool,
}

pub(super) async fn api_set_codex_hooks(
    State(core): State<AppCore>,
    Json(req): Json<CodexHooksReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let home = crate::agents::codex_cli::resolve_active_codex_home(&settings);
    match crate::codex_hooks::set_installed(home.as_deref(), req.enabled) {
        Ok(status) => (StatusCode::OK, Json(json!({"ok": true, "status": status}))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

pub(super) fn active_codex_home(core: &AppCore) -> Option<std::path::PathBuf> {
    let settings = core.inner.lock().unwrap().settings.clone();
    crate::agents::codex_cli::resolve_active_codex_home(&settings)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexAdminQuery {
    pub(super) workspace_path: Option<String>,
}

pub(super) async fn api_codex_admin_overview(
    State(core): State<AppCore>,
    Query(q): Query<CodexAdminQuery>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    match tokio::task::spawn_blocking(move || {
        crate::codex_admin::inspect(home.as_deref(), q.workspace_path.as_deref())
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r)
    {
        Ok(overview) => (
            StatusCode::OK,
            Json(json!({"ok": true, "overview": overview})),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexCustomizationReq {
    pub(super) workspace_path: Option<String>,
    pub(super) kind: String,
    pub(super) scope: String,
    pub(super) name: Option<String>,
    pub(super) content: Option<String>,
}

pub(super) async fn api_codex_customization_read(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    match tokio::task::spawn_blocking(move || {
        crate::codex_admin::read_customization(
            home.as_deref(),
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
            Json(json!({"ok": true, "content": content})),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

pub(super) async fn api_codex_customization_write(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::write_customization(
            home.as_deref(),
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
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

pub(super) async fn api_codex_customization_delete(
    State(core): State<AppCore>,
    Json(req): Json<CodexCustomizationReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::delete_customization(
            home.as_deref(),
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
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

pub(super) async fn api_codex_permissions(
    State(core): State<AppCore>,
    Json(req): Json<crate::codex_admin::CodexPermissions>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::save_permissions(home.as_deref(), req)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexMcpReq {
    action: String,
    server: Option<crate::codex_admin::CodexMcpServer>,
}

pub(super) async fn api_codex_mcp(
    State(core): State<AppCore>,
    Json(req): Json<CodexMcpReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::manage_mcp(home.as_deref(), &req.action, req.server)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexPluginReq {
    name: String,
    enabled: bool,
}

pub(super) async fn api_codex_plugin(
    State(core): State<AppCore>,
    Json(req): Json<CodexPluginReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::toggle_plugin(home.as_deref(), &req.name, req.enabled)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CodexStorageDeleteReq {
    session_id: String,
}

pub(super) async fn api_codex_storage_delete(
    State(core): State<AppCore>,
    Json(req): Json<CodexStorageDeleteReq>,
) -> impl IntoResponse {
    let home = active_codex_home(&core);
    let result = tokio::task::spawn_blocking(move || {
        crate::codex_admin::remove_storage_session(home.as_deref(), &req.session_id)
    })
    .await
    .map_err(|e| e.to_string())
    .and_then(|r| r);
    match result {
        Ok(()) => {
            core.broadcast_snapshot(None);
            (StatusCode::OK, Json(json!({"ok": true})))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({"ok": false, "error": e})),
        ),
    }
}
