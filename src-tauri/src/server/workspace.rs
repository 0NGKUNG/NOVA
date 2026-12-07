use crate::state::AppCore;
use crate::system_tools::{
    capture_screen_data_url, capture_vision_snip, exec_workspace_shell_command,
    focus_session_window, launch_workspace_session, open_in_editor, open_url_or_path,
    read_clipboard_image_data_url, read_clipboard_text, search_workspace_files,
    write_clipboard_text,
};
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ReadArtifactReq {
    conversation_id: Option<String>,
    file_path: String,
}

pub(super) async fn api_read_artifact(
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

pub(super) async fn api_screen_snip() -> impl IntoResponse {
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

pub(super) async fn api_vision_snip() -> impl IntoResponse {
    match tokio::task::spawn_blocking(capture_vision_snip)
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r)
    {
        Ok(Some((data_url, name, saved_path))) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "cancelled": false,
                "dataUrl": data_url,
                "name": name,
                "savedPath": saved_path,
            })),
        ),
        Ok(None) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "cancelled": true })),
        ),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_clipboard_image() -> impl IntoResponse {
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
pub(super) struct TextReq {
    text: String,
}

pub(super) async fn api_clipboard_copy(Json(req): Json<TextReq>) -> impl IntoResponse {
    match write_clipboard_text(&req.text) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_clipboard_text() -> impl IntoResponse {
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
pub(super) struct FocusSessionReq {
    conversation_id: String,
}

pub(super) async fn api_focus_session(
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
pub(super) struct OpenEditorReq {
    file_path: String,
    line: Option<u32>,
    editor: Option<String>,
    workspace_path: Option<String>,
}

pub(super) async fn api_open_editor(Json(req): Json<OpenEditorReq>) -> impl IntoResponse {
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
pub(super) struct LaunchSessionReq {
    workspace_path: String,
    agent_cli: String,
    initial_prompt: Option<String>,
}

pub(super) async fn api_launch_session(Json(req): Json<LaunchSessionReq>) -> impl IntoResponse {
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
pub(super) struct UrlReq {
    url: String,
}

pub(super) async fn api_open_url(Json(req): Json<UrlReq>) -> impl IntoResponse {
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
pub(super) struct WorkspaceFilesQuery {
    workspace_path: String,
    q: Option<String>,
    limit: Option<usize>,
}

pub(super) async fn api_workspace_files(
    Query(q): Query<WorkspaceFilesQuery>,
) -> impl IntoResponse {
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
pub(super) struct WorkspaceGitBranchQuery {
    workspace_path: String,
}

pub(super) async fn api_workspace_git_branch(
    Query(q): Query<WorkspaceGitBranchQuery>,
) -> impl IntoResponse {
    let branch = crate::state::detect_git_branch_for_dir(&q.workspace_path);
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "isGitRepo": branch.is_some(),
            "branch": branch,
        })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WorkspaceExecReq {
    workspace_path: String,
    command: String,
}

pub(super) async fn api_workspace_exec(Json(req): Json<WorkspaceExecReq>) -> impl IntoResponse {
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
pub(super) struct WorktreeDiffReq {
    conversation_id: String,
}

pub(super) async fn api_session_worktree_diff(
    State(core): State<AppCore>,
    Json(req): Json<WorktreeDiffReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || {
        core.inspect_session_worktree_diff(&req.conversation_id)
    })
    .await
    {
        Ok(Ok(summary)) => (StatusCode::OK, Json(json!({ "ok": true, "diff": summary }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Worktree diff task failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WorktreeMergeReq {
    conversation_id: String,
    mode: String,
    commit_message: Option<String>,
    cleanup: Option<bool>,
}

pub(super) async fn api_session_worktree_merge(
    State(core): State<AppCore>,
    Json(req): Json<WorktreeMergeReq>,
) -> impl IntoResponse {
    let cleanup = req.cleanup.unwrap_or(true);
    match tokio::task::spawn_blocking(move || {
        core.merge_session_worktree(
            &req.conversation_id,
            &req.mode,
            req.commit_message.as_deref(),
            cleanup,
        )
    })
    .await
    {
        Ok(Ok(val)) => (StatusCode::OK, Json(val)),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Worktree merge task failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WorktreeDiscardReq {
    conversation_id: String,
}

pub(super) async fn api_session_worktree_discard(
    State(core): State<AppCore>,
    Json(req): Json<WorktreeDiscardReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || core.discard_session_worktree(&req.conversation_id))
        .await
    {
        Ok(Ok(val)) => (StatusCode::OK, Json(val)),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Worktree discard task failed: {e}") })),
        ),
    }
}
