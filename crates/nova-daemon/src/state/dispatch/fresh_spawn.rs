use super::*;

pub(super) struct FreshSpawnCtx<'a> {
    pub params: &'a DispatchPromptParams<'a>,
    pub adapter: &'static dyn crate::agents::AgentAdapter,
    pub runtime_provider: AgentProvider,
    pub agent_cli: &'a PathBuf,
    pub dir_buf: &'a PathBuf,
    pub ws_name: &'a str,
    pub clean_ws: &'a str,
    pub effective_preset: &'a str,
    pub runtime_sandbox: &'a Option<String>,
    pub runtime_approval: &'a Option<String>,
    pub req_model: &'a Option<String>,
    pub req_effort: &'a Option<String>,
    pub req_service_tier: &'a Option<String>,
    pub requested_display_model: &'a Option<String>,
    pub resume_cli_cid: &'a Option<String>,
    pub saved_paths: &'a [PathBuf],
    pub prompt_for_cli: &'a str,
    pub summary_prompt: &'a str,
    pub ndjson_line: &'a str,
    pub now: &'a str,
    pub use_persistent_stream: bool,
    pub should_fork_session: bool,
    pub resolved_sandbox_enabled: bool,
    pub resolved_extra_dirs: &'a [String],
    pub resolved_custom_agent: &'a Option<String>,
    pub resolved_orch_planner: &'a Option<String>,
    pub resolved_orch_executor: &'a Option<String>,
    pub saved_orch_executor: &'a Option<String>,
    pub worktree_info: &'a Option<crate::models::SessionWorktreeInfo>,
    pub pre_turn_checkpoint: Option<crate::models::TurnCheckpoint>,
}

impl AppCore {
    pub(super) fn spawn_fresh_cli_turn(&self, ctx: FreshSpawnCtx<'_>) -> Result<Value, String> {
        let FreshSpawnCtx {
            params,
            adapter,
            runtime_provider,
            agent_cli,
            dir_buf,
            ws_name,
            clean_ws,
            effective_preset,
            runtime_sandbox,
            runtime_approval,
            req_model,
            req_effort,
            req_service_tier,
            requested_display_model,
            resume_cli_cid,
            saved_paths,
            prompt_for_cli,
            summary_prompt,
            ndjson_line,
            now,
            use_persistent_stream,
            should_fork_session,
            resolved_sandbox_enabled,
            resolved_extra_dirs,
            resolved_custom_agent,
            resolved_orch_planner,
            resolved_orch_executor,
            saved_orch_executor,
            worktree_info,
            pre_turn_checkpoint,
        } = ctx;
        let agent_cli = agent_cli.clone();
        let dir_buf = dir_buf.clone();
        let ws_name = ws_name.to_string();
        let clean_ws = clean_ws.to_string();
        let effective_preset = effective_preset.to_string();
        let runtime_sandbox = runtime_sandbox.clone();
        let runtime_approval = runtime_approval.clone();
        let req_model = req_model.clone();
        let req_effort = req_effort.clone();
        let req_service_tier = req_service_tier.clone();
        let requested_display_model = requested_display_model.clone();
        let resume_cli_cid = resume_cli_cid.clone();
        let saved_paths = saved_paths.to_vec();
        let prompt_for_cli = prompt_for_cli.to_string();
        let summary_prompt = summary_prompt.to_string();
        let now = now.to_string();
        let resolved_extra_dirs = resolved_extra_dirs.to_vec();
        let resolved_custom_agent = resolved_custom_agent.clone();
        let resolved_orch_planner = resolved_orch_planner.clone();
        let resolved_orch_executor = resolved_orch_executor.clone();
        let saved_orch_executor = saved_orch_executor.clone();
        let worktree_info = worktree_info.clone();
        let evicted_pids: Vec<u32> = if use_persistent_stream {
            let mut g = crate::lock_unpoisoned(&self.inner);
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
            orchestrator_planner: resolved_orch_planner.as_deref(),
            orchestrator_executor: resolved_orch_executor
                .as_deref()
                .or(saved_orch_executor.as_deref()),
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
            let mut g = crate::lock_unpoisoned(&self.inner);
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
                        created_by_nova: true,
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
                    let mut buf = crate::lock_unpoisoned(&stderr_buf_clone);
                    if buf.len() < 64 {
                        buf.push(trimmed);
                    }
                }
            }
        });

        // Stream provider-neutral `AgentStreamEvent`s from the adapter
        let reaper_core = self.clone();
        tokio::task::spawn_blocking(move || {
            let adapter = adapter_for(runtime_provider);
            let caps = adapter.capabilities();
            let hooks_active = compute_hooks_active_for_provider(
                runtime_provider,
                reaper_core.cached_agy_hooks(false).nova_enabled,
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                                let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                                let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                                let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_stream_tool_start(
                                    sess,
                                    ToolStartEvent {
                                        call_id,
                                        tool_name,
                                        summary,
                                        detail,
                                        verb,
                                        file_path,
                                    },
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == active_cid)
                            {
                                apply_stream_tool_complete(
                                    sess,
                                    ToolCompleteEvent {
                                        call_id,
                                        tool_name,
                                        summary,
                                        detail,
                                        status,
                                        file_path,
                                    },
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                            let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                                let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
                                                let mut g = crate::lock_unpoisoned(&bf_core.inner);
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
                let buf = crate::lock_unpoisoned(&stderr_lines);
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
                let mut g = crate::lock_unpoisoned(&reaper_core.inner);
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
}
