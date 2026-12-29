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
    auto_summarize_group_steps, clean_user_prompt, dedup_and_merge_focus_groups,
    diff_timestamps_ms, extract_artifact_metadata, extract_focus_phrase, extract_plan_steps,
    format_tool_step, humanize_model_name, normalize_path_key, snapshot_logs_into_latest_turn,
    truncate_chars, upsert_session_artifact, AppCore,
};
use crate::agents::acp::{
    extract_config_allowed_values, extract_config_current_value, pick_permission_option_id,
    AcpClient, AcpDiffEntry, AcpLaunchConfig, AcpNotification, AcpPermissionDecision,
    AcpPermissionOption, AcpPermissionRequest,
};
use crate::agents::{agy, AgentProvider};
use crate::models::{
    AgentSession, FileDiffPreview, FocusGroup, HookRelayResponse, PendingApproval, PlanStepItem,
    SessionStep, SessionTurn, SlashCommandItem, SubagentNode,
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
    #[allow(dead_code)]
    LocalConfirm(std::sync::mpsc::SyncSender<bool>),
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

mod helpers;
mod notifications;
mod turn;

use helpers::*;

impl AppCore {
    /// Applies a live ACP mode change (`auto`, `accept-edits`, `default`, `plan`) on an
    /// already-running ACP worker without restarting the process.
    pub fn apply_live_acp_mode_change(&self, conversation_id: &str, normalized_preset: &str) {
        let (mode_opt, bypass) = agy::resolve_cli_flags_for_preset(normalized_preset);
        let worker_target = {
            let mut g = crate::lock_unpoisoned(&self.inner);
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
    pub(super) fn fail_acp_turn(&self, cid: &str, err: String) {
        let now_done = chrono::Utc::now().to_rfc3339();
        let mut was_stopped = false;
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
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

    /// Gracefully recycles all idle warm `agy` ACP and legacy stream workers (e.g. after
    /// switching Google accounts or changing MCP/plugin config) without interrupting active turns.
    /// Returns `(recycled_count, active_skipped_count)`.
    pub async fn reset_agy_workers(&self) -> (usize, usize) {
        let mut to_close_acp: Vec<(Arc<AcpClient>, String)> = Vec::new();
        let mut to_close_pids: Vec<u32> = Vec::new();
        let mut active_skipped: usize = 0;

        {
            let mut g = crate::lock_unpoisoned(&self.inner);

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
