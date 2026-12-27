use super::*;

pub(super) fn discover_transcript_path(
    conversation_id: &str,
    explicit: Option<&str>,
    raw_payload: &Value,
) -> Option<String> {
    if let Some(p) = explicit.map(str::trim).filter(|s| !s.is_empty()) {
        if Path::new(p).exists() {
            return Some(p.to_string());
        }
    }
    for key in ["transcriptPath", "transcript_path"] {
        if let Some(p) = raw_payload.get(key).and_then(|v| v.as_str()).map(str::trim) {
            if !p.is_empty() && Path::new(p).exists() {
                return Some(p.to_string());
            }
        }
    }
    if !conversation_id.is_empty()
        && conversation_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-')
    {
        if let Some(home) = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME")) {
            let base = PathBuf::from(home).join(".gemini");
            for flavor in ["antigravity-cli", "antigravity"] {
                for filename in ["transcript.jsonl", "transcript_full.jsonl"] {
                    let candidate = base
                        .join(flavor)
                        .join("brain")
                        .join(conversation_id)
                        .join(".system_generated")
                        .join("logs")
                        .join(filename);
                    if candidate.is_file() {
                        return Some(candidate.to_string_lossy().to_string());
                    }
                }
            }
        }
    }
    None
}

pub(super) fn is_antigravity_cli_transcript(path: &str) -> bool {
    path.replace('\\', "/")
        .to_ascii_lowercase()
        .contains("/.gemini/antigravity-cli/")
}

pub(super) fn is_antigravity_app_transcript(path: &str) -> bool {
    let normalized = path.replace('\\', "/").to_ascii_lowercase();
    normalized.contains("/.gemini/antigravity/")
        && !normalized.contains("/.gemini/antigravity-cli/")
}

pub(super) fn is_nova_cli_session_origin(
    transcript_path: Option<&str>,
    has_cli_conversation_id: bool,
    conversation_id: &str,
) -> bool {
    if transcript_path.is_some_and(is_antigravity_app_transcript) {
        return false;
    }
    transcript_path.is_some_and(is_antigravity_cli_transcript)
        || has_cli_conversation_id
        || conversation_id.starts_with("pending-")
}

pub(super) fn is_cli_hook_event(
    env: &NormalizedHookEnvelope,
    transcript_path: Option<&str>,
) -> bool {
    env.agent.eq_ignore_ascii_case("codex")
        || env.agent.eq_ignore_ascii_case("claude")
        || env.agent.eq_ignore_ascii_case("claude_code")
        || transcript_path.is_some_and(is_antigravity_cli_transcript)
        || env.process_chain.iter().any(|process| {
            let name = process
                .name
                .rsplit(['\\', '/'])
                .next()
                .unwrap_or(&process.name);
            name.eq_ignore_ascii_case("agy.exe") || name.eq_ignore_ascii_case("agy")
        })
}

pub(super) fn hook_cli_provider(_agent: &str) -> AgentProvider {
    AgentProvider::Agy
}

#[derive(Default, Debug)]
pub(super) struct TranscriptInsights {
    pub(super) has_explicit_turn: bool,
    pub(super) user_prompt: Option<String>,
    pub(super) model_name: Option<String>,
    pub(super) latest_thinking: Option<String>,
    pub(super) latest_output: Option<String>,
    pub(super) mid_process_note: Option<String>,
    pub(super) current_focus: Option<String>,
    pub(super) plan_steps: Option<Vec<PlanStepItem>>,
    pub(super) focus_groups: Vec<FocusGroup>,
    pub(super) diffs: Vec<FileDiffPreview>,
    pub(super) question_exchanges: Vec<QuestionExchange>,
    pub(super) artifacts: Vec<SessionArtifact>,
    pub(super) turns: Vec<SessionTurn>,
}

pub(super) fn hook_completion_sound(
    cli_hook_event: bool,
    app_completion_sound_enabled: bool,
) -> Option<&'static str> {
    (cli_hook_event || app_completion_sound_enabled).then_some("ready")
}

pub(super) fn read_untruncated_raw_step_content(
    compact_path: &Path,
    step_index: u64,
) -> Option<String> {
    let full_path = compact_path.with_file_name("transcript_full.jsonl");
    let mut file = fs::File::open(full_path).ok()?;
    let len = file.metadata().ok()?.len();
    let start = len.saturating_sub(524_288);
    file.seek(SeekFrom::Start(start)).ok()?;
    let mut buf = Vec::with_capacity((len - start) as usize);
    file.read_to_end(&mut buf).ok()?;
    let text = String::from_utf8_lossy(&buf);
    let needle = format!("\"step_index\":{step_index}");
    for line in text.lines().rev() {
        if line.contains(&needle) {
            if let Ok(obj) = serde_json::from_str::<Value>(line.trim()) {
                if obj.get("step_index").and_then(|v| v.as_u64()) == Some(step_index) {
                    return obj
                        .get("content")
                        .and_then(|v| v.as_str())
                        .map(|s| s.to_string());
                }
            }
        }
    }
    None
}

pub(super) fn read_untruncated_step_content(
    compact_path: &Path,
    step_index: u64,
) -> Option<String> {
    read_untruncated_raw_step_content(compact_path, step_index)
        .and_then(|s| clean_assistant_output(&s))
}

/// Fast tail-reader (~0.3 ms) that extracts live Thinking, Focus, Checklist Steps, and Output
/// from the last 192 KB of Antigravity's `transcript.jsonl`.
pub(super) fn read_transcript_insights(path_str: &str) -> Option<TranscriptInsights> {
    let path = Path::new(path_str);
    if !path.is_file() || path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
        return None;
    }

    let mut file = fs::File::open(path).ok()?;
    let len = file.metadata().ok()?.len();
    if len == 0 {
        return None;
    }

    const TAIL_BYTES: u64 = 1_048_576;
    let start = len.saturating_sub(TAIL_BYTES);
    file.seek(SeekFrom::Start(start)).ok()?;

    let mut buf = Vec::with_capacity((len - start) as usize);
    file.read_to_end(&mut buf).ok()?;
    let text = String::from_utf8_lossy(&buf);

    let mut lines = text.lines();
    if start > 0 {
        // Discard partial first line when seeking mid-file
        let _ = lines.next();
    }

    let mut out = TranscriptInsights::default();
    let mut collected_turns: Vec<SessionTurn> = Vec::new();
    let mut current_turn: Option<SessionTurn> = None;
    let mut pending_pre_text: Option<String> = None;
    let mut pending_thinking: Option<(String, Option<u64>, Option<u64>)> = None;
    let mut prev_event_ts: Option<String> = None;
    let mut awaiting_question: Option<(Vec<QuestionItem>, String)> = None;
    // Queue of (focus_group_idx, step_idx) for transcript tool calls awaiting GENERIC results
    let mut awaiting_results: std::collections::VecDeque<(usize, usize)> =
        std::collections::VecDeque::new();

    let finalize_turn_snapshot = |turn: &mut SessionTurn,
                                  groups: &[FocusGroup],
                                  diffs: &[FileDiffPreview],
                                  questions: &[QuestionExchange],
                                  artifacts: &[SessionArtifact]| {
        let mut turn_groups = groups.to_vec();
        dedup_and_merge_focus_groups(&mut turn_groups);
        let fallback_end = turn
            .completed_at
            .clone()
            .or_else(|| turn.started_at.clone());
        for g in &mut turn_groups {
            if g.ended_at.is_none() {
                g.ended_at = fallback_end.clone();
            }
        }
        let mut turn_diffs: Vec<FileDiffPreview> = diffs.iter().rev().cloned().collect();
        dedup_session_diffs(&mut turn_diffs);
        if !turn_diffs.is_empty() {
            turn.files_touched_count = turn_diffs.len();
        }
        turn.focus_groups = turn_groups;
        turn.diffs = turn_diffs;
        turn.question_exchanges = questions.to_vec();
        turn.artifacts = artifacts.to_vec();
    };

    for line in lines {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(obj) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        let step_type = obj.get("type").and_then(|v| v.as_str()).unwrap_or_default();
        let source = obj
            .get("source")
            .and_then(|v| v.as_str())
            .unwrap_or_default();

        if step_type == "USER_INPUT" {
            if let Some(c) = obj.get("content").and_then(|v| v.as_str()) {
                if source == "USER_EXPLICIT" {
                    out.has_explicit_turn = true;
                    let content_truncated = obj
                        .get("truncated_fields")
                        .and_then(|v| v.as_array())
                        .is_some_and(|arr| arr.iter().any(|x| x.as_str() == Some("content")));
                    let untruncated = if content_truncated {
                        obj.get("step_index")
                            .and_then(|v| v.as_u64())
                            .and_then(|idx| read_untruncated_raw_step_content(path, idx))
                    } else {
                        None
                    };
                    let effective_c = untruncated.as_deref().unwrap_or(c);
                    if let Some(cleaned) = clean_user_prompt(effective_c) {
                        if let Some(mut prev) = current_turn.take() {
                            finalize_turn_snapshot(
                                &mut prev,
                                &out.focus_groups,
                                &out.diffs,
                                &out.question_exchanges,
                                &out.artifacts,
                            );
                            collected_turns.push(prev);
                        }
                        out.user_prompt = Some(cleaned.clone());
                        let turn_ts = obj
                            .get("created_at")
                            .and_then(|v| v.as_str())
                            .filter(|s| !s.is_empty())
                            .map(|s| s.to_string());
                        prev_event_ts = turn_ts.clone();
                        current_turn = Some(SessionTurn {
                            id: format!("turn-{}", collected_turns.len() + 1),
                            user_prompt: cleaned,
                            assistant_output: None,
                            thinking: None,
                            model_name: None,
                            tool_calls_count: 0,
                            files_touched_count: 0,
                            focus_groups: Vec::new(),
                            diffs: Vec::new(),
                            question_exchanges: Vec::new(),
                            artifacts: Vec::new(),
                            started_at: turn_ts,
                            completed_at: None,
                            is_active: false,
                            checkpoint: None,
                        });
                    }
                    // Strictly scope steps, focus groups, diffs, notes & output to the CURRENT user turn only!
                    pending_pre_text = None;
                    pending_thinking = None;
                    awaiting_results.clear();
                    awaiting_question = None;
                    out.plan_steps = None;
                    out.current_focus = None;
                    out.focus_groups.clear();
                    out.diffs.clear();
                    out.question_exchanges.clear();
                    out.artifacts.clear();
                    out.latest_thinking = None;
                    out.latest_output = None;
                    out.mid_process_note = None;
                }
            }
            continue;
        }

        if step_type == "GENERIC" {
            let gen_ts = obj
                .get("created_at")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string());
            let raw_c = obj
                .get("content")
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            if let Some((q_items, q_ts)) = awaiting_question.take() {
                let (answers, skipped) = parse_question_result_answers(raw_c, q_items.len());
                let ts = gen_ts.clone().unwrap_or(q_ts);
                let next_qx_id = format!("qx-{}", out.question_exchanges.len() + 1);
                merge_question_exchange(
                    &mut out.question_exchanges,
                    QuestionExchange {
                        id: next_qx_id,
                        questions: q_items,
                        answers,
                        skipped,
                        timestamp: ts,
                    },
                );
            } else if let Some((g_idx, s_idx)) = awaiting_results.pop_front() {
                if let Some(st) = out
                    .focus_groups
                    .get_mut(g_idx)
                    .and_then(|g| g.steps.get_mut(s_idx))
                {
                    if let Some(ref ts) = gen_ts {
                        st.completed_at = Some(ts.clone());
                    }
                    if let Some(ec) = obj.get("exit_code").and_then(|v| v.as_i64()) {
                        st.exit_code = Some(ec as i32);
                        if ec != 0 {
                            st.status = "error".to_string();
                        }
                    }
                    let cleaned_out = raw_c
                        .lines()
                        .skip_while(|l| {
                            let lt = l.trim();
                            lt.starts_with("Created At:")
                                || lt.starts_with("Completed At:")
                                || lt.is_empty()
                        })
                        .collect::<Vec<_>>()
                        .join("\n");
                    let trimmed_out = cleaned_out.trim();
                    if !trimmed_out.is_empty() && st.detail.is_none() {
                        st.detail = Some(truncate_chars(trimmed_out, 1_400));
                    }
                }
            }
            if gen_ts.is_some() {
                prev_event_ts = gen_ts;
            }
            continue;
        }

        if step_type == "PLANNER_RESPONSE" {
            let step_ts = obj
                .get("created_at")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string())
                .unwrap_or_else(|| chrono::Utc::now().to_rfc3339());

            if let Some(m) = obj.get("model").and_then(|v| v.as_str()) {
                if let Some(hm) = humanize_model_name(m) {
                    out.model_name = Some(hm.clone());
                    if let Some(cur) = current_turn.as_mut() {
                        cur.model_name = Some(hm);
                    }
                }
            }
            let step_out_tokens = obj
                .get("output_tokens")
                .and_then(|v| v.as_u64())
                .filter(|&n| n > 0);
            if let Some(th) = obj.get("thinking").and_then(|v| v.as_str()) {
                if let Some(clean_th) = extract_latest_thinking_paragraph(th) {
                    let th_dur = prev_event_ts
                        .as_deref()
                        .and_then(|p| diff_timestamps_ms(p, &step_ts));
                    pending_thinking = Some((clean_th.clone(), th_dur, step_out_tokens));
                    out.latest_thinking = Some(clean_th.clone());
                    if let Some(cur) = current_turn.as_mut() {
                        cur.thinking = Some(clean_th);
                    }
                }
            }
            prev_event_ts = Some(step_ts.clone());
            let tool_calls = obj.get("tool_calls").and_then(|v| v.as_array());
            let has_tool_calls = tool_calls.is_some_and(|a| !a.is_empty());

            let content_truncated = obj
                .get("truncated_fields")
                .and_then(|v| v.as_array())
                .is_some_and(|arr| arr.iter().any(|x| x.as_str() == Some("content")));

            if let Some(content) = obj.get("content").and_then(|v| v.as_str()) {
                let resolved_out = if content_truncated {
                    obj.get("step_index")
                        .and_then(|v| v.as_u64())
                        .and_then(|idx| read_untruncated_step_content(path, idx))
                        .or_else(|| clean_assistant_output(content))
                } else {
                    clean_assistant_output(content)
                };

                if let Some(clean_out) = resolved_out {
                    if has_tool_calls {
                        // Mid-turn commentary written by the agent alongside tool calls:
                        // attach as clean Markdown `pre_text` right above the upcoming tool/focus group
                        // (NEVER stuff full sentences into `mid_process_note` spinner pills!).
                        match pending_pre_text.as_mut() {
                            Some(existing) => {
                                existing.push_str("\n\n");
                                existing.push_str(&clean_out);
                            }
                            None => {
                                pending_pre_text = Some(clean_out);
                            }
                        }
                        out.mid_process_note = None;
                    } else {
                        let final_md = if let Some(prefix) = pending_pre_text.take() {
                            format!("{prefix}\n\n{clean_out}")
                        } else {
                            clean_out
                        };
                        out.latest_output = Some(final_md.clone());
                        out.mid_process_note = None;
                        if let Some(cur) = current_turn.as_mut() {
                            cur.assistant_output = Some(final_md);
                            cur.completed_at = Some(step_ts.clone());
                        }
                    }
                } else if !has_tool_calls {
                    out.mid_process_note = None;
                }
            } else if !has_tool_calls {
                out.mid_process_note = None;
            }

            if !has_tool_calls {
                if let Some(last_grp) = out.focus_groups.last_mut() {
                    if last_grp.ended_at.is_none() {
                        last_grp.ended_at = Some(step_ts.clone());
                    }
                }
            }

            if let Some(tcs) = tool_calls {
                if let Some(cur) = current_turn.as_mut() {
                    cur.tool_calls_count += tcs.len();
                    for tc in tcs {
                        let name = tc.get("name").and_then(|v| v.as_str()).unwrap_or_default();
                        if name == "edit_file"
                            || name == "write_file"
                            || name == "Edit"
                            || name == "Write"
                        {
                            cur.files_touched_count += 1;
                        }
                    }
                }
                for tc in tcs {
                    let name = tc.get("name").and_then(|v| v.as_str()).unwrap_or_default();
                    let args = tc.get("args").unwrap_or(&Value::Null);
                    let call_id = tc.get("id").and_then(|v| v.as_str()).map(|s| s.to_string());

                    if matches!(name, "ask_question" | "AskUserQuestion") {
                        if let Some(qs) = extract_question_items(args) {
                            awaiting_question = Some((qs, step_ts.clone()));
                        }
                    }
                    if let Some(art) = extract_artifact_metadata(name, args, None, &step_ts) {
                        upsert_session_artifact(&mut out.artifacts, art);
                    }

                    if name == "update_focus" {
                        if let Some(f) = extract_focus_phrase(args) {
                            out.current_focus = Some(f.clone());
                            if let Some(prev) = out.focus_groups.last_mut() {
                                if prev.title.trim().eq_ignore_ascii_case(f.trim())
                                    && (prev.steps.is_empty() || pending_pre_text.is_none())
                                {
                                    prev.title = f;
                                    prev.explicit_focus = true;
                                    prev.ended_at = None;
                                    if let Some(pt) = pending_pre_text.take() {
                                        match prev.pre_text.as_mut() {
                                            Some(ex) => {
                                                ex.push_str("\n\n");
                                                ex.push_str(&pt);
                                            }
                                            None => prev.pre_text = Some(pt),
                                        }
                                    }
                                    continue;
                                } else if prev.steps.is_empty() {
                                    prev.title = f;
                                    prev.explicit_focus = true;
                                    prev.started_at = step_ts.clone();
                                    prev.ended_at = None;
                                    if let Some(pt) = pending_pre_text.take() {
                                        match prev.pre_text.as_mut() {
                                            Some(ex) => {
                                                ex.push_str("\n\n");
                                                ex.push_str(&pt);
                                            }
                                            None => prev.pre_text = Some(pt),
                                        }
                                    }
                                    continue;
                                } else if prev.ended_at.is_none() {
                                    prev.ended_at = Some(step_ts.clone());
                                }
                            }
                            out.focus_groups.push(FocusGroup {
                                id: format!("fg-{}", out.focus_groups.len() + 1),
                                title: f,
                                explicit_focus: true,
                                pre_text: pending_pre_text.take(),
                                thinking: pending_thinking.as_ref().map(|t| t.0.clone()),
                                thinking_duration_ms: pending_thinking.as_ref().and_then(|t| t.1),
                                thinking_tokens: pending_thinking.as_ref().and_then(|t| t.2),
                                started_at: step_ts.clone(),
                                ended_at: None,
                                steps: Vec::new(),
                            });
                            pending_thinking = None;
                        }
                    } else if name == "update_steps" {
                        if let Some(st) = extract_plan_steps(args) {
                            out.plan_steps = Some(st);
                        }
                    } else if let Some(meta) = format_tool_step(name, args, None, None) {
                        let tr_diff =
                            build_file_diff_preview(name, meta.file_path.as_deref(), args);
                        let step_added = tr_diff.as_ref().map(|d| d.added_lines);
                        let step_removed = tr_diff.as_ref().map(|d| d.removed_lines);
                        let step_start_line = tr_diff
                            .as_ref()
                            .and_then(|d| d.start_line)
                            .or(meta.start_line);
                        let step_unified_diff = tr_diff.as_ref().map(|d| d.unified_diff.clone());
                        if let Some(mut dp) = tr_diff {
                            dp.timestamp = step_ts.clone();
                            out.diffs.push(dp);
                        }

                        // If the agent wrote new mid-turn prose or a new thought before this tool call
                        // and the last group already ran steps, start a fresh group so blocks stay interleaved!
                        if pending_pre_text.is_some() || pending_thinking.is_some() {
                            if let Some(prev) = out.focus_groups.last_mut() {
                                if !prev.steps.is_empty() && prev.ended_at.is_none() {
                                    prev.ended_at = Some(step_ts.clone());
                                }
                            }
                        }

                        let need_new = out.focus_groups.last().is_none_or(|g| g.ended_at.is_some());
                        if need_new {
                            let th_data = pending_thinking.take();
                            out.focus_groups.push(FocusGroup {
                                id: format!("fg-{}", out.focus_groups.len() + 1),
                                title: out
                                    .current_focus
                                    .clone()
                                    .unwrap_or_else(|| "Working…".to_string()),
                                explicit_focus: out.current_focus.is_some(),
                                pre_text: pending_pre_text.take(),
                                thinking: th_data.as_ref().map(|t| t.0.clone()),
                                thinking_duration_ms: th_data.as_ref().and_then(|t| t.1),
                                thinking_tokens: th_data.as_ref().and_then(|t| t.2),
                                started_at: step_ts.clone(),
                                ended_at: None,
                                steps: Vec::new(),
                            });
                        } else {
                            if let Some(pt) = pending_pre_text.take() {
                                if let Some(grp) = out.focus_groups.last_mut() {
                                    match grp.pre_text.as_mut() {
                                        Some(ex) => {
                                            ex.push_str("\n\n");
                                            ex.push_str(&pt);
                                        }
                                        None => grp.pre_text = Some(pt),
                                    }
                                }
                            }
                            if let Some((th, dur, toks)) = pending_thinking.take() {
                                if let Some(grp) = out.focus_groups.last_mut() {
                                    if grp.thinking.is_none() {
                                        grp.thinking = Some(th);
                                        grp.thinking_duration_ms = dur;
                                        grp.thinking_tokens = toks;
                                    }
                                }
                            }
                        }
                        let g_idx = out.focus_groups.len().saturating_sub(1);
                        if let Some(grp) = out.focus_groups.last_mut() {
                            let s_idx = grp.steps.len();
                            grp.steps.push(SessionStep {
                                id: call_id.clone().unwrap_or_else(|| {
                                    format!("tr-{}-{}", grp.id, grp.steps.len())
                                }),
                                call_id,
                                step_idx: None,
                                event: "Transcript".to_string(),
                                tool_name: Some(name.to_string()),
                                summary: meta.summary,
                                command_line: meta.command_line,
                                detail: meta.detail,
                                verb: meta.verb,
                                file_path: meta.file_path,
                                line_range: meta.line_range,
                                start_line: step_start_line,
                                added_lines: step_added,
                                removed_lines: step_removed,
                                unified_diff: step_unified_diff,
                                exit_code: None,
                                started_at: Some(step_ts.clone()),
                                completed_at: None,
                                status: "done".to_string(),
                                timestamp: step_ts.clone(),
                            });
                            if !matches!(name, "ask_question" | "AskUserQuestion") {
                                awaiting_results.push_back((g_idx, s_idx));
                            }
                            if !grp.explicit_focus {
                                grp.title = auto_summarize_group_steps(&grp.steps);
                            }
                        }
                    }
                }
            }
        }
    }

    // If agent emitted mid-turn text right before `update_steps` while still running (no tool group yet),
    // expose it cleanly in `latest_output` until final output arrives so it renders as white text immediately!
    if let Some(pending) = pending_pre_text.take() {
        if out.latest_output.is_none() {
            out.latest_output = Some(pending);
        }
    }

    if let Some(mut last) = current_turn.take() {
        finalize_turn_snapshot(
            &mut last,
            &out.focus_groups,
            &out.diffs,
            &out.question_exchanges,
            &out.artifacts,
        );
        collected_turns.push(last);
    }
    let total_turns = collected_turns.len();
    out.turns = collected_turns
        .into_iter()
        .enumerate()
        .map(|(idx, mut t)| {
            t.is_active = idx + 1 == total_turns;
            t
        })
        .collect();

    Some(out)
}
