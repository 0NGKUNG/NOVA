//! Provider-agnostic agent prompt dispatcher, persistent stream worker pool,
//! and typed `AgentStreamEvent` reducer.

use super::{
    apply_insights_to_session, clean_user_prompt, detect_git_branch_for_dir,
    discover_transcript_path, humanize_model_name, read_transcript_insights,
    snapshot_logs_into_latest_turn, truncate_chars, AppCore,
};
use crate::agents::AgentProviderExt;
use crate::agents::{adapter_for, agy, AgentProvider, AgentStreamEvent, AgentTurnRequest};
use crate::models::{AgentSession, SessionTurn};
use crate::system_tools::{
    kill_owned_child_tree, save_file_attachment_to_disk, save_image_data_url_to_disk,
};
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use super::cli_stream::{
    apply_stream_file_edit, apply_stream_tool_complete, apply_stream_tool_start, ToolCompleteEvent,
    ToolStartEvent,
};
use super::warm_pool::is_warm_worker_compatible;
pub use super::warm_pool::WarmAgyWorker;
mod fresh_spawn;
mod warm_reuse;

use fresh_spawn::FreshSpawnCtx;
use warm_reuse::WarmReuseCtx;

pub(super) struct NextQueuedDispatch {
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

pub(super) fn pop_next_queued_dispatch(sess: &mut AgentSession) -> Option<NextQueuedDispatch> {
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

pub(super) fn run_queued_dispatch(core: &AppCore, nq: NextQueuedDispatch) {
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

pub struct DispatchPromptParams<'a> {
    pub workspace_path: &'a str,
    pub conversation_id: Option<&'a str>,
    pub prompt: &'a str,
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
    pub requested_provider: Option<&'a str>,
    pub requested_permission_preset: Option<&'a str>,
    #[allow(dead_code)] // Reserved for provider-specific sandbox/approval policies
    pub requested_sandbox: Option<&'a str>,
    #[allow(dead_code)]
    pub requested_approval: Option<&'a str>,
    pub sandbox_enabled: Option<bool>,
    pub extra_dirs: Option<&'a [String]>,
    pub custom_agent: Option<&'a str>,
    pub remote_agent: Option<bool>,
    pub remote_project: Option<&'a str>,
    pub new_project: Option<bool>,
    pub disable_slash_commands: Option<bool>,
    pub json_schema: Option<&'a str>,
    #[allow(dead_code)]
    pub service_tier: Option<&'a str>,
    pub orchestrator_planner: Option<&'a str>,
    pub orchestrator_executor: Option<&'a str>,
    pub image_data_url: Option<&'a str>,
    pub images: Option<&'a [(String, Option<String>)]>,
    pub files: Option<&'a [crate::models::FileAttachmentInput]>,
    pub use_worktree: Option<bool>,
    pub worktree_branch: Option<&'a str>,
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
            _saved_sandbox,
            _saved_approval,
            saved_preset,
            saved_model,
            saved_effort,
            _saved_service_tier,
            saved_orch_planner,
            saved_orch_executor,
        ) = {
            let g = crate::lock_unpoisoned(&self.inner);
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
                let mut g = crate::lock_unpoisoned(&self.inner);
                if let Some(sess) = g.sessions.iter_mut().find(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                }) {
                    if sess.bg_running
                        || sess.status == "active"
                        || sess.status == "waiting_approval"
                    {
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
            let g = crate::lock_unpoisoned(&self.inner);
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

        let (runtime_sandbox, runtime_approval): (Option<String>, Option<String>) = (None, None);

        let resolved_ws = {
            let g = crate::lock_unpoisoned(&self.inner);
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
            let mut g = crate::lock_unpoisoned(&self.inner);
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
            .filter(|e| matches!(*e, "low" | "medium" | "high" | "xhigh" | "max"))
            .map(str::to_string)
            .or_else(|| (!caps.persistent_stream).then_some(saved_effort).flatten());

        let req_service_tier: Option<String> = None;

        let (
            resolved_sandbox_enabled,
            resolved_extra_dirs,
            resolved_custom_agent,
            resolved_orch_planner,
            resolved_orch_executor,
        ) = if runtime_provider == AgentProvider::Agy {
            let g = crate::lock_unpoisoned(&self.inner);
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
            let mut g = crate::lock_unpoisoned(&self.inner);
            let provider_key = adapter.id().to_string();
            g.settings.last_used_agent_provider = Some(provider_key.clone());
            let cfg = g.settings.agent_configs.entry(provider_key).or_default();
            cfg.last_used_model = Some(req_model.clone().unwrap_or_default());
            cfg.last_used_effort = Some(req_effort.clone().unwrap_or_default());
            cfg.last_used_permission = Some(effective_preset.clone());
        }

        let prompt_for_cli = match ide_handoff_context.as_deref().filter(|s| !s.is_empty()) {
            Some(ctx) => format!("{ctx}{final_prompt}"),
            None => final_prompt.clone(),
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
        if let Some(res) = self.try_dispatch_warm_worker(WarmReuseCtx {
            conversation_id: params.conversation_id,
            adapter,
            runtime_provider,
            clean_ws: &clean_ws,
            effective_preset: &effective_preset,
            runtime_sandbox: &runtime_sandbox,
            runtime_approval: &runtime_approval,
            req_model: &req_model,
            req_effort: &req_effort,
            requested_display_model: &requested_display_model,
            resume_cli_cid: &resume_cli_cid,
            summary_prompt: &summary_prompt,
            ndjson_line: &ndjson_line,
            now: &now,
            use_persistent_stream,
            pre_turn_checkpoint: pre_turn_checkpoint.clone(),
        }) {
            return res;
        }

        // 4. Spawn fresh CLI process via the owning AgentAdapter
        self.spawn_fresh_cli_turn(FreshSpawnCtx {
            params: &params,
            adapter,
            runtime_provider,
            agent_cli: &agent_cli,
            dir_buf: &dir_buf,
            ws_name: &ws_name,
            clean_ws: &clean_ws,
            effective_preset: &effective_preset,
            runtime_sandbox: &runtime_sandbox,
            runtime_approval: &runtime_approval,
            req_model: &req_model,
            req_effort: &req_effort,
            req_service_tier: &req_service_tier,
            requested_display_model: &requested_display_model,
            resume_cli_cid: &resume_cli_cid,
            saved_paths: &saved_paths,
            prompt_for_cli: &prompt_for_cli,
            summary_prompt: &summary_prompt,
            ndjson_line: &ndjson_line,
            now: &now,
            use_persistent_stream,
            should_fork_session,
            resolved_sandbox_enabled,
            resolved_extra_dirs: &resolved_extra_dirs,
            resolved_custom_agent: &resolved_custom_agent,
            resolved_orch_planner: &resolved_orch_planner,
            resolved_orch_executor: &resolved_orch_executor,
            saved_orch_executor: &saved_orch_executor,
            worktree_info: &worktree_info,
            pre_turn_checkpoint,
        })
    }
}

pub(crate) fn compute_hooks_active_for_provider(
    _provider: AgentProvider,
    agy_hooks_enabled: bool,
) -> bool {
    agy_hooks_enabled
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
        sess.context_window_tokens =
            Some(sess.context_window_tokens.map_or(win, |prev| prev.max(win)));
    }
    if let Some(cost) = cost_usd {
        sess.session_cost_usd = Some(cost);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hooks_active_scoping_tracks_agy_hooks() {
        assert!(compute_hooks_active_for_provider(AgentProvider::Agy, true));
        assert!(!compute_hooks_active_for_provider(
            AgentProvider::Agy,
            false
        ));
    }

    #[test]
    fn warm_worker_compatibility_checks_workspace_and_model() {
        let mut child = crate::agents::silent_std_command("true")
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let stdin = Arc::new(Mutex::new(child.stdin.take().unwrap()));
        let worker = WarmAgyWorker {
            pid: child.id(),
            stdin,
            provider: AgentProvider::Agy,
            permission_preset: "auto".into(),
            model: Some("gemini-helium-high".into()),
            effort: Some("high".into()),
            workspace_path: "/tmp/repo".into(),
            turn_active: false,
            last_used_at: std::time::Instant::now(),
        };

        assert!(is_warm_worker_compatible(
            &worker,
            AgentProvider::Agy,
            "/tmp/repo/",
            "auto",
            Some("gemini-helium-high"),
            Some("high"),
        ));
        assert!(!is_warm_worker_compatible(
            &worker,
            AgentProvider::Agy,
            "/tmp/other",
            "auto",
            Some("gemini-helium-high"),
            Some("high"),
        ));

        let _ = child.wait();
    }
}
