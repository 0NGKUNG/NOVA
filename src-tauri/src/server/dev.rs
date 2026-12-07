use crate::dev_tools::{
    discover_project_scripts, fetch_gh_failed_run_log, fetch_gh_overview, fetch_git_workspace,
    get_dev_task_logs, inspect_git_workspaces, kill_dev_process, list_dev_tasks,
    prune_git_worktree, read_git_workspace_diff, run_docker_action, sample_hardware_snapshot,
    scan_docker_containers, scan_listening_ports, start_dev_script, stop_dev_script,
};
use crate::models::DevRuntimeOverview;
use crate::state::AppCore;
use crate::system_tools::open_in_explorer;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct DevRuntimeReq {
    workspace_path: Option<String>,
    #[serde(default)]
    workspace_paths: Vec<String>,
}

pub(super) async fn api_dev_runtime(
    State(core): State<AppCore>,
    Json(req): Json<DevRuntimeReq>,
) -> impl IntoResponse {
    let mut known_paths = req.workspace_paths;
    if let Some(ref ws) = req.workspace_path {
        let trimmed = ws.trim();
        if !trimmed.is_empty() && !known_paths.iter().any(|p| p.eq_ignore_ascii_case(trimmed)) {
            known_paths.push(trimmed.to_string());
        }
    }
    {
        let g = core.inner.lock().unwrap();
        for sess in &g.sessions {
            let p = sess
                .worktree
                .as_ref()
                .map(|w| w.source_workspace_path.as_str())
                .unwrap_or(sess.workspace_path.as_str())
                .trim();
            if !p.is_empty() && !known_paths.iter().any(|x| x.eq_ignore_ascii_case(p)) {
                known_paths.push(p.to_string());
            }
        }
    }

    let ws_for_scripts = req.workspace_path.clone().unwrap_or_default();
    let core_for_block = core.clone();

    let res = tokio::task::spawn_blocking(move || {
        let docker_handle = std::thread::spawn(scan_docker_containers);
        let scripts_handle = std::thread::spawn(move || {
            if ws_for_scripts.trim().is_empty() {
                Vec::new()
            } else {
                discover_project_scripts(&ws_for_scripts)
            }
        });

        let (hardware, ports) = {
            let mut sys = core_for_block.hw_sys.lock().unwrap();
            let hw = sample_hardware_snapshot(&mut sys);
            let p = scan_listening_ports(&known_paths, &sys);
            (hw, p)
        };
        let tasks = list_dev_tasks(&core_for_block.dev_tasks, None);
        let scripts = scripts_handle.join().unwrap_or_default();
        let docker = docker_handle.join().unwrap_or_default();

        DevRuntimeOverview {
            ports,
            scripts,
            tasks,
            docker,
            hardware,
            captured_at: chrono::Utc::now().to_rfc3339(),
        }
    })
    .await;

    match res {
        Ok(overview) => (StatusCode::OK, Json(json!({ "ok": true, "runtime": overview }))),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Runtime scan failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
pub(super) struct KillPidReq {
    pid: u32,
}

pub(super) async fn api_dev_runtime_kill(Json(req): Json<KillPidReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || kill_dev_process(req.pid)).await {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct StartScriptReq {
    workspace_path: String,
    script_id: String,
}

pub(super) async fn api_dev_script_start(
    State(core): State<AppCore>,
    Json(req): Json<StartScriptReq>,
) -> impl IntoResponse {
    let tasks_map = core.dev_tasks.clone();
    let tx = core.events_tx.clone();
    match tokio::task::spawn_blocking(move || {
        start_dev_script(&tasks_map, &tx, &req.workspace_path, &req.script_id)
    })
    .await
    {
        Ok(Ok(task)) => (StatusCode::OK, Json(json!({ "ok": true, "task": task }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct TaskIdReq {
    task_id: String,
}

pub(super) async fn api_dev_script_stop(
    State(core): State<AppCore>,
    Json(req): Json<TaskIdReq>,
) -> impl IntoResponse {
    let tasks_map = core.dev_tasks.clone();
    match tokio::task::spawn_blocking(move || stop_dev_script(&tasks_map, &req.task_id)).await {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct TaskLogsQuery {
    task_id: String,
}

pub(super) async fn api_dev_script_logs(
    State(core): State<AppCore>,
    Query(q): Query<TaskLogsQuery>,
) -> impl IntoResponse {
    match get_dev_task_logs(&core.dev_tasks, &q.task_id) {
        Ok(task) => (StatusCode::OK, Json(json!({ "ok": true, "task": task }))),
        Err(e) => (
            StatusCode::NOT_FOUND,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct DockerActionReq {
    container_id: String,
    action: String,
}

pub(super) async fn api_dev_docker_action(Json(req): Json<DockerActionReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || run_docker_action(&req.container_id, &req.action))
        .await
    {
        Ok(Ok(output)) => (StatusCode::OK, Json(json!({ "ok": true, "output": output }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct GitStatusReq {
    #[serde(default)]
    workspace_paths: Vec<String>,
}

pub(super) async fn api_dev_git_status(
    State(core): State<AppCore>,
    Json(req): Json<GitStatusReq>,
) -> impl IntoResponse {
    let mut paths = req.workspace_paths;
    {
        let g = core.inner.lock().unwrap();
        for sess in &g.sessions {
            let p = sess
                .worktree
                .as_ref()
                .map(|w| w.source_workspace_path.as_str())
                .unwrap_or(sess.workspace_path.as_str())
                .trim();
            if !p.is_empty() && !paths.iter().any(|x| x.eq_ignore_ascii_case(p)) {
                paths.push(p.to_string());
            }
        }
    }
    match tokio::task::spawn_blocking(move || inspect_git_workspaces(&paths)).await {
        Ok(repos) => (StatusCode::OK, Json(json!({ "ok": true, "repos": repos }))),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct GitDiffReq {
    workspace_path: String,
    file_path: Option<String>,
}

pub(super) async fn api_dev_git_diff(Json(req): Json<GitDiffReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || {
        read_git_workspace_diff(&req.workspace_path, req.file_path.as_deref())
    })
    .await
    {
        Ok(Ok(diff)) => (StatusCode::OK, Json(json!({ "ok": true, "diff": diff }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WorkspacePathReq {
    workspace_path: String,
}

pub(super) async fn api_dev_git_fetch(Json(req): Json<WorkspacePathReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || fetch_git_workspace(&req.workspace_path)).await {
        Ok(Ok(msg)) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct GitWorktreePruneReq {
    workspace_path: String,
    worktree_path: Option<String>,
}

pub(super) async fn api_dev_git_worktree_prune(
    Json(req): Json<GitWorktreePruneReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || {
        prune_git_worktree(&req.workspace_path, req.worktree_path.as_deref())
    })
    .await
    {
        Ok(Ok(msg)) => (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct OpenExplorerReq {
    path: String,
    #[serde(default)]
    select_file: bool,
}

pub(super) async fn api_dev_open_explorer(Json(req): Json<OpenExplorerReq>) -> impl IntoResponse {
    match open_in_explorer(&req.path, req.select_file) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
    }
}

pub(super) async fn api_dev_gh_overview(Json(req): Json<WorkspacePathReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || fetch_gh_overview(&req.workspace_path)).await {
        Ok(overview) => (StatusCode::OK, Json(json!({ "ok": true, "gh": overview }))),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct GhRunLogReq {
    workspace_path: String,
    run_id: u64,
}

pub(super) async fn api_dev_gh_run_log(Json(req): Json<GhRunLogReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || fetch_gh_failed_run_log(&req.workspace_path, req.run_id))
        .await
    {
        Ok(Ok(log)) => (StatusCode::OK, Json(json!({ "ok": true, "log": log }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}
