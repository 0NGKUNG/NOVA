use super::*;

pub(super) struct WarmReuseCtx<'a> {
    pub conversation_id: Option<&'a str>,
    pub adapter: &'static dyn crate::agents::AgentAdapter,
    pub runtime_provider: AgentProvider,
    pub clean_ws: &'a str,
    pub effective_preset: &'a str,
    pub runtime_sandbox: &'a Option<String>,
    pub runtime_approval: &'a Option<String>,
    pub req_model: &'a Option<String>,
    pub req_effort: &'a Option<String>,
    pub requested_display_model: &'a Option<String>,
    pub resume_cli_cid: &'a Option<String>,
    pub summary_prompt: &'a str,
    pub ndjson_line: &'a str,
    pub now: &'a str,
    pub use_persistent_stream: bool,
    pub pre_turn_checkpoint: Option<crate::models::TurnCheckpoint>,
}

impl AppCore {
    pub(super) fn try_dispatch_warm_worker(
        &self,
        ctx: WarmReuseCtx<'_>,
    ) -> Option<Result<Value, String>> {
        let WarmReuseCtx {
            conversation_id: _,
            adapter,
            runtime_provider,
            clean_ws,
            effective_preset,
            runtime_sandbox,
            runtime_approval,
            req_model,
            req_effort,
            requested_display_model,
            resume_cli_cid,
            summary_prompt,
            ndjson_line,
            now,
            use_persistent_stream,
            pre_turn_checkpoint,
        } = ctx;
        let clean_ws = clean_ws.to_string();
        let effective_preset = effective_preset.to_string();
        let summary_prompt = summary_prompt.to_string();
        let now = now.to_string();
        // 3. Reuse an idle compatible persistent stream worker when the adapter supports it
        let mut stale_worker_pids: Vec<u32> = Vec::new();
        let warm_candidate: Option<(String, String, u32, Arc<Mutex<std::process::ChildStdin>>)> = {
            let mut g = crate::lock_unpoisoned(&self.inner);
            let canonical = use_persistent_stream
                .then_some(ctx.conversation_id)
                .flatten()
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

            if let Some(ref canon) = canonical {
                let wk_key = if g.warm_workers.contains_key(canon) {
                    Some(canon.clone())
                } else {
                    resume_cli_cid
                        .as_ref()
                        .filter(|c| g.warm_workers.contains_key(*c))
                        .cloned()
                };
                if let Some(key) = wk_key {
                    let compatible = g.warm_workers.get(&key).is_some_and(|w| {
                        is_warm_worker_compatible(
                            w,
                            runtime_provider,
                            &clean_ws,
                            &effective_preset,
                            req_model.as_deref(),
                            req_effort.as_deref(),
                        )
                    });
                    if compatible {
                        if let Some(w) = g.warm_workers.get_mut(&key) {
                            w.turn_active = true;
                            w.last_used_at = std::time::Instant::now();
                            let w_pid = w.pid;
                            let w_stdin = w.stdin.clone();
                            let w_model = w.model.clone();
                            let w_effort = w.effort.clone();
                            g.bg_pids.insert(canon.clone(), w_pid);
                            if let Some(sess) =
                                g.sessions.iter_mut().find(|s| s.conversation_id == *canon)
                            {
                                snapshot_logs_into_latest_turn(sess);
                                sess.status = "active".into();
                                sess.phase = "thinking".into();
                                sess.bg_running = true;
                                sess.runtime_provider = Some(runtime_provider);
                                sess.runtime_sandbox = runtime_sandbox.clone();
                                sess.runtime_approval = runtime_approval.clone();
                                sess.runtime_permission_preset = Some(effective_preset.clone());
                                if req_model.is_some() {
                                    sess.runtime_model = req_model.clone();
                                    sess.runtime_effort = req_effort.clone();
                                } else {
                                    // Preserve the warm worker's active model/effort when keeping "Current model"
                                    sess.runtime_model = w_model;
                                    sess.runtime_effort = w_effort;
                                }
                                sess.stop_requested = false;
                                sess.last_user_input = Some(summary_prompt.clone());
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
                                sess.mid_process_note = Some("Warm session — reasoning…".into());
                                sess.current_focus = None;
                                sess.plan_steps.clear();
                                sess.focus_groups.clear();
                                sess.question_exchanges.clear();
                                sess.artifacts.clear();
                                sess.steps.clear();
                                sess.diffs.clear();
                                sess.updated_at = now.clone();
                            }
                            Some((canon.clone(), key, w_pid, w_stdin))
                        } else {
                            None
                        }
                    } else {
                        if let Some(old_w) = g.warm_workers.remove(&key) {
                            g.bg_pids.remove(&key);
                            g.bg_pids.remove(canon);
                            stale_worker_pids.push(old_w.pid);
                        }
                        None
                    }
                } else {
                    None
                }
            } else {
                None
            }
        };

        for old_pid in stale_worker_pids {
            let _ = kill_owned_child_tree(old_pid);
        }

        if let Some((canonical_cid, worker_key, w_pid, w_stdin)) = warm_candidate {
            let write_ok = {
                let mut pipe = crate::lock_unpoisoned(&w_stdin);
                pipe.write_all(ndjson_line.as_bytes()).is_ok() && pipe.flush().is_ok()
            };
            if write_ok {
                self.persist();
                self.broadcast_snapshot(Some("step"));
                let delivery = if runtime_provider == AgentProvider::Agy {
                    "warm_agy_stream".to_string()
                } else {
                    format!("warm_{}_stream", adapter.id())
                };
                return Some(Ok(json!({
                    "ok": true,
                    "delivery": delivery,
                    "conversationId": canonical_cid,
                    "pid": w_pid
                })));
            }
            let dead_pid = {
                let mut g = crate::lock_unpoisoned(&self.inner);
                g.bg_pids.remove(&worker_key);
                g.bg_pids.remove(&canonical_cid);
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == canonical_cid)
                {
                    if sess
                        .turns
                        .last()
                        .is_some_and(|t| t.is_active && t.assistant_output.is_none())
                    {
                        sess.turns.pop();
                    }
                }
                g.warm_workers.remove(&worker_key).map(|w| w.pid)
            };
            if let Some(dp) = dead_pid {
                let _ = kill_owned_child_tree(dp);
            }
        }

        None
    }
}
