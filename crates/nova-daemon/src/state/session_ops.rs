use super::{AppCore, ApprovalWaiter};
use crate::agents::AgentProviderExt;
use crate::models::{ApprovalRule, HookRelayResponse, QuestionExchange};
use crate::system_tools::kill_owned_child_tree;
use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

impl AppCore {
    pub fn resolve_approval(
        &self,
        approval_id: &str,
        decision: &str,                  // "allow" | "deny" | "ask"
        create_rule_scope: Option<&str>, // Some("session") | Some("workspace") | Some("global")
        edited_command: Option<&str>,
        deny_reason: Option<&str>,
    ) -> Result<(), String> {
        if !matches!(decision, "allow" | "deny" | "ask") {
            return Err("Invalid approval decision".into());
        }
        if let Some(scope) = create_rule_scope {
            if !matches!(scope, "session" | "workspace" | "global") {
                return Err("Invalid approval rule scope".into());
            }
            if decision == "ask" {
                return Err("A rule cannot be created when asking the terminal".into());
            }
        }

        let mut sound_cue = None;
        let mut delivery_failed = false;
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let pos = g
                .pending_approvals
                .iter()
                .position(|p| p.id == approval_id)
                .ok_or_else(|| "Approval request already settled or expired".to_string())?;

            let pending = g.pending_approvals[pos].clone();
            let overwrite_payload = if decision == "allow" {
                edited_command
                    .map(str::trim)
                    .filter(|c| !c.is_empty() && Some(*c) != pending.command_line.as_deref())
                    .map(|c| json!({ "CommandLine": c }))
            } else {
                None
            };

            let final_reason = if decision == "deny" {
                Some(
                    deny_reason
                        .map(str::trim)
                        .filter(|r| !r.is_empty())
                        .map(|r| format!("Denied from NOVA: {r}"))
                        .unwrap_or_else(|| "Denied from NOVA Mission Control".to_string()),
                )
            } else {
                None
            };

            // In Antigravity's PreToolUse hook spec, `"auto_approve"` skips AGY's secondary prompt
            // when the user explicitly approved the action inside NOVA.
            let hook_decision = match decision {
                "allow" => "auto_approve",
                other => other,
            };

            // Deliver decision cleanly to either an Antigravity App PreToolUse hook waiter
            // or a live native ACP `session/request_permission` JSON-RPC request.
            let delivered =
                g.approval_waiters
                    .remove(approval_id)
                    .is_some_and(|waiter| match waiter {
                        ApprovalWaiter::Hook(tx) => tx
                            .send(HookRelayResponse {
                                decision: Some(hook_decision.to_string()),
                                reason: final_reason,
                                overwrite: overwrite_payload,
                                ..Default::default()
                            })
                            .is_ok(),
                        ApprovalWaiter::Acp {
                            client,
                            rpc_id,
                            options,
                        } => {
                            let acp_decision = if decision == "ask" {
                                crate::agents::acp::AcpPermissionDecision::Cancelled
                            } else if let Some(opt_id) =
                                crate::agents::acp::pick_permission_option_id(
                                    &options,
                                    decision,
                                    create_rule_scope.is_some(),
                                )
                            {
                                crate::agents::acp::AcpPermissionDecision::Selected(opt_id)
                            } else {
                                crate::agents::acp::AcpPermissionDecision::Cancelled
                            };
                            client.respond_permission(rpc_id, acp_decision).is_ok()
                        }
                        ApprovalWaiter::LocalConfirm(tx) => tx.send(decision == "allow").is_ok(),
                    });

            g.pending_approvals.remove(pos);
            if !delivered {
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == pending.conversation_id)
                {
                    if sess.status == "waiting_approval" {
                        sess.status = "active".into();
                        sess.phase = "working".into();
                        for step in &mut sess.steps {
                            if step.status == "waiting" {
                                step.status = "running".into();
                            }
                        }
                    }
                }
                delivery_failed = true;
            } else {
                if let Some(scope) = create_rule_scope {
                    if let Some(pat) = pending
                        .risk
                        .suggested_rule_pattern
                        .clone()
                        .or_else(|| pending.command_line.clone())
                    {
                        let scope_target = match scope {
                            "session" => Some(pending.conversation_id.clone()),
                            "workspace" => Some(pending.workspace_path.clone()),
                            _ => None,
                        };
                        g.approval_rules.insert(
                            0,
                            ApprovalRule {
                                id: uuid::Uuid::new_v4().to_string(),
                                action: if decision == "deny" { "deny" } else { "allow" }.into(),
                                scope: scope.to_string(),
                                scope_target,
                                tool_matcher: pending.tool_name.clone(),
                                pattern: pat.clone(),
                                label: format!(
                                    "{} `{}` ({})",
                                    if decision == "deny" { "Block" } else { "Allow" },
                                    pat,
                                    scope
                                ),
                                created_at: chrono::Utc::now().to_rfc3339(),
                            },
                        );
                    }
                }

                match decision {
                    "allow" => {
                        sound_cue = Some("approved");
                    }
                    "deny" => {
                        sound_cue = Some("denied");
                    }
                    _ => {}
                }

                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == pending.conversation_id)
                {
                    sess.status = "active".into();
                    sess.phase = "working".into();
                    let next_step_status = if decision == "deny" {
                        "error"
                    } else {
                        "running"
                    };
                    for st in &mut sess.steps {
                        if st.status == "waiting" {
                            st.status = next_step_status.into();
                        }
                    }
                    for fg in &mut sess.focus_groups {
                        for st in &mut fg.steps {
                            if st.status == "waiting" {
                                st.status = next_step_status.into();
                            }
                        }
                    }
                }
            }
        }

        self.persist();
        self.broadcast_snapshot(sound_cue);
        if delivery_failed {
            Err(
                "The CLI approval request is no longer waiting; its approval was not delivered."
                    .into(),
            )
        } else {
            Ok(())
        }
    }

    pub fn resolve_question(
        &self,
        question_id: &str,
        answers: Vec<String>,
        skipped: bool,
        passthrough_to_ide: bool,
    ) -> Result<(), String> {
        let now_str = chrono::Utc::now().to_rfc3339();
        let sound_cue = if passthrough_to_ide {
            None
        } else {
            Some("approved")
        };

        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let pos = g
                .pending_questions
                .iter()
                .position(|q| q.id == question_id)
                .ok_or_else(|| "Question request already resolved or expired".to_string())?;
            let pq = g.pending_questions.remove(pos);

            let normalized_answers: Vec<String> = pq
                .questions
                .iter()
                .enumerate()
                .map(|(idx, _)| {
                    answers
                        .get(idx)
                        .map(|s| s.trim().to_string())
                        .unwrap_or_default()
                })
                .collect();

            if let Some(tx) = g.question_waiters.remove(question_id) {
                let reply = if passthrough_to_ide {
                    HookRelayResponse {
                        decision: Some("ask".into()),
                        ..Default::default()
                    }
                } else if skipped {
                    HookRelayResponse {
                        decision: Some("deny".into()),
                        reason: Some(
                            "User skipped the question in NOVA. Proceed with your recommended defaults or state your assumptions briefly."
                                .to_string(),
                        ),
                        ..Default::default()
                    }
                } else {
                    let mut lines = Vec::new();
                    for (idx, q) in pq.questions.iter().enumerate() {
                        let ans = normalized_answers
                            .get(idx)
                            .map(|s| s.as_str())
                            .unwrap_or("");
                        if !ans.is_empty() {
                            lines.push(format!("A{}: {} (Question: {})", idx + 1, ans, q.question));
                        } else {
                            lines.push(format!(
                                "A{}: [Skipped] (Question: {})",
                                idx + 1,
                                q.question
                            ));
                        }
                    }
                    HookRelayResponse {
                        decision: Some("deny".into()),
                        reason: Some(format!(
                            "User answered via NOVA (do NOT call ask_question again for these questions; proceed immediately with these choices):\n{}",
                            lines.join("\n")
                        )),
                        ..Default::default()
                    }
                };
                let _ = tx.send(reply);
            }

            let cid = pq.conversation_id.clone();
            let still_waiting = g.pending_approvals.iter().any(|a| a.conversation_id == cid)
                || g.pending_questions.iter().any(|q| q.conversation_id == cid);

            if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid) {
                if !passthrough_to_ide {
                    super::merge_question_exchange(
                        &mut sess.question_exchanges,
                        QuestionExchange {
                            id: pq.id.clone(),
                            questions: pq.questions.clone(),
                            answers: normalized_answers,
                            skipped,
                            timestamp: now_str.clone(),
                        },
                    );
                }
                if !still_waiting {
                    sess.status = "active".into();
                    if passthrough_to_ide {
                        sess.phase = "waiting_approval".into();
                        sess.mid_process_note = Some("Answer in Antigravity IDE".into());
                    } else {
                        sess.phase = "thinking".into();
                        sess.mid_process_note = Some(if skipped {
                            "Skipped — continuing…".into()
                        } else {
                            "Choice sent — continuing…".into()
                        });
                    }
                }
                sess.updated_at = now_str;
            }
        }

        self.persist();
        self.broadcast_snapshot(sound_cue);
        Ok(())
    }

    /// Halts an active session via ACP cancel / hook termination + pending approval denial + owned PID kill.
    pub fn stop_agent_session(&self, conversation_id: &str) -> Result<(), String> {
        let mut pid_to_kill: Option<u32> = None;
        let mut acp_cancel_target: Option<(Arc<crate::agents::acp::AcpClient>, String, String)> =
            None;
        let mut approval_ids_to_deny: Vec<String> = Vec::new();
        let mut question_ids_to_cancel: Vec<String> = Vec::new();
        let now_done = chrono::Utc::now().to_rfc3339();

        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let resolved_cid = g
                .pending_id_aliases
                .get(conversation_id)
                .cloned()
                .unwrap_or_else(|| conversation_id.to_string());

            let matched_ids = g
                .sessions
                .iter()
                .find(|s| {
                    s.conversation_id == resolved_cid
                        || s.conversation_id == conversation_id
                        || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                        || s.cli_conversation_id.as_deref() == Some(conversation_id)
                })
                .map(|s| (s.conversation_id.clone(), s.cli_conversation_id.clone()));

            let (canonical_cid, cli_cid_opt) = match matched_ids {
                Some(pair) => pair,
                None => return Err("Session not found".to_string()),
            };

            let id_matches = |id: &str| {
                id == canonical_cid
                    || id == conversation_id
                    || id == resolved_cid
                    || cli_cid_opt.as_deref() == Some(id)
            };

            for p in &g.pending_approvals {
                if id_matches(&p.conversation_id) {
                    approval_ids_to_deny.push(p.id.clone());
                }
            }
            for q in &g.pending_questions {
                if id_matches(&q.conversation_id) {
                    question_ids_to_cancel.push(q.id.clone());
                }
            }

            // Native ACP worker: prefer graceful `session/cancel` first (keeping the session resumable)
            let acp_key = if g.acp_workers.contains_key(&canonical_cid) {
                Some(canonical_cid.clone())
            } else if g.acp_workers.contains_key(conversation_id) {
                Some(conversation_id.to_string())
            } else {
                cli_cid_opt
                    .as_ref()
                    .filter(|c| g.acp_workers.contains_key(*c))
                    .cloned()
            };
            if let Some(key) = acp_key {
                if let Some(w) = g.acp_workers.get(&key) {
                    acp_cancel_target = Some((w.client.clone(), w.acp_session_id.clone(), key));
                }
            } else {
                let bg_pid = g
                    .bg_pids
                    .remove(&canonical_cid)
                    .or_else(|| g.bg_pids.remove(conversation_id));
                let worker_pid = g
                    .warm_workers
                    .remove(&canonical_cid)
                    .or_else(|| g.warm_workers.remove(conversation_id))
                    .map(|w| w.pid);
                let mut extra_pid: Option<u32> = None;
                if let Some(ref cli_cid) = cli_cid_opt {
                    extra_pid = g
                        .bg_pids
                        .remove(cli_cid)
                        .or_else(|| g.warm_workers.remove(cli_cid).map(|w| w.pid));
                }
                pid_to_kill = bg_pid.or(worker_pid).or(extra_pid);
            }

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == canonical_cid)
            {
                sess.stop_requested = true;
                sess.queued_messages.clear();
                sess.mid_process_note = None;
                sess.active_tool = None;
                if pid_to_kill.is_some()
                    || acp_cancel_target.is_some()
                    || sess.bg_running
                    || sess.status == "active"
                    || sess.status == "waiting_approval"
                {
                    Self::finalize_session_turn(sess, true, None, None, &now_done);
                }
            }
        }

        for aid in approval_ids_to_deny {
            let _ =
                self.resolve_approval(&aid, "deny", None, None, Some("Session stopped by user"));
        }
        for qid in question_ids_to_cancel {
            let _ = self.resolve_question(&qid, Vec::new(), true, false);
        }

        if let Some((client, sid, key)) = acp_cancel_target {
            let _ = client.cancel_turn(&sid);
            // Forceful fallback if an underlying command ignores `session/cancel`
            let core_watch = self.clone();
            let pid = client.pid();
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_millis(1600)).await;
                let still_active = {
                    let mut g = crate::lock_unpoisoned(&core_watch.inner);
                    let stuck = g
                        .acp_workers
                        .get(&key)
                        .is_some_and(|w| w.client.pid() == pid && w.turn_active);
                    if stuck {
                        g.acp_workers.remove(&key);
                        g.bg_pids.remove(&key);
                    }
                    stuck
                };
                if still_active {
                    let _ = kill_owned_child_tree(pid);
                }
            });
        }

        if let Some(pid) = pid_to_kill {
            let _ = kill_owned_child_tree(pid);
        }

        self.persist();
        self.broadcast_snapshot(Some("denied"));
        Ok(())
    }

    /// Updates, deletes, or immediately dispatches a queued follow-up message on a session.
    pub fn manage_session_queue(
        &self,
        conversation_id: &str,
        action: &str,
        index: usize,
        new_prompt: Option<&str>,
    ) -> Result<Value, String> {
        let cid_trimmed = conversation_id.trim();
        let action_trimmed = action.trim();
        if cid_trimmed.is_empty() {
            return Err("Conversation ID is required".into());
        }

        if action_trimmed == "delete" || action_trimmed == "update" {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let resolved_cid = g
                .pending_id_aliases
                .get(cid_trimmed)
                .cloned()
                .unwrap_or_else(|| cid_trimmed.to_string());
            let sess = g
                .sessions
                .iter_mut()
                .find(|s| {
                    s.conversation_id == resolved_cid
                        || s.conversation_id == cid_trimmed
                        || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                        || s.cli_conversation_id.as_deref() == Some(cid_trimmed)
                })
                .ok_or_else(|| "Session not found".to_string())?;
            let result = mutate_queued_messages(
                &mut sess.queued_messages,
                action_trimmed,
                index,
                new_prompt,
            )?;
            sess.updated_at = chrono::Utc::now().to_rfc3339();
            drop(g);
            self.persist();
            self.broadcast_snapshot(Some("step"));
            return Ok(result);
        }

        if action_trimmed == "send_now" {
            let (
                canonical_cid,
                target_prompt,
                preserved_queue,
                workspace_path,
                provider_str,
                runtime_model,
                runtime_effort,
                runtime_permission_preset,
                runtime_sandbox,
                runtime_approval,
                was_busy,
            ) = {
                let mut g = crate::lock_unpoisoned(&self.inner);
                let resolved_cid = g
                    .pending_id_aliases
                    .get(cid_trimmed)
                    .cloned()
                    .unwrap_or_else(|| cid_trimmed.to_string());
                let pos = g
                    .sessions
                    .iter()
                    .position(|s| {
                        s.conversation_id == resolved_cid
                            || s.conversation_id == cid_trimmed
                            || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                            || s.cli_conversation_id.as_deref() == Some(cid_trimmed)
                    })
                    .ok_or_else(|| "Session not found".to_string())?;

                let canonical = g.sessions[pos].conversation_id.clone();
                if index >= g.sessions[pos].queued_messages.len() {
                    return Err("Queued message not found".to_string());
                }
                let target_prompt = g.sessions[pos].queued_messages.remove(index);
                let preserved_queue = std::mem::take(&mut g.sessions[pos].queued_messages);
                let sess = &g.sessions[pos];
                let acp_active = g.acp_workers.get(&canonical).is_some_and(|w| w.turn_active);
                let busy =
                    acp_active || sess.status == "active" || sess.status == "waiting_approval";
                let provider_str = sess
                    .runtime_provider
                    .map(|p| p.id().to_string())
                    .unwrap_or_else(|| sess.agent.clone());

                (
                    canonical,
                    target_prompt,
                    preserved_queue,
                    sess.workspace_path.clone(),
                    provider_str,
                    sess.runtime_model.clone(),
                    sess.runtime_effort.clone(),
                    sess.runtime_permission_preset.clone(),
                    sess.runtime_sandbox.clone(),
                    sess.runtime_approval.clone(),
                    busy,
                )
            };

            if was_busy {
                let _ = self.stop_agent_session(&canonical_cid);
                {
                    let mut g = crate::lock_unpoisoned(&self.inner);
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == canonical_cid)
                    {
                        sess.queued_messages = preserved_queue;
                        sess.mid_process_note = Some("Sending queued message…".to_string());
                        sess.updated_at = chrono::Utc::now().to_rfc3339();
                    }
                }
                self.persist();
                self.broadcast_snapshot(Some("step"));

                let core_bg = self.clone();
                let cid_bg = canonical_cid.clone();
                let prompt_bg = target_prompt.clone();
                tokio::spawn(async move {
                    let deadline = tokio::time::Instant::now() + Duration::from_millis(2200);
                    loop {
                        let still_turning = {
                            let g = crate::lock_unpoisoned(&core_bg.inner);
                            g.acp_workers.get(&cid_bg).is_some_and(|w| w.turn_active)
                                || g.bg_pids.contains_key(&cid_bg)
                        };
                        if !still_turning || tokio::time::Instant::now() >= deadline {
                            break;
                        }
                        tokio::time::sleep(Duration::from_millis(50)).await;
                    }
                    let _ = core_bg.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                        workspace_path: &workspace_path,
                        conversation_id: Some(&cid_bg),
                        prompt: &prompt_bg,
                        model: runtime_model.as_deref(),
                        effort: runtime_effort.as_deref(),
                        requested_provider: Some(&provider_str),
                        requested_permission_preset: runtime_permission_preset.as_deref(),
                        requested_sandbox: runtime_sandbox.as_deref(),
                        requested_approval: runtime_approval.as_deref(),
                        sandbox_enabled: None,
                        extra_dirs: None,
                        custom_agent: None,
                        remote_agent: None,
                        remote_project: None,
                        new_project: None,
                        disable_slash_commands: None,
                        json_schema: None,
                        service_tier: None,
                        orchestrator_planner: None,
                        orchestrator_executor: None,
                        image_data_url: None,
                        images: None,
                        files: None,
                        use_worktree: None,
                        worktree_branch: None,
                    });
                });
            } else {
                {
                    let mut g = crate::lock_unpoisoned(&self.inner);
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == canonical_cid)
                    {
                        sess.queued_messages = preserved_queue;
                        sess.updated_at = chrono::Utc::now().to_rfc3339();
                    }
                }
                self.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                    workspace_path: &workspace_path,
                    conversation_id: Some(&canonical_cid),
                    prompt: &target_prompt,
                    model: runtime_model.as_deref(),
                    effort: runtime_effort.as_deref(),
                    requested_provider: Some(&provider_str),
                    requested_permission_preset: runtime_permission_preset.as_deref(),
                    requested_sandbox: runtime_sandbox.as_deref(),
                    requested_approval: runtime_approval.as_deref(),
                    sandbox_enabled: None,
                    extra_dirs: None,
                    custom_agent: None,
                    remote_agent: None,
                    remote_project: None,
                    new_project: None,
                    disable_slash_commands: None,
                    json_schema: None,
                    service_tier: None,
                    orchestrator_planner: None,
                    orchestrator_executor: None,
                    image_data_url: None,
                    images: None,
                    files: None,
                    use_worktree: None,
                    worktree_branch: None,
                })?;
            }

            return Ok(json!({
                "ok": true,
                "delivery": "sent_now",
                "prompt": target_prompt
            }));
        }

        Err(format!("Unknown queue action: {action_trimmed}"))
    }

    /// Reverts the most recent undoable edit on `file_path` in a session.
    pub fn revert_file_diff(
        &self,
        conversation_id: &str,
        file_path: &str,
    ) -> Result<String, String> {
        let (undo_target, undo_replacement) = {
            let g = crate::lock_unpoisoned(&self.inner);
            let sess = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == conversation_id)
                .ok_or_else(|| "Session not found".to_string())?;
            let diff = sess
                .diffs
                .iter()
                .find(|d| d.file_path == file_path && !d.reverted)
                .ok_or_else(|| "No revertible diff found for this file".to_string())?;
            let ut = diff
                .undo_target
                .clone()
                .ok_or_else(|| "Undo snapshot unavailable for this file".to_string())?;
            let ur = diff
                .undo_replacement
                .clone()
                .ok_or_else(|| "Undo replacement unavailable for this file".to_string())?;
            (ut, ur)
        };

        let path = Path::new(file_path);
        if !path.is_file() {
            return Err("File no longer exists on disk".to_string());
        }
        let current = fs::read_to_string(path).map_err(|e| format!("Failed reading file: {e}"))?;
        let current_lf = current.replace("\r\n", "\n");
        let rep_lf = undo_replacement.replace("\r\n", "\n");
        let restored = if !undo_replacement.is_empty() && current.contains(&undo_replacement) {
            current.replacen(&undo_replacement, &undo_target, 1)
        } else if current == undo_replacement || (!rep_lf.is_empty() && current_lf == rep_lf) {
            undo_target
        } else if !rep_lf.is_empty() && current_lf.contains(&rep_lf) {
            current_lf.replacen(&rep_lf, &undo_target.replace("\r\n", "\n"), 1)
        } else {
            return Err(
                "File has changed since this edit; open in Antigravity IDE to review manually"
                    .to_string(),
            );
        };

        fs::write(path, restored).map_err(|e| format!("Failed writing reverted file: {e}"))?;

        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == conversation_id)
            {
                if let Some(diff) = sess
                    .diffs
                    .iter_mut()
                    .find(|d| d.file_path == file_path && !d.reverted)
                {
                    diff.reverted = true;
                }
            }
        }

        self.broadcast_snapshot(Some("step"));
        let base = path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| file_path.to_string());
        Ok(format!("Reverted edit in {base}"))
    }

    /// Removes a project workspace's sessions from NOVA's in-memory & persisted state
    /// without deleting any project files or CLI transcripts on disk.
    pub fn forget_workspace_project(&self, workspace_path: &str) -> Result<Value, String> {
        let target_key = normalize_workspace_key(workspace_path);
        if target_key.is_empty() {
            return Err("Workspace path is required".into());
        }

        let session_matches_workspace = |s: &crate::models::AgentSession| {
            normalize_workspace_key(&s.workspace_path) == target_key
                || s.worktree.as_ref().is_some_and(|w| {
                    normalize_workspace_key(&w.source_workspace_path) == target_key
                })
        };

        let (matching_cids, active_cids) = {
            let g = crate::lock_unpoisoned(&self.inner);
            let mut all_ids = Vec::new();
            let mut active_ids = Vec::new();
            for s in &g.sessions {
                if session_matches_workspace(s) {
                    all_ids.push(s.conversation_id.clone());
                    if s.status == "active" || s.status == "waiting_approval" {
                        active_ids.push(s.conversation_id.clone());
                    }
                }
            }
            (all_ids, active_ids)
        };

        for cid in active_cids {
            let _ = self.stop_agent_session(&cid);
        }

        let removed_count = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let prev_len = g.sessions.len();
            let id_set: std::collections::HashSet<String> = matching_cids.into_iter().collect();
            g.sessions
                .retain(|s| !session_matches_workspace(s) && !id_set.contains(&s.conversation_id));
            g.pending_approvals
                .retain(|a| !id_set.contains(&a.conversation_id));
            g.pending_questions
                .retain(|q| !id_set.contains(&q.conversation_id));
            g.pending_id_aliases
                .retain(|k, v| !id_set.contains(k) && !id_set.contains(v));
            g.bg_pids.retain(|k, _| !id_set.contains(k));
            g.warm_workers.retain(|k, _| !id_set.contains(k));
            g.acp_workers.retain(|k, _| !id_set.contains(k));
            g.pending_tool_diffs.retain(|k, _| !id_set.contains(k));
            prev_len.saturating_sub(g.sessions.len())
        };

        self.persist();
        self.broadcast_snapshot(Some("step"));

        Ok(json!({
            "ok": true,
            "removedSessions": removed_count
        }))
    }
}

pub(super) fn normalize_workspace_key(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = trimmed
        .strip_prefix(r"\\?\")
        .or_else(|| trimmed.strip_prefix("//?/"))
        .unwrap_or(trimmed);
    stripped
        .replace('\\', "/")
        .trim_end_matches('/')
        .to_lowercase()
}

pub(super) fn mutate_queued_messages(
    queued: &mut Vec<String>,
    action: &str,
    index: usize,
    new_prompt: Option<&str>,
) -> Result<Value, String> {
    if index >= queued.len() {
        return Err("Queued message not found".to_string());
    }
    match action {
        "delete" => {
            let removed = queued.remove(index);
            Ok(json!({
                "ok": true,
                "removedPrompt": removed,
                "queuedMessages": queued.clone()
            }))
        }
        "update" => {
            let trimmed = new_prompt.unwrap_or("").trim();
            if trimmed.is_empty() {
                return Err("Queued message cannot be empty".to_string());
            }
            queued[index] = trimmed.to_string();
            Ok(json!({
                "ok": true,
                "queuedMessages": queued.clone()
            }))
        }
        other => Err(format!("Unknown queue action: {other}")),
    }
}

impl AppCore {
    /// Safely reads a Markdown or text artifact file associated with a tracked session or Antigravity brain folder.
    pub fn read_session_artifact(
        &self,
        conversation_id: Option<&str>,
        file_path: &str,
    ) -> Result<String, String> {
        let trimmed = file_path.trim();
        if trimmed.is_empty() {
            return Err("Artifact file path is empty".to_string());
        }
        let target_path = std::path::Path::new(trimmed);
        let canonical_target = std::fs::canonicalize(target_path)
            .map_err(|_| "Artifact file does not exist on disk".to_string())?;
        if !canonical_target.is_file() {
            return Err("Path is not a regular file".to_string());
        }

        let norm_target = super::normalize_path_key(&canonical_target.to_string_lossy());
        let is_brain_artifact = norm_target.contains("/.gemini/antigravity/brain/")
            || norm_target.contains("/.gemini/antigravity-cli/brain/");

        let authorized = is_brain_artifact || {
            let g = crate::lock_unpoisoned(&self.inner);
            g.sessions.iter().any(|s| {
                if let Some(cid) = conversation_id.filter(|c| !c.trim().is_empty()) {
                    if s.conversation_id != cid && s.cli_conversation_id.as_deref() != Some(cid) {
                        return false;
                    }
                }
                let ws_canon = std::fs::canonicalize(&s.workspace_path)
                    .map(|p| super::normalize_path_key(&p.to_string_lossy()))
                    .unwrap_or_else(|_| super::normalize_path_key(&s.workspace_path));
                if !ws_canon.is_empty() && norm_target.starts_with(&format!("{ws_canon}/")) {
                    return true;
                }
                s.artifacts
                    .iter()
                    .chain(s.turns.iter().flat_map(|t| t.artifacts.iter()))
                    .any(|a| {
                        std::fs::canonicalize(&a.path)
                            .map(|p| super::normalize_path_key(&p.to_string_lossy()) == norm_target)
                            .unwrap_or_else(|_| super::normalize_path_key(&a.path) == norm_target)
                    })
            })
        };

        if !authorized {
            return Err(
                "File is outside tracked session workspaces and Antigravity artifact directories"
                    .to_string(),
            );
        }

        let meta = std::fs::metadata(&canonical_target).map_err(|e| e.to_string())?;
        if meta.len() > 512_000 {
            return Err(
                "Artifact exceeds 512 KB inline preview limit; open in IDE instead".to_string(),
            );
        }

        std::fs::read_to_string(&canonical_target)
            .map_err(|e| format!("Failed reading artifact text: {e}"))
    }

    /// Shows a passive approval card inside NOVA's notch and blocks until the user responds or times out.
    #[allow(dead_code)]
    pub fn request_local_approval(
        &self,
        tool_name: &str,
        command_line: Option<String>,
        target_label: &str,
        risk_level: &str,
        risk_reason: &str,
        timeout: Duration,
    ) -> Result<bool, String> {
        let approval_id = format!("cu-{}", uuid::Uuid::new_v4());
        let (tx, rx) = std::sync::mpsc::sync_channel::<bool>(1);
        let score = if risk_level == "high" { 80 } else { 55 };
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            g.pending_approvals.push(crate::models::PendingApproval {
                id: approval_id.clone(),
                conversation_id: "nova-computer-use".to_string(),
                agent: "nova".to_string(),
                workspace_path: String::new(),
                workspace_name: target_label.to_string(),
                git_branch: None,
                tool_name: tool_name.to_string(),
                command_line,
                target_file: None,
                tool_args: json!({}),
                risk: crate::models::RiskAssessment {
                    level: risk_level.to_string(),
                    score,
                    reasons: vec![risk_reason.to_string()],
                    tags: vec!["computer-use".to_string()],
                    suggested_rule_pattern: None,
                },
                diff_preview: None,
                created_at: chrono::Utc::now().to_rfc3339(),
                expires_in_sec: timeout.as_secs(),
                is_headless_cli: true,
                supports_command_edit: false,
            });
            g.approval_waiters
                .insert(approval_id.clone(), ApprovalWaiter::LocalConfirm(tx));
        }
        self.broadcast_snapshot(Some("approval"));

        match rx.recv_timeout(timeout) {
            Ok(allowed) => Ok(allowed),
            Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => Ok(false),
            Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
                {
                    let mut g = crate::lock_unpoisoned(&self.inner);
                    g.pending_approvals.retain(|p| p.id != approval_id);
                    g.approval_waiters.remove(&approval_id);
                }
                self.broadcast_snapshot(None);
                Err("Timed out waiting for approval in NOVA notch.".to_string())
            }
        }
    }

    /// Cancels all pending local computer-use approvals immediately (kill switch).
    pub fn cancel_local_approvals(&self) -> usize {
        let count = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let ids: Vec<String> = g
                .pending_approvals
                .iter()
                .filter(|p| p.id.starts_with("cu-"))
                .map(|p| p.id.clone())
                .collect();
            let n = ids.len();
            g.pending_approvals.retain(|p| !p.id.starts_with("cu-"));
            for id in ids {
                g.approval_waiters.remove(&id);
            }
            n
        };
        if count > 0 {
            self.broadcast_snapshot(None);
        }
        count
    }
}
