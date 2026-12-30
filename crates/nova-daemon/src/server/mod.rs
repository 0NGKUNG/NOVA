mod sessions;
use sessions::*;

mod agy;

mod calendar;

mod capture;

mod chat;

mod voice;

mod http;

mod knowledge;

mod monitor;

mod recorder;

mod system;

mod workspace;

pub(crate) use recorder::shutdown_recorder;
pub(crate) use system::{invalidate_capabilities_cache, shutdown_viz};
pub(crate) use voice::shutdown_wakeword;

use http::err_response;

use crate::agents::AgentProvider;

use crate::agy_admin::delete_agy_conversations;

use crate::models::{ApprovalRule, NormalizedHookEnvelope, NovaSettings};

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
        "http://127.0.0.1:47920"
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

    let ipc_token = crate::lock_unpoisoned(&core.inner).ipc_token.clone();

    // 1. Strict Origin check on every browser request (blocks cross-site localhost CSRF / drive-by attacks)
    if let Some(origin_hdr) = req.headers().get(ORIGIN) {
        let origin_str = origin_hdr.to_str().unwrap_or_default();
        if !is_trusted_origin(origin_str) {
            return err_response(
                StatusCode::FORBIDDEN,
                "Untrusted Origin blocked by NOVA security policy",
            )
            .into_response();
        }
    }

    // Allow CORS preflight OPTIONS from verified trusted origins
    if req.method() == Method::OPTIONS {
        return next.run(req).await;
    }

    // Safe unauthenticated liveness check
    if path == "/api/health" {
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

pub(crate) fn build_http_router(core: AppCore) -> Router {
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
            "/settings/gemini-pool",
            get(chat::api_get_gemini_pool).post(chat::api_mutate_gemini_pool),
        )
        .route(
            "/settings/voice-config",
            get(chat::api_get_voice_config).post(chat::api_save_voice_config),
        )
        .route("/system/capabilities", get(system::api_system_capabilities))
        .route("/system/hypr/monitors", get(system::api_hypr_monitors))
        .route("/system/hypr/clients", get(system::api_hypr_clients))
        .route("/system/hypr/devices", get(system::api_hypr_devices))
        .route("/system/hypr/dispatch", post(system::api_hypr_dispatch))
        .route(
            "/system/brightness",
            get(system::api_brightness_get).post(system::api_brightness_set),
        )
        .route(
            "/system/power-saver",
            get(system::api_power_saver_get).post(system::api_power_saver_set),
        )
        .route(
            "/system/inhibit",
            get(system::api_inhibit_get).post(system::api_inhibit_set),
        )
        .route("/system/notify", post(system::api_notify))
        .route("/system/wifi/rescan", post(system::api_wifi_rescan))
        .route("/system/wifi/connect", post(system::api_wifi_connect))
        .route("/system/wifi/disconnect", post(system::api_wifi_disconnect))
        .route("/system/wifi/forget", post(system::api_wifi_forget))
        .route(
            "/system/bluetooth/action",
            post(system::api_bluetooth_action),
        )
        .route("/system/nvme-smart", get(system::api_nvme_smart))
        .route(
            "/system/night-light",
            get(system::api_night_light_get).post(system::api_night_light_set),
        )
        .route("/system/clipboard", get(system::api_clipboard_list))
        .route(
            "/system/clipboard/copy",
            post(system::api_clipboard_copy_native),
        )
        .route("/system/clipboard/pin", post(system::api_clipboard_pin))
        .route(
            "/system/clipboard/delete",
            post(system::api_clipboard_delete),
        )
        .route("/system/clipboard/clear", post(system::api_clipboard_clear))
        .route("/system/shortcuts", get(system::api_shortcuts_list))
        .route(
            "/system/shortcuts/rebind",
            post(system::api_shortcuts_rebind),
        )
        .route("/system/shortcuts/add", post(system::api_shortcuts_add))
        .route(
            "/system/shortcuts/delete",
            post(system::api_shortcuts_delete),
        )
        .route("/system/media/crop-art", post(system::api_media_crop_art))
        .route("/system/wallpaper", get(system::api_wallpaper_get))
        .route("/system/audio/devices", get(system::api_audio_devices_get))
        .route("/system/audio/default", post(system::api_audio_default_set))
        .route(
            "/system/viz",
            get(system::api_viz_status).post(system::api_viz_set),
        )
        .route("/system/wallpaper/set", post(system::api_wallpaper_set))
        .route(
            "/system/wallpaper/rescan",
            post(system::api_wallpaper_rescan),
        )
        .route(
            "/system/wallpaper/import",
            post(system::api_wallpaper_import),
        )
        .route("/capture/screenshot", post(capture::api_capture_screenshot))
        .route("/capture/record/status", get(recorder::api_record_status))
        .route("/capture/record/start", post(recorder::api_record_start))
        .route("/capture/record/stop", post(recorder::api_record_stop))
        .route(
            "/capture/file-attachment",
            post(capture::api_capture_file_attachment),
        )
        .route("/monitor/ingest", post(monitor::api_monitor_ingest))
        .route("/knowledge", get(knowledge::api_knowledge))
        .route("/computer-use/status", get(api_computer_use_status))
        .route("/computer-use/stop", post(api_computer_use_stop))
        .route("/computer-use/resume", post(api_computer_use_resume))
        .route("/monitor/history", get(monitor::api_monitor_history))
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
        .route("/chat/command", post(voice::api_chat_command))
        .route("/chat/memory", get(voice::api_chat_memory_get))
        .route(
            "/chat/memory/remember",
            post(voice::api_chat_memory_remember),
        )
        .route("/chat/memory/forget", post(voice::api_chat_memory_forget))
        .route("/chat/memory/clear", post(voice::api_chat_memory_clear))
        .route("/chat/memory/extract", post(voice::api_chat_memory_extract))
        .route("/chat/tts", post(voice::api_chat_tts))
        .route("/chat/tts/stop", post(voice::api_chat_tts_stop))
        .route("/chat/live/start", post(voice::api_chat_live_start))
        .route("/chat/live/toggle", post(voice::api_chat_live_toggle))
        .route("/chat/live/send-text", post(voice::api_chat_live_send_text))
        .route("/chat/live/stop", post(voice::api_chat_live_stop))
        .route("/chat/live/preview", post(voice::api_chat_live_preview))
        .route("/chat/live/token", post(voice::api_chat_live_token))
        .route("/chat/voice/status", get(voice::api_voice_status))
        .route(
            "/chat/voice/modes",
            get(voice::api_voice_modes_list).post(voice::api_voice_modes_upsert),
        )
        .route(
            "/chat/voice/modes/delete",
            post(voice::api_voice_modes_delete),
        )
        .route("/chat/voice/mode", post(voice::api_voice_set_mode))
        .route("/chat/voice/auto-speak", post(voice::api_voice_auto_speak))
        .route("/chat/voice/start", post(voice::api_voice_record_start))
        .route("/chat/voice/stop", post(voice::api_voice_record_stop))
        .route("/chat/voice/toggle", post(voice::api_voice_record_toggle))
        .route("/chat/voice/cancel", post(voice::api_voice_cancel))
        .route("/chat/voice/process", post(voice::api_voice_process))
        .route(
            "/chat/wakeword",
            get(voice::api_wakeword_status).post(voice::api_wakeword_set),
        )
        .route("/notch/context", post(voice::api_notch_context))
        .route("/agent-usage/refresh", post(agy::api_refresh_agent_usage))
        .route("/agent/sessions", get(api_list_past_cli_sessions))
        .route("/agent/sessions/open", post(api_open_past_cli_session))
        .route("/agent/sessions/fork", post(api_fork_cli_session))
        .route(
            "/agent/sessions/meta",
            post(api_update_past_cli_session_meta),
        )
        .route("/agent/sessions/delete", post(api_delete_past_cli_sessions))
        .route("/agy/admin", get(agy::api_agy_admin_overview))
        .route(
            "/agent/workspace-skills",
            get(agy::api_agent_workspace_skills),
        )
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
        .route("/workspace/launch", post(workspace::api_launch_session))
        .route("/workspace/open-url", post(workspace::api_open_url));

    Router::new()
        .nest("/api", api)
        .route("/ws", get(ws_handler))
        .layer(middleware::from_fn_with_state(core.clone(), security_gate))
        .layer(DefaultBodyLimit::max(32 * 1024 * 1024))
        .layer(cors)
        .with_state(core)
}

async fn shutdown_signal(events_tx: tokio::sync::broadcast::Sender<Value>) {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    let terminate = async {
        match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            Ok(mut sig) => {
                let _ = sig.recv().await;
            }
            Err(_) => std::future::pending::<()>().await,
        }
    };
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        _ = ctrl_c => {}
        _ = terminate => {}
    }
    // Wake permanent /api/events and /ws streams so axum graceful shutdown completes immediately.
    let _ = events_tx.send(json!({ "type": "_shutdown" }));
}

pub async fn start_core_http_server(
    core: AppCore,
    prebound_listener: Option<std::net::TcpListener>,
) {
    let events_tx = core.events_tx.clone();
    let app = build_http_router(core);

    if let Some(std_listener) = prebound_listener {
        let _ = std_listener.set_nonblocking(true);
        if let Ok(listener) = tokio::net::TcpListener::from_std(std_listener) {
            let _ = axum::serve(listener, app)
                .with_graceful_shutdown(shutdown_signal(events_tx))
                .await;
            return;
        }
    }

    let addr = SocketAddr::from(([127, 0, 0, 1], CORE_PORT));
    if let Ok(listener) = tokio::net::TcpListener::bind(addr).await {
        let _ = axum::serve(listener, app)
            .with_graceful_shutdown(shutdown_signal(events_tx))
            .await;
    }
}

async fn api_health() -> Json<Value> {
    Json(json!({ "ok": true, "service": "nova-core", "port": CORE_PORT }))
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
    crate::lock_unpoisoned(&core.inner)
        .approval_rules
        .insert(0, rule);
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
    crate::lock_unpoisoned(&core.inner).settings = settings;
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

    let mut send_task = tokio::spawn(async move {
        while let Ok(ev) = rx.recv().await {
            if ev.get("type").and_then(Value::as_str) == Some("_shutdown") {
                let _ = sender.send(Message::Close(None)).await;
                return;
            }
            let frames = expand_broadcast_event(&core, ev, false);
            for frame in frames {
                if let Ok(txt) = serde_json::to_string(&frame) {
                    if sender.send(Message::Text(txt)).await.is_err() {
                        return;
                    }
                }
            }
        }
    });

    loop {
        tokio::select! {
            _ = &mut send_task => break,
            msg = receiver.next() => {
                match msg {
                    Some(Ok(Message::Close(_))) | None => break,
                    Some(Ok(_)) => {}
                    Some(Err(_)) => break,
                }
            }
        }
    }

    send_task.abort();
}

#[derive(Deserialize)]
struct EventsQuery {
    #[serde(default)]
    compact: Option<String>,
}

fn is_compact_param(v: &Option<String>) -> bool {
    matches!(v.as_deref(), Some("1") | Some("true") | Some("yes"))
}

const COMPACT_TRUNC_SUFFIX: &str = "\n… (truncated in compact stream)";
const COMPACT_HIST_DIFF_CHARS: usize = 4096;
const COMPACT_HIST_DETAIL_CHARS: usize = 1500;

fn truncate_str_chars(s: &str, max_chars: usize, suffix: &str) -> Option<String> {
    let mut chars = s.chars();
    let end = chars
        .by_ref()
        .take(max_chars)
        .fold(0usize, |acc, c| acc + c.len_utf8());
    chars.next()?;
    let mut out = String::with_capacity(end + suffix.len());
    out.push_str(&s[..end]);
    out.push_str(suffix);
    Some(out)
}

fn strip_diff_server_fields(diff: &mut serde_json::Value) {
    if let Some(obj) = diff.as_object_mut() {
        obj.remove("undoTarget");
        obj.remove("undoReplacement");
    }
}

fn expand_broadcast_event(core: &AppCore, ev: Value, compact: bool) -> Vec<Value> {
    if ev.get("type").and_then(Value::as_str) == Some("_snapshot_dirty") {
        let sound = ev.get("sound").cloned().unwrap_or(Value::Null);
        let snap = core.snapshot();
        let approvals_ev = json!({
            "type": "approvals",
            "pendingApprovals": snap.pending_approvals,
            "pendingQuestions": snap.pending_questions
        });
        let mut snap_ev = json!({
            "type": "snapshot",
            "sound": sound,
            "data": snap
        });
        if compact {
            snap_ev = compact_event_value(snap_ev);
        }
        return vec![approvals_ev, snap_ev];
    }
    vec![if compact { compact_event_value(ev) } else { ev }]
}

fn compact_event_value(mut ev: serde_json::Value) -> serde_json::Value {
    if ev.get("type").and_then(|v| v.as_str()) != Some("snapshot") {
        return ev;
    }
    if let Some(sessions) = ev
        .get_mut("data")
        .and_then(|d| d.get_mut("sessions"))
        .and_then(|s| s.as_array_mut())
    {
        for sess in sessions.iter_mut() {
            let is_nova = sess
                .get("createdByNova")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            if !is_nova {
                if let Some(obj) = sess.as_object_mut() {
                    for arr_key in [
                        "turns",
                        "steps",
                        "diffs",
                        "focusGroups",
                        "planSteps",
                        "questionExchanges",
                        "artifacts",
                        "subagents",
                        "availableCommands",
                        "queuedMessages",
                    ] {
                        if obj.contains_key(arr_key) {
                            obj.insert(arr_key.to_string(), json!([]));
                        }
                    }
                    for opt_key in ["latestOutput", "latestThinking"] {
                        if obj.contains_key(opt_key) {
                            obj.insert(opt_key.to_string(), serde_json::Value::Null);
                        }
                    }
                }
                continue;
            }

            // Strip server-only undo buffers from live session diffs
            if let Some(diffs) = sess.get_mut("diffs").and_then(Value::as_array_mut) {
                for diff in diffs.iter_mut() {
                    strip_diff_server_fields(diff);
                }
            }

            // Strip server-only undo buffers on all turns, and cap heavy historical payloads
            if let Some(turns) = sess.get_mut("turns").and_then(Value::as_array_mut) {
                let last_idx = turns.len().saturating_sub(1);
                for (idx, turn) in turns.iter_mut().enumerate() {
                    let is_historical = idx < last_idx;
                    if let Some(diffs) = turn.get_mut("diffs").and_then(Value::as_array_mut) {
                        for diff in diffs.iter_mut() {
                            strip_diff_server_fields(diff);
                            if is_historical {
                                if let Some(u) = diff.get("unifiedDiff").and_then(Value::as_str) {
                                    if let Some(capped) = truncate_str_chars(
                                        u,
                                        COMPACT_HIST_DIFF_CHARS,
                                        COMPACT_TRUNC_SUFFIX,
                                    ) {
                                        diff["unifiedDiff"] = Value::String(capped);
                                    }
                                }
                            }
                        }
                    }
                    if is_historical {
                        if let Some(fgs) = turn.get_mut("focusGroups").and_then(Value::as_array_mut)
                        {
                            for fg in fgs.iter_mut() {
                                if let Some(steps) =
                                    fg.get_mut("steps").and_then(Value::as_array_mut)
                                {
                                    for st in steps.iter_mut() {
                                        if let Some(u) =
                                            st.get("unifiedDiff").and_then(Value::as_str)
                                        {
                                            if let Some(capped) = truncate_str_chars(
                                                u,
                                                COMPACT_HIST_DIFF_CHARS,
                                                COMPACT_TRUNC_SUFFIX,
                                            ) {
                                                st["unifiedDiff"] = Value::String(capped);
                                            }
                                        }
                                        if let Some(det) = st.get("detail").and_then(Value::as_str)
                                        {
                                            if let Some(capped) = truncate_str_chars(
                                                det,
                                                COMPACT_HIST_DETAIL_CHARS,
                                                COMPACT_TRUNC_SUFFIX,
                                            ) {
                                                st["detail"] = Value::String(capped);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    ev
}

async fn api_events_stream(
    State(core): State<AppCore>,
    Extension(_scope): Extension<AuthScope>,
    Query(q): Query<EventsQuery>,
) -> Response {
    let compact = is_compact_param(&q.compact);
    let rx = core.events_tx.subscribe();
    let stream = futures_util::stream::unfold(
        (
            core,
            rx,
            true,
            compact,
            std::collections::VecDeque::<Value>::new(),
        ),
        |(core, mut rx, first, compact, mut pending)| async move {
            if let Some(queued) = pending.pop_front() {
                let line = format!("{queued}\n");
                return Some((
                    Ok::<String, std::convert::Infallible>(line),
                    (core, rx, false, compact, pending),
                ));
            }

            if first {
                let mut ev = json!({
                    "type": "snapshot",
                    "sound": null,
                    "data": core.snapshot()
                });
                if compact {
                    ev = compact_event_value(ev);
                }
                let line = format!("{ev}\n");
                return Some((
                    Ok::<String, std::convert::Infallible>(line),
                    (core, rx, false, compact, pending),
                ));
            }

            match tokio::time::timeout(std::time::Duration::from_secs(25), rx.recv()).await {
                Ok(Ok(mut ev)) => {
                    if ev.get("type").and_then(Value::as_str) == Some("_shutdown") {
                        return None;
                    }
                    // Coalesce back-to-back snapshot triggers into one fresh build
                    if ev.get("type").and_then(Value::as_str) == Some("_snapshot_dirty") {
                        let mut sound = ev.get("sound").cloned().unwrap_or(Value::Null);
                        while let Ok(next_ev) = rx.try_recv() {
                            if next_ev.get("type").and_then(Value::as_str) == Some("_shutdown") {
                                return None;
                            }
                            if next_ev.get("type").and_then(Value::as_str)
                                == Some("_snapshot_dirty")
                            {
                                if let Some(s) = next_ev.get("sound").filter(|v| !v.is_null()) {
                                    sound = s.clone();
                                }
                            } else {
                                pending.push_back(if compact {
                                    compact_event_value(next_ev)
                                } else {
                                    next_ev
                                });
                            }
                        }
                        ev = json!({ "type": "_snapshot_dirty", "sound": sound });
                    }
                    let expanded = expand_broadcast_event(&core, ev, compact);
                    let mut out = String::new();
                    for item in expanded {
                        out.push_str(&item.to_string());
                        out.push('\n');
                    }
                    Some((Ok(out), (core, rx, false, compact, pending)))
                }
                Ok(Err(tokio::sync::broadcast::error::RecvError::Lagged(_))) => {
                    let mut ev = json!({
                        "type": "snapshot",
                        "sound": null,
                        "data": core.snapshot()
                    });
                    if compact {
                        ev = compact_event_value(ev);
                    }
                    let line = format!("{ev}\n");
                    Some((Ok(line), (core, rx, false, compact, pending)))
                }
                Ok(Err(tokio::sync::broadcast::error::RecvError::Closed)) => None,
                Err(_) => Some((
                    Ok("{\"type\":\"ping\"}\n".to_string()),
                    (core, rx, false, compact, pending),
                )),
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

    (
        StatusCode::OK,
        headers,
        axum::body::Body::from_stream(stream),
    )
        .into_response()
}

async fn api_computer_use_status() -> Response {
    (
        StatusCode::OK,
        Json(crate::chat::voice::live_tools::computer_use_status_json()),
    )
        .into_response()
}

async fn api_computer_use_stop(State(core): State<AppCore>) -> Response {
    let cancelled = crate::chat::voice::live_tools::set_computer_use_armed(false, Some(&core));
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "armed": false,
            "cancelledApprovals": cancelled,
        })),
    )
        .into_response()
}

async fn api_computer_use_resume() -> Response {
    crate::chat::voice::live_tools::set_computer_use_armed(true, None);
    (StatusCode::OK, Json(json!({ "ok": true, "armed": true }))).into_response()
}

#[cfg(test)]
mod tests;
