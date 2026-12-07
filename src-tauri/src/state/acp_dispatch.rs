//! Native Agent Client Protocol (ACP) session lifecycle & turn dispatcher.
//!
//! Drives ACP-compliant CLIs (starting with real `agy.exe acp`, and ready for
//! `gemini --acp`, `opencode acp`, `claude-agent-acp`, `codex-acp`) with:
//! - Persistent per-session ACP processes (0ms turn 2+ reuse)
//! - Real native modes (`auto`, `accept-edits`, `default`, `plan`) + `--dangerously-skip-permissions`
//! - Real native model & thinking-level switching via `session/set_config_option`
//! - Real native `session/request_permission` routed directly to NOVA Alert UI
//! - Streaming thoughts, text, tool steps, unified diffs, plans, and native image blocks

use super::{
    apply_insights_to_session, auto_summarize_group_steps, clean_user_prompt,
    dedup_and_merge_focus_groups, discover_transcript_path, extract_artifact_metadata,
    extract_focus_phrase, extract_plan_steps, format_tool_step, humanize_model_name,
    normalize_path_key, read_transcript_insights, sanitize_custom_chat_title,
    snapshot_logs_into_latest_turn, sort_past_cli_sessions, truncate_chars,
    upsert_session_artifact, workspace_display_name, AppCore,
};
use crate::agents::acp::{
    extract_config_allowed_values, extract_config_current_value, pick_permission_option_id,
    AcpClient, AcpDiffEntry, AcpLaunchConfig, AcpNotification, AcpPermissionDecision,
    AcpPermissionOption, AcpPermissionRequest,
};
use crate::agents::{agy, AgentProvider};
use crate::models::{
    AgentDefaultConfig, AgentSession, ChatHistoryMeta, FileDiffPreview, FocusGroup,
    HookRelayResponse, PastCliSession, PendingApproval, PlanStepItem, SessionStep, SessionTurn,
    SlashCommandItem, SubagentNode,
};
use crate::risk::{assess_tool_risk, build_file_diff_preview, render_line_diff};
use crate::system_tools::kill_owned_child_tree;
use base64::Engine;
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, oneshot};

/// Unified approval waiter supporting both Antigravity App hooks and native ACP CLI sessions.
pub enum ApprovalWaiter {
    Hook(oneshot::Sender<HookRelayResponse>),
    Acp {
        client: Arc<AcpClient>,
        rpc_id: Value,
        options: Vec<AcpPermissionOption>,
    },
}

/// Persistent warm ACP worker handle kept per active NOVA session.
#[derive(Clone)]
pub struct AcpSessionWorker {
    pub provider: AgentProvider,
    pub client: Arc<AcpClient>,
    pub acp_session_id: String,
    pub workspace_path: String,
    pub bypass_permissions: bool,
    pub sandbox_enabled: bool,
    pub extra_dirs: Vec<String>,
    pub custom_agent: Option<String>,
    pub current_mode: String,
    pub current_model: Option<String>,
    pub current_effort: Option<String>,
    pub config_options: Value,
    pub supports_images: bool,
    pub turn_active: bool,
    pub last_used_at: Instant,
}

/// Parameters for launching or continuing a native ACP CLI turn.
pub struct AcpTurnDispatch {
    pub provider: AgentProvider,
    pub cli_path: PathBuf,
    pub conversation_id: Option<String>,
    pub workspace_path: PathBuf,
    pub workspace_name: String,
    pub prompt: String,
    pub summary_prompt: String,
    pub images: Vec<PathBuf>,
    pub model: Option<String>,
    pub effort: Option<String>,
    pub permission_preset: String,
    pub sandbox_enabled: bool,
    pub extra_dirs: Vec<String>,
    pub custom_agent: Option<String>,
    pub orchestrator_planner: Option<String>,
    pub orchestrator_executor: Option<String>,
    pub worktree: Option<crate::models::SessionWorktreeInfo>,
}

fn image_mime_for_path(path: &Path) -> &'static str {
    match path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .as_deref()
    {
        Some("jpg") | Some("jpeg") => "image/jpeg",
        Some("webp") => "image/webp",
        Some("gif") => "image/gif",
        _ => "image/png",
    }
}

fn build_acp_prompt_blocks(prompt: &str, images: &[PathBuf], supports_images: bool) -> Vec<Value> {
    let mut blocks: Vec<Value> = Vec::new();
    let mut fallback_paths: Vec<String> = Vec::new();

    if supports_images {
        for path in images {
            if let Ok(bytes) = fs::read(path) {
                let encoded = base64::engine::general_purpose::STANDARD.encode(bytes);
                blocks.push(json!({
                    "type": "image",
                    "mimeType": image_mime_for_path(path),
                    "data": encoded
                }));
            } else {
                fallback_paths.push(path.to_string_lossy().to_string());
            }
        }
    } else {
        for path in images {
            fallback_paths.push(path.to_string_lossy().to_string());
        }
    }

    let base = prompt.trim();
    let final_text = if fallback_paths.is_empty() {
        if base.is_empty() && !blocks.is_empty() {
            "Inspect the attached image(s) and address what they show.".to_string()
        } else {
            base.to_string()
        }
    } else {
        let bullets = fallback_paths
            .iter()
            .map(|p| format!("- `{p}`"))
            .collect::<Vec<_>>()
            .join("\n");
        if base.is_empty() {
            format!("Inspect the attached images using read_file and address what they show:\n{bullets}")
        } else {
            format!(
                "{base}\n\n[Attached Images — inspect each image file with read_file:\n{bullets}]"
            )
        }
    };

    if !final_text.is_empty() {
        blocks.insert(0, json!({ "type": "text", "text": final_text }));
    }
    blocks
}

fn normalize_acp_step_status(status: &str) -> &'static str {
    match status.to_ascii_lowercase().as_str() {
        "completed" | "done" | "ok" => "done",
        "failed" | "error" | "cancelled" | "denied" => "error",
        "pending" | "waiting" => "waiting",
        _ => "running",
    }
}

fn apply_acp_diffs(
    sess: &mut AgentSession,
    diffs: &[AcpDiffEntry],
    now: &str,
) -> Option<(usize, usize, String)> {
    let mut primary: Option<(usize, usize, String)> = None;
    for d in diffs {
        let rendered = render_line_diff(&d.path, d.old_text.as_deref().unwrap_or(""), &d.new_text);
        if primary.is_none() {
            primary = Some((
                rendered.added_lines,
                rendered.removed_lines,
                rendered.unified_diff.clone(),
            ));
        }
        let norm_path = normalize_path_key(&d.path);
        let trimmed = rendered.unified_diff.trim();
        let dup = sess.diffs.iter_mut().find(|existing| {
            !existing.reverted
                && normalize_path_key(&existing.file_path) == norm_path
                && existing.unified_diff.trim() == trimmed
        });
        if let Some(existing) = dup {
            existing.timestamp = now.to_string();
        } else {
            sess.files_touched_count = sess.files_touched_count.saturating_add(1);
            sess.diffs.insert(
                0,
                FileDiffPreview {
                    file_path: d.path.clone(),
                    added_lines: rendered.added_lines,
                    removed_lines: rendered.removed_lines,
                    unified_diff: rendered.unified_diff,
                    timestamp: now.to_string(),
                    start_line: rendered.start_line,
                    undo_target: d.old_text.clone(),
                    undo_replacement: Some(d.new_text.clone()),
                    reverted: false,
                },
            );
            sess.diffs.truncate(60);
        }
    }
    primary
}

fn ensure_acp_focus_group<'a>(sess: &'a mut AgentSession, now: &str) -> &'a mut FocusGroup {
    let need_new = sess
        .focus_groups
        .last()
        .is_none_or(|g| g.ended_at.is_some());
    if need_new {
        let title = sess
            .current_focus
            .clone()
            .unwrap_or_else(|| "Working…".to_string());
        let explicit = sess.current_focus.is_some();
        sess.focus_groups.push(FocusGroup {
            id: uuid::Uuid::new_v4().to_string(),
            title,
            explicit_focus: explicit,
            pre_text: None,
            started_at: now.to_string(),
            ended_at: None,
            steps: Vec::new(),
        });
    }
    sess.focus_groups
        .last_mut()
        .expect("focus group just ensured")
}

impl AppCore {
    /// Applies a live ACP mode change (`auto`, `accept-edits`, `default`, `plan`) on an
    /// already-running ACP worker without restarting the process.
    pub fn apply_live_acp_mode_change(&self, conversation_id: &str, normalized_preset: &str) {
        let (mode_opt, bypass) = agy::resolve_cli_flags_for_preset(normalized_preset);
        let worker_target = {
            let mut g = self.inner.lock().unwrap();
            let resolved_cid = g
                .sessions
                .iter()
                .find(|s| {
                    s.conversation_id == conversation_id
                        || s.cli_conversation_id.as_deref() == Some(conversation_id)
                })
                .map(|s| s.conversation_id.clone())
                .unwrap_or_else(|| conversation_id.to_string());
            g.acp_workers.get_mut(&resolved_cid).and_then(|w| {
                if w.bypass_permissions == bypass && w.client.is_alive() {
                    if let Some(m) = mode_opt {
                        w.current_mode = m.to_string();
                        return Some((w.client.clone(), w.acp_session_id.clone(), m.to_string()));
                    }
                }
                None
            })
        };

        if let Some((client, sid, mode)) = worker_target {
            tokio::spawn(async move {
                let _ = client.set_config_option(&sid, "mode", &mode).await;
            });
        }
    }

    /// Dispatches a prompt turn using real native ACP (`agy.exe acp --stdio`).
    pub fn dispatch_acp_prompt(&self, req: AcpTurnDispatch) -> Result<Value, String> {
        let clean_ws = req.workspace_path.to_string_lossy().to_string();
        let now = chrono::Utc::now().to_rfc3339();
        let (_, bypass_permissions) = agy::resolve_cli_flags_for_preset(&req.permission_preset);
        let requested_display_model = req.model.as_deref().and_then(humanize_model_name);

        // Remember last-used provider & per-agent choices
        {
            let mut g = self.inner.lock().unwrap();
            let provider_key = req.provider.id().to_string();
            g.settings.last_used_agent_provider = Some(provider_key.clone());
            let cfg = g
                .settings
                .agent_configs
                .entry(provider_key)
                .or_insert_with(AgentDefaultConfig::default);
            cfg.last_used_model = Some(req.model.clone().unwrap_or_default());
            cfg.last_used_effort = Some(req.effort.clone().unwrap_or_default());
            cfg.last_used_permission = Some(req.permission_preset.clone());
            if req.orchestrator_planner.is_some() {
                cfg.last_used_orchestrator_planner = req.orchestrator_planner.clone();
            }
            if req.orchestrator_executor.is_some() {
                cfg.last_used_orchestrator_executor = req.orchestrator_executor.clone();
            }
        }

        // Sync AGY Orchestrator role config into ~/.gemini/antigravity-cli/settings.json
        // before deciding whether an idle `agy acp` worker can be reused.
        let orchestrator_settings_changed = if req
            .model
            .as_deref()
            .is_some_and(agy::is_orchestrator_model_id)
            && (req.orchestrator_planner.is_some() || req.orchestrator_executor.is_some())
        {
            crate::agy_admin::set_agy_cli_orchestrator(
                req.orchestrator_planner.as_deref(),
                req.orchestrator_executor.as_deref(),
            )
            .unwrap_or(false)
        } else {
            false
        };

        // Capture pre-turn Git shadow checkpoint before dispatching turn (zero real-index mutations)
        let pre_turn_checkpoint = if req.provider == AgentProvider::Agy {
            super::rewind::capture_turn_checkpoint(&req.workspace_path)
        } else {
            None
        };

        // Check if target session is already actively running a turn -> queue cleanly for automatic follow-up
        let mut stale_pids_to_kill: Vec<u32> = Vec::new();
        let (canonical_cid, resume_cli_cid, reusable_worker, ide_handoff_context) = {
            let mut g = self.inner.lock().unwrap();

            let existing_pos = req.conversation_id.as_deref().and_then(|cid| {
                g.sessions.iter().position(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                })
            });

            if let Some(pos) = existing_pos {
                let sess_cid = g.sessions[pos].conversation_id.clone();
                let is_busy = g.acp_workers.get(&sess_cid).is_some_and(|w| w.turn_active)
                    || g.sessions[pos].status == "active"
                    || g.sessions[pos].status == "waiting_approval";
                if is_busy {
                    g.sessions[pos].queued_messages.push(req.prompt.clone());
                    g.sessions[pos].updated_at = now.clone();
                    return {
                        drop(g);
                        self.broadcast_snapshot(Some("step"));
                        Ok(json!({
                            "ok": true,
                            "delivery": "queued_acp",
                            "conversationId": sess_cid
                        }))
                    };
                }
            }

            let canon_cid = existing_pos
                .map(|p| g.sessions[p].conversation_id.clone())
                .unwrap_or_else(|| format!("pending-{}", uuid::Uuid::new_v4()));

            let resume_cid = existing_pos.and_then(|p| g.sessions[p].cli_conversation_id.clone());
            let handoff_ctx = if let Some(p) = existing_pos {
                let rewind_ctx = g.sessions[p].rewind_context_prompt.take();
                if let Some(rctx) = rewind_ctx {
                    Some(rctx)
                } else if resume_cid.is_none() {
                    let s = &g.sessions[p];
                    let prev_q = s.last_user_input.as_deref().unwrap_or("").trim();
                    let prev_a = s
                        .latest_output
                        .as_deref()
                        .map(|o| truncate_chars(o.trim(), 700))
                        .unwrap_or_default();
                    if prev_q.is_empty() && prev_a.is_empty() {
                        None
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

            // Check if an existing warm ACP worker can be reused immediately
            let reusable = if let Some(w) = g.acp_workers.get_mut(&canon_cid) {
                let same_ws =
                    normalize_path_key(&w.workspace_path) == normalize_path_key(&clean_ws);
                if w.client.is_alive()
                    && !orchestrator_settings_changed
                    && !w.turn_active
                    && same_ws
                    && w.bypass_permissions == bypass_permissions
                    && w.sandbox_enabled == req.sandbox_enabled
                    && w.extra_dirs == req.extra_dirs
                    && w.custom_agent == req.custom_agent
                {
                    w.turn_active = true;
                    w.last_used_at = Instant::now();
                    Some(w.clone())
                } else {
                    if let Some(old) = g.acp_workers.remove(&canon_cid) {
                        stale_pids_to_kill.push(old.client.pid());
                    }
                    None
                }
            } else {
                None
            };

            // Evict oldest idle ACP workers if more than 4 are open
            if reusable.is_none() {
                while g.acp_workers.len() >= 4 {
                    let oldest_key = g
                        .acp_workers
                        .iter()
                        .filter(|(_, w)| !w.turn_active)
                        .min_by_key(|(_, w)| w.last_used_at)
                        .map(|(k, _)| k.clone());
                    let Some(ev_key) = oldest_key else {
                        break;
                    };
                    if let Some(old_w) = g.acp_workers.remove(&ev_key) {
                        stale_pids_to_kill.push(old_w.client.pid());
                    }
                }
            }

            let initial_note = if reusable.is_some() {
                "Warm session — reasoning…".to_string()
            } else {
                format!("Connecting to {}…", req.provider.display_name())
            };

            // Upsert optimistic AgentSession immediately so UI responds on click
            if let Some(pos) = existing_pos {
                let sess = &mut g.sessions[pos];
                snapshot_logs_into_latest_turn(sess);
                sess.status = "active".into();
                sess.phase = "thinking".into();
                sess.bg_running = true;
                sess.runtime_provider = Some(req.provider);
                sess.runtime_permission_preset = Some(req.permission_preset.clone());
                sess.runtime_sandbox_enabled = req.sandbox_enabled;
                sess.runtime_extra_dirs = req.extra_dirs.clone();
                sess.runtime_custom_agent = req.custom_agent.clone();
                if req.model.is_some() {
                    sess.runtime_model = req.model.clone();
                    sess.runtime_effort = req.effort.clone();
                } else if let Some(ref rw) = reusable {
                    sess.runtime_model = rw.current_model.clone();
                    sess.runtime_effort = rw.current_effort.clone();
                }
                if req.orchestrator_planner.is_some() {
                    sess.runtime_orchestrator_planner = req.orchestrator_planner.clone();
                }
                if req.orchestrator_executor.is_some() {
                    sess.runtime_orchestrator_executor = req.orchestrator_executor.clone();
                }
                if requested_display_model.is_some() {
                    sess.model_name = requested_display_model.clone();
                }
                sess.stop_requested = false;
                sess.last_user_input = Some(req.summary_prompt.clone());
                for t in &mut sess.turns {
                    t.is_active = false;
                }
                sess.turns.push(SessionTurn {
                    id: format!("turn-{}", sess.turns.len() + 1),
                    user_prompt: req.summary_prompt.clone(),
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
                sess.latest_thinking = None;
                sess.last_error = None;
                sess.mid_process_note = Some(initial_note);
                sess.current_focus = None;
                sess.plan_steps.clear();
                sess.focus_groups.clear();
                sess.question_exchanges.clear();
                sess.artifacts.clear();
                sess.steps.clear();
                sess.diffs.clear();
                sess.updated_at = now.clone();
            } else {
                let saved_custom_title = g
                    .chat_metadata
                    .get(&canon_cid)
                    .and_then(|m| m.custom_title.clone());
                g.sessions.insert(
                    0,
                    AgentSession {
                        conversation_id: canon_cid.clone(),
                        agent: req.provider.id().to_string(),
                        runtime_provider: Some(req.provider),
                        runtime_sandbox: None,
                        runtime_approval: None,
                        runtime_model: req.model.clone(),
                        runtime_effort: req.effort.clone(),
                        runtime_permission_preset: Some(req.permission_preset.clone()),
                        workspace_path: clean_ws.clone(),
                        workspace_name: req.workspace_name.clone(),
                        git_branch: req.worktree.as_ref().map(|w| w.branch.clone()),
                        model_name: requested_display_model.clone(),
                        custom_title: saved_custom_title,
                        last_user_input: Some(req.summary_prompt.clone()),
                        status: "active".into(),
                        phase: "thinking".into(),
                        current_focus: None,
                        mid_process_note: Some(initial_note),
                        latest_thinking: None,
                        latest_output: None,
                        plan_steps: Vec::new(),
                        focus_groups: Vec::new(),
                        question_exchanges: Vec::new(),
                        artifacts: Vec::new(),
                        turns: vec![SessionTurn {
                            id: "turn-1".into(),
                            user_prompt: req.summary_prompt.clone(),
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
                            checkpoint: pre_turn_checkpoint.clone(),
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
                        updated_at: now.clone(),
                        commands_count: 0,
                        files_touched_count: 0,
                        context_used_tokens: None,
                        context_window_tokens: None,
                        session_cost_usd: None,
                        available_commands: agy::agy_slash_commands(),
                        runtime_sandbox_enabled: req.sandbox_enabled,
                        runtime_extra_dirs: req.extra_dirs.clone(),
                        runtime_custom_agent: req.custom_agent.clone(),
                        runtime_service_tier: None,
                        runtime_orchestrator_planner: req.orchestrator_planner.clone(),
                        runtime_orchestrator_executor: req.orchestrator_executor.clone(),
                        rewind_context_prompt: None,
                        fork_on_next_turn: false,
                        worktree: req.worktree.clone(),
                    },
                );
            }

            (canon_cid, resume_cid, reusable, handoff_ctx)
        };

        for pid in stale_pids_to_kill {
            let _ = kill_owned_child_tree(pid);
        }

        self.persist();
        self.broadcast_snapshot(Some("step"));

        let prompt_for_cli = match ide_handoff_context.as_deref().filter(|s| !s.is_empty()) {
            Some(ctx) => format!("{ctx}{}", req.prompt),
            None => req.prompt.clone(),
        };

        let core = self.clone();
        let initial_cid = canonical_cid.clone();
        let delivery_label = format!("acp_{}", req.provider.id());
        tokio::spawn(async move {
            core.execute_acp_turn_task(
                req,
                initial_cid,
                resume_cli_cid,
                reusable_worker,
                prompt_for_cli,
            )
            .await;
        });

        Ok(json!({
            "ok": true,
            "delivery": delivery_label,
            "conversationId": canonical_cid
        }))
    }

    async fn execute_acp_turn_task(
        &self,
        req: AcpTurnDispatch,
        initial_cid: String,
        resume_cli_cid: Option<String>,
        reusable_worker: Option<AcpSessionWorker>,
        prompt_for_cli: String,
    ) {
        let (mode_opt, bypass_permissions) =
            agy::resolve_cli_flags_for_preset(&req.permission_preset);
        let mut active_cid = initial_cid.clone();

        // 1. Obtain or bootstrap the live ACP worker
        let worker: AcpSessionWorker = match reusable_worker {
            Some(w) => w,
            None => {
                let mut args = vec!["acp".to_string(), "--stdio".to_string()];
                if bypass_permissions {
                    args.push("--dangerously-skip-permissions".to_string());
                }
                if req.sandbox_enabled {
                    args.push("--sandbox".to_string());
                }
                for extra in &req.extra_dirs {
                    args.push("--add-dir".to_string());
                    args.push(extra.clone());
                }
                if let Some(ref custom_ag) = req.custom_agent {
                    if !custom_ag.trim().is_empty() {
                        args.push("--agent".to_string());
                        args.push(custom_ag.trim().to_string());
                    }
                }
                let launch = AcpLaunchConfig {
                    program: req.cli_path.clone(),
                    args,
                    workspace_dir: req.workspace_path.clone(),
                    auth_method_id: Some("oauth-personal".to_string()),
                    resume_session_id: resume_cli_cid.clone(),
                    bypass_permissions,
                };

                let (client, notif_rx) = match AcpClient::spawn(&launch) {
                    Ok(pair) => pair,
                    Err(err) => {
                        self.fail_acp_turn(&active_cid, err);
                        return;
                    }
                };

                let shared_cid = Arc::new(Mutex::new(active_cid.clone()));
                {
                    let mut g = self.inner.lock().unwrap();
                    g.bg_pids.insert(active_cid.clone(), client.pid());
                }

                // Start the live ACP notification + permission event consumer
                let loop_core = self.clone();
                let loop_client = client.clone();
                let loop_cid = shared_cid.clone();
                let loop_ws = req.workspace_path.to_string_lossy().to_string();
                let loop_ws_name = req.workspace_name.clone();
                let loop_agent = req.provider.id().to_string();
                tokio::spawn(async move {
                    loop_core
                        .run_acp_notification_loop(
                            loop_client,
                            notif_rx,
                            loop_cid,
                            loop_ws,
                            loop_ws_name,
                            loop_agent,
                            bypass_permissions,
                        )
                        .await;
                });

                let meta = match client.bootstrap_session(&launch).await {
                    Ok(m) => m,
                    Err(err) => {
                        let pid = client.pid();
                        {
                            let mut g = self.inner.lock().unwrap();
                            g.bg_pids.remove(&active_cid);
                        }
                        let _ = kill_owned_child_tree(pid);
                        self.fail_acp_turn(&active_cid, err);
                        return;
                    }
                };

                // Refresh live AGY models & account tier immediately from ACP response
                if meta.account_tier.is_some() {
                    crate::agy_admin::set_cached_account_tier(meta.account_tier.clone());
                }
                if agy::update_live_models_from_acp(&meta.available_models)
                    || meta.account_tier.is_some()
                {
                    self.broadcast_snapshot(None);
                }

                let new_worker = AcpSessionWorker {
                    provider: req.provider,
                    client: client.clone(),
                    acp_session_id: meta.session_id.clone(),
                    workspace_path: req.workspace_path.to_string_lossy().to_string(),
                    bypass_permissions,
                    sandbox_enabled: req.sandbox_enabled,
                    extra_dirs: req.extra_dirs.clone(),
                    custom_agent: req.custom_agent.clone(),
                    current_mode: meta
                        .current_mode_id
                        .clone()
                        .unwrap_or_else(|| "default".to_string()),
                    current_model: meta.current_model_id.clone(),
                    current_effort: extract_config_current_value(
                        &meta.config_options,
                        "thought_level",
                    ),
                    config_options: meta.config_options.clone(),
                    supports_images: meta.supports_images,
                    turn_active: true,
                    last_used_at: Instant::now(),
                };

                // Reconcile optimistic `pending-*` session ID -> real ACP sessionId
                let mut reconciled_cid = active_cid.clone();
                let mut cancelled_during_bootstrap = false;
                let now_boot = chrono::Utc::now().to_rfc3339();
                {
                    let mut g = self.inner.lock().unwrap();
                    let mut old_pending_id: Option<String> = None;
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == active_cid)
                    {
                        if sess.conversation_id.starts_with("pending-") {
                            old_pending_id = Some(sess.conversation_id.clone());
                            sess.conversation_id = meta.session_id.clone();
                            reconciled_cid = meta.session_id.clone();
                        }
                        sess.cli_conversation_id = Some(meta.session_id.clone());
                        if sess.model_name.is_none() {
                            if let Some(ref cm) = meta.current_model_id {
                                sess.model_name = humanize_model_name(cm);
                            }
                        }
                        if sess.stop_requested || sess.status != "active" {
                            cancelled_during_bootstrap = true;
                            sess.stop_requested = false;
                            Self::finalize_session_turn(sess, true, None, None, &now_boot);
                        } else {
                            sess.mid_process_note = Some("Reasoning…".into());
                        }
                    } else {
                        cancelled_during_bootstrap = true;
                    }
                    if let Some(old) = old_pending_id {
                        g.bg_pids.remove(&old);
                        if g.pending_id_aliases.len() >= 64 {
                            g.pending_id_aliases.clear();
                        }
                        g.pending_id_aliases.insert(old, reconciled_cid.clone());
                    }
                    if cancelled_during_bootstrap {
                        g.bg_pids.remove(&reconciled_cid);
                        g.acp_workers.remove(&reconciled_cid);
                    } else {
                        g.bg_pids.insert(reconciled_cid.clone(), client.pid());
                        g.acp_workers
                            .insert(reconciled_cid.clone(), new_worker.clone());
                    }
                }
                if cancelled_during_bootstrap {
                    let pid = client.pid();
                    client.close_session(&meta.session_id).await;
                    let _ = kill_owned_child_tree(pid);
                    self.persist();
                    self.broadcast_snapshot(None);
                    return;
                }
                active_cid = reconciled_cid.clone();
                if let Ok(mut guard) = shared_cid.lock() {
                    *guard = reconciled_cid;
                }
                self.broadcast_snapshot(None);
                new_worker
            }
        };

        // 2. Apply model, thinking level, and native ACP mode via `session/set_config_option`
        let mut latest_config_options = worker.config_options.clone();
        let (target_model, target_effort) = agy::resolve_acp_model_and_effort_with_orchestrator(
            req.model.as_deref(),
            req.effort.as_deref(),
            req.orchestrator_planner.as_deref(),
            &latest_config_options,
        );

        if let Some(ref model_val) = target_model {
            if let Ok(res) = worker
                .client
                .set_config_option(&worker.acp_session_id, "model", model_val)
                .await
            {
                if let Some(opts) = res.get("configOptions") {
                    latest_config_options = opts.clone();
                }
                let mut g = self.inner.lock().unwrap();
                if let Some(w) = g.acp_workers.get_mut(&active_cid) {
                    w.current_model = Some(model_val.clone());
                    w.config_options = latest_config_options.clone();
                }
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == active_cid)
                {
                    sess.runtime_model = Some(model_val.clone());
                    if let Some(pretty) = humanize_model_name(model_val) {
                        sess.model_name = Some(pretty);
                    }
                }
            }
        }

        if let Some(ref eff_val) = target_effort {
            let allowed_effs =
                extract_config_allowed_values(&latest_config_options, "thought_level");
            let eff_ok = allowed_effs.is_empty()
                || allowed_effs.iter().any(|e| e.eq_ignore_ascii_case(eff_val));
            if eff_ok {
                if let Ok(res) = worker
                    .client
                    .set_config_option(&worker.acp_session_id, "thought_level", eff_val)
                    .await
                {
                    if let Some(opts) = res.get("configOptions") {
                        latest_config_options = opts.clone();
                    }
                    let mut g = self.inner.lock().unwrap();
                    if let Some(w) = g.acp_workers.get_mut(&active_cid) {
                        w.current_effort = Some(eff_val.clone());
                        w.config_options = latest_config_options.clone();
                    }
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == active_cid)
                    {
                        sess.runtime_effort = Some(eff_val.clone());
                    }
                }
            }
        }

        if !bypass_permissions {
            if let Some(mode_val) = mode_opt {
                if let Ok(res) = worker
                    .client
                    .set_config_option(&worker.acp_session_id, "mode", mode_val)
                    .await
                {
                    if let Some(opts) = res.get("configOptions") {
                        latest_config_options = opts.clone();
                    }
                    let mut g = self.inner.lock().unwrap();
                    if let Some(w) = g.acp_workers.get_mut(&active_cid) {
                        w.current_mode = mode_val.to_string();
                        w.config_options = latest_config_options.clone();
                    }
                }
            }
        }

        // Bail cleanly if the user stopped or closed this chat while config options were being applied
        {
            let now_chk = chrono::Utc::now().to_rfc3339();
            let mut g = self.inner.lock().unwrap();
            let already_stopped = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == active_cid)
                .map(|s| s.stop_requested || s.status != "active")
                .unwrap_or(true);
            if already_stopped {
                if let Some(w) = g.acp_workers.get_mut(&active_cid) {
                    w.turn_active = false;
                    w.last_used_at = Instant::now();
                }
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == active_cid)
                {
                    sess.stop_requested = false;
                    Self::finalize_session_turn(sess, true, None, None, &now_chk);
                }
                drop(g);
                self.persist();
                self.broadcast_snapshot(None);
                return;
            }
        }

        // 3. Send prompt turn and await completion
        let blocks = build_acp_prompt_blocks(&prompt_for_cli, &req.images, worker.supports_images);
        let prompt_res = worker
            .client
            .send_prompt(&worker.acp_session_id, blocks)
            .await;

        let now_done = chrono::Utc::now().to_rfc3339();
        let mut next_queued: Option<String> = None;
        let mut turn_ok = true;

        {
            let mut g = self.inner.lock().unwrap();
            if let Some(w) = g.acp_workers.get_mut(&active_cid) {
                w.turn_active = false;
                w.last_used_at = Instant::now();
            }
            if !worker.client.is_alive() {
                g.acp_workers.remove(&active_cid);
                g.bg_pids.remove(&active_cid);
            }

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == active_cid)
            {
                let was_stopped = sess.stop_requested;
                sess.stop_requested = false;
                match prompt_res {
                    Ok(ref val) => {
                        let stop_reason = val
                            .get("stopReason")
                            .and_then(|v| v.as_str())
                            .unwrap_or("end_turn");
                        turn_ok = stop_reason != "error";
                        Self::finalize_session_turn(sess, turn_ok, None, None, &now_done);
                        if !was_stopped && turn_ok && !sess.queued_messages.is_empty() {
                            next_queued = Some(sess.queued_messages.remove(0));
                        }
                    }
                    Err(ref err) => {
                        if was_stopped {
                            Self::finalize_session_turn(sess, true, None, None, &now_done);
                        } else {
                            turn_ok = false;
                            Self::finalize_session_turn(
                                sess,
                                false,
                                None,
                                Some(err.clone()),
                                &now_done,
                            );
                        }
                    }
                }
            }
        }

        self.persist();
        self.broadcast_snapshot(Some(if turn_ok { "ready" } else { "denied" }));

        // 4. Automatically drain queued follow-up prompts if the user sent one mid-turn
        if let Some(queued_prompt) = next_queued {
            let summary = clean_user_prompt(&queued_prompt)
                .unwrap_or_else(|| truncate_chars(&queued_prompt, 16_000));
            let _ = self.dispatch_acp_prompt(AcpTurnDispatch {
                provider: req.provider,
                cli_path: req.cli_path,
                conversation_id: Some(active_cid),
                workspace_path: req.workspace_path,
                workspace_name: req.workspace_name,
                prompt: queued_prompt,
                summary_prompt: summary,
                images: Vec::new(),
                model: None,
                effort: None,
                permission_preset: req.permission_preset,
                sandbox_enabled: req.sandbox_enabled,
                extra_dirs: req.extra_dirs,
                custom_agent: req.custom_agent,
                orchestrator_planner: req.orchestrator_planner,
                orchestrator_executor: req.orchestrator_executor,
                worktree: None,
            });
        }
    }

    fn fail_acp_turn(&self, cid: &str, err: String) {
        let now_done = chrono::Utc::now().to_rfc3339();
        let mut was_stopped = false;
        {
            let mut g = self.inner.lock().unwrap();
            if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid) {
                was_stopped = sess.stop_requested;
                sess.stop_requested = false;
                if was_stopped {
                    Self::finalize_session_turn(sess, true, None, None, &now_done);
                } else {
                    Self::finalize_session_turn(sess, false, None, Some(err), &now_done);
                }
            }
        }
        self.persist();
        self.broadcast_snapshot(if was_stopped { None } else { Some("denied") });
    }

    #[allow(clippy::too_many_arguments)]
    async fn run_acp_notification_loop(
        &self,
        client: Arc<AcpClient>,
        mut rx: mpsc::UnboundedReceiver<AcpNotification>,
        shared_cid: Arc<Mutex<String>>,
        workspace_path: String,
        workspace_name: String,
        agent: String,
        bypass_permissions: bool,
    ) {
        let mut last_chunk_broadcast = Instant::now() - Duration::from_secs(1);

        while let Some(notif) = rx.recv().await {
            let cid = shared_cid.lock().map(|g| g.clone()).unwrap_or_default();
            let now = chrono::Utc::now().to_rfc3339();

            match notif {
                AcpNotification::AgentThoughtChunk { text } => {
                    let mut accepted = false;
                    {
                        let mut g = self.inner.lock().unwrap();
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if !sess.stop_requested && sess.status == "active" {
                                let mut combined = sess.latest_thinking.take().unwrap_or_default();
                                combined.push_str(&text);
                                sess.latest_thinking = Some(truncate_chars(&combined, 12_000));
                                sess.phase = "thinking".into();
                                sess.updated_at = now;
                                accepted = true;
                            }
                        }
                    }
                    if accepted && last_chunk_broadcast.elapsed() >= Duration::from_millis(90) {
                        last_chunk_broadcast = Instant::now();
                        self.broadcast_snapshot(None);
                    }
                }
                AcpNotification::AgentMessageChunk { text } => {
                    let mut accepted = false;
                    {
                        let mut g = self.inner.lock().unwrap();
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if !sess.stop_requested && sess.status == "active" {
                                let mut combined = sess.latest_output.take().unwrap_or_default();
                                combined.push_str(&text);
                                sess.latest_output = Some(truncate_chars(&combined, 8_500));
                                sess.mid_process_note = None;
                                sess.phase = "working".into();
                                sess.updated_at = now;
                                accepted = true;
                            }
                        }
                    }
                    if accepted && last_chunk_broadcast.elapsed() >= Duration::from_millis(75) {
                        last_chunk_broadcast = Instant::now();
                        self.broadcast_snapshot(None);
                    }
                }
                AcpNotification::SessionInfoUpdate { .. } => {
                    // Metadata notification; session title stays grounded in the user's prompt.
                }
                AcpNotification::PlanUpdate { entries } => {
                    if !entries.is_empty() {
                        let mut g = self.inner.lock().unwrap();
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            sess.plan_steps = entries
                                .into_iter()
                                .map(|(title, status)| PlanStepItem {
                                    title: truncate_chars(&title, 100),
                                    status,
                                })
                                .collect();
                            sess.updated_at = now;
                        }
                        drop(g);
                        self.broadcast_snapshot(None);
                    }
                }
                AcpNotification::ToolCall {
                    call_id,
                    tool_name,
                    title,
                    kind,
                    status,
                    args,
                    command_line,
                    target_file,
                    output,
                    diffs,
                } => {
                    let norm_status = normalize_acp_step_status(&status);
                    let focus_override = if tool_name == "update_focus" {
                        extract_focus_phrase(&args)
                    } else {
                        None
                    };
                    let steps_override = if tool_name == "update_steps" {
                        extract_plan_steps(&args)
                    } else {
                        None
                    };
                    let meta_opt = format_tool_step(
                        &tool_name,
                        &args,
                        command_line.as_deref(),
                        target_file.as_deref(),
                    );
                    let meta_verb =
                        meta_opt
                            .as_ref()
                            .map(|m| m.verb.clone())
                            .unwrap_or_else(|| match kind.as_deref() {
                                Some("execute") => "Ran".to_string(),
                                Some("edit") => "Edited".to_string(),
                                Some("read") => "Analyzed".to_string(),
                                Some("search") => "Searched".to_string(),
                                _ => "Ran".to_string(),
                            });
                    let meta_detail = meta_opt.as_ref().and_then(|m| m.detail.clone());
                    let meta_file_path = meta_opt.as_ref().and_then(|m| m.file_path.clone());
                    let meta_line_range = meta_opt.as_ref().and_then(|m| m.line_range.clone());
                    let display_summary = meta_opt
                        .as_ref()
                        .map(|m| m.summary.trim())
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                        .or_else(|| title.clone())
                        .unwrap_or_else(|| tool_name.clone());
                    let fallback_diff = if diffs.is_empty() {
                        build_file_diff_preview(&tool_name, target_file.as_deref(), &args)
                    } else {
                        None
                    };

                    {
                        let mut g = self.inner.lock().unwrap();
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if let Some(f) = focus_override {
                                sess.current_focus = Some(f.clone());
                                sess.focus_groups.push(FocusGroup {
                                    id: uuid::Uuid::new_v4().to_string(),
                                    title: f,
                                    explicit_focus: true,
                                    pre_text: None,
                                    started_at: now.clone(),
                                    ended_at: None,
                                    steps: Vec::new(),
                                });
                            }
                            if let Some(ps) = steps_override {
                                sess.plan_steps = ps;
                            }
                            if norm_status != "error" {
                                if let Some(art) = extract_artifact_metadata(
                                    &tool_name,
                                    &args,
                                    target_file.as_deref(),
                                    &now,
                                ) {
                                    upsert_session_artifact(&mut sess.artifacts, art);
                                }
                            }
                            if tool_name == "invoke_subagent" {
                                if let Some(role) = args
                                    .get("Role")
                                    .or_else(|| args.get("role"))
                                    .and_then(|v| v.as_str())
                                    .map(str::trim)
                                    .filter(|s| !s.is_empty())
                                {
                                    let sa_status = match norm_status {
                                        "done" => "completed",
                                        "error" => "error",
                                        _ => "running",
                                    };
                                    if let Some(existing) =
                                        sess.subagents.iter_mut().find(|sa| sa.role == role)
                                    {
                                        existing.status = sa_status.into();
                                    } else {
                                        sess.subagents.push(SubagentNode {
                                            id: call_id.clone().unwrap_or_else(|| {
                                                uuid::Uuid::new_v4().to_string()
                                            }),
                                            role: role.to_string(),
                                            status: sa_status.into(),
                                            started_at: now.clone(),
                                        });
                                    }
                                }
                            }

                            let primary_diff = if !diffs.is_empty() {
                                apply_acp_diffs(sess, &diffs, &now)
                            } else if norm_status == "done" {
                                if let Some(dp) = fallback_diff {
                                    let res =
                                        (dp.added_lines, dp.removed_lines, dp.unified_diff.clone());
                                    let norm_p = normalize_path_key(&dp.file_path);
                                    let trimmed = dp.unified_diff.trim();
                                    let dup = sess.diffs.iter_mut().find(|existing| {
                                        !existing.reverted
                                            && normalize_path_key(&existing.file_path) == norm_p
                                            && existing.unified_diff.trim() == trimmed
                                    });
                                    if dup.is_none() {
                                        sess.files_touched_count =
                                            sess.files_touched_count.saturating_add(1);
                                        sess.diffs.insert(0, dp);
                                        sess.diffs.truncate(60);
                                    }
                                    Some(res)
                                } else {
                                    None
                                }
                            } else {
                                None
                            };

                            if !matches!(tool_name.as_str(), "update_focus" | "update_steps") {
                                let detail = output
                                    .as_deref()
                                    .map(|o| truncate_chars(o, 1_800))
                                    .or_else(|| meta_detail.clone());
                                let is_cmd = command_line.is_some()
                                    || kind.as_deref() == Some("execute")
                                    || matches!(tool_name.as_str(), "run_command" | "Bash");

                                if norm_status == "running" {
                                    if !sess.stop_requested && sess.status == "active" {
                                        sess.active_tool = Some(tool_name.clone());
                                        sess.phase = "working".into();
                                        sess.mid_process_note = Some(format!(
                                            "{} {}",
                                            meta_verb,
                                            truncate_chars(&display_summary, 70)
                                        ));
                                    }
                                } else if matches!(norm_status, "done" | "error") {
                                    if sess.active_tool.as_deref() == Some(tool_name.as_str()) {
                                        sess.active_tool = None;
                                    }
                                    sess.mid_process_note = None;
                                }

                                // Update existing step by call_id or insert new one
                                let existing_step = call_id.as_deref().and_then(|id| {
                                    sess.steps
                                        .iter_mut()
                                        .find(|st| st.call_id.as_deref() == Some(id))
                                });
                                if let Some(st) = existing_step {
                                    st.status = norm_status.into();
                                    st.timestamp = now.clone();
                                    if detail.is_some() {
                                        st.detail = detail.clone();
                                    }
                                    if let Some((add, rem, ref ud)) = primary_diff {
                                        st.added_lines = Some(add);
                                        st.removed_lines = Some(rem);
                                        st.unified_diff = Some(ud.clone());
                                    }
                                } else {
                                    if is_cmd {
                                        sess.commands_count = sess.commands_count.saturating_add(1);
                                    }
                                    let step = SessionStep {
                                        id: call_id.clone().unwrap_or_else(|| {
                                            format!("acp-{}", uuid::Uuid::new_v4().simple())
                                        }),
                                        call_id: call_id.clone(),
                                        step_idx: None,
                                        event: "AcpToolCall".into(),
                                        tool_name: Some(tool_name.clone()),
                                        summary: truncate_chars(&display_summary, 180),
                                        detail: detail.clone(),
                                        verb: meta_verb.clone(),
                                        file_path: meta_file_path.clone().or(target_file.clone()),
                                        line_range: meta_line_range.clone(),
                                        start_line: None,
                                        added_lines: primary_diff.as_ref().map(|d| d.0),
                                        removed_lines: primary_diff.as_ref().map(|d| d.1),
                                        unified_diff: primary_diff.as_ref().map(|d| d.2.clone()),
                                        status: norm_status.into(),
                                        timestamp: now.clone(),
                                    };
                                    sess.steps.insert(0, step);
                                    if sess.steps.len() > 80 {
                                        sess.steps.truncate(80);
                                    }
                                }

                                // Mirror in latest focus group
                                let mut updated_fg = false;
                                if let Some(ref cid_call) = call_id {
                                    for fg in sess.focus_groups.iter_mut().rev() {
                                        if let Some(st) = fg
                                            .steps
                                            .iter_mut()
                                            .find(|s| s.call_id.as_deref() == Some(cid_call))
                                        {
                                            st.status = norm_status.into();
                                            st.timestamp = now.clone();
                                            if detail.is_some() {
                                                st.detail = detail.clone();
                                            }
                                            if let Some((add, rem, ref ud)) = primary_diff {
                                                st.added_lines = Some(add);
                                                st.removed_lines = Some(rem);
                                                st.unified_diff = Some(ud.clone());
                                            }
                                            updated_fg = true;
                                            break;
                                        }
                                    }
                                }
                                if !updated_fg {
                                    let step = SessionStep {
                                        id: call_id.clone().unwrap_or_else(|| {
                                            format!("acp-{}", uuid::Uuid::new_v4().simple())
                                        }),
                                        call_id,
                                        step_idx: None,
                                        event: "AcpToolCall".into(),
                                        tool_name: Some(tool_name),
                                        summary: truncate_chars(&display_summary, 180),
                                        detail,
                                        verb: meta_verb,
                                        file_path: meta_file_path.or(target_file),
                                        line_range: meta_line_range,
                                        start_line: None,
                                        added_lines: primary_diff.as_ref().map(|d| d.0),
                                        removed_lines: primary_diff.as_ref().map(|d| d.1),
                                        unified_diff: primary_diff.as_ref().map(|d| d.2.clone()),
                                        status: norm_status.into(),
                                        timestamp: now.clone(),
                                    };
                                    let fg = ensure_acp_focus_group(sess, &now);
                                    fg.steps.push(step);
                                    if !fg.explicit_focus {
                                        fg.title = auto_summarize_group_steps(&fg.steps);
                                    }
                                }
                                dedup_and_merge_focus_groups(&mut sess.focus_groups);
                            }
                            sess.updated_at = now;
                        }
                    }
                    self.broadcast_snapshot(None);
                }
                AcpNotification::ConfigOptionsUpdated { config_options } => {
                    let mut g = self.inner.lock().unwrap();
                    if let Some(w) = g.acp_workers.get_mut(&cid) {
                        w.config_options = config_options.clone();
                        if let Some(m) = extract_config_current_value(&config_options, "model") {
                            w.current_model = Some(m.clone());
                        }
                        if let Some(eff) =
                            extract_config_current_value(&config_options, "thought_level")
                        {
                            w.current_effort = Some(eff);
                        }
                        if !bypass_permissions {
                            if let Some(mode) =
                                extract_config_current_value(&config_options, "mode")
                            {
                                w.current_mode = mode;
                            }
                        }
                    }
                }
                AcpNotification::CurrentModeUpdated { mode_id } => {
                    if !bypass_permissions {
                        let norm = agy::normalize_permission_preset(Some(&mode_id)).to_string();
                        {
                            let mut g = self.inner.lock().unwrap();
                            if let Some(w) = g.acp_workers.get_mut(&cid) {
                                w.current_mode = norm.clone();
                            }
                            if let Some(sess) =
                                g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                            {
                                sess.runtime_permission_preset = Some(norm);
                            }
                        }
                        self.broadcast_snapshot(None);
                    }
                }
                AcpNotification::UsageUpdate { used, size } => {
                    if size > 0 {
                        {
                            let mut g = self.inner.lock().unwrap();
                            if let Some(sess) =
                                g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                            {
                                sess.context_used_tokens = Some(used);
                                sess.context_window_tokens = Some(size);
                                sess.updated_at = now;
                            }
                        }
                        self.broadcast_snapshot(None);
                    }
                }
                AcpNotification::AvailableCommandsUpdated { commands } => {
                    if !commands.is_empty() {
                        agy::update_live_commands_from_acp(&commands);
                        let items: Vec<SlashCommandItem> = commands
                            .into_iter()
                            .filter_map(|(name, description)| {
                                let clean = name.trim().trim_start_matches('/').to_string();
                                (!clean.is_empty()).then_some(SlashCommandItem {
                                    name: clean,
                                    description,
                                })
                            })
                            .collect();
                        if !items.is_empty() {
                            {
                                let mut g = self.inner.lock().unwrap();
                                if let Some(sess) =
                                    g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                                {
                                    sess.available_commands = items;
                                }
                            }
                            self.broadcast_snapshot(None);
                        }
                    }
                }
                AcpNotification::PermissionRequested { req } => {
                    self.handle_acp_permission_request(
                        client.clone(),
                        &cid,
                        &workspace_path,
                        &workspace_name,
                        &agent,
                        req,
                        now,
                    );
                }
                AcpNotification::ProcessExited { stderr } => {
                    let mut changed = false;
                    {
                        let mut g = self.inner.lock().unwrap();
                        let pid = client.pid();
                        g.acp_workers.retain(|_, w| w.client.pid() != pid);
                        g.bg_pids.retain(|_, p| *p != pid);
                        // Drop any orphaned ACP approval cards from this dead worker
                        let dead_ids: Vec<String> = g
                            .pending_approvals
                            .iter()
                            .filter(|p| p.conversation_id == cid)
                            .map(|p| p.id.clone())
                            .collect();
                        for id in dead_ids {
                            g.pending_approvals.retain(|p| p.id != id);
                            g.approval_waiters.remove(&id);
                            changed = true;
                        }
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if sess.status == "active" || sess.status == "waiting_approval" {
                                let err = (!stderr.trim().is_empty())
                                    .then(|| truncate_chars(&stderr, 400));
                                let ok = err.is_none();
                                Self::finalize_session_turn(sess, ok, None, err, &now);
                                changed = true;
                            }
                        }
                    }
                    if changed {
                        self.broadcast_snapshot(None);
                    }
                    break;
                }
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn handle_acp_permission_request(
        &self,
        client: Arc<AcpClient>,
        cid: &str,
        workspace_path: &str,
        workspace_name: &str,
        agent: &str,
        req: AcpPermissionRequest,
        now: String,
    ) {
        // If the session was already stopped/cancelled, reject late permission prompts immediately
        let already_stopped = {
            let g = self.inner.lock().unwrap();
            g.sessions
                .iter()
                .find(|s| s.conversation_id == cid)
                .map(|s| {
                    s.stop_requested || (s.status != "active" && s.status != "waiting_approval")
                })
                .unwrap_or(true)
        };
        if already_stopped {
            let _ = client.respond_permission(req.rpc_id, AcpPermissionDecision::Cancelled);
            return;
        }

        let risk = assess_tool_risk(
            &req.tool_name,
            req.command_line.as_deref(),
            req.target_file.as_deref(),
        );
        let diff_preview =
            build_file_diff_preview(&req.tool_name, req.target_file.as_deref(), &req.args);

        let candidate_str = req
            .command_line
            .as_deref()
            .or(req.target_file.as_deref())
            .unwrap_or(&req.tool_name);

        // 1. Check NOVA's scoped Approval Rules (Allow Session / Always in Repo / custom Deny)
        let matched_rule = {
            let g = self.inner.lock().unwrap();
            g.approval_rules
                .iter()
                .find(|rule| {
                    let tool_ok = rule.tool_matcher == "*" || rule.tool_matcher == req.tool_name;
                    let scope_ok = match rule.scope.as_str() {
                        "session" => rule.scope_target.as_deref() == Some(cid),
                        "workspace" => rule.scope_target.as_deref() == Some(workspace_path),
                        _ => true,
                    };
                    let pat_ok = candidate_str
                        .to_ascii_lowercase()
                        .contains(&rule.pattern.to_ascii_lowercase());
                    tool_ok && scope_ok && pat_ok
                })
                .map(|r| r.action.clone())
        };

        if let Some(action) = matched_rule {
            if let Some(opt_id) = pick_permission_option_id(&req.options, &action, false) {
                let _ =
                    client.respond_permission(req.rpc_id, AcpPermissionDecision::Selected(opt_id));
                if action == "deny" {
                    self.broadcast_snapshot(Some("denied"));
                }
                return;
            }
        }

        // 2. Surface the real native `agy.exe acp` permission prompt in NOVA Alert UI
        let approval_id = uuid::Uuid::new_v4().to_string();
        {
            let mut g = self.inner.lock().unwrap();
            let git_branch = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == cid)
                .and_then(|s| s.git_branch.clone());

            if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid) {
                sess.status = "waiting_approval".into();
                sess.phase = "waiting_approval".into();
                for st in sess.steps.iter_mut().take(1) {
                    if st.status == "running" {
                        st.status = "waiting".into();
                    }
                }
                for fg in sess.focus_groups.iter_mut().rev() {
                    if let Some(st) = fg.steps.last_mut() {
                        if st.status == "running" {
                            st.status = "waiting".into();
                            break;
                        }
                    }
                }
            }

            g.pending_approvals.push(PendingApproval {
                id: approval_id.clone(),
                conversation_id: cid.to_string(),
                agent: agent.to_string(),
                workspace_path: workspace_path.to_string(),
                workspace_name: workspace_name.to_string(),
                git_branch,
                tool_name: req.tool_name,
                command_line: req.command_line,
                target_file: req.target_file,
                tool_args: req.args,
                risk,
                diff_preview,
                created_at: now,
                expires_in_sec: 3600,
                is_headless_cli: true,
                supports_command_edit: false,
            });
            g.approval_waiters.insert(
                approval_id,
                ApprovalWaiter::Acp {
                    client,
                    rpc_id: req.rpc_id,
                    options: req.options,
                },
            );
        }

        self.broadcast_snapshot(Some("approval_needed"));
    }

    /// Lists past saved Antigravity CLI conversations via real `agy.exe acp` `session/list`.
    /// Reuses an existing live ACP worker when available (~5ms), or runs a short-lived ACP call.
    pub async fn list_past_agy_sessions(
        &self,
        workspace_path: Option<&str>,
    ) -> Result<Vec<PastCliSession>, String> {
        let existing_client = {
            let g = self.inner.lock().unwrap();
            g.acp_workers
                .values()
                .find(|w| w.provider == AgentProvider::Agy && w.client.is_alive())
                .map(|w| w.client.clone())
        };

        let mut ephemeral_pid: Option<u32> = None;
        let client = if let Some(c) = existing_client {
            c
        } else {
            if !agy::has_agy_auth_credential() {
                return Err(
                    "Antigravity is signed out — finish signing in to view past sessions."
                        .to_string(),
                );
            }
            if agy::is_agy_auth_paused() {
                return Err(
                    "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                        .to_string(),
                );
            }
            let cli_path = agy::resolve_cli_path().ok_or_else(|| {
                "Antigravity CLI (agy.exe) not found in %LOCALAPPDATA%\\agy\\bin".to_string()
            })?;
            let cwd_dir = workspace_path
                .map(PathBuf::from)
                .filter(|p| p.is_dir())
                .unwrap_or_else(|| std::env::current_dir().unwrap_or_else(|_| PathBuf::from(".")));
            let launch = AcpLaunchConfig {
                program: cli_path,
                args: vec!["acp".into(), "--stdio".into()],
                workspace_dir: cwd_dir,
                auth_method_id: Some("oauth-personal".into()),
                resume_session_id: None,
                bypass_permissions: false,
            };
            let (c, _rx) = AcpClient::spawn(&launch)?;
            ephemeral_pid = Some(c.pid());
            let _ = c
                .call(
                    "initialize",
                    json!({
                        "protocolVersion": 1,
                        "clientCapabilities": {
                            "fs": { "readTextFile": false, "writeTextFile": false },
                            "terminal": false
                        },
                        "clientInfo": { "name": "NOVA", "version": env!("CARGO_PKG_VERSION") }
                    }),
                    Duration::from_secs(15),
                )
                .await;
            match c
                .call(
                    "authenticate",
                    json!({ "methodId": "oauth-personal" }),
                    Duration::from_secs(15),
                )
                .await
            {
                Ok(auth_res) => {
                    agy::clear_agy_auth_required();
                    let tier = auth_res
                        .pointer("/_meta/antigravity/tier/name")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                    crate::agy_admin::set_cached_account_tier(tier);
                }
                Err(err) => {
                    if let Some(pid) = ephemeral_pid {
                        let _ = kill_owned_child_tree(pid);
                    }
                    if agy::looks_like_agy_auth_prompt(&err)
                        || err.to_ascii_lowercase().contains("timed out")
                    {
                        agy::mark_agy_auth_required();
                        return Err(
                            "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                                .to_string(),
                        );
                    }
                    return Err(format!("Could not authenticate Antigravity CLI: {err}"));
                }
            }
            c
        };

        let listed = client.list_sessions(workspace_path).await;
        if let Some(pid) = ephemeral_pid {
            let _ = kill_owned_child_tree(pid);
        }
        let raw_sessions = match listed {
            Ok(sessions) => {
                agy::clear_agy_auth_required();
                sessions
            }
            Err(err) => {
                if agy::looks_like_agy_auth_prompt(&err) {
                    agy::mark_agy_auth_required();
                    return Err(
                        "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                            .to_string(),
                    );
                }
                return Err(err);
            }
        };

        let target_ws_key = workspace_path
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(normalize_path_key);

        let (open_ids, meta_map) = {
            let g = self.inner.lock().unwrap();
            let ids: std::collections::HashSet<String> = g
                .sessions
                .iter()
                .flat_map(|s| {
                    let mut ids = vec![s.conversation_id.clone()];
                    if let Some(ref cid) = s.cli_conversation_id {
                        ids.push(cid.clone());
                    }
                    ids
                })
                .collect();
            (ids, g.chat_metadata.clone())
        };

        let mut out: Vec<PastCliSession> = raw_sessions
            .into_iter()
            .filter(|s| !crate::chat::is_chat_sandbox_path(&s.cwd))
            .filter(|s| match target_ws_key.as_deref() {
                Some(want) => normalize_path_key(&s.cwd) == want,
                None => true,
            })
            .map(|s| {
                let already_open = open_ids.contains(&s.session_id);
                let workspace_name = workspace_display_name(&s.cwd);
                let meta = meta_map.get(&s.session_id);
                let custom_title = meta.and_then(|m| m.custom_title.clone());
                let original_title = s.title;
                let title = custom_title
                    .clone()
                    .unwrap_or_else(|| original_title.clone());
                let pinned = meta.map(|m| m.pinned).unwrap_or(false);
                let pinned_at = meta.and_then(|m| m.pinned_at.clone());
                PastCliSession {
                    session_id: s.session_id,
                    cwd: s.cwd,
                    workspace_name,
                    title,
                    original_title: Some(original_title),
                    custom_title,
                    updated_at: s.updated_at,
                    already_open,
                    pinned,
                    pinned_at,
                }
            })
            .collect();

        sort_past_cli_sessions(&mut out);
        let pinned_count = out.iter().filter(|s| s.pinned).count();
        let max_len = pinned_count.max(100);
        if out.len() > max_len {
            out.truncate(max_len);
        }
        Ok(out)
    }

    /// Opens a saved Antigravity CLI conversation as a NOVA session tab ready for `session/resume`,
    /// hydrating prior messages from its local transcript when available.
    pub fn open_past_agy_session(
        &self,
        session_id: &str,
        workspace_path: &str,
        title: Option<&str>,
    ) -> Result<AgentSession, String> {
        let sid = session_id.trim();
        if sid.is_empty() {
            return Err("Session ID is required".into());
        }
        let clean_ws = workspace_path.trim();
        let ws_name = Path::new(clean_ws)
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| clean_ws.to_string());
        let now = chrono::Utc::now().to_rfc3339();

        // Check if already open
        {
            let mut g = self.inner.lock().unwrap();
            let saved_custom_title = g
                .chat_metadata
                .get(sid)
                .and_then(|m| m.custom_title.clone());
            if let Some(existing) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid))
            {
                if saved_custom_title.is_some() {
                    existing.custom_title = saved_custom_title;
                }
                return Ok(existing.clone());
            }
        }

        // Best-effort transcript hydration so previous turns render immediately on open
        let transcript_path = discover_transcript_path(sid, None, &Value::Null);
        let insights = transcript_path
            .as_deref()
            .and_then(read_transcript_insights);

        let session_out = {
            let mut g = self.inner.lock().unwrap();
            let default_preset = g
                .settings
                .agent_configs
                .get("agy")
                .and_then(|c| {
                    c.default_permission
                        .as_deref()
                        .or(c.last_used_permission.as_deref())
                })
                .map(|p| agy::normalize_permission_preset(Some(p)).to_string())
                .unwrap_or_else(|| "auto".to_string());

            let clean_title = title
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let saved_custom_title = g
                .chat_metadata
                .get(sid)
                .and_then(|m| m.custom_title.clone());

            let mut sess = AgentSession {
                conversation_id: sid.to_string(),
                agent: "agy".to_string(),
                runtime_provider: Some(AgentProvider::Agy),
                runtime_sandbox: None,
                runtime_approval: None,
                runtime_model: None,
                runtime_effort: None,
                runtime_permission_preset: Some(default_preset),
                workspace_path: clean_ws.to_string(),
                workspace_name: ws_name,
                git_branch: None,
                model_name: None,
                custom_title: saved_custom_title,
                last_user_input: clean_title,
                status: "completed".into(),
                phase: "done".into(),
                current_focus: None,
                mid_process_note: None,
                latest_thinking: None,
                latest_output: None,
                plan_steps: Vec::new(),
                focus_groups: Vec::new(),
                question_exchanges: Vec::new(),
                artifacts: Vec::new(),
                turns: Vec::new(),
                transcript_path,
                queued_messages: Vec::new(),
                stop_requested: false,
                bg_running: false,
                cli_conversation_id: Some(sid.to_string()),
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
                available_commands: agy::agy_slash_commands(),
                runtime_sandbox_enabled: false,
                runtime_extra_dirs: Vec::new(),
                runtime_custom_agent: None,
                runtime_service_tier: None,
                runtime_orchestrator_planner: None,
                runtime_orchestrator_executor: None,
                rewind_context_prompt: None,
                fork_on_next_turn: false,
                worktree: None,
            };
            if let Some(ins) = insights {
                apply_insights_to_session(&mut sess, ins, true);
            }
            let cloned = sess.clone();
            g.sessions.insert(0, sess);
            cloned
        };

        self.broadcast_snapshot(None);
        Ok(session_out)
    }

    /// Branches an Antigravity CLI conversation into a new independent session via ACP `session/fork`.
    pub async fn fork_agy_session(
        &self,
        session_id: &str,
        workspace_path: &str,
    ) -> Result<AgentSession, String> {
        let sid = session_id.trim();
        if sid.is_empty() || sid.starts_with("pending-") {
            return Err("Finish the first turn before forking this conversation.".into());
        }

        let (
            source_cli_id,
            clean_ws,
            existing_client,
            source_snapshot,
            default_preset,
        ) = {
            let g = self.inner.lock().unwrap();
            let source = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid))
                .cloned();
            let source_cli_id = source
                .as_ref()
                .and_then(|s| s.cli_conversation_id.clone())
                .unwrap_or_else(|| sid.to_string());
            let ws_candidate = workspace_path.trim();
            let clean_ws = if !ws_candidate.is_empty() {
                ws_candidate.to_string()
            } else {
                source
                    .as_ref()
                    .map(|s| s.workspace_path.clone())
                    .unwrap_or_default()
            };
            let worker_client = g
                .acp_workers
                .get(&source_cli_id)
                .or_else(|| g.acp_workers.get(sid))
                .filter(|w| w.provider == AgentProvider::Agy && w.client.is_alive())
                .map(|w| w.client.clone())
                .or_else(|| {
                    g.acp_workers
                        .values()
                        .find(|w| w.provider == AgentProvider::Agy && w.client.is_alive())
                        .map(|w| w.client.clone())
                });
            let default_preset = g
                .settings
                .agent_configs
                .get("agy")
                .and_then(|c| {
                    c.default_permission
                        .as_deref()
                        .or(c.last_used_permission.as_deref())
                })
                .map(|p| agy::normalize_permission_preset(Some(p)).to_string())
                .unwrap_or_else(|| "auto".to_string());
            (source_cli_id, clean_ws, worker_client, source, default_preset)
        };

        if clean_ws.is_empty() || crate::chat::is_chat_sandbox_path(&clean_ws) {
            return Err("Choose a valid project workspace before forking this conversation.".into());
        }

        let mut ephemeral_pid: Option<u32> = None;
        let client = if let Some(c) = existing_client {
            c
        } else {
            if !agy::has_agy_auth_credential() {
                return Err(
                    "Antigravity is signed out — finish signing in to fork conversations."
                        .to_string(),
                );
            }
            if agy::is_agy_auth_paused() {
                return Err(
                    "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                        .to_string(),
                );
            }
            let cli_path = agy::resolve_cli_path().ok_or_else(|| {
                "Antigravity CLI (agy.exe) not found in %LOCALAPPDATA%\\agy\\bin".to_string()
            })?;
            let cwd_dir = PathBuf::from(&clean_ws);
            let cwd_dir = if cwd_dir.is_dir() {
                cwd_dir
            } else {
                std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
            };
            let launch = AcpLaunchConfig {
                program: cli_path,
                args: vec!["acp".into(), "--stdio".into()],
                workspace_dir: cwd_dir,
                auth_method_id: Some("oauth-personal".into()),
                resume_session_id: None,
                bypass_permissions: false,
            };
            let (c, _rx) = AcpClient::spawn(&launch)?;
            ephemeral_pid = Some(c.pid());
            let init_res = match c
                .call(
                    "initialize",
                    json!({
                        "protocolVersion": 1,
                        "clientCapabilities": {
                            "fs": { "readTextFile": false, "writeTextFile": false },
                            "terminal": false
                        },
                        "clientInfo": { "name": "NOVA", "version": env!("CARGO_PKG_VERSION") }
                    }),
                    Duration::from_secs(15),
                )
                .await
            {
                Ok(res) => res,
                Err(err) => {
                    if let Some(pid) = ephemeral_pid {
                        let _ = kill_owned_child_tree(pid);
                    }
                    return Err(format!("Could not initialize Antigravity CLI: {err}"));
                }
            };
            let supports_fork = init_res
                .pointer("/agentCapabilities/sessionCapabilities/fork")
                .is_some()
                || init_res
                    .pointer("/agentCapabilities/session_capabilities/fork")
                    .is_some();
            if !supports_fork {
                if let Some(pid) = ephemeral_pid {
                    let _ = kill_owned_child_tree(pid);
                }
                return Err(
                    "Installed Antigravity CLI does not support session/fork — run Update to upgrade agy."
                        .to_string(),
                );
            }
            match c
                .call(
                    "authenticate",
                    json!({ "methodId": "oauth-personal" }),
                    Duration::from_secs(15),
                )
                .await
            {
                Ok(auth_res) => {
                    agy::clear_agy_auth_required();
                    let tier = auth_res
                        .pointer("/_meta/antigravity/tier/name")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                    crate::agy_admin::set_cached_account_tier(tier);
                }
                Err(err) => {
                    if let Some(pid) = ephemeral_pid {
                        let _ = kill_owned_child_tree(pid);
                    }
                    if agy::looks_like_agy_auth_prompt(&err)
                        || err.to_ascii_lowercase().contains("timed out")
                    {
                        agy::mark_agy_auth_required();
                        return Err(
                            "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                                .to_string(),
                        );
                    }
                    return Err(format!("Could not authenticate Antigravity CLI: {err}"));
                }
            }
            c
        };

        let forked = match client.fork_session(&source_cli_id, &clean_ws).await {
            Ok(f) => {
                agy::clear_agy_auth_required();
                f
            }
            Err(err) => {
                if let Some(pid) = ephemeral_pid {
                    let _ = kill_owned_child_tree(pid);
                }
                if agy::looks_like_agy_auth_prompt(&err) {
                    agy::mark_agy_auth_required();
                    return Err(
                        "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                            .to_string(),
                    );
                }
                return Err(err);
            }
        };

        // Detach the newly forked session from the source/ephemeral worker so the next turn
        // opens a dedicated warm worker via `session/resume` without disturbing the source worker.
        client.close_session(&forked.session_id).await;
        if let Some(pid) = ephemeral_pid {
            let _ = kill_owned_child_tree(pid);
        }

        let transcript_path = discover_transcript_path(&forked.session_id, None, &Value::Null);
        let insights = if source_snapshot
            .as_ref()
            .is_some_and(|s| !s.turns.is_empty())
        {
            None
        } else {
            transcript_path
                .as_deref()
                .and_then(read_transcript_insights)
        };

        let ws_name = workspace_display_name(&clean_ws);
        let now = chrono::Utc::now().to_rfc3339();

        let session_out = {
            let mut g = self.inner.lock().unwrap();
            let base_title = source_snapshot
                .as_ref()
                .and_then(|s| s.custom_title.as_deref().or(s.last_user_input.as_deref()))
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let fork_title = match base_title {
                Some(ref t) if t.ends_with(" (Fork)") => sanitize_custom_chat_title(t),
                Some(ref t) => sanitize_custom_chat_title(&format!("{t} (Fork)")),
                None => Some("Branch".to_string()),
            };
            if let Some(ref title) = fork_title {
                g.chat_metadata.insert(
                    forked.session_id.clone(),
                    ChatHistoryMeta {
                        custom_title: Some(title.clone()),
                        pinned: false,
                        pinned_at: None,
                    },
                );
            }

            let src = source_snapshot.as_ref();
            let model_name = src
                .and_then(|s| s.model_name.clone())
                .or_else(|| forked.current_model_id.as_deref().and_then(humanize_model_name));

            let mut sess = AgentSession {
                conversation_id: forked.session_id.clone(),
                agent: "agy".to_string(),
                runtime_provider: Some(AgentProvider::Agy),
                runtime_sandbox: None,
                runtime_approval: None,
                runtime_model: src
                    .and_then(|s| s.runtime_model.clone())
                    .or_else(|| forked.current_model_id.clone()),
                runtime_effort: src.and_then(|s| s.runtime_effort.clone()),
                runtime_permission_preset: src
                    .and_then(|s| s.runtime_permission_preset.clone())
                    .or_else(|| forked.current_mode_id.clone())
                    .or(Some(default_preset)),
                workspace_path: clean_ws.clone(),
                workspace_name: ws_name,
                git_branch: src.and_then(|s| s.git_branch.clone()),
                model_name,
                custom_title: fork_title,
                last_user_input: src.and_then(|s| s.last_user_input.clone()),
                status: "completed".into(),
                phase: "done".into(),
                current_focus: None,
                mid_process_note: None,
                latest_thinking: None,
                latest_output: src.and_then(|s| s.latest_output.clone()),
                plan_steps: Vec::new(),
                focus_groups: src.map(|s| s.focus_groups.clone()).unwrap_or_default(),
                question_exchanges: Vec::new(),
                artifacts: Vec::new(),
                turns: src.map(|s| s.turns.clone()).unwrap_or_default(),
                transcript_path,
                queued_messages: Vec::new(),
                stop_requested: false,
                bg_running: false,
                cli_conversation_id: Some(forked.session_id.clone()),
                last_error: None,
                active_tool: None,
                steps: Vec::new(),
                diffs: Vec::new(),
                subagents: Vec::new(),
                process_chain: Vec::new(),
                started_at: now.clone(),
                updated_at: now,
                commands_count: src.map(|s| s.commands_count).unwrap_or(0),
                files_touched_count: src.map(|s| s.files_touched_count).unwrap_or(0),
                context_used_tokens: src.and_then(|s| s.context_used_tokens),
                context_window_tokens: src.and_then(|s| s.context_window_tokens),
                session_cost_usd: None,
                available_commands: agy::agy_slash_commands(),
                runtime_sandbox_enabled: src.map(|s| s.runtime_sandbox_enabled).unwrap_or(false),
                runtime_extra_dirs: src
                    .map(|s| s.runtime_extra_dirs.clone())
                    .unwrap_or_default(),
                runtime_custom_agent: src.and_then(|s| s.runtime_custom_agent.clone()),
                runtime_service_tier: None,
                runtime_orchestrator_planner: src
                    .and_then(|s| s.runtime_orchestrator_planner.clone()),
                runtime_orchestrator_executor: src
                    .and_then(|s| s.runtime_orchestrator_executor.clone()),
                rewind_context_prompt: None,
                fork_on_next_turn: false,
                worktree: None,
            };
            if let Some(ins) = insights {
                apply_insights_to_session(&mut sess, ins, true);
            }
            let cloned = sess.clone();
            g.sessions.insert(0, sess);
            cloned
        };

        self.persist();
        self.broadcast_snapshot(None);
        Ok(session_out)
    }

    /// Opens a saved Codex CLI or Desktop conversation as a resumable NOVA tab.
    pub fn open_past_codex_session(
        &self,
        session_id: &str,
        workspace_path: &str,
        title: Option<&str>,
    ) -> Result<AgentSession, String> {
        self.open_past_cli_session(AgentProvider::CodexCli, session_id, workspace_path, title)
    }

    pub fn open_past_claude_session(
        &self,
        session_id: &str,
        workspace_path: &str,
        title: Option<&str>,
    ) -> Result<AgentSession, String> {
        self.open_past_cli_session(AgentProvider::ClaudeCli, session_id, workspace_path, title)
    }

    fn open_past_cli_session(
        &self,
        provider: AgentProvider,
        session_id: &str,
        workspace_path: &str,
        title: Option<&str>,
    ) -> Result<AgentSession, String> {
        let sid = session_id.trim();
        if sid.is_empty() {
            return Err("Session ID is required".into());
        }
        let clean_ws = workspace_path.trim();
        if clean_ws.is_empty() || !Path::new(clean_ws).is_dir() {
            return Err(format!(
                "The {} session workspace is no longer available.",
                provider.display_name()
            ));
        }
        let ws_name = workspace_display_name(clean_ws);
        let now = chrono::Utc::now().to_rfc3339();
        let mut g = self.inner.lock().unwrap();
        if let Some(existing) = g
            .sessions
            .iter()
            .find(|s| s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid))
        {
            return Ok(existing.clone());
        }
        let key = provider.id();
        let cfg = g
            .settings
            .agent_configs
            .get(key)
            .cloned()
            .unwrap_or_default();
        let preset = cfg
            .default_permission
            .as_deref()
            .or(cfg.last_used_permission.as_deref())
            .unwrap_or(if provider == AgentProvider::CodexCli {
                "ask"
            } else {
                "default"
            });
        let (sandbox, approval) = if provider == AgentProvider::CodexCli {
            crate::agents::codex_cli::resolve_permission_preset(preset)
        } else {
            ("workspace-write", "on-request")
        };
        let session = AgentSession {
            conversation_id: sid.to_string(),
            agent: key.into(),
            runtime_provider: Some(provider),
            runtime_sandbox: Some(sandbox.into()),
            runtime_approval: Some(approval.into()),
            runtime_model: cfg.default_model.clone().or(cfg.last_used_model.clone()),
            runtime_effort: cfg.default_effort.clone().or(cfg.last_used_effort.clone()),
            runtime_permission_preset: Some(preset.into()),
            workspace_path: clean_ws.into(),
            workspace_name: ws_name,
            git_branch: None,
            model_name: None,
            custom_title: g
                .chat_metadata
                .get(sid)
                .and_then(|m| m.custom_title.clone()),
            last_user_input: title
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string),
            status: "completed".into(),
            phase: "done".into(),
            current_focus: None,
            mid_process_note: None,
            latest_thinking: None,
            latest_output: None,
            plan_steps: Vec::new(),
            focus_groups: Vec::new(),
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            turns: Vec::new(),
            transcript_path: None,
            queued_messages: Vec::new(),
            stop_requested: false,
            bg_running: false,
            cli_conversation_id: Some(sid.into()),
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
            available_commands: crate::agents::adapter_for(provider).slash_commands(),
            runtime_sandbox_enabled: cfg.sandbox_enabled,
            runtime_extra_dirs: Vec::new(),
            runtime_custom_agent: cfg.custom_agent,
            runtime_service_tier: cfg.default_service_tier.or(cfg.last_used_service_tier),
            runtime_orchestrator_planner: None,
            runtime_orchestrator_executor: None,
            rewind_context_prompt: None,
            fork_on_next_turn: false,
            worktree: None,
        };
        g.sessions.insert(0, session.clone());
        drop(g);
        self.persist();
        self.broadcast_snapshot(None);
        Ok(session)
    }

    /// Forks a Codex CLI or Claude Code session into a new branch tab whose next prompt runs
    /// `codex exec fork <id>` or `claude --resume <id> --fork-session`.
    pub fn fork_cli_session(
        &self,
        provider: AgentProvider,
        session_id: &str,
        workspace_path: &str,
    ) -> Result<AgentSession, String> {
        let sid = session_id.trim();
        if sid.is_empty() {
            return Err("Session ID is required to fork.".into());
        }
        if !matches!(provider, AgentProvider::CodexCli | AgentProvider::ClaudeCli) {
            return Err("Unsupported provider for CLI session fork.".into());
        }
        let now = chrono::Utc::now().to_rfc3339();
        let forked = {
            let mut g = self.inner.lock().unwrap();
            let src = g.sessions.iter().find(|s| {
                s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid)
            });
            let src_cli_id = src
                .and_then(|s| s.cli_conversation_id.clone())
                .unwrap_or_else(|| sid.to_string());
            let clean_ws = src
                .map(|s| s.workspace_path.clone())
                .filter(|w| !w.trim().is_empty())
                .unwrap_or_else(|| workspace_path.trim().to_string());
            if clean_ws.is_empty() || !Path::new(&clean_ws).is_dir() {
                return Err(format!(
                    "The {} session workspace is no longer available.",
                    provider.display_name()
                ));
            }
            let ws_name = src
                .map(|s| s.workspace_name.clone())
                .unwrap_or_else(|| workspace_display_name(&clean_ws));
            let base_title = src
                .and_then(|s| {
                    s.custom_title
                        .as_deref()
                        .or(s.last_user_input.as_deref())
                })
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or("Session");
            let new_cid = format!("fork-{}", uuid::Uuid::new_v4().simple());
            let cloned = if let Some(s) = src {
                let mut c = s.clone();
                c.conversation_id = new_cid;
                c.cli_conversation_id = Some(src_cli_id);
                c.custom_title = Some(format!("{base_title} (Fork)"));
                c.status = "completed".into();
                c.phase = "done".into();
                c.bg_running = false;
                c.stop_requested = false;
                c.queued_messages.clear();
                c.last_error = None;
                c.active_tool = None;
                c.updated_at = now.clone();
                c.rewind_context_prompt = None;
                c.fork_on_next_turn = true;
                c
            } else {
                let key = provider.id();
                let cfg = g
                    .settings
                    .agent_configs
                    .get(key)
                    .cloned()
                    .unwrap_or_default();
                let preset = cfg
                    .default_permission
                    .as_deref()
                    .or(cfg.last_used_permission.as_deref())
                    .unwrap_or(if provider == AgentProvider::CodexCli {
                        "ask"
                    } else {
                        "default"
                    });
                let (sandbox, approval) = if provider == AgentProvider::CodexCli {
                    crate::agents::codex_cli::resolve_permission_preset(preset)
                } else {
                    ("workspace-write", "on-request")
                };
                AgentSession {
                    conversation_id: new_cid,
                    agent: key.into(),
                    runtime_provider: Some(provider),
                    runtime_sandbox: Some(sandbox.into()),
                    runtime_approval: Some(approval.into()),
                    runtime_model: cfg.default_model.clone().or(cfg.last_used_model.clone()),
                    runtime_effort: cfg.default_effort.clone().or(cfg.last_used_effort.clone()),
                    runtime_permission_preset: Some(preset.into()),
                    workspace_path: clean_ws,
                    workspace_name: ws_name,
                    git_branch: None,
                    model_name: None,
                    custom_title: Some(format!("{base_title} (Fork)")),
                    last_user_input: Some(format!("{base_title} (Fork)")),
                    status: "completed".into(),
                    phase: "done".into(),
                    current_focus: None,
                    mid_process_note: None,
                    latest_thinking: None,
                    latest_output: None,
                    plan_steps: Vec::new(),
                    focus_groups: Vec::new(),
                    question_exchanges: Vec::new(),
                    artifacts: Vec::new(),
                    turns: Vec::new(),
                    transcript_path: None,
                    queued_messages: Vec::new(),
                    stop_requested: false,
                    bg_running: false,
                    cli_conversation_id: Some(src_cli_id),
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
                    available_commands: crate::agents::adapter_for(provider).slash_commands(),
                    runtime_sandbox_enabled: cfg.sandbox_enabled,
                    runtime_extra_dirs: Vec::new(),
                    runtime_custom_agent: cfg.custom_agent,
                    runtime_service_tier: cfg
                        .default_service_tier
                        .or(cfg.last_used_service_tier),
                    runtime_orchestrator_planner: None,
                    runtime_orchestrator_executor: None,
                    rewind_context_prompt: None,
                    fork_on_next_turn: true,
                    worktree: None,
                }
            };
            let ret = cloned.clone();
            g.sessions.insert(0, cloned);
            ret
        };
        self.persist();
        self.broadcast_snapshot(None);
        Ok(forked)
    }

    /// Gracefully recycles all idle warm `agy` ACP and legacy stream workers (e.g. after
    /// switching Google accounts or changing MCP/plugin config) without interrupting active turns.
    /// Returns `(recycled_count, active_skipped_count)`.
    pub async fn reset_agy_workers(&self) -> (usize, usize) {
        let mut to_close_acp: Vec<(Arc<AcpClient>, String)> = Vec::new();
        let mut to_close_pids: Vec<u32> = Vec::new();
        let mut active_skipped: usize = 0;

        {
            let mut g = self.inner.lock().unwrap();

            let mut idle_acp_keys: Vec<String> = Vec::new();
            for (k, w) in &g.acp_workers {
                if w.provider != AgentProvider::Agy {
                    continue;
                }
                if w.turn_active {
                    active_skipped += 1;
                } else {
                    idle_acp_keys.push(k.clone());
                }
            }
            for k in idle_acp_keys {
                if let Some(w) = g.acp_workers.remove(&k) {
                    g.bg_pids.remove(&k);
                    to_close_acp.push((w.client, w.acp_session_id));
                }
            }

            let mut idle_warm_keys: Vec<String> = Vec::new();
            for (k, w) in &g.warm_workers {
                if w.turn_active {
                    active_skipped += 1;
                } else {
                    idle_warm_keys.push(k.clone());
                }
            }
            for k in idle_warm_keys {
                if let Some(w) = g.warm_workers.remove(&k) {
                    g.bg_pids.remove(&k);
                    to_close_pids.push(w.pid);
                }
            }
        }

        let recycled = to_close_acp.len() + to_close_pids.len();

        for (client, sid) in to_close_acp {
            client.close_session(&sid).await;
            let _ = kill_owned_child_tree(client.pid());
        }
        for pid in to_close_pids {
            let _ = kill_owned_child_tree(pid);
        }

        crate::agy_admin::clear_cached_account_tier();
        self.broadcast_snapshot(None);
        (recycled, active_skipped)
    }
}
