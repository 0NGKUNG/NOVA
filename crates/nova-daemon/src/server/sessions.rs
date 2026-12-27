use super::*;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionSendReq {
    pub(super) workspace_path: Option<String>,
    pub(super) conversation_id: Option<String>,
    pub(super) prompt: String,
    pub(super) model: Option<String>,
    pub(super) effort: Option<String>,
    pub(super) agent_provider: Option<String>,
    pub(super) permission_preset: Option<String>,
    pub(super) sandbox_mode: Option<String>,
    pub(super) approval_policy: Option<String>,
    pub(super) sandbox_enabled: Option<bool>,
    pub(super) extra_dirs: Option<Vec<String>>,
    pub(super) custom_agent: Option<String>,
    pub(super) remote_agent: Option<bool>,
    pub(super) remote_project: Option<String>,
    pub(super) new_project: Option<bool>,
    pub(super) disable_slash_commands: Option<bool>,
    pub(super) json_schema: Option<String>,
    pub(super) service_tier: Option<String>,
    pub(super) orchestrator_planner: Option<String>,
    pub(super) orchestrator_executor: Option<String>,
    pub(super) image_data_url: Option<String>,
    pub(super) images: Option<Vec<ImageAttachmentReq>>,
    pub(super) files: Option<Vec<crate::models::FileAttachmentInput>>,
    pub(super) use_worktree: Option<bool>,
    pub(super) worktree_branch: Option<String>,
}

pub(super) async fn api_session_send(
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
        use_worktree: req.use_worktree,
        worktree_branch: req.worktree_branch.as_deref(),
    }) {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionStopReq {
    pub(super) conversation_id: String,
}

pub(super) async fn api_session_stop(
    State(core): State<AppCore>,
    Json(req): Json<SessionStopReq>,
) -> impl IntoResponse {
    match core.stop_agent_session(&req.conversation_id) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionQueueReq {
    pub(super) conversation_id: String,
    pub(super) action: String,
    pub(super) index: usize,
    pub(super) prompt: Option<String>,
}

pub(super) async fn api_session_queue(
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
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ProjectForgetReq {
    pub(super) workspace_path: String,
}

pub(super) async fn api_project_forget(
    State(core): State<AppCore>,
    Json(req): Json<ProjectForgetReq>,
) -> impl IntoResponse {
    match core.forget_workspace_project(&req.workspace_path) {
        Ok(val) => (StatusCode::OK, Json(val)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionPermReq {
    pub(super) conversation_id: String,
    pub(super) permission_preset: String,
}

pub(super) async fn api_session_permission(
    State(core): State<AppCore>,
    Json(req): Json<SessionPermReq>,
) -> impl IntoResponse {
    match core.set_session_permission_preset(&req.conversation_id, &req.permission_preset) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct RevertDiffReq {
    pub(super) conversation_id: String,
    pub(super) file_path: String,
}

pub(super) async fn api_session_revert_diff(
    State(core): State<AppCore>,
    Json(req): Json<RevertDiffReq>,
) -> impl IntoResponse {
    match core.revert_file_diff(&req.conversation_id, &req.file_path) {
        Ok(msg) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionRewindPreviewReq {
    pub(super) conversation_id: String,
    pub(super) turn_index: usize,
}

pub(super) async fn api_session_rewind_preview(
    State(core): State<AppCore>,
    Json(req): Json<SessionRewindPreviewReq>,
) -> impl IntoResponse {
    let cid = req.conversation_id;
    let idx = req.turn_index;
    let res = tokio::task::spawn_blocking(move || core.preview_session_rewind(&cid, idx)).await;
    match res {
        Ok(Ok(preview)) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "preview": preview })),
        ),
        Ok(Err(e)) => err_response(StatusCode::BAD_REQUEST, e),
        Err(e) => err_response(
            StatusCode::INTERNAL_SERVER_ERROR,
            format!("Rewind preview failed: {e}"),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SessionRewindReq {
    pub(super) conversation_id: String,
    pub(super) turn_index: usize,
    #[serde(default)]
    pub(super) revert_code: bool,
}

pub(super) async fn api_session_rewind(
    State(core): State<AppCore>,
    Json(req): Json<SessionRewindReq>,
) -> impl IntoResponse {
    let cid = req.conversation_id;
    let idx = req.turn_index;
    let revert = req.revert_code;
    let res =
        tokio::task::spawn_blocking(move || core.rewind_session_to_turn(&cid, idx, revert)).await;
    match res {
        Ok(Ok(result)) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "result": result })),
        ),
        Ok(Err(e)) => err_response(StatusCode::BAD_REQUEST, e),
        Err(e) => err_response(
            StatusCode::INTERNAL_SERVER_ERROR,
            format!("Session rewind failed: {e}"),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct PastSessionsQuery {
    pub(super) provider: Option<String>,
    pub(super) workspace_path: Option<String>,
}

pub(super) async fn api_list_past_cli_sessions(
    State(core): State<AppCore>,
    Query(q): Query<PastSessionsQuery>,
) -> impl IntoResponse {
    if let Err(e) = AgentProvider::parse(q.provider.as_deref()) {
        return err_response(StatusCode::BAD_REQUEST, e);
    }
    match core
        .list_past_agy_sessions(q.workspace_path.as_deref())
        .await
    {
        Ok(sessions) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "sessions": sessions })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct OpenPastSessionReq {
    pub(super) provider: Option<String>,
    pub(super) session_id: String,
    pub(super) workspace_path: String,
    pub(super) title: Option<String>,
}

pub(super) async fn api_open_past_cli_session(
    State(core): State<AppCore>,
    Json(req): Json<OpenPastSessionReq>,
) -> impl IntoResponse {
    if let Err(e) = AgentProvider::parse(req.provider.as_deref()) {
        return err_response(StatusCode::BAD_REQUEST, e);
    }
    match core.open_past_agy_session(&req.session_id, &req.workspace_path, req.title.as_deref()) {
        Ok(session) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "session": session })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ForkSessionReq {
    pub(super) provider: Option<String>,
    pub(super) session_id: String,
    pub(super) workspace_path: Option<String>,
}

pub(super) async fn api_fork_cli_session(
    State(core): State<AppCore>,
    Json(req): Json<ForkSessionReq>,
) -> impl IntoResponse {
    if let Err(e) = AgentProvider::parse(req.provider.as_deref()) {
        return err_response(StatusCode::BAD_REQUEST, e);
    }
    let ws = req.workspace_path.as_deref().unwrap_or("");
    match core.fork_agy_session(&req.session_id, ws).await {
        Ok(session) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "session": session })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct UpdatePastSessionMetaReq {
    pub(super) session_id: String,
    pub(super) custom_title: Option<String>,
    pub(super) pinned: Option<bool>,
}

pub(super) async fn api_update_past_cli_session_meta(
    State(core): State<AppCore>,
    Json(req): Json<UpdatePastSessionMetaReq>,
) -> impl IntoResponse {
    match core.update_chat_metadata(&req.session_id, req.custom_title.as_deref(), req.pinned) {
        Ok(meta) => (StatusCode::OK, Json(json!({ "ok": true, "meta": meta }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct DeletePastSessionsReq {
    pub(super) provider: Option<String>,
    pub(super) session_ids: Vec<String>,
}

pub(super) async fn api_delete_past_cli_sessions(
    State(core): State<AppCore>,
    Json(req): Json<DeletePastSessionsReq>,
) -> impl IntoResponse {
    if let Err(e) = AgentProvider::parse(req.provider.as_deref()) {
        return err_response(StatusCode::BAD_REQUEST, e);
    }

    let mut unique_ids = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for raw in req.session_ids {
        let trimmed = raw.trim().to_string();
        if !trimmed.is_empty() && seen.insert(trimmed.clone()) {
            unique_ids.push(trimmed);
        }
    }
    if unique_ids.is_empty() {
        return err_response(StatusCode::BAD_REQUEST, "No sessions specified.");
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
    match delete_agy_conversations(&deletable_ids).await {
        Ok((del, fail)) => {
            deleted.extend(del);
            failed.extend(fail);
        }
        Err(err) => {
            for id in deletable_ids {
                failed.push((id, err.clone()));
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
