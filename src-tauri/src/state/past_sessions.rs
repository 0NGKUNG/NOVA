//! Past session listing, reopening, and forking across ACP and CLI agents.

use super::{
    apply_insights_to_session, discover_transcript_path, humanize_model_name,
    normalize_path_key, read_transcript_insights, sanitize_custom_chat_title, sort_past_cli_sessions, workspace_display_name, AppCore,
};
use crate::agents::acp::{
    AcpClient, AcpLaunchConfig,
};
use crate::agents::{agy, AgentProvider};
use crate::models::{
    AgentSession, ChatHistoryMeta, PastCliSession,
};
use crate::system_tools::kill_owned_child_tree;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::time::Duration;


impl AppCore {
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
                .filter(|s| s.created_by_nova)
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
                let promoted = !existing.created_by_nova;
                existing.created_by_nova = true;
                if saved_custom_title.is_some() {
                    existing.custom_title = saved_custom_title;
                }
                let out = existing.clone();
                drop(g);
                if promoted {
                    self.broadcast_snapshot(None);
                }
                return Ok(out);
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
                created_by_nova: true,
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
                created_by_nova: true,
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
            created_by_nova: true,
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
                    created_by_nova: true,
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
}
