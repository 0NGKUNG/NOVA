use super::*;

impl AppCore {
    #[allow(clippy::too_many_arguments)]
    pub(super) async fn run_acp_notification_loop(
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
                        let mut g = crate::lock_unpoisoned(&self.inner);
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if !sess.stop_requested && sess.status == "active" {
                                let mut combined = sess.latest_thinking.take().unwrap_or_default();
                                combined.push_str(&text);
                                sess.latest_thinking = Some(truncate_chars(&combined, 12_000));
                                // Start a fresh interleaved FocusGroup when a new thought begins after tool steps
                                if sess
                                    .focus_groups
                                    .last()
                                    .is_some_and(|fg| !fg.steps.is_empty() && fg.ended_at.is_none())
                                {
                                    if let Some(prev) = sess.focus_groups.last_mut() {
                                        prev.ended_at = Some(now.clone());
                                    }
                                }
                                let grp = ensure_acp_focus_group(sess, &now);
                                let mut g_th = grp.thinking.take().unwrap_or_default();
                                if g_th.is_empty() {
                                    grp.started_at = now.clone();
                                }
                                g_th.push_str(&text);
                                grp.thinking = Some(truncate_chars(&g_th, 4_000));
                                grp.thinking_duration_ms =
                                    diff_timestamps_ms(&grp.started_at, &now);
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
                        let mut g = crate::lock_unpoisoned(&self.inner);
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
                        let mut g = crate::lock_unpoisoned(&self.inner);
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
                    let meta_command_line = meta_opt.as_ref().and_then(|m| m.command_line.clone());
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
                        let mut g = crate::lock_unpoisoned(&self.inner);
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            if let Some(f) = focus_override {
                                sess.current_focus = Some(f.clone());
                                sess.focus_groups.push(FocusGroup {
                                    id: uuid::Uuid::new_v4().to_string(),
                                    title: f,
                                    explicit_focus: true,
                                    pre_text: None,
                                    thinking: None,
                                    thinking_duration_ms: None,
                                    thinking_tokens: None,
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
                                let resolved_cmd = command_line
                                    .as_deref()
                                    .map(str::trim)
                                    .filter(|s| !s.is_empty())
                                    .map(|s| truncate_chars(s, 480))
                                    .or_else(|| meta_command_line.clone());
                                let detail = output
                                    .as_deref()
                                    .map(|o| truncate_chars(o, 1_800))
                                    .or_else(|| meta_detail.clone());
                                let is_cmd = command_line.is_some()
                                    || kind.as_deref() == Some("execute")
                                    || matches!(tool_name.as_str(), "run_command" | "Bash");
                                let completed_ts =
                                    matches!(norm_status, "done" | "error").then(|| now.clone());

                                // Freeze thinking duration on the active FocusGroup when the first tool starts
                                if let Some(last_fg) = sess.focus_groups.last_mut() {
                                    if last_fg.thinking.is_some()
                                        && last_fg.steps.is_empty()
                                        && last_fg.ended_at.is_none()
                                    {
                                        if let Some(ms) =
                                            diff_timestamps_ms(&last_fg.started_at, &now)
                                        {
                                            last_fg.thinking_duration_ms = Some(ms);
                                        }
                                    }
                                }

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
                                    if resolved_cmd.is_some() {
                                        st.command_line = resolved_cmd.clone();
                                    }
                                    if detail.is_some() {
                                        st.detail = detail.clone();
                                    }
                                    if completed_ts.is_some() {
                                        st.completed_at = completed_ts.clone();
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
                                        command_line: resolved_cmd.clone(),
                                        detail: detail.clone(),
                                        verb: meta_verb.clone(),
                                        file_path: meta_file_path.clone().or(target_file.clone()),
                                        line_range: meta_line_range.clone(),
                                        start_line: None,
                                        added_lines: primary_diff.as_ref().map(|d| d.0),
                                        removed_lines: primary_diff.as_ref().map(|d| d.1),
                                        unified_diff: primary_diff.as_ref().map(|d| d.2.clone()),
                                        exit_code: None,
                                        started_at: Some(now.clone()),
                                        completed_at: completed_ts.clone(),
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
                                            if resolved_cmd.is_some() {
                                                st.command_line = resolved_cmd.clone();
                                            }
                                            if detail.is_some() {
                                                st.detail = detail.clone();
                                            }
                                            if completed_ts.is_some() {
                                                st.completed_at = completed_ts.clone();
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
                                        command_line: resolved_cmd,
                                        detail,
                                        verb: meta_verb,
                                        file_path: meta_file_path.or(target_file),
                                        line_range: meta_line_range,
                                        start_line: None,
                                        added_lines: primary_diff.as_ref().map(|d| d.0),
                                        removed_lines: primary_diff.as_ref().map(|d| d.1),
                                        unified_diff: primary_diff.as_ref().map(|d| d.2.clone()),
                                        exit_code: None,
                                        started_at: Some(now.clone()),
                                        completed_at: completed_ts,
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
                    let mut g = crate::lock_unpoisoned(&self.inner);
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
                            let mut g = crate::lock_unpoisoned(&self.inner);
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
                            let mut g = crate::lock_unpoisoned(&self.inner);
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
                                let mut g = crate::lock_unpoisoned(&self.inner);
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
                        let mut g = crate::lock_unpoisoned(&self.inner);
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
            let g = crate::lock_unpoisoned(&self.inner);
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
            let g = crate::lock_unpoisoned(&self.inner);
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
            let mut g = crate::lock_unpoisoned(&self.inner);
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
}
