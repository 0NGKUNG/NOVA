use super::*;
use crate::agents::AgentProviderExt;

impl AppCore {
    /// Dispatches a prompt turn using real native ACP (`agy.exe acp --stdio`).
    pub fn dispatch_acp_prompt(&self, req: AcpTurnDispatch) -> Result<Value, String> {
        let clean_ws = req.workspace_path.to_string_lossy().to_string();
        let now = chrono::Utc::now().to_rfc3339();
        let (_, bypass_permissions) = agy::resolve_cli_flags_for_preset(&req.permission_preset);
        let requested_display_model = req.model.as_deref().and_then(humanize_model_name);

        // Remember last-used provider & per-agent choices
        {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let provider_key = req.provider.id().to_string();
            g.settings.last_used_agent_provider = Some(provider_key.clone());
            let cfg = g.settings.agent_configs.entry(provider_key).or_default();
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
            crate::state::rewind::capture_turn_checkpoint(&req.workspace_path)
        } else {
            None
        };

        // Check if target session is already actively running a turn -> queue cleanly for automatic follow-up
        let mut stale_pids_to_kill: Vec<u32> = Vec::new();
        let (canonical_cid, resume_cli_cid, reusable_worker, ide_handoff_context) = {
            let mut g = crate::lock_unpoisoned(&self.inner);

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
                        created_by_nova: true,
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

    pub(super) async fn execute_acp_turn_task(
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
                    let mut g = crate::lock_unpoisoned(&self.inner);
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
                            let mut g = crate::lock_unpoisoned(&self.inner);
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
                    let mut g = crate::lock_unpoisoned(&self.inner);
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
                let mut g = crate::lock_unpoisoned(&self.inner);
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
                    let mut g = crate::lock_unpoisoned(&self.inner);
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
                    let mut g = crate::lock_unpoisoned(&self.inner);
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
            let mut g = crate::lock_unpoisoned(&self.inner);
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
            let mut g = crate::lock_unpoisoned(&self.inner);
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
}
