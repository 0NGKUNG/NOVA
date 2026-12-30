mod background;
mod hook_handler;
mod session_merge;
mod transcripts;
use session_merge::*;
use transcripts::*;

pub mod acp_dispatch;
mod cli_stream;
pub mod past_sessions;
pub mod warm_pool;

pub mod dispatch;

mod formatting;

mod git_utils;

pub mod rewind;

mod session_ops;

pub mod worktree;

pub use acp_dispatch::{AcpSessionWorker, ApprovalWaiter};

pub use dispatch::{DispatchPromptParams, WarmAgyWorker};

pub use formatting::{
    detect_git_branch_for_dir, sanitize_custom_chat_title, sort_past_cli_sessions,
    workspace_display_name,
};

use formatting::{
    auto_summarize_group_steps, clean_assistant_output, clean_user_prompt, diff_timestamps_ms,
    extract_artifact_metadata, extract_focus_phrase, extract_latest_thinking_paragraph,
    extract_plan_steps, extract_question_items, format_tool_step, humanize_model_name,
    merge_question_exchange, parse_question_result_answers, truncate_chars,
    upsert_session_artifact, FormattedStepMeta,
};

use crate::agents::{build_agent_descriptors, AgentProvider};

use crate::agy_hooks::{inspect_antigravity_hooks, read_antigravity_app_permission_preset};

use crate::fs_utils::{normalize_path_key, nova_data_dir};

use crate::models::{
    AgentSession, AgyHookStatus, ApprovalRule, ChatHistoryMeta, FileDiffPreview, FocusGroup,
    HookRelayResponse, NormalizedHookEnvelope, NovaSettings, NovaSnapshot, PendingApproval,
    PendingQuestion, PlanStepItem, QuestionExchange, QuestionItem, SessionArtifact, SessionStep,
    SessionTurn, SubagentNode, WorkspaceEntry,
};

use crate::risk::{assess_tool_risk, build_file_diff_preview};

use crate::system_tools::{discover_recent_workspaces, kill_owned_child_tree};

use serde::{Deserialize, Serialize};

use serde_json::{json, Value};

use std::collections::HashMap;

use std::fs;

use std::io::{Read, Seek, SeekFrom};

use std::path::{Path, PathBuf};

use std::sync::{Arc, Mutex};

use std::time::{Duration, Instant};

use tokio::sync::{broadcast, oneshot};

pub const CORE_PORT: u16 = 47920;

fn default_night_light_temp() -> u32 {
    nova_platform::wayland::gamma::DEFAULT_TEMP_K
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SystemTogglePrefs {
    #[serde(default)]
    pub stay_awake: bool,
    #[serde(default)]
    pub night_light_enabled: bool,
    #[serde(default = "default_night_light_temp")]
    pub night_light_temp: u32,
}

impl Default for SystemTogglePrefs {
    fn default() -> Self {
        Self {
            stay_awake: false,
            night_light_enabled: false,
            night_light_temp: default_night_light_temp(),
        }
    }
}

fn default_wallpaper_fit() -> String {
    "cover".to_string()
}

fn default_accent_mode() -> String {
    "preset".to_string()
}

fn default_accent_preset() -> String {
    "blue".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WallpaperPrefs {
    #[serde(default)]
    pub path: String,
    #[serde(default)]
    pub solid_black: bool,
    #[serde(default = "default_wallpaper_fit")]
    pub fit_mode: String,
    #[serde(default = "default_accent_mode")]
    pub accent_mode: String,
    #[serde(default = "default_accent_preset")]
    pub accent_preset: String,
    #[serde(default)]
    pub dynamic_accent: String,
    #[serde(default)]
    pub swatches: Vec<String>,
    #[serde(default)]
    pub folders: Vec<String>,
}

impl Default for WallpaperPrefs {
    fn default() -> Self {
        Self {
            path: String::new(),
            solid_black: false,
            fit_mode: default_wallpaper_fit(),
            accent_mode: default_accent_mode(),
            accent_preset: default_accent_preset(),
            dynamic_accent: String::new(),
            swatches: Vec::new(),
            folders: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct PersistedStore {
    #[serde(default)]
    settings: NovaSettings,
    #[serde(default)]
    approval_rules: Vec<ApprovalRule>,
    #[serde(default)]
    chat_metadata: std::collections::BTreeMap<String, ChatHistoryMeta>,
    #[serde(default)]
    system_toggles: SystemTogglePrefs,
    #[serde(default)]
    wallpaper: WallpaperPrefs,
}

pub struct InnerState {
    pub settings: NovaSettings,
    pub sessions: Vec<AgentSession>,
    pub pending_approvals: Vec<PendingApproval>,
    pub pending_questions: Vec<PendingQuestion>,
    pub approval_waiters: HashMap<String, ApprovalWaiter>,
    pub question_waiters: HashMap<String, oneshot::Sender<HookRelayResponse>>,
    pub pending_tool_diffs: HashMap<String, FileDiffPreview>,
    pub bg_pids: HashMap<String, u32>,
    pub warm_workers: HashMap<String, WarmAgyWorker>,
    pub acp_workers: HashMap<String, AcpSessionWorker>,
    pub pending_id_aliases: HashMap<String, String>,
    pub approval_rules: Vec<ApprovalRule>,
    pub chat_metadata: std::collections::BTreeMap<String, ChatHistoryMeta>,
    pub system_toggles: SystemTogglePrefs,
    pub wallpaper: WallpaperPrefs,
    pub ipc_token: String,
}

#[derive(Default)]
struct SnapshotCache {
    agy_hooks: Option<(bool, AgyHookStatus, Instant)>,
    recent_workspaces: Option<(Vec<String>, Vec<WorkspaceEntry>, Instant)>,
}

#[derive(Clone)]
pub struct AppCore {
    pub inner: Arc<Mutex<InnerState>>,
    pub events_tx: broadcast::Sender<Value>,
    pub monitor_store: Arc<Mutex<crate::monitor_store::MonitorStore>>,
    pub idle_inhibitor: Arc<nova_platform::dbus::inhibit::IdleInhibitor>,
    pub night_light: Arc<nova_platform::wayland::gamma::NightLightController>,
    pub clipboard: Arc<nova_platform::wayland::clipboard::ClipboardManager>,
    snapshot_cache: Arc<Mutex<SnapshotCache>>,
}

fn tighten_secret_perms(path: &std::path::Path) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
    }
}

fn ensure_token_file(filename: &str) -> String {
    let path = nova_data_dir().join(filename);
    if let Ok(existing) = fs::read_to_string(&path) {
        let t = existing.trim();
        if t.len() >= 32 && t.chars().all(|c| c.is_ascii_hexdigit()) {
            tighten_secret_perms(&path);
            return t.to_string();
        }
    }
    let token = format!(
        "{}{}",
        uuid::Uuid::new_v4().simple(),
        uuid::Uuid::new_v4().simple()
    );
    let _ = fs::write(&path, &token);
    tighten_secret_perms(&path);
    token
}

impl AppCore {
    pub fn new() -> Self {
        let data_dir = nova_data_dir();
        let store_path = data_dir.join("state.json");

        let mut persisted: PersistedStore = fs::read_to_string(&store_path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();

        if !persisted.wallpaper.solid_black && persisted.wallpaper.path.trim().is_empty() {
            if let Some(seed) = nova_platform::wallpaper::detect_initial_wallpaper_path() {
                persisted.wallpaper.path = seed;
            }
        }

        let ipc_token = ensure_token_file("ipc.token");
        let (events_tx, _) = broadcast::channel(32);

        let core = Self {
            inner: Arc::new(Mutex::new(InnerState {
                settings: persisted.settings,
                sessions: Vec::new(),
                pending_approvals: Vec::new(),
                pending_questions: Vec::new(),
                approval_waiters: HashMap::new(),
                question_waiters: HashMap::new(),
                pending_tool_diffs: HashMap::new(),
                bg_pids: HashMap::new(),
                warm_workers: HashMap::new(),
                acp_workers: HashMap::new(),
                pending_id_aliases: HashMap::new(),
                approval_rules: persisted.approval_rules,
                chat_metadata: persisted.chat_metadata,
                system_toggles: persisted.system_toggles,
                wallpaper: persisted.wallpaper,
                ipc_token,
            })),
            events_tx,
            monitor_store: Arc::new(Mutex::new(crate::monitor_store::MonitorStore::load(
                data_dir.join("monitor_history.json"),
            ))),
            idle_inhibitor: Arc::new(nova_platform::dbus::inhibit::IdleInhibitor::new()),
            night_light: Arc::new(nova_platform::wayland::gamma::NightLightController::new()),
            clipboard: Arc::new(nova_platform::wayland::clipboard::ClipboardManager::new(
                data_dir.join("clipboard"),
            )),
            snapshot_cache: Arc::new(Mutex::new(SnapshotCache::default())),
        };

        core.persist();
        core
    }

    #[cfg(test)]
    pub(crate) fn new_for_test(token: &str) -> Self {
        let (events_tx, _) = broadcast::channel(32);
        Self {
            inner: Arc::new(Mutex::new(InnerState {
                settings: NovaSettings::default(),
                sessions: Vec::new(),
                pending_approvals: Vec::new(),
                pending_questions: Vec::new(),
                approval_waiters: HashMap::new(),
                question_waiters: HashMap::new(),
                pending_tool_diffs: HashMap::new(),
                bg_pids: HashMap::new(),
                warm_workers: HashMap::new(),
                acp_workers: HashMap::new(),
                pending_id_aliases: HashMap::new(),
                approval_rules: Vec::new(),
                chat_metadata: std::collections::BTreeMap::new(),
                system_toggles: SystemTogglePrefs::default(),
                wallpaper: WallpaperPrefs::default(),
                ipc_token: token.to_string(),
            })),
            events_tx,
            monitor_store: Arc::new(Mutex::new(
                crate::monitor_store::MonitorStore::new_in_memory(),
            )),
            idle_inhibitor: Arc::new(nova_platform::dbus::inhibit::IdleInhibitor::new()),
            night_light: Arc::new(nova_platform::wayland::gamma::NightLightController::new()),
            clipboard: Arc::new(nova_platform::wayland::clipboard::ClipboardManager::new(
                std::env::temp_dir().join(format!("nova-test-clip-{}", uuid::Uuid::new_v4())),
            )),
            snapshot_cache: Arc::new(Mutex::new(SnapshotCache::default())),
        }
    }

    pub fn invalidate_hooks_cache(&self) {
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.agy_hooks = None;
        }
    }

    fn cached_agy_hooks(&self, approve_in_island: bool) -> AgyHookStatus {
        let now = Instant::now();
        if let Ok(cache) = self.snapshot_cache.lock() {
            if let Some((flag, ref status, ts)) = cache.agy_hooks {
                if flag == approve_in_island && now.duration_since(ts) < Duration::from_secs(6) {
                    return status.clone();
                }
            }
        }
        let fresh = inspect_antigravity_hooks(approve_in_island);
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.agy_hooks = Some((approve_in_island, fresh.clone(), now));
        }
        fresh
    }

    fn cached_recent_workspaces(&self, active_paths: &[String]) -> Vec<WorkspaceEntry> {
        let now = Instant::now();
        if let Ok(cache) = self.snapshot_cache.lock() {
            if let Some((ref prev_paths, ref entries, ts)) = cache.recent_workspaces {
                if prev_paths.as_slice() == active_paths
                    && now.duration_since(ts) < Duration::from_secs(15)
                {
                    return entries.clone();
                }
            }
        }
        let fresh = discover_recent_workspaces(active_paths);
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.recent_workspaces = Some((active_paths.to_vec(), fresh.clone(), now));
        }
        fresh
    }

    pub fn persist(&self) {
        let store = {
            let guard = crate::lock_unpoisoned(&self.inner);
            PersistedStore {
                settings: guard.settings.clone(),
                approval_rules: guard.approval_rules.clone(),
                chat_metadata: guard.chat_metadata.clone(),
                system_toggles: guard.system_toggles.clone(),
                wallpaper: guard.wallpaper.clone(),
            }
        };
        if let Ok(raw) = serde_json::to_string_pretty(&store) {
            let tmp = nova_data_dir().join("state.json.tmp");
            let dst = nova_data_dir().join("state.json");
            if fs::write(&tmp, raw).is_ok() {
                let _ = fs::rename(&tmp, &dst);
            }
        }
    }

    pub fn system_toggles(&self) -> SystemTogglePrefs {
        crate::lock_unpoisoned(&self.inner).system_toggles.clone()
    }

    pub fn save_stay_awake_pref(&self, enabled: bool) {
        crate::lock_unpoisoned(&self.inner)
            .system_toggles
            .stay_awake = enabled;
        self.persist();
    }

    pub fn save_night_light_pref(&self, enabled: bool, temperature: u32) {
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            g.system_toggles.night_light_enabled = enabled;
            g.system_toggles.night_light_temp = temperature.clamp(
                nova_platform::wayland::gamma::MIN_TEMP_K,
                nova_platform::wayland::gamma::MAX_TEMP_K,
            );
        }
        self.persist();
    }

    pub fn wallpaper_prefs(&self) -> WallpaperPrefs {
        crate::lock_unpoisoned(&self.inner).wallpaper.clone()
    }

    pub fn update_wallpaper_prefs(&self, next: WallpaperPrefs) {
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            g.wallpaper = next.clone();
        }
        self.persist();
        let _ = self.events_tx.send(json!({
            "type": "wallpaper_changed",
            "state": next,
        }));
    }

    /// Updates persisted user metadata (custom title / pin state) for a saved or active chat session,
    /// syncing any matching open tab immediately.
    pub fn update_chat_metadata(
        &self,
        session_id: &str,
        custom_title: Option<&str>,
        pinned: Option<bool>,
    ) -> Result<ChatHistoryMeta, String> {
        let sid = session_id.trim();
        if sid.is_empty() {
            return Err("Session ID is required".into());
        }
        let now = chrono::Utc::now().to_rfc3339();
        let updated = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let canonical_id = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid))
                .and_then(|s| s.cli_conversation_id.clone())
                .unwrap_or_else(|| sid.to_string());

            let mut meta = g
                .chat_metadata
                .get(&canonical_id)
                .or_else(|| g.chat_metadata.get(sid))
                .cloned()
                .unwrap_or_default();

            if let Some(raw_title) = custom_title {
                meta.custom_title = sanitize_custom_chat_title(raw_title);
            }
            if let Some(want_pin) = pinned {
                meta.pinned = want_pin;
                if want_pin {
                    if meta.pinned_at.is_none() {
                        meta.pinned_at = Some(now);
                    }
                } else {
                    meta.pinned_at = None;
                }
            }

            if canonical_id != sid {
                g.chat_metadata.remove(sid);
            }
            if meta.custom_title.is_none() && !meta.pinned {
                g.chat_metadata.remove(&canonical_id);
            } else {
                g.chat_metadata.insert(canonical_id.clone(), meta.clone());
            }

            for sess in &mut g.sessions {
                if sess.conversation_id == sid
                    || sess.conversation_id == canonical_id
                    || sess.cli_conversation_id.as_deref() == Some(sid)
                    || sess.cli_conversation_id.as_deref() == Some(canonical_id.as_str())
                {
                    sess.custom_title = meta.custom_title.clone();
                }
            }

            meta
        };

        self.persist();
        self.broadcast_snapshot(None);
        Ok(updated)
    }

    pub fn running_session_ids(&self) -> std::collections::HashSet<String> {
        let g = crate::lock_unpoisoned(&self.inner);
        let mut running = std::collections::HashSet::new();
        for s in &g.sessions {
            if s.bg_running || g.bg_pids.contains_key(&s.conversation_id) {
                running.insert(s.conversation_id.clone());
                if let Some(cli_id) = &s.cli_conversation_id {
                    running.insert(cli_id.clone());
                }
            }
        }
        running
    }

    pub fn purge_deleted_sessions(&self, session_ids: &[String]) {
        if session_ids.is_empty() {
            return;
        }
        let targets: std::collections::HashSet<&str> = session_ids
            .iter()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .collect();
        if targets.is_empty() {
            return;
        }
        let mut stale_pids: Vec<u32> = Vec::new();
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            for id in &targets {
                g.chat_metadata.remove(*id);
            }
            let mut removed_cids = Vec::new();
            g.sessions.retain(|s| {
                let matches = targets.contains(s.conversation_id.as_str())
                    || s.cli_conversation_id
                        .as_deref()
                        .is_some_and(|cli_id| targets.contains(cli_id));
                let is_running = s.bg_running;
                if matches && !is_running {
                    removed_cids.push(s.conversation_id.clone());
                    if let Some(cli_id) = &s.cli_conversation_id {
                        removed_cids.push(cli_id.clone());
                    }
                    false
                } else {
                    true
                }
            });
            for cid in removed_cids {
                if let Some(worker) = g.acp_workers.remove(&cid) {
                    stale_pids.push(worker.client.pid());
                }
            }
        }
        for pid in stale_pids {
            let _ = kill_owned_child_tree(pid);
        }
        self.persist();
        self.broadcast_snapshot(None);
    }

    pub fn snapshot(&self) -> NovaSnapshot {
        // Clone lightweight in-memory state first so blocking I/O never holds `self.inner.lock()`.
        let (
            settings,
            mut sessions_out,
            pending_approvals,
            pending_questions,
            approval_rules,
            active_paths,
        ) = {
            let guard = crate::lock_unpoisoned(&self.inner);
            let active_paths: Vec<String> = guard
                .sessions
                .iter()
                .filter(|session| {
                    !crate::chat::is_chat_sandbox_path(&session.workspace_path)
                        && !worktree::is_nova_worktree_path(&session.workspace_path)
                        && (session.runtime_provider.is_some()
                            || is_nova_cli_session_origin(
                                session.transcript_path.as_deref(),
                                session.cli_conversation_id.is_some(),
                                &session.conversation_id,
                            ))
                })
                .map(|s| {
                    s.worktree
                        .as_ref()
                        .map(|w| w.source_workspace_path.clone())
                        .unwrap_or_else(|| s.workspace_path.clone())
                })
                .collect();
            let sessions_out: Vec<_> = guard
                .sessions
                .iter()
                .filter(|session| !crate::chat::is_chat_sandbox_path(&session.workspace_path))
                .cloned()
                .collect();
            (
                guard.settings.clone(),
                sessions_out,
                guard.pending_approvals.clone(),
                guard.pending_questions.clone(),
                guard.approval_rules.clone(),
                active_paths,
            )
        };

        let agy_hooks = self.cached_agy_hooks(settings.agy_approve_in_island);
        let recent_workspaces = self.cached_recent_workspaces(&active_paths);
        let agents = build_agent_descriptors();
        let agy_cli_available = agents
            .iter()
            .any(|a| a.id == AgentProvider::Agy && a.available);
        for s in &mut sessions_out {
            dedup_and_merge_focus_groups(&mut s.focus_groups);
            dedup_session_diffs(&mut s.diffs);
        }

        NovaSnapshot {
            version: env!("CARGO_PKG_VERSION").to_string(),
            settings,
            sessions: sessions_out,
            pending_approvals,
            pending_questions,
            approval_rules,
            agy_hooks,
            recent_workspaces,
            agents,
            agy_cli_available,
        }
    }

    pub fn broadcast_snapshot(&self, sound_cue: Option<&str>) {
        // Avoid allocating or retaining multi-MB snapshots in the broadcast ring buffer.
        // Subscribers build a fresh snapshot on demand when triggered (coalescing bursts).
        if self.events_tx.receiver_count() == 0 {
            return;
        }
        let _ = self.events_tx.send(json!({
            "type": "_snapshot_dirty",
            "sound": sound_cue
        }));
    }

    /// Updates the per-session CLI permission preset (isolated from Antigravity Desktop App).
    pub fn set_session_permission_preset(
        &self,
        conversation_id: &str,
        preset: &str,
    ) -> Result<(), String> {
        let cid = conversation_id.trim();
        let raw_preset = preset.trim();
        if cid.is_empty() || raw_preset.is_empty() {
            return Err("Conversation ID and permission preset are required".into());
        }
        let live_acp_update: Option<(String, String)> = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let sess = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid))
                .ok_or_else(|| "Session not found".to_string())?;
            let provider = sess.runtime_provider.unwrap_or(AgentProvider::Agy);
            let adapter = crate::agents::adapter_for(provider);
            let normalized =
                crate::agents::agy::normalize_permission_preset(Some(raw_preset)).to_string();
            sess.runtime_permission_preset = Some(normalized.clone());
            let target_cid = sess.conversation_id.clone();
            let cfg = g
                .settings
                .agent_configs
                .entry(adapter.id().to_string())
                .or_default();
            cfg.last_used_permission = Some(normalized.clone());
            Some((target_cid, normalized))
        };
        if let Some((target_cid, normalized)) = live_acp_update {
            self.apply_live_acp_mode_change(&target_cid, &normalized);
        }
        self.persist();
        self.broadcast_snapshot(None);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::session_ops::{mutate_queued_messages, normalize_workspace_key};
    use super::{
        apply_insights_to_session, clean_user_prompt, dedup_and_merge_focus_groups,
        dedup_session_diffs, hook_completion_sound, is_cli_hook_event, is_nova_cli_session_origin,
        sanitize_custom_chat_title, sort_past_cli_sessions, workspace_display_name, AgentProvider,
        AgentSession, FileDiffPreview, FocusGroup, SessionStep, SessionTurn, TranscriptInsights,
    };
    use crate::models::{NormalizedHookEnvelope, PastCliSession, ProcessAncestor};
    use serde_json::Value;

    #[test]
    fn app_transcripts_never_enter_cli_lists_even_with_a_stale_cli_link() {
        assert!(!is_nova_cli_session_origin(
            Some(r"C:\Users\dev\.gemini\antigravity\brain\app-id\transcript.jsonl"),
            true,
            "app-id"
        ));
        assert!(is_nova_cli_session_origin(
            Some(r"C:\Users\dev\.gemini\antigravity-cli\brain\cli-id\transcript.jsonl"),
            false,
            "cli-id"
        ));
        assert!(is_nova_cli_session_origin(None, false, "pending-run-1"));
        assert!(!is_nova_cli_session_origin(None, false, "app-id"));
    }

    #[test]
    fn same_workspace_app_hook_cannot_be_mistaken_for_a_pending_cli_hook() {
        let base = NormalizedHookEnvelope {
            agent: "antigravity".into(),
            event: "PreToolUse".into(),
            conversation_id: "app-id".into(),
            workspace_path: r"C:\work\project".into(),
            transcript_path: None,
            git_branch: None,
            model_name: None,
            last_user_input: None,
            tool_call_id: None,
            tool_name: None,
            tool_args: Value::Null,
            command_line: None,
            target_file: None,
            step_idx: None,
            error: None,
            termination_reason: None,
            subagent_role: None,
            process_chain: vec![ProcessAncestor {
                pid: 10,
                name: "Antigravity.exe".into(),
            }],
            raw_payload: Value::Null,
        };
        assert!(!is_cli_hook_event(
            &base,
            Some(r"C:\Users\dev\.gemini\antigravity\brain\app-id\transcript.jsonl")
        ));
        assert!(is_cli_hook_event(
            &base,
            Some(r"C:\Users\dev\.gemini\antigravity-cli\brain\cli-id\transcript.jsonl")
        ));
        let cli_process = NormalizedHookEnvelope {
            process_chain: vec![ProcessAncestor {
                pid: 20,
                name: "agy.exe".into(),
            }],
            ..base
        };
        assert!(is_cli_hook_event(&cli_process, None));
    }

    #[test]
    fn app_completion_does_not_play_cli_ready_sound() {
        assert_eq!(hook_completion_sound(false, false), None);
        assert_eq!(hook_completion_sound(false, true), Some("ready"));
        assert_eq!(hook_completion_sound(true, false), Some("ready"));
    }

    #[test]
    fn dedup_merges_transcript_and_hook_focus_groups_without_collapsing_distinct_parallel_calls() {
        let mk_step = |id: &str,
                       call_id: Option<&str>,
                       event: &str,
                       verb: &str,
                       summary: &str,
                       range: Option<&str>,
                       status: &str| SessionStep {
            id: id.to_string(),
            call_id: call_id.map(str::to_string),
            step_idx: None,
            event: event.to_string(),
            tool_name: Some(
                if verb == "Ran" {
                    "run_command"
                } else {
                    "read_file"
                }
                .to_string(),
            ),
            summary: summary.to_string(),
            command_line: None,
            detail: None,
            verb: verb.to_string(),
            file_path: None,
            line_range: range.map(str::to_string),
            start_line: None,
            added_lines: None,
            removed_lines: None,
            unified_diff: None,
            exit_code: None,
            started_at: None,
            completed_at: None,
            status: status.to_string(),
            timestamp: "2026-11-25T07:51:30Z".to_string(),
        };

        let title = "Inspecting headless agy runner, live NOVA session state, and CLI flags";
        let mut groups = vec![
            FocusGroup {
                id: "fg-1".to_string(),
                title: title.to_string(),
                explicit_focus: true,
                pre_text: None,
                thinking: None,
                thinking_duration_ms: None,
                thinking_tokens: None,
                started_at: "2026-11-25T07:51:30Z".to_string(),
                ended_at: Some("2026-11-25T07:52:05Z".to_string()),
                steps: vec![
                    mk_step(
                        "tr-0",
                        None,
                        "Transcript",
                        "Analyzed",
                        "state.rs",
                        Some("#L1800-2600"),
                        "done",
                    ),
                    mk_step(
                        "tr-1",
                        None,
                        "Transcript",
                        "Analyzed",
                        "state.rs",
                        Some("#L2601-3545"),
                        "done",
                    ),
                    mk_step(
                        "tr-2",
                        None,
                        "Transcript",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "tr-3",
                        None,
                        "Transcript",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "tr-4",
                        None,
                        "Transcript",
                        "Ran",
                        "Inspect live NOVA session snapshot",
                        None,
                        "done",
                    ),
                ],
            },
            FocusGroup {
                id: "uuid-fg-2".to_string(),
                title: title.to_string(),
                explicit_focus: true,
                pre_text: None,
                thinking: None,
                thinking_duration_ms: None,
                thinking_tokens: None,
                started_at: "2026-11-25T07:52:05Z".to_string(),
                ended_at: None,
                steps: vec![
                    mk_step(
                        "hk-0",
                        Some("call_1"),
                        "PreToolUse",
                        "Analyzed",
                        "state.rs",
                        Some("#L1800-2600"),
                        "done",
                    ),
                    mk_step(
                        "hk-1",
                        Some("call_2"),
                        "PreToolUse",
                        "Analyzed",
                        "state.rs",
                        Some("#L2601-3545"),
                        "done",
                    ),
                    mk_step(
                        "hk-2",
                        Some("call_3"),
                        "PreToolUse",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "hk-3",
                        Some("call_4"),
                        "PreToolUse",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "running",
                    ),
                    mk_step(
                        "hk-4",
                        Some("call_5"),
                        "PreToolUse",
                        "Ran",
                        "Inspect live NOVA session snapshot",
                        None,
                        "running",
                    ),
                ],
            },
        ];

        dedup_and_merge_focus_groups(&mut groups);

        assert_eq!(
            groups.len(),
            1,
            "Duplicate consecutive focus groups must merge into 1"
        );
        assert_eq!(groups[0].started_at, "2026-11-25T07:51:30Z");
        assert_eq!(
            groups[0].ended_at, None,
            "Merged active group must stay open"
        );
        assert_eq!(
            groups[0].steps.len(),
            5,
            "All 5 steps (including 2 distinct SKILL.md reads) must be preserved without doubling to 10"
        );
        assert_eq!(groups[0].steps[2].call_id.as_deref(), Some("call_3"));
        assert_eq!(groups[0].steps[3].call_id.as_deref(), Some("call_4"));
        assert_eq!(groups[0].steps[3].status, "running");
    }

    #[test]
    fn dedup_session_diffs_removes_identical_unreverted_hunks() {
        let mut diffs = vec![
            FileDiffPreview {
                file_path: "c:\\Users\\dev\\Desktop\\NOVA\\src\\App.tsx".into(),
                added_lines: 4,
                removed_lines: 1,
                unified_diff: "@@ -1,2 +1,5 @@\n+const a = 1;".into(),
                timestamp: "2026-11-25T07:52:10Z".into(),
                start_line: Some(1),
                undo_target: None,
                undo_replacement: None,
                reverted: false,
            },
            FileDiffPreview {
                file_path: "C:/Users/dev/Desktop/NOVA/src/App.tsx".into(),
                added_lines: 4,
                removed_lines: 1,
                unified_diff: "@@ -1,2 +1,5 @@\n+const a = 1;\n".into(),
                timestamp: "2026-11-25T07:52:05Z".into(),
                start_line: Some(1),
                undo_target: None,
                undo_replacement: None,
                reverted: false,
            },
        ];
        dedup_session_diffs(&mut diffs);
        assert_eq!(diffs.len(), 1);
    }

    #[test]
    fn apply_insights_skips_premature_backfill_and_protects_newer_bg_turn() {
        let mut sess = AgentSession {
            conversation_id: "c1".into(),
            agent: "antigravity".into(),
            created_by_nova: true,
            runtime_provider: Some(AgentProvider::Agy),
            runtime_sandbox: None,
            runtime_approval: None,
            runtime_model: None,
            runtime_effort: None,
            runtime_permission_preset: None,
            workspace_path: "c:\\repo".into(),
            workspace_name: "repo".into(),
            git_branch: None,
            model_name: None,
            custom_title: None,
            last_user_input: Some("turn 2".into()),
            status: "active".into(),
            phase: "thinking".into(),
            current_focus: None,
            mid_process_note: Some("Warm session — reasoning…".into()),
            latest_thinking: None,
            latest_output: None,
            plan_steps: Vec::new(),
            focus_groups: Vec::new(),
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            turns: vec![
                SessionTurn {
                    id: "turn-1".into(),
                    user_prompt: "turn 1".into(),
                    assistant_output: Some("old output".into()),
                    thinking: None,
                    model_name: None,
                    tool_calls_count: 1,
                    files_touched_count: 0,
                    focus_groups: Vec::new(),
                    diffs: Vec::new(),
                    question_exchanges: Vec::new(),
                    artifacts: Vec::new(),
                    started_at: None,
                    completed_at: None,
                    is_active: false,
                    checkpoint: None,
                },
                SessionTurn {
                    id: "turn-2".into(),
                    user_prompt: "turn 2".into(),
                    assistant_output: None,
                    thinking: None,
                    model_name: None,
                    tool_calls_count: 0,
                    files_touched_count: 0,
                    focus_groups: Vec::new(),
                    diffs: Vec::new(),
                    question_exchanges: Vec::new(),
                    artifacts: Vec::new(),
                    started_at: None,
                    completed_at: None,
                    is_active: true,
                    checkpoint: None,
                },
            ],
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
            started_at: "2026-11-25T07:50:00Z".into(),
            updated_at: "2026-11-25T07:51:00Z".into(),
            commands_count: 0,
            files_touched_count: 0,
            context_used_tokens: None,
            context_window_tokens: None,
            session_cost_usd: None,
            available_commands: Vec::new(),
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

        let stale_ins = TranscriptInsights {
            has_explicit_turn: true,
            user_prompt: Some("turn 1".into()),
            latest_output: Some("old output".into()),
            turns: vec![sess.turns[0].clone()],
            ..Default::default()
        };
        assert!(!apply_insights_to_session(&mut sess, stale_ins, true));
        assert_eq!(sess.last_user_input.as_deref(), Some("turn 2"));
        assert_eq!(sess.turns.len(), 2);
        assert!(sess.latest_output.is_none());

        // Same turn, allow_structural_backfill = false must NOT inject transcript focus_groups
        sess.bg_running = false;
        let same_turn_ins = TranscriptInsights {
            has_explicit_turn: true,
            user_prompt: Some("turn 2".into()),
            focus_groups: vec![FocusGroup {
                id: "fg-1".into(),
                title: "Reading files".into(),
                explicit_focus: true,
                pre_text: None,
                thinking: None,
                thinking_duration_ms: None,
                thinking_tokens: None,
                started_at: "2026-11-25T07:51:01Z".into(),
                ended_at: None,
                steps: Vec::new(),
            }],
            turns: sess.turns.clone(),
            ..Default::default()
        };
        let _ = apply_insights_to_session(&mut sess, same_turn_ins, false);
        assert!(
            sess.focus_groups.is_empty(),
            "Backfill must stay disabled while hooks manage live focus_groups"
        );
    }

    #[test]
    fn clean_user_prompt_preserves_multiline_formatting_and_full_length() {
        let long_body = format!(
            "<USER_REQUEST>\nFix the following UI issues:\n1. Make prompt expandable\n2. Preserve code indentation:\n```ts\nconst x = () => {{\n  return {};\n}};\n```\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nuploaded 1 image(s):\n</ADDITIONAL_METADATA>",
            "a".repeat(600)
        );
        let cleaned = clean_user_prompt(&long_body).expect("should clean prompt");
        assert!(cleaned.contains("1. Make prompt expandable\n2. Preserve code indentation:"));
        assert!(cleaned.contains("  return aaaaa"));
        assert!(
            cleaned.len() > 600,
            "full prompt must not be truncated at 240 chars"
        );
        assert!(!cleaned.contains("ADDITIONAL_METADATA"));

        let spaced_paragraphs = "<USER_REQUEST>\nhey i let gpt do thing\n\nbecaseu of compact space\n\n\nget it\n</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(spaced_paragraphs).as_deref(),
            Some("hey i let gpt do thing\n\nbecaseu of compact space\n\n\nget it"),
            "must preserve exact blank lines and paragraph spacing typed by the user"
        );
    }

    #[test]
    fn clean_user_prompt_strips_legacy_and_tagged_handoff_context() {
        let legacy = "<USER_REQUEST>[Context from preceding Antigravity IDE session in workspace `NOVA`:\nLast user request: start git init here remote url https://github.com/0NGKUNG/NOVA.git\nLast assistant summary: Git is initialized in `C:\\Users\\dev\\Desktop\\NOVA`, connected [README.md](file:///C:/README.md).]\n\nexpand able to see full promt\ncorrect the promt format</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(legacy).as_deref(),
            Some("expand able to see full promt\ncorrect the promt format")
        );

        let tagged = "<USER_REQUEST><NOVA_HANDOFF_CONTEXT>\nWorkspace: `NOVA`\nLast user request: init\nLast assistant summary: done\n</NOVA_HANDOFF_CONTEXT>\n\nPlease run tests and verify build</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(tagged).as_deref(),
            Some("Please run tests and verify build")
        );
    }

    #[test]
    fn clean_user_prompt_formats_screenshot_attachment_cleanly() {
        let with_snip = "Check alignment on top bar\n\n[Attached Screenshot: `C:\\Users\\dev\\AppData\\Local\\Temp\\nova-snip-123.png` — inspect this image file with read_file]";
        assert_eq!(
            clean_user_prompt(with_snip).as_deref(),
            Some("Check alignment on top bar\n\n📎 Attached screenshot: `nova-snip-123.png`")
        );

        let with_multi = "Compare these two designs\n\n[Attached Images — inspect each image file with read_file:\n- `C:\\Users\\dev\\AppData\\Local\\NOVA\\snips\\mockup-1.png`\n- `C:\\Users\\dev\\AppData\\Local\\NOVA\\snips\\photo-2.jpg`]";
        assert_eq!(
            clean_user_prompt(with_multi).as_deref(),
            Some("Compare these two designs\n\n📎 Attached images: `mockup-1.png`, `photo-2.jpg`")
        );
    }

    #[test]
    fn extract_questions_and_artifacts_support_protojson_and_live_hook_shapes() {
        use super::{
            extract_artifact_metadata, extract_question_items, parse_question_result_answers,
        };
        use serde_json::json;

        // 1. Stringified protojson `questions` from `transcript.jsonl`
        let tr_args = json!({
            "questions": "[{\"options\":[\"(Recommended) Aura Waveform Bars\",\"Cosmic NOVA Star\"],\"question\":\"Which right-side indicator fits NOVA's theme best?\"},{\"options\":[\"Apple Blur-Glide\",\"Crisp Slot Flip\"],\"is_multi_select\":true,\"question\":\"Which text-appear animation do you want?\"}]"
        });
        let qs = extract_question_items(&tr_args).expect("should parse transcript questions");
        assert_eq!(qs.len(), 2);
        assert_eq!(
            qs[0].question,
            "Which right-side indicator fits NOVA's theme best?"
        );
        assert_eq!(qs[0].options.len(), 2);
        assert!(!qs[0].is_multi_select);
        assert!(qs[1].is_multi_select);

        // 2. Direct JSON array `questions` from `PreToolUse` hook
        let hook_args = json!({
            "questions": [
                {
                    "question": "Pick deployment target",
                    "options": ["Vercel", "Cloudflare"],
                    "is_multi_select": false
                }
            ]
        });
        let hqs = extract_question_items(&hook_args).expect("should parse hook questions");
        assert_eq!(hqs.len(), 1);
        assert_eq!(hqs[0].options, vec!["Vercel", "Cloudflare"]);

        // 3. Parse `A1:` / `A2:` tool result
        let tool_res = "Created At: 2026-11-27T12:01:26+07:00\nCompleted At: 2026-11-27T12:05:36+07:00\nA1: (Recommended) Aura Waveform Bars\nA2: Apple Blur-Glide";
        let (answers, skipped) = parse_question_result_answers(tool_res, 2);
        assert!(!skipped);
        assert_eq!(
            answers,
            vec!["(Recommended) Aura Waveform Bars", "Apple Blur-Glide"]
        );

        // 4. Extract `ArtifactMetadata` from `write_file`
        let art_args = json!({
            "Path": "C:\\Users\\dev\\.gemini\\antigravity\\brain\\abc\\implementation_plan.md",
            "ArtifactMetadata": "{\"RequestFeedback\":true,\"Summary\":\"Implementation plan for ask_question support\",\"UserFacing\":true}"
        });
        let art = extract_artifact_metadata("write_file", &art_args, None, "2026-11-27T05:10:00Z")
            .expect("should extract artifact metadata");
        assert_eq!(art.file_name, "implementation_plan.md");
        assert!(art.request_feedback);
        assert!(art.user_facing);
        assert_eq!(art.summary, "Implementation plan for ask_question support");
    }

    #[test]
    fn agent_adapters_isolate_image_prompts_and_emit_typed_stream_events() {
        use crate::agents::{adapter_for, AgentProvider};
        use std::path::PathBuf;

        let img = vec![PathBuf::from("/tmp/shot.png")];
        let agy = adapter_for(AgentProvider::Agy);
        let agy_prompt = agy.format_prompt_with_images("Fix header", &img);
        assert!(
            agy_prompt.contains("read_file"),
            "AGY must include read_file hint"
        );
    }

    #[test]
    fn agent_registry_descriptors_expose_all_registered_agents() {
        let descriptors = crate::agents::build_agent_descriptors();
        assert_eq!(descriptors.len(), 1);
        assert!(descriptors.iter().any(|d| d.id == AgentProvider::Agy));
        let agy = descriptors
            .iter()
            .find(|d| d.id == AgentProvider::Agy)
            .unwrap();
        assert!(
            !agy.models.is_empty(),
            "AGY descriptor must carry its model catalog"
        );
        assert_eq!(agy.default_permission_preset, "auto");
        let preset_ids: Vec<&str> = agy
            .permission_presets
            .iter()
            .map(|p| p.id.as_str())
            .collect();
        assert_eq!(
            preset_ids,
            vec!["auto", "accept-edits", "default", "plan", "full_access"],
            "AGY CLI must expose exact native agy acp modes plus Full Access"
        );
    }

    #[test]
    fn agy_live_models_parser_and_error_stream_events_are_accurate() {
        use crate::agents::{adapter_for, agy, AgentProvider, AgentStreamEvent};

        let sample = "\
Fetching available models...\n\
gemini-4-carbon-high\tGemini 4 Carbon (High)\n\
gemini-4-carbon-low\tGemini 4 Carbon (Low)\n\
gemini-4-carbon-medium\tGemini 4 Carbon (Medium)\n\
gemini-4-neon-xhigh\tGemini 4 Neon (XHigh)\n\
gemini-4-neon-medium\tGemini 4 Neon (Medium)\n\
gemini-4-hydrogen-high\tGemini 4 Hydrogen (High)\n\
gemini-4-hydrogen-xhigh\tGemini 4 Hydrogen (XHigh)\n\
gemini-pro-orchestrator-neon\tOrchestrator (Neon)\n\
gemini-pro-orchestrator\tOrchestrator (Carbon)\n\
gemini-pro-orchestrator-argon\tOrchestrator (Argon)\n\
claude-opus-5-5-low\tClaude Opus 5.5 (Low)\n\
claude-opus-5-5-high\tClaude Opus 5.5 (High)\n\
claude-sonnet-5-5-medium\tClaude Sonnet 5.5 (Medium)\n\
claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n\
gpt-oss-120b-medium\tGPT-OSS 120B (Medium)\n";

        let models = agy::parse_agy_models_output(sample);
        let carbon = models.iter().find(|m| m.id == "gemini-4-carbon").unwrap();
        assert_eq!(carbon.name, "Gemini 4 Carbon");
        assert_eq!(carbon.supported_efforts, vec!["low", "medium", "high"]);
        assert!(carbon.effort_in_slug);

        let neon = models.iter().find(|m| m.id == "gemini-4-neon").unwrap();
        assert_eq!(neon.supported_efforts, vec!["medium", "xhigh"]);

        // All `gemini-pro-orchestrator*` variants collapse into one unified `Orchestrator` row
        assert_eq!(
            models
                .iter()
                .filter(|m| agy::is_orchestrator_model_id(&m.id))
                .count(),
            1
        );
        let orch = models
            .iter()
            .find(|m| m.id == "gemini-pro-orchestrator")
            .unwrap();
        assert_eq!(orch.name, "Orchestrator");
        let orch_cfg = orch
            .orchestrator
            .as_ref()
            .expect("Orchestrator must expose role config");
        let planner_ids: Vec<&str> = orch_cfg.planners.iter().map(|p| p.id.as_str()).collect();
        let executor_ids: Vec<&str> = orch_cfg.executors.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(
            planner_ids,
            vec!["gemini-4-neon", "gemini-4-carbon", "claude-opus-5-5"]
        );
        assert_eq!(
            executor_ids,
            vec!["gemini-4-hydrogen", "gemini-4-neon", "claude-sonnet-5-5"]
        );
        assert_eq!(
            orch_cfg.planners[0].supported_efforts,
            vec!["medium", "xhigh"]
        );

        let gpt_oss = models
            .iter()
            .find(|m| m.id == "gpt-oss-120b-medium")
            .unwrap();
        assert!(
            gpt_oss.supported_efforts.is_empty(),
            "single-variant slug stays 1-click"
        );

        assert!(agy::model_slug_has_effort_suffix("gemini-4-neon-max"));
        assert_eq!(agy::normalize_permission_preset(Some("follow_agy")), "auto");
        assert_eq!(agy::normalize_permission_preset(Some("smart")), "auto");
        assert_eq!(
            agy::normalize_permission_preset(Some("accept_edits")),
            "accept-edits"
        );
        assert_eq!(agy::normalize_permission_preset(Some("review")), "default");
        assert_eq!(agy::normalize_permission_preset(Some("plan")), "plan");
        assert_eq!(
            agy::normalize_permission_preset(Some("turbo")),
            "full_access"
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("auto"),
            (Some("auto"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("accept-edits"),
            (Some("accept-edits"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("default"),
            (Some("default"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("plan"),
            (Some("plan"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("full_access"),
            (None, true)
        );

        let allowed_orch = vec![
            "gemini-pro-orchestrator-neon".to_string(),
            "gemini-pro-orchestrator".to_string(),
            "gemini-pro-orchestrator-argon".to_string(),
        ];
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("gemini-4-neon-high"), &allowed_orch),
            "gemini-pro-orchestrator-neon"
        );
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("gemini-4-carbon-high"), &allowed_orch),
            "gemini-pro-orchestrator"
        );
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("claude-opus-5-5-high"), &allowed_orch),
            "gemini-pro-orchestrator-neon"
        );

        let sample_cfg = serde_json::json!([
            {
                "id": "model",
                "options": [
                    { "value": "gemini-4-neon" },
                    { "value": "gemini-pro-orchestrator" },
                    { "value": "gemini-pro-orchestrator-neon" },
                    { "value": "gpt-oss-120b-medium" }
                ]
            }
        ]);
        assert_eq!(
            agy::resolve_acp_model_and_effort(Some("gemini-4-neon-high"), None, &sample_cfg),
            (Some("gemini-4-neon".to_string()), Some("high".to_string()))
        );
        assert_eq!(
            agy::resolve_acp_model_and_effort_with_orchestrator(
                Some("gemini-pro-orchestrator"),
                Some("high"),
                Some("gemini-4-carbon-high"),
                &sample_cfg
            ),
            (Some("gemini-pro-orchestrator".to_string()), None)
        );
        assert_eq!(
            agy::resolve_acp_model_and_effort(Some("gpt-oss-120b-medium"), None, &sample_cfg),
            (Some("gpt-oss-120b-medium".to_string()), None)
        );

        let agy_adapter = adapter_for(AgentProvider::Agy);
        let err_ev = agy_adapter
            .parse_stream_line(
                r#"{"event":"step_update","step_update":{"step_type":"error_message","message":"Rate limit hit"}}"#,
            )
            .expect("must parse step_update error_message");
        assert!(matches!(
            err_ev,
            AgentStreamEvent::ErrorMessage { ref message } if message == "Rate limit hit"
        ));
    }

    #[test]
    fn chat_history_metadata_sanitizes_titles_extracts_projects_and_sorts_pins_first() {
        assert_eq!(sanitize_custom_chat_title("   "), None);
        assert_eq!(
            sanitize_custom_chat_title("  Fix\n  sidebar\tlayout  "),
            Some("Fix sidebar layout".to_string())
        );
        let long_title = "a".repeat(150);
        assert_eq!(sanitize_custom_chat_title(&long_title).unwrap().len(), 120);

        assert_eq!(
            workspace_display_name(r"C:\Users\dev\Desktop\NOVA\"),
            "NOVA"
        );
        assert_eq!(workspace_display_name("/home/dev/my-app"), "my-app");
        assert_eq!(workspace_display_name("   "), "");

        let mut sessions = vec![
            PastCliSession {
                session_id: "s-new".into(),
                cwd: r"C:\Users\dev\Desktop\NOVA".into(),
                workspace_name: "NOVA".into(),
                title: "Newest unpinned".into(),
                original_title: Some("Newest unpinned".into()),
                custom_title: None,
                updated_at: "2026-12-01T12:00:00Z".into(),
                already_open: false,
                pinned: false,
                pinned_at: None,
            },
            PastCliSession {
                session_id: "s-pin-old".into(),
                cwd: r"C:\Users\dev\Desktop\Other".into(),
                workspace_name: "Other".into(),
                title: "Custom pinned".into(),
                original_title: Some("Old chat".into()),
                custom_title: Some("Custom pinned".into()),
                updated_at: "2026-11-20T08:00:00Z".into(),
                already_open: false,
                pinned: true,
                pinned_at: Some("2026-12-01T09:00:00Z".into()),
            },
            PastCliSession {
                session_id: "s-pin-new".into(),
                cwd: r"C:\Users\dev\Desktop\NOVA".into(),
                workspace_name: "NOVA".into(),
                title: "Recent pin".into(),
                original_title: Some("Recent pin".into()),
                custom_title: None,
                updated_at: "2026-11-21T08:00:00Z".into(),
                already_open: false,
                pinned: true,
                pinned_at: Some("2026-12-01T11:00:00Z".into()),
            },
        ];

        sort_past_cli_sessions(&mut sessions);
        let ordered_ids: Vec<&str> = sessions.iter().map(|s| s.session_id.as_str()).collect();
        assert_eq!(ordered_ids, vec!["s-pin-new", "s-pin-old", "s-new"]);
    }

    #[test]
    fn manage_session_queue_updates_deletes_and_validates_bounds() {
        let mut queue = vec!["first".to_string(), "second".to_string()];

        let err_oob = mutate_queued_messages(&mut queue, "delete", 2, None).unwrap_err();
        assert_eq!(err_oob, "Queued message not found");

        let err_empty = mutate_queued_messages(&mut queue, "update", 0, Some("   ")).unwrap_err();
        assert_eq!(err_empty, "Queued message cannot be empty");

        let updated = mutate_queued_messages(&mut queue, "update", 1, Some("  edited second  "))
            .expect("update should succeed");
        assert_eq!(updated["ok"], true);
        assert_eq!(
            queue,
            vec!["first".to_string(), "edited second".to_string()]
        );

        let deleted =
            mutate_queued_messages(&mut queue, "delete", 0, None).expect("delete should succeed");
        assert_eq!(deleted["removedPrompt"], "first");
        assert_eq!(queue, vec!["edited second".to_string()]);
    }

    #[test]
    fn normalize_workspace_key_matches_slash_and_prefix_variants() {
        assert_eq!(
            normalize_workspace_key(r"\\?\C:\Users\dev\Desktop\NOVA\"),
            "c:/users/dev/desktop/nova"
        );
        assert_eq!(
            normalize_workspace_key("C:/Users/dev/Desktop/NOVA"),
            "c:/users/dev/desktop/nova"
        );
        assert_eq!(normalize_workspace_key("   "), "");
    }

    #[test]
    fn persisted_store_defaults_and_roundtrips_system_toggles() {
        use super::{PersistedStore, SystemTogglePrefs};
        let legacy: PersistedStore = serde_json::from_str("{}").expect("legacy store parses");
        assert_eq!(legacy.system_toggles, SystemTogglePrefs::default());
        assert!(!legacy.system_toggles.stay_awake);
        assert!(!legacy.system_toggles.night_light_enabled);
        assert_eq!(legacy.system_toggles.night_light_temp, 4000);

        let mut store = legacy;
        store.system_toggles = SystemTogglePrefs {
            stay_awake: true,
            night_light_enabled: true,
            night_light_temp: 3500,
        };
        let raw = serde_json::to_string(&store).expect("serialize store");
        let parsed: PersistedStore = serde_json::from_str(&raw).expect("roundtrip store");
        assert_eq!(parsed.system_toggles, store.system_toggles);
    }

    #[test]
    fn persisted_store_defaults_and_roundtrips_wallpaper_prefs() {
        use super::{PersistedStore, WallpaperPrefs};
        let legacy: PersistedStore = serde_json::from_str("{}").expect("legacy store parses");
        assert!(!legacy.wallpaper.solid_black);
        assert_eq!(legacy.wallpaper.fit_mode, "cover");
        assert_eq!(legacy.wallpaper.accent_mode, "preset");
        assert_eq!(legacy.wallpaper.accent_preset, "blue");

        let mut store = legacy;
        store.wallpaper = WallpaperPrefs {
            path: String::new(),
            solid_black: true,
            fit_mode: "contain".to_string(),
            accent_mode: "auto".to_string(),
            accent_preset: "mauve".to_string(),
            dynamic_accent: "#cba6f7".to_string(),
            swatches: vec!["#cba6f7".to_string(), "#89b4fa".to_string()],
            folders: Vec::new(),
        };
        let raw = serde_json::to_string(&store).expect("serialize store");
        assert!(raw.contains("\"solidBlack\":true"));
        let parsed: PersistedStore = serde_json::from_str(&raw).expect("roundtrip store");
        assert_eq!(parsed.wallpaper, store.wallpaper);
    }
}
