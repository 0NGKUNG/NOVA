use crate::agents::AgentProvider;
use crate::agy_admin::{
    ask_agy_btw, cached_account_tier, cancel_agy_acp_login, collect_workspace_agy_skills,
    complete_agy_acp_login, create_agy_custom_agent, create_agy_skill,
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
use crate::models::AgyCustomModelEntry;
use crate::state::AppCore;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;

#[derive(Deserialize)]
pub(super) struct HookActionReq {
    action: String,
}

pub(super) async fn api_apply_agy_hooks(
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

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgyAdminQuery {
    workspace_path: Option<String>,
}

pub(super) async fn api_agy_admin_overview(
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
pub(super) struct AgentWorkspaceSkillsQuery {
    provider: Option<String>,
    workspace_path: Option<String>,
}

pub(super) async fn api_agent_workspace_skills(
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

pub(super) async fn api_agy_workspace_skills(Query(q): Query<AgyAdminQuery>) -> impl IntoResponse {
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
pub(super) struct AgyPermMutateReq {
    #[serde(default)]
    scope: Option<String>,
    action: String,
    list: String,
    rule: String,
}

pub(super) async fn api_agy_permissions_mutate(
    Json(req): Json<AgyPermMutateReq>,
) -> impl IntoResponse {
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
pub(super) struct AgyCliSettingsReq {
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

pub(super) async fn api_agy_cli_settings(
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
pub(super) struct AgyPluginToggleReq {
    name: String,
    enable: bool,
    workspace_path: Option<String>,
}

pub(super) async fn api_agy_plugin_toggle(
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
pub(super) struct AgyPluginManageReq {
    action: String,
    target: String,
    marketplace: Option<String>,
    workspace_path: Option<String>,
}

pub(super) async fn api_agy_plugin_manage(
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
pub(super) struct AgyMcpManageReq {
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

pub(super) async fn api_agy_mcp_manage(Json(req): Json<AgyMcpManageReq>) -> impl IntoResponse {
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
pub(super) struct AgyCustomizationReadReq {
    file_path: String,
    workspace_path: Option<String>,
}

pub(super) async fn api_agy_customization_read(
    Json(req): Json<AgyCustomizationReadReq>,
) -> impl IntoResponse {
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
pub(super) struct AgyCustomizationWriteReq {
    file_path: String,
    content: String,
    workspace_path: Option<String>,
}

pub(super) async fn api_agy_customization_write(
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

pub(super) async fn api_agy_customization_delete(
    State(core): State<AppCore>,
    Json(req): Json<AgyCustomizationReadReq>,
) -> impl IntoResponse {
    match delete_customization_file_wrapper(&req.file_path, req.workspace_path.as_deref()) {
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

fn delete_customization_file_wrapper(
    file_path: &str,
    workspace_path: Option<&str>,
) -> Result<(), String> {
    crate::agy_admin::delete_customization_file(file_path, workspace_path)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgyCreateNamedCustomizationReq {
    scope: String,
    workspace_path: Option<String>,
    name: String,
    #[serde(default)]
    description: String,
    #[serde(default)]
    body: String,
}

pub(super) async fn api_agy_skill_create(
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

pub(super) async fn api_agy_agent_create(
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
pub(super) struct AgyConversationsManageReq {
    action: String,
    older_than: Option<String>,
    keep_recent: Option<u32>,
    #[serde(default)]
    dry_run: bool,
    #[serde(default)]
    ids: Vec<String>,
}

pub(super) async fn api_agy_conversations_manage(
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
pub(super) struct AgyRemoteControlReq {
    action: String,
    name: Option<String>,
    #[serde(default)]
    session_scoped: bool,
}

pub(super) async fn api_agy_remote_control(
    Json(req): Json<AgyRemoteControlReq>,
) -> impl IntoResponse {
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

pub(super) async fn api_agy_update(State(core): State<AppCore>) -> impl IntoResponse {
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

pub(super) async fn api_agy_desktop_policies_update(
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
pub(super) struct AgyHookToggleReq {
    name: String,
    enabled: bool,
}

pub(super) async fn api_agy_hook_group_toggle(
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
pub(super) struct AgyOpsReq {
    action: String,
    addr: Option<String>,
}

pub(super) async fn api_agy_ops(Json(req): Json<AgyOpsReq>) -> impl IntoResponse {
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
pub(super) struct AgyBtwReq {
    workspace_path: Option<String>,
    conversation_id: Option<String>,
    question: String,
}

pub(super) async fn api_agy_btw(Json(req): Json<AgyBtwReq>) -> impl IntoResponse {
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

pub(super) async fn api_agy_login_start(State(core): State<AppCore>) -> impl IntoResponse {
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
pub(super) struct AgyLoginCompleteReq {
    code_or_url: String,
}

pub(super) async fn api_agy_login_complete(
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

pub(super) async fn api_agy_login_cancel() -> impl IntoResponse {
    let cancelled = cancel_agy_acp_login().await;
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "cancelled": cancelled })),
    )
}

pub(super) async fn api_agy_workers_reset(State(core): State<AppCore>) -> impl IntoResponse {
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
