//! Provider-agnostic agent prompt dispatcher, persistent stream worker pool,
//! and typed `AgentStreamEvent` reducer.

use super::{
    apply_insights_to_session, clean_user_prompt, detect_git_branch_for_dir,
    discover_transcript_path, humanize_model_name, normalize_path_key, read_transcript_insights,
    snapshot_logs_into_latest_turn, truncate_chars, AppCore,
};
use crate::agents::{
    adapter_for, agy, codex_cli, AgentProvider, AgentStreamEvent, AgentTurnRequest,
};
use crate::models::{
    AgentDefaultConfig, AgentSession, FileDiffPreview, FocusGroup, SessionStep, SessionTurn,
};
use crate::system_tools::{
    kill_owned_child_tree, save_file_attachment_to_disk, save_image_data_url_to_disk,
};
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

pub struct WarmAgyWorker {
    pub pid: u32,
    pub stdin: Arc<Mutex<std::process::ChildStdin>>,
    pub provider: AgentProvider,
    pub account_home: Option<PathBuf>,
    pub permission_preset: String,
    pub model: Option<String>,
    pub effort: Option<String>,
    pub workspace_path: String,
    pub turn_active: bool,
    pub last_used_at: std::time::Instant,
}

struct NextQueuedDispatch {
    cid: String,
    ws: String,
    prompt: String,
    model: Option<String>,
    effort: Option<String>,
    provider: Option<String>,
    preset: Option<String>,
    sandbox: Option<String>,
    approval: Option<String>,
    sandbox_enabled: bool,
    extra_dirs: Vec<String>,
    custom_agent: Option<String>,
    service_tier: Option<String>,
    orch_planner: Option<String>,
    orch_executor: Option<String>,
}

fn pop_next_queued_dispatch(sess: &mut AgentSession) -> Option<NextQueuedDispatch> {
    if sess.stop_requested || sess.status != "completed" || sess.queued_messages.is_empty() {
        return None;
    }
    let q_prompt = sess.queued_messages.remove(0);
    Some(NextQueuedDispatch {
        cid: sess.conversation_id.clone(),
        ws: sess.workspace_path.clone(),
        prompt: q_prompt,
        model: sess.runtime_model.clone(),
        effort: sess.runtime_effort.clone(),
        provider: sess.runtime_provider.map(|p| p.id().to_string()),
        preset: sess.runtime_permission_preset.clone(),
        sandbox: sess.runtime_sandbox.clone(),
        approval: sess.runtime_approval.clone(),
        sandbox_enabled: sess.runtime_sandbox_enabled,
        extra_dirs: sess.runtime_extra_dirs.clone(),
        custom_agent: sess.runtime_custom_agent.clone(),
        service_tier: sess.runtime_service_tier.clone(),
        orch_planner: sess.runtime_orchestrator_planner.clone(),
        orch_executor: sess.runtime_orchestrator_executor.clone(),
    })
}

fn run_queued_dispatch(core: &AppCore, nq: NextQueuedDispatch) {
    let _ = core.dispatch_agent_prompt(DispatchPromptParams {
        workspace_path: &nq.ws,
        conversation_id: Some(&nq.cid),
        prompt: &nq.prompt,
        model: nq.model.as_deref(),
        effort: nq.effort.as_deref(),
        requested_provider: nq.provider.as_deref(),
        requested_permission_preset: nq.preset.as_deref(),
        requested_sandbox: nq.sandbox.as_deref(),
        requested_approval: nq.approval.as_deref(),
        sandbox_enabled: Some(nq.sandbox_enabled),
        extra_dirs: Some(&nq.extra_dirs),
        custom_agent: nq.custom_agent.as_deref(),
        remote_agent: None,
        remote_project: None,
        new_project: None,
        disable_slash_commands: None,
        json_schema: None,
        service_tier: nq.service_tier.as_deref(),
        orchestrator_planner: nq.orch_planner.as_deref(),
        orchestrator_executor: nq.orch_executor.as_deref(),
        image_data_url: None,
        images: None,
        files: None,
        use_worktree: None,
        worktree_branch: None,
    });
}

pub(crate) fn is_warm_worker_compatible(
    w: &WarmAgyWorker,
    provider: AgentProvider,
    account_home: Option<&std::path::Path>,
    workspace_path: &str,
    effective_preset: &str,
    req_model: Option<&str>,
    req_effort: Option<&str>,
) -> bool {
    let same_ws = normalize_path_key(&w.workspace_path) == normalize_path_key(workspace_path);
    let model_ok = match req_model {
        None => true,
        Some(rm) => w.model.as_deref() == Some(rm),
    };
    let effort_ok = match req_effort {
        None => true,
        Some(re) => {
            w.model
                .as_deref()
                .is_some_and(agy::model_slug_has_effort_suffix)
                || w.effort.as_deref() == Some(re)
        }
    };
    !w.turn_active
        && w.provider == provider
        && w.account_home.as_deref() == account_home
        && same_ws
        && w.permission_preset == effective_preset
        && model_ok
        && effort_ok
}

pub struct DispatchPromptParams<'a> {
    pub workspace_path: &'a str,
    pub conversation_id: Option<&'a str>,
    pub prompt: &'a str,
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
    pub requested_provider: Option<&'a str>,
    pub requested_permission_preset: Option<&'a str>,
    pub requested_sandbox: Option<&'a str>,
    pub requested_approval: Option<&'a str>,
    pub sandbox_enabled: Option<bool>,
    pub extra_dirs: Option<&'a [String]>,
    pub custom_agent: Option<&'a str>,
    pub remote_agent: Option<bool>,
    pub remote_project: Option<&'a str>,
    pub new_project: Option<bool>,
    pub disable_slash_commands: Option<bool>,
    pub json_schema: Option<&'a str>,
    pub service_tier: Option<&'a str>,
    pub orchestrator_planner: Option<&'a str>,
    pub orchestrator_executor: Option<&'a str>,
    pub image_data_url: Option<&'a str>,
    pub images: Option<&'a [(String, Option<String>)]>,
    pub files: Option<&'a [crate::models::FileAttachmentInput]>,
    pub use_worktree: Option<bool>,
    pub worktree_branch: Option<&'a str>,
}

fn ensure_stream_focus_group<'a>(sess: &'a mut AgentSession, now: &str) -> &'a mut FocusGroup {
    if sess.focus_groups.is_empty()
        || sess
            .focus_groups
            .last()
            .is_some_and(|fg| fg.ended_at.is_some())
    {
        sess.focus_groups.push(FocusGroup {
            id: format!("fg-stream-{}", uuid::Uuid::new_v4().simple()),
            title: "Working on task".into(),
            explicit_focus: false,
            pre_text: None,
            started_at: now.to_string(),
            ended_at: None,
            steps: Vec::new(),
        });
    }
    sess.focus_groups.last_mut().unwrap()
}

fn apply_stream_tool_start(
    sess: &mut AgentSession,
    call_id: Option<String>,
    tool_name: String,
    summary: String,
    detail: Option<String>,
    verb: String,
    file_path: Option<String>,
    record_step: bool,
    now: &str,
) {
    sess.phase = "working".into();
    sess.active_tool = Some(truncate_chars(&summary, 120));
    sess.mid_process_note = Some(format!("Running {}…", truncate_chars(&summary, 100)));
    sess.updated_at = now.to_string();

    if !record_step {
        return;
    }

    let step = SessionStep {
        id: call_id
            .clone()
            .unwrap_or_else(|| format!("step-{}", uuid::Uuid::new_v4().simple())),
        call_id: call_id.clone(),
        step_idx: None,
        event: "StreamToolStart".into(),
        tool_name: Some(tool_name.clone()),
        summary: truncate_chars(&summary, 180),
        detail,
        verb,
        file_path,
        line_range: None,
        start_line: None,
        added_lines: None,
        removed_lines: None,
        unified_diff: None,
        status: "running".into(),
        timestamp: now.to_string(),
    };

    let fg = ensure_stream_focus_group(sess, now);
    if let Some(cid) = call_id.as_deref() {
        if let Some(existing) = fg
            .steps
            .iter_mut()
            .find(|s| s.call_id.as_deref() == Some(cid))
        {
            existing.summary = step.summary.clone();
            existing.status = "running".into();
            return;
        }
    }
    fg.steps.push(step.clone());
    sess.steps.insert(0, step);
    if sess.steps.len() > 80 {
        sess.steps.truncate(80);
    }
    if tool_name == "run_command" {
        sess.commands_count = sess.commands_count.saturating_add(1);
    }
}

fn apply_stream_tool_complete(
    sess: &mut AgentSession,
    call_id: Option<String>,
    tool_name: String,
    summary: String,
    detail: Option<String>,
    status: String,
    file_path: Option<String>,
    record_step: bool,
    now: &str,
) {
    sess.active_tool = None;
    sess.phase = "working".into();
    sess.mid_process_note = Some(format!("Finished: {}", truncate_chars(&summary, 120)));
    sess.updated_at = now.to_string();

    if !record_step {
        return;
    }

    let mut updated = false;
    if let Some(cid) = call_id.as_deref() {
        for fg in sess.focus_groups.iter_mut().rev() {
            if let Some(st) = fg
                .steps
                .iter_mut()
                .find(|s| s.call_id.as_deref() == Some(cid))
            {
                st.status = status.clone();
                if detail.is_some() {
                    st.detail = detail.clone();
                }
                if file_path.is_some() {
                    st.file_path = file_path.clone();
                }
                updated = true;
                break;
            }
        }
        if let Some(st) = sess
            .steps
            .iter_mut()
            .find(|s| s.call_id.as_deref() == Some(cid))
        {
            st.status = status.clone();
            if detail.is_some() {
                st.detail = detail.clone();
            }
        }
    }

    if !updated {
        let step = SessionStep {
            id: call_id
                .clone()
                .unwrap_or_else(|| format!("step-{}", uuid::Uuid::new_v4().simple())),
            call_id,
            step_idx: None,
            event: "StreamToolComplete".into(),
            tool_name: Some(tool_name.clone()),
            summary: truncate_chars(&summary, 180),
            detail,
            verb: if tool_name == "edit_file" {
                "Edited".into()
            } else {
                "Ran".into()
            },
            file_path,
            line_range: None,
            start_line: None,
            added_lines: None,
            removed_lines: None,
            unified_diff: None,
            status,
            timestamp: now.to_string(),
        };
        let fg = ensure_stream_focus_group(sess, now);
        fg.steps.push(step.clone());
        sess.steps.insert(0, step);
        if sess.steps.len() > 80 {
            sess.steps.truncate(80);
        }
        if tool_name == "edit_file" {
            sess.files_touched_count = sess.files_touched_count.saturating_add(1);
        }
    }
}

fn apply_stream_file_edit(
    sess: &mut AgentSession,
    file_path: String,
    added_lines: usize,
    removed_lines: usize,
    unified_diff: String,
    now: &str,
) {
    let label = std::path::Path::new(&file_path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| file_path.clone());
    sess.diffs.insert(
        0,
        FileDiffPreview {
            file_path: file_path.clone(),
            added_lines,
            removed_lines,
            unified_diff: unified_diff.clone(),
            timestamp: now.to_string(),
            start_line: None,
            undo_target: None,
            undo_replacement: None,
            reverted: false,
        },
    );
    sess.files_touched_count = sess.files_touched_count.saturating_add(1);
    let step = SessionStep {
        id: format!("edit-{}", uuid::Uuid::new_v4().simple()),
        call_id: None,
        step_idx: None,
        event: "StreamFileEdit".into(),
        tool_name: Some("edit_file".into()),
        summary: label,
        detail: None,
        verb: "Edited".into(),
        file_path: Some(file_path),
        line_range: None,
        start_line: None,
        added_lines: Some(added_lines),
        removed_lines: Some(removed_lines),
        unified_diff: Some(unified_diff),
        status: "done".into(),
        timestamp: now.to_string(),
    };
    let fg = ensure_stream_focus_group(sess, now);
    fg.steps.push(step.clone());
    sess.steps.insert(0, step);
    sess.updated_at = now.to_string();
}

impl AppCore {
    /// Finalizes active turn, step states, and session status after a stream result or process exit.
    pub(crate) fn finalize_session_turn(
        sess: &mut AgentSession,
        ok: bool,
        final_output: Option<&str>,
        err_msg: Option<String>,
        now_done: &str,
    ) {
        if let Some(out) = final_output.map(str::trim).filter(|s| !s.is_empty()) {
            sess.latest_output = Some(truncate_chars(out, 8_500));
        }
        sess.bg_running = false;
        sess.active_tool = None;
        sess.mid_process_note = None;
        sess.updated_at = now_done.to_string();

        for st in &mut sess.steps {
            if st.status == "running" {
                st.status = if ok { "done" } else { "error" }.into();
            }
        }
        for fg in &mut sess.focus_groups {
            if fg.ended_at.is_none() {
                fg.ended_at = Some(now_done.to_string());
            }
            for st in &mut fg.steps {
                if st.status == "running" {
                    st.status = if ok { "done" } else { "error" }.into();
                }
            }
        }
        for sa in &mut sess.subagents {
            sa.status = if ok { "completed" } else { "error" }.into();
        }
        snapshot_logs_into_latest_turn(sess);
        if let Some(turn) = sess.turns.iter_mut().rfind(|t| t.is_active) {
            turn.is_active = false;
            turn.completed_at = Some(now_done.to_string());
            if sess.latest_output.is_some() {
                turn.assistant_output = sess.latest_output.clone();
            }
            if sess.latest_thinking.is_some() {
                turn.thinking = sess.latest_thinking.clone();
            }
            if sess.model_name.is_some() {
                turn.model_name = sess.model_name.clone();
            }
        }
        if ok {
            sess.status = "completed".into();
            sess.phase = "done".into();
        } else if sess.status != "completed" {
            sess.status = "error".into();
            sess.phase = "error".into();
            if let Some(err) = err_msg.filter(|s| !s.trim().is_empty()) {
                if err.to_ascii_lowercase().contains("trajectory not found") {
                    sess.cli_conversation_id = None;
                }
                sess.last_error = Some(truncate_chars(&err, 500));
            }
        }
    }

    /// Sends a prompt to an active session (live hook injection), warm stream worker, or headless CLI adapter.
    pub fn dispatch_agent_prompt(&self, params: DispatchPromptParams<'_>) -> Result<Value, String> {
        // 0. Save any attached images to disk first (before provider-specific prompt formatting)
        let mut saved_paths: Vec<PathBuf> = Vec::new();
        if let Some(list) = params.images {
            for (durl, name_hint) in list.iter().take(8) {
                let trimmed = durl.trim();
                if trimmed.is_empty() {
                    continue;
                }
                if let Some(p) = save_image_data_url_to_disk(trimmed, name_hint.as_deref()) {
                    saved_paths.push(p);
                }
            }
        }
        if saved_paths.is_empty() {
            if let Some(durl) = params
                .image_data_url
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                if let Some(p) = save_image_data_url_to_disk(durl, None) {
                    saved_paths.push(p);
                }
            }
        }

        // 0b. Save any non-image file attachments to disk and build a concise wire/summary suffix
        let mut saved_files: Vec<(String, PathBuf, Option<String>)> = Vec::new();
        let mut remaining_inline_chars: usize = 6_000;
        if let Some(file_list) = params.files {
            for f in file_list.iter().take(8) {
                let display_name = crate::system_tools::sanitize_attachment_filename(&f.name);
                if let Some(p) = save_file_attachment_to_disk(
                    &display_name,
                    f.text_content.as_deref(),
                    f.data_url.as_deref(),
                ) {
                    let inline_text = if f.kind.eq_ignore_ascii_case("text") {
                        f.text_content.as_deref().and_then(|txt| {
                            let char_len = txt.chars().count();
                            if char_len > 0 && char_len <= remaining_inline_chars {
                                remaining_inline_chars -= char_len;
                                Some(txt.to_string())
                            } else {
                                None
                            }
                        })
                    } else {
                        None
                    };
                    saved_files.push((display_name, p, inline_text));
                }
            }
        }

        // 1. Resolve the runtime provider attached to this chat (or the requested default).
        let (
            runtime_provider,
            saved_sandbox,
            saved_approval,
            saved_preset,
            saved_model,
            saved_effort,
            saved_service_tier,
            saved_orch_planner,
            saved_orch_executor,
        ) = {
            let g = self.inner.lock().unwrap();
            let existing = params.conversation_id.and_then(|cid| {
                g.sessions.iter().find(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                })
            });
            let provider = existing
                .and_then(|session| session.runtime_provider)
                .map(Ok)
                .unwrap_or_else(|| AgentProvider::parse(params.requested_provider))?;
            (
                provider,
                existing.and_then(|s| s.runtime_sandbox.clone()),
                existing.and_then(|s| s.runtime_approval.clone()),
                existing.and_then(|s| s.runtime_permission_preset.clone()),
                existing.and_then(|s| s.runtime_model.clone()),
                existing.and_then(|s| s.runtime_effort.clone()),
                existing.and_then(|s| s.runtime_service_tier.clone()),
                existing.and_then(|s| s.runtime_orchestrator_planner.clone()),
                existing.and_then(|s| s.runtime_orchestrator_executor.clone()),
            )
        };

        let adapter = adapter_for(runtime_provider);
        let caps = adapter.capabilities();

        let raw_user_prompt = params.prompt.trim();
        if raw_user_prompt.len() > 20_000 {
            return Err("Prompt exceeds maximum length (20,000 chars)".to_string());
        }
        if raw_user_prompt.is_empty() && saved_paths.is_empty() && saved_files.is_empty() {
            return Err("Prompt cannot be empty".to_string());
        }

        let mut wire_user_prompt = if raw_user_prompt.is_empty() && !saved_files.is_empty() {
            "Inspect the attached file(s) and help me with them.".to_string()
        } else {
            raw_user_prompt.to_string()
        };
        if !saved_files.is_empty() {
            let mut file_blocks = Vec::new();
            for (name, path, inline_opt) in &saved_files {
                let escaped_path = path.to_string_lossy();
                if let Some(text) = inline_opt {
                    file_blocks.push(format!(
                        "<attached_file name=\"{name}\" path=\"{escaped_path}\">\n{text}\n</attached_file>"
                    ));
                } else {
                    file_blocks.push(format!(
                        "<attached_file name=\"{name}\" path=\"{escaped_path}\" />"
                    ));
                }
            }
            if !wire_user_prompt.is_empty() {
                wire_user_prompt.push_str("\n\n");
            }
            wire_user_prompt.push_str(&format!(
                "<attached_files>\n{}\n</attached_files>",
                file_blocks.join("\n")
            ));
        }

        let attached_names_summary = if !saved_files.is_empty() {
            let names: Vec<&str> = saved_files.iter().map(|(n, _, _)| n.as_str()).collect();
            Some(format!("[Attached: {}]", names.join(", ")))
        } else {
            None
        };
        let display_prompt_raw = match (raw_user_prompt.is_empty(), &attached_names_summary) {
            (false, Some(tag)) => format!("{raw_user_prompt}\n\n{tag}"),
            (true, Some(tag)) => tag.clone(),
            (_, None) => raw_user_prompt.to_string(),
        };

        // Format prompt + images strictly through the owning adapter (Codex uses --image; AGY uses read_file notes)
        let final_prompt = adapter.format_prompt_with_images(&wire_user_prompt, &saved_paths);
        if final_prompt.is_empty() {
            return Err("Prompt cannot be empty".to_string());
        }

        // 2. If targeting an active/running session, queue follow-up messages cleanly for all CLI providers
        if let Some(cid) = params
            .conversation_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            enum ActiveAction {
                Proceed,
                QueuedTurn,
            }
            let action = {
                let mut g = self.inner.lock().unwrap();
                if let Some(sess) = g.sessions.iter_mut().find(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                }) {
                    if sess.bg_running || sess.status == "active" || sess.status == "waiting_approval" {
                        sess.queued_messages.push(final_prompt.clone());
                        sess.updated_at = chrono::Utc::now().to_rfc3339();
                        ActiveAction::QueuedTurn
                    } else {
                        ActiveAction::Proceed
                    }
                } else {
                    ActiveAction::Proceed
                }
            };
            match action {
                ActiveAction::QueuedTurn => {
                    self.persist();
                    self.broadcast_snapshot(Some("step"));
                    return Ok(json!({
                        "ok": true,
                        "delivery": if caps.ide_hook_observation { "queued_hook" } else { "queued_turn" },
                        "conversationId": cid
                    }));
                }
                ActiveAction::Proceed => {}
            }
        }

        let agent_cli = adapter
            .resolve_cli_path()
            .ok_or_else(|| adapter.missing_cli_error().to_string())?;

        // Resolve provider-scoped permission preset cleanly (per-request > per-session > Settings -> Agents > adapter default).
        let agent_cfg_default_preset = {
            let g = self.inner.lock().unwrap();
            g.settings.agent_configs.get(adapter.id()).and_then(|cfg| {
                cfg.default_permission
                    .as_deref()
                    .or(cfg.last_used_permission.as_deref())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
            })
        };

        let raw_preset = params
            .requested_permission_preset
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .or(saved_preset)
            .or(agent_cfg_default_preset)
            .unwrap_or_else(|| adapter.default_permission_preset().to_string());

        let effective_preset = if runtime_provider == AgentProvider::Agy {
            agy::normalize_permission_preset(Some(&raw_preset)).to_string()
        } else {
            raw_preset
        };

        let (runtime_sandbox, runtime_approval) = if runtime_provider == AgentProvider::CodexCli {
            let (preset_sb, preset_ap) = codex_cli::resolve_permission_preset(&effective_preset);
            let sb = params
                .requested_sandbox
                .map(str::trim)
                .filter(|s| matches!(*s, "read-only" | "workspace-write" | "danger-full-access"))
                .map(str::to_string)
                .or(saved_sandbox)
                .unwrap_or_else(|| preset_sb.to_string());
            let ap = params
                .requested_approval
                .map(str::trim)
                .filter(|s| matches!(*s, "on-request" | "approve-for-me" | "never"))
                .map(str::to_string)
                .or(saved_approval)
                .unwrap_or_else(|| preset_ap.to_string());
            (Some(sb), Some(ap))
        } else {
            (None, None)
        };

        let resolved_ws = {
            let g = self.inner.lock().unwrap();
            if !params.workspace_path.trim().is_empty() {
                params.workspace_path.trim().to_string()
            } else if let Some(cid) = params.conversation_id {
                g.sessions
                    .iter()
                    .find(|s| s.conversation_id == cid)
                    .map(|s| s.workspace_path.clone())
                    .unwrap_or_default()
            } else {
                g.sessions
                    .first()
                    .map(|s| s.workspace_path.clone())
                    .unwrap_or_default()
            }
        };

        let mut dir_buf = if resolved_ws.is_empty() {
            std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
        } else {
            PathBuf::from(&resolved_ws)
        };
        if !dir_buf.is_dir() {
            return Err(format!(
                "Workspace directory does not exist: {}",
                dir_buf.display()
            ));
        }
        let mut clean_ws = dir_buf.to_string_lossy().to_string();
        let ws_name = dir_buf
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| clean_ws.clone());
        let is_new_session_dispatch = params
            .conversation_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .is_none();
        let worktree_info = if is_new_session_dispatch && params.use_worktree == Some(true) {
            let wt = super::worktree::create_session_worktree(&dir_buf, params.worktree_branch)?;
            dir_buf = PathBuf::from(&wt.worktree_path);
            clean_ws = wt.worktree_path.clone();
            Some(wt)
        } else {
            None
        };

        let (resume_cli_cid, ide_handoff_context, should_fork_session) = {
            let mut g = self.inner.lock().unwrap();
            let target_idx = params.conversation_id.and_then(|cid| {
                g.sessions.iter().position(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                })
            });
            let cli_cid = target_idx.and_then(|idx| g.sessions[idx].cli_conversation_id.clone());
            let should_fork = target_idx
                .is_some_and(|idx| std::mem::take(&mut g.sessions[idx].fork_on_next_turn));
            let handoff_ctx = if let Some(idx) = target_idx {
                let rewind_ctx = g.sessions[idx].rewind_context_prompt.take();
                if let Some(rctx) = rewind_ctx {
                    Some(rctx)
                } else if cli_cid.is_none() {
                    let s = &g.sessions[idx];
                    let prev_q = s.last_user_input.as_deref().unwrap_or("").trim();
                    let prev_a = s
                        .latest_output
                        .as_deref()
                        .map(|o| truncate_chars(o.trim(), 700))
                        .unwrap_or_default();
                    if prev_q.is_empty() && prev_a.is_empty() {
                        Some(String::new())
                    } else {
                        Some(format!(
                            "<NOVA_HANDOFF_CONTEXT>\nWorkspace: `{}`\nLast user request: {}\nLast assistant summary: {}\n</NOVA_HANDOFF_CONTEXT>\n\n",
                            s.workspace_name,
                            truncate_chars(prev_q, 400),
                            prev_a
                        ))
                    }
                } else {
                    None
                }
            } else {
                None
            };
            (cli_cid, handoff_ctx, should_fork)
        };

        let req_model: Option<String> = params
            .model
            .map(str::trim)
            .filter(|m| !m.is_empty() && !m.eq_ignore_ascii_case("auto"))
            .map(str::to_string)
            .or_else(|| (!caps.persistent_stream).then_some(saved_model).flatten());

        let req_effort: Option<String> = params
            .effort
            .map(str::trim)
            .filter(|e| {
                matches!(*e, "low" | "medium" | "high" | "xhigh" | "max")
                    || (runtime_provider == AgentProvider::CodexCli && *e == "ultra")
            })
            .map(str::to_string)
            .or_else(|| (!caps.persistent_stream).then_some(saved_effort).flatten());

        let req_service_tier: Option<String> = if runtime_provider == AgentProvider::CodexCli {
            match params.service_tier {
                Some(raw) => codex_cli::resolve_codex_service_tier(Some(raw)).map(str::to_string),
                None => codex_cli::resolve_codex_service_tier(saved_service_tier.as_deref())
                    .map(str::to_string)
                    .or_else(|| {
                        let g = self.inner.lock().unwrap();
                        g.settings
                            .agent_configs
                            .get(adapter.id())
                            .and_then(|c| c.default_service_tier.as_deref())
                            .and_then(|s| codex_cli::resolve_codex_service_tier(Some(s)))
                            .map(str::to_string)
                    }),
            }
        } else {
            None
        };

        let (
            resolved_sandbox_enabled,
            resolved_extra_dirs,
            resolved_custom_agent,
            resolved_orch_planner,
            resolved_orch_executor,
        ) = if runtime_provider == AgentProvider::Agy {
            let g = self.inner.lock().unwrap();
            let existing = params.conversation_id.and_then(|cid| {
                g.sessions.iter().find(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                })
            });
            let agy_cfg = g.settings.agent_configs.get("agy");
            let sb = params
                .sandbox_enabled
                .or_else(|| existing.map(|s| s.runtime_sandbox_enabled))
                .or_else(|| agy_cfg.map(|c| c.sandbox_enabled))
                .unwrap_or(false);
            let dirs: Vec<String> = params
                .extra_dirs
                .map(|slice| {
                    slice
                        .iter()
                        .map(|d| d.trim().to_string())
                        .filter(|d| !d.is_empty() && std::path::Path::new(d).is_dir())
                        .collect()
                })
                .or_else(|| existing.map(|s| s.runtime_extra_dirs.clone()))
                .unwrap_or_default();
            let custom_ag = match params.custom_agent {
                Some(raw) => {
                    let t = raw.trim();
                    (!t.is_empty() && !t.eq_ignore_ascii_case("default")).then(|| t.to_string())
                }
                None => existing
                    .and_then(|s| s.runtime_custom_agent.clone())
                    .or_else(|| agy_cfg.and_then(|c| c.custom_agent.clone())),
            };
            let orch_p = params
                .orchestrator_planner
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .or_else(|| saved_orch_planner.clone())
                .or_else(|| {
                    agy_cfg
                        .and_then(|c| c.orchestrator_planner.clone())
                        .filter(|s| !s.trim().is_empty())
                });
            let orch_e = params
                .orchestrator_executor
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .or_else(|| saved_orch_executor.clone())
                .or_else(|| {
                    agy_cfg
                        .and_then(|c| c.orchestrator_executor.clone())
                        .filter(|s| !s.trim().is_empty())
                });
            (sb, dirs, custom_ag, orch_p, orch_e)
        } else {
            (false, Vec::new(), None, None, None)
        };

        let wants_cli_stream_flags = params.remote_agent.unwrap_or(false)
            || params.new_project.unwrap_or(false)
            || params.remote_project.is_some_and(|s| !s.trim().is_empty())
            || params.disable_slash_commands.unwrap_or(false)
            || params.json_schema.is_some_and(|s| !s.trim().is_empty());

        // 2.5 Native ACP transport for Antigravity CLI (`agy.exe acp --stdio`):
        //     Runs the real `agy.exe` permission engine, live modes (`auto`, `accept-edits`,
        //     `default`, `plan`, `--dangerously-skip-permissions`), `--sandbox`, `--add-dir`,
        //     `--agent`, dynamic models, and native `session/request_permission`.
        if runtime_provider == AgentProvider::Agy && !wants_cli_stream_flags {
            let summary_prompt = clean_user_prompt(&display_prompt_raw)
                .unwrap_or_else(|| truncate_chars(&display_prompt_raw, 16_000));
            return self.dispatch_acp_prompt(super::acp_dispatch::AcpTurnDispatch {
                provider: runtime_provider,
                cli_path: agent_cli,
                conversation_id: params
                    .conversation_id
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
                workspace_path: dir_buf,
                workspace_name: ws_name,
                prompt: wire_user_prompt,
                summary_prompt,
                images: saved_paths,
                model: req_model,
                effort: req_effort,
                permission_preset: effective_preset,
                sandbox_enabled: resolved_sandbox_enabled,
                extra_dirs: resolved_extra_dirs,
                custom_agent: resolved_custom_agent,
                orchestrator_planner: resolved_orch_planner,
                orchestrator_executor: resolved_orch_executor,
                worktree: worktree_info,
            });
        }

        let requested_display_model = req_model.as_deref().and_then(humanize_model_name);

        // Remember last-used provider & per-agent choices for Settings -> Agents "Remember Last Used"
        {
            let mut g = self.inner.lock().unwrap();
            let provider_key = adapter.id().to_string();
            g.settings.last_used_agent_provider = Some(provider_key.clone());
            let cfg = g
                .settings
                .agent_configs
                .entry(provider_key)
                .or_insert_with(AgentDefaultConfig::default);
            cfg.last_used_model = Some(req_model.clone().unwrap_or_default());
            cfg.last_used_effort = Some(req_effort.clone().unwrap_or_default());
            cfg.last_used_permission = Some(effective_preset.clone());
            cfg.last_used_service_tier = Some(req_service_tier.clone().unwrap_or_default());
        }

        let prompt_for_cli = match ide_handoff_context.as_deref().filter(|s| !s.is_empty()) {
            Some(ctx) => format!("{ctx}{final_prompt}"),
            None => final_prompt.clone(),
        };
        let active_account_home =
            if matches!(runtime_provider, AgentProvider::CodexCli | AgentProvider::ClaudeCli) {
                let settings_snapshot = self.inner.lock().unwrap().settings.clone();
                crate::agents::resolve_active_account_home(runtime_provider, &settings_snapshot)
            } else {
                None
            };
        let ndjson_line = adapter.format_stream_input_line(&prompt_for_cli)?;

        let now = chrono::Utc::now().to_rfc3339();
        let summary_prompt = clean_user_prompt(&display_prompt_raw)
            .unwrap_or_else(|| truncate_chars(&display_prompt_raw, 16_000));

        let use_persistent_stream =
            caps.persistent_stream && !wants_cli_stream_flags && !should_fork_session;
        // Capture pre-turn Git shadow checkpoint before dispatching turn (all CLI providers, including warm turns)
        let pre_turn_checkpoint = super::rewind::capture_turn_checkpoint(&dir_buf);

        // 3. Reuse an idle compatible persistent stream worker when the adapter supports it
        let mut stale_worker_pids: Vec<u32> = Vec::new();
        let warm_candidate: Option<(String, String, u32, Arc<Mutex<std::process::ChildStdin>>)> = {
            let mut g = self.inner.lock().unwrap();
            let canonical = use_persistent_stream
                .then_some(params.conversation_id)
                .flatten()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .and_then(|cid| {
                    g.sessions
                        .iter()
                        .find(|s| {
                            s.conversation_id == cid
                                || s.cli_conversation_id.as_deref() == Some(cid)
                        })
                        .map(|s| s.conversation_id.clone())
                });

            if let Some(ref canon) = canonical {
                let wk_key = if g.warm_workers.contains_key(canon) {
                    Some(canon.clone())
                } else {
                    resume_cli_cid
                        .as_ref()
                        .filter(|c| g.warm_workers.contains_key(*c))
                        .cloned()
                };
                if let Some(key) = wk_key {
                    let compatible = g.warm_workers.get(&key).is_some_and(|w| {
                        is_warm_worker_compatible(
                            w,
                            runtime_provider,
                            active_account_home.as_deref(),
                            &clean_ws,
                            &effective_preset,
                            req_model.as_deref(),
                            req_effort.as_deref(),
                        )
                    });
                    if compatible {
                        if let Some(w) = g.warm_workers.get_mut(&key) {
                            w.turn_active = true;
                            w.last_used_at = std::time::Instant::now();
                            let w_pid = w.pid;
                            let w_stdin = w.stdin.clone();
                            let w_model = w.model.clone();
                            let w_effort = w.effort.clone();
                            g.bg_pids.insert(canon.clone(), w_pid);
                            if let Some(sess) =
                                g.sessions.iter_mut().find(|s| s.conversation_id == *canon)
                            {
                                snapshot_logs_into_latest_turn(sess);
                                sess.status = "active".into();
                                sess.phase = "thinking".into();
                                sess.bg_running = true;
                                sess.runtime_provider = Some(runtime_provider);
                                sess.runtime_sandbox = runtime_sandbox.clone();
                                sess.runtime_approval = runtime_approval.clone();
                                sess.runtime_permission_preset = Some(effective_preset.clone());
                                if req_model.is_some() {
                                    sess.runtime_model = req_model.clone();
                                    sess.runtime_effort = req_effort.clone();
                                } else {
                                    // Preserve the warm worker's active model/effort when keeping "Current model"
                                    sess.runtime_model = w_model;
                                    sess.runtime_effort = w_effort;
                                }
                                sess.stop_requested = false;
                                sess.last_user_input = Some(summary_prompt.clone());
                                for prev_turn in &mut sess.turns {
                                    prev_turn.is_active = false;
                                }
                                sess.turns.push(SessionTurn {
                                    id: format!("turn-{}", sess.turns.len() + 1),
                                    user_prompt: summary_prompt.clone(),
                                    assistant_output: None,
                                    thinking: None,
                                    model_name: requested_display_model
                                        .clone()
                                        .or_else(|| sess.model_name.clone()),
                                    tool_calls_count: 0,
                                    files_touched_count: 0,
                                    focus_groups: Vec::new(),
                                    diffs: Vec::new(),
                                    question_exchanges: Vec::new(),
                                    artifacts: Vec::new(),
                                    started_at: Some(now.clone()),
                                    completed_at: None,
                                    is_active: true,
                                    checkpoint: pre_turn_checkpoint.clone(),
                                });
                                sess.latest_output = None;
                                sess.last_error = None;
                                sess.mid_process_note = Some("Warm session — reasoning…".into());
                                sess.current_focus = None;
                                sess.plan_steps.clear();
                                sess.focus_groups.clear();
                                sess.question_exchanges.clear();
                                sess.artifacts.clear();
                                sess.steps.clear();
                                sess.diffs.clear();
                                sess.updated_at = now.clone();
                            }
                            Some((canon.clone(), key, w_pid, w_stdin))
                        } else {
                            None
                        }
                    } else {
                        if let Some(old_w) = g.warm_workers.remove(&key) {
                            g.bg_pids.remove(&key);
                            g.bg_pids.remove(canon);
                            stale_worker_pids.push(old_w.pid);
                        }
                        None
                    }
                } else {
                    None
                }
            } else {
                None
            }
        };

        for old_pid in stale_worker_pids {
            let _ = kill_owned_child_tree(old_pid);
        }

        if let Some((canonical_cid, worker_key, w_pid, w_stdin)) = warm_candidate {
            let write_ok = {
                let mut pipe = w_stdin.lock().unwrap();
                pipe.write_all(ndjson_line.as_bytes()).is_ok() && pipe.flush().is_ok()
            };
            if write_ok {
                self.persist();
                self.broadcast_snapshot(Some("step"));
                let delivery = if runtime_provider == AgentProvider::Agy {
                    "warm_agy_stream".to_string()
                } else {
                    format!("warm_{}_stream", adapter.id())
                };
                return Ok(json!({
                    "ok": true,
                    "delivery": delivery,
                    "conversationId": canonical_cid,
                    "pid": w_pid
                }));
            }
            let dead_pid = {
                let mut g = self.inner.lock().unwrap();
                g.bg_pids.remove(&worker_key);
                g.bg_pids.remove(&canonical_cid);
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == canonical_cid)
                {
                    if sess
                        .turns
                        .last()
                        .is_some_and(|t| t.is_active && t.assistant_output.is_none())
                    {
                        sess.turns.pop();
                    }
                }
                g.warm_workers.remove(&worker_key).map(|w| w.pid)
            };
            if let Some(dp) = dead_pid {
                let _ = kill_owned_child_tree(dp);
            }
        }

        let evicted_pids: Vec<u32> = if use_persistent_stream {
            let mut g = self.inner.lock().unwrap();
            let mut evicted = Vec::new();
            while g.warm_workers.len() >= 4 {
                let oldest_idle = g
                    .warm_workers
                    .iter()
                    .filter(|(_, w)| !w.turn_active)
                    .min_by_key(|(_, w)| w.last_used_at)
                    .map(|(k, _)| k.clone());
                let Some(ev_key) = oldest_idle else {
                    break;
                };
                if let Some(old_w) = g.warm_workers.remove(&ev_key) {
                    g.bg_pids.remove(&ev_key);
                    evicted.push(old_w.pid);
                }
            }
            evicted
        } else {
            Vec::new()
        };
        for ev_pid in evicted_pids {
            let _ = kill_owned_child_tree(ev_pid);
        }

        // 4. Spawn fresh CLI process via the owning AgentAdapter
        let turn_req = AgentTurnRequest {
            workspace_dir: &dir_buf,
            resume_conversation_id: resume_cli_cid.as_deref(),
            prompt: &prompt_for_cli,
            model: req_model.as_deref(),
            effort: req_effort.as_deref(),
            permission_preset: Some(effective_preset.as_str()),
            sandbox_mode: runtime_sandbox.as_deref(),
            approval_policy: runtime_approval.as_deref(),
            images: &saved_paths,
            persistent_stream: use_persistent_stream,
            account_home: active_account_home.as_deref(),
            service_tier: req_service_tier.as_deref(),
            orchestrator_planner: resolved_orch_planner.as_deref(),
            orchestrator_executor: if runtime_provider == AgentProvider::ClaudeCli {
                params.custom_agent
            } else {
                resolved_orch_executor.as_deref().or(saved_orch_executor.as_deref())
            },
            remote_agent: params.remote_agent.unwrap_or(false),
            remote_project: params.remote_project,
            new_project: params.new_project.unwrap_or(false),
            disable_slash_commands: params.disable_slash_commands.unwrap_or(false),
            json_schema: params.json_schema,
            sandbox_enabled: resolved_sandbox_enabled,
            extra_dirs: &resolved_extra_dirs,
            custom_agent: resolved_custom_agent.as_deref(),
            fork_session: should_fork_session,
        };
        let mut child = adapter.spawn_turn(&agent_cli, &turn_req)?;
        let pid = child.id();

        let worker_stdin = if use_persistent_stream {
            let Some(mut child_stdin) = child.stdin.take() else {
                let _ = kill_owned_child_tree(pid);
                return Err(format!(
                    "Failed to capture stdin for persistent {} worker",
                    adapter.display_name()
                ));
            };
            if child_stdin.write_all(ndjson_line.as_bytes()).is_err()
                || child_stdin.flush().is_err()
            {
                let _ = kill_owned_child_tree(pid);
                return Err(format!(
                    "Failed writing initial prompt to persistent {} stdin",
                    adapter.display_name()
                ));
            }
            Some(Arc::new(Mutex::new(child_stdin)))
        } else {
            None
        };
        let child_stdout = child.stdout.take();
        let child_stderr = child.stderr.take();

        let tracked_cid = {
            let mut g = self.inner.lock().unwrap();
            let existing_cid = params
                .conversation_id
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .and_then(|cid| {
                    g.sessions
                        .iter()
                        .find(|s| {
                            s.conversation_id == cid
                                || s.cli_conversation_id.as_deref() == Some(cid)
                        })
                        .map(|s| s.conversation_id.clone())
                });

            let resolved_cid = if let Some(canonical) = existing_cid {
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == canonical)
                {
                    snapshot_logs_into_latest_turn(sess);
                    sess.status = "active".into();
                    sess.phase = "thinking".into();
                    sess.bg_running = true;
                    sess.runtime_provider = Some(runtime_provider);
                    sess.runtime_sandbox = runtime_sandbox.clone();
                    sess.runtime_approval = runtime_approval.clone();
                    sess.runtime_permission_preset = Some(effective_preset.clone());
                    sess.runtime_model = req_model.clone();
                    sess.runtime_effort = req_effort.clone();
                    sess.runtime_service_tier = req_service_tier.clone();
                    sess.stop_requested = false;
                    sess.last_user_input = Some(summary_prompt.clone());
                    if let Some(m) = requested_display_model.clone() {
                        sess.model_name = Some(m);
                    }
                    for prev_turn in &mut sess.turns {
                        prev_turn.is_active = false;
                    }
                    sess.turns.push(SessionTurn {
                        id: format!("turn-{}", sess.turns.len() + 1),
                        user_prompt: summary_prompt.clone(),
                        assistant_output: None,
                        thinking: None,
                        model_name: requested_display_model
                            .clone()
                            .or_else(|| sess.model_name.clone()),
                        tool_calls_count: 0,
                        files_touched_count: 0,
                        focus_groups: Vec::new(),
                        diffs: Vec::new(),
                        question_exchanges: Vec::new(),
                        artifacts: Vec::new(),
                        started_at: Some(now.clone()),
                        completed_at: None,
                        is_active: true,
                        checkpoint: pre_turn_checkpoint.clone(),
                    });
                    sess.latest_output = None;
                    sess.last_error = None;
                    sess.mid_process_note = Some(format!("Starting {}…", adapter.display_name()));
                    sess.current_focus = None;
                    sess.plan_steps.clear();
                    sess.focus_groups.clear();
                    sess.question_exchanges.clear();
                    sess.artifacts.clear();
                    sess.steps.clear();
                    sess.diffs.clear();
                    sess.updated_at = now.clone();
                }
                canonical
            } else {
                let pending_id = format!("pending-{}", uuid::Uuid::new_v4().simple());
                g.sessions.insert(
                    0,
                    AgentSession {
                        conversation_id: pending_id.clone(),
                        agent: adapter.id().into(),
                        runtime_provider: Some(runtime_provider),
                        runtime_sandbox: runtime_sandbox.clone(),
                        runtime_approval: runtime_approval.clone(),
                        runtime_permission_preset: Some(effective_preset.clone()),
                        runtime_model: req_model.clone(),
                        runtime_effort: req_effort.clone(),
                        workspace_path: clean_ws.clone(),
                        workspace_name: ws_name,
                        git_branch: worktree_info
                            .as_ref()
                            .map(|w| w.branch.clone())
                            .or_else(|| detect_git_branch_for_dir(&clean_ws)),
                        model_name: requested_display_model.clone(),
                        custom_title: None,
                        last_user_input: Some(summary_prompt.clone()),
                        status: "active".into(),
                        phase: "thinking".into(),
                        current_focus: None,
                        mid_process_note: Some(format!("Starting {}…", adapter.display_name())),
                        latest_thinking: None,
                        latest_output: None,
                        plan_steps: Vec::new(),
                        focus_groups: Vec::new(),
                        question_exchanges: Vec::new(),
                        artifacts: Vec::new(),
                        turns: vec![SessionTurn {
                            id: "turn-1".into(),
                            user_prompt: summary_prompt,
                            assistant_output: None,
                            thinking: None,
                            model_name: requested_display_model.clone(),
                            tool_calls_count: 0,
                            files_touched_count: 0,
                            focus_groups: Vec::new(),
                            diffs: Vec::new(),
                            question_exchanges: Vec::new(),
                            artifacts: Vec::new(),
                            started_at: Some(now.clone()),
                            completed_at: None,
                            is_active: true,
                            checkpoint: pre_turn_checkpoint,
                        }],
                        transcript_path: None,
                        queued_messages: Vec::new(),
                        stop_requested: false,
                        bg_running: true,
                        cli_conversation_id: None,
                        last_error: None,
                        active_tool: None,
                        steps: Vec::new(),
                        diffs: Vec::new(),
                        subagents: Vec::new(),
                        process_chain: Vec::new(),
                        started_at: now.clone(),
                        updated_at: now,
                        commands_count: 0,
                        files_touched_count: 0,
                        context_used_tokens: None,
                        context_window_tokens: None,
                        session_cost_usd: None,
                        available_commands: Vec::new(),
                        runtime_sandbox_enabled: false,
                        runtime_extra_dirs: Vec::new(),
                        runtime_custom_agent: None,
                        runtime_service_tier: req_service_tier.clone(),
                        runtime_orchestrator_planner: None,
                        runtime_orchestrator_executor: None,
                        rewind_context_prompt: None,
                        fork_on_next_turn: false,
                        worktree: worktree_info,
                    },
                );
                pending_id
            };

            g.bg_pids.insert(resolved_cid.clone(), pid);
            if let Some(stdin) = worker_stdin.as_ref() {
                g.warm_workers.insert(
                    resolved_cid.clone(),
                    WarmAgyWorker {
                        pid,
                        stdin: stdin.clone(),
                        provider: runtime_provider,
                        account_home: active_account_home.clone(),
                        permission_preset: effective_preset,
                        model: req_model,
                        effort: req_effort,
                        workspace_path: clean_ws,
                        turn_active: true,
                        last_used_at: std::time::Instant::now(),
                    },
                );
            }
            resolved_cid
        };

        self.persist();
        self.broadcast_snapshot(Some("step"));

        // Drain stderr on a dedicated lightweight thread so pipe never blocks
        let stderr_lines: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
        let stderr_buf_clone = stderr_lines.clone();
        let stderr_handle = std::thread::spawn(move || {
            if let Some(err_stream) = child_stderr {
                for line in BufReader::new(err_stream).lines().map_while(Result::ok) {
                    let trimmed = line.trim().to_string();
                    if trimmed.is_empty() {
                        continue;
                    }
                    let mut buf = stderr_buf_clone.lock().unwrap();
                    if buf.len() < 64 {
                        buf.push(trimmed);
                    }
                }
            }
        });

        // Stream provider-neutral `AgentStreamEvent`s from the adapter
        let reaper_core = self.clone();
        let reaper_account_home = active_account_home.clone();
        tokio::task::spawn_blocking(move || {
            let adapter = adapter_for(runtime_provider);
            let caps = adapter.capabilities();
            let hooks_active = compute_hooks_active_for_provider(
                runtime_provider,
                runtime_provider == AgentProvider::Agy
                    && reaper_core.cached_agy_hooks(false).nova_enabled,
                reaper_account_home.as_deref(),
            );
            let record_stream_steps = !hooks_active;

            let mut active_cid = tracked_cid;
            let mut streamed_text = String::new();
            let mut captured_stdout_err: Option<String> = None;
            let mut last_broadcast = std::time::Instant::now();

            if let Some(out_stream) = child_stdout {
                for line in BufReader::new(out_stream).lines().map_while(Result::ok) {
                    let trimmed = line.trim();
                    if trimmed.is_empty() {
                        continue;
                    }
                    if !trimmed.starts_with('{') {
                        if let Some(err) = adapter.parse_non_json_error(trimmed) {
                            if captured_stdout_err.is_none() {
                                captured_stdout_err = Some(err);
                            }
                        }
                        continue;
                    }
                    let Some(event) = adapter.parse_stream_line(trimmed) else {
                        continue;
                    };

                    let mut should_broadcast = false;
                    let ev_now = chrono::Utc::now().to_rfc3339();

                    match event {
                        AgentStreamEvent::Init {
                            conversation_id: cli_cid,
                            model: raw_model,
                        } => {
                            let init_model = raw_model.as_deref().and_then(humanize_model_name);
                            let mut g = reaper_core.inner.lock().unwrap();
                            let pid_cid = g
                                .bg_pids
                                .iter()
                                .find(|(_, &p)| p == pid)
                                .map(|(k, _)| k.clone())
                                .or_else(|| {
                                    g.warm_workers
                                        .iter()
                                        .find(|(_, w)| w.pid == pid)
                                        .map(|(k, _)| k.clone())
                                });
                            let mut promoted_pair: Option<(String, String)> = None;
                            if let Some(sess) = g.sessions.iter_mut().find(|s| {
                                s.conversation_id == active_cid
                                    || pid_cid.as_deref() == Some(s.conversation_id.as_str())
                                    || cli_cid.as_deref().is_some_and(|c| {
                                        s.conversation_id == c
                                            || s.cli_conversation_id.as_deref() == Some(c)
                                    })
                            }) {
                                if let Some(ref cid_val) = cli_cid {
                                    sess.cli_conversation_id = Some(cid_val.clone());
                                    if sess.conversation_id.starts_with("pending-") {
                                        let old = sess.conversation_id.clone();
                                        sess.conversation_id = cid_val.clone();
                                        promoted_pair = Some((old, cid_val.clone()));
                                    }
                                }
                                active_cid = sess.conversation_id.clone();
                                if let Some(m) = init_model {
                                    sess.model_name = Some(m.clone());
                                    if let Some(t) = sess.turns.iter_mut().rfind(|t| t.is_active) {
                                        t.model_name = Some(m);
                                    }
                                }
                                if caps.ide_hook_observation && sess.transcript_path.is_none() {
                                    sess.transcript_path = discover_transcript_path(
                                        &sess.conversation_id,
                                        None,
                                        &Value::Null,
                                    )
                                    .or_else(|| {
                                        cli_cid.as_deref().and_then(|c| {
                                            discover_transcript_path(c, None, &Value::Null)
                                        })
                                    });
                                }
                                sess.mid_process_note =
                                    Some("Connected — preparing prompt…".into());
                                sess.updated_at = ev_now;
                                should_broadcast = true;
                            }
                            if let Some((old, new_id)) = promoted_pair {
                                if let Some(p) = g.bg_pids.remove(&old) {
                                    g.bg_pids.insert(new_id.clone(), p);
                                }
                                if let Some(w) = g.warm_workers.remove(&old) {
                                    g.warm_workers.insert(new_id, w);
                                }
                            }
                        }
                        AgentStreamEvent::UserInputAccepted => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                sess.phase = "thinking".into();
                                sess.mid_process_note = Some("Prompt accepted — reasoning…".into());
                                sess.updated_at = ev_now;
                                should_broadcast = true;
                            }
                        }
                        AgentStreamEvent::ResponseStarted => {
                            if streamed_text.is_empty() {
                                let mut g = reaper_core.inner.lock().unwrap();
                                if let Some(sess) = g
                                    .sessions
                                    .iter_mut()
                                    .find(|s| s.conversation_id == active_cid)
                                {
                                    sess.phase = "working".into();
                                    sess.mid_process_note = Some("Generating response…".into());
                                    sess.updated_at = ev_now;
                                    should_broadcast = true;
                                }
                            }
                        }
                        AgentStreamEvent::TextDelta { delta } => {
                            if !delta.is_empty() {
                                streamed_text.push_str(&delta);
                                let truncated = truncate_chars(streamed_text.trim(), 8_500);
                                let mut g = reaper_core.inner.lock().unwrap();
                                if let Some(sess) = g
                                    .sessions
                                    .iter_mut()
                                    .find(|s| s.conversation_id == active_cid)
                                {
                                    sess.latest_output = Some(truncated.clone());
                                    if let Some(t) = sess.turns.iter_mut().rfind(|t| t.is_active) {
                                        t.assistant_output = Some(truncated);
                                    }
                                    sess.phase = "working".into();
                                    sess.mid_process_note = None;
                                    sess.updated_at = ev_now;
                                    if last_broadcast.elapsed().as_millis() >= 120 {
                                        should_broadcast = true;
                                    }
                                }
                            }
                        }
                        AgentStreamEvent::Reasoning { text } => {
                            if !text.trim().is_empty() {
                                let mut g = reaper_core.inner.lock().unwrap();
                                if let Some(sess) = g
                                    .sessions
                                    .iter_mut()
                                    .find(|s| s.conversation_id == active_cid)
                                {
                                    let trimmed = truncate_chars(text.trim(), 2_000);
                                    sess.latest_thinking = Some(trimmed.clone());
                                    if let Some(t) = sess.turns.iter_mut().rfind(|t| t.is_active) {
                                        t.thinking = Some(trimmed);
                                    }
                                    sess.phase = "thinking".into();
                                    sess.updated_at = ev_now;
                                    should_broadcast = true;
                                }
                            }
                        }
                        AgentStreamEvent::ToolStarted {
                            call_id,
                            tool_name,
                            summary,
                            detail,
                            verb,
                            file_path,
                        } => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_stream_tool_start(
                                    sess,
                                    call_id,
                                    tool_name,
                                    summary,
                                    detail,
                                    verb,
                                    file_path,
                                    record_stream_steps,
                                    &ev_now,
                                );
                                should_broadcast = true;
                            }
                        }
                        AgentStreamEvent::ToolCompleted {
                            call_id,
                            tool_name,
                            summary,
                            detail,
                            status,
                            file_path,
                        } => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_stream_tool_complete(
                                    sess,
                                    call_id,
                                    tool_name,
                                    summary,
                                    detail,
                                    status,
                                    file_path,
                                    record_stream_steps,
                                    &ev_now,
                                );
                                should_broadcast = true;
                            }
                        }
                        AgentStreamEvent::FileEdited {
                            file_path,
                            added_lines,
                            removed_lines,
                            unified_diff,
                        } => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_stream_file_edit(
                                    sess,
                                    file_path,
                                    added_lines,
                                    removed_lines,
                                    unified_diff,
                                    &ev_now,
                                );
                                should_broadcast = true;
                            }
                        }
                        AgentStreamEvent::ErrorMessage { message } => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                sess.phase = "error".into();
                                sess.mid_process_note = Some("Finalizing error details…".into());
                                sess.last_error = Some(truncate_chars(&message, 500));
                                sess.updated_at = ev_now;
                                should_broadcast = true;
                            }
                        }
                        AgentStreamEvent::UsageUpdate {
                            used_tokens,
                            window_tokens,
                            cost_usd,
                        } => {
                            let mut g = reaper_core.inner.lock().unwrap();
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_session_usage_telemetry(
                                    sess,
                                    Some(used_tokens),
                                    window_tokens,
                                    cost_usd,
                                );
                                sess.updated_at = ev_now;
                                if last_broadcast.elapsed().as_millis() >= 120 {
                                    should_broadcast = true;
                                }
                            }
                        }
                        AgentStreamEvent::TurnResult {
                            ok: turn_ok,
                            response: resp_str,
                            error: err_str,
                            used_tokens,
                            window_tokens,
                            cost_usd,
                        } => {
                            let err_for_turn = err_str
                                .or_else(|| {
                                    (!turn_ok).then(|| captured_stdout_err.clone()).flatten()
                                })
                                .or_else(|| {
                                    (!turn_ok).then(|| {
                                        format!("{} returned an error.", adapter.display_name())
                                    })
                                });
                            let fallback_stream = (!streamed_text.trim().is_empty())
                                .then(|| streamed_text.trim().to_string());
                            let final_out = resp_str.or(fallback_stream);

                            let mut tp_to_backfill: Option<String> = None;
                            let mut warm_next_queued: Option<NextQueuedDispatch> = None;
                            {
                                let mut g = reaper_core.inner.lock().unwrap();
                                let pid_cid = g
                                    .bg_pids
                                    .iter()
                                    .find(|(_, &p)| p == pid)
                                    .map(|(k, _)| k.clone());
                                if let Some(sess) = g.sessions.iter_mut().find(|s| {
                                    s.conversation_id == active_cid
                                        || pid_cid.as_deref() == Some(s.conversation_id.as_str())
                                }) {
                                    active_cid = sess.conversation_id.clone();
                                    apply_session_usage_telemetry(
                                        sess,
                                        used_tokens,
                                        window_tokens,
                                        cost_usd,
                                    );
                                    Self::finalize_session_turn(
                                        sess,
                                        turn_ok,
                                        final_out.as_deref(),
                                        err_for_turn.clone(),
                                        &ev_now,
                                    );
                                    if caps.ide_hook_observation && sess.transcript_path.is_none() {
                                        sess.transcript_path = discover_transcript_path(
                                            &sess.conversation_id,
                                            None,
                                            &Value::Null,
                                        )
                                        .or_else(|| {
                                            sess.cli_conversation_id.as_deref().and_then(|c| {
                                                discover_transcript_path(c, None, &Value::Null)
                                            })
                                        });
                                    }
                                    tp_to_backfill = sess.transcript_path.clone();
                                }
                                if turn_ok {
                                    if let Some(w) = g.warm_workers.get_mut(&active_cid) {
                                        w.turn_active = false;
                                        w.last_used_at = std::time::Instant::now();
                                        if let Some(sess) = g
                                            .sessions
                                            .iter_mut()
                                            .find(|s| s.conversation_id == active_cid)
                                        {
                                            warm_next_queued = pop_next_queued_dispatch(sess);
                                        }
                                    }
                                } else {
                                    g.warm_workers.remove(&active_cid);
                                    g.warm_workers.retain(|_, w| w.pid != pid);
                                    g.bg_pids.remove(&active_cid);
                                    g.bg_pids.retain(|_, &mut p| p != pid);
                                }
                            }

                            reaper_core.persist();
                            reaper_core.broadcast_snapshot(Some(if turn_ok {
                                "ready"
                            } else {
                                "denied"
                            }));

                            if let Some(nq) = warm_next_queued {
                                let q_core = reaper_core.clone();
                                tokio::spawn(async move {
                                    let _ = tokio::task::spawn_blocking(move || {
                                        run_queued_dispatch(&q_core, nq);
                                    })
                                    .await;
                                });
                            }

                            if caps.ide_hook_observation {
                                if let Some(tp) = tp_to_backfill {
                                    let bf_core = reaper_core.clone();
                                    let bf_cid = active_cid.clone();
                                    tokio::spawn(async move {
                                        tokio::time::sleep(std::time::Duration::from_millis(180))
                                            .await;
                                        if let Ok(Some(ins)) =
                                            tokio::task::spawn_blocking(move || {
                                                read_transcript_insights(&tp)
                                            })
                                            .await
                                        {
                                            let mut changed = false;
                                            {
                                                let mut g = bf_core.inner.lock().unwrap();
                                                if let Some(sess) =
                                                    g.sessions.iter_mut().find(|s| {
                                                        s.conversation_id == bf_cid
                                                            || s.cli_conversation_id.as_deref()
                                                                == Some(bf_cid.as_str())
                                                    })
                                                {
                                                    changed =
                                                        apply_insights_to_session(sess, ins, true);
                                                }
                                            }
                                            if changed {
                                                bf_core.broadcast_snapshot(None);
                                            }
                                        }
                                    });
                                }
                            }

                            streamed_text.clear();
                            captured_stdout_err = None;
                            last_broadcast = std::time::Instant::now();
                        }
                    }

                    if should_broadcast {
                        last_broadcast = std::time::Instant::now();
                        reaper_core.broadcast_snapshot(None);
                    }
                }
            }

            let exit_ok = child.wait().map(|s| s.success()).unwrap_or(false);
            let _ = stderr_handle.join();

            let captured_stderr_err = {
                let buf = stderr_lines.lock().unwrap();
                buf.iter()
                    .rev()
                    .find(|l| !l.to_ascii_lowercase().starts_with("warning:"))
                    .or_else(|| buf.last())
                    .cloned()
            };

            let mut next_queued: Option<NextQueuedDispatch> = None;
            let now_done = chrono::Utc::now().to_rfc3339();
            let mut changed = false;
            {
                let mut g = reaper_core.inner.lock().unwrap();
                let matching_cid = g
                    .bg_pids
                    .iter()
                    .find(|(_, &p)| p == pid)
                    .map(|(k, _)| k.clone())
                    .or_else(|| {
                        g.warm_workers
                            .iter()
                            .find(|(_, w)| w.pid == pid)
                            .map(|(k, _)| k.clone())
                    })
                    .unwrap_or_else(|| active_cid.clone());
                g.bg_pids.remove(&matching_cid);
                g.warm_workers.remove(&matching_cid);
                g.bg_pids.retain(|_, &mut p| p != pid);
                g.warm_workers.retain(|_, w| w.pid != pid);

                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == matching_cid || s.conversation_id == active_cid)
                {
                    let was_stopped = sess.stop_requested;
                    sess.stop_requested = false;
                    if sess.bg_running
                        || sess.status == "active"
                        || sess.status == "waiting_approval"
                    {
                        let effective_ok = exit_ok || was_stopped;
                        let fallback_out = (!streamed_text.trim().is_empty())
                            .then(|| streamed_text.trim().to_string());
                        let err_msg =
                            if effective_ok {
                                None
                            } else {
                                Some(captured_stdout_err.or(captured_stderr_err).unwrap_or_else(
                                    || format!("{} exited with an error.", adapter.display_name()),
                                ))
                            };
                        Self::finalize_session_turn(
                            sess,
                            effective_ok,
                            fallback_out.as_deref(),
                            err_msg,
                            &now_done,
                        );
                        changed = true;
                    }
                    if let Some(nq) = pop_next_queued_dispatch(sess) {
                        next_queued = Some(nq);
                        changed = true;
                    }
                }
            }
            if changed {
                reaper_core.persist();
                reaper_core.broadcast_snapshot(Some(if exit_ok { "ready" } else { "denied" }));
            }
            if let Some(nq) = next_queued {
                run_queued_dispatch(&reaper_core, nq);
            }
        });

        Ok(json!({
            "ok": true,
            "delivery": format!("headless_{}", adapter.id()),
            "pid": pid
        }))
    }

    /// Gracefully terminates all warm persistent worker processes, ACP workers, and background PIDs.
    pub fn shutdown_warm_workers(&self) {
        let mut pids: Vec<u32> = Vec::new();
        {
            let mut g = self.inner.lock().unwrap();
            for (_, w) in g.warm_workers.drain() {
                if !pids.contains(&w.pid) {
                    pids.push(w.pid);
                }
            }
            for (_, w) in g.acp_workers.drain() {
                let p = w.client.pid();
                if !pids.contains(&p) {
                    pids.push(p);
                }
            }
            for (_, p) in g.bg_pids.drain() {
                if !pids.contains(&p) {
                    pids.push(p);
                }
            }
        }
        {
            let mut tasks = self.dev_tasks.lock().unwrap();
            for (_, t) in tasks.drain() {
                if let Some(p) = t.lock().unwrap().info.pid {
                    if !pids.contains(&p) {
                        pids.push(p);
                    }
                }
            }
        }
        crate::system_tools::set_process_keep_awake(false);
        for pid in pids {
            let _ = kill_owned_child_tree(pid);
        }
        let _ = crate::agy_admin::stop_agy_mic_serve();
    }
}

pub(crate) fn compute_hooks_active_for_provider(
    provider: AgentProvider,
    agy_hooks_enabled: bool,
    claude_account_home: Option<&std::path::Path>,
) -> bool {
    match provider {
        AgentProvider::Agy => agy_hooks_enabled,
        AgentProvider::ClaudeCli => crate::claude_admin::are_hooks_installed(claude_account_home),
        AgentProvider::CodexCli => false,
    }
}

pub(crate) fn apply_session_usage_telemetry(
    sess: &mut AgentSession,
    used_tokens: Option<u64>,
    window_tokens: Option<u64>,
    cost_usd: Option<f64>,
) {
    if let Some(used) = used_tokens {
        sess.context_used_tokens = Some(used);
    }
    if let Some(win) = window_tokens.filter(|&w| w > 0) {
        sess.context_window_tokens = Some(sess.context_window_tokens.map_or(win, |prev| prev.max(win)));
    }
    if let Some(cost) = cost_usd {
        sess.session_cost_usd = Some(cost);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hooks_active_scoping_isolates_agy_claude_and_codex() {
        let root = std::env::temp_dir().join(format!("nova-dispatch-hooks-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&root).unwrap();

        // AGY hooks enabled must NOT disable streamed steps for Claude (when Claude hooks aren't installed) or Codex
        assert!(compute_hooks_active_for_provider(AgentProvider::Agy, true, None));
        assert!(!compute_hooks_active_for_provider(
            AgentProvider::ClaudeCli,
            true,
            Some(&root)
        ));
        assert!(!compute_hooks_active_for_provider(
            AgentProvider::CodexCli,
            true,
            Some(&root)
        ));

        // When Claude profile settings.json configures NOVA hooks (`--source claude`), Claude hooks_active is true
        std::fs::write(
            root.join("settings.json"),
            r#"{"hooks":{"PreToolUse":[{"hooks":[{"command":"nova-hook.exe --source claude"}]}]}}"#,
        )
        .unwrap();
        assert!(compute_hooks_active_for_provider(
            AgentProvider::ClaudeCli,
            false,
            Some(&root)
        ));

        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn warm_worker_compatibility_isolates_provider_and_account_home() {
        let mut child = crate::agents::silent_std_command("cmd")
            .args(["/c", "exit 0"])
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let stdin = Arc::new(Mutex::new(child.stdin.take().unwrap()));
        let home_a = PathBuf::from("C:\\nova\\profiles\\claude\\work");
        let home_b = PathBuf::from("C:\\nova\\profiles\\claude\\personal");
        let worker = WarmAgyWorker {
            pid: child.id(),
            stdin,
            provider: AgentProvider::ClaudeCli,
            account_home: Some(home_a.clone()),
            permission_preset: "acceptEdits".into(),
            model: Some("sonnet".into()),
            effort: Some("high".into()),
            workspace_path: "C:\\repo".into(),
            turn_active: false,
            last_used_at: std::time::Instant::now(),
        };

        assert!(is_warm_worker_compatible(
            &worker,
            AgentProvider::ClaudeCli,
            Some(&home_a),
            "c:/repo/",
            "acceptEdits",
            Some("sonnet"),
            Some("high"),
        ));
        assert!(!is_warm_worker_compatible(
            &worker,
            AgentProvider::Agy,
            Some(&home_a),
            "C:\\repo",
            "acceptEdits",
            Some("sonnet"),
            Some("high"),
        ));
        assert!(!is_warm_worker_compatible(
            &worker,
            AgentProvider::ClaudeCli,
            Some(&home_b),
            "C:\\repo",
            "acceptEdits",
            Some("sonnet"),
            Some("high"),
        ));

        let _ = child.wait();
    }
}
