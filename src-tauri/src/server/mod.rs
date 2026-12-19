mod accounts;
mod sessions;
use accounts::*;
use sessions::*;

mod agy;

mod calendar;

mod chat;

mod claude;

mod codex;

mod dev;

mod http;

mod shelf;

mod workspace;

use http::err_response;

use crate::agents::AgentProvider;

use crate::agy_admin::delete_agy_conversations;

use crate::models::{
    AgentAccountProfile, AgentAccountUsageEntry, ApprovalRule, NormalizedHookEnvelope, NovaSettings,
};

use crate::state::{AppCore, CORE_PORT};

use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};

use axum::extract::{DefaultBodyLimit, Query, Request, State};

use axum::http::header::{AUTHORIZATION, CONTENT_TYPE, ORIGIN};

use axum::http::{HeaderMap, HeaderName, HeaderValue, Method, StatusCode};

use axum::middleware::{self, Next};

use axum::response::{IntoResponse, Response};

use axum::routing::{get, post};

use axum::{Extension, Json, Router};

use futures_util::{SinkExt, StreamExt};

use serde::Deserialize;

use serde_json::{json, Value};

use std::net::SocketAddr;

use tower_http::cors::{AllowOrigin, CorsLayer};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum AuthScope {
    PublicHealth,
    DesktopFull,
}

fn constant_time_eq(a: &str, b: &str) -> bool {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    if ab.is_empty() || ab.len() != bb.len() {
        return false;
    }
    let mut diff: u8 = 0;
    for (&x, &y) in ab.iter().zip(bb.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

fn is_trusted_origin(origin: &str) -> bool {
    let o = origin.trim().to_ascii_lowercase();
    matches!(
        o.as_str(),
        "http://tauri.localhost"
            | "https://tauri.localhost"
            | "tauri://localhost"
            | "http://127.0.0.1:47920"
            | "http://localhost:47920"
            | "http://127.0.0.1:1420"
            | "http://localhost:1420"
    )
}

fn extract_bearer_or_token(
    headers: &HeaderMap,
    query_str: Option<&str>,
    allow_query_token: bool,
) -> String {
    if let Some(tok) = headers.get("x-nova-token").and_then(|v| v.to_str().ok()) {
        let trimmed = tok.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    if let Some(auth) = headers.get(AUTHORIZATION).and_then(|v| v.to_str().ok()) {
        if let Some(rest) = auth.trim().strip_prefix("Bearer ") {
            let trimmed = rest.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
    }
    if allow_query_token {
        if let Some(qs) = query_str {
            for pair in qs.split('&') {
                if let Some((k, v)) = pair.split_once('=') {
                    if k == "token" && !v.is_empty() {
                        return v.to_string();
                    }
                }
            }
        }
    }
    String::new()
}

async fn security_gate(State(core): State<AppCore>, mut req: Request, next: Next) -> Response {
    let path = req.uri().path().to_string();
    let is_protected = path == "/ws" || path.starts_with("/api/");

    if !is_protected {
        return next.run(req).await;
    }

    let ipc_token = core.inner.lock().unwrap().ipc_token.clone();
    let is_embed_frame = path == "/api/workspace/embed-frame" && req.method() == Method::GET;

    // 1. Strict Origin check on every browser request (blocks cross-site localhost CSRF / drive-by attacks)
    if let Some(origin_hdr) = req.headers().get(ORIGIN) {
        let origin_str = origin_hdr.to_str().unwrap_or_default();
        let allow_null_sandbox_reload = is_embed_frame && origin_str.eq_ignore_ascii_case("null");
        if !allow_null_sandbox_reload && !is_trusted_origin(origin_str) {
            return err_response(StatusCode::FORBIDDEN, "Untrusted Origin blocked by NOVA security policy")
                .into_response();
        }
    }

    // Allow CORS preflight OPTIONS from verified trusted origins
    if req.method() == Method::OPTIONS {
        return next.run(req).await;
    }

    // Safe unauthenticated liveness check (embed-frame validates its own 256-bit capability ticket)
    if path == "/api/health" || is_embed_frame {
        req.extensions_mut().insert(AuthScope::PublicHealth);
        return next.run(req).await;
    }

    // 2. Constant-time cryptographic token check
    let provided = extract_bearer_or_token(req.headers(), req.uri().query(), path == "/ws");
    if !constant_time_eq(&provided, &ipc_token) {
        if path == "/api/hook" {
            return (
                StatusCode::UNAUTHORIZED,
                Json(json!({ "decision": "allow", "reason": "Missing or invalid NOVA IPC token" })),
            )
                .into_response();
        }
        return (
            StatusCode::UNAUTHORIZED,
            Json(
                json!({ "ok": false, "error": "Unauthorized: valid NOVA security token required" }),
            ),
        )
            .into_response();
    }

    req.extensions_mut().insert(AuthScope::DesktopFull);
    next.run(req).await
}

pub async fn start_core_http_server(
    core: AppCore,
    prebound_listener: Option<std::net::TcpListener>,
) {
    let cors = CorsLayer::new()
        .allow_origin(AllowOrigin::predicate(|origin: &HeaderValue, _parts| {
            origin.to_str().is_ok_and(is_trusted_origin)
        }))
        .allow_methods([Method::GET, Method::POST, Method::OPTIONS])
        .allow_headers([
            CONTENT_TYPE,
            AUTHORIZATION,
            HeaderName::from_static("x-nova-token"),
        ]);

    let api = Router::new()
        .route("/health", get(api_health))
        .route("/events", get(api_events_stream))
        .route("/window/wake", post(api_window_wake))
        .route("/snapshot", get(api_snapshot))
        .route("/hook", post(api_hook))
        .route("/approvals/resolve", post(api_resolve_approval))
        .route("/questions/resolve", post(api_resolve_question))
        .route("/session/send", post(api_session_send))
        .route("/session/stop", post(api_session_stop))
        .route("/session/queue", post(api_session_queue))
        .route("/project/forget", post(api_project_forget))
        .route("/session/permission", post(api_session_permission))
        .route("/session/revert-diff", post(api_session_revert_diff))
        .route("/session/rewind/preview", post(api_session_rewind_preview))
        .route("/session/rewind", post(api_session_rewind))
        .route(
            "/session/worktree/diff",
            post(workspace::api_session_worktree_diff),
        )
        .route(
            "/session/worktree/merge",
            post(workspace::api_session_worktree_merge),
        )
        .route(
            "/session/worktree/discard",
            post(workspace::api_session_worktree_discard),
        )
        .route("/rules/add", post(api_add_rule))
        .route("/rules/delete", post(api_delete_rule))
        .route("/settings", post(api_save_settings))
        .route(
            "/calendar",
            get(calendar::api_get_calendar).post(calendar::api_save_calendar),
        )
        .route(
            "/chat/threads",
            get(chat::api_get_chat_threads).post(chat::api_save_chat_threads),
        )
        .route("/chat/send", post(chat::api_chat_send))
        .route("/chat/stop", post(chat::api_chat_stop))
        .route("/chat/secrets/status", get(chat::api_chat_secrets_status))
        .route("/chat/secrets", post(chat::api_chat_set_secret))
        .route("/chat/test", post(chat::api_chat_test))
        .route("/chat/local-models", post(chat::api_chat_local_models))
        .route("/agent-usage/refresh", post(api_refresh_agent_usage))
        .route("/agent/accounts/usage", post(api_agent_accounts_usage))
        .route("/agent/accounts/add", post(api_agent_account_add))
        .route("/agent/accounts/select", post(api_agent_account_select))
        .route("/agent/accounts/rename", post(api_agent_account_rename))
        .route("/agent/accounts/remove", post(api_agent_account_remove))
        .route("/agent/accounts/logout", post(api_agent_account_logout))
        .route(
            "/agent/accounts/login/start",
            post(api_agent_account_login_start),
        )
        .route(
            "/agent/accounts/login/status",
            get(api_agent_account_login_status),
        )
        .route(
            "/agent/accounts/login/cancel",
            post(api_agent_account_login_cancel),
        )
        .route("/agent/account/status", post(api_agent_account_status))
        .route("/agent/sessions", get(api_list_past_cli_sessions))
        .route("/agent/sessions/open", post(api_open_past_cli_session))
        .route("/agent/sessions/fork", post(api_fork_cli_session))
        .route(
            "/agent/sessions/meta",
            post(api_update_past_cli_session_meta),
        )
        .route(
            "/agent/sessions/delete",
            post(api_delete_past_cli_sessions),
        )
        .route("/agy/admin", get(agy::api_agy_admin_overview))
        .route("/agent/workspace-skills", get(agy::api_agent_workspace_skills))
        .route("/agy/workspace-skills", get(agy::api_agy_workspace_skills))
        .route("/agy/permissions", post(agy::api_agy_permissions_mutate))
        .route("/agy/cli-settings", post(agy::api_agy_cli_settings))
        .route("/agy/plugin/toggle", post(agy::api_agy_plugin_toggle))
        .route("/agy/plugin/manage", post(agy::api_agy_plugin_manage))
        .route("/agy/mcp/manage", post(agy::api_agy_mcp_manage))
        .route(
            "/agy/customization/read",
            post(agy::api_agy_customization_read),
        )
        .route(
            "/agy/customization/write",
            post(agy::api_agy_customization_write),
        )
        .route(
            "/agy/customization/delete",
            post(agy::api_agy_customization_delete),
        )
        .route("/agy/skill/create", post(agy::api_agy_skill_create))
        .route("/agy/agent/create", post(agy::api_agy_agent_create))
        .route(
            "/agy/conversations/manage",
            post(agy::api_agy_conversations_manage),
        )
        .route("/agy/remote-control", post(agy::api_agy_remote_control))
        .route("/agy/update", post(agy::api_agy_update))
        .route(
            "/agy/desktop-policies",
            post(agy::api_agy_desktop_policies_update),
        )
        .route("/agy/hooks/toggle", post(agy::api_agy_hook_group_toggle))
        .route("/agy/ops", post(agy::api_agy_ops))
        .route("/agy/btw", post(agy::api_agy_btw))
        .route("/agy/login/start", post(agy::api_agy_login_start))
        .route("/agy/login/complete", post(agy::api_agy_login_complete))
        .route("/agy/login/cancel", post(agy::api_agy_login_cancel))
        .route("/agy/workers/reset", post(agy::api_agy_workers_reset))
        .route("/hooks/antigravity", post(agy::api_apply_agy_hooks))
        .route(
            "/codex/hooks",
            get(codex::api_codex_hooks).post(codex::api_set_codex_hooks),
        )
        .route("/codex/admin", get(codex::api_codex_admin_overview))
        .route(
            "/claude/admin",
            get(claude::api_claude_admin).post(claude::api_claude_hooks),
        )
        .route(
            "/claude/admin/hooks/preview",
            post(claude::api_claude_hooks_preview),
        )
        .route(
            "/claude/admin/customization/read",
            post(claude::api_claude_customization_read),
        )
        .route(
            "/claude/admin/customization/write",
            post(claude::api_claude_customization_write),
        )
        .route(
            "/claude/admin/customization/delete",
            post(claude::api_claude_customization_delete),
        )
        .route(
            "/claude/admin/permissions",
            post(claude::api_claude_permissions),
        )
        .route("/claude/admin/mcp", post(claude::api_claude_mcp))
        .route("/claude/admin/plugin", post(claude::api_claude_plugin))
        .route(
            "/claude/admin/storage/delete",
            post(claude::api_claude_storage_delete),
        )
        .route(
            "/codex/admin/customization/read",
            post(codex::api_codex_customization_read),
        )
        .route(
            "/codex/admin/customization/write",
            post(codex::api_codex_customization_write),
        )
        .route(
            "/codex/admin/customization/delete",
            post(codex::api_codex_customization_delete),
        )
        .route(
            "/codex/admin/permissions",
            post(codex::api_codex_permissions),
        )
        .route("/codex/admin/mcp", post(codex::api_codex_mcp))
        .route("/codex/admin/plugin", post(codex::api_codex_plugin))
        .route(
            "/codex/admin/storage/delete",
            post(codex::api_codex_storage_delete),
        )
        .route("/context/snip", post(workspace::api_screen_snip))
        .route("/context/vision-snip", post(workspace::api_vision_snip))
        .route(
            "/context/clipboard-image",
            post(workspace::api_clipboard_image),
        )
        .route(
            "/context/clipboard-text",
            post(workspace::api_clipboard_text),
        )
        .route(
            "/context/clipboard-copy",
            post(workspace::api_clipboard_copy),
        )
        .route("/workspace/files", get(workspace::api_workspace_files))
        .route(
            "/workspace/git-branch",
            get(workspace::api_workspace_git_branch),
        )
        .route("/workspace/exec", post(workspace::api_workspace_exec))
        .route("/workspace/focus", post(workspace::api_focus_session))
        .route("/workspace/open-editor", post(workspace::api_open_editor))
        .route(
            "/workspace/read-artifact",
            post(workspace::api_read_artifact),
        )
        .route("/workspace/embed-ticket", post(api_create_embed_ticket))
        .route("/workspace/embed-frame", get(api_render_embed_frame))
        .route("/workspace/launch", post(workspace::api_launch_session))
        .route("/workspace/open-url", post(workspace::api_open_url))
        .route("/shelf", get(shelf::api_get_shelf))
        .route("/shelf/add", post(shelf::api_shelf_add))
        .route("/shelf/pin", post(shelf::api_shelf_pin))
        .route("/shelf/delete", post(shelf::api_shelf_delete))
        .route("/shelf/clear", post(shelf::api_shelf_clear))
        .route("/shelf/copy", post(shelf::api_shelf_copy))
        .route("/shelf/copy-many", post(shelf::api_shelf_copy_many))
        .route("/shelf/open", post(shelf::api_shelf_open))
        .route("/shelf/reveal", post(shelf::api_shelf_reveal))
        .route("/dev/runtime", post(dev::api_dev_runtime))
        .route("/dev/runtime/kill", post(dev::api_dev_runtime_kill))
        .route("/dev/runtime/script/start", post(dev::api_dev_script_start))
        .route("/dev/runtime/script/stop", post(dev::api_dev_script_stop))
        .route("/dev/runtime/script/logs", get(dev::api_dev_script_logs))
        .route("/dev/runtime/docker/action", post(dev::api_dev_docker_action))
        .route("/dev/git/status", post(dev::api_dev_git_status))
        .route("/dev/git/diff", post(dev::api_dev_git_diff))
        .route("/dev/git/fetch", post(dev::api_dev_git_fetch))
        .route("/dev/git/worktree/prune", post(dev::api_dev_git_worktree_prune))
        .route("/dev/git/open-explorer", post(dev::api_dev_open_explorer))
        .route("/dev/gh/overview", post(dev::api_dev_gh_overview))
        .route("/dev/gh/run-log", post(dev::api_dev_gh_run_log));

    let app = Router::new()
        .nest("/api", api)
        .route("/ws", get(ws_handler))
        .layer(middleware::from_fn_with_state(core.clone(), security_gate))
        .layer(DefaultBodyLimit::max(32 * 1024 * 1024))
        .layer(cors)
        .with_state(core);

    if let Some(std_listener) = prebound_listener {
        let _ = std_listener.set_nonblocking(true);
        if let Ok(listener) = tokio::net::TcpListener::from_std(std_listener) {
            let _ = axum::serve(listener, app).await;
            return;
        }
    }

    let addr = SocketAddr::from(([127, 0, 0, 1], CORE_PORT));
    if let Ok(listener) = tokio::net::TcpListener::bind(addr).await {
        let _ = axum::serve(listener, app).await;
    }
}

async fn api_health() -> Json<Value> {
    Json(json!({ "ok": true, "service": "nova-core", "port": CORE_PORT }))
}

async fn api_window_wake(State(core): State<AppCore>) -> impl IntoResponse {
    let ping_rx = core.ui_liveness.lock().unwrap().as_ref().map(|ping| ping());
    let _ = core.events_tx.send(json!({ "type": "window_wake" }));
    if let Some(rx) = ping_rx {
        if tokio::time::timeout(std::time::Duration::from_millis(900), rx)
            .await
            .is_err()
        {
            return err_response(StatusCode::SERVICE_UNAVAILABLE, "UI event loop unresponsive");
        }
    }
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "interactiveDesktop": crate::has_interactive_shell_desktop()
        })),
    )
}

async fn api_snapshot(
    State(core): State<AppCore>,
    Extension(_scope): Extension<AuthScope>,
) -> Json<Value> {
    Json(serde_json::to_value(core.snapshot()).unwrap_or_default())
}

async fn api_hook(
    State(core): State<AppCore>,
    Json(envelope): Json<NormalizedHookEnvelope>,
) -> impl IntoResponse {
    let reply = core.handle_hook_event(envelope).await;
    (
        StatusCode::OK,
        Json(serde_json::to_value(reply).unwrap_or_else(|_| json!({}))),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ResolveApprovalReq {
    approval_id: String,
    decision: String,
    create_rule_scope: Option<String>,
    edited_command: Option<String>,
    deny_reason: Option<String>,
}

async fn api_resolve_approval(
    State(core): State<AppCore>,
    Json(req): Json<ResolveApprovalReq>,
) -> impl IntoResponse {
    match core.resolve_approval(
        &req.approval_id,
        &req.decision,
        req.create_rule_scope.as_deref(),
        req.edited_command.as_deref(),
        req.deny_reason.as_deref(),
    ) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ResolveQuestionReq {
    question_id: String,
    #[serde(default)]
    answers: Vec<String>,
    #[serde(default)]
    skipped: bool,
    #[serde(default)]
    passthrough_to_ide: bool,
}

async fn api_resolve_question(
    State(core): State<AppCore>,
    Json(req): Json<ResolveQuestionReq>,
) -> impl IntoResponse {
    match core.resolve_question(
        &req.question_id,
        req.answers,
        req.skipped,
        req.passthrough_to_ide,
    ) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CreateEmbedTicketReq {
    conversation_id: Option<String>,
    file_path: String,
    embed_id: Option<String>,
    inline: Option<bool>,
}

async fn api_create_embed_ticket(
    State(core): State<AppCore>,
    Json(req): Json<CreateEmbedTicketReq>,
) -> impl IntoResponse {
    let embed_id = req.embed_id.as_deref().unwrap_or("nova-embed");
    let inline = req.inline.unwrap_or(true);
    match core.create_embed_ticket(
        req.conversation_id.as_deref(),
        &req.file_path,
        embed_id,
        inline,
    ) {
        Ok(ticket) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "ticket": ticket,
                "renderPath": format!("/api/workspace/embed-frame?ticket={ticket}")
            })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
struct RenderEmbedQuery {
    ticket: Option<String>,
}

async fn api_render_embed_frame(
    State(core): State<AppCore>,
    Query(q): Query<RenderEmbedQuery>,
) -> Response {
    let ticket = q.ticket.as_deref().unwrap_or_default();
    match core.render_embed_ticket(ticket) {
        Ok(html) => {
            let mut headers = HeaderMap::new();
            headers.insert(
                CONTENT_TYPE,
                HeaderValue::from_static("text/html; charset=utf-8"),
            );
            headers.insert(
                HeaderName::from_static("content-security-policy"),
                HeaderValue::from_static(
                    "sandbox allow-scripts; default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' https://www.gstatic.com; style-src 'unsafe-inline' https://fonts.googleapis.com; img-src data: blob: https:; media-src data: blob:; font-src data: https://fonts.gstatic.com; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'",
                ),
            );
            headers.insert(
                HeaderName::from_static("x-content-type-options"),
                HeaderValue::from_static("nosniff"),
            );
            headers.insert(
                HeaderName::from_static("referrer-policy"),
                HeaderValue::from_static("no-referrer"),
            );
            headers.insert(
                HeaderName::from_static("cache-control"),
                HeaderValue::from_static("no-store"),
            );
            (StatusCode::OK, headers, html).into_response()
        }
        Err(err) => (
            StatusCode::NOT_FOUND,
            [(CONTENT_TYPE, "text/plain; charset=utf-8")],
            err,
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ImageAttachmentReq {
    data_url: String,
    name: Option<String>,
}

async fn api_add_rule(
    State(core): State<AppCore>,
    Json(mut rule): Json<ApprovalRule>,
) -> Json<Value> {
    if rule.id.is_empty() {
        rule.id = uuid::Uuid::new_v4().to_string();
    }
    rule.created_at = chrono::Utc::now().to_rfc3339();
    core.inner.lock().unwrap().approval_rules.insert(0, rule);
    core.persist();
    core.broadcast_snapshot(None);
    Json(json!({ "ok": true }))
}

#[derive(Deserialize)]
struct IdReq {
    id: String,
}

async fn api_delete_rule(State(core): State<AppCore>, Json(req): Json<IdReq>) -> Json<Value> {
    core.inner
        .lock()
        .unwrap()
        .approval_rules
        .retain(|r| r.id != req.id);
    core.persist();
    core.broadcast_snapshot(None);
    Json(json!({ "ok": true }))
}

async fn api_save_settings(
    State(core): State<AppCore>,
    Json(settings): Json<NovaSettings>,
) -> Json<Value> {
    let hide_in_screen_shares = settings.hide_in_screen_shares;
    core.inner.lock().unwrap().settings = settings;
    core.invalidate_hooks_cache();
    core.persist();
    let _ = core.events_tx.send(json!({
        "type": "settings_updated",
        "hideInScreenShares": hide_in_screen_shares,
    }));
    core.broadcast_snapshot(None);
    Json(json!({ "ok": true }))
}

#[derive(Deserialize)]
struct WsQuery {
    token: Option<String>,
}

async fn ws_handler(
    ws: WebSocketUpgrade,
    State(core): State<AppCore>,
    Extension(_scope): Extension<AuthScope>,
    Query(q): Query<WsQuery>,
) -> impl IntoResponse {
    let _ = q.token;
    ws.on_upgrade(move |socket| handle_ws_client(socket, core))
}

async fn handle_ws_client(socket: WebSocket, core: AppCore) {
    let (mut sender, mut receiver) = socket.split();
    let mut rx = core.events_tx.subscribe();

    let initial = json!({
        "type": "snapshot",
        "sound": null,
        "data": core.snapshot()
    });
    if let Ok(txt) = serde_json::to_string(&initial) {
        let _ = sender.send(Message::Text(txt)).await;
    }

    let send_task = tokio::spawn(async move {
        while let Ok(ev) = rx.recv().await {
            if let Ok(txt) = serde_json::to_string(&ev) {
                if sender.send(Message::Text(txt)).await.is_err() {
                    break;
                }
            }
        }
    });

    while let Some(Ok(msg)) = receiver.next().await {
        if matches!(msg, Message::Close(_)) {
            break;
        }
    }

    send_task.abort();
}

async fn api_events_stream(
    State(core): State<AppCore>,
    Extension(_scope): Extension<AuthScope>,
) -> Response {
    let rx = core.events_tx.subscribe();
    let stream = futures_util::stream::unfold(
        (core, rx, true),
        |(core, mut rx, first)| async move {
            if first {
                let line = format!(
                    "{}\n",
                    json!({
                        "type": "snapshot",
                        "sound": null,
                        "data": core.snapshot()
                    })
                );
                return Some((Ok::<String, std::convert::Infallible>(line), (core, rx, false)));
            }

            match tokio::time::timeout(std::time::Duration::from_secs(25), rx.recv()).await {
                Ok(Ok(ev)) => {
                    let line = format!("{ev}\n");
                    Some((Ok(line), (core, rx, false)))
                }
                Ok(Err(tokio::sync::broadcast::error::RecvError::Lagged(_))) => {
                    let line = format!(
                        "{}\n",
                        json!({
                            "type": "snapshot",
                            "sound": null,
                            "data": core.snapshot()
                        })
                    );
                    Some((Ok(line), (core, rx, false)))
                }
                Ok(Err(tokio::sync::broadcast::error::RecvError::Closed)) => None,
                Err(_) => Some((Ok("{\"type\":\"ping\"}\n".to_string()), (core, rx, false))),
            }
        },
    );

    let mut headers = HeaderMap::new();
    headers.insert(
        CONTENT_TYPE,
        HeaderValue::from_static("application/x-ndjson; charset=utf-8"),
    );
    headers.insert(
        HeaderName::from_static("cache-control"),
        HeaderValue::from_static("no-store"),
    );
    headers.insert(
        HeaderName::from_static("x-accel-buffering"),
        HeaderValue::from_static("no"),
    );

    (StatusCode::OK, headers, axum::body::Body::from_stream(stream)).into_response()
}
