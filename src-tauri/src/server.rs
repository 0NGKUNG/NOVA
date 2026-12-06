use crate::agents::AgentProvider;
use crate::agy_admin::{
    ask_agy_btw, cached_account_tier, cancel_agy_acp_login, collect_workspace_agy_skills,
    complete_agy_acp_login, create_agy_custom_agent, create_agy_skill, delete_agy_conversations,
    delete_customization_file,
    get_agy_mic_serve_status, inspect_agy_admin_overview, manage_agy_mcp,
    manage_agy_plugin_with_marketplace, manage_agy_remote_control,
    mutate_agy_cli_trusted_workspace, mutate_agy_permission_rule, probe_agy_account_tier,
    read_agy_changelog, read_customization_file, refresh_cached_custom_agents_from_cli,
    remove_agy_custom_model, run_agy_cli_update, run_agy_conversations_action, run_agy_install,
    set_agy_cli_default_model, set_agy_cli_telemetry, set_agy_cli_tui_prefs,
    start_agy_acp_login, start_agy_mic_serve, stop_agy_mic_serve, toggle_agy_hook_group,
    toggle_agy_plugin, update_agy_desktop_policies, upsert_agy_custom_model,
    warm_agy_cli_metadata_async, write_customization_file, AgyDesktopPolicyPatch,
    AgyLoginStartOutcome,
};
use crate::agy_hooks::apply_antigravity_hooks;
use crate::chat::{
    get_chat_secrets_status, list_local_models, load_chat_threads, save_chat_threads,
    set_chat_secret, start_chat_turn, stop_chat_run, test_chat_provider, ChatSendRequest,
};
use crate::models::{
    AgentAccountProfile, AgentAccountUsageEntry, AgyCustomModelEntry, ApprovalRule, CalendarItem,
    ChatThread, NormalizedHookEnvelope, NovaSettings,
};
use crate::state::{AppCore, CORE_PORT};
use crate::system_tools::{
    capture_screen_data_url, exec_workspace_shell_command, focus_session_window,
    launch_workspace_session, open_in_editor, open_url_or_path, read_clipboard_image_data_url,
    read_clipboard_text, search_workspace_files, write_clipboard_text,
};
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
            return (
                StatusCode::FORBIDDEN,
                Json(json!({ "ok": false, "error": "Untrusted Origin blocked by NOVA security policy" })),
            )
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
        .route("/rules/add", post(api_add_rule))
        .route("/rules/delete", post(api_delete_rule))
        .route("/settings", post(api_save_settings))
        .route("/calendar", get(api_get_calendar).post(api_save_calendar))
        .route(
            "/chat/threads",
            get(api_get_chat_threads).post(api_save_chat_threads),
        )
        .route("/chat/send", post(api_chat_send))
        .route("/chat/stop", post(api_chat_stop))
        .route("/chat/secrets/status", get(api_chat_secrets_status))
        .route("/chat/secrets", post(api_chat_set_secret))
        .route("/chat/test", post(api_chat_test))
        .route("/chat/local-models", post(api_chat_local_models))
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
        .route("/agent/account/logout", post(api_agent_account_logout))
        .route("/agent/account/login/start", post(api_agent_account_login_start))
        .route("/agent/account/login/status", get(api_agent_account_login_status))
        .route("/agent/account/login/cancel", post(api_agent_account_login_cancel))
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
        .route("/agy/admin", get(api_agy_admin_overview))
        .route("/agent/workspace-skills", get(api_agent_workspace_skills))
        .route("/agy/workspace-skills", get(api_agy_workspace_skills))
        .route("/agy/permissions", post(api_agy_permissions_mutate))
        .route("/agy/cli-settings", post(api_agy_cli_settings))
        .route("/agy/plugin/toggle", post(api_agy_plugin_toggle))
        .route("/agy/plugin/manage", post(api_agy_plugin_manage))
        .route("/agy/mcp/manage", post(api_agy_mcp_manage))
        .route("/agy/customization/read", post(api_agy_customization_read))
        .route(
            "/agy/customization/write",
            post(api_agy_customization_write),
        )
        .route(
            "/agy/customization/delete",
            post(api_agy_customization_delete),
        )
        .route("/agy/skill/create", post(api_agy_skill_create))
        .route("/agy/agent/create", post(api_agy_agent_create))
        .route(
            "/agy/conversations/manage",
            post(api_agy_conversations_manage),
        )
        .route("/agy/remote-control", post(api_agy_remote_control))
        .route("/agy/update", post(api_agy_update))
        .route("/agy/desktop-policies", post(api_agy_desktop_policies_update))
        .route("/agy/hooks/toggle", post(api_agy_hook_group_toggle))
        .route("/agy/ops", post(api_agy_ops))
        .route("/agy/btw", post(api_agy_btw))
        .route("/agy/login/start", post(api_agy_login_start))
        .route("/agy/login/complete", post(api_agy_login_complete))
        .route("/agy/login/cancel", post(api_agy_login_cancel))
        .route("/agy/workers/reset", post(api_agy_workers_reset))
        .route("/hooks/antigravity", post(api_apply_agy_hooks))
        .route(
            "/codex/hooks",
            get(api_codex_hooks).post(api_set_codex_hooks),
        )
        .route("/codex/admin", get(api_codex_admin_overview))
        .route(
            "/claude/admin",
            get(api_claude_admin).post(api_claude_hooks),
        )
        .route(
            "/claude/admin/hooks/preview",
            post(api_claude_hooks_preview),
        )
        .route(
            "/claude/admin/customization/read",
            post(api_claude_customization_read),
        )
        .route(
            "/claude/admin/customization/write",
            post(api_claude_customization_write),
        )
        .route(
            "/claude/admin/customization/delete",
            post(api_claude_customization_delete),
        )
        .route("/claude/admin/permissions", post(api_claude_permissions))
        .route("/claude/admin/mcp", post(api_claude_mcp))
        .route("/claude/admin/plugin", post(api_claude_plugin))
        .route(
            "/claude/admin/storage/delete",
            post(api_claude_storage_delete),
        )
        .route(
            "/codex/admin/customization/read",
            post(api_codex_customization_read),
        )
        .route(
            "/codex/admin/customization/write",
            post(api_codex_customization_write),
        )
        .route(
            "/codex/admin/customization/delete",
            post(api_codex_customization_delete),
        )
        .route("/codex/admin/permissions", post(api_codex_permissions))
        .route("/codex/admin/mcp", post(api_codex_mcp))
        .route("/codex/admin/plugin", post(api_codex_plugin))
        .route(
            "/codex/admin/storage/delete",
            post(api_codex_storage_delete),
        )
        .route("/context/snip", post(api_screen_snip))
        .route("/context/clipboard-image", post(api_clipboard_image))
        .route("/context/clipboard-text", post(api_clipboard_text))
        .route("/context/clipboard-copy", post(api_clipboard_copy))
        .route("/workspace/files", get(api_workspace_files))
        .route("/workspace/exec", post(api_workspace_exec))
        .route("/workspace/focus", post(api_focus_session))
        .route("/workspace/open-editor", post(api_open_editor))
        .route("/workspace/read-artifact", post(api_read_artifact))
        .route("/workspace/embed-ticket", post(api_create_embed_ticket))
        .route("/workspace/embed-frame", get(api_render_embed_frame))
        .route("/workspace/launch", post(api_launch_session))
        .route("/workspace/open-url", post(api_open_url));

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
            return (
                StatusCode::SERVICE_UNAVAILABLE,
                Json(json!({ "ok": false, "error": "UI event loop unresponsive" })),
            );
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ReadArtifactReq {
    conversation_id: Option<String>,
    file_path: String,
}

async fn api_read_artifact(
    State(core): State<AppCore>,
    Json(req): Json<ReadArtifactReq>,
) -> impl IntoResponse {
    match core.read_session_artifact(req.conversation_id.as_deref(), &req.file_path) {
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
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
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

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionSendReq {
    workspace_path: Option<String>,
    conversation_id: Option<String>,
    prompt: String,
    model: Option<String>,
    effort: Option<String>,
    agent_provider: Option<String>,
    permission_preset: Option<String>,
    sandbox_mode: Option<String>,
    approval_policy: Option<String>,
    sandbox_enabled: Option<bool>,
    extra_dirs: Option<Vec<String>>,
    custom_agent: Option<String>,
    remote_agent: Option<bool>,
    remote_project: Option<String>,
    new_project: Option<bool>,
    disable_slash_commands: Option<bool>,
    json_schema: Option<String>,
    service_tier: Option<String>,
    orchestrator_planner: Option<String>,
    orchestrator_executor: Option<String>,
    image_data_url: Option<String>,
    images: Option<Vec<ImageAttachmentReq>>,
    files: Option<Vec<crate::models::FileAttachmentInput>>,
}

async fn api_session_send(
    State(core): State<AppCore>,
    Json(req): Json<SessionSendReq>,
) -> impl IntoResponse {
    let image_pairs: Option<Vec<(String, Option<String>)>> = req
        .images
        .map(|list| list.into_iter().map(|i| (i.data_url, i.name)).collect());

    match core.dispatch_agent_prompt(crate::state::DispatchPromptParams {
        workspace_path: req.workspace_path.as_deref().unwrap_or_default(),
        conversation_id: req.conversation_id.as_deref(),
        prompt: &req.prompt,
        model: req.model.as_deref(),
        effort: req.effort.as_deref(),
        requested_provider: req.agent_provider.as_deref(),
        requested_permission_preset: req.permission_preset.as_deref(),
        requested_sandbox: req.sandbox_mode.as_deref(),
        requested_approval: req.approval_policy.as_deref(),
        sandbox_enabled: req.sandbox_enabled,
        extra_dirs: req.extra_dirs.as_deref(),
        custom_agent: req.custom_agent.as_deref(),
        remote_agent: req.remote_agent,
        remote_project: req.remote_project.as_deref(),
        new_project: req.new_project,
        disable_slash_commands: req.disable_slash_commands,
        json_schema: req.json_schema.as_deref(),
        service_tier: req.service_tier.as_deref(),
        orchestrator_planner: req.orchestrator_planner.as_deref(),
        orchestrator_executor: req.orchestrator_executor.as_deref(),
        image_data_url: req.image_data_url.as_deref(),
        images: image_pairs.as_deref(),
        files: req.files.as_deref(),
    }) {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionStopReq {
    conversation_id: String,
}

async fn api_session_stop(
    State(core): State<AppCore>,
    Json(req): Json<SessionStopReq>,
) -> impl IntoResponse {
    match core.stop_agent_session(&req.conversation_id) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionQueueReq {
    conversation_id: String,
    action: String,
    index: usize,
    prompt: Option<String>,
}

async fn api_session_queue(
    State(core): State<AppCore>,
    Json(req): Json<SessionQueueReq>,
) -> impl IntoResponse {
    match core.manage_session_queue(
        &req.conversation_id,
        &req.action,
        req.index,
        req.prompt.as_deref(),
    ) {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ProjectForgetReq {
    workspace_path: String,
}

async fn api_project_forget(
    State(core): State<AppCore>,
    Json(req): Json<ProjectForgetReq>,
) -> impl IntoResponse {
    match core.forget_workspace_project(&req.workspace_path) {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionPermReq {
    conversation_id: String,
    permission_preset: String,
}

async fn api_session_permission(
    State(core): State<AppCore>,
    Json(req): Json<SessionPermReq>,
) -> impl IntoResponse {
    match core.set_session_permission_preset(&req.conversation_id, &req.permission_preset) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RevertDiffReq {
    conversation_id: String,
    file_path: String,
}

async fn api_session_revert_diff(
    State(core): State<AppCore>,
    Json(req): Json<RevertDiffReq>,
) -> impl IntoResponse {
    match core.revert_file_diff(&req.conversation_id, &req.file_path) {
        Ok(msg) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionRewindPreviewReq {
    conversation_id: String,
    turn_index: usize,
}

async fn api_session_rewind_preview(
    State(core): State<AppCore>,
    Json(req): Json<SessionRewindPreviewReq>,
) -> impl IntoResponse {
    let cid = req.conversation_id;
    let idx = req.turn_index;
    let res = tokio::task::spawn_blocking(move || core.preview_session_rewind(&cid, idx)).await;
    match res {
        Ok(Ok(preview)) => (StatusCode::OK, Json(json!({ "ok": true, "preview": preview }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Rewind preview failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionRewindReq {
    conversation_id: String,
    turn_index: usize,
    #[serde(default)]
    revert_code: bool,
}

async fn api_session_rewind(
    State(core): State<AppCore>,
    Json(req): Json<SessionRewindReq>,
) -> impl IntoResponse {
    let cid = req.conversation_id;
    let idx = req.turn_index;
    let revert = req.revert_code;
    let res =
        tokio::task::spawn_blocking(move || core.rewind_session_to_turn(&cid, idx, revert)).await;
    match res {
        Ok(Ok(result)) => (StatusCode::OK, Json(json!({ "ok": true, "result": result }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Session rewind failed: {e}") })),
        ),
    }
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
    core.inner.lock().unwrap().settings = settings;
    core.invalidate_hooks_cache();
    core.persist();
    core.broadcast_snapshot(None);
    Json(json!({ "ok": true }))
}

fn calendar_store_path() -> std::path::PathBuf {
    crate::agy_hooks::nova_data_dir().join("calendar.json")
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SaveCalendarReq {
    items: Vec<CalendarItem>,
}

async fn api_get_calendar() -> Json<Value> {
    let path = calendar_store_path();
    let items: Vec<CalendarItem> = std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<CalendarItem>>(&raw).ok())
        .unwrap_or_default();
    Json(json!({ "ok": true, "items": items }))
}

async fn api_save_calendar(Json(req): Json<SaveCalendarReq>) -> impl IntoResponse {
    let path = calendar_store_path();
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let tmp = path.with_extension("json.tmp");
    match serde_json::to_string_pretty(&req.items) {
        Ok(serialized) => {
            if let Err(e) = std::fs::write(&tmp, serialized) {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e.to_string() })),
                );
            }
            let _ = std::fs::remove_file(&path);
            if let Err(e) = std::fs::rename(&tmp, &path) {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e.to_string() })),
                );
            }
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SaveChatThreadsReq {
    threads: Vec<ChatThread>,
}

async fn api_get_chat_threads() -> Json<Value> {
    Json(json!({ "ok": true, "threads": load_chat_threads() }))
}

async fn api_save_chat_threads(Json(req): Json<SaveChatThreadsReq>) -> impl IntoResponse {
    match save_chat_threads(&req.threads) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_chat_send(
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
struct ChatStopReq {
    run_id: String,
}

async fn api_chat_stop(Json(req): Json<ChatStopReq>) -> Json<Value> {
    let stopped = stop_chat_run(&req.run_id);
    Json(json!({ "ok": true, "stopped": stopped }))
}

async fn api_chat_secrets_status() -> Json<Value> {
    Json(json!({ "ok": true, "status": get_chat_secrets_status() }))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ChatSecretSetReq {
    provider: String,
    #[serde(default)]
    api_key: String,
}

async fn api_chat_set_secret(Json(req): Json<ChatSecretSetReq>) -> impl IntoResponse {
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
struct ChatTestReq {
    provider: String,
    #[serde(default)]
    model: Option<String>,
    #[serde(default)]
    base_url: Option<String>,
}

async fn api_chat_test(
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
struct ChatLocalModelsReq {
    #[serde(default)]
    base_url: Option<String>,
}

async fn api_chat_local_models(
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

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentUsageReq {
    provider: AgentProvider,
    #[serde(default)]
    force: bool,
    #[serde(default)]
    background: bool,
}

async fn api_refresh_agent_usage(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    if req.provider == AgentProvider::Agy {
        if req.background && crate::agents::agy::is_agy_auth_paused() {
            return (
                StatusCode::BAD_GATEWAY,
                Json(json!({
                    "ok": false,
                    "error": "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                })),
            );
        }
        if !req.background && req.force {
            crate::agents::agy::clear_agy_auth_required();
        }
    }
    let account_home = if matches!(req.provider, AgentProvider::CodexCli | AgentProvider::ClaudeCli) {
        let settings = core.inner.lock().unwrap().settings.clone();
        crate::agents::resolve_active_account_home(req.provider, &settings)
    } else {
        None
    };
    match crate::agents::read_usage_for_home_cached(req.provider, account_home, req.force).await {
        Ok(usage) => {
            let updated_at = usage.updated_at.clone();
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "usage": usage, "updatedAt": updated_at })),
            )
        }
        Err(error) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": error })),
        ),
    }
}

async fn api_agent_accounts_usage(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    match req.provider {
        AgentProvider::CodexCli => {
            let entries =
                crate::agents::codex_cli::read_all_codex_accounts_usage(&settings, req.force).await;
            let mut changed = false;
            {
                let mut guard = core.inner.lock().unwrap();
                if let Some(cfg) = guard.settings.agent_configs.get_mut("codex_cli") {
                    for entry in &entries {
                        if entry.is_default {
                            continue;
                        }
                        if let Some(prof) = cfg.accounts.iter_mut().find(|p| p.id == entry.id) {
                            if entry.email.is_some() && prof.email != entry.email {
                                prof.email = entry.email.clone();
                                changed = true;
                            }
                            if entry.plan_type.is_some() && prof.plan_type != entry.plan_type {
                                prof.plan_type = entry.plan_type.clone();
                                changed = true;
                            }
                            if entry.workspace_name.is_some()
                                && prof.workspace_name != entry.workspace_name
                            {
                                prof.workspace_name = entry.workspace_name.clone();
                                changed = true;
                            }
                        }
                    }
                }
            }
            if let Some(active) = entries.iter().find(|e| e.is_active) {
                crate::agents::codex_cli::set_cached_account_tier(active.plan_type.clone());
            }
            if changed {
                core.persist();
                core.broadcast_snapshot(None);
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": true,
                    "usageAvailable": true,
                    "accounts": entries,
                })),
            )
        }
        AgentProvider::ClaudeCli => {
            let entries = crate::agents::claude_cli::read_all_claude_accounts_status(&settings).await;
            let mut changed = false;
            {
                let mut guard = core.inner.lock().unwrap();
                if let Some(cfg) = guard.settings.agent_configs.get_mut("claude_cli") {
                    for entry in &entries {
                        if entry.is_default {
                            continue;
                        }
                        if let Some(prof) = cfg.accounts.iter_mut().find(|p| p.id == entry.id) {
                            if entry.email.is_some() && prof.email != entry.email {
                                prof.email = entry.email.clone();
                                changed = true;
                            }
                            if entry.plan_type.is_some() && prof.plan_type != entry.plan_type {
                                prof.plan_type = entry.plan_type.clone();
                                changed = true;
                            }
                            if entry.workspace_name.is_some()
                                && prof.workspace_name != entry.workspace_name
                            {
                                prof.workspace_name = entry.workspace_name.clone();
                                changed = true;
                            }
                        }
                    }
                }
            }
            if changed {
                core.persist();
                core.broadcast_snapshot(None);
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": true,
                    "usageAvailable": false,
                    "accounts": entries,
                })),
            )
        }
        AgentProvider::Agy => {
            if req.force {
                crate::agents::clear_usage_cache(AgentProvider::Agy);
                crate::agy_admin::clear_cached_account_tier();
            }
            let usage_res = crate::agents::read_usage_cached(AgentProvider::Agy, req.force).await;
            let (usage, error, updated_at) = match usage_res {
                Ok(snap) => {
                    let ts = snap.updated_at.clone();
                    (Some(snap), None, ts)
                }
                Err(error) => (None, Some(error), chrono::Utc::now().to_rfc3339()),
            };
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(),
                label: "Antigravity account".to_string(),
                is_default: true,
                is_active: true,
                signed_in: usage.is_some() || crate::agy_admin::cached_account_tier().is_some(),
                email: None,
                plan_type: crate::agy_admin::cached_account_tier(),
                workspace_name: None,
                usage,
                error,
                updated_at,
            };
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": false,
                    "usageAvailable": true,
                    "accounts": [entry],
                })),
            )
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentAccountAddReq {
    provider: AgentProvider,
    label: String,
}

async fn api_agent_account_add(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountAddReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Multiple isolated profiles are supported for Codex CLI and Claude Code."
            })),
        );
    }
    let clean_label = req.label.trim().to_string();
    if clean_label.is_empty() || clean_label.len() > 60 {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Account label must be between 1 and 60 characters."
            })),
        );
    }
    let key = req.provider.id();
    let existing = {
        let g = core.inner.lock().unwrap();
        g.settings
            .agent_configs
            .get(key)
            .map(|c| c.accounts.clone())
            .unwrap_or_default()
    };
    let id = crate::agents::codex_cli::slugify_profile_id(&clean_label, &existing);
    let profile = match req.provider {
        AgentProvider::CodexCli => match crate::agents::codex_cli::ensure_codex_profile_dir(&id) {
            Ok(dir) => AgentAccountProfile {
                id: id.clone(),
                label: clean_label,
                codex_home: Some(dir.to_string_lossy().to_string()),
                claude_config_dir: None,
                email: None,
                plan_type: None,
                workspace_name: None,
            },
            Err(error) => {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": error })),
                );
            }
        },
        AgentProvider::ClaudeCli => match crate::agents::claude_cli::ensure_claude_profile_dir(&id) {
            Ok(dir) => AgentAccountProfile {
                id: id.clone(),
                label: clean_label,
                codex_home: None,
                claude_config_dir: Some(dir.to_string_lossy().to_string()),
                email: None,
                plan_type: None,
                workspace_name: None,
            },
            Err(error) => {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": error })),
                );
            }
        },
        AgentProvider::Agy => unreachable!(),
    };

    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        cfg.accounts.push(profile.clone());
        cfg.active_account_id = Some(id);
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "profile": profile })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentAccountSelectReq {
    provider: AgentProvider,
    account_id: String,
}

async fn api_agent_account_select(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountSelectReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Account switching is supported for Codex CLI and Claude Code."
            })),
        );
    }
    let clean_id = req.account_id.trim();
    let key = req.provider.id();
    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        if clean_id.is_empty() || clean_id == "default" {
            cfg.active_account_id = None;
        } else if cfg.accounts.iter().any(|p| p.id == clean_id) {
            cfg.active_account_id = Some(clean_id.to_string());
        } else {
            return (
                StatusCode::NOT_FOUND,
                Json(json!({ "ok": false, "error": "Account profile not found." })),
            );
        }
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentAccountRenameReq {
    provider: AgentProvider,
    account_id: String,
    label: String,
}

async fn api_agent_account_rename(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountRenameReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Profile renaming is supported for Codex CLI and Claude Code."
            })),
        );
    }
    let clean_label = req
        .label
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if clean_label.is_empty() || clean_label.chars().count() > 60 {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Enter a profile label between 1 and 60 characters."
            })),
        );
    }
    let clean_id = req.account_id.trim();
    let resolved_id = if clean_id.is_empty() || clean_id == "default" {
        "default".to_string()
    } else {
        clean_id.to_string()
    };
    let key = req.provider.id();
    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard
            .settings
            .agent_configs
            .entry(key.to_string())
            .or_default();
        if resolved_id == "default" {
            cfg.default_account_label = if clean_label == "Default" {
                None
            } else {
                Some(clean_label.clone())
            };
        } else if let Some(profile) = cfg.accounts.iter_mut().find(|p| p.id == resolved_id) {
            profile.label = clean_label.clone();
        } else {
            return (
                StatusCode::NOT_FOUND,
                Json(json!({ "ok": false, "error": "Account profile not found." })),
            );
        }
    }
    if req.provider == AgentProvider::CodexCli {
        crate::agents::codex_cli::clear_accounts_usage_cache();
    }
    core.persist();
    core.broadcast_snapshot(None);
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "accountId": resolved_id,
            "label": clean_label,
        })),
    )
}

async fn api_agent_account_remove(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountSelectReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "error": "Profile removal is supported for Codex CLI and Claude Code."
            })),
        );
    }
    let clean_id = req.account_id.trim();
    if clean_id.is_empty() || clean_id == "default" {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "Cannot remove the Default NOVA profile." })),
        );
    }
    let key = req.provider.id();
    let existed = {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        let before = cfg.accounts.len();
        cfg.accounts.retain(|p| p.id != clean_id);
        if cfg.active_account_id.as_deref() == Some(clean_id) {
            cfg.active_account_id = None;
        }
        cfg.accounts.len() < before
    };
    if !existed {
        return (
            StatusCode::NOT_FOUND,
            Json(json!({ "ok": false, "error": "Account profile not found." })),
        );
    }
    let dir_res = match req.provider {
        AgentProvider::CodexCli => crate::agents::codex_cli::remove_codex_profile_dir(clean_id),
        AgentProvider::ClaudeCli => crate::agents::claude_cli::remove_claude_profile_dir(clean_id),
        AgentProvider::Agy => Ok(()),
    };
    if let Err(error) = dir_res {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": error })),
        );
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (StatusCode::OK, Json(json!({ "ok": true })))
}

async fn api_agent_account_status(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let (entry, usage_available) = match req.provider {
        AgentProvider::CodexCli => {
            let probe = match crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings) {
                Some(home) => crate::agents::codex_cli::probe_codex_account_and_usage(Some(home)).await,
                None => crate::agents::codex_cli::CodexAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    usage: None,
                    error: Some("Could not create NOVA's Codex account directory.".to_string()),
                    updated_at: chrono::Utc::now().to_rfc3339(),
                },
            };
            crate::agents::codex_cli::set_cached_account_tier(probe.plan_type.clone());
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Codex account".to_string(),
                is_default: true, is_active: true, signed_in: probe.signed_in,
                email: probe.email, plan_type: probe.plan_type,
                workspace_name: probe.workspace_name, usage: probe.usage,
                error: probe.error, updated_at: probe.updated_at,
            };
            (entry, true)
        }
        AgentProvider::ClaudeCli => {
            let signed_in = crate::agents::claude_cli::resolve_cli_path()
                .zip(crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings))
                .is_some_and(|(cli, home)| crate::agents::claude_cli::probe_signed_in_at(&cli, Some(&home)));
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Claude Code account".to_string(),
                is_default: true, is_active: true, signed_in, email: None,
                plan_type: None, workspace_name: None, usage: None, error: None,
                updated_at: chrono::Utc::now().to_rfc3339(),
            };
            (entry, false)
        }
        AgentProvider::Agy => {
            if req.force {
                crate::agents::clear_usage_cache(AgentProvider::Agy);
                crate::agy_admin::clear_cached_account_tier();
            }
            let usage_res = crate::agents::read_usage_cached(AgentProvider::Agy, req.force).await;
            let (usage, error, updated_at) = match usage_res {
                Ok(snap) => { let ts = snap.updated_at.clone(); (Some(snap), None, ts) }
                Err(error) => (None, Some(error), chrono::Utc::now().to_rfc3339()),
            };
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Antigravity account".to_string(),
                is_default: true, is_active: true,
                signed_in: usage.is_some() || crate::agy_admin::cached_account_tier().is_some(),
                email: None, plan_type: crate::agy_admin::cached_account_tier(),
                workspace_name: None, usage, error, updated_at,
            };
            (entry, true)
        }
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "usageAvailable": usage_available, "account": entry })),
    )
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentAccountLoginReq {
    provider: AgentProvider,
    #[serde(default)]
    account_id: Option<String>,
}

async fn api_agent_account_logout(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountLoginReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let requested_id = req
        .account_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let res = match req.provider {
        AgentProvider::CodexCli => {
            let home = match requested_id {
                Some(id) => crate::agents::codex_cli::resolve_codex_profile_home(&settings, Some(id)),
                None => crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings),
            };
            let Some(home) = home else {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": "Could not find the Codex account profile directory." })),
                );
            };
            tokio::task::spawn_blocking(move || {
                crate::agents::codex_cli::logout_codex_profile(Some(&home))
            })
            .await
        }
        AgentProvider::ClaudeCli => {
            let config_dir = match requested_id {
                Some(id) => {
                    crate::agents::claude_cli::resolve_claude_profile_config_dir(&settings, Some(id))
                }
                None => crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings),
            };
            let Some(config_dir) = config_dir else {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": "Could not find the Claude account profile directory." })),
                );
            };
            tokio::task::spawn_blocking(move || {
                crate::agents::claude_cli::logout_claude_profile(Some(&config_dir))
            })
            .await
        }
        AgentProvider::Agy => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({"ok": false, "error": "Sign out from Antigravity CLI using /logout, then sign in again."})),
            );
        }
    };
    match res {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(error)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": error })),
        ),
        Err(error) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Sign-out task failed: {error}") })),
        ),
    }
}

async fn api_agent_account_login_start(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountLoginReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let requested_id = req
        .account_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    match req.provider {
        AgentProvider::ClaudeCli => {
            let account_id = requested_id
                .or_else(|| {
                    settings
                        .agent_configs
                        .get("claude_cli")
                        .and_then(|config| config.active_account_id.as_deref())
                        .filter(|id| !id.trim().is_empty())
                })
                .unwrap_or("default")
                .to_string();
            let config_dir = if let Some(id) = requested_id {
                crate::agents::claude_cli::resolve_claude_profile_config_dir(&settings, Some(id))
            } else {
                crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings)
                    .or_else(crate::agents::claude_cli::default_claude_config_dir)
            };
            let Some(config_dir) = config_dir else {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": "Could not resolve the target Claude account profile directory." })),
                );
            };
            match crate::agents::claude_cli::start_claude_profile_login(account_id, config_dir)
                .await
            {
                Ok(status) => (StatusCode::OK, Json(json!({ "ok": true, "status": status }))),
                Err(error) => (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": error })),
                ),
            }
        }
        AgentProvider::CodexCli => {
            let account_id = requested_id
                .or_else(|| {
                    settings
                        .agent_configs
                        .get("codex_cli")
                        .and_then(|config| config.active_account_id.as_deref())
                        .filter(|id| !id.trim().is_empty())
                })
                .unwrap_or("default")
                .to_string();
            let codex_home = if let Some(id) = requested_id {
                crate::agents::codex_cli::resolve_codex_profile_home(&settings, Some(id))
            } else {
                crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings)
                    .or_else(crate::agents::codex_cli::default_codex_home)
            };
            if codex_home.is_none() {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": "Could not resolve the target Codex account profile directory." })),
                );
            }
            match crate::agents::codex_cli::start_codex_profile_login(account_id, codex_home).await {
                Ok(status) => (StatusCode::OK, Json(json!({ "ok": true, "status": status }))),
                Err(error) => (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": error })),
                ),
            }
        }
        AgentProvider::Agy => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "Antigravity sign-in is managed by the Antigravity CLI." })),
        ),
    }
}
#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct AgentAccountLoginStatusQuery {
    provider: Option<AgentProvider>,
}

async fn api_agent_account_login_status(
    Query(query): Query<AgentAccountLoginStatusQuery>,
) -> impl IntoResponse {
    let status = match query.provider.unwrap_or(AgentProvider::CodexCli) {
        AgentProvider::ClaudeCli => crate::agents::claude_cli::get_claude_login_status(),
        _ => crate::agents::codex_cli::get_codex_login_status(),
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "status": status })),
    )
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct AgentAccountLoginCancelReq {
    provider: Option<AgentProvider>,
}

async fn api_agent_account_login_cancel(
    Json(req): Json<AgentAccountLoginCancelReq>,
) -> impl IntoResponse {
    let cancelled = match req.provider.unwrap_or(AgentProvider::CodexCli) {
        AgentProvider::ClaudeCli => crate::agents::claude_cli::cancel_claude_profile_login(),
        _ => crate::agents::codex_cli::cancel_codex_profile_login(),
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "cancelled": cancelled })),
    )
}

#[derive(Deserialize)]
struct HookActionReq {
    action: String,
}

async fn api_apply_agy_hooks(
    State(core): State<AppCore>,
    Json(req): Json<HookActionReq>,
) -> impl IntoResponse {
    let approve_in_island = core.inner.lock().unwrap().settings.agy_approve_in_island;
    match apply_antigravity_hooks(&req.action, approve_in_island) {
        Ok((status, backup_path)) => {
            core.invalidate_hooks_cache();
            core.broadcast_snapshot(Some("ready"));
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "status": status, "backupPath": backup_path })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_codex_hooks(State(core): State<AppCore>) -> impl IntoResponse {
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
struct CodexHooksReq {
    enabled: bool,
}

async fn api_set_codex_hooks(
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

fn active_codex_home(core: &AppCore) -> Option<std::path::PathBuf> {
    let settings = core.inner.lock().unwrap().settings.clone();
    crate::agents::codex_cli::resolve_active_codex_home(&settings)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CodexAdminQuery {
    workspace_path: Option<String>,
}

async fn api_codex_admin_overview(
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
struct CodexCustomizationReq {
    workspace_path: Option<String>,
    kind: String,
    scope: String,
    name: Option<String>,
    content: Option<String>,
}

async fn api_codex_customization_read(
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

async fn api_codex_customization_write(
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

async fn api_codex_customization_delete(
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

async fn api_codex_permissions(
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
struct CodexMcpReq {
    action: String,
    server: Option<crate::codex_admin::CodexMcpServer>,
}

async fn api_codex_mcp(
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
struct CodexPluginReq {
    name: String,
    enabled: bool,
}

async fn api_codex_plugin(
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
struct CodexStorageDeleteReq {
    session_id: String,
}

async fn api_codex_storage_delete(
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

async fn api_screen_snip() -> impl IntoResponse {
    match tokio::task::spawn_blocking(capture_screen_data_url)
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r)
    {
        Ok(data_url) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "dataUrl": data_url })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_clipboard_image() -> impl IntoResponse {
    match tokio::task::spawn_blocking(read_clipboard_image_data_url)
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r)
    {
        Ok(Some((data_url, name))) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "dataUrl": data_url, "name": name })),
        ),
        Ok(None) => (StatusCode::OK, Json(json!({ "ok": false }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
struct TextReq {
    text: String,
}

async fn api_clipboard_copy(Json(req): Json<TextReq>) -> impl IntoResponse {
    match write_clipboard_text(&req.text) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_clipboard_text() -> impl IntoResponse {
    match tokio::task::spawn_blocking(read_clipboard_text)
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r)
    {
        Ok(text) => (StatusCode::OK, Json(json!({ "ok": true, "text": text }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct FocusSessionReq {
    conversation_id: String,
}

async fn api_focus_session(
    State(core): State<AppCore>,
    Json(req): Json<FocusSessionReq>,
) -> impl IntoResponse {
    let target = {
        let g = core.inner.lock().unwrap();
        g.sessions
            .iter()
            .find(|s| s.conversation_id == req.conversation_id)
            .map(|s| (s.process_chain.clone(), s.workspace_path.clone()))
    };
    let Some((chain, ws)) = target else {
        return (
            StatusCode::NOT_FOUND,
            Json(json!({ "ok": false, "error": "Session not found" })),
        );
    };
    match tokio::task::spawn_blocking(move || focus_session_window(&chain, &ws))
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r)
    {
        Ok(msg) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct OpenEditorReq {
    file_path: String,
    line: Option<u32>,
    editor: Option<String>,
    workspace_path: Option<String>,
}

async fn api_open_editor(Json(req): Json<OpenEditorReq>) -> impl IntoResponse {
    match open_in_editor(
        &req.file_path,
        req.line,
        req.editor.as_deref(),
        req.workspace_path.as_deref(),
    ) {
        Ok(msg) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LaunchSessionReq {
    workspace_path: String,
    agent_cli: String,
    initial_prompt: Option<String>,
}

async fn api_launch_session(Json(req): Json<LaunchSessionReq>) -> impl IntoResponse {
    match launch_workspace_session(
        &req.workspace_path,
        &req.agent_cli,
        req.initial_prompt.as_deref(),
    ) {
        Ok(msg) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
struct UrlReq {
    url: String,
}

async fn api_open_url(Json(req): Json<UrlReq>) -> impl IntoResponse {
    match open_url_or_path(&req.url) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct PastSessionsQuery {
    provider: Option<String>,
    workspace_path: Option<String>,
}

fn active_claude_config_dir(core: &AppCore) -> Option<std::path::PathBuf> {
    let settings = core.inner.lock().unwrap().settings.clone();
    crate::agents::claude_cli::resolve_active_claude_config_dir(&settings)
}

async fn api_claude_admin(
    State(core): State<AppCore>,
    Query(q): Query<CodexAdminQuery>,
) -> impl IntoResponse {
    let config_dir = active_claude_config_dir(&core);
    match tokio::task::spawn_blocking(move || {
        crate::claude_admin::inspect_with_workspace(config_dir.as_deref(), q.workspace_path.as_deref())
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

async fn api_claude_customization_read(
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

async fn api_claude_customization_write(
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

async fn api_claude_customization_delete(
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

async fn api_claude_permissions(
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
struct ClaudeMcpReq {
    action: String,
    server: Option<crate::claude_admin::ClaudeMcpServer>,
}

async fn api_claude_mcp(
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
struct ClaudePluginReq {
    name: String,
    enabled: bool,
}

async fn api_claude_plugin(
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
struct ClaudeStorageDeleteReq {
    session_id: String,
}

async fn api_claude_storage_delete(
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
struct ClaudeHooksReq {
    install: bool,
}
async fn api_claude_hooks(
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
async fn api_claude_hooks_preview(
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

async fn api_list_past_cli_sessions(
    State(core): State<AppCore>,
    Query(q): Query<PastSessionsQuery>,
) -> impl IntoResponse {
    let provider = match AgentProvider::parse(q.provider.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            )
        }
    };
    if provider == AgentProvider::CodexCli {
        let (settings, open_ids, metadata) = {
            let g = core.inner.lock().unwrap();
            let ids = g
                .sessions
                .iter()
                .flat_map(|s| {
                    let mut ids = vec![s.conversation_id.clone()];
                    if let Some(id) = &s.cli_conversation_id {
                        ids.push(id.clone());
                    }
                    ids
                })
                .collect::<std::collections::HashSet<_>>();
            (g.settings.clone(), ids, g.chat_metadata.clone())
        };
        let home = crate::agents::codex_cli::resolve_active_codex_home(&settings);
        return match crate::agents::codex_cli::list_past_codex_sessions(
            home,
            q.workspace_path.as_deref(),
        ) {
            Ok(mut sessions) => {
                for session in &mut sessions {
                    session.already_open = open_ids.contains(&session.session_id);
                    if let Some(meta) = metadata.get(&session.session_id) {
                        session.custom_title = meta.custom_title.clone();
                        session.pinned = meta.pinned;
                        session.pinned_at = meta.pinned_at.clone();
                        if let Some(title) = &meta.custom_title {
                            session.title = title.clone();
                        }
                    }
                }
                (
                    StatusCode::OK,
                    Json(json!({ "ok": true, "sessions": sessions })),
                )
            }
            Err(e) => (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            ),
        };
    }
    if provider == AgentProvider::ClaudeCli {
        let (open_ids, metadata) = {
            let g = core.inner.lock().unwrap();
            (
                g.sessions
                    .iter()
                    .flat_map(|s| {
                        let mut ids = vec![s.conversation_id.clone()];
                        if let Some(id) = &s.cli_conversation_id {
                            ids.push(id.clone())
                        }
                        ids
                    })
                    .collect::<std::collections::HashSet<_>>(),
                g.chat_metadata.clone(),
            )
        };
        let settings = core.inner.lock().unwrap().settings.clone();
        let Some(config_dir) =
            crate::agents::claude_cli::resolve_active_claude_config_dir(&settings)
        else {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({"ok":false,"error":"Could not determine the active NOVA Claude profile directory."})),
            );
        };
        return match crate::agents::claude_cli::list_past_claude_sessions(
            Some(config_dir),
            q.workspace_path.as_deref(),
        ) {
            Ok(mut sessions) => {
                for s in &mut sessions {
                    s.already_open = open_ids.contains(&s.session_id);
                    if let Some(m) = metadata.get(&s.session_id) {
                        s.custom_title = m.custom_title.clone();
                        s.pinned = m.pinned;
                        s.pinned_at = m.pinned_at.clone();
                        if let Some(t) = &m.custom_title {
                            s.title = t.clone()
                        }
                    }
                }
                (StatusCode::OK, Json(json!({"ok":true,"sessions":sessions})))
            }
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok":false,"error":e}))),
        };
    }
    if provider != AgentProvider::Agy {
        return (StatusCode::OK, Json(json!({ "ok": true, "sessions": [] })));
    }
    match core
        .list_past_agy_sessions(q.workspace_path.as_deref())
        .await
    {
        Ok(sessions) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "sessions": sessions })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct OpenPastSessionReq {
    provider: Option<String>,
    session_id: String,
    workspace_path: String,
    title: Option<String>,
}

async fn api_open_past_cli_session(
    State(core): State<AppCore>,
    Json(req): Json<OpenPastSessionReq>,
) -> impl IntoResponse {
    if matches!(
        AgentProvider::parse(req.provider.as_deref()),
        Ok(AgentProvider::CodexCli)
    ) {
        let settings = core.inner.lock().unwrap().settings.clone();
        let home = crate::agents::codex_cli::resolve_active_codex_home(&settings);
        let sessions = match crate::agents::codex_cli::list_past_codex_sessions(home, None) {
            Ok(sessions) => sessions,
            Err(e) => {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": e })),
                )
            }
        };
        let Some(session) = sessions.iter().find(|s| s.session_id == req.session_id) else {
            return (
                StatusCode::NOT_FOUND,
                Json(
                    json!({ "ok": false, "error": "Codex session not found in the active profile." }),
                ),
            );
        };
        return match core.open_past_codex_session(
            &session.session_id,
            &session.cwd,
            req.title.as_deref(),
        ) {
            Ok(session) => (
                StatusCode::OK,
                Json(json!({ "ok": true, "session": session })),
            ),
            Err(e) => (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            ),
        };
    }
    if matches!(
        AgentProvider::parse(req.provider.as_deref()),
        Ok(AgentProvider::ClaudeCli)
    ) {
        let settings = core.inner.lock().unwrap().settings.clone();
        let Some(config_dir) =
            crate::agents::claude_cli::resolve_active_claude_config_dir(&settings)
        else {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({"ok":false,"error":"Could not determine the active NOVA Claude profile directory."})),
            );
        };
        let sessions = match crate::agents::claude_cli::list_past_claude_sessions(Some(config_dir), None) {
            Ok(s) => s,
            Err(e) => return (StatusCode::BAD_REQUEST, Json(json!({"ok":false,"error":e}))),
        };
        let Some(session) = sessions.iter().find(|s| s.session_id == req.session_id) else {
            return (
                StatusCode::NOT_FOUND,
                Json(json!({"ok":false,"error":"Claude session not found."})),
            );
        };
        return match core.open_past_claude_session(
            &session.session_id,
            &session.cwd,
            req.title.as_deref(),
        ) {
            Ok(s) => (StatusCode::OK, Json(json!({"ok":true,"session":s}))),
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok":false,"error":e}))),
        };
    }
    match core.open_past_agy_session(&req.session_id, &req.workspace_path, req.title.as_deref()) {
        Ok(session) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "session": session })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ForkSessionReq {
    provider: Option<String>,
    session_id: String,
    workspace_path: Option<String>,
}

async fn api_fork_cli_session(
    State(core): State<AppCore>,
    Json(req): Json<ForkSessionReq>,
) -> impl IntoResponse {
    let provider = match AgentProvider::parse(req.provider.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            );
        }
    };
    let ws = req.workspace_path.as_deref().unwrap_or("");
    let res = match provider {
        AgentProvider::Agy => core.fork_agy_session(&req.session_id, ws).await,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli => {
            core.fork_cli_session(provider, &req.session_id, ws)
        }
    };
    match res {
        Ok(session) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "session": session })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct UpdatePastSessionMetaReq {
    session_id: String,
    custom_title: Option<String>,
    pinned: Option<bool>,
}

async fn api_update_past_cli_session_meta(
    State(core): State<AppCore>,
    Json(req): Json<UpdatePastSessionMetaReq>,
) -> impl IntoResponse {
    match core.update_chat_metadata(&req.session_id, req.custom_title.as_deref(), req.pinned) {
        Ok(meta) => (StatusCode::OK, Json(json!({ "ok": true, "meta": meta }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DeletePastSessionsReq {
    provider: Option<String>,
    session_ids: Vec<String>,
}

async fn api_delete_past_cli_sessions(
    State(core): State<AppCore>,
    Json(req): Json<DeletePastSessionsReq>,
) -> impl IntoResponse {
    let provider = match AgentProvider::parse(req.provider.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            );
        }
    };

    let mut unique_ids = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for raw in req.session_ids {
        let trimmed = raw.trim().to_string();
        if !trimmed.is_empty() && seen.insert(trimmed.clone()) {
            unique_ids.push(trimmed);
        }
    }
    if unique_ids.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "No sessions specified." })),
        );
    }

    let running = core.running_session_ids();
    let mut deletable_ids = Vec::new();
    let mut failed: Vec<(String, String)> = Vec::new();
    for id in unique_ids {
        if running.contains(&id) {
            failed.push((id, "Stop this running chat before deleting it.".into()));
        } else {
            deletable_ids.push(id);
        }
    }

    if deletable_ids.is_empty() {
        let failed_json = failed
            .iter()
            .map(|(id, err)| json!({ "sessionId": id, "error": err }))
            .collect::<Vec<_>>();
        return (
            StatusCode::CONFLICT,
            Json(json!({
                "ok": false,
                "deletedIds": [],
                "failed": failed_json,
                "error": "Stop the running chat before deleting it.",
            })),
        );
    }

    let mut deleted: Vec<String> = Vec::new();
    match provider {
        AgentProvider::Agy => match delete_agy_conversations(&deletable_ids).await {
            Ok((del, fail)) => {
                deleted.extend(del);
                failed.extend(fail);
            }
            Err(err) => {
                for id in deletable_ids {
                    failed.push((id, err.clone()));
                }
            }
        },
        AgentProvider::CodexCli => {
            let home = {
                let settings = core.inner.lock().unwrap().settings.clone();
                crate::agents::codex_cli::resolve_active_codex_home(&settings)
            };
            for id in deletable_ids {
                match crate::codex_admin::remove_storage_session(home.as_deref(), &id) {
                    Ok(()) => deleted.push(id),
                    Err(err) if err.to_ascii_lowercase().contains("not found") => {
                        deleted.push(id);
                    }
                    Err(err) => failed.push((id, err)),
                }
            }
        }
        AgentProvider::ClaudeCli => {
            let config_dir = {
                let settings = core.inner.lock().unwrap().settings.clone();
                crate::agents::claude_cli::resolve_active_claude_config_dir(&settings)
            };
            let Some(cfg) = config_dir else {
                for id in deletable_ids {
                    failed.push((
                        id,
                        "Could not determine the active NOVA Claude profile directory.".into(),
                    ));
                }
                let failed_json = failed
                    .iter()
                    .map(|(id, err)| json!({ "sessionId": id, "error": err }))
                    .collect::<Vec<_>>();
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({
                        "ok": false,
                        "deletedIds": [],
                        "failed": failed_json,
                        "error": "Could not determine the active NOVA Claude profile directory.",
                    })),
                );
            };
            for id in deletable_ids {
                match crate::claude_admin::remove_storage_session(Some(&cfg), &id) {
                    Ok(()) => deleted.push(id),
                    Err(err) if err.to_ascii_lowercase().contains("not found") => {
                        deleted.push(id);
                    }
                    Err(err) => failed.push((id, err)),
                }
            }
        }
    }

    if !deleted.is_empty() {
        core.purge_deleted_sessions(&deleted);
    }

    let failed_json = failed
        .iter()
        .map(|(id, err)| json!({ "sessionId": id, "error": err }))
        .collect::<Vec<_>>();

    if !deleted.is_empty() {
        (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "deletedIds": deleted,
                "failed": failed_json,
            })),
        )
    } else {
        let first_error = failed
            .first()
            .map(|(_, e)| e.clone())
            .unwrap_or_else(|| "Failed to delete selected sessions.".into());
        (
            StatusCode::BAD_REQUEST,
            Json(json!({
                "ok": false,
                "deletedIds": [],
                "failed": failed_json,
                "error": first_error,
            })),
        )
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct WorkspaceFilesQuery {
    workspace_path: String,
    q: Option<String>,
    limit: Option<usize>,
}

async fn api_workspace_files(Query(q): Query<WorkspaceFilesQuery>) -> impl IntoResponse {
    let ws = q.workspace_path;
    let query = q.q.unwrap_or_default();
    let limit = q.limit.unwrap_or(24);
    match tokio::task::spawn_blocking(move || search_workspace_files(&ws, &query, limit)).await {
        Ok(Ok(files)) => (StatusCode::OK, Json(json!({ "ok": true, "files": files }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("File search task failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct WorkspaceExecReq {
    workspace_path: String,
    command: String,
}

async fn api_workspace_exec(Json(req): Json<WorkspaceExecReq>) -> impl IntoResponse {
    match exec_workspace_shell_command(&req.workspace_path, &req.command).await {
        Ok(res) => (StatusCode::OK, Json(json!({ "ok": true, "result": res }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyAdminQuery {
    workspace_path: Option<String>,
}

async fn api_agy_admin_overview(
    State(core): State<AppCore>,
    Query(q): Query<AgyAdminQuery>,
) -> impl IntoResponse {
    let had_tier = cached_account_tier().is_some();
    let overview = inspect_agy_admin_overview(q.workspace_path.as_deref()).await;
    if !had_tier && overview.account_tier.is_some() {
        core.broadcast_snapshot(None);
    }
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "overview": overview })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentWorkspaceSkillsQuery {
    provider: Option<String>,
    workspace_path: Option<String>,
}

async fn api_agent_workspace_skills(
    State(core): State<AppCore>,
    Query(q): Query<AgentWorkspaceSkillsQuery>,
) -> impl IntoResponse {
    let provider = match AgentProvider::parse(q.provider.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            )
        }
    };
    let ws = q.workspace_path.unwrap_or_default().trim().to_string();
    let settings = core.inner.lock().unwrap().settings.clone();
    let (skills, custom_agents) = tokio::task::spawn_blocking(move || match provider {
        AgentProvider::Agy => {
            let skills = if ws.is_empty() {
                crate::agy_admin::preload_installed_agy_skills()
            } else {
                collect_workspace_agy_skills(std::path::Path::new(&ws))
            };
            let agents = crate::agents::adapter_for(AgentProvider::Agy).custom_agents();
            (skills, agents)
        }
        AgentProvider::CodexCli => {
            let home = crate::agents::codex_cli::resolve_active_codex_home(&settings);
            let mut skills = Vec::new();
            let mut agents = Vec::new();
            let mut seen_skills = std::collections::BTreeSet::new();
            let ws_arg = (!ws.is_empty()).then_some(ws.as_str());
            if let Ok(ov) = crate::codex_admin::inspect(home.as_deref(), ws_arg) {
                for entry in ov.skills {
                    let raw_name = entry
                        .customization_name
                        .unwrap_or(entry.name)
                        .trim_end_matches(".md")
                        .to_string();
                    let slash = if raw_name.starts_with('/') {
                        raw_name
                    } else {
                        format!("/{raw_name}")
                    };
                    if seen_skills.insert(slash.clone()) {
                        skills.push(crate::models::SlashCommandItem {
                            name: slash,
                            description: format!("Codex skill ({})", entry.scope),
                        });
                    }
                }
                for entry in ov.agents {
                    let a = entry
                        .customization_name
                        .unwrap_or(entry.name)
                        .trim_end_matches(".md")
                        .to_string();
                    if !a.is_empty() && !agents.contains(&a) {
                        agents.push(a);
                    }
                }
            }
            (skills, agents)
        }
        AgentProvider::ClaudeCli => {
            let dir = crate::agents::claude_cli::resolve_active_claude_config_dir(&settings);
            let ws_arg = (!ws.is_empty()).then_some(ws.as_str());
            let ws_path = (!ws.is_empty()).then(|| std::path::PathBuf::from(&ws));
            let skills =
                crate::claude_admin::collect_workspace_skills(dir.as_deref(), ws_arg);
            let agents = crate::agents::claude_cli::custom_agents_in(
                dir.as_deref(),
                ws_path.as_deref(),
            );
            (skills, agents)
        }
    })
    .await
    .unwrap_or_default();
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "skills": skills, "customAgents": custom_agents })),
    )
}

async fn api_agy_workspace_skills(Query(q): Query<AgyAdminQuery>) -> impl IntoResponse {
    let ws = q.workspace_path.unwrap_or_default();
    let trimmed = ws.trim().to_string();
    let skills = tokio::task::spawn_blocking(move || {
        if trimmed.is_empty() {
            crate::agy_admin::preload_installed_agy_skills()
        } else {
            collect_workspace_agy_skills(std::path::Path::new(&trimmed))
        }
    })
    .await
    .unwrap_or_default();
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "skills": skills })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyPermMutateReq {
    #[serde(default)]
    scope: Option<String>,
    action: String,
    list: String,
    rule: String,
}

async fn api_agy_permissions_mutate(Json(req): Json<AgyPermMutateReq>) -> impl IntoResponse {
    match mutate_agy_permission_rule(
        req.scope.as_deref().unwrap_or("cli"),
        &req.action,
        &req.list,
        &req.rule,
    ) {
        Ok(permissions) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "permissions": permissions })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyCliSettingsReq {
    action: String,
    path: Option<String>,
    enabled: Option<bool>,
    orchestrator_planner: Option<String>,
    orchestrator_executor: Option<String>,
    custom_model: Option<AgyCustomModelEntry>,
    model_id: Option<String>,
    cli_model: Option<String>,
    color_scheme: Option<String>,
    editor_mode: Option<String>,
}

async fn api_agy_cli_settings(
    State(core): State<AppCore>,
    Json(req): Json<AgyCliSettingsReq>,
) -> impl IntoResponse {
    let result = match req.action.as_str() {
        "add_trusted" => mutate_agy_cli_trusted_workspace("add", req.path.as_deref().unwrap_or("")),
        "remove_trusted" => {
            mutate_agy_cli_trusted_workspace("remove", req.path.as_deref().unwrap_or(""))
        }
        "set_telemetry" => set_agy_cli_telemetry(req.enabled.unwrap_or(false)),
        "set_orchestrator" => {
            match crate::agy_admin::set_agy_cli_orchestrator(
                req.orchestrator_planner.as_deref(),
                req.orchestrator_executor.as_deref(),
            ) {
                Ok(changed) => {
                    if changed {
                        let _ = core.reset_agy_workers().await;
                    }
                    core.broadcast_snapshot(None);
                    Ok(crate::agy_admin::read_agy_cli_permissions())
                }
                Err(e) => Err(e),
            }
        }
        "upsert_custom_model" => match req.custom_model {
            Some(entry) => upsert_agy_custom_model(entry),
            None => Err("Custom model payload is required".to_string()),
        },
        "remove_custom_model" => remove_agy_custom_model(req.model_id.as_deref().unwrap_or("")),
        "set_cli_model" => set_agy_cli_default_model(req.cli_model.as_deref()),
        "set_tui_prefs" => {
            set_agy_cli_tui_prefs(req.color_scheme.as_deref(), req.editor_mode.as_deref())
        }
        other => Err(format!("Unsupported CLI settings action: {other}")),
    };
    match result {
        Ok(permissions) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "permissions": permissions })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyPluginToggleReq {
    name: String,
    enable: bool,
    workspace_path: Option<String>,
}

async fn api_agy_plugin_toggle(
    State(core): State<AppCore>,
    Json(req): Json<AgyPluginToggleReq>,
) -> impl IntoResponse {
    match toggle_agy_plugin(&req.name, req.enable, req.workspace_path.as_deref()).await {
        Ok(overview) => {
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyPluginManageReq {
    action: String,
    target: String,
    marketplace: Option<String>,
    workspace_path: Option<String>,
}

async fn api_agy_plugin_manage(
    State(core): State<AppCore>,
    Json(req): Json<AgyPluginManageReq>,
) -> impl IntoResponse {
    match manage_agy_plugin_with_marketplace(
        &req.action,
        &req.target,
        req.marketplace.as_deref(),
        req.workspace_path.as_deref(),
    )
    .await
    {
        Ok((output, overview)) => {
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "output": output, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyMcpManageReq {
    action: String,
    name: String,
    command_or_url: Option<String>,
    #[serde(default)]
    args: Vec<String>,
    #[serde(default)]
    env: Vec<String>,
    #[serde(default)]
    headers: Vec<String>,
    workspace_path: Option<String>,
}

async fn api_agy_mcp_manage(Json(req): Json<AgyMcpManageReq>) -> impl IntoResponse {
    match manage_agy_mcp(
        &req.action,
        &req.name,
        req.command_or_url.as_deref(),
        &req.args,
        &req.env,
        &req.headers,
        req.workspace_path.as_deref(),
    )
    .await
    {
        Ok(overview) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "overview": overview })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyCustomizationReadReq {
    file_path: String,
    workspace_path: Option<String>,
}

async fn api_agy_customization_read(Json(req): Json<AgyCustomizationReadReq>) -> impl IntoResponse {
    match read_customization_file(&req.file_path, req.workspace_path.as_deref()) {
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

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyCustomizationWriteReq {
    file_path: String,
    content: String,
    workspace_path: Option<String>,
}

async fn api_agy_customization_write(
    State(core): State<AppCore>,
    Json(req): Json<AgyCustomizationWriteReq>,
) -> impl IntoResponse {
    match write_customization_file(&req.file_path, &req.content, req.workspace_path.as_deref()) {
        Ok(()) => {
            let overview = inspect_agy_admin_overview(req.workspace_path.as_deref()).await;
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_customization_delete(
    State(core): State<AppCore>,
    Json(req): Json<AgyCustomizationReadReq>,
) -> impl IntoResponse {
    match delete_customization_file(&req.file_path, req.workspace_path.as_deref()) {
        Ok(()) => {
            let overview = inspect_agy_admin_overview(req.workspace_path.as_deref()).await;
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyCreateNamedCustomizationReq {
    scope: String,
    workspace_path: Option<String>,
    name: String,
    #[serde(default)]
    description: String,
    #[serde(default)]
    body: String,
}

async fn api_agy_skill_create(
    State(core): State<AppCore>,
    Json(req): Json<AgyCreateNamedCustomizationReq>,
) -> impl IntoResponse {
    match create_agy_skill(
        &req.scope,
        req.workspace_path.as_deref(),
        &req.name,
        &req.description,
        &req.body,
    ) {
        Ok(file_path) => {
            let overview = inspect_agy_admin_overview(req.workspace_path.as_deref()).await;
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "filePath": file_path, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_agent_create(
    State(core): State<AppCore>,
    Json(req): Json<AgyCreateNamedCustomizationReq>,
) -> impl IntoResponse {
    match create_agy_custom_agent(
        &req.scope,
        req.workspace_path.as_deref(),
        &req.name,
        &req.description,
        &req.body,
    ) {
        Ok(file_path) => {
            let _ = tokio::task::spawn_blocking(refresh_cached_custom_agents_from_cli).await;
            let overview = inspect_agy_admin_overview(req.workspace_path.as_deref()).await;
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "filePath": file_path, "overview": overview })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyConversationsManageReq {
    action: String,
    older_than: Option<String>,
    keep_recent: Option<u32>,
    #[serde(default)]
    dry_run: bool,
    #[serde(default)]
    ids: Vec<String>,
}

async fn api_agy_conversations_manage(
    Json(req): Json<AgyConversationsManageReq>,
) -> impl IntoResponse {
    match run_agy_conversations_action(
        &req.action,
        req.older_than.as_deref(),
        req.keep_recent,
        req.dry_run,
        &req.ids,
    )
    .await
    {
        Ok((output, conversations)) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "output": output, "conversations": conversations })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyRemoteControlReq {
    action: String,
    name: Option<String>,
    #[serde(default)]
    session_scoped: bool,
}

async fn api_agy_remote_control(Json(req): Json<AgyRemoteControlReq>) -> impl IntoResponse {
    match manage_agy_remote_control(&req.action, req.name.as_deref(), req.session_scoped).await {
        Ok((output, remote_control)) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "output": output, "remoteControl": remote_control })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_update(State(core): State<AppCore>) -> impl IntoResponse {
    match run_agy_cli_update().await {
        Ok((output, version)) => {
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "output": output, "version": version })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_desktop_policies_update(
    State(core): State<AppCore>,
    Json(patch): Json<AgyDesktopPolicyPatch>,
) -> impl IntoResponse {
    match update_agy_desktop_policies(&patch) {
        Ok(desktop_policies) => {
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "desktopPolicies": desktop_policies })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyHookToggleReq {
    name: String,
    enabled: bool,
}

async fn api_agy_hook_group_toggle(
    State(core): State<AppCore>,
    Json(req): Json<AgyHookToggleReq>,
) -> impl IntoResponse {
    match toggle_agy_hook_group(&req.name, req.enabled) {
        Ok(hook_groups) => {
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "hookGroups": hook_groups })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyOpsReq {
    action: String,
    addr: Option<String>,
}

async fn api_agy_ops(Json(req): Json<AgyOpsReq>) -> impl IntoResponse {
    match req.action.as_str() {
        "changelog" => match read_agy_changelog().await {
            Ok(output) => (StatusCode::OK, Json(json!({ "ok": true, "output": output }))),
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({ "ok": false, "error": e }))),
        },
        "install" => match run_agy_install().await {
            Ok(output) => (StatusCode::OK, Json(json!({ "ok": true, "output": output }))),
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({ "ok": false, "error": e }))),
        },
        "mic_serve_start" => match start_agy_mic_serve(req.addr.as_deref()) {
            Ok(mic_serve) => (
                StatusCode::OK,
                Json(json!({ "ok": true, "micServe": mic_serve })),
            ),
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({ "ok": false, "error": e }))),
        },
        "mic_serve_stop" => {
            let mic_serve = stop_agy_mic_serve();
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "micServe": mic_serve })),
            )
        }
        "mic_serve_status" => {
            let mic_serve = get_agy_mic_serve_status();
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "micServe": mic_serve })),
            )
        }
        other => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": format!("Unsupported AGY ops action: {other}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyBtwReq {
    workspace_path: Option<String>,
    conversation_id: Option<String>,
    question: String,
}

async fn api_agy_btw(Json(req): Json<AgyBtwReq>) -> impl IntoResponse {
    match ask_agy_btw(
        req.workspace_path.as_deref(),
        req.conversation_id.as_deref(),
        &req.question,
    )
    .await
    {
        Ok(answer) => (StatusCode::OK, Json(json!({ "ok": true, "answer": answer }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_login_start(State(core): State<AppCore>) -> impl IntoResponse {
    match start_agy_acp_login().await {
        Ok(AgyLoginStartOutcome::AwaitingCode { auth_url }) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "status": "awaiting_code",
                "authUrl": auth_url,
            })),
        ),
        Ok(AgyLoginStartOutcome::Completed {
            message,
            detected_email,
        }) => {
            crate::agents::agy::clear_agy_auth_required();
            let (recycled, active_skipped) = core.reset_agy_workers().await;
            crate::agents::clear_usage_cache(AgentProvider::Agy);
            let _ = warm_agy_cli_metadata_async().await;
            let overview = inspect_agy_admin_overview(None).await;
            core.broadcast_snapshot(None);
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "status": "completed",
                    "message": message,
                    "detectedEmail": detected_email,
                    "recycledWorkers": recycled,
                    "activeSkipped": active_skipped,
                    "overview": overview,
                })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgyLoginCompleteReq {
    code_or_url: String,
}

async fn api_agy_login_complete(
    State(core): State<AppCore>,
    Json(req): Json<AgyLoginCompleteReq>,
) -> impl IntoResponse {
    match complete_agy_acp_login(&req.code_or_url).await {
        Ok(outcome) => {
            crate::agents::agy::clear_agy_auth_required();
            let (recycled, active_skipped) = core.reset_agy_workers().await;
            crate::agents::clear_usage_cache(AgentProvider::Agy);
            let _ = warm_agy_cli_metadata_async().await;
            let overview = inspect_agy_admin_overview(None).await;
            core.broadcast_snapshot(None);
            let message = match overview.account_tier.as_deref() {
                Some(t) => format!("Signed in with Google ({t})."),
                None => outcome.message,
            };
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "message": message,
                    "detectedEmail": outcome.detected_email,
                    "recycledWorkers": recycled,
                    "activeSkipped": active_skipped,
                    "overview": overview,
                })),
            )
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

async fn api_agy_login_cancel() -> impl IntoResponse {
    let cancelled = cancel_agy_acp_login().await;
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "cancelled": cancelled })),
    )
}

async fn api_agy_workers_reset(State(core): State<AppCore>) -> impl IntoResponse {
    crate::agents::agy::clear_agy_auth_required();
    let (recycled, active_skipped) = core.reset_agy_workers().await;
    crate::agents::clear_usage_cache(AgentProvider::Agy);
    let _ = probe_agy_account_tier().await;
    core.broadcast_snapshot(None);
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "recycledWorkers": recycled,
            "activeSkipped": active_skipped,
        })),
    )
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
        let _ = sender.send(Message::Text(txt.into())).await;
    }

    let send_task = tokio::spawn(async move {
        while let Ok(ev) = rx.recv().await {
            if let Ok(txt) = serde_json::to_string(&ev) {
                if sender.send(Message::Text(txt.into())).await.is_err() {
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
