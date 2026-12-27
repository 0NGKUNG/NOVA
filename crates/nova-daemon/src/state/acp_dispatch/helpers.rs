use super::*;

pub(super) fn image_mime_for_path(path: &Path) -> &'static str {
    match path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .as_deref()
    {
        Some("jpg") | Some("jpeg") => "image/jpeg",
        Some("webp") => "image/webp",
        Some("gif") => "image/gif",
        _ => "image/png",
    }
}

pub(super) fn build_acp_prompt_blocks(
    prompt: &str,
    images: &[PathBuf],
    supports_images: bool,
) -> Vec<Value> {
    let mut blocks: Vec<Value> = Vec::new();
    let mut fallback_paths: Vec<String> = Vec::new();

    if supports_images {
        for path in images {
            if let Ok(bytes) = fs::read(path) {
                let encoded = base64::engine::general_purpose::STANDARD.encode(bytes);
                blocks.push(json!({
                    "type": "image",
                    "mimeType": image_mime_for_path(path),
                    "data": encoded
                }));
            } else {
                fallback_paths.push(path.to_string_lossy().to_string());
            }
        }
    } else {
        for path in images {
            fallback_paths.push(path.to_string_lossy().to_string());
        }
    }

    let base = prompt.trim();
    let final_text = if fallback_paths.is_empty() {
        if base.is_empty() && !blocks.is_empty() {
            "Inspect the attached image(s) and address what they show.".to_string()
        } else {
            base.to_string()
        }
    } else {
        let bullets = fallback_paths
            .iter()
            .map(|p| format!("- `{p}`"))
            .collect::<Vec<_>>()
            .join("\n");
        if base.is_empty() {
            format!("Inspect the attached images using read_file and address what they show:\n{bullets}")
        } else {
            format!(
                "{base}\n\n[Attached Images — inspect each image file with read_file:\n{bullets}]"
            )
        }
    };

    if !final_text.is_empty() {
        blocks.insert(0, json!({ "type": "text", "text": final_text }));
    }
    blocks
}

pub(super) fn normalize_acp_step_status(status: &str) -> &'static str {
    match status.to_ascii_lowercase().as_str() {
        "completed" | "done" | "ok" => "done",
        "failed" | "error" | "cancelled" | "denied" => "error",
        "pending" | "waiting" => "waiting",
        _ => "running",
    }
}

pub(super) fn apply_acp_diffs(
    sess: &mut AgentSession,
    diffs: &[AcpDiffEntry],
    now: &str,
) -> Option<(usize, usize, String)> {
    let mut primary: Option<(usize, usize, String)> = None;
    for d in diffs {
        let rendered = render_line_diff(&d.path, d.old_text.as_deref().unwrap_or(""), &d.new_text);
        if primary.is_none() {
            primary = Some((
                rendered.added_lines,
                rendered.removed_lines,
                rendered.unified_diff.clone(),
            ));
        }
        let norm_path = normalize_path_key(&d.path);
        let trimmed = rendered.unified_diff.trim();
        let dup = sess.diffs.iter_mut().find(|existing| {
            !existing.reverted
                && normalize_path_key(&existing.file_path) == norm_path
                && existing.unified_diff.trim() == trimmed
        });
        if let Some(existing) = dup {
            existing.timestamp = now.to_string();
        } else {
            sess.files_touched_count = sess.files_touched_count.saturating_add(1);
            sess.diffs.insert(
                0,
                FileDiffPreview {
                    file_path: d.path.clone(),
                    added_lines: rendered.added_lines,
                    removed_lines: rendered.removed_lines,
                    unified_diff: rendered.unified_diff,
                    timestamp: now.to_string(),
                    start_line: rendered.start_line,
                    undo_target: d.old_text.clone(),
                    undo_replacement: Some(d.new_text.clone()),
                    reverted: false,
                },
            );
            sess.diffs.truncate(60);
        }
    }
    primary
}

pub(super) fn ensure_acp_focus_group<'a>(
    sess: &'a mut AgentSession,
    now: &str,
) -> &'a mut FocusGroup {
    let need_new = sess
        .focus_groups
        .last()
        .is_none_or(|g| g.ended_at.is_some());
    if need_new {
        let title = sess
            .current_focus
            .clone()
            .unwrap_or_else(|| "Working…".to_string());
        let explicit = sess.current_focus.is_some();
        sess.focus_groups.push(FocusGroup {
            id: uuid::Uuid::new_v4().to_string(),
            title,
            explicit_focus: explicit,
            pre_text: None,
            thinking: None,
            thinking_duration_ms: None,
            thinking_tokens: None,
            started_at: now.to_string(),
            ended_at: None,
            steps: Vec::new(),
        });
    }
    sess.focus_groups
        .last_mut()
        .expect("focus group just ensured")
}
