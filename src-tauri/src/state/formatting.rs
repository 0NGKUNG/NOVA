use super::normalize_path_key;
use crate::models::{
    PastCliSession, PlanStepItem, QuestionExchange, QuestionItem, SessionArtifact, SessionStep,
};
use serde_json::Value;
use std::fs;
use std::path::Path;

pub fn sanitize_custom_chat_title(raw: &str) -> Option<String> {
    let collapsed = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    let trimmed = collapsed.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(trimmed.chars().take(120).collect())
}

pub fn workspace_display_name(cwd: &str) -> String {
    let trimmed = cwd.trim().trim_end_matches(['\\', '/']);
    if trimmed.is_empty() {
        return String::new();
    }
    Path::new(trimmed)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| trimmed.to_string())
}

pub fn sort_past_cli_sessions(sessions: &mut [PastCliSession]) {
    sessions.sort_by(|a, b| {
        b.pinned
            .cmp(&a.pinned)
            .then_with(|| {
                if a.pinned && b.pinned {
                    b.pinned_at
                        .as_deref()
                        .unwrap_or("")
                        .cmp(a.pinned_at.as_deref().unwrap_or(""))
                } else {
                    std::cmp::Ordering::Equal
                }
            })
            .then_with(|| b.updated_at.cmp(&a.updated_at))
            .then_with(|| a.session_id.cmp(&b.session_id))
    });
}

pub(super) fn truncate_chars(s: &str, max_chars: usize) -> String {
    let trimmed = s.trim();
    if trimmed.chars().count() <= max_chars {
        trimmed.to_string()
    } else {
        let mut out: String = trimmed.chars().take(max_chars).collect();
        out.push('…');
        out
    }
}

fn strip_nova_prompt_wrappers(s: &str) -> String {
    let mut cur = s.trim_matches(['\n', '\r']);

    // 1. Strip structured `<NOVA_HANDOFF_CONTEXT>...</NOVA_HANDOFF_CONTEXT>` wrapper
    let trimmed_start = cur.trim_start();
    if let (Some(start), Some(end)) = (
        trimmed_start.find("<NOVA_HANDOFF_CONTEXT>"),
        trimmed_start.find("</NOVA_HANDOFF_CONTEXT>"),
    ) {
        if start == 0 && end >= start {
            cur = trimmed_start[end + "</NOVA_HANDOFF_CONTEXT>".len()..]
                .trim_start_matches([' ', '\t'])
                .trim_matches(['\n', '\r']);
        }
    }

    // 2. Strip legacy `[Context from preceding Antigravity IDE session ...]\n\n` prefix
    let trimmed_legacy = cur.trim_start();
    if trimmed_legacy.starts_with("[Context from preceding Antigravity IDE session") {
        let summary_anchor = trimmed_legacy.find("Last assistant summary:").unwrap_or(0);
        let tail = &trimmed_legacy[summary_anchor..];
        if let Some(rel_close) = tail.find("]\n\n") {
            let after = tail[rel_close + 3..].trim_matches(['\n', '\r']);
            if !after.trim().is_empty() {
                cur = after;
            }
        } else if let Some(rel_close) = tail.find("]\n") {
            let after = tail[rel_close + 2..].trim_matches(['\n', '\r']);
            if !after.trim().is_empty() {
                cur = after;
            }
        }
    }

    // 3. Clean NOVA's internal screenshot/image tool instruction suffix if present
    let mut owned = cur.to_string();
    if let Some(att_idx) = owned.rfind("\n\n[Attached Screenshot: `") {
        let suffix = &owned[att_idx + "\n\n[Attached Screenshot: `".len()..];
        if let Some((path_part, rest)) = suffix.split_once('`') {
            if rest.contains("inspect this image file") && rest.trim_end().ends_with(']') {
                let base = Path::new(path_part)
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .filter(|n| !n.is_empty())
                    .unwrap_or_else(|| "snip.png".to_string());
                owned.truncate(att_idx);
                owned.push_str(&format!("\n\n📎 Attached screenshot: `{base}`"));
            }
        }
    } else if let Some(multi_idx) =
        owned.rfind("\n\n[Attached Images — inspect each image file with read_file:\n")
    {
        let suffix = &owned[multi_idx..];
        if suffix.trim_end().ends_with(']') {
            let names: Vec<String> = suffix
                .lines()
                .filter_map(|l| {
                    let (_, after) = l.split_once('`')?;
                    let (p, _) = after.split_once('`')?;
                    Path::new(p)
                        .file_name()
                        .map(|n| format!("`{}`", n.to_string_lossy()))
                })
                .collect();
            if !names.is_empty() {
                owned.truncate(multi_idx);
                owned.push_str(&format!("\n\n📎 Attached images: {}", names.join(", ")));
            }
        }
    } else if owned.starts_with("Inspect the attached screenshot at `")
        && owned.ends_with("using read_file and fix any visual or UI issue you find.")
    {
        if let Some(rest) = owned.strip_prefix("Inspect the attached screenshot at `") {
            if let Some((path_part, _)) = rest.split_once('`') {
                let base = Path::new(path_part)
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .filter(|n| !n.is_empty())
                    .unwrap_or_else(|| "snip.png".to_string());
                owned = format!(
                    "📎 Inspect attached screenshot (`{base}`) and fix any visual or UI issue"
                );
            }
        }
    } else if owned
        .starts_with("Inspect the attached images using read_file and address what they show:\n")
    {
        let names: Vec<String> = owned
            .lines()
            .filter_map(|l| {
                let (_, after) = l.split_once('`')?;
                let (p, _) = after.split_once('`')?;
                Path::new(p)
                    .file_name()
                    .map(|n| format!("`{}`", n.to_string_lossy()))
            })
            .collect();
        if !names.is_empty() {
            owned = format!("📎 Inspect attached images ({})", names.join(", "));
        }
    }

    // 4. Fallback for pre-truncated legacy handoff strings with no trailing user prompt
    if owned.starts_with("[Context from preceding Antigravity IDE session") {
        owned = owned
            .trim_start_matches('[')
            .trim_end_matches(']')
            .replace("\nLast user request:", "\n**Last user request:**")
            .replace(" Last user request:", "\n**Last user request:**")
            .replace("\nLast assistant summary:", "\n**Last assistant summary:**")
            .replace(" Last assistant summary:", "\n**Last assistant summary:**");
    }

    owned
}

/// Strips `<USER_REQUEST>`, `<ADDITIONAL_METADATA>`, `<USER_SETTINGS_CHANGE>`, `<SYSTEM_MESSAGE>`,
/// and NOVA handoff wrappers while preserving multi-line formatting and full prompt content.
pub(super) fn clean_user_prompt(raw: &str) -> Option<String> {
    let normalized_crlf;
    let src = if raw.contains('\r') {
        normalized_crlf = raw.replace("\r\n", "\n").replace('\r', "\n");
        normalized_crlf.as_str()
    } else {
        raw
    };

    let has_image = src.contains("uploaded") && src.contains("image(s):");
    let extracted = if let (Some(start), Some(end)) =
        (src.find("<USER_REQUEST>"), src.find("</USER_REQUEST>"))
    {
        let inner_start = start + "<USER_REQUEST>".len();
        if end >= inner_start {
            &src[inner_start..end]
        } else {
            src
        }
    } else {
        let cuts = [
            src.find("<ADDITIONAL_METADATA>"),
            src.find("<USER_SETTINGS_CHANGE>"),
            src.find("<SYSTEM_MESSAGE>"),
            src.find("\n\nThe following is a <SYSTEM_MESSAGE>"),
        ];
        let cut = cuts.into_iter().flatten().min().unwrap_or(src.len());
        &src[..cut]
    };

    let stripped = strip_nova_prompt_wrappers(extracted);

    let mut lines_out: Vec<&str> = Vec::new();
    for line in stripped.lines() {
        let rtrimmed = line.trim_end();
        if rtrimmed.trim().is_empty() {
            if !lines_out.is_empty() {
                lines_out.push("");
            }
        } else {
            lines_out.push(rtrimmed);
        }
    }
    while lines_out.last().is_some_and(|l| l.is_empty()) {
        lines_out.pop();
    }
    let formatted = lines_out.join("\n");

    if formatted.is_empty() {
        if has_image {
            return Some("📎 Screenshot / media attached".to_string());
        }
        return None;
    }
    Some(truncate_chars(&formatted, 16_000))
}

pub(super) fn humanize_model_name(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.eq_ignore_ascii_case("auto") {
        return None;
    }
    if trimmed.contains(' ') || trimmed.contains('(') {
        return Some(trimmed.to_string());
    }
    let lower = trimmed.to_ascii_lowercase();
    let (base, effort_label) = if let Some(b) = lower.strip_suffix("-xhigh") {
        (b, Some("XHigh"))
    } else if let Some(b) = lower.strip_suffix("-high") {
        (b, Some("High"))
    } else if let Some(b) = lower.strip_suffix("-medium") {
        (b, Some("Med"))
    } else if let Some(b) = lower.strip_suffix("-low") {
        (b, Some("Low"))
    } else {
        (lower.as_str(), None)
    };

    let pretty_base = match base {
        "gemini-3.8-flash" => "Gemini 3.8 Flash".to_string(),
        "gemini-4-carbon" => "Gemini 4 Carbon".to_string(),
        "gemini-4-hydrogen" => "Gemini 4 Hydrogen".to_string(),
        "gemini-4-neon" => "Gemini 4 Neon".to_string(),
        "gemini-4-argon" => "Gemini 4 Argon".to_string(),
        "gemini-pro-orchestrator"
        | "gemini-pro-orchestrator-neon"
        | "gemini-pro-orchestrator-argon" => "Orchestrator".to_string(),
        "claude-sonnet-5-5" => "Claude Sonnet 5.5".to_string(),
        "claude-opus-5-5" => "Claude Opus 5.5".to_string(),
        "gpt-oss-120b" => "GPT-OSS 120B".to_string(),
        other => other
            .split('-')
            .filter(|s| !s.is_empty())
            .map(|part| {
                let mut chars = part.chars();
                match chars.next() {
                    Some(first) => format!("{}{}", first.to_ascii_uppercase(), chars.as_str()),
                    None => String::new(),
                }
            })
            .collect::<Vec<_>>()
            .join(" "),
    };

    Some(match effort_label {
        Some(eff) => format!("{pretty_base} ({eff})"),
        None => pretty_base,
    })
}

/// Unwraps protojson double-encoded string values found in `transcript.jsonl` tool_calls args.
pub(super) fn unwrap_protojson_arg(val: &Value) -> Value {
    if let Value::String(s) = val {
        let trimmed = s.trim();
        if (trimmed.starts_with('"') && trimmed.ends_with('"'))
            || (trimmed.starts_with('[') && trimmed.ends_with(']'))
            || (trimmed.starts_with('{') && trimmed.ends_with('}'))
        {
            if let Ok(parsed) = serde_json::from_str::<Value>(trimmed) {
                return parsed;
            }
        }
    }
    val.clone()
}

pub(super) fn arg_string(args: &Value, keys: &[&str]) -> Option<String> {
    for k in keys {
        if let Some(v) = args.get(*k) {
            let unwrapped = unwrap_protojson_arg(v);
            if let Some(s) = unwrapped.as_str() {
                let t = s.trim();
                if !t.is_empty() {
                    return Some(t.to_string());
                }
            } else if let Some(n) = unwrapped.as_i64() {
                return Some(n.to_string());
            } else if let Some(n) = unwrapped.as_u64() {
                return Some(n.to_string());
            }
        }
    }
    None
}

pub(super) fn extract_focus_phrase(args: &Value) -> Option<String> {
    arg_string(args, &["focus"]).map(|s| truncate_chars(&s, 140))
}

pub(super) fn extract_plan_steps(args: &Value) -> Option<Vec<PlanStepItem>> {
    let raw_steps = args.get("steps")?;
    let unwrapped = unwrap_protojson_arg(raw_steps);
    let arr = unwrapped.as_array()?;
    let mut out = Vec::with_capacity(arr.len());
    for item in arr.iter().take(14) {
        let title = item
            .get("title")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .unwrap_or_default();
        if title.is_empty() {
            continue;
        }
        let status = item
            .get("status")
            .and_then(|v| v.as_str())
            .unwrap_or("pending")
            .to_string();
        out.push(PlanStepItem {
            title: truncate_chars(title, 90),
            status,
        });
    }
    Some(out)
}

pub(super) fn extract_question_items(args: &Value) -> Option<Vec<QuestionItem>> {
    let raw_questions = args.get("questions")?;
    let unwrapped = unwrap_protojson_arg(raw_questions);
    let arr = unwrapped.as_array()?;
    let mut out = Vec::with_capacity(arr.len());
    for item in arr.iter().take(12) {
        let question = item
            .get("question")
            .or_else(|| item.get("header"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .unwrap_or_default();
        if question.is_empty() {
            continue;
        }
        let options: Vec<String> = item
            .get("options")
            .map(unwrap_protojson_arg)
            .and_then(|v| v.as_array().cloned())
            .unwrap_or_default()
            .into_iter()
            .filter_map(|opt| {
                if let Some(s) = opt.as_str() {
                    let t = s.trim();
                    (!t.is_empty()).then(|| t.to_string())
                } else if let Some(lbl) = opt.get("label").and_then(|v| v.as_str()) {
                    let t = lbl.trim();
                    (!t.is_empty()).then(|| t.to_string())
                } else {
                    None
                }
            })
            .take(12)
            .collect();
        let is_multi_select = item
            .get("is_multi_select")
            .or_else(|| item.get("isMultiSelect"))
            .or_else(|| item.get("multiSelect"))
            .map(unwrap_protojson_arg)
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        out.push(QuestionItem {
            question: truncate_chars(question, 400),
            options,
            is_multi_select,
        });
    }
    (!out.is_empty()).then_some(out)
}

pub(super) fn parse_question_result_answers(
    content: &str,
    question_count: usize,
) -> (Vec<String>, bool) {
    let mut answers = vec![String::new(); question_count.max(1)];
    let mut found_numbered = false;
    let mut skipped = false;

    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with("Created At:") || line.starts_with("Completed At:") {
            continue;
        }
        let lower = line.to_ascii_lowercase();
        if lower.contains("user skipped")
            || lower.contains("skipped the question")
            || lower == "skipped"
        {
            skipped = true;
        }
        if let Some(rest) = line.strip_prefix('A') {
            if let Some((num_part, ans_part)) = rest.split_once(':') {
                if let Ok(idx1) = num_part.trim().parse::<usize>() {
                    if idx1 >= 1 && idx1 <= answers.len() {
                        answers[idx1 - 1] = ans_part.trim().to_string();
                        found_numbered = true;
                    }
                }
            }
        }
    }

    if !found_numbered && !skipped && content.to_ascii_lowercase().contains("skipped") {
        skipped = true;
    }

    (answers, skipped)
}

pub(super) fn extract_artifact_metadata(
    tool_name: &str,
    args: &Value,
    target_file: Option<&str>,
    timestamp: &str,
) -> Option<SessionArtifact> {
    if !matches!(
        tool_name,
        "write_file" | "edit_file" | "write_to_file" | "replace_file_content" | "Write" | "Edit"
    ) {
        return None;
    }
    let meta_raw = args
        .get("ArtifactMetadata")
        .or_else(|| args.get("artifactMetadata"))?;
    let meta = unwrap_protojson_arg(meta_raw);
    if !meta.is_object() {
        return None;
    }

    let fp = target_file
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| arg_string(args, &["Path", "TargetFile", "file_path"]))?;
    let file_name = Path::new(&fp)
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| fp.clone());

    let summary = meta
        .get("Summary")
        .or_else(|| meta.get("summary"))
        .map(unwrap_protojson_arg)
        .and_then(|v| v.as_str().map(str::to_string))
        .map(|s| s.trim().to_string())
        .unwrap_or_default();
    let user_facing = meta
        .get("UserFacing")
        .or_else(|| meta.get("userFacing"))
        .map(unwrap_protojson_arg)
        .and_then(|v| v.as_bool())
        .unwrap_or(true);
    let request_feedback = meta
        .get("RequestFeedback")
        .or_else(|| meta.get("requestFeedback"))
        .map(unwrap_protojson_arg)
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    if !user_facing && !request_feedback && summary.is_empty() {
        return None;
    }

    Some(SessionArtifact {
        path: fp,
        file_name,
        summary: truncate_chars(&summary, 1200),
        user_facing,
        request_feedback,
        updated_at: timestamp.to_string(),
    })
}

pub(super) fn upsert_session_artifact(dst: &mut Vec<SessionArtifact>, incoming: SessionArtifact) {
    let norm = normalize_path_key(&incoming.path);
    if let Some(existing) = dst.iter_mut().find(|a| normalize_path_key(&a.path) == norm) {
        if !incoming.summary.is_empty() {
            existing.summary = incoming.summary;
        }
        existing.user_facing = incoming.user_facing;
        existing.request_feedback = incoming.request_feedback;
        existing.updated_at = incoming.updated_at;
    } else {
        dst.push(incoming);
    }
}

pub(super) fn merge_question_exchange(
    dst: &mut Vec<QuestionExchange>,
    incoming: QuestionExchange,
) {
    if let Some(existing) = dst.iter_mut().find(|q| q.questions == incoming.questions) {
        let existing_has_ans =
            existing.answers.iter().any(|a| !a.trim().is_empty()) || existing.skipped;
        let incoming_has_ans =
            incoming.answers.iter().any(|a| !a.trim().is_empty()) || incoming.skipped;
        if incoming_has_ans && !existing_has_ans {
            existing.answers = incoming.answers;
            existing.skipped = incoming.skipped;
            existing.timestamp = incoming.timestamp;
        }
    } else {
        dst.push(incoming);
    }
}

#[derive(Debug, Clone)]
pub(super) struct FormattedStepMeta {
    pub(super) verb: String,
    pub(super) summary: String,
    pub(super) command_line: Option<String>,
    pub(super) detail: Option<String>,
    pub(super) file_path: Option<String>,
    pub(super) line_range: Option<String>,
    pub(super) start_line: Option<u32>,
}

pub fn detect_git_branch_for_dir(workspace: &str) -> Option<String> {
    if workspace.trim().is_empty() {
        return None;
    }
    let mut cur = Some(Path::new(workspace));
    while let Some(dir) = cur {
        let dot_git = dir.join(".git");
        let head_path = if dot_git.is_dir() {
            Some(dot_git.join("HEAD"))
        } else if dot_git.is_file() {
            fs::read_to_string(&dot_git).ok().and_then(|gitfile| {
                gitfile
                    .lines()
                    .find_map(|line| line.trim().strip_prefix("gitdir:"))
                    .map(|raw| {
                        let p = Path::new(raw.trim());
                        let gitdir = if p.is_absolute() {
                            p.to_path_buf()
                        } else {
                            dir.join(p)
                        };
                        gitdir.join("HEAD")
                    })
            })
        } else {
            None
        };
        if let Some(head) = head_path {
            if let Ok(contents) = fs::read_to_string(&head) {
                let trimmed = contents.trim();
                if let Some(rest) = trimmed.strip_prefix("ref: refs/heads/") {
                    return Some(rest.to_string());
                }
                if trimmed.len() >= 7 {
                    return Some(trimmed[..7].to_string());
                }
            }
        }
        cur = dir.parent();
    }
    None
}

/// Formats structured IDE action rows (`Analyzed`, `Edited`, `Created`, `Ran`, `Searched`)
/// and filters out meta-tools (`update_focus`, `update_steps`).
pub(super) fn format_tool_step(
    tool_name: &str,
    args: &Value,
    cmd_line: Option<&str>,
    target_file: Option<&str>,
) -> Option<FormattedStepMeta> {
    if tool_name.is_empty() {
        return None;
    }
    if matches!(tool_name, "update_focus" | "update_steps" | "TodoWrite") {
        return None;
    }

    let file_basename = |fp: &str| -> String {
        Path::new(fp)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| fp.to_string())
    };

    match tool_name {
        "run_command" | "Bash" => {
            let summary_hint = arg_string(args, &["toolSummary", "description"]);
            let raw_cmd = cmd_line
                .map(|s| s.to_string())
                .or_else(|| arg_string(args, &["CommandLine", "command", "cmd"]));
            let full_cmd = raw_cmd
                .as_deref()
                .map(str::trim)
                .filter(|c| !c.is_empty())
                .map(|c| truncate_chars(c, 480));
            let first_line_cmd = raw_cmd
                .as_deref()
                .and_then(|c| c.lines().map(str::trim).find(|l| !l.is_empty()))
                .map(|l| truncate_chars(l, 140));

            let summary = summary_hint
                .or_else(|| first_line_cmd.clone())
                .unwrap_or_else(|| "terminal command".to_string());
            Some(FormattedStepMeta {
                verb: "Ran".to_string(),
                summary,
                command_line: full_cmd,
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        "read_file" | "view_file" | "Read" => {
            let fp = target_file
                .map(|s| s.to_string())
                .or_else(|| arg_string(args, &["Path", "file_path", "AbsolutePath"]))
                .unwrap_or_default();
            let base = file_basename(&fp);
            let s_str = arg_string(args, &["StartLine", "offset"]);
            let e_str = arg_string(args, &["EndLine", "limit"]);
            let start_line = s_str.as_deref().and_then(|s| s.parse::<u32>().ok());
            let line_range = match (s_str, e_str) {
                (Some(s), Some(e)) => Some(format!("#L{s}-{e}")),
                (Some(s), None) => Some(format!("#L{s}")),
                _ => None,
            };
            Some(FormattedStepMeta {
                verb: "Analyzed".to_string(),
                summary: base,
                command_line: None,
                detail: None,
                file_path: if fp.is_empty() { None } else { Some(fp) },
                line_range,
                start_line,
            })
        }
        "edit_file"
        | "replace_file_content"
        | "multi_replace_file_content"
        | "Edit"
        | "MultiEdit" => {
            let fp = target_file
                .map(|s| s.to_string())
                .or_else(|| arg_string(args, &["Path", "TargetFile", "file_path"]))
                .unwrap_or_default();
            Some(FormattedStepMeta {
                verb: "Edited".to_string(),
                summary: file_basename(&fp),
                command_line: None,
                detail: None,
                file_path: if fp.is_empty() { None } else { Some(fp) },
                line_range: None,
                start_line: None,
            })
        }
        "write_file" | "write_to_file" | "Write" => {
            let fp = target_file
                .map(|s| s.to_string())
                .or_else(|| arg_string(args, &["Path", "TargetFile", "file_path"]))
                .unwrap_or_default();
            Some(FormattedStepMeta {
                verb: "Created".to_string(),
                summary: file_basename(&fp),
                command_line: None,
                detail: None,
                file_path: if fp.is_empty() { None } else { Some(fp) },
                line_range: None,
                start_line: None,
            })
        }
        "search_web" | "WebSearch" => {
            let q = arg_string(args, &["query"]).unwrap_or_else(|| "web".into());
            Some(FormattedStepMeta {
                verb: "Searched".to_string(),
                summary: format!("web: {}", truncate_chars(&q, 72)),
                command_line: Some(truncate_chars(&q, 240)),
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        "grep_search" | "find_by_name" | "Grep" | "Glob" | "list_dir" => {
            let q = arg_string(args, &["Query", "Pattern", "pattern", "DirectoryPath"])
                .unwrap_or_else(|| "workspace".into());
            Some(FormattedStepMeta {
                verb: "Searched".to_string(),
                summary: truncate_chars(&q, 72),
                command_line: Some(truncate_chars(&q, 240)),
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        "invoke_subagent" | "Task" | "swarm" => {
            let role = arg_string(args, &["Role", "description", "TypeName", "name"])
                .unwrap_or_else(|| "Worker".into());
            Some(FormattedStepMeta {
                verb: "Subagent".to_string(),
                summary: truncate_chars(&role, 64),
                command_line: None,
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        "manage_task" => {
            let act = arg_string(args, &["Action"]).unwrap_or_else(|| "check".into());
            Some(FormattedStepMeta {
                verb: "Task".to_string(),
                summary: format!("background: {act}"),
                command_line: None,
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        "ask_question" | "AskUserQuestion" => {
            let summary = extract_question_items(args)
                .and_then(|qs| qs.first().map(|q| truncate_chars(&q.question, 72)))
                .unwrap_or_else(|| "Question for user".into());
            Some(FormattedStepMeta {
                verb: "Asked".to_string(),
                summary,
                command_line: None,
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        other => Some(FormattedStepMeta {
            verb: "Called".to_string(),
            summary: other.replace('_', " "),
            command_line: None,
            detail: None,
            file_path: None,
            line_range: None,
            start_line: None,
        }),
    }
}

pub(super) fn auto_summarize_group_steps(steps: &[SessionStep]) -> String {
    let mut has_read = false;
    let mut has_edit = false;
    let mut has_cmd = false;
    let mut has_sub = false;
    for st in steps {
        match st.verb.as_str() {
            "Analyzed" | "Searched" => has_read = true,
            "Edited" | "Created" => has_edit = true,
            "Ran" => has_cmd = true,
            "Subagent" => has_sub = true,
            _ => {}
        }
    }
    let mut parts = Vec::new();
    if has_read {
        parts.push("explored files");
    }
    if has_edit {
        parts.push("edited files");
    }
    if has_cmd {
        parts.push("ran commands");
    }
    if has_sub {
        parts.push("ran subagents");
    }
    if parts.is_empty() {
        return steps
            .last()
            .map(|s| format!("{} {}", s.verb, s.summary))
            .unwrap_or_else(|| "Working…".to_string());
    }
    let mut joined = parts.join(", ");
    if let Some(first) = joined.get_mut(0..1) {
        first.make_ascii_uppercase();
    }
    joined
}

pub(super) fn extract_latest_thinking_paragraph(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(truncate_chars(trimmed, 2_400))
}

pub(super) fn diff_timestamps_ms(start_rfc3339: &str, end_rfc3339: &str) -> Option<u64> {
    let s = chrono::DateTime::parse_from_rfc3339(start_rfc3339).ok()?;
    let e = chrono::DateTime::parse_from_rfc3339(end_rfc3339).ok()?;
    let ms = (e - s).num_milliseconds();
    (ms >= 0).then_some(ms as u64)
}

pub(super) fn clean_assistant_output(raw: &str) -> Option<String> {
    let without_sys = raw
        .find("\n\nThe following is a <SYSTEM_MESSAGE>")
        .map(|i| &raw[..i])
        .unwrap_or(raw);
    let without_trunc = without_sys
        .find("\n<truncated ")
        .map(|i| &without_sys[..i])
        .unwrap_or(without_sys)
        .trim();
    if without_trunc.is_empty() {
        None
    } else {
        Some(truncate_chars(without_trunc, 8_500))
    }
}
