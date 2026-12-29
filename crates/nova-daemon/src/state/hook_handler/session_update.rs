use super::*;

impl AppCore {
    pub(super) fn apply_hook_session_update(&self, ctx: &mut HookContext) -> SessionUpdateOutcome {
        let env = &ctx.env;
        let now = &ctx.now;
        let workspace_name = &ctx.workspace_name;
        let tool_name = &ctx.tool_name;
        let formatted_step = ctx.formatted_step.take();
        let focus_override = ctx.focus_override.take();
        let steps_override = ctx.steps_override.take();
        let resolved_transcript = ctx.resolved_transcript.take();
        let cli_hook_event = ctx.cli_hook_event;
        let transcript_insights = ctx.transcript_insights.take();
        let cleaned_prompt = &ctx.cleaned_prompt;
        let cleaned_model = &ctx.cleaned_model;
        let diff_preview = &ctx.diff_preview;
        let is_pre_tool = ctx.is_pre_tool;
        let is_post_tool = ctx.is_post_tool;
        let is_pre_inv = ctx.is_pre_inv;
        let is_post_inv = ctx.is_post_inv;
        let is_stop = ctx.is_stop;
        let has_error = ctx.has_error;
        let dummy_risk = || crate::models::RiskAssessment {
            score: 0,
            level: "safe".into(),
            reasons: Vec::new(),
            tags: Vec::new(),
            suggested_rule_pattern: None,
        };
        let early_return = |reply: HookRelayResponse| SessionUpdateOutcome {
            early_reply: Some(reply),
            matched_rule_action: None,
            auto_safe_pass: false,
            cli_permission_preset: "auto".into(),
            agy_approve_enabled: false,
            is_nova_owned_cli: false,
            risk: dummy_risk(),
        };
        // Update session Workspace state + evaluate two-way control & permission gate
        let (
            immediate_hook_reply,
            matched_rule_action,
            auto_safe_pass,
            cli_permission_preset,
            agy_approve_enabled,
            is_nova_owned_cli,
            risk,
        ) = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let diff_key = env
                .tool_call_id
                .clone()
                .unwrap_or_else(|| format!("{}:{}", env.conversation_id, tool_name));
            if is_pre_tool {
                if let Some(ref dp) = diff_preview {
                    g.pending_tool_diffs.insert(diff_key.clone(), dp.clone());
                }
            }
            let effective_diff = if is_post_tool {
                g.pending_tool_diffs
                    .remove(&diff_key)
                    .or_else(|| diff_preview.clone())
            } else {
                diff_preview.clone()
            };

            let mut risk = assess_tool_risk(
                tool_name,
                env.command_line.as_deref(),
                env.target_file.as_deref(),
            );
            let is_bypass_sandbox = ["BypassSandbox", "bypassSandbox", "bypass_sandbox"]
                .iter()
                .any(|key| match env.tool_args.get(*key) {
                    Some(Value::Bool(true)) => true,
                    Some(Value::String(s)) => s.trim().eq_ignore_ascii_case("true"),
                    _ => false,
                });
            if is_bypass_sandbox {
                risk.score = risk.score.max(70);
                if matches!(risk.level.as_str(), "safe" | "low" | "medium") {
                    risk.level = "high".to_string();
                }
                risk.reasons
                    .push("Runs command outside sandbox (BypassSandbox: true)".to_string());
                if !risk.tags.iter().any(|t| t == "sandbox-bypass") {
                    risk.tags.push("sandbox-bypass".to_string());
                }
            }

            // Reconcile optimistic `pending-*` or linked CLI headless session with its real Antigravity UUID
            let session_pos = g
                .sessions
                .iter()
                .position(|s| {
                    s.conversation_id == env.conversation_id
                        || s.cli_conversation_id.as_deref() == Some(env.conversation_id.as_str())
                })
                .or_else(|| {
                    if !cli_hook_event {
                        return None;
                    }
                    g.sessions.iter().position(|s| {
                        s.conversation_id.starts_with("pending-")
                            && s.workspace_path
                                .trim_end_matches(['\\', '/'])
                                .eq_ignore_ascii_case(
                                    env.workspace_path.trim_end_matches(['\\', '/']),
                                )
                    })
                });

            let (idx, is_newly_discovered_session) = if let Some(pos) = session_pos {
                let old_id = g.sessions[pos].conversation_id.clone();
                if old_id.starts_with("pending-") && old_id != env.conversation_id {
                    g.sessions[pos].conversation_id = env.conversation_id.clone();
                    g.sessions[pos].cli_conversation_id = Some(env.conversation_id.clone());
                    if let Some(pid) = g.bg_pids.remove(&old_id) {
                        g.bg_pids.insert(env.conversation_id.clone(), pid);
                    }
                    if let Some(worker) = g.warm_workers.remove(&old_id) {
                        g.warm_workers.insert(env.conversation_id.clone(), worker);
                    }
                }
                (pos, false)
            } else {
                let cli_provider = cli_hook_event.then(|| hook_cli_provider(&env.agent));
                let cli_default_preset = cli_provider.map(|_| {
                    let configured = g.settings.agent_configs.get("agy").and_then(|cfg| {
                        cfg.default_permission
                            .as_deref()
                            .or(cfg.last_used_permission.as_deref())
                    });
                    crate::agents::agy::normalize_permission_preset(configured).to_string()
                });
                let saved_custom_title = g
                    .chat_metadata
                    .get(&env.conversation_id)
                    .and_then(|m| m.custom_title.clone());
                g.sessions.insert(
                    0,
                    AgentSession {
                        conversation_id: env.conversation_id.clone(),
                        agent: env.agent.clone(),
                        created_by_nova: false,
                        runtime_provider: cli_provider,
                        runtime_sandbox: None,
                        runtime_approval: None,
                        runtime_model: None,
                        runtime_effort: None,
                        runtime_permission_preset: cli_default_preset,
                        workspace_path: env.workspace_path.clone(),
                        workspace_name: workspace_name.clone(),
                        git_branch: env.git_branch.clone(),
                        model_name: cleaned_model.clone(),
                        custom_title: saved_custom_title,
                        last_user_input: cleaned_prompt.clone(),
                        status: "active".into(),
                        phase: "thinking".into(),
                        current_focus: None,
                        mid_process_note: None,
                        latest_thinking: None,
                        latest_output: None,
                        plan_steps: Vec::new(),
                        focus_groups: Vec::new(),
                        question_exchanges: Vec::new(),
                        artifacts: Vec::new(),
                        turns: Vec::new(),
                        transcript_path: resolved_transcript.clone(),
                        queued_messages: Vec::new(),
                        stop_requested: false,
                        bg_running: false,
                        cli_conversation_id: cli_hook_event.then(|| env.conversation_id.clone()),
                        last_error: None,
                        active_tool: None,
                        steps: Vec::new(),
                        diffs: Vec::new(),
                        subagents: Vec::new(),
                        process_chain: env.process_chain.clone(),
                        started_at: now.clone(),
                        updated_at: now.clone(),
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
                    },
                );
                (0, true)
            };

            let mut early_reply: Option<HookRelayResponse> = None;
            let sess_preset_opt: Option<String>;
            let sess_cid_snapshot = g.sessions[idx].conversation_id.clone();
            let sess_cli_cid_snapshot = g.sessions[idx].cli_conversation_id.clone();
            let is_warm_persistent = g.warm_workers.contains_key(&sess_cid_snapshot)
                || g.warm_workers.contains_key(&env.conversation_id)
                || sess_cli_cid_snapshot
                    .as_deref()
                    .is_some_and(|cid| g.warm_workers.contains_key(cid));
            let is_warm_turn_active = g
                .warm_workers
                .get(&sess_cid_snapshot)
                .or_else(|| g.warm_workers.get(&env.conversation_id))
                .or_else(|| {
                    sess_cli_cid_snapshot
                        .as_deref()
                        .and_then(|cid| g.warm_workers.get(cid))
                })
                .is_some_and(|w| w.turn_active);
            let acp_worker_ref = g
                .acp_workers
                .get(&sess_cid_snapshot)
                .or_else(|| g.acp_workers.get(&env.conversation_id))
                .or_else(|| {
                    sess_cli_cid_snapshot
                        .as_deref()
                        .and_then(|cid| g.acp_workers.get(cid))
                });
            let is_acp_idle =
                acp_worker_ref.is_some_and(|w| !w.turn_active) && !g.sessions[idx].bg_running;

            {
                let sess = &mut g.sessions[idx];
                if cli_hook_event {
                    if sess.runtime_provider.is_none() {
                        sess.runtime_provider = Some(hook_cli_provider(&env.agent));
                    }
                    if sess.cli_conversation_id.is_none() {
                        sess.cli_conversation_id = Some(env.conversation_id.clone());
                    }
                } else if resolved_transcript
                    .as_deref()
                    .is_some_and(is_antigravity_app_transcript)
                {
                    // A same-workspace app hook can arrive while a CLI run is pending.
                    // Never let that app conversation inherit the CLI identity.
                    sess.cli_conversation_id = None;
                }
                let was_finished_turn =
                    matches!(sess.status.as_str(), "completed" | "error" | "idle");
                sess.updated_at = now.clone();
                if env.git_branch.is_some() {
                    sess.git_branch = env.git_branch.clone();
                }
                if let Some(m) = &cleaned_model {
                    sess.model_name = Some(m.clone());
                }
                // Reset prior-turn telemetry when starting a new turn on a completed session
                // (even if the user repeated the exact same prompt such as "continue").
                let new_prompt_arrived = cleaned_prompt
                    .as_ref()
                    .is_some_and(|p| sess.last_user_input.as_deref() != Some(p.as_str()));
                if new_prompt_arrived
                    || (was_finished_turn && is_pre_inv && sess.queued_messages.is_empty())
                {
                    snapshot_logs_into_latest_turn(sess);
                    if let Some(p) = &cleaned_prompt {
                        sess.last_user_input = Some(p.clone());
                    }
                    sess.latest_output = None;
                    sess.last_error = None;
                    sess.mid_process_note = None;
                    sess.current_focus = None;
                    sess.plan_steps.clear();
                    sess.focus_groups.clear();
                    sess.question_exchanges.clear();
                    sess.artifacts.clear();
                    sess.steps.clear();
                    sess.diffs.clear();
                }
                if resolved_transcript.is_some() {
                    sess.transcript_path = resolved_transcript.clone();
                }
                if let Some(ins) = transcript_insights {
                    // Only backfill focus_groups/diffs from transcript when attaching mid-turn to a
                    // newly discovered session or finalizing on `Stop`; during live PreToolUse/PostToolUse,
                    // hooks track running/waiting/done steps directly without premature transcript racing.
                    let allow_backfill = is_stop || is_newly_discovered_session;
                    let _ = apply_insights_to_session(sess, ins, allow_backfill);
                }
                if let Some(f) = focus_override {
                    sess.current_focus = Some(f.clone());
                    if is_pre_tool {
                        let promoted = if let Some(last_grp) = sess.focus_groups.last_mut() {
                            if last_grp.title.trim().eq_ignore_ascii_case(f.trim())
                                || (!last_grp.explicit_focus && last_grp.ended_at.is_none())
                            {
                                last_grp.title = f.clone();
                                last_grp.explicit_focus = true;
                                last_grp.ended_at = None;
                                true
                            } else if last_grp.steps.is_empty() {
                                last_grp.title = f.clone();
                                last_grp.explicit_focus = true;
                                last_grp.started_at = now.clone();
                                last_grp.ended_at = None;
                                true
                            } else {
                                if last_grp.ended_at.is_none() {
                                    last_grp.ended_at = Some(now.clone());
                                }
                                false
                            }
                        } else {
                            false
                        };
                        if !promoted {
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
                            if sess.focus_groups.len() > 120 {
                                sess.focus_groups.remove(0);
                            }
                        }
                    }
                }
                if let Some(ps) = steps_override {
                    sess.plan_steps = ps;
                }
                if (is_pre_tool || is_post_tool) && !has_error {
                    if let Some(art) = extract_artifact_metadata(
                        tool_name,
                        &env.tool_args,
                        env.target_file.as_deref(),
                        now,
                    ) {
                        upsert_session_artifact(&mut sess.artifacts, art);
                    }
                }
                if !env.process_chain.is_empty() {
                    sess.process_chain = env.process_chain.clone();
                }
                if let Some(role) = &env.subagent_role {
                    if !sess.subagents.iter().any(|sa| sa.role == *role) {
                        sess.subagents.push(SubagentNode {
                            id: uuid::Uuid::new_v4().to_string(),
                            role: role.clone(),
                            status: "running".into(),
                            started_at: now.clone(),
                        });
                    }
                }

                // 1. Honor Stop Request from NOVA Island (keep stop_requested set across unwind hooks until Stop arrives)
                if sess.stop_requested {
                    if is_pre_tool {
                        sess.status = "completed".into();
                        sess.phase = "done".into();
                        sess.bg_running = false;
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                        early_reply = Some(HookRelayResponse {
                            decision: Some("deny".into()),
                            reason: Some("Session stopped by user from NOVA Island.".into()),
                            ..Default::default()
                        });
                    } else if is_pre_inv || is_post_inv {
                        sess.status = "completed".into();
                        sess.phase = "done".into();
                        sess.bg_running = false;
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                        early_reply = Some(HookRelayResponse {
                            termination_behavior: Some("terminate".into()),
                            inject_error_message: Some(
                                "User stopped this run from NOVA Island.".into(),
                            ),
                            ..Default::default()
                        });
                    } else if is_post_tool {
                        sess.status = "completed".into();
                        sess.phase = "done".into();
                        sess.bg_running = false;
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                        early_reply = Some(HookRelayResponse::default());
                    } else if is_stop {
                        sess.stop_requested = false;
                        sess.status = "completed".into();
                        sess.phase = "done".into();
                        sess.bg_running = false;
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                        early_reply = Some(HookRelayResponse::default());
                    } else {
                        sess.status = "completed".into();
                        sess.phase = "done".into();
                        sess.bg_running = false;
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                        early_reply = Some(HookRelayResponse::default());
                    }
                }

                // 2. Inject Mid-Run Queued Steering Messages via PreInvocation / PostInvocation / Stop
                if early_reply.is_none() && !sess.queued_messages.is_empty() {
                    if is_pre_inv || is_post_inv {
                        let joined = std::mem::take(&mut sess.queued_messages).join("\n\n");
                        sess.last_user_input = Some(truncate_chars(&joined, 16_000));
                        sess.status = "active".into();
                        sess.phase = "thinking".into();
                        early_reply = Some(HookRelayResponse {
                            inject_user_message: Some(joined),
                            termination_behavior: Some("force_continue".into()),
                            ..Default::default()
                        });
                    } else if is_stop {
                        let joined = std::mem::take(&mut sess.queued_messages).join("\n\n");
                        sess.last_user_input = Some(truncate_chars(&joined, 16_000));
                        sess.status = "active".into();
                        sess.phase = "thinking".into();
                        early_reply = Some(HookRelayResponse {
                            decision: Some("continue".into()),
                            reason: Some(joined),
                            ..Default::default()
                        });
                    }
                }

                if early_reply.is_none() {
                    if is_acp_idle {
                        // Never let late/stray CLI hooks revive an already-completed or cancelled ACP session.
                        if sess.status == "active" || sess.status == "waiting_approval" {
                            sess.status = "completed".into();
                            sess.phase = "done".into();
                        }
                        sess.active_tool = None;
                        sess.mid_process_note = None;
                    } else if is_stop {
                        let is_err_stop = has_error
                            || env
                                .termination_reason
                                .as_deref()
                                .is_some_and(|r| r.eq_ignore_ascii_case("ERROR"));
                        if is_warm_persistent && is_warm_turn_active {
                            sess.status = "active".into();
                            sess.phase = if is_err_stop { "error" } else { "working" }.into();
                            sess.active_tool = None;
                            sess.mid_process_note = Some(if is_err_stop {
                                "Finalizing error details…".into()
                            } else {
                                "Finalizing response…".into()
                            });
                            sess.bg_running = true;
                        } else {
                            sess.status = if is_err_stop {
                                "error".into()
                            } else {
                                "completed".into()
                            };
                            sess.phase = if is_err_stop {
                                "error".into()
                            } else {
                                "done".into()
                            };
                            sess.active_tool = None;
                            sess.mid_process_note = None;
                            sess.bg_running = false;
                        }
                        for st in &mut sess.steps {
                            if st.status == "running" {
                                st.status = "done".into();
                            }
                        }
                        for fg in &mut sess.focus_groups {
                            if fg.ended_at.is_none() {
                                fg.ended_at = Some(now.clone());
                            }
                            for st in &mut fg.steps {
                                if st.status == "running" {
                                    st.status = "done".into();
                                }
                            }
                        }
                        for sa in &mut sess.subagents {
                            sa.status = "completed".into();
                        }
                    } else if is_pre_inv || is_post_inv {
                        sess.status = "active".into();
                        sess.phase = "thinking".into();
                        sess.active_tool = None;
                    } else if is_pre_tool {
                        sess.status = "active".into();
                        sess.phase = "working".into();
                        if let Some(ref meta) = formatted_step {
                            sess.active_tool = Some(format!("{} {}", meta.verb, meta.summary));
                        }
                    } else if is_post_tool {
                        sess.status = "active".into();
                        sess.phase = "thinking".into();
                        sess.active_tool = None;
                    } else {
                        sess.status = "active".into();
                    }
                }

                if env.command_line.is_some() && is_pre_tool {
                    sess.commands_count += 1;
                }

                // Deduplicated in-place IDE action step tracking
                if let Some(meta) = formatted_step {
                    let step_added = effective_diff.as_ref().map(|d| d.added_lines);
                    let step_removed = effective_diff.as_ref().map(|d| d.removed_lines);
                    let step_start_line = effective_diff
                        .as_ref()
                        .and_then(|d| d.start_line)
                        .or(meta.start_line);
                    let step_unified_diff = effective_diff.as_ref().map(|d| d.unified_diff.clone());

                    if is_pre_tool {
                        let already_tracked = env.tool_call_id.as_ref().is_some_and(|cid| {
                            sess.steps.iter().any(|st| st.call_id.as_ref() == Some(cid))
                        });
                        if !already_tracked {
                            let new_step = SessionStep {
                                id: uuid::Uuid::new_v4().to_string(),
                                call_id: env.tool_call_id.clone(),
                                step_idx: env.step_idx,
                                event: env.event.clone(),
                                tool_name: env.tool_name.clone(),
                                summary: meta.summary.clone(),
                                command_line: meta.command_line.clone(),
                                detail: meta.detail.clone(),
                                verb: meta.verb.clone(),
                                file_path: meta.file_path.clone(),
                                line_range: meta.line_range.clone(),
                                start_line: step_start_line,
                                added_lines: step_added,
                                removed_lines: step_removed,
                                unified_diff: step_unified_diff.clone(),
                                exit_code: None,
                                started_at: Some(now.clone()),
                                completed_at: None,
                                status: "running".into(),
                                timestamp: now.clone(),
                            };
                            sess.steps.insert(0, new_step.clone());
                            sess.steps.truncate(250);

                            let already_in_groups = env.tool_call_id.as_ref().is_some_and(|cid| {
                                sess.focus_groups.iter().any(|g| {
                                    g.steps.iter().any(|st| st.call_id.as_ref() == Some(cid))
                                })
                            });

                            if !already_in_groups {
                                // Upgrade a matching unclaimed `Transcript` placeholder step in-place if present
                                let mut claimed_transcript_step = false;
                                for grp in sess.focus_groups.iter_mut().rev() {
                                    if let Some(slot) = grp.steps.iter_mut().find(|st| {
                                        st.call_id.is_none()
                                            && st.event == "Transcript"
                                            && step_matches_meta(st, tool_name, &meta)
                                    }) {
                                        let saved_diff = slot.unified_diff.take();
                                        *slot = new_step.clone();
                                        if slot.unified_diff.is_none() {
                                            slot.unified_diff = saved_diff;
                                        }
                                        grp.ended_at = None;
                                        if !grp.explicit_focus {
                                            grp.title = auto_summarize_group_steps(&grp.steps);
                                        }
                                        claimed_transcript_step = true;
                                        break;
                                    }
                                }

                                if !claimed_transcript_step {
                                    // Append to active 2-layer FocusGroup (or create auto-summarized group)
                                    let need_group = sess
                                        .focus_groups
                                        .last()
                                        .is_none_or(|g| g.ended_at.is_some());
                                    if need_group {
                                        let fallback_title = sess
                                            .current_focus
                                            .clone()
                                            .unwrap_or_else(|| "Working…".to_string());
                                        let is_exp = sess.current_focus.is_some();
                                        sess.focus_groups.push(FocusGroup {
                                            id: uuid::Uuid::new_v4().to_string(),
                                            title: fallback_title,
                                            explicit_focus: is_exp,
                                            pre_text: None,
                                            thinking: None,
                                            thinking_duration_ms: None,
                                            thinking_tokens: None,
                                            started_at: now.clone(),
                                            ended_at: None,
                                            steps: Vec::new(),
                                        });
                                    }
                                    if let Some(grp) = sess.focus_groups.last_mut() {
                                        grp.steps.push(new_step);
                                        if grp.steps.len() > 500 {
                                            grp.steps.remove(0);
                                        }
                                        if !grp.explicit_focus {
                                            grp.title = auto_summarize_group_steps(&grp.steps);
                                        }
                                    }
                                }
                            }
                        }
                    } else if is_post_tool {
                        let existing_pos = if let Some(ref cid) = env.tool_call_id {
                            sess.steps
                                .iter()
                                .position(|st| st.call_id.as_ref() == Some(cid))
                        } else {
                            None
                        }
                        .or_else(|| {
                            sess.steps.iter().position(|st| {
                                matches!(st.status.as_str(), "running" | "waiting")
                                    && st.tool_name.as_deref() == Some(tool_name.as_str())
                            })
                        });

                        let final_status = if has_error { "error" } else { "done" };
                        let final_detail = if has_error {
                            env.error
                                .as_deref()
                                .map(|e| truncate_chars(e, 110))
                                .or(meta.detail.clone())
                        } else {
                            meta.detail.clone()
                        };

                        if let Some(pos) = existing_pos {
                            sess.steps[pos].status = final_status.into();
                            sess.steps[pos].completed_at = Some(now.clone());
                            if meta.command_line.is_some() && sess.steps[pos].command_line.is_none()
                            {
                                sess.steps[pos].command_line = meta.command_line.clone();
                            }
                            if final_detail.is_some() {
                                sess.steps[pos].detail = final_detail.clone();
                            }
                            if step_added.is_some() {
                                sess.steps[pos].added_lines = step_added;
                                sess.steps[pos].removed_lines = step_removed;
                            }
                            if step_start_line.is_some() {
                                sess.steps[pos].start_line = step_start_line;
                            }
                            if step_unified_diff.is_some() {
                                sess.steps[pos].unified_diff = step_unified_diff.clone();
                            }
                            sess.steps[pos].timestamp = now.clone();
                        } else {
                            sess.steps.insert(
                                0,
                                SessionStep {
                                    id: uuid::Uuid::new_v4().to_string(),
                                    call_id: env.tool_call_id.clone(),
                                    step_idx: env.step_idx,
                                    event: env.event.clone(),
                                    tool_name: env.tool_name.clone(),
                                    summary: meta.summary.clone(),
                                    command_line: meta.command_line.clone(),
                                    detail: final_detail.clone(),
                                    verb: meta.verb.clone(),
                                    file_path: meta.file_path.clone(),
                                    line_range: meta.line_range.clone(),
                                    start_line: step_start_line,
                                    added_lines: step_added,
                                    removed_lines: step_removed,
                                    unified_diff: step_unified_diff.clone(),
                                    exit_code: None,
                                    started_at: Some(now.clone()),
                                    completed_at: Some(now.clone()),
                                    status: final_status.into(),
                                    timestamp: now.clone(),
                                },
                            );
                            sess.steps.truncate(250);
                        }

                        // Update matching step in `focus_groups` in-place
                        let mut updated_in_group = false;
                        for grp in sess.focus_groups.iter_mut().rev() {
                            let gpos = if let Some(ref cid) = env.tool_call_id {
                                grp.steps
                                    .iter()
                                    .position(|st| st.call_id.as_ref() == Some(cid))
                            } else {
                                None
                            }
                            .or_else(|| {
                                grp.steps.iter().rposition(|st| {
                                    matches!(st.status.as_str(), "running" | "waiting")
                                        && st.tool_name.as_deref() == Some(tool_name.as_str())
                                })
                            })
                            .or_else(|| {
                                grp.steps.iter().position(|st| {
                                    st.call_id.is_none()
                                        && st.event == "Transcript"
                                        && step_matches_meta(st, tool_name, &meta)
                                })
                            });

                            if let Some(gp) = gpos {
                                if grp.steps[gp].call_id.is_none() {
                                    grp.steps[gp].call_id = env.tool_call_id.clone();
                                }
                                grp.steps[gp].event = env.event.clone();
                                grp.steps[gp].status = final_status.into();
                                grp.steps[gp].completed_at = Some(now.clone());
                                if meta.command_line.is_some()
                                    && grp.steps[gp].command_line.is_none()
                                {
                                    grp.steps[gp].command_line = meta.command_line.clone();
                                }
                                if final_detail.is_some() {
                                    grp.steps[gp].detail = final_detail.clone();
                                }
                                if meta.file_path.is_some() && grp.steps[gp].file_path.is_none() {
                                    grp.steps[gp].file_path = meta.file_path.clone();
                                }
                                if step_added.is_some() {
                                    grp.steps[gp].added_lines = step_added;
                                    grp.steps[gp].removed_lines = step_removed;
                                }
                                if step_start_line.is_some() {
                                    grp.steps[gp].start_line = step_start_line;
                                }
                                if step_unified_diff.is_some() {
                                    grp.steps[gp].unified_diff = step_unified_diff.clone();
                                }
                                grp.steps[gp].timestamp = now.clone();
                                updated_in_group = true;
                                break;
                            }
                        }

                        if !updated_in_group {
                            if sess
                                .focus_groups
                                .last()
                                .is_none_or(|g| g.ended_at.is_some())
                            {
                                let fallback_title = sess
                                    .current_focus
                                    .clone()
                                    .unwrap_or_else(|| "Working…".to_string());
                                let is_exp = sess.current_focus.is_some();
                                sess.focus_groups.push(FocusGroup {
                                    id: uuid::Uuid::new_v4().to_string(),
                                    title: fallback_title,
                                    explicit_focus: is_exp,
                                    pre_text: None,
                                    thinking: None,
                                    thinking_duration_ms: None,
                                    thinking_tokens: None,
                                    started_at: now.clone(),
                                    ended_at: None,
                                    steps: Vec::new(),
                                });
                            }
                            if let Some(grp) = sess.focus_groups.last_mut() {
                                grp.steps.push(SessionStep {
                                    id: uuid::Uuid::new_v4().to_string(),
                                    call_id: env.tool_call_id.clone(),
                                    step_idx: env.step_idx,
                                    event: env.event.clone(),
                                    tool_name: env.tool_name.clone(),
                                    summary: meta.summary,
                                    command_line: meta.command_line,
                                    detail: final_detail,
                                    verb: meta.verb,
                                    file_path: meta.file_path,
                                    line_range: meta.line_range,
                                    start_line: step_start_line,
                                    added_lines: step_added,
                                    removed_lines: step_removed,
                                    unified_diff: step_unified_diff,
                                    exit_code: None,
                                    started_at: Some(now.clone()),
                                    completed_at: Some(now.clone()),
                                    status: final_status.into(),
                                    timestamp: now.clone(),
                                });
                                if !grp.explicit_focus {
                                    grp.title = auto_summarize_group_steps(&grp.steps);
                                }
                            }
                        }
                    }
                }

                dedup_and_merge_focus_groups(&mut sess.focus_groups);

                if let Some(dp) = &effective_diff {
                    if is_post_tool && !has_error {
                        let norm_dp_path = normalize_path_key(&dp.file_path);
                        let trimmed_diff = dp.unified_diff.trim();
                        let dup_diff = sess.diffs.iter_mut().find(|existing| {
                            !existing.reverted
                                && normalize_path_key(&existing.file_path) == norm_dp_path
                                && existing.unified_diff.trim() == trimmed_diff
                        });
                        if let Some(existing) = dup_diff {
                            existing.timestamp = dp.timestamp.clone();
                            if dp.undo_target.is_some() {
                                existing.undo_target = dp.undo_target.clone();
                                existing.undo_replacement = dp.undo_replacement.clone();
                            }
                        } else {
                            sess.files_touched_count += 1;
                            sess.diffs.insert(0, dp.clone());
                            sess.diffs.truncate(60);
                        }
                    }
                }

                sess_preset_opt = sess.runtime_permission_preset.clone();
            }

            if is_stop && early_reply.is_none() && !is_warm_persistent {
                g.bg_pids.remove(&env.conversation_id);
            }

            // Evaluate custom Approval Rules
            let candidate_str = env
                .command_line
                .as_deref()
                .or(env.target_file.as_deref())
                .unwrap_or(tool_name);

            let matched_rule_action = g
                .approval_rules
                .iter()
                .find(|rule| {
                    let tool_ok = rule.tool_matcher == "*" || rule.tool_matcher == *tool_name;
                    let scope_ok = match rule.scope.as_str() {
                        "session" => rule.scope_target.as_deref() == Some(&env.conversation_id),
                        "workspace" => rule.scope_target.as_deref() == Some(&env.workspace_path),
                        _ => true,
                    };
                    let pat_ok = candidate_str
                        .to_ascii_lowercase()
                        .contains(&rule.pattern.to_ascii_lowercase());
                    tool_ok && scope_ok && pat_ok
                })
                .map(|r| r.action.clone());

            let auto_safe_pass = g.settings.auto_approve_safe_reads && risk.level == "safe";
            let agy_cfg_default = g.settings.agent_configs.get("agy").and_then(|cfg| {
                cfg.default_permission
                    .as_deref()
                    .or(cfg.last_used_permission.as_deref())
            });
            let cli_preset = crate::agents::agy::normalize_permission_preset(
                sess_preset_opt.as_deref().or(agy_cfg_default),
            )
            .to_string();
            let is_nova_owned_cli = g.warm_workers.contains_key(&env.conversation_id)
                || g.acp_workers.contains_key(&env.conversation_id)
                || g.bg_pids.contains_key(&env.conversation_id)
                || g.sessions.iter().any(|s| {
                    (s.conversation_id == env.conversation_id
                        || s.cli_conversation_id.as_deref() == Some(env.conversation_id.as_str()))
                        && (s.bg_running
                            || g.warm_workers.contains_key(&s.conversation_id)
                            || g.acp_workers.contains_key(&s.conversation_id)
                            || g.bg_pids.contains_key(&s.conversation_id))
                });
            (
                early_reply,
                matched_rule_action,
                auto_safe_pass,
                cli_preset,
                g.settings.agy_approve_in_island,
                is_nova_owned_cli,
                risk,
            )
        };

        if let Some(reply) = immediate_hook_reply {
            self.persist();
            self.broadcast_snapshot(Some("step"));
            return early_return(reply);
        }

        if is_stop {
            let (has_warm_worker, app_completion_sound_enabled) = {
                let g = crate::lock_unpoisoned(&self.inner);
                let warm = g.warm_workers.contains_key(&env.conversation_id)
                    || g.sessions.iter().any(|s| {
                        (s.conversation_id == env.conversation_id
                            || s.cli_conversation_id.as_deref()
                                == Some(env.conversation_id.as_str()))
                            && (g.warm_workers.contains_key(&s.conversation_id)
                                || s.cli_conversation_id
                                    .as_deref()
                                    .is_some_and(|c| g.warm_workers.contains_key(c)))
                    });
                (warm, g.settings.app_completion_sound_enabled)
            };
            if !has_warm_worker {
                if let Some(tp) = resolved_transcript {
                    let stop_core = self.clone();
                    let stop_cid = env.conversation_id.clone();
                    tokio::spawn(async move {
                        tokio::time::sleep(std::time::Duration::from_millis(220)).await;
                        if let Ok(Some(ins)) =
                            tokio::task::spawn_blocking(move || read_transcript_insights(&tp)).await
                        {
                            let mut changed = false;
                            {
                                let mut g = crate::lock_unpoisoned(&stop_core.inner);
                                if let Some(sess) = g.sessions.iter_mut().find(|s| {
                                    s.conversation_id == stop_cid
                                        || s.cli_conversation_id.as_deref()
                                            == Some(stop_cid.as_str())
                                }) {
                                    changed = apply_insights_to_session(sess, ins, true);
                                }
                            }
                            if changed {
                                stop_core.broadcast_snapshot(None);
                            }
                        }
                    });
                }
                self.persist();
                self.broadcast_snapshot(hook_completion_sound(
                    cli_hook_event,
                    app_completion_sound_enabled,
                ));
            } else {
                self.persist();
                self.broadcast_snapshot(None);
            }
            return early_return(HookRelayResponse::default());
        }

        if !is_pre_tool {
            self.broadcast_snapshot(None);
            return early_return(HookRelayResponse::default());
        }

        SessionUpdateOutcome {
            early_reply: None,
            matched_rule_action,
            auto_safe_pass,
            cli_permission_preset,
            agy_approve_enabled,
            is_nova_owned_cli,
            risk,
        }
    }
}
