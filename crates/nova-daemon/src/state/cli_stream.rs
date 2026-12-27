//! Typed `AgentStreamEvent` reducers applied onto live `AgentSession` state.

use super::truncate_chars;
use crate::models::{AgentSession, FileDiffPreview, FocusGroup, SessionStep};

pub(super) fn ensure_stream_focus_group<'a>(
    sess: &'a mut AgentSession,
    now: &str,
) -> &'a mut FocusGroup {
    if sess.focus_groups.is_empty()
        || sess
            .focus_groups
            .last()
            .is_some_and(|fg| fg.ended_at.is_some())
    {
        sess.focus_groups.push(FocusGroup {
            id: format!("fg-stream-{}", uuid::Uuid::new_v4().simple()),
            title: "Working on task".into(),
            explicit_focus: false,
            pre_text: None,
            thinking: None,
            thinking_duration_ms: None,
            thinking_tokens: None,
            started_at: now.to_string(),
            ended_at: None,
            steps: Vec::new(),
        });
    }
    sess.focus_groups.last_mut().unwrap()
}

pub(super) struct ToolStartEvent {
    pub(super) call_id: Option<String>,
    pub(super) tool_name: String,
    pub(super) summary: String,
    pub(super) detail: Option<String>,
    pub(super) verb: String,
    pub(super) file_path: Option<String>,
}

pub(super) fn apply_stream_tool_start(
    sess: &mut AgentSession,
    ev: ToolStartEvent,
    record_step: bool,
    now: &str,
) {
    let ToolStartEvent {
        call_id,
        tool_name,
        summary,
        detail,
        verb,
        file_path,
    } = ev;
    sess.phase = "working".into();
    sess.active_tool = Some(truncate_chars(&summary, 120));
    sess.mid_process_note = Some(format!("Running {}…", truncate_chars(&summary, 100)));
    sess.updated_at = now.to_string();

    if !record_step {
        return;
    }

    let step = SessionStep {
        id: call_id
            .clone()
            .unwrap_or_else(|| format!("step-{}", uuid::Uuid::new_v4().simple())),
        call_id: call_id.clone(),
        step_idx: None,
        event: "StreamToolStart".into(),
        tool_name: Some(tool_name.clone()),
        summary: truncate_chars(&summary, 180),
        command_line: if tool_name == "run_command" {
            Some(truncate_chars(&summary, 480))
        } else {
            None
        },
        detail,
        verb,
        file_path,
        line_range: None,
        start_line: None,
        added_lines: None,
        removed_lines: None,
        unified_diff: None,
        exit_code: None,
        started_at: Some(now.to_string()),
        completed_at: None,
        status: "running".into(),
        timestamp: now.to_string(),
    };

    let fg = ensure_stream_focus_group(sess, now);
    if let Some(cid) = call_id.as_deref() {
        if let Some(existing) = fg
            .steps
            .iter_mut()
            .find(|s| s.call_id.as_deref() == Some(cid))
        {
            existing.summary = step.summary.clone();
            existing.status = "running".into();
            return;
        }
    }
    fg.steps.push(step.clone());
    sess.steps.insert(0, step);
    if sess.steps.len() > 80 {
        sess.steps.truncate(80);
    }
    if tool_name == "run_command" {
        sess.commands_count = sess.commands_count.saturating_add(1);
    }
}

pub(super) struct ToolCompleteEvent {
    pub(super) call_id: Option<String>,
    pub(super) tool_name: String,
    pub(super) summary: String,
    pub(super) detail: Option<String>,
    pub(super) status: String,
    pub(super) file_path: Option<String>,
}

pub(super) fn apply_stream_tool_complete(
    sess: &mut AgentSession,
    ev: ToolCompleteEvent,
    record_step: bool,
    now: &str,
) {
    let ToolCompleteEvent {
        call_id,
        tool_name,
        summary,
        detail,
        status,
        file_path,
    } = ev;
    sess.active_tool = None;
    sess.phase = "working".into();
    sess.mid_process_note = Some(format!("Finished: {}", truncate_chars(&summary, 120)));
    sess.updated_at = now.to_string();

    if !record_step {
        return;
    }

    let mut updated = false;
    if let Some(cid) = call_id.as_deref() {
        for fg in sess.focus_groups.iter_mut().rev() {
            if let Some(st) = fg
                .steps
                .iter_mut()
                .find(|s| s.call_id.as_deref() == Some(cid))
            {
                st.status = status.clone();
                if detail.is_some() {
                    st.detail = detail.clone();
                }
                if file_path.is_some() {
                    st.file_path = file_path.clone();
                }
                updated = true;
                break;
            }
        }
        if let Some(st) = sess
            .steps
            .iter_mut()
            .find(|s| s.call_id.as_deref() == Some(cid))
        {
            st.status = status.clone();
            if detail.is_some() {
                st.detail = detail.clone();
            }
        }
    }

    if !updated {
        let step = SessionStep {
            id: call_id
                .clone()
                .unwrap_or_else(|| format!("step-{}", uuid::Uuid::new_v4().simple())),
            call_id,
            step_idx: None,
            event: "StreamToolComplete".into(),
            tool_name: Some(tool_name.clone()),
            summary: truncate_chars(&summary, 180),
            command_line: None,
            detail,
            verb: if tool_name == "edit_file" {
                "Edited".into()
            } else {
                "Ran".into()
            },
            file_path,
            line_range: None,
            start_line: None,
            added_lines: None,
            removed_lines: None,
            unified_diff: None,
            exit_code: None,
            started_at: Some(now.to_string()),
            completed_at: Some(now.to_string()),
            status,
            timestamp: now.to_string(),
        };
        let fg = ensure_stream_focus_group(sess, now);
        fg.steps.push(step.clone());
        sess.steps.insert(0, step);
        if sess.steps.len() > 80 {
            sess.steps.truncate(80);
        }
        if tool_name == "edit_file" {
            sess.files_touched_count = sess.files_touched_count.saturating_add(1);
        }
    }
}

pub(super) fn apply_stream_file_edit(
    sess: &mut AgentSession,
    file_path: String,
    added_lines: usize,
    removed_lines: usize,
    unified_diff: String,
    now: &str,
) {
    let label = std::path::Path::new(&file_path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| file_path.clone());
    sess.diffs.insert(
        0,
        FileDiffPreview {
            file_path: file_path.clone(),
            added_lines,
            removed_lines,
            unified_diff: unified_diff.clone(),
            timestamp: now.to_string(),
            start_line: None,
            undo_target: None,
            undo_replacement: None,
            reverted: false,
        },
    );
    sess.files_touched_count = sess.files_touched_count.saturating_add(1);
    let step = SessionStep {
        id: format!("edit-{}", uuid::Uuid::new_v4().simple()),
        call_id: None,
        step_idx: None,
        event: "StreamFileEdit".into(),
        tool_name: Some("edit_file".into()),
        summary: label,
        command_line: None,
        detail: None,
        verb: "Edited".into(),
        file_path: Some(file_path),
        line_range: None,
        start_line: None,
        added_lines: Some(added_lines),
        removed_lines: Some(removed_lines),
        unified_diff: Some(unified_diff),
        exit_code: None,
        started_at: Some(now.to_string()),
        completed_at: Some(now.to_string()),
        status: "done".into(),
        timestamp: now.to_string(),
    };
    let fg = ensure_stream_focus_group(sess, now);
    fg.steps.push(step.clone());
    sess.steps.insert(0, step);
    sess.updated_at = now.to_string();
}
