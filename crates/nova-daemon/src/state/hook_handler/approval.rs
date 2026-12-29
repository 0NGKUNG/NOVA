use super::*;

impl AppCore {
    pub(super) async fn handle_pre_tool_interception(
        &self,
        ctx: HookContext,
        outcome: SessionUpdateOutcome,
    ) -> HookRelayResponse {
        let env = ctx.env;
        let now = ctx.now;
        let workspace_name = ctx.workspace_name;
        let tool_name = ctx.tool_name;
        let cli_hook_event = ctx.cli_hook_event;
        let diff_preview = ctx.diff_preview;
        let matched_rule_action = outcome.matched_rule_action;
        let auto_safe_pass = outcome.auto_safe_pass;
        let cli_permission_preset = outcome.cli_permission_preset;
        let agy_approve_enabled = outcome.agy_approve_enabled;
        let is_nova_owned_cli = outcome.is_nova_owned_cli;
        let risk = outcome.risk;
        // 0. Interactive `ask_question` / `AskUserQuestion` interception:
        //    Always surface multi-choice / open questions directly inside NOVA (even in `follow_agy`
        //    or `turbo` permission modes, and crucially in headless `agy.exe` stream-json runs where
        //    no IDE dialog exists!). Users can answer, dictate, skip, or click "Reply in IDE".
        if matches!(tool_name.as_str(), "ask_question" | "AskUserQuestion") {
            if let Some(questions) = extract_question_items(&env.tool_args) {
                let question_id = uuid::Uuid::new_v4().to_string();
                let (q_tx, q_rx) = oneshot::channel::<HookRelayResponse>();
                let target_conv_id = {
                    let mut g = crate::lock_unpoisoned(&self.inner);
                    let resolved_cid = g
                        .sessions
                        .iter()
                        .find(|s| {
                            s.conversation_id == env.conversation_id
                                || s.cli_conversation_id.as_deref()
                                    == Some(env.conversation_id.as_str())
                        })
                        .map(|s| s.conversation_id.clone())
                        .unwrap_or_else(|| env.conversation_id.clone());

                    let is_headless_cli = g.warm_workers.contains_key(&resolved_cid)
                        || g.acp_workers.contains_key(&resolved_cid)
                        || g.bg_pids.contains_key(&resolved_cid)
                        || g.sessions
                            .iter()
                            .find(|s| s.conversation_id == resolved_cid)
                            .is_some_and(|s| s.bg_running);

                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == resolved_cid)
                    {
                        sess.status = "waiting_approval".into();
                        sess.phase = "waiting_approval".into();
                        if let Some(st) = sess.steps.first_mut() {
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

                    g.pending_questions.push(PendingQuestion {
                        id: question_id.clone(),
                        conversation_id: resolved_cid.clone(),
                        agent: env.agent.clone(),
                        workspace_path: env.workspace_path.clone(),
                        workspace_name: workspace_name.clone(),
                        git_branch: env.git_branch.clone(),
                        questions,
                        created_at: now.clone(),
                        expires_in_sec: 280,
                        is_headless_cli,
                    });
                    g.question_waiters.insert(question_id.clone(), q_tx);
                    resolved_cid
                };

                self.broadcast_snapshot(Some("approval_needed"));

                return match tokio::time::timeout(std::time::Duration::from_secs(280), q_rx).await {
                    Ok(Ok(reply)) => reply,
                    _ => {
                        {
                            let mut g = crate::lock_unpoisoned(&self.inner);
                            g.pending_questions.retain(|q| q.id != question_id);
                            g.question_waiters.remove(&question_id);
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == target_conv_id)
                            {
                                sess.status = "active".into();
                                sess.phase = "working".into();
                            }
                        }
                        self.broadcast_snapshot(None);
                        HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        }
                    }
                };
            }
        }

        // PreToolUse decision pipeline
        // Antigravity hook spec:
        //   - `"auto_approve"` approves the tool call without extra prompts
        //   - `"allow"` delegates cleanly to Antigravity's own policy (true passthrough)
        //   - `"ask"` forces an interactive prompt in Antigravity
        //   - `"deny"` blocks execution with `reason`
        //
        // 1. Custom Scoped Approval Rules always take top precedence
        if let Some(rule_act) = matched_rule_action {
            if rule_act == "allow" {
                self.broadcast_snapshot(None);
                return HookRelayResponse {
                    decision: Some("auto_approve".into()),
                    reason: Some("Matched NOVA approval rule".into()),
                    ..Default::default()
                };
            } else if rule_act == "deny" {
                self.broadcast_snapshot(Some("denied"));
                return HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some("Blocked by NOVA deny rule".into()),
                    ..Default::default()
                };
            }
        }

        // 2. Strictly separate Antigravity Desktop App vs Antigravity CLI (`agy.exe`) policies
        let is_file_edit_tool = matches!(
            tool_name.as_str(),
            "write_file"
                | "edit_file"
                | "replace_file_content"
                | "multi_replace_file_content"
                | "Write"
                | "Edit"
                | "MultiEdit"
        );
        let is_command_tool =
            env.command_line.is_some() || matches!(tool_name.as_str(), "run_command" | "Bash");

        let requires_interactive_card = if !cli_hook_event {
            // Antigravity Desktop App: respect Settings toggle AND the App's real permissionPreset
            // from `~/.gemini/config/config.json` (+ per-project override).
            if !agy_approve_enabled {
                self.broadcast_snapshot(None);
                return HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                };
            }
            let app_preset = read_antigravity_app_permission_preset(&env.workspace_path);
            match app_preset {
                "turbo" => {
                    // Antigravity Desktop App is in Turbo mode: never interrupt with approval popups.
                    self.broadcast_snapshot(None);
                    return HookRelayResponse {
                        decision: Some("allow".into()),
                        ..Default::default()
                    };
                }
                "request_review" => {
                    if auto_safe_pass && !is_command_tool && !is_file_edit_tool {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if is_command_tool || is_file_edit_tool || risk.score >= 40 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
                "default" => {
                    if auto_safe_pass {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if is_command_tool || risk.score >= 40 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
                // `"auto"` — ask in NOVA only on high-risk actions
                _ => {
                    if auto_safe_pass {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if risk.score >= 60 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
            }
        } else if !is_nova_owned_cli && !agy_approve_enabled {
            // Approval-in-Island disabled for external CLI `agy`: pass through cleanly.
            self.broadcast_snapshot(None);
            return HookRelayResponse {
                decision: Some("allow".into()),
                ..Default::default()
            };
        } else {
            // Applies to both NOVA-owned CLI processes and external Kitty `agy` CLI sessions
            // when `agy_approve_in_island` is enabled. (ACP sessions already returned `"allow"`
            // above so `session/request_permission` remains the single source of truth.)
            match cli_permission_preset.as_str() {
                "full_access" => {
                    self.broadcast_snapshot(None);
                    return HookRelayResponse {
                        decision: Some("auto_approve".into()),
                        ..Default::default()
                    };
                }
                "accept-edits" => {
                    let safe_read_or_edit = (!is_command_tool && risk.score <= 10)
                        || (is_file_edit_tool && risk.score < 60);
                    if safe_read_or_edit {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
                "default" => {
                    if (auto_safe_pass && !is_command_tool)
                        || (!is_command_tool && !is_file_edit_tool && risk.score < 25)
                    {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
                // `"auto"` / `"plan"` — match real AGY CLI `auto`: auto-allow verified safe reads,
                // normal workspace edits, and normal sandboxed commands (`score < 60`), surfacing
                // NOVA Island approval cards only for high/critical actions (`score >= 60`).
                _ => {
                    if risk.score < 60 {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
            }
        };

        if !requires_interactive_card {
            self.broadcast_snapshot(None);
            return HookRelayResponse {
                decision: Some("allow".into()),
                ..Default::default()
            };
        }

        let approval_id = uuid::Uuid::new_v4().to_string();
        let (tx, rx) = oneshot::channel::<HookRelayResponse>();

        let target_conv_id = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let resolved_cid = g
                .sessions
                .iter()
                .find(|s| {
                    s.conversation_id == env.conversation_id
                        || s.cli_conversation_id.as_deref() == Some(env.conversation_id.as_str())
                })
                .map(|s| s.conversation_id.clone())
                .unwrap_or_else(|| env.conversation_id.clone());

            let is_headless_cli = g.warm_workers.contains_key(&resolved_cid)
                || g.acp_workers.contains_key(&resolved_cid)
                || g.bg_pids.contains_key(&resolved_cid)
                || g.sessions
                    .iter()
                    .find(|s| s.conversation_id == resolved_cid)
                    .is_some_and(|s| s.bg_running);

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == resolved_cid)
            {
                sess.status = "waiting_approval".into();
                sess.phase = "waiting_approval".into();
                if let Some(st) = sess.steps.first_mut() {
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
                conversation_id: resolved_cid.clone(),
                agent: env.agent.clone(),
                workspace_path: env.workspace_path.clone(),
                workspace_name: workspace_name.clone(),
                git_branch: env.git_branch.clone(),
                tool_name: tool_name.clone(),
                command_line: env.command_line.clone(),
                target_file: env.target_file.clone(),
                tool_args: env.tool_args.clone(),
                risk,
                diff_preview,
                created_at: now,
                expires_in_sec: 108,
                is_headless_cli,
                supports_command_edit: true,
            });
            g.approval_waiters
                .insert(approval_id.clone(), ApprovalWaiter::Hook(tx));
            resolved_cid
        };

        self.broadcast_snapshot(Some("approval_needed"));

        match tokio::time::timeout(std::time::Duration::from_secs(108), rx).await {
            Ok(Ok(reply)) => reply,
            _ => {
                // Timed out or dropped -> clean up card and pass through to Antigravity policy
                {
                    let mut g = crate::lock_unpoisoned(&self.inner);
                    g.pending_approvals.retain(|p| p.id != approval_id);
                    g.approval_waiters.remove(&approval_id);
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == target_conv_id)
                    {
                        sess.status = "active".into();
                        sess.phase = "working".into();
                        for step in &mut sess.steps {
                            if step.status == "waiting" {
                                step.status = "running".into();
                            }
                        }
                        for fg in &mut sess.focus_groups {
                            for step in &mut fg.steps {
                                if step.status == "waiting" {
                                    step.status = "running".into();
                                }
                            }
                        }
                    }
                }
                self.broadcast_snapshot(None);
                HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                }
            }
        }
    }
}
