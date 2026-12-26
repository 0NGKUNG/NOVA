use super::*;

pub(super) fn steps_represent_same_action(a: &SessionStep, b: &SessionStep) -> bool {
    if a.tool_name != b.tool_name
        || a.verb != b.verb
        || a.summary != b.summary
        || a.line_range != b.line_range
    {
        return false;
    }
    if let (Some(pa), Some(pb)) = (a.file_path.as_deref(), b.file_path.as_deref()) {
        if !pa.is_empty() && !pb.is_empty() && normalize_path_key(pa) != normalize_path_key(pb) {
            return false;
        }
    }
    if let (Some(da), Some(db)) = (a.detail.as_deref(), b.detail.as_deref()) {
        if !da.is_empty() && !db.is_empty() && da != db {
            return false;
        }
    }
    true
}

pub(super) fn step_matches_meta(st: &SessionStep, tool_name: &str, meta: &FormattedStepMeta) -> bool {
    let same_tool = match st.tool_name.as_deref() {
        Some(t) if !t.is_empty() && !tool_name.is_empty() => t == tool_name,
        _ => true,
    };
    if !same_tool
        || st.verb != meta.verb
        || st.summary != meta.summary
        || st.line_range != meta.line_range
    {
        return false;
    }
    if let (Some(pa), Some(pb)) = (st.file_path.as_deref(), meta.file_path.as_deref()) {
        if !pa.is_empty() && !pb.is_empty() && normalize_path_key(pa) != normalize_path_key(pb) {
            return false;
        }
    }
    if let (Some(da), Some(db)) = (st.detail.as_deref(), meta.detail.as_deref()) {
        if !da.is_empty() && !db.is_empty() && da != db {
            return false;
        }
    }
    true
}

pub(super) fn merge_step_into_vec(dst: &mut Vec<SessionStep>, incoming: SessionStep) {
    // 1. Exact call_id match -> update in-place
    if let Some(ref cid) = incoming.call_id {
        if let Some(existing) = dst.iter_mut().find(|s| s.call_id.as_ref() == Some(cid)) {
            if incoming.event != "Transcript" {
                existing.event = incoming.event;
                existing.status = incoming.status;
                existing.timestamp = incoming.timestamp;
            }
            if incoming.command_line.is_some() {
                existing.command_line = incoming.command_line;
            }
            if incoming.detail.is_some() {
                existing.detail = incoming.detail;
            }
            if incoming.file_path.is_some() {
                existing.file_path = incoming.file_path;
            }
            if incoming.start_line.is_some() {
                existing.start_line = incoming.start_line;
            }
            if incoming.added_lines.is_some() {
                existing.added_lines = incoming.added_lines;
                existing.removed_lines = incoming.removed_lines;
            }
            if incoming.unified_diff.is_some() {
                existing.unified_diff = incoming.unified_diff;
            }
            if incoming.exit_code.is_some() {
                existing.exit_code = incoming.exit_code;
            }
            if existing.started_at.is_none() && incoming.started_at.is_some() {
                existing.started_at = incoming.started_at;
            }
            if incoming.completed_at.is_some() {
                existing.completed_at = incoming.completed_at;
            }
            return;
        }
    }

    // 2. Real hook step (`call_id.is_some()`) upgrades an unclaimed `Transcript` placeholder 1-to-1
    if incoming.call_id.is_some() {
        if let Some(tr_slot) = dst.iter_mut().find(|s| {
            s.call_id.is_none()
                && s.event == "Transcript"
                && steps_represent_same_action(s, &incoming)
        }) {
            let saved_diff = tr_slot.unified_diff.take();
            *tr_slot = incoming;
            if tr_slot.unified_diff.is_none() {
                tr_slot.unified_diff = saved_diff;
            }
            return;
        }
    } else if incoming.event == "Transcript" {
        // Ignore a `Transcript` step if a real hook step for the same action is already present
        // and not yet paired with an earlier transcript placeholder.
        let hook_count = dst
            .iter()
            .filter(|s| s.call_id.is_some() && steps_represent_same_action(s, &incoming))
            .count();
        let tr_count = dst
            .iter()
            .filter(|s| {
                s.call_id.is_none()
                    && s.event == "Transcript"
                    && steps_represent_same_action(s, &incoming)
            })
            .count();
        if hook_count > tr_count {
            return;
        }
    }

    dst.push(incoming);
}

/// Merges consecutive `FocusGroup`s with identical titles and reconciles `Transcript` vs live hook steps.
pub(super) fn dedup_and_merge_focus_groups(groups: &mut Vec<FocusGroup>) {
    if groups.is_empty() {
        return;
    }
    let old = std::mem::take(groups);
    let mut merged: Vec<FocusGroup> = Vec::with_capacity(old.len());

    for mut grp in old {
        let mut clean_steps = Vec::with_capacity(grp.steps.len());
        for st in grp.steps.drain(..) {
            merge_step_into_vec(&mut clean_steps, st);
        }
        grp.steps = clean_steps;
        if !grp.explicit_focus && !grp.steps.is_empty() {
            grp.title = auto_summarize_group_steps(&grp.steps);
        }

        // Do not merge across a new mid-turn prose or thinking block once `prev` already has steps,
        // so chronological interleaving (`Thought -> steps -> Thought -> next steps`) stays intact.
        let should_merge_with_prev = merged.last().is_some_and(|prev| {
            let can_combine = prev.steps.is_empty()
                || (grp.pre_text.is_none() && grp.thinking.is_none());
            can_combine
                && (prev.title.trim().eq_ignore_ascii_case(grp.title.trim())
                    || (!prev.explicit_focus && prev.steps.is_empty()))
        });

        if should_merge_with_prev {
            if let Some(prev) = merged.last_mut() {
                if grp.explicit_focus {
                    prev.title = grp.title;
                    prev.explicit_focus = true;
                }
                if let Some(th) = grp.thinking {
                    match prev.thinking.as_mut() {
                        Some(ex) if !ex.contains(th.trim()) => {
                            ex.push_str("\n\n");
                            ex.push_str(&th);
                        }
                        None => prev.thinking = Some(th),
                        _ => {}
                    }
                }
                if grp.thinking_duration_ms.is_some() && prev.thinking_duration_ms.is_none() {
                    prev.thinking_duration_ms = grp.thinking_duration_ms;
                }
                if grp.thinking_tokens.is_some() && prev.thinking_tokens.is_none() {
                    prev.thinking_tokens = grp.thinking_tokens;
                }
                if let Some(pt) = grp.pre_text {
                    match prev.pre_text.as_mut() {
                        Some(ex) if !ex.contains(pt.trim()) => {
                            ex.push_str("\n\n");
                            ex.push_str(&pt);
                        }
                        None => prev.pre_text = Some(pt),
                        _ => {}
                    }
                }
                // Preserve earliest started_at; take latest group's ended_at (None if still active)
                prev.ended_at = grp.ended_at;
                for st in grp.steps {
                    merge_step_into_vec(&mut prev.steps, st);
                }
                if prev.steps.len() > 500 {
                    let excess = prev.steps.len() - 500;
                    prev.steps.drain(0..excess);
                }
                if !prev.explicit_focus && !prev.steps.is_empty() {
                    prev.title = auto_summarize_group_steps(&prev.steps);
                }
            }
        } else {
            merged.push(grp);
        }
    }

    *groups = merged;
}

/// Deduplicates un-reverted `FileDiffPreview` entries with the same normalized path and unified diff.
pub(super) fn dedup_session_diffs(diffs: &mut Vec<FileDiffPreview>) {
    if diffs.len() <= 1 {
        return;
    }
    // `diffs` is stored newest-first; keep the newest occurrence of an identical `(path, unified_diff)`.
    let mut seen: std::collections::HashSet<(String, String)> = std::collections::HashSet::new();
    diffs.retain(|d| {
        if d.reverted {
            return true;
        }
        let key = (
            normalize_path_key(&d.file_path),
            d.unified_diff.trim().to_string(),
        );
        seen.insert(key)
    });
}

/// Snapshots the active session's `focus_groups` and `diffs` onto the latest `SessionTurn`
/// before starting a new turn or finalizing, so past turns retain expandable logs & diffs.
pub(super) fn snapshot_logs_into_latest_turn(sess: &mut AgentSession) {
    if let Some(last_turn) = sess.turns.last_mut() {
        if !sess.focus_groups.is_empty() {
            let mut fg_copy = sess.focus_groups.clone();
            for fg in &mut fg_copy {
                if fg.ended_at.is_none() {
                    fg.ended_at = Some(sess.updated_at.clone());
                }
                for st in &mut fg.steps {
                    if st.status == "running" {
                        st.status = "done".into();
                    }
                }
            }
            last_turn.focus_groups = fg_copy;
        }
        if !sess.diffs.is_empty() {
            last_turn.diffs = sess.diffs.clone();
            last_turn.files_touched_count = sess.diffs.len();
        }
        if !sess.question_exchanges.is_empty() {
            last_turn.question_exchanges = sess.question_exchanges.clone();
        }
        if !sess.artifacts.is_empty() {
            last_turn.artifacts = sess.artifacts.clone();
        }
        if last_turn.tool_calls_count == 0 && !last_turn.focus_groups.is_empty() {
            last_turn.tool_calls_count = last_turn.focus_groups.iter().map(|g| g.steps.len()).sum();
        }
    }
}

pub(super) fn apply_insights_to_session(
    sess: &mut AgentSession,
    ins: TranscriptInsights,
    allow_structural_backfill: bool,
) -> bool {
    let mut changed = false;
    let prompt_changed = ins
        .user_prompt
        .as_deref()
        .is_some_and(|p| sess.last_user_input.as_deref() != Some(p));
    let stale_bg_transcript = sess.bg_running
        && !sess.turns.is_empty()
        && ins.turns.len() < sess.turns.len()
        && prompt_changed;

    if stale_bg_transcript {
        return false;
    }

    let turn_count_grew = !sess.turns.is_empty() && ins.turns.len() > sess.turns.len();
    let had_prior_prompt = sess.last_user_input.is_some();

    // If transcript moved to a brand-new user turn, archive prior turn logs before clearing!
    if (had_prior_prompt && prompt_changed) || turn_count_grew {
        snapshot_logs_into_latest_turn(sess);
        sess.focus_groups.clear();
        sess.steps.clear();
        sess.diffs.clear();
        sess.question_exchanges.clear();
        sess.artifacts.clear();
        sess.plan_steps.clear();
        sess.current_focus = None;
        if sess.bg_running || ins.latest_output.is_some() {
            sess.last_error = None;
        }
        changed = true;
    }

    if let Some(p) = ins.user_prompt {
        if prompt_changed {
            sess.last_user_input = Some(p);
            changed = true;
        }
    }

    if let Some(m) = ins.model_name {
        if sess.model_name.as_deref() != Some(m.as_str()) {
            sess.model_name = Some(m);
            changed = true;
        }
    }
    if let Some(th) = ins.latest_thinking {
        if sess.latest_thinking.as_deref() != Some(th.as_str()) {
            sess.latest_thinking = Some(th);
            changed = true;
        }
    }
    if (ins.latest_output.is_some() || !sess.bg_running)
        && sess.latest_output != ins.latest_output {
            sess.latest_output = ins.latest_output;
            changed = true;
        }
    if sess.status == "active" || sess.status == "waiting_approval" {
        if (ins.mid_process_note.is_some() || !sess.bg_running)
            && sess.mid_process_note != ins.mid_process_note
        {
            sess.mid_process_note = ins.mid_process_note;
            changed = true;
        }
    } else if sess.mid_process_note.is_some() {
        sess.mid_process_note = None;
        changed = true;
    }
    if let Some(f) = ins.current_focus {
        if sess.current_focus.as_deref() != Some(f.as_str()) {
            sess.current_focus = Some(f);
            changed = true;
        }
    } else if ins.has_explicit_turn && sess.current_focus.is_some() && sess.focus_groups.is_empty()
    {
        sess.current_focus = None;
        changed = true;
    }

    // Strictly match the current turn's `update_steps` — if this turn has no steps, clear stale ones!
    let next_steps = ins.plan_steps.unwrap_or_default();
    let same_steps = sess.plan_steps.len() == next_steps.len()
        && sess
            .plan_steps
            .iter()
            .zip(next_steps.iter())
            .all(|(a, b)| a.title == b.title && a.status == b.status);
    if !same_steps {
        sess.plan_steps = next_steps;
        changed = true;
    }

    if !ins.question_exchanges.is_empty() {
        let before = sess.question_exchanges.clone();
        for qx in ins.question_exchanges {
            merge_question_exchange(&mut sess.question_exchanges, qx);
        }
        if sess.question_exchanges != before {
            changed = true;
        }
    }
    if !ins.artifacts.is_empty() {
        let before = sess.artifacts.clone();
        for art in ins.artifacts {
            upsert_session_artifact(&mut sess.artifacts, art);
        }
        if sess.artifacts != before {
            changed = true;
        }
    }

    if allow_structural_backfill {
        if sess.focus_groups.is_empty() && !ins.focus_groups.is_empty() {
            sess.focus_groups = ins.focus_groups;
            dedup_and_merge_focus_groups(&mut sess.focus_groups);
            changed = true;
        } else if !ins.focus_groups.is_empty() {
            for (idx, ig) in ins.focus_groups.iter().enumerate() {
                if let Some(sg) = sess.focus_groups.get_mut(idx) {
                    if sg.pre_text.is_none() && ig.pre_text.is_some() {
                        sg.pre_text = ig.pre_text.clone();
                        changed = true;
                    }
                }
            }
        }
        if sess.diffs.is_empty() && !ins.diffs.is_empty() {
            sess.diffs = ins.diffs.into_iter().rev().collect();
            dedup_session_diffs(&mut sess.diffs);
            sess.files_touched_count = sess.diffs.len();
            changed = true;
        }
    } else if !ins.focus_groups.is_empty() {
        // Even while live hooks manage steps, hydrate mid-turn AI `pre_text` and step `unified_diff` from transcript!
        for ig in &ins.focus_groups {
            if let Some(sg) = sess.focus_groups.iter_mut().find(|g| {
                g.title.trim().eq_ignore_ascii_case(ig.title.trim()) && g.pre_text.is_none()
            }) {
                if ig.pre_text.is_some() {
                    sg.pre_text = ig.pre_text.clone();
                    changed = true;
                }
            }
            for ist in &ig.steps {
                if ist.unified_diff.is_some() {
                    for sg in &mut sess.focus_groups {
                        if let Some(sst) = sg.steps.iter_mut().find(|s| {
                            s.unified_diff.is_none() && steps_represent_same_action(s, ist)
                        }) {
                            sst.unified_diff = ist.unified_diff.clone();
                            changed = true;
                        }
                    }
                }
            }
        }
    }
    if !ins.turns.is_empty() && ins.turns.len() >= sess.turns.len() {
        let mut next_turns = ins.turns;
        for (idx, nt) in next_turns.iter_mut().enumerate() {
            if let Some(prev_t) = sess.turns.get(idx) {
                if nt.focus_groups.is_empty() && !prev_t.focus_groups.is_empty() {
                    nt.focus_groups = prev_t.focus_groups.clone();
                }
                if nt.diffs.is_empty() && !prev_t.diffs.is_empty() {
                    nt.diffs = prev_t.diffs.clone();
                }
                if nt.question_exchanges.is_empty() && !prev_t.question_exchanges.is_empty() {
                    nt.question_exchanges = prev_t.question_exchanges.clone();
                }
                if nt.artifacts.is_empty() && !prev_t.artifacts.is_empty() {
                    nt.artifacts = prev_t.artifacts.clone();
                }
            }
        }
        if let Some(last) = next_turns.last_mut() {
            if last.assistant_output.is_none() && sess.latest_output.is_some() {
                last.assistant_output = sess.latest_output.clone();
            }
            if last.question_exchanges.is_empty() && !sess.question_exchanges.is_empty() {
                last.question_exchanges = sess.question_exchanges.clone();
            }
            if last.artifacts.is_empty() && !sess.artifacts.is_empty() {
                last.artifacts = sess.artifacts.clone();
            }
            last.is_active = sess.status == "active" || sess.status == "waiting_approval";
        }
        let same_turns = sess.turns.len() == next_turns.len()
            && sess.turns.iter().zip(next_turns.iter()).all(|(a, b)| {
                a.id == b.id
                    && a.user_prompt == b.user_prompt
                    && a.assistant_output == b.assistant_output
                    && a.thinking == b.thinking
                    && a.model_name == b.model_name
                    && a.tool_calls_count == b.tool_calls_count
                    && a.files_touched_count == b.files_touched_count
                    && a.question_exchanges == b.question_exchanges
                    && a.artifacts == b.artifacts
                    && a.is_active == b.is_active
            });
        if !same_turns {
            sess.turns = next_turns;
            changed = true;
        }
    }
    changed
}
