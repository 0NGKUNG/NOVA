pub mod acp_dispatch;
pub mod dispatch;
pub mod embed;
pub mod rewind;

pub use acp_dispatch::{AcpSessionWorker, ApprovalWaiter};
pub use dispatch::{DispatchPromptParams, WarmAgyWorker};
pub use embed::{inject_nova_embed_runtime, normalize_embed_file_path, EmbedTicketEntry};

use crate::agents::{build_agent_descriptors, AgentProvider};
use crate::agy_hooks::{
    inspect_antigravity_hooks, nova_data_dir, read_antigravity_app_permission_preset,
};
use crate::models::{
    AgentSession, AgyHookStatus, ApprovalRule, ChatHistoryMeta, FileDiffPreview, FocusGroup,
    HookRelayResponse, NormalizedHookEnvelope, NovaSettings, NovaSnapshot, PastCliSession,
    PendingApproval, PendingQuestion, PlanStepItem, QuestionExchange, QuestionItem,
    SessionArtifact, SessionStep, SessionTurn, SubagentNode, WorkspaceEntry,
};
use crate::risk::{assess_tool_risk, build_file_diff_preview};
use crate::system_tools::{discover_recent_workspaces, kill_owned_child_tree};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{broadcast, oneshot};

pub const CORE_PORT: u16 = 47920;

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct PersistedStore {
    #[serde(default)]
    settings: NovaSettings,
    #[serde(default)]
    approval_rules: Vec<ApprovalRule>,
    #[serde(default)]
    chat_metadata: std::collections::BTreeMap<String, ChatHistoryMeta>,
}

pub struct InnerState {
    pub settings: NovaSettings,
    pub sessions: Vec<AgentSession>,
    pub pending_approvals: Vec<PendingApproval>,
    pub pending_questions: Vec<PendingQuestion>,
    pub approval_waiters: HashMap<String, ApprovalWaiter>,
    pub question_waiters: HashMap<String, oneshot::Sender<HookRelayResponse>>,
    pub pending_tool_diffs: HashMap<String, FileDiffPreview>,
    pub bg_pids: HashMap<String, u32>,
    pub warm_workers: HashMap<String, WarmAgyWorker>,
    pub acp_workers: HashMap<String, AcpSessionWorker>,
    pub pending_id_aliases: HashMap<String, String>,
    pub embed_tickets: HashMap<String, EmbedTicketEntry>,
    pub approval_rules: Vec<ApprovalRule>,
    pub chat_metadata: std::collections::BTreeMap<String, ChatHistoryMeta>,
    pub ipc_token: String,
}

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

#[derive(Default)]
struct SnapshotCache {
    agy_hooks: Option<(bool, AgyHookStatus, Instant)>,
    recent_workspaces: Option<(Vec<String>, Vec<WorkspaceEntry>, Instant)>,
}

pub type UiLivenessFn = Arc<dyn Fn() -> oneshot::Receiver<()> + Send + Sync>;

#[derive(Clone)]
pub struct AppCore {
    pub inner: Arc<Mutex<InnerState>>,
    pub events_tx: broadcast::Sender<Value>,
    pub ui_liveness: Arc<Mutex<Option<UiLivenessFn>>>,
    snapshot_cache: Arc<Mutex<SnapshotCache>>,
}

fn ensure_token_file(filename: &str) -> String {
    let path = nova_data_dir().join(filename);
    if let Ok(existing) = fs::read_to_string(&path) {
        let t = existing.trim();
        if t.len() >= 32 && t.chars().all(|c| c.is_ascii_hexdigit()) {
            return t.to_string();
        }
    }
    let token = format!(
        "{}{}",
        uuid::Uuid::new_v4().simple(),
        uuid::Uuid::new_v4().simple()
    );
    let _ = fs::write(&path, &token);
    token
}

fn truncate_chars(s: &str, max_chars: usize) -> String {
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
fn clean_user_prompt(raw: &str) -> Option<String> {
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

fn humanize_model_name(raw: &str) -> Option<String> {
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
fn unwrap_protojson_arg(val: &Value) -> Value {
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

fn arg_string(args: &Value, keys: &[&str]) -> Option<String> {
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

fn extract_focus_phrase(args: &Value) -> Option<String> {
    arg_string(args, &["focus"]).map(|s| truncate_chars(&s, 140))
}

fn extract_plan_steps(args: &Value) -> Option<Vec<PlanStepItem>> {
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

fn extract_question_items(args: &Value) -> Option<Vec<QuestionItem>> {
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

fn parse_question_result_answers(content: &str, question_count: usize) -> (Vec<String>, bool) {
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

    if !found_numbered && !skipped {
        // Check if denied-hook reason carried embedded `A1:` lines or plain fallback
        if content.to_ascii_lowercase().contains("skipped") {
            skipped = true;
        }
    }

    (answers, skipped)
}

fn extract_artifact_metadata(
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

fn upsert_session_artifact(dst: &mut Vec<SessionArtifact>, incoming: SessionArtifact) {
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

fn merge_question_exchange(dst: &mut Vec<QuestionExchange>, incoming: QuestionExchange) {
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
struct FormattedStepMeta {
    verb: String,
    summary: String,
    detail: Option<String>,
    file_path: Option<String>,
    line_range: Option<String>,
    start_line: Option<u32>,
}

fn detect_git_branch_for_dir(workspace: &str) -> Option<String> {
    if workspace.trim().is_empty() {
        return None;
    }
    let mut cur = Some(Path::new(workspace));
    while let Some(dir) = cur {
        let head = dir.join(".git").join("HEAD");
        if let Ok(contents) = fs::read_to_string(&head) {
            let trimmed = contents.trim();
            if let Some(rest) = trimmed.strip_prefix("ref: refs/heads/") {
                return Some(rest.to_string());
            }
            if trimmed.len() >= 7 {
                return Some(trimmed[..7].to_string());
            }
        }
        cur = dir.parent();
    }
    None
}

/// Formats structured IDE action rows (`Analyzed`, `Edited`, `Created`, `Ran`, `Searched`)
/// and filters out meta-tools (`update_focus`, `update_steps`).
fn format_tool_step(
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
            let first_line_cmd = raw_cmd
                .as_deref()
                .and_then(|c| c.lines().map(str::trim).find(|l| !l.is_empty()))
                .map(|l| truncate_chars(l, 96));

            let (summary, detail) = match (summary_hint, first_line_cmd) {
                (Some(sum), Some(cmd)) => (sum, Some(cmd)),
                (Some(sum), None) => (sum, None),
                (None, Some(cmd)) => (cmd, None),
                (None, None) => ("terminal command".to_string(), None),
            };
            Some(FormattedStepMeta {
                verb: "Ran".to_string(),
                summary,
                detail,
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
                detail: None,
                file_path: None,
                line_range: None,
                start_line: None,
            })
        }
        other => Some(FormattedStepMeta {
            verb: "Called".to_string(),
            summary: other.replace('_', " "),
            detail: None,
            file_path: None,
            line_range: None,
            start_line: None,
        }),
    }
}

fn discover_transcript_path(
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

fn is_antigravity_cli_transcript(path: &str) -> bool {
    path.replace('\\', "/")
        .to_ascii_lowercase()
        .contains("/.gemini/antigravity-cli/")
}

fn is_antigravity_app_transcript(path: &str) -> bool {
    let normalized = path.replace('\\', "/").to_ascii_lowercase();
    normalized.contains("/.gemini/antigravity/")
        && !normalized.contains("/.gemini/antigravity-cli/")
}

fn is_nova_cli_session_origin(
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

fn is_cli_hook_event(env: &NormalizedHookEnvelope, transcript_path: Option<&str>) -> bool {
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
            name.eq_ignore_ascii_case("agy.exe")
                || name.eq_ignore_ascii_case("agy")
                || name.eq_ignore_ascii_case("codex.exe")
                || name.eq_ignore_ascii_case("codex")
                || name.eq_ignore_ascii_case("claude.exe")
                || name.eq_ignore_ascii_case("claude")
        })
}

fn hook_cli_provider(agent: &str) -> AgentProvider {
    if agent.eq_ignore_ascii_case("codex") {
        AgentProvider::CodexCli
    } else if agent.eq_ignore_ascii_case("claude") || agent.eq_ignore_ascii_case("claude_code") {
        AgentProvider::ClaudeCli
    } else {
        AgentProvider::Agy
    }
}

#[derive(Default, Debug)]
struct TranscriptInsights {
    has_explicit_turn: bool,
    user_prompt: Option<String>,
    model_name: Option<String>,
    latest_thinking: Option<String>,
    latest_output: Option<String>,
    mid_process_note: Option<String>,
    current_focus: Option<String>,
    plan_steps: Option<Vec<PlanStepItem>>,
    focus_groups: Vec<FocusGroup>,
    diffs: Vec<FileDiffPreview>,
    question_exchanges: Vec<QuestionExchange>,
    artifacts: Vec<SessionArtifact>,
    turns: Vec<SessionTurn>,
}

fn auto_summarize_group_steps(steps: &[SessionStep]) -> String {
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

fn hook_completion_sound(
    cli_hook_event: bool,
    app_completion_sound_enabled: bool,
) -> Option<&'static str> {
    (cli_hook_event || app_completion_sound_enabled).then_some("ready")
}

fn extract_latest_thinking_paragraph(raw: &str) -> Option<String> {
    let paragraphs: Vec<&str> = raw
        .split("\n\n")
        .map(str::trim)
        .filter(|p| !p.is_empty())
        .collect();
    let chosen = paragraphs.last().copied().unwrap_or_else(|| raw.trim());
    let clean = chosen
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join(" ");
    if clean.is_empty() {
        None
    } else {
        Some(truncate_chars(&clean, 380))
    }
}

fn clean_assistant_output(raw: &str) -> Option<String> {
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

fn read_untruncated_raw_step_content(compact_path: &Path, step_index: u64) -> Option<String> {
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

fn read_untruncated_step_content(compact_path: &Path, step_index: u64) -> Option<String> {
    read_untruncated_raw_step_content(compact_path, step_index)
        .and_then(|s| clean_assistant_output(&s))
}

/// Fast tail-reader (~0.3 ms) that extracts live Thinking, Focus, Checklist Steps, and Output
/// from the last 192 KB of Antigravity's `transcript.jsonl`.
fn read_transcript_insights(path_str: &str) -> Option<TranscriptInsights> {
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
    let mut awaiting_question: Option<(Vec<QuestionItem>, String)> = None;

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
            if let Some((q_items, q_ts)) = awaiting_question.take() {
                let raw_c = obj
                    .get("content")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default();
                let (answers, skipped) = parse_question_result_answers(raw_c, q_items.len());
                let ts = obj
                    .get("created_at")
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                    .map(|s| s.to_string())
                    .unwrap_or(q_ts);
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
            if let Some(th) = obj.get("thinking").and_then(|v| v.as_str()) {
                if let Some(clean_th) = extract_latest_thinking_paragraph(th) {
                    out.latest_thinking = Some(clean_th.clone());
                    if let Some(cur) = current_turn.as_mut() {
                        cur.thinking = Some(clean_th);
                    }
                }
            }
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
                                started_at: step_ts.clone(),
                                ended_at: None,
                                steps: Vec::new(),
                            });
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

                        // If the agent wrote new mid-turn prose before this tool call and the last group
                        // already ran steps, start a fresh group so prose stays interleaved in order!
                        if pending_pre_text.is_some() {
                            if let Some(prev) = out.focus_groups.last_mut() {
                                if !prev.steps.is_empty() && prev.ended_at.is_none() {
                                    prev.ended_at = Some(step_ts.clone());
                                }
                            }
                        }

                        let need_new = out.focus_groups.last().is_none_or(|g| g.ended_at.is_some());
                        if need_new {
                            out.focus_groups.push(FocusGroup {
                                id: format!("fg-{}", out.focus_groups.len() + 1),
                                title: out
                                    .current_focus
                                    .clone()
                                    .unwrap_or_else(|| "Working…".to_string()),
                                explicit_focus: out.current_focus.is_some(),
                                pre_text: pending_pre_text.take(),
                                started_at: step_ts.clone(),
                                ended_at: None,
                                steps: Vec::new(),
                            });
                        } else if let Some(pt) = pending_pre_text.take() {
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
                        if let Some(grp) = out.focus_groups.last_mut() {
                            grp.steps.push(SessionStep {
                                id: call_id.clone().unwrap_or_else(|| {
                                    format!("tr-{}-{}", grp.id, grp.steps.len())
                                }),
                                call_id,
                                step_idx: None,
                                event: "Transcript".to_string(),
                                tool_name: Some(name.to_string()),
                                summary: meta.summary,
                                detail: meta.detail,
                                verb: meta.verb,
                                file_path: meta.file_path,
                                line_range: meta.line_range,
                                start_line: step_start_line,
                                added_lines: step_added,
                                removed_lines: step_removed,
                                unified_diff: step_unified_diff,
                                status: "done".to_string(),
                                timestamp: step_ts.clone(),
                            });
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

fn normalize_path_key(p: &str) -> String {
    p.replace('\\', "/")
        .trim_end_matches('/')
        .to_ascii_lowercase()
}

fn steps_represent_same_action(a: &SessionStep, b: &SessionStep) -> bool {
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

fn step_matches_meta(st: &SessionStep, tool_name: &str, meta: &FormattedStepMeta) -> bool {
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

fn merge_step_into_vec(dst: &mut Vec<SessionStep>, incoming: SessionStep) {
    // 1. Exact call_id match -> update in-place
    if let Some(ref cid) = incoming.call_id {
        if let Some(existing) = dst.iter_mut().find(|s| s.call_id.as_ref() == Some(cid)) {
            if incoming.event != "Transcript" {
                existing.event = incoming.event;
                existing.status = incoming.status;
                existing.timestamp = incoming.timestamp;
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
fn dedup_and_merge_focus_groups(groups: &mut Vec<FocusGroup>) {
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

        // Do not merge across a new mid-turn prose block once `prev` already has steps,
        // so chronological interleaving (`steps -> AI prose -> next steps`) stays intact.
        let should_merge_with_prev = merged.last().is_some_and(|prev| {
            let can_combine = prev.steps.is_empty() || grp.pre_text.is_none();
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
fn dedup_session_diffs(diffs: &mut Vec<FileDiffPreview>) {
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
fn snapshot_logs_into_latest_turn(sess: &mut AgentSession) {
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

fn apply_insights_to_session(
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
    if ins.latest_output.is_some() || !sess.bg_running {
        if sess.latest_output != ins.latest_output {
            sess.latest_output = ins.latest_output;
            changed = true;
        }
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

impl AppCore {
    pub fn new() -> Self {
        let data_dir = nova_data_dir();
        let store_path = data_dir.join("state.json");

        let persisted: PersistedStore = fs::read_to_string(&store_path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();

        let ipc_token = ensure_token_file("ipc.token");
        let (events_tx, _) = broadcast::channel(128);

        let core = Self {
            inner: Arc::new(Mutex::new(InnerState {
                settings: persisted.settings,
                sessions: Vec::new(),
                pending_approvals: Vec::new(),
                pending_questions: Vec::new(),
                approval_waiters: HashMap::new(),
                question_waiters: HashMap::new(),
                pending_tool_diffs: HashMap::new(),
                bg_pids: HashMap::new(),
                warm_workers: HashMap::new(),
                acp_workers: HashMap::new(),
                pending_id_aliases: HashMap::new(),
                embed_tickets: HashMap::new(),
                approval_rules: persisted.approval_rules,
                chat_metadata: persisted.chat_metadata,
                ipc_token,
            })),
            events_tx,
            ui_liveness: Arc::new(Mutex::new(None)),
            snapshot_cache: Arc::new(Mutex::new(SnapshotCache::default())),
        };

        core.persist();
        core
    }

    pub fn invalidate_hooks_cache(&self) {
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.agy_hooks = None;
        }
    }

    fn cached_agy_hooks(&self, approve_in_island: bool) -> AgyHookStatus {
        let now = Instant::now();
        if let Ok(cache) = self.snapshot_cache.lock() {
            if let Some((flag, ref status, ts)) = cache.agy_hooks {
                if flag == approve_in_island && now.duration_since(ts) < Duration::from_secs(6) {
                    return status.clone();
                }
            }
        }
        let fresh = inspect_antigravity_hooks(approve_in_island);
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.agy_hooks = Some((approve_in_island, fresh.clone(), now));
        }
        fresh
    }

    fn cached_recent_workspaces(&self, active_paths: &[String]) -> Vec<WorkspaceEntry> {
        let now = Instant::now();
        if let Ok(cache) = self.snapshot_cache.lock() {
            if let Some((ref prev_paths, ref entries, ts)) = cache.recent_workspaces {
                if prev_paths.as_slice() == active_paths
                    && now.duration_since(ts) < Duration::from_secs(15)
                {
                    return entries.clone();
                }
            }
        }
        let fresh = discover_recent_workspaces(active_paths);
        if let Ok(mut cache) = self.snapshot_cache.lock() {
            cache.recent_workspaces = Some((active_paths.to_vec(), fresh.clone(), now));
        }
        fresh
    }

    pub fn persist(&self) {
        let store = {
            let guard = self.inner.lock().unwrap();
            PersistedStore {
                settings: guard.settings.clone(),
                approval_rules: guard.approval_rules.clone(),
                chat_metadata: guard.chat_metadata.clone(),
            }
        };
        if let Ok(raw) = serde_json::to_string_pretty(&store) {
            let tmp = nova_data_dir().join("state.json.tmp");
            let dst = nova_data_dir().join("state.json");
            if fs::write(&tmp, raw).is_ok() {
                let _ = fs::rename(&tmp, &dst);
            }
        }
    }

    /// Updates persisted user metadata (custom title / pin state) for a saved or active chat session,
    /// syncing any matching open tab immediately.
    pub fn update_chat_metadata(
        &self,
        session_id: &str,
        custom_title: Option<&str>,
        pinned: Option<bool>,
    ) -> Result<ChatHistoryMeta, String> {
        let sid = session_id.trim();
        if sid.is_empty() {
            return Err("Session ID is required".into());
        }
        let now = chrono::Utc::now().to_rfc3339();
        let updated = {
            let mut g = self.inner.lock().unwrap();
            let canonical_id = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == sid || s.cli_conversation_id.as_deref() == Some(sid))
                .and_then(|s| s.cli_conversation_id.clone())
                .unwrap_or_else(|| sid.to_string());

            let mut meta = g
                .chat_metadata
                .get(&canonical_id)
                .or_else(|| g.chat_metadata.get(sid))
                .cloned()
                .unwrap_or_default();

            if let Some(raw_title) = custom_title {
                meta.custom_title = sanitize_custom_chat_title(raw_title);
            }
            if let Some(want_pin) = pinned {
                meta.pinned = want_pin;
                if want_pin {
                    if meta.pinned_at.is_none() {
                        meta.pinned_at = Some(now);
                    }
                } else {
                    meta.pinned_at = None;
                }
            }

            if canonical_id != sid {
                g.chat_metadata.remove(sid);
            }
            if meta.custom_title.is_none() && !meta.pinned {
                g.chat_metadata.remove(&canonical_id);
            } else {
                g.chat_metadata.insert(canonical_id.clone(), meta.clone());
            }

            for sess in &mut g.sessions {
                if sess.conversation_id == sid
                    || sess.conversation_id == canonical_id
                    || sess.cli_conversation_id.as_deref() == Some(sid)
                    || sess.cli_conversation_id.as_deref() == Some(canonical_id.as_str())
                {
                    sess.custom_title = meta.custom_title.clone();
                }
            }

            meta
        };

        self.persist();
        self.broadcast_snapshot(None);
        Ok(updated)
    }

    pub fn running_session_ids(&self) -> std::collections::HashSet<String> {
        let g = self.inner.lock().unwrap();
        let mut running = std::collections::HashSet::new();
        for s in &g.sessions {
            if s.bg_running || g.bg_pids.contains_key(&s.conversation_id) {
                running.insert(s.conversation_id.clone());
                if let Some(cli_id) = &s.cli_conversation_id {
                    running.insert(cli_id.clone());
                }
            }
        }
        running
    }

    pub fn purge_deleted_sessions(&self, session_ids: &[String]) {
        if session_ids.is_empty() {
            return;
        }
        let targets: std::collections::HashSet<&str> =
            session_ids.iter().map(|s| s.trim()).filter(|s| !s.is_empty()).collect();
        if targets.is_empty() {
            return;
        }
        let mut stale_pids: Vec<u32> = Vec::new();
        {
            let mut g = self.inner.lock().unwrap();
            for id in &targets {
                g.chat_metadata.remove(*id);
            }
            let mut removed_cids = Vec::new();
            g.sessions.retain(|s| {
                let matches = targets.contains(s.conversation_id.as_str())
                    || s.cli_conversation_id
                        .as_deref()
                        .is_some_and(|cli_id| targets.contains(cli_id));
                let is_running = s.bg_running;
                if matches && !is_running {
                    removed_cids.push(s.conversation_id.clone());
                    if let Some(cli_id) = &s.cli_conversation_id {
                        removed_cids.push(cli_id.clone());
                    }
                    false
                } else {
                    true
                }
            });
            for cid in removed_cids {
                if let Some(worker) = g.acp_workers.remove(&cid) {
                    stale_pids.push(worker.client.pid());
                }
            }
        }
        for pid in stale_pids {
            let _ = kill_owned_child_tree(pid);
        }
        self.persist();
        self.broadcast_snapshot(None);
    }

    pub fn snapshot(&self) -> NovaSnapshot {
        // Clone lightweight in-memory state first so blocking I/O never holds `self.inner.lock()`.
        let (
            settings,
            mut sessions_out,
            pending_approvals,
            pending_questions,
            approval_rules,
            active_paths,
        ) = {
            let guard = self.inner.lock().unwrap();
            let active_paths: Vec<String> = guard
                .sessions
                .iter()
                .filter(|session| {
                    !crate::chat::is_chat_sandbox_path(&session.workspace_path)
                        && (session.runtime_provider.is_some()
                            || is_nova_cli_session_origin(
                                session.transcript_path.as_deref(),
                                session.cli_conversation_id.is_some(),
                                &session.conversation_id,
                            ))
                })
                .map(|s| s.workspace_path.clone())
                .collect();
            let sessions_out: Vec<_> = guard
                .sessions
                .iter()
                .filter(|session| !crate::chat::is_chat_sandbox_path(&session.workspace_path))
                .cloned()
                .collect();
            (
                guard.settings.clone(),
                sessions_out,
                guard.pending_approvals.clone(),
                guard.pending_questions.clone(),
                guard.approval_rules.clone(),
                active_paths,
            )
        };

        let agy_hooks = self.cached_agy_hooks(settings.agy_approve_in_island);
        let recent_workspaces = self.cached_recent_workspaces(&active_paths);
        let agents = build_agent_descriptors();
        let agy_cli_available = agents
            .iter()
            .any(|a| a.id == AgentProvider::Agy && a.available);
        let codex_desc = agents.iter().find(|a| a.id == AgentProvider::CodexCli);
        let codex_cli_available = codex_desc.is_some_and(|a| a.available);
        let codex_models = codex_desc
            .map(|a| {
                a.models
                    .iter()
                    .map(|m| crate::models::CodexModelOption {
                        id: m.id.clone(),
                        name: m.name.clone(),
                        supported_efforts: m.supported_efforts.clone(),
                        default_effort: m
                            .default_effort
                            .clone()
                            .unwrap_or_else(|| "medium".to_string()),
                    })
                    .collect()
            })
            .unwrap_or_default();
        for s in &mut sessions_out {
            dedup_and_merge_focus_groups(&mut s.focus_groups);
            dedup_session_diffs(&mut s.diffs);
        }

        NovaSnapshot {
            version: env!("CARGO_PKG_VERSION").to_string(),
            settings,
            sessions: sessions_out,
            pending_approvals,
            pending_questions,
            approval_rules,
            agy_hooks,
            recent_workspaces,
            agents,
            agy_cli_available,
            codex_cli_available,
            codex_models,
        }
    }

    pub fn broadcast_snapshot(&self, sound_cue: Option<&str>) {
        let snap = self.snapshot();
        let _ = self.events_tx.send(json!({
            "type": "snapshot",
            "sound": sound_cue,
            "data": snap
        }));
    }

    pub fn start_background_loops(&self) {
        // Non-blocking warm-up of live `agy.exe models` + installed skills/agents/version
        let models_core = self.clone();
        tokio::spawn(async move {
            let mut changed = crate::agents::agy::refresh_live_models_async().await;
            if crate::agy_admin::warm_agy_cli_metadata_async().await {
                changed = true;
            }
            if changed {
                models_core.broadcast_snapshot(None);
            }
        });

        // Reap idle ACP worker processes after 15 minutes of inactivity so memory stays lean.
        let acp_reaper_core = self.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(std::time::Duration::from_secs(60));
            loop {
                interval.tick().await;
                let stale: Vec<(Arc<crate::agents::acp::AcpClient>, String)> = {
                    let mut g = acp_reaper_core.inner.lock().unwrap();
                    let expired_keys: Vec<String> = g
                        .acp_workers
                        .iter()
                        .filter(|(_, w)| {
                            !w.turn_active
                                && w.last_used_at.elapsed() >= Duration::from_secs(15 * 60)
                        })
                        .map(|(k, _)| k.clone())
                        .collect();
                    let mut out = Vec::new();
                    for k in expired_keys {
                        if let Some(w) = g.acp_workers.remove(&k) {
                            g.bg_pids.remove(&k);
                            out.push((w.client, w.acp_session_id));
                        }
                    }
                    out
                };
                for (client, sid) in stale {
                    client.close_session(&sid).await;
                    let _ = kill_owned_child_tree(client.pid());
                }
            }
        });

        // Safety watchdog: finalize any NOVA-managed CLI session stuck in `active` with no live worker/PID.
        let orphan_core = self.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(std::time::Duration::from_secs(5));
            loop {
                interval.tick().await;
                let now_utc = chrono::Utc::now();
                let now_str = now_utc.to_rfc3339();
                let mut fixed_any = false;
                {
                    let mut g = orphan_core.inner.lock().unwrap();
                    let active_acp_ids: Vec<String> = g
                        .acp_workers
                        .iter()
                        .filter(|(_, w)| w.turn_active && w.client.is_alive())
                        .map(|(k, _)| k.clone())
                        .collect();
                    let known_acp_ids: Vec<String> = g.acp_workers.keys().cloned().collect();
                    let active_warm_ids: Vec<String> = g
                        .warm_workers
                        .iter()
                        .filter(|(_, w)| w.turn_active)
                        .map(|(k, _)| k.clone())
                        .collect();
                    let known_warm_ids: Vec<String> = g.warm_workers.keys().cloned().collect();
                    let bg_pid_ids: Vec<String> = g.bg_pids.keys().cloned().collect();

                    for sess in &mut g.sessions {
                        if sess.runtime_provider.is_none() || sess.status != "active" {
                            continue;
                        }
                        let cid = &sess.conversation_id;
                        let cli_cid = sess.cli_conversation_id.as_deref();
                        let matches_any = |list: &[String]| {
                            list.iter().any(|k| k == cid || cli_cid == Some(k.as_str()))
                        };

                        let has_live_backing = if matches_any(&known_acp_ids) {
                            matches_any(&active_acp_ids)
                        } else if matches_any(&known_warm_ids) {
                            matches_any(&active_warm_ids)
                        } else {
                            matches_any(&bg_pid_ids)
                        };

                        if has_live_backing {
                            continue;
                        }

                        let stale_secs = chrono::DateTime::parse_from_rfc3339(&sess.updated_at)
                            .map(|dt| (now_utc - dt.with_timezone(&chrono::Utc)).num_seconds())
                            .unwrap_or(999);
                        if stale_secs >= 12 {
                            sess.stop_requested = false;
                            Self::finalize_session_turn(sess, true, None, None, &now_str);
                            fixed_any = true;
                        }
                    }
                }
                if fixed_any {
                    orphan_core.persist();
                    orphan_core.broadcast_snapshot(None);
                }
            }
        });

        // Live Transcript Tail Watcher (1.1s, zero cost when file size unchanged)
        let tr_core = self.clone();
        tokio::spawn(async move {
            let mut last_sizes: HashMap<String, u64> = HashMap::new();
            let mut interval = tokio::time::interval(std::time::Duration::from_millis(1100));
            loop {
                interval.tick().await;
                let missing_tps: Vec<String> = {
                    let g = tr_core.inner.lock().unwrap();
                    g.sessions
                        .iter()
                        .take(6)
                        .filter(|s| {
                            s.transcript_path.is_none()
                                && !s.conversation_id.starts_with("pending-")
                                && s.runtime_provider
                                    .map(|p| p.capabilities().ide_hook_observation)
                                    .unwrap_or(true)
                        })
                        .map(|s| {
                            s.cli_conversation_id
                                .clone()
                                .unwrap_or_else(|| s.conversation_id.clone())
                        })
                        .collect()
                };
                if !missing_tps.is_empty() {
                    let discovered: Vec<(String, String)> = missing_tps
                        .into_iter()
                        .filter_map(|id| {
                            discover_transcript_path(&id, None, &Value::Null).map(|tp| (id, tp))
                        })
                        .collect();
                    if !discovered.is_empty() {
                        let mut g = tr_core.inner.lock().unwrap();
                        for (id, tp) in discovered {
                            if let Some(sess) = g.sessions.iter_mut().find(|s| {
                                s.conversation_id == id
                                    || s.cli_conversation_id.as_deref() == Some(id.as_str())
                            }) {
                                sess.transcript_path = Some(tp);
                            }
                        }
                    }
                }

                let targets: Vec<(String, String)> = {
                    let g = tr_core.inner.lock().unwrap();
                    g.sessions
                        .iter()
                        .take(6)
                        .filter_map(|s| {
                            let tp = s.transcript_path.as_ref()?.clone();
                            Some((s.conversation_id.clone(), tp))
                        })
                        .collect()
                };

                if targets.is_empty() {
                    continue;
                }

                let mut updates: Vec<(String, TranscriptInsights)> = Vec::new();
                for (cid, tp) in targets {
                    let Ok(meta) = fs::metadata(&tp) else {
                        continue;
                    };
                    let len = meta.len();
                    if last_sizes.get(&tp).copied() == Some(len) {
                        continue;
                    }
                    last_sizes.insert(tp.clone(), len);
                    if let Ok(Some(ins)) =
                        tokio::task::spawn_blocking(move || read_transcript_insights(&tp)).await
                    {
                        updates.push((cid, ins));
                    }
                }

                if updates.is_empty() {
                    continue;
                }

                let mut any_changed = false;
                {
                    let hooks_active = tr_core.cached_agy_hooks(false).nova_enabled;
                    let mut g = tr_core.inner.lock().unwrap();
                    for (cid, ins) in updates {
                        if let Some(sess) = g.sessions.iter_mut().find(|s| s.conversation_id == cid)
                        {
                            let is_live_run =
                                sess.status == "active" || sess.status == "waiting_approval";
                            let allow_backfill = !is_live_run || !hooks_active;
                            if apply_insights_to_session(sess, ins, allow_backfill) {
                                any_changed = true;
                            }
                        }
                    }
                }

                if any_changed {
                    tr_core.broadcast_snapshot(None);
                }
            }
        });
    }

    /// Processes a normalized hook event from `nova-hook.exe`.
    pub async fn handle_hook_event(&self, env: NormalizedHookEnvelope) -> HookRelayResponse {
        if crate::chat::is_chat_sandbox_path(&env.workspace_path) {
            if env.event.eq_ignore_ascii_case("PreToolUse")
                || env.event.eq_ignore_ascii_case("BeforeTool")
            {
                return HookRelayResponse {
                    decision: Some("allow".to_string()),
                    ..Default::default()
                };
            }
            return HookRelayResponse::default();
        }
        let now = chrono::Utc::now().to_rfc3339();
        let workspace_name = Path::new(&env.workspace_path)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| env.workspace_path.clone());

        let tool_name = env.tool_name.clone().unwrap_or_default();
        let formatted_step = format_tool_step(
            &tool_name,
            &env.tool_args,
            env.command_line.as_deref(),
            env.target_file.as_deref(),
        );
        let focus_override = if tool_name == "update_focus" {
            extract_focus_phrase(&env.tool_args)
        } else {
            None
        };
        let steps_override = if tool_name == "update_steps" {
            extract_plan_steps(&env.tool_args)
        } else {
            None
        };

        let resolved_transcript = discover_transcript_path(
            &env.conversation_id,
            env.transcript_path.as_deref(),
            &env.raw_payload,
        );
        let cli_hook_event = is_cli_hook_event(&env, resolved_transcript.as_deref());
        let transcript_insights = if let Some(tp) = resolved_transcript.clone() {
            tokio::task::spawn_blocking(move || read_transcript_insights(&tp))
                .await
                .ok()
                .flatten()
        } else {
            None
        };

        let cleaned_prompt = env.last_user_input.as_deref().and_then(clean_user_prompt);
        let cleaned_model = env.model_name.as_deref().and_then(humanize_model_name);

        let diff_preview =
            build_file_diff_preview(&tool_name, env.target_file.as_deref(), &env.tool_args);

        let ev_lower = env.event.to_ascii_lowercase();
        let is_pre_tool = ev_lower == "pretooluse" || ev_lower == "beforetool";
        let is_post_tool = ev_lower == "posttooluse" || ev_lower == "aftertool";
        let is_pre_inv = ev_lower == "preinvocation";
        let is_post_inv = ev_lower == "postinvocation";
        let is_stop = ev_lower == "stop";
        let has_error = env.error.as_deref().is_some_and(|e| !e.trim().is_empty());

        // NOVA-owned ACP sessions stream live telemetry and native `session/request_permission`
        // directly over JSON-RPC stdio. Pass hooks through cleanly to prevent duplicate steps
        // or double-prompting, while still honoring explicit custom NOVA Deny rules and
        // `ask_question` prompts if the ACP runtime delegates them through hooks.
        let (is_nova_acp_session, acp_deny_rule) = {
            let g = self.inner.lock().unwrap();
            let owned = g.acp_workers.contains_key(&env.conversation_id)
                || g.acp_workers.values().any(|w| {
                    w.acp_session_id == env.conversation_id
                        || env
                            .process_chain
                            .iter()
                            .any(|proc_node| proc_node.pid == w.client.pid())
                });
            let deny_hit = if owned && is_pre_tool {
                let cand = env
                    .command_line
                    .as_deref()
                    .or(env.target_file.as_deref())
                    .unwrap_or(&tool_name);
                g.approval_rules.iter().any(|rule| {
                    rule.action == "deny"
                        && (rule.tool_matcher == "*" || rule.tool_matcher == tool_name)
                        && match rule.scope.as_str() {
                            "session" => rule.scope_target.as_deref() == Some(&env.conversation_id),
                            "workspace" => {
                                rule.scope_target.as_deref() == Some(&env.workspace_path)
                            }
                            _ => true,
                        }
                        && cand
                            .to_ascii_lowercase()
                            .contains(&rule.pattern.to_ascii_lowercase())
                })
            } else {
                false
            };
            (owned, deny_hit)
        };

        if is_nova_acp_session {
            if !is_pre_tool {
                return HookRelayResponse::default();
            }
            if acp_deny_rule {
                self.broadcast_snapshot(Some("denied"));
                return HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some("Blocked by NOVA deny rule".into()),
                    ..Default::default()
                };
            }
            if !matches!(tool_name.as_str(), "ask_question" | "AskUserQuestion") {
                return HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                };
            }
        }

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
            let mut g = self.inner.lock().unwrap();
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

            let risk = assess_tool_risk(
                &tool_name,
                env.command_line.as_deref(),
                env.target_file.as_deref(),
            );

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
                let cli_default_preset = cli_provider.map(|provider| match provider {
                    AgentProvider::Agy => {
                        let configured = g.settings.agent_configs.get("agy").and_then(|cfg| {
                            cfg.default_permission
                                .as_deref()
                                .or(cfg.last_used_permission.as_deref())
                        });
                        crate::agents::agy::normalize_permission_preset(configured).to_string()
                    }
                    AgentProvider::CodexCli => g
                        .settings
                        .agent_configs
                        .get("codex_cli")
                        .and_then(|cfg| {
                            cfg.default_permission
                                .as_deref()
                                .or(cfg.last_used_permission.as_deref())
                        })
                        .unwrap_or("ask")
                        .to_string(),
                    AgentProvider::ClaudeCli => g
                        .settings
                        .agent_configs
                        .get("claude_cli")
                        .and_then(|cfg| {
                            cfg.default_permission
                                .as_deref()
                                .or(cfg.last_used_permission.as_deref())
                        })
                        .unwrap_or("default")
                        .to_string(),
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
                            if last_grp.title.trim().eq_ignore_ascii_case(f.trim()) {
                                last_grp.title = f.clone();
                                last_grp.explicit_focus = true;
                                last_grp.ended_at = None;
                                true
                            } else if !last_grp.explicit_focus && last_grp.ended_at.is_none() {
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
                        &tool_name,
                        &env.tool_args,
                        env.target_file.as_deref(),
                        &now,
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
                        let joined = sess
                            .queued_messages
                            .drain(..)
                            .collect::<Vec<_>>()
                            .join("\n\n");
                        sess.last_user_input = Some(truncate_chars(&joined, 16_000));
                        sess.status = "active".into();
                        sess.phase = "thinking".into();
                        early_reply = Some(HookRelayResponse {
                            inject_user_message: Some(joined),
                            termination_behavior: Some("force_continue".into()),
                            ..Default::default()
                        });
                    } else if is_stop {
                        let joined = sess
                            .queued_messages
                            .drain(..)
                            .collect::<Vec<_>>()
                            .join("\n\n");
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
                                detail: meta.detail.clone(),
                                verb: meta.verb.clone(),
                                file_path: meta.file_path.clone(),
                                line_range: meta.line_range.clone(),
                                start_line: step_start_line,
                                added_lines: step_added,
                                removed_lines: step_removed,
                                unified_diff: step_unified_diff.clone(),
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
                                            && step_matches_meta(st, &tool_name, &meta)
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
                                    detail: final_detail.clone(),
                                    verb: meta.verb.clone(),
                                    file_path: meta.file_path.clone(),
                                    line_range: meta.line_range.clone(),
                                    start_line: step_start_line,
                                    added_lines: step_added,
                                    removed_lines: step_removed,
                                    unified_diff: step_unified_diff.clone(),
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
                                        && step_matches_meta(st, &tool_name, &meta)
                                })
                            });

                            if let Some(gp) = gpos {
                                if grp.steps[gp].call_id.is_none() {
                                    grp.steps[gp].call_id = env.tool_call_id.clone();
                                }
                                grp.steps[gp].event = env.event.clone();
                                grp.steps[gp].status = final_status.into();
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
                                    detail: final_detail,
                                    verb: meta.verb,
                                    file_path: meta.file_path,
                                    line_range: meta.line_range,
                                    start_line: step_start_line,
                                    added_lines: step_added,
                                    removed_lines: step_removed,
                                    unified_diff: step_unified_diff,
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
                .unwrap_or(&tool_name);

            let matched_rule_action = g
                .approval_rules
                .iter()
                .find(|rule| {
                    let tool_ok = rule.tool_matcher == "*" || rule.tool_matcher == tool_name;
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
            return reply;
        }

        if is_stop {
            let (has_warm_worker, app_completion_sound_enabled) = {
                let g = self.inner.lock().unwrap();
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
                                let mut g = stop_core.inner.lock().unwrap();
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
            return HookRelayResponse::default();
        }

        if !is_pre_tool {
            self.broadcast_snapshot(None);
            return HookRelayResponse::default();
        }

        // 0. Interactive `ask_question` / `AskUserQuestion` interception:
        //    Always surface multi-choice / open questions directly inside NOVA (even in `follow_agy`
        //    or `turbo` permission modes, and crucially in headless `agy.exe` stream-json runs where
        //    no IDE dialog exists!). Users can answer, dictate, skip, or click "Reply in IDE".
        if matches!(tool_name.as_str(), "ask_question" | "AskUserQuestion") {
            if let Some(questions) = extract_question_items(&env.tool_args) {
                let question_id = uuid::Uuid::new_v4().to_string();
                let (q_tx, q_rx) = oneshot::channel::<HookRelayResponse>();
                let target_conv_id = {
                    let mut g = self.inner.lock().unwrap();
                    let resolved_cid = g
                        .sessions
                        .iter()
                        .find(|s| {
                            s.conversation_id == env.conversation_id
                                || s.cli_conversation_id.as_deref()
                                    == Some(env.conversation_id.as_str())
                        })
                        .map(|s| s.conversation_id.clone())
                        .unwrap_or_else(|| env.conversation_id.clone());

                    let is_headless_cli = g.warm_workers.contains_key(&resolved_cid)
                        || g.acp_workers.contains_key(&resolved_cid)
                        || g.bg_pids.contains_key(&resolved_cid)
                        || g.sessions
                            .iter()
                            .find(|s| s.conversation_id == resolved_cid)
                            .is_some_and(|s| s.bg_running);

                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == resolved_cid)
                    {
                        sess.status = "waiting_approval".into();
                        sess.phase = "waiting_approval".into();
                        if let Some(st) = sess.steps.first_mut() {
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

                    g.pending_questions.push(PendingQuestion {
                        id: question_id.clone(),
                        conversation_id: resolved_cid.clone(),
                        agent: env.agent.clone(),
                        workspace_path: env.workspace_path.clone(),
                        workspace_name: workspace_name.clone(),
                        git_branch: env.git_branch.clone(),
                        questions,
                        created_at: now.clone(),
                        expires_in_sec: 280,
                        is_headless_cli,
                    });
                    g.question_waiters.insert(question_id.clone(), q_tx);
                    resolved_cid
                };

                self.broadcast_snapshot(Some("approval_needed"));

                return match tokio::time::timeout(std::time::Duration::from_secs(280), q_rx).await {
                    Ok(Ok(reply)) => reply,
                    _ => {
                        {
                            let mut g = self.inner.lock().unwrap();
                            g.pending_questions.retain(|q| q.id != question_id);
                            g.question_waiters.remove(&question_id);
                            if let Some(sess) = g
                                .sessions
                                .iter_mut()
                                .find(|s| s.conversation_id == target_conv_id)
                            {
                                sess.status = "active".into();
                                sess.phase = "working".into();
                            }
                        }
                        self.broadcast_snapshot(None);
                        HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        }
                    }
                };
            }
        }

        // PreToolUse decision pipeline
        // Antigravity hook spec:
        //   - `"auto_approve"` approves the tool call without extra prompts
        //   - `"allow"` delegates cleanly to Antigravity's own policy (true passthrough)
        //   - `"ask"` forces an interactive prompt in Antigravity
        //   - `"deny"` blocks execution with `reason`
        //
        // 1. Custom Scoped Approval Rules always take top precedence
        if let Some(rule_act) = matched_rule_action {
            if rule_act == "allow" {
                self.broadcast_snapshot(None);
                return HookRelayResponse {
                    decision: Some("auto_approve".into()),
                    reason: Some("Matched NOVA approval rule".into()),
                    ..Default::default()
                };
            } else if rule_act == "deny" {
                self.broadcast_snapshot(Some("denied"));
                return HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some("Blocked by NOVA deny rule".into()),
                    ..Default::default()
                };
            }
        }

        // 2. Strictly separate Antigravity Desktop App vs Antigravity CLI (`agy.exe`) policies
        let is_file_edit_tool = matches!(
            tool_name.as_str(),
            "write_file"
                | "edit_file"
                | "replace_file_content"
                | "multi_replace_file_content"
                | "Write"
                | "Edit"
                | "MultiEdit"
        );
        let is_command_tool =
            env.command_line.is_some() || matches!(tool_name.as_str(), "run_command" | "Bash");

        let requires_interactive_card = if !cli_hook_event {
            // Antigravity Desktop App: respect Settings toggle AND the App's real permissionPreset
            // from `~/.gemini/config/config.json` (+ per-project override).
            if !agy_approve_enabled {
                self.broadcast_snapshot(None);
                return HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                };
            }
            let app_preset = read_antigravity_app_permission_preset(&env.workspace_path);
            match app_preset {
                "turbo" => {
                    // Antigravity Desktop App is in Turbo mode: never interrupt with approval popups.
                    self.broadcast_snapshot(None);
                    return HookRelayResponse {
                        decision: Some("allow".into()),
                        ..Default::default()
                    };
                }
                "request_review" => {
                    if auto_safe_pass && !is_command_tool && !is_file_edit_tool {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if is_command_tool || is_file_edit_tool || risk.score >= 40 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
                "default" => {
                    if auto_safe_pass {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if is_command_tool || risk.score >= 40 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
                // `"auto"` — ask in NOVA only on high-risk actions
                _ => {
                    if auto_safe_pass {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    if risk.score >= 40 {
                        true
                    } else {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("allow".into()),
                            ..Default::default()
                        };
                    }
                }
            }
        } else if !is_nova_owned_cli {
            // External terminal `agy` launched by the user: never hijack its CLI flags or TUI prompts.
            self.broadcast_snapshot(None);
            return HookRelayResponse {
                decision: Some("allow".into()),
                ..Default::default()
            };
        } else {
            // Fallback for legacy stream-json NOVA-owned CLI processes (ACP sessions already
            // returned `"allow"` above so `session/request_permission` is the single source of truth).
            match cli_permission_preset.as_str() {
                "full_access" => {
                    self.broadcast_snapshot(None);
                    return HookRelayResponse {
                        decision: Some("auto_approve".into()),
                        ..Default::default()
                    };
                }
                "accept-edits" => {
                    let safe_read_or_edit = (!is_command_tool && risk.score <= 10)
                        || (is_file_edit_tool && risk.score < 60);
                    if safe_read_or_edit {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
                "default" => {
                    if (auto_safe_pass && !is_command_tool)
                        || (!is_command_tool && !is_file_edit_tool && risk.score < 25)
                    {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
                // `"auto"` / `"plan"`
                _ => {
                    if risk.score < 40 {
                        self.broadcast_snapshot(None);
                        return HookRelayResponse {
                            decision: Some("auto_approve".into()),
                            ..Default::default()
                        };
                    }
                    true
                }
            }
        };

        if !requires_interactive_card {
            self.broadcast_snapshot(None);
            return HookRelayResponse {
                decision: Some("allow".into()),
                ..Default::default()
            };
        }

        let approval_id = uuid::Uuid::new_v4().to_string();
        let (tx, rx) = oneshot::channel::<HookRelayResponse>();

        let target_conv_id = {
            let mut g = self.inner.lock().unwrap();
            let resolved_cid = g
                .sessions
                .iter()
                .find(|s| {
                    s.conversation_id == env.conversation_id
                        || s.cli_conversation_id.as_deref() == Some(env.conversation_id.as_str())
                })
                .map(|s| s.conversation_id.clone())
                .unwrap_or_else(|| env.conversation_id.clone());

            let is_headless_cli = g.warm_workers.contains_key(&resolved_cid)
                || g.acp_workers.contains_key(&resolved_cid)
                || g.bg_pids.contains_key(&resolved_cid)
                || g.sessions
                    .iter()
                    .find(|s| s.conversation_id == resolved_cid)
                    .is_some_and(|s| s.bg_running);

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == resolved_cid)
            {
                sess.status = "waiting_approval".into();
                sess.phase = "waiting_approval".into();
                if let Some(st) = sess.steps.first_mut() {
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
                conversation_id: resolved_cid.clone(),
                agent: env.agent.clone(),
                workspace_path: env.workspace_path.clone(),
                workspace_name: workspace_name.clone(),
                git_branch: env.git_branch.clone(),
                tool_name: tool_name.clone(),
                command_line: env.command_line.clone(),
                target_file: env.target_file.clone(),
                tool_args: env.tool_args.clone(),
                risk,
                diff_preview,
                created_at: now,
                expires_in_sec: 108,
                is_headless_cli,
                supports_command_edit: true,
            });
            g.approval_waiters
                .insert(approval_id.clone(), ApprovalWaiter::Hook(tx));
            resolved_cid
        };

        self.broadcast_snapshot(Some("approval_needed"));

        match tokio::time::timeout(std::time::Duration::from_secs(108), rx).await {
            Ok(Ok(reply)) => reply,
            _ => {
                // Timed out or dropped -> clean up card and pass through to Antigravity policy
                {
                    let mut g = self.inner.lock().unwrap();
                    g.pending_approvals.retain(|p| p.id != approval_id);
                    g.approval_waiters.remove(&approval_id);
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == target_conv_id)
                    {
                        sess.status = "active".into();
                        sess.phase = "working".into();
                        for step in &mut sess.steps {
                            if step.status == "waiting" {
                                step.status = "running".into();
                            }
                        }
                        for fg in &mut sess.focus_groups {
                            for step in &mut fg.steps {
                                if step.status == "waiting" {
                                    step.status = "running".into();
                                }
                            }
                        }
                    }
                }
                self.broadcast_snapshot(None);
                HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                }
            }
        }
    }

    pub fn resolve_approval(
        &self,
        approval_id: &str,
        decision: &str,                  // "allow" | "deny" | "ask"
        create_rule_scope: Option<&str>, // Some("session") | Some("workspace") | Some("global")
        edited_command: Option<&str>,
        deny_reason: Option<&str>,
    ) -> Result<(), String> {
        if !matches!(decision, "allow" | "deny" | "ask") {
            return Err("Invalid approval decision".into());
        }
        if let Some(scope) = create_rule_scope {
            if !matches!(scope, "session" | "workspace" | "global") {
                return Err("Invalid approval rule scope".into());
            }
            if decision == "ask" {
                return Err("A rule cannot be created when asking the terminal".into());
            }
        }

        let mut sound_cue = None;
        let mut delivery_failed = false;
        {
            let mut g = self.inner.lock().unwrap();
            let pos = g
                .pending_approvals
                .iter()
                .position(|p| p.id == approval_id)
                .ok_or_else(|| "Approval request already settled or expired".to_string())?;

            let pending = g.pending_approvals[pos].clone();
            let overwrite_payload = if decision == "allow" {
                edited_command
                    .map(str::trim)
                    .filter(|c| !c.is_empty() && Some(*c) != pending.command_line.as_deref())
                    .map(|c| json!({ "CommandLine": c }))
            } else {
                None
            };

            let final_reason = if decision == "deny" {
                Some(
                    deny_reason
                        .map(str::trim)
                        .filter(|r| !r.is_empty())
                        .map(|r| format!("Denied from NOVA: {r}"))
                        .unwrap_or_else(|| "Denied from NOVA Mission Control".to_string()),
                )
            } else {
                None
            };

            // In Antigravity's PreToolUse hook spec, `"auto_approve"` skips AGY's secondary prompt
            // when the user explicitly approved the action inside NOVA.
            let hook_decision = match decision {
                "allow" => "auto_approve",
                other => other,
            };

            // Deliver decision cleanly to either an Antigravity App PreToolUse hook waiter
            // or a live native ACP `session/request_permission` JSON-RPC request.
            let delivered =
                g.approval_waiters
                    .remove(approval_id)
                    .is_some_and(|waiter| match waiter {
                        ApprovalWaiter::Hook(tx) => tx
                            .send(HookRelayResponse {
                                decision: Some(hook_decision.to_string()),
                                reason: final_reason,
                                overwrite: overwrite_payload,
                                ..Default::default()
                            })
                            .is_ok(),
                        ApprovalWaiter::Acp {
                            client,
                            rpc_id,
                            options,
                        } => {
                            let acp_decision = if decision == "ask" {
                                crate::agents::acp::AcpPermissionDecision::Cancelled
                            } else if let Some(opt_id) =
                                crate::agents::acp::pick_permission_option_id(
                                    &options,
                                    decision,
                                    create_rule_scope.is_some(),
                                )
                            {
                                crate::agents::acp::AcpPermissionDecision::Selected(opt_id)
                            } else {
                                crate::agents::acp::AcpPermissionDecision::Cancelled
                            };
                            client.respond_permission(rpc_id, acp_decision).is_ok()
                        }
                    });

            g.pending_approvals.remove(pos);
            if !delivered {
                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == pending.conversation_id)
                {
                    if sess.status == "waiting_approval" {
                        sess.status = "active".into();
                        sess.phase = "working".into();
                        for step in &mut sess.steps {
                            if step.status == "waiting" {
                                step.status = "running".into();
                            }
                        }
                    }
                }
                delivery_failed = true;
            } else {
                if let Some(scope) = create_rule_scope {
                    if let Some(pat) = pending
                        .risk
                        .suggested_rule_pattern
                        .clone()
                        .or_else(|| pending.command_line.clone())
                    {
                        let scope_target = match scope {
                            "session" => Some(pending.conversation_id.clone()),
                            "workspace" => Some(pending.workspace_path.clone()),
                            _ => None,
                        };
                        g.approval_rules.insert(
                            0,
                            ApprovalRule {
                                id: uuid::Uuid::new_v4().to_string(),
                                action: if decision == "deny" { "deny" } else { "allow" }.into(),
                                scope: scope.to_string(),
                                scope_target,
                                tool_matcher: pending.tool_name.clone(),
                                pattern: pat.clone(),
                                label: format!(
                                    "{} `{}` ({})",
                                    if decision == "deny" { "Block" } else { "Allow" },
                                    pat,
                                    scope
                                ),
                                created_at: chrono::Utc::now().to_rfc3339(),
                            },
                        );
                    }
                }

                match decision {
                    "allow" => {
                        sound_cue = Some("approved");
                    }
                    "deny" => {
                        sound_cue = Some("denied");
                    }
                    _ => {}
                }

                if let Some(sess) = g
                    .sessions
                    .iter_mut()
                    .find(|s| s.conversation_id == pending.conversation_id)
                {
                    sess.status = "active".into();
                    sess.phase = "working".into();
                    let next_step_status = if decision == "deny" {
                        "error"
                    } else {
                        "running"
                    };
                    for st in &mut sess.steps {
                        if st.status == "waiting" {
                            st.status = next_step_status.into();
                        }
                    }
                    for fg in &mut sess.focus_groups {
                        for st in &mut fg.steps {
                            if st.status == "waiting" {
                                st.status = next_step_status.into();
                            }
                        }
                    }
                }
            }
        }

        self.persist();
        self.broadcast_snapshot(sound_cue);
        if delivery_failed {
            Err(
                "The CLI approval request is no longer waiting; its approval was not delivered."
                    .into(),
            )
        } else {
            Ok(())
        }
    }

    pub fn resolve_question(
        &self,
        question_id: &str,
        answers: Vec<String>,
        skipped: bool,
        passthrough_to_ide: bool,
    ) -> Result<(), String> {
        let now_str = chrono::Utc::now().to_rfc3339();
        let sound_cue = if passthrough_to_ide {
            None
        } else {
            Some("approved")
        };

        {
            let mut g = self.inner.lock().unwrap();
            let pos = g
                .pending_questions
                .iter()
                .position(|q| q.id == question_id)
                .ok_or_else(|| "Question prompt already answered or expired".to_string())?;

            let pending = g.pending_questions.remove(pos);

            let normalized_answers: Vec<String> = (0..pending.questions.len())
                .map(|idx| {
                    answers
                        .get(idx)
                        .map(|s| s.trim().to_string())
                        .unwrap_or_default()
                })
                .collect();

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == pending.conversation_id)
            {
                sess.status = "active".into();
                sess.phase = "working".into();
                for st in &mut sess.steps {
                    if st.status == "waiting" {
                        st.status = if passthrough_to_ide {
                            "running"
                        } else {
                            "done"
                        }
                        .into();
                    }
                }
                for fg in &mut sess.focus_groups {
                    for st in &mut fg.steps {
                        if st.status == "waiting" {
                            st.status = if passthrough_to_ide {
                                "running"
                            } else {
                                "done"
                            }
                            .into();
                        }
                    }
                }
                if !passthrough_to_ide {
                    let qx = QuestionExchange {
                        id: pending.id.clone(),
                        questions: pending.questions.clone(),
                        answers: normalized_answers.clone(),
                        skipped,
                        timestamp: now_str.clone(),
                    };
                    merge_question_exchange(&mut sess.question_exchanges, qx.clone());
                    if let Some(turn) = sess.turns.last_mut() {
                        merge_question_exchange(&mut turn.question_exchanges, qx);
                    }
                }
            }

            let reply = if passthrough_to_ide {
                // `"allow"` delegates cleanly to Antigravity's native ask_question UI
                HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                }
            } else if skipped || normalized_answers.iter().all(|a| a.trim().is_empty()) {
                HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some(
                        "The user skipped the ask_question prompt in NOVA. Proceed directly using your recommended default options without calling ask_question again."
                            .into(),
                    ),
                    ..Default::default()
                }
            } else {
                let mut lines = Vec::with_capacity(pending.questions.len());
                for (i, ans) in normalized_answers.iter().enumerate() {
                    let display_ans = if ans.is_empty() {
                        "(Skipped — use recommended default)"
                    } else {
                        ans.as_str()
                    };
                    lines.push(format!("A{}: {}", i + 1, display_ans));
                }
                HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some(format!(
                        "The user answered your ask_question directly in NOVA:\n{}\nProceed directly using these authoritative answers — do NOT call ask_question again for these questions.",
                        lines.join("\n")
                    )),
                    ..Default::default()
                }
            };

            if let Some(waiter) = g.question_waiters.remove(question_id) {
                let _ = waiter.send(reply);
            }
        }

        self.persist();
        self.broadcast_snapshot(sound_cue);
        Ok(())
    }

    /// Halts an active session via ACP cancel / hook termination + pending approval denial + owned PID kill.
    pub fn stop_agent_session(&self, conversation_id: &str) -> Result<(), String> {
        let mut pid_to_kill: Option<u32> = None;
        let mut acp_cancel_target: Option<(Arc<crate::agents::acp::AcpClient>, String, String)> =
            None;
        let mut approval_ids_to_deny: Vec<String> = Vec::new();
        let mut question_ids_to_cancel: Vec<String> = Vec::new();
        let now_done = chrono::Utc::now().to_rfc3339();

        {
            let mut g = self.inner.lock().unwrap();
            let resolved_cid = g
                .pending_id_aliases
                .get(conversation_id)
                .cloned()
                .unwrap_or_else(|| conversation_id.to_string());

            let matched_ids = g
                .sessions
                .iter()
                .find(|s| {
                    s.conversation_id == resolved_cid
                        || s.conversation_id == conversation_id
                        || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                        || s.cli_conversation_id.as_deref() == Some(conversation_id)
                })
                .map(|s| (s.conversation_id.clone(), s.cli_conversation_id.clone()));

            let (canonical_cid, cli_cid_opt) = match matched_ids {
                Some(pair) => pair,
                None => return Err("Session not found".to_string()),
            };

            let id_matches = |id: &str| {
                id == canonical_cid
                    || id == conversation_id
                    || id == resolved_cid
                    || cli_cid_opt.as_deref() == Some(id)
            };

            for p in &g.pending_approvals {
                if id_matches(&p.conversation_id) {
                    approval_ids_to_deny.push(p.id.clone());
                }
            }
            for q in &g.pending_questions {
                if id_matches(&q.conversation_id) {
                    question_ids_to_cancel.push(q.id.clone());
                }
            }

            // Native ACP worker: prefer graceful `session/cancel` first (keeping the session resumable)
            let acp_key = if g.acp_workers.contains_key(&canonical_cid) {
                Some(canonical_cid.clone())
            } else if g.acp_workers.contains_key(conversation_id) {
                Some(conversation_id.to_string())
            } else {
                cli_cid_opt
                    .as_ref()
                    .filter(|c| g.acp_workers.contains_key(*c))
                    .cloned()
            };
            if let Some(key) = acp_key {
                if let Some(w) = g.acp_workers.get(&key) {
                    acp_cancel_target = Some((w.client.clone(), w.acp_session_id.clone(), key));
                }
            } else {
                let bg_pid = g
                    .bg_pids
                    .remove(&canonical_cid)
                    .or_else(|| g.bg_pids.remove(conversation_id));
                let worker_pid = g
                    .warm_workers
                    .remove(&canonical_cid)
                    .or_else(|| g.warm_workers.remove(conversation_id))
                    .map(|w| w.pid);
                let mut extra_pid: Option<u32> = None;
                if let Some(ref cli_cid) = cli_cid_opt {
                    extra_pid = g
                        .bg_pids
                        .remove(cli_cid)
                        .or_else(|| g.warm_workers.remove(cli_cid).map(|w| w.pid));
                }
                pid_to_kill = bg_pid.or(worker_pid).or(extra_pid);
            }

            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == canonical_cid)
            {
                sess.stop_requested = true;
                sess.queued_messages.clear();
                sess.mid_process_note = None;
                sess.active_tool = None;
                if pid_to_kill.is_some()
                    || acp_cancel_target.is_some()
                    || sess.bg_running
                    || sess.status == "active"
                    || sess.status == "waiting_approval"
                {
                    Self::finalize_session_turn(sess, true, None, None, &now_done);
                }
            }
        }

        for aid in approval_ids_to_deny {
            let _ =
                self.resolve_approval(&aid, "deny", None, None, Some("Session stopped by user"));
        }
        for qid in question_ids_to_cancel {
            let _ = self.resolve_question(&qid, Vec::new(), true, false);
        }

        if let Some((client, sid, key)) = acp_cancel_target {
            let _ = client.cancel_turn(&sid);
            // Forceful fallback if an underlying command ignores `session/cancel`
            let core_watch = self.clone();
            let pid = client.pid();
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_millis(1600)).await;
                let still_active = {
                    let mut g = core_watch.inner.lock().unwrap();
                    let stuck = g
                        .acp_workers
                        .get(&key)
                        .is_some_and(|w| w.client.pid() == pid && w.turn_active);
                    if stuck {
                        g.acp_workers.remove(&key);
                        g.bg_pids.remove(&key);
                    }
                    stuck
                };
                if still_active {
                    let _ = kill_owned_child_tree(pid);
                }
            });
        }

        if let Some(pid) = pid_to_kill {
            let _ = kill_owned_child_tree(pid);
        }

        self.persist();
        self.broadcast_snapshot(Some("denied"));
        Ok(())
    }

    /// Updates, deletes, or immediately dispatches a queued follow-up message on a session.
    pub fn manage_session_queue(
        &self,
        conversation_id: &str,
        action: &str,
        index: usize,
        new_prompt: Option<&str>,
    ) -> Result<Value, String> {
        let cid_trimmed = conversation_id.trim();
        let action_trimmed = action.trim();
        if cid_trimmed.is_empty() {
            return Err("Conversation ID is required".into());
        }

        if action_trimmed == "delete" || action_trimmed == "update" {
            let mut g = self.inner.lock().unwrap();
            let resolved_cid = g
                .pending_id_aliases
                .get(cid_trimmed)
                .cloned()
                .unwrap_or_else(|| cid_trimmed.to_string());
            let sess = g
                .sessions
                .iter_mut()
                .find(|s| {
                    s.conversation_id == resolved_cid
                        || s.conversation_id == cid_trimmed
                        || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                        || s.cli_conversation_id.as_deref() == Some(cid_trimmed)
                })
                .ok_or_else(|| "Session not found".to_string())?;
            let result = mutate_queued_messages(
                &mut sess.queued_messages,
                action_trimmed,
                index,
                new_prompt,
            )?;
            sess.updated_at = chrono::Utc::now().to_rfc3339();
            drop(g);
            self.persist();
            self.broadcast_snapshot(Some("step"));
            return Ok(result);
        }

        if action_trimmed == "send_now" {
            let (
                canonical_cid,
                target_prompt,
                preserved_queue,
                workspace_path,
                provider_str,
                runtime_model,
                runtime_effort,
                runtime_permission_preset,
                runtime_sandbox,
                runtime_approval,
                was_busy,
            ) = {
                let mut g = self.inner.lock().unwrap();
                let resolved_cid = g
                    .pending_id_aliases
                    .get(cid_trimmed)
                    .cloned()
                    .unwrap_or_else(|| cid_trimmed.to_string());
                let pos = g
                    .sessions
                    .iter()
                    .position(|s| {
                        s.conversation_id == resolved_cid
                            || s.conversation_id == cid_trimmed
                            || s.cli_conversation_id.as_deref() == Some(resolved_cid.as_str())
                            || s.cli_conversation_id.as_deref() == Some(cid_trimmed)
                    })
                    .ok_or_else(|| "Session not found".to_string())?;

                let canonical = g.sessions[pos].conversation_id.clone();
                if index >= g.sessions[pos].queued_messages.len() {
                    return Err("Queued message not found".to_string());
                }
                let target_prompt = g.sessions[pos].queued_messages.remove(index);
                let preserved_queue = std::mem::take(&mut g.sessions[pos].queued_messages);
                let sess = &g.sessions[pos];
                let acp_active = g
                    .acp_workers
                    .get(&canonical)
                    .is_some_and(|w| w.turn_active);
                let busy = acp_active
                    || sess.status == "active"
                    || sess.status == "waiting_approval";
                let provider_str = sess
                    .runtime_provider
                    .map(|p| p.id().to_string())
                    .unwrap_or_else(|| sess.agent.clone());

                (
                    canonical,
                    target_prompt,
                    preserved_queue,
                    sess.workspace_path.clone(),
                    provider_str,
                    sess.runtime_model.clone(),
                    sess.runtime_effort.clone(),
                    sess.runtime_permission_preset.clone(),
                    sess.runtime_sandbox.clone(),
                    sess.runtime_approval.clone(),
                    busy,
                )
            };

            if was_busy {
                let _ = self.stop_agent_session(&canonical_cid);
                {
                    let mut g = self.inner.lock().unwrap();
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == canonical_cid)
                    {
                        sess.queued_messages = preserved_queue;
                        sess.mid_process_note = Some("Sending queued message…".to_string());
                        sess.updated_at = chrono::Utc::now().to_rfc3339();
                    }
                }
                self.persist();
                self.broadcast_snapshot(Some("step"));

                let core_bg = self.clone();
                let cid_bg = canonical_cid.clone();
                let prompt_bg = target_prompt.clone();
                tokio::spawn(async move {
                    let deadline = tokio::time::Instant::now() + Duration::from_millis(2200);
                    loop {
                        let still_turning = {
                            let g = core_bg.inner.lock().unwrap();
                            g.acp_workers.get(&cid_bg).is_some_and(|w| w.turn_active)
                                || g.bg_pids.contains_key(&cid_bg)
                        };
                        if !still_turning || tokio::time::Instant::now() >= deadline {
                            break;
                        }
                        tokio::time::sleep(Duration::from_millis(50)).await;
                    }
                    let _ = core_bg.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                        workspace_path: &workspace_path,
                        conversation_id: Some(&cid_bg),
                        prompt: &prompt_bg,
                        model: runtime_model.as_deref(),
                        effort: runtime_effort.as_deref(),
                        requested_provider: Some(&provider_str),
                        requested_permission_preset: runtime_permission_preset.as_deref(),
                        requested_sandbox: runtime_sandbox.as_deref(),
                        requested_approval: runtime_approval.as_deref(),
                        sandbox_enabled: None,
                        extra_dirs: None,
                        custom_agent: None,
                        remote_agent: None,
                        remote_project: None,
                        new_project: None,
                        disable_slash_commands: None,
                        json_schema: None,
                        service_tier: None,
                        orchestrator_planner: None,
                        orchestrator_executor: None,
                        image_data_url: None,
                        images: None,
                        files: None,
                    });
                });
            } else {
                {
                    let mut g = self.inner.lock().unwrap();
                    if let Some(sess) = g
                        .sessions
                        .iter_mut()
                        .find(|s| s.conversation_id == canonical_cid)
                    {
                        sess.queued_messages = preserved_queue;
                        sess.updated_at = chrono::Utc::now().to_rfc3339();
                    }
                }
                self.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                    workspace_path: &workspace_path,
                    conversation_id: Some(&canonical_cid),
                    prompt: &target_prompt,
                    model: runtime_model.as_deref(),
                    effort: runtime_effort.as_deref(),
                    requested_provider: Some(&provider_str),
                    requested_permission_preset: runtime_permission_preset.as_deref(),
                    requested_sandbox: runtime_sandbox.as_deref(),
                    requested_approval: runtime_approval.as_deref(),
                    sandbox_enabled: None,
                    extra_dirs: None,
                    custom_agent: None,
                    remote_agent: None,
                    remote_project: None,
                    new_project: None,
                    disable_slash_commands: None,
                    json_schema: None,
                    service_tier: None,
                    orchestrator_planner: None,
                    orchestrator_executor: None,
                    image_data_url: None,
                    images: None,
                    files: None,
                })?;
            }

            return Ok(json!({
                "ok": true,
                "delivery": "sent_now",
                "prompt": target_prompt
            }));
        }

        Err(format!("Unknown queue action: {action_trimmed}"))
    }

    /// Updates the per-session CLI permission preset (isolated from Antigravity Desktop App).
    pub fn set_session_permission_preset(
        &self,
        conversation_id: &str,
        preset: &str,
    ) -> Result<(), String> {
        let cid = conversation_id.trim();
        let raw_preset = preset.trim();
        if cid.is_empty() || raw_preset.is_empty() {
            return Err("Conversation ID and permission preset are required".into());
        }
        let live_acp_update: Option<(String, String)> = {
            let mut g = self.inner.lock().unwrap();
            let sess = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid))
                .ok_or_else(|| "Session not found".to_string())?;
            let provider = sess.runtime_provider.unwrap_or(AgentProvider::Agy);
            let adapter = crate::agents::adapter_for(provider);
            let normalized = if provider == AgentProvider::Agy {
                crate::agents::agy::normalize_permission_preset(Some(raw_preset)).to_string()
            } else {
                if !adapter
                    .permission_presets()
                    .iter()
                    .any(|p| p.id == raw_preset)
                {
                    return Err(format!("Unsupported permission preset: {raw_preset}"));
                }
                raw_preset.to_string()
            };
            sess.runtime_permission_preset = Some(normalized.clone());
            if provider == AgentProvider::CodexCli {
                let (sb, ap) = crate::agents::codex_cli::resolve_permission_preset(&normalized);
                sess.runtime_sandbox = Some(sb.to_string());
                sess.runtime_approval = Some(ap.to_string());
            }
            let target_cid = sess.conversation_id.clone();
            let cfg = g
                .settings
                .agent_configs
                .entry(adapter.id().to_string())
                .or_default();
            cfg.last_used_permission = Some(normalized.clone());
            (provider == AgentProvider::Agy).then_some((target_cid, normalized))
        };
        if let Some((target_cid, normalized)) = live_acp_update {
            self.apply_live_acp_mode_change(&target_cid, &normalized);
        }
        self.persist();
        self.broadcast_snapshot(None);
        Ok(())
    }

    /// Reverts the most recent undoable edit on `file_path` in a session.
    pub fn revert_file_diff(
        &self,
        conversation_id: &str,
        file_path: &str,
    ) -> Result<String, String> {
        let (undo_target, undo_replacement) = {
            let g = self.inner.lock().unwrap();
            let sess = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == conversation_id)
                .ok_or_else(|| "Session not found".to_string())?;
            let diff = sess
                .diffs
                .iter()
                .find(|d| d.file_path == file_path && !d.reverted)
                .ok_or_else(|| "No revertible diff found for this file".to_string())?;
            let ut = diff
                .undo_target
                .clone()
                .ok_or_else(|| "Undo snapshot unavailable for this file".to_string())?;
            let ur = diff
                .undo_replacement
                .clone()
                .ok_or_else(|| "Undo replacement unavailable for this file".to_string())?;
            (ut, ur)
        };

        let path = Path::new(file_path);
        if !path.is_file() {
            return Err("File no longer exists on disk".to_string());
        }
        let current = fs::read_to_string(path).map_err(|e| format!("Failed reading file: {e}"))?;
        let current_lf = current.replace("\r\n", "\n");
        let rep_lf = undo_replacement.replace("\r\n", "\n");
        let restored = if !undo_replacement.is_empty() && current.contains(&undo_replacement) {
            current.replacen(&undo_replacement, &undo_target, 1)
        } else if current == undo_replacement || (!rep_lf.is_empty() && current_lf == rep_lf) {
            undo_target
        } else if !rep_lf.is_empty() && current_lf.contains(&rep_lf) {
            current_lf.replacen(&rep_lf, &undo_target.replace("\r\n", "\n"), 1)
        } else {
            return Err(
                "File has changed since this edit; open in Antigravity IDE to review manually"
                    .to_string(),
            );
        };

        fs::write(path, restored).map_err(|e| format!("Failed writing reverted file: {e}"))?;

        {
            let mut g = self.inner.lock().unwrap();
            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == conversation_id)
            {
                if let Some(diff) = sess
                    .diffs
                    .iter_mut()
                    .find(|d| d.file_path == file_path && !d.reverted)
                {
                    diff.reverted = true;
                }
            }
        }

        self.broadcast_snapshot(Some("step"));
        let base = path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| file_path.to_string());
        Ok(format!("Reverted edit in {base}"))
    }

    /// Removes a project workspace's sessions from NOVA's in-memory & persisted state
    /// without deleting any project files or CLI transcripts on disk.
    pub fn forget_workspace_project(&self, workspace_path: &str) -> Result<Value, String> {
        let target_key = normalize_workspace_key(workspace_path);
        if target_key.is_empty() {
            return Err("Workspace path is required".into());
        }

        let (matching_cids, active_cids) = {
            let g = self.inner.lock().unwrap();
            let mut all_ids = Vec::new();
            let mut active_ids = Vec::new();
            for s in &g.sessions {
                if normalize_workspace_key(&s.workspace_path) == target_key {
                    all_ids.push(s.conversation_id.clone());
                    if s.status == "active" || s.status == "waiting_approval" {
                        active_ids.push(s.conversation_id.clone());
                    }
                }
            }
            (all_ids, active_ids)
        };

        for cid in active_cids {
            let _ = self.stop_agent_session(&cid);
        }

        let removed_count = {
            let mut g = self.inner.lock().unwrap();
            let prev_len = g.sessions.len();
            let id_set: std::collections::HashSet<String> = matching_cids.into_iter().collect();
            g.sessions.retain(|s| {
                normalize_workspace_key(&s.workspace_path) != target_key
                    && !id_set.contains(&s.conversation_id)
            });
            g.pending_approvals
                .retain(|a| !id_set.contains(&a.conversation_id));
            g.pending_questions
                .retain(|q| !id_set.contains(&q.conversation_id));
            g.pending_id_aliases
                .retain(|k, v| !id_set.contains(k) && !id_set.contains(v));
            g.bg_pids.retain(|k, _| !id_set.contains(k));
            g.warm_workers.retain(|k, _| !id_set.contains(k));
            g.acp_workers.retain(|k, _| !id_set.contains(k));
            g.pending_tool_diffs.retain(|k, _| !id_set.contains(k));
            prev_len.saturating_sub(g.sessions.len())
        };

        self.persist();
        self.broadcast_snapshot(Some("step"));

        Ok(json!({
            "ok": true,
            "removedSessions": removed_count
        }))
    }
}

fn normalize_workspace_key(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = trimmed
        .strip_prefix(r"\\?\")
        .or_else(|| trimmed.strip_prefix("//?/"))
        .unwrap_or(trimmed);
    stripped
        .replace('\\', "/")
        .trim_end_matches('/')
        .to_lowercase()
}

fn mutate_queued_messages(
    queued: &mut Vec<String>,
    action: &str,
    index: usize,
    new_prompt: Option<&str>,
) -> Result<Value, String> {
    if index >= queued.len() {
        return Err("Queued message not found".to_string());
    }
    match action {
        "delete" => {
            let removed = queued.remove(index);
            Ok(json!({
                "ok": true,
                "removedPrompt": removed,
                "queuedMessages": queued.clone()
            }))
        }
        "update" => {
            let trimmed = new_prompt.unwrap_or("").trim();
            if trimmed.is_empty() {
                return Err("Queued message cannot be empty".to_string());
            }
            queued[index] = trimmed.to_string();
            Ok(json!({
                "ok": true,
                "queuedMessages": queued.clone()
            }))
        }
        other => Err(format!("Unknown queue action: {other}")),
    }
}

#[cfg(test)]
mod tests {
    use super::{
        apply_insights_to_session, clean_user_prompt, dedup_and_merge_focus_groups,
        dedup_session_diffs, hook_completion_sound, is_cli_hook_event, is_nova_cli_session_origin,
        mutate_queued_messages, normalize_workspace_key, sanitize_custom_chat_title,
        sort_past_cli_sessions, workspace_display_name, AgentProvider, AgentSession,
        FileDiffPreview, FocusGroup, PastCliSession, SessionStep, SessionTurn,
        TranscriptInsights,
    };
    use crate::models::{NormalizedHookEnvelope, ProcessAncestor};
    use serde_json::Value;

    #[test]
    fn app_transcripts_never_enter_cli_lists_even_with_a_stale_cli_link() {
        assert!(!is_nova_cli_session_origin(
            Some(r"C:\Users\dev\.gemini\antigravity\brain\app-id\transcript.jsonl"),
            true,
            "app-id"
        ));
        assert!(is_nova_cli_session_origin(
            Some(r"C:\Users\dev\.gemini\antigravity-cli\brain\cli-id\transcript.jsonl"),
            false,
            "cli-id"
        ));
        assert!(is_nova_cli_session_origin(None, false, "pending-run-1"));
        assert!(!is_nova_cli_session_origin(None, false, "app-id"));
    }

    #[test]
    fn same_workspace_app_hook_cannot_be_mistaken_for_a_pending_cli_hook() {
        let base = NormalizedHookEnvelope {
            agent: "antigravity".into(),
            event: "PreToolUse".into(),
            conversation_id: "app-id".into(),
            workspace_path: r"C:\work\project".into(),
            transcript_path: None,
            git_branch: None,
            model_name: None,
            last_user_input: None,
            tool_call_id: None,
            tool_name: None,
            tool_args: Value::Null,
            command_line: None,
            target_file: None,
            step_idx: None,
            error: None,
            termination_reason: None,
            subagent_role: None,
            process_chain: vec![ProcessAncestor {
                pid: 10,
                name: "Antigravity.exe".into(),
            }],
            raw_payload: Value::Null,
        };
        assert!(!is_cli_hook_event(
            &base,
            Some(r"C:\Users\dev\.gemini\antigravity\brain\app-id\transcript.jsonl")
        ));
        assert!(is_cli_hook_event(
            &base,
            Some(r"C:\Users\dev\.gemini\antigravity-cli\brain\cli-id\transcript.jsonl")
        ));
        let cli_process = NormalizedHookEnvelope {
            process_chain: vec![ProcessAncestor {
                pid: 20,
                name: "agy.exe".into(),
            }],
            ..base
        };
        assert!(is_cli_hook_event(&cli_process, None));
    }

    #[test]
    fn app_completion_does_not_play_cli_ready_sound() {
        assert_eq!(hook_completion_sound(false, false), None);
        assert_eq!(hook_completion_sound(false, true), Some("ready"));
        assert_eq!(hook_completion_sound(true, false), Some("ready"));
    }

    #[test]
    fn dedup_merges_transcript_and_hook_focus_groups_without_collapsing_distinct_parallel_calls() {
        let mk_step = |id: &str,
                       call_id: Option<&str>,
                       event: &str,
                       verb: &str,
                       summary: &str,
                       range: Option<&str>,
                       status: &str| SessionStep {
            id: id.to_string(),
            call_id: call_id.map(str::to_string),
            step_idx: None,
            event: event.to_string(),
            tool_name: Some(
                if verb == "Ran" {
                    "run_command"
                } else {
                    "read_file"
                }
                .to_string(),
            ),
            summary: summary.to_string(),
            detail: None,
            verb: verb.to_string(),
            file_path: None,
            line_range: range.map(str::to_string),
            start_line: None,
            added_lines: None,
            removed_lines: None,
            unified_diff: None,
            status: status.to_string(),
            timestamp: "2026-11-25T07:51:30Z".to_string(),
        };

        let title = "Inspecting headless agy runner, live NOVA session state, and CLI flags";
        let mut groups = vec![
            FocusGroup {
                id: "fg-1".to_string(),
                title: title.to_string(),
                explicit_focus: true,
                pre_text: None,
                started_at: "2026-11-25T07:51:30Z".to_string(),
                ended_at: Some("2026-11-25T07:52:05Z".to_string()),
                steps: vec![
                    mk_step(
                        "tr-0",
                        None,
                        "Transcript",
                        "Analyzed",
                        "state.rs",
                        Some("#L1800-2600"),
                        "done",
                    ),
                    mk_step(
                        "tr-1",
                        None,
                        "Transcript",
                        "Analyzed",
                        "state.rs",
                        Some("#L2601-3545"),
                        "done",
                    ),
                    mk_step(
                        "tr-2",
                        None,
                        "Transcript",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "tr-3",
                        None,
                        "Transcript",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "tr-4",
                        None,
                        "Transcript",
                        "Ran",
                        "Inspect live NOVA session snapshot",
                        None,
                        "done",
                    ),
                ],
            },
            FocusGroup {
                id: "uuid-fg-2".to_string(),
                title: title.to_string(),
                explicit_focus: true,
                pre_text: None,
                started_at: "2026-11-25T07:52:05Z".to_string(),
                ended_at: None,
                steps: vec![
                    mk_step(
                        "hk-0",
                        Some("call_1"),
                        "PreToolUse",
                        "Analyzed",
                        "state.rs",
                        Some("#L1800-2600"),
                        "done",
                    ),
                    mk_step(
                        "hk-1",
                        Some("call_2"),
                        "PreToolUse",
                        "Analyzed",
                        "state.rs",
                        Some("#L2601-3545"),
                        "done",
                    ),
                    mk_step(
                        "hk-2",
                        Some("call_3"),
                        "PreToolUse",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "done",
                    ),
                    mk_step(
                        "hk-3",
                        Some("call_4"),
                        "PreToolUse",
                        "Analyzed",
                        "SKILL.md",
                        None,
                        "running",
                    ),
                    mk_step(
                        "hk-4",
                        Some("call_5"),
                        "PreToolUse",
                        "Ran",
                        "Inspect live NOVA session snapshot",
                        None,
                        "running",
                    ),
                ],
            },
        ];

        dedup_and_merge_focus_groups(&mut groups);

        assert_eq!(
            groups.len(),
            1,
            "Duplicate consecutive focus groups must merge into 1"
        );
        assert_eq!(groups[0].started_at, "2026-11-25T07:51:30Z");
        assert_eq!(
            groups[0].ended_at, None,
            "Merged active group must stay open"
        );
        assert_eq!(
            groups[0].steps.len(),
            5,
            "All 5 steps (including 2 distinct SKILL.md reads) must be preserved without doubling to 10"
        );
        assert_eq!(groups[0].steps[2].call_id.as_deref(), Some("call_3"));
        assert_eq!(groups[0].steps[3].call_id.as_deref(), Some("call_4"));
        assert_eq!(groups[0].steps[3].status, "running");
    }

    #[test]
    fn dedup_session_diffs_removes_identical_unreverted_hunks() {
        let mut diffs = vec![
            FileDiffPreview {
                file_path: "c:\\Users\\ongch\\Desktop\\NOVA\\src\\App.tsx".into(),
                added_lines: 4,
                removed_lines: 1,
                unified_diff: "@@ -1,2 +1,5 @@\n+const a = 1;".into(),
                timestamp: "2026-11-25T07:52:10Z".into(),
                start_line: Some(1),
                undo_target: None,
                undo_replacement: None,
                reverted: false,
            },
            FileDiffPreview {
                file_path: "C:/Users/ongch/Desktop/NOVA/src/App.tsx".into(),
                added_lines: 4,
                removed_lines: 1,
                unified_diff: "@@ -1,2 +1,5 @@\n+const a = 1;\n".into(),
                timestamp: "2026-11-25T07:52:05Z".into(),
                start_line: Some(1),
                undo_target: None,
                undo_replacement: None,
                reverted: false,
            },
        ];
        dedup_session_diffs(&mut diffs);
        assert_eq!(diffs.len(), 1);
    }

    #[test]
    fn apply_insights_skips_premature_backfill_and_protects_newer_bg_turn() {
        let mut sess = AgentSession {
            conversation_id: "c1".into(),
            agent: "antigravity".into(),
            runtime_provider: Some(AgentProvider::Agy),
            runtime_sandbox: None,
            runtime_approval: None,
            runtime_model: None,
            runtime_effort: None,
            runtime_permission_preset: None,
            workspace_path: "c:\\repo".into(),
            workspace_name: "repo".into(),
            git_branch: None,
            model_name: None,
            custom_title: None,
            last_user_input: Some("turn 2".into()),
            status: "active".into(),
            phase: "thinking".into(),
            current_focus: None,
            mid_process_note: Some("Warm session — reasoning…".into()),
            latest_thinking: None,
            latest_output: None,
            plan_steps: Vec::new(),
            focus_groups: Vec::new(),
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            turns: vec![
                SessionTurn {
                    id: "turn-1".into(),
                    user_prompt: "turn 1".into(),
                    assistant_output: Some("old output".into()),
                    thinking: None,
                    model_name: None,
                    tool_calls_count: 1,
                    files_touched_count: 0,
                    focus_groups: Vec::new(),
                    diffs: Vec::new(),
                    question_exchanges: Vec::new(),
                    artifacts: Vec::new(),
                    started_at: None,
                    completed_at: None,
                    is_active: false,
                    checkpoint: None,
                },
                SessionTurn {
                    id: "turn-2".into(),
                    user_prompt: "turn 2".into(),
                    assistant_output: None,
                    thinking: None,
                    model_name: None,
                    tool_calls_count: 0,
                    files_touched_count: 0,
                    focus_groups: Vec::new(),
                    diffs: Vec::new(),
                    question_exchanges: Vec::new(),
                    artifacts: Vec::new(),
                    started_at: None,
                    completed_at: None,
                    is_active: true,
                    checkpoint: None,
                },
            ],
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
            started_at: "2026-11-25T07:50:00Z".into(),
            updated_at: "2026-11-25T07:51:00Z".into(),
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
        };

        let stale_ins = TranscriptInsights {
            has_explicit_turn: true,
            user_prompt: Some("turn 1".into()),
            latest_output: Some("old output".into()),
            turns: vec![sess.turns[0].clone()],
            ..Default::default()
        };
        assert!(!apply_insights_to_session(&mut sess, stale_ins, true));
        assert_eq!(sess.last_user_input.as_deref(), Some("turn 2"));
        assert_eq!(sess.turns.len(), 2);
        assert!(sess.latest_output.is_none());

        // Same turn, allow_structural_backfill = false must NOT inject transcript focus_groups
        sess.bg_running = false;
        let same_turn_ins = TranscriptInsights {
            has_explicit_turn: true,
            user_prompt: Some("turn 2".into()),
            focus_groups: vec![FocusGroup {
                id: "fg-1".into(),
                title: "Reading files".into(),
                explicit_focus: true,
                pre_text: None,
                started_at: "2026-11-25T07:51:01Z".into(),
                ended_at: None,
                steps: Vec::new(),
            }],
            turns: sess.turns.clone(),
            ..Default::default()
        };
        let _ = apply_insights_to_session(&mut sess, same_turn_ins, false);
        assert!(
            sess.focus_groups.is_empty(),
            "Backfill must stay disabled while hooks manage live focus_groups"
        );
    }

    #[test]
    fn clean_user_prompt_preserves_multiline_formatting_and_full_length() {
        let long_body = format!(
            "<USER_REQUEST>\nFix the following UI issues:\n1. Make prompt expandable\n2. Preserve code indentation:\n```ts\nconst x = () => {{\n  return {};\n}};\n```\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nuploaded 1 image(s):\n</ADDITIONAL_METADATA>",
            "a".repeat(600)
        );
        let cleaned = clean_user_prompt(&long_body).expect("should clean prompt");
        assert!(cleaned.contains("1. Make prompt expandable\n2. Preserve code indentation:"));
        assert!(cleaned.contains("  return aaaaa"));
        assert!(
            cleaned.len() > 600,
            "full prompt must not be truncated at 240 chars"
        );
        assert!(!cleaned.contains("ADDITIONAL_METADATA"));

        let spaced_paragraphs = "<USER_REQUEST>\nhey i let gpt do thing\n\nbecaseu of compact space\n\n\nget it\n</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(spaced_paragraphs).as_deref(),
            Some("hey i let gpt do thing\n\nbecaseu of compact space\n\n\nget it"),
            "must preserve exact blank lines and paragraph spacing typed by the user"
        );
    }

    #[test]
    fn clean_user_prompt_strips_legacy_and_tagged_handoff_context() {
        let legacy = "<USER_REQUEST>[Context from preceding Antigravity IDE session in workspace `NOVA`:\nLast user request: start git init here remote url https://github.com/0NGKUNG/NOVA.git\nLast assistant summary: Git is initialized in `C:\\Users\\ongch\\Desktop\\NOVA`, connected [README.md](file:///C:/README.md).]\n\nexpand able to see full promt\ncorrect the promt format</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(legacy).as_deref(),
            Some("expand able to see full promt\ncorrect the promt format")
        );

        let tagged = "<USER_REQUEST><NOVA_HANDOFF_CONTEXT>\nWorkspace: `NOVA`\nLast user request: init\nLast assistant summary: done\n</NOVA_HANDOFF_CONTEXT>\n\nPlease run tests and verify build</USER_REQUEST>";
        assert_eq!(
            clean_user_prompt(tagged).as_deref(),
            Some("Please run tests and verify build")
        );
    }

    #[test]
    fn clean_user_prompt_formats_screenshot_attachment_cleanly() {
        let with_snip = "Check alignment on top bar\n\n[Attached Screenshot: `C:\\Users\\ongch\\AppData\\Local\\Temp\\nova-snip-123.png` — inspect this image file with read_file]";
        assert_eq!(
            clean_user_prompt(with_snip).as_deref(),
            Some("Check alignment on top bar\n\n📎 Attached screenshot: `nova-snip-123.png`")
        );

        let with_multi = "Compare these two designs\n\n[Attached Images — inspect each image file with read_file:\n- `C:\\Users\\ongch\\AppData\\Local\\NOVA\\snips\\mockup-1.png`\n- `C:\\Users\\ongch\\AppData\\Local\\NOVA\\snips\\photo-2.jpg`]";
        assert_eq!(
            clean_user_prompt(with_multi).as_deref(),
            Some("Compare these two designs\n\n📎 Attached images: `mockup-1.png`, `photo-2.jpg`")
        );
    }

    #[test]
    fn extract_questions_and_artifacts_support_protojson_and_live_hook_shapes() {
        use super::{
            extract_artifact_metadata, extract_question_items, parse_question_result_answers,
        };
        use serde_json::json;

        // 1. Stringified protojson `questions` from `transcript.jsonl`
        let tr_args = json!({
            "questions": "[{\"options\":[\"(Recommended) Aura Waveform Bars\",\"Cosmic NOVA Star\"],\"question\":\"Which right-side indicator fits NOVA's theme best?\"},{\"options\":[\"Apple Blur-Glide\",\"Crisp Slot Flip\"],\"is_multi_select\":true,\"question\":\"Which text-appear animation do you want?\"}]"
        });
        let qs = extract_question_items(&tr_args).expect("should parse transcript questions");
        assert_eq!(qs.len(), 2);
        assert_eq!(
            qs[0].question,
            "Which right-side indicator fits NOVA's theme best?"
        );
        assert_eq!(qs[0].options.len(), 2);
        assert!(!qs[0].is_multi_select);
        assert!(qs[1].is_multi_select);

        // 2. Direct JSON array `questions` from `PreToolUse` hook
        let hook_args = json!({
            "questions": [
                {
                    "question": "Pick deployment target",
                    "options": ["Vercel", "Cloudflare"],
                    "is_multi_select": false
                }
            ]
        });
        let hqs = extract_question_items(&hook_args).expect("should parse hook questions");
        assert_eq!(hqs.len(), 1);
        assert_eq!(hqs[0].options, vec!["Vercel", "Cloudflare"]);

        // 3. Parse `A1:` / `A2:` tool result
        let tool_res = "Created At: 2026-11-27T12:01:26+07:00\nCompleted At: 2026-11-27T12:05:36+07:00\nA1: (Recommended) Aura Waveform Bars\nA2: Apple Blur-Glide";
        let (answers, skipped) = parse_question_result_answers(tool_res, 2);
        assert!(!skipped);
        assert_eq!(
            answers,
            vec!["(Recommended) Aura Waveform Bars", "Apple Blur-Glide"]
        );

        // 4. Extract `ArtifactMetadata` from `write_file`
        let art_args = json!({
            "Path": "C:\\Users\\ongch\\.gemini\\antigravity\\brain\\abc\\implementation_plan.md",
            "ArtifactMetadata": "{\"RequestFeedback\":true,\"Summary\":\"Implementation plan for ask_question support\",\"UserFacing\":true}"
        });
        let art = extract_artifact_metadata("write_file", &art_args, None, "2026-11-27T05:10:00Z")
            .expect("should extract artifact metadata");
        assert_eq!(art.file_name, "implementation_plan.md");
        assert!(art.request_feedback);
        assert!(art.user_facing);
        assert_eq!(art.summary, "Implementation plan for ask_question support");
    }

    #[test]
    fn embed_runtime_normalizes_file_uris_and_injects_theme_and_resize_bridge() {
        use super::{inject_nova_embed_runtime, normalize_embed_file_path};

        assert_eq!(
            normalize_embed_file_path(
                "file:///C:/Users/ongch/.gemini/antigravity-cli/brain/123/my%20widget.html#top"
            ),
            "C:/Users/ongch/.gemini/antigravity-cli/brain/123/my widget.html"
        );
        assert_eq!(
            normalize_embed_file_path("file:///home/dev/.gemini/antigravity/brain/1/demo.html"),
            "/home/dev/.gemini/antigravity/brain/1/demo.html"
        );

        let raw = "<!DOCTYPE html><html><head><title>Demo</title></head><body class=\"bg-transparent\"><div>Hello</div></body></html>";
        let out = inject_nova_embed_runtime(raw, "nova-emb-42", true);
        assert!(out.contains("id=\"nova-agent-embed-vars\""));
        assert!(out.contains("--card:"));
        assert!(out.contains("--foreground:"));
        assert!(out.contains("nova-agent-embed-resize"));
        assert!(out.contains("\"nova-emb-42\""));
        let style_idx = out.find("nova-agent-embed-vars").unwrap();
        let title_idx = out.find("<title>Demo</title>").unwrap();
        let script_idx = out.find("nova-agent-embed-bridge").unwrap();
        let body_end_idx = out.rfind("</body>").unwrap();
        assert!(
            style_idx < title_idx,
            "theme defaults must precede widget head tags"
        );
        assert!(
            script_idx < body_end_idx,
            "resize bridge must precede </body>"
        );
    }

    #[test]
    fn agent_adapters_isolate_image_prompts_and_emit_typed_stream_events() {
        use crate::agents::{adapter_for, AgentProvider, AgentStreamEvent};
        use std::path::PathBuf;

        let img = vec![PathBuf::from(r"C:\temp\shot.png")];

        let agy = adapter_for(AgentProvider::Agy);
        let agy_prompt = agy.format_prompt_with_images("Fix header", &img);
        assert!(
            agy_prompt.contains("read_file"),
            "AGY must include read_file hint"
        );

        let codex = adapter_for(AgentProvider::CodexCli);
        let codex_prompt = codex.format_prompt_with_images("Fix header", &img);
        assert_eq!(
            codex_prompt, "Fix header",
            "Codex CLI uses native --image flags and must never receive AGY read_file prompt text"
        );

        let cmd_start = codex
            .parse_stream_line(r#"{"type":"item.started","item":{"id":"cmd_1","type":"command_execution","command":"cargo test"}}"#)
            .expect("must parse command start");
        assert!(matches!(
            cmd_start,
            AgentStreamEvent::ToolStarted { ref tool_name, .. } if tool_name == "run_command"
        ));

        let cmd_done = codex
            .parse_stream_line(r#"{"type":"item.completed","item":{"id":"cmd_1","type":"command_execution","command":"cargo test","exit_code":0,"aggregated_output":"ok"}}"#)
            .expect("must parse command completion");
        assert!(matches!(
            cmd_done,
            AgentStreamEvent::ToolCompleted { ref status, .. } if status == "done"
        ));
    }

    #[test]
    fn agent_registry_descriptors_expose_all_registered_agents() {
        let descriptors = crate::agents::build_agent_descriptors();
        assert!(descriptors.iter().any(|d| d.id == AgentProvider::Agy));
        assert!(descriptors.iter().any(|d| d.id == AgentProvider::CodexCli));
        assert!(descriptors.iter().any(|d| d.id == AgentProvider::ClaudeCli));
        let agy = descriptors
            .iter()
            .find(|d| d.id == AgentProvider::Agy)
            .unwrap();
        assert!(
            !agy.models.is_empty(),
            "AGY descriptor must carry its model catalog"
        );
        assert_eq!(agy.default_permission_preset, "auto");
        let preset_ids: Vec<&str> = agy
            .permission_presets
            .iter()
            .map(|p| p.id.as_str())
            .collect();
        assert_eq!(
            preset_ids,
            vec!["auto", "accept-edits", "default", "plan", "full_access"],
            "AGY CLI must expose exact native agy acp modes plus Full Access"
        );
    }

    #[test]
    fn agy_live_models_parser_and_error_stream_events_are_accurate() {
        use crate::agents::{adapter_for, agy, AgentProvider, AgentStreamEvent};

        let sample = "\
Fetching available models...\n\
gemini-4-carbon-high\tGemini 4 Carbon (High)\n\
gemini-4-carbon-low\tGemini 4 Carbon (Low)\n\
gemini-4-carbon-medium\tGemini 4 Carbon (Medium)\n\
gemini-4-neon-xhigh\tGemini 4 Neon (XHigh)\n\
gemini-4-neon-medium\tGemini 4 Neon (Medium)\n\
gemini-4-hydrogen-high\tGemini 4 Hydrogen (High)\n\
gemini-4-hydrogen-xhigh\tGemini 4 Hydrogen (XHigh)\n\
gemini-pro-orchestrator-neon\tOrchestrator (Neon)\n\
gemini-pro-orchestrator\tOrchestrator (Carbon)\n\
gemini-pro-orchestrator-argon\tOrchestrator (Argon)\n\
claude-opus-5-5-low\tClaude Opus 5.5 (Low)\n\
claude-opus-5-5-high\tClaude Opus 5.5 (High)\n\
claude-sonnet-5-5-medium\tClaude Sonnet 5.5 (Medium)\n\
claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)\n\
gpt-oss-120b-medium\tGPT-OSS 120B (Medium)\n";

        let models = agy::parse_agy_models_output(sample);
        let carbon = models.iter().find(|m| m.id == "gemini-4-carbon").unwrap();
        assert_eq!(carbon.name, "Gemini 4 Carbon");
        assert_eq!(carbon.supported_efforts, vec!["low", "medium", "high"]);
        assert!(carbon.effort_in_slug);

        let neon = models.iter().find(|m| m.id == "gemini-4-neon").unwrap();
        assert_eq!(neon.supported_efforts, vec!["medium", "xhigh"]);

        // All `gemini-pro-orchestrator*` variants collapse into one unified `Orchestrator` row
        assert_eq!(
            models
                .iter()
                .filter(|m| agy::is_orchestrator_model_id(&m.id))
                .count(),
            1
        );
        let orch = models
            .iter()
            .find(|m| m.id == "gemini-pro-orchestrator")
            .unwrap();
        assert_eq!(orch.name, "Orchestrator");
        let orch_cfg = orch
            .orchestrator
            .as_ref()
            .expect("Orchestrator must expose role config");
        let planner_ids: Vec<&str> = orch_cfg.planners.iter().map(|p| p.id.as_str()).collect();
        let executor_ids: Vec<&str> = orch_cfg.executors.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(
            planner_ids,
            vec!["gemini-4-neon", "gemini-4-carbon", "claude-opus-5-5"]
        );
        assert_eq!(
            executor_ids,
            vec!["gemini-4-hydrogen", "gemini-4-neon", "claude-sonnet-5-5"]
        );
        assert_eq!(
            orch_cfg.planners[0].supported_efforts,
            vec!["medium", "xhigh"]
        );

        let gpt_oss = models
            .iter()
            .find(|m| m.id == "gpt-oss-120b-medium")
            .unwrap();
        assert!(
            gpt_oss.supported_efforts.is_empty(),
            "single-variant slug stays 1-click"
        );

        assert!(agy::model_slug_has_effort_suffix("gemini-4-neon-max"));
        assert_eq!(agy::normalize_permission_preset(Some("follow_agy")), "auto");
        assert_eq!(agy::normalize_permission_preset(Some("smart")), "auto");
        assert_eq!(
            agy::normalize_permission_preset(Some("accept_edits")),
            "accept-edits"
        );
        assert_eq!(agy::normalize_permission_preset(Some("review")), "default");
        assert_eq!(agy::normalize_permission_preset(Some("plan")), "plan");
        assert_eq!(
            agy::normalize_permission_preset(Some("turbo")),
            "full_access"
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("auto"),
            (Some("auto"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("accept-edits"),
            (Some("accept-edits"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("default"),
            (Some("default"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("plan"),
            (Some("plan"), false)
        );
        assert_eq!(
            agy::resolve_cli_flags_for_preset("full_access"),
            (None, true)
        );

        let allowed_orch = vec![
            "gemini-pro-orchestrator-neon".to_string(),
            "gemini-pro-orchestrator".to_string(),
            "gemini-pro-orchestrator-argon".to_string(),
        ];
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("gemini-4-neon-high"), &allowed_orch),
            "gemini-pro-orchestrator-neon"
        );
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("gemini-4-carbon-high"), &allowed_orch),
            "gemini-pro-orchestrator"
        );
        assert_eq!(
            agy::resolve_orchestrator_wire_model(Some("claude-opus-5-5-high"), &allowed_orch),
            "gemini-pro-orchestrator-neon"
        );

        let sample_cfg = serde_json::json!([
            {
                "id": "model",
                "options": [
                    { "value": "gemini-4-neon" },
                    { "value": "gemini-pro-orchestrator" },
                    { "value": "gemini-pro-orchestrator-neon" },
                    { "value": "gpt-oss-120b-medium" }
                ]
            }
        ]);
        assert_eq!(
            agy::resolve_acp_model_and_effort(Some("gemini-4-neon-high"), None, &sample_cfg),
            (Some("gemini-4-neon".to_string()), Some("high".to_string()))
        );
        assert_eq!(
            agy::resolve_acp_model_and_effort_with_orchestrator(
                Some("gemini-pro-orchestrator"),
                Some("high"),
                Some("gemini-4-carbon-high"),
                &sample_cfg
            ),
            (Some("gemini-pro-orchestrator".to_string()), None)
        );
        assert_eq!(
            agy::resolve_acp_model_and_effort(Some("gpt-oss-120b-medium"), None, &sample_cfg),
            (Some("gpt-oss-120b-medium".to_string()), None)
        );

        let agy_adapter = adapter_for(AgentProvider::Agy);
        let err_ev = agy_adapter
            .parse_stream_line(
                r#"{"event":"step_update","step_update":{"step_type":"error_message","message":"Rate limit hit"}}"#,
            )
            .expect("must parse step_update error_message");
        assert!(matches!(
            err_ev,
            AgentStreamEvent::ErrorMessage { ref message } if message == "Rate limit hit"
        ));
    }

    #[test]
    fn codex_service_tiers_parse_and_resolve_accurately() {
        use crate::agents::codex_cli;

        let bundled = br#"{
            "models": [
                {
                    "slug": "gpt-6.2-sol",
                    "display_name": "GPT-6.2-Sol",
                    "description": "Fast, go-to model",
                    "visibility": "list",
                    "default_reasoning_level": "medium",
                    "supported_reasoning_levels": [
                        { "effort": "low" },
                        { "effort": "medium" },
                        { "effort": "high" },
                        { "effort": "xhigh" },
                        { "effort": "max" },
                        { "effort": "ultra" }
                    ],
                    "default_service_tier": null,
                    "service_tiers": [
                        {
                            "id": "priority",
                            "name": "Fast",
                            "description": "2x speed, increased usage"
                        }
                    ]
                }
            ]
        }"#;

        let models = codex_cli::parse_codex_bundled_models(bundled);
        assert_eq!(models.len(), 1);
        assert_eq!(
            models[0].supported_efforts,
            vec!["low", "medium", "high", "xhigh", "max", "ultra"]
        );
        assert_eq!(models[0].service_tiers.len(), 1);
        assert_eq!(models[0].service_tiers[0].id, "priority");
        assert_eq!(models[0].service_tiers[0].name, "Fast");
        assert_eq!(
            models[0].service_tiers[0].description.as_deref(),
            Some("2x speed, increased usage")
        );

        assert_eq!(
            codex_cli::resolve_codex_service_tier(Some("priority")),
            Some("priority")
        );
        assert_eq!(
            codex_cli::resolve_codex_service_tier(Some("fast")),
            Some("priority")
        );
        assert_eq!(
            codex_cli::resolve_codex_service_tier(Some("flex")),
            Some("flex")
        );
        assert_eq!(
            codex_cli::resolve_codex_service_tier(Some("standard")),
            None
        );
        assert_eq!(codex_cli::resolve_codex_service_tier(Some("")), None);
        assert_eq!(codex_cli::resolve_codex_service_tier(None), None);
    }

    #[test]
    fn chat_history_metadata_sanitizes_titles_extracts_projects_and_sorts_pins_first() {
        assert_eq!(sanitize_custom_chat_title("   "), None);
        assert_eq!(
            sanitize_custom_chat_title("  Fix\n  sidebar\tlayout  "),
            Some("Fix sidebar layout".to_string())
        );
        let long_title = "a".repeat(150);
        assert_eq!(sanitize_custom_chat_title(&long_title).unwrap().len(), 120);

        assert_eq!(
            workspace_display_name(r"C:\Users\ongch\Desktop\NOVA\"),
            "NOVA"
        );
        assert_eq!(workspace_display_name("/home/dev/my-app"), "my-app");
        assert_eq!(workspace_display_name("   "), "");

        let mut sessions = vec![
            PastCliSession {
                session_id: "s-new".into(),
                cwd: r"C:\Users\ongch\Desktop\NOVA".into(),
                workspace_name: "NOVA".into(),
                title: "Newest unpinned".into(),
                original_title: Some("Newest unpinned".into()),
                custom_title: None,
                updated_at: "2026-12-01T12:00:00Z".into(),
                already_open: false,
                pinned: false,
                pinned_at: None,
            },
            PastCliSession {
                session_id: "s-pin-old".into(),
                cwd: r"C:\Users\ongch\Desktop\Other".into(),
                workspace_name: "Other".into(),
                title: "Custom pinned".into(),
                original_title: Some("Old chat".into()),
                custom_title: Some("Custom pinned".into()),
                updated_at: "2026-11-20T08:00:00Z".into(),
                already_open: false,
                pinned: true,
                pinned_at: Some("2026-12-01T09:00:00Z".into()),
            },
            PastCliSession {
                session_id: "s-pin-new".into(),
                cwd: r"C:\Users\ongch\Desktop\NOVA".into(),
                workspace_name: "NOVA".into(),
                title: "Recent pin".into(),
                original_title: Some("Recent pin".into()),
                custom_title: None,
                updated_at: "2026-11-21T08:00:00Z".into(),
                already_open: false,
                pinned: true,
                pinned_at: Some("2026-12-01T11:00:00Z".into()),
            },
        ];

        sort_past_cli_sessions(&mut sessions);
        let ordered_ids: Vec<&str> = sessions.iter().map(|s| s.session_id.as_str()).collect();
        assert_eq!(ordered_ids, vec!["s-pin-new", "s-pin-old", "s-new"]);
    }

    #[test]
    fn manage_session_queue_updates_deletes_and_validates_bounds() {
        let mut queue = vec!["first".to_string(), "second".to_string()];

        let err_oob = mutate_queued_messages(&mut queue, "delete", 2, None).unwrap_err();
        assert_eq!(err_oob, "Queued message not found");

        let err_empty = mutate_queued_messages(&mut queue, "update", 0, Some("   ")).unwrap_err();
        assert_eq!(err_empty, "Queued message cannot be empty");

        let updated = mutate_queued_messages(&mut queue, "update", 1, Some("  edited second  "))
            .expect("update should succeed");
        assert_eq!(updated["ok"], true);
        assert_eq!(queue, vec!["first".to_string(), "edited second".to_string()]);

        let deleted =
            mutate_queued_messages(&mut queue, "delete", 0, None).expect("delete should succeed");
        assert_eq!(deleted["removedPrompt"], "first");
        assert_eq!(queue, vec!["edited second".to_string()]);
    }

    #[test]
    fn normalize_workspace_key_matches_slash_and_prefix_variants() {
        assert_eq!(
            normalize_workspace_key(r"\\?\C:\Users\ongch\Desktop\NOVA\"),
            "c:/users/ongch/desktop/nova"
        );
        assert_eq!(
            normalize_workspace_key("C:/Users/ongch/Desktop/NOVA"),
            "c:/users/ongch/desktop/nova"
        );
        assert_eq!(normalize_workspace_key("   "), "");
    }
}
