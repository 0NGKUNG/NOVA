//! OpenAI Codex CLI (`codex.exe`) adapter.
//!
//! Owns Codex binary discovery, bundled model catalog, one-shot/resumable JSONL
//! turn spawning, typed stream event parsing (commands, file changes, reasoning,
//! responses), native `--image` attachment handling, and `app-server` usage reads.

use super::{
    silent_std_command, silent_tokio_command, AgentAdapter, AgentProvider, AgentStreamEvent,
    AgentTurnRequest, BoxFuture,
};
use crate::models::{
    AgentAccountProfile, AgentAccountUsageEntry, AgentCapabilities, AgentModelOption,
    AgentPermissionOption, AgentServiceTierOption, AgentUsageSnapshot, AgentUsageWindow,
    CodexModelOption, NovaSettings, PastCliSession,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

const NOVA_DEFAULT_CODEX_PROFILE_ID: &str = "__nova-default";

pub fn default_codex_home() -> Option<PathBuf> {
    ensure_nova_default_codex_home().ok()
}

pub fn ensure_nova_default_codex_home() -> Result<PathBuf, String> {
    ensure_codex_profile_dir(NOVA_DEFAULT_CODEX_PROFILE_ID)
}

fn collect_rollout_files(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if entry.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
            collect_rollout_files(&path, out);
        } else if path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with("rollout-") && n.ends_with(".jsonl"))
        {
            out.push(path);
        }
    }
}

fn rollout_cwd(path: &Path) -> Option<String> {
    use std::io::{BufRead, BufReader};
    let file = std::fs::File::open(path).ok()?;
    for line in BufReader::new(file).lines().take(8).flatten() {
        let value: Value = serde_json::from_str(&line).ok()?;
        if value.get("type").and_then(Value::as_str) == Some("session_meta") {
            return value
                .pointer("/payload/cwd")
                .and_then(Value::as_str)
                .map(str::to_string);
        }
    }
    None
}

fn rollout_id(path: &Path) -> Option<String> {
    let stem = path.file_stem()?.to_str()?;
    if !stem.starts_with("rollout-") {
        return None;
    }
    let id = stem.get(stem.len().checked_sub(36)?..)?;
    uuid::Uuid::parse_str(id).ok()?;
    Some(id.to_string())
}

fn rollout_title(path: &Path) -> Option<String> {
    use std::io::{BufRead, BufReader};
    let file = std::fs::File::open(path).ok()?;
    for line in BufReader::new(file).lines().take(256).flatten() {
        let Ok(value) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if value.get("type").and_then(Value::as_str) != Some("response_item")
            || value.pointer("/payload/role").and_then(Value::as_str) != Some("user")
        {
            continue;
        }
        let Some(content) = value.pointer("/payload/content").and_then(Value::as_array) else {
            continue;
        };
        for part in content {
            let Some(text) = part.get("text").and_then(Value::as_str) else {
                continue;
            };
            let Some(first_line) = text.lines().map(str::trim).find(|line| !line.is_empty()) else {
                continue;
            };
            if first_line.starts_with("<environment_context>") {
                continue;
            }
            return Some(first_line.chars().take(120).collect());
        }
    }
    None
}

pub fn list_past_codex_sessions(
    codex_home: Option<PathBuf>,
    workspace_path: Option<&str>,
) -> Result<Vec<PastCliSession>, String> {
    let home = codex_home
        .or_else(default_codex_home)
        .ok_or_else(|| "Could not determine the Codex home directory.".to_string())?;
    let index_path = home.join("session_index.jsonl");
    let index = match std::fs::read_to_string(&index_path) {
        Ok(index) => index,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(format!("Could not read Codex session index: {error}")),
    };
    let mut rollout_files = Vec::new();
    collect_rollout_files(&home.join("sessions"), &mut rollout_files);

    let wanted = workspace_path.map(|p| p.trim_end_matches(['\\', '/']).to_ascii_lowercase());
    let matches_workspace = |cwd: &str| {
        !wanted
            .as_deref()
            .is_some_and(|want| cwd.trim_end_matches(['\\', '/']).to_ascii_lowercase() != want)
    };
    let mut sessions = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for line in index.lines() {
        let Ok(row) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        let Some(id) = row
            .get("id")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let Some(path) = rollout_files.iter().find(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n.contains(id))
        }) else {
            continue;
        };
        let Some(cwd) = rollout_cwd(path) else {
            continue;
        };
        if crate::chat::is_chat_sandbox_path(&cwd)
            || !matches_workspace(&cwd)
            || !seen.insert(id.to_string())
        {
            continue;
        }
        let workspace_name = Path::new(&cwd)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| cwd.clone());
        let title = row
            .get("thread_name")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Codex session")
            .to_string();
        let updated_at = row
            .get("updated_at")
            .map(|v| {
                v.as_str()
                    .map(str::to_string)
                    .unwrap_or_else(|| v.to_string())
            })
            .unwrap_or_default();
        sessions.push(PastCliSession {
            session_id: id.to_string(),
            cwd,
            workspace_name,
            title: title.clone(),
            original_title: Some(title),
            custom_title: None,
            updated_at,
            already_open: false,
            pinned: false,
            pinned_at: None,
        });
    }
    for path in &rollout_files {
        let Some(id) = rollout_id(path) else {
            continue;
        };
        if seen.contains(&id) {
            continue;
        }
        let Some(cwd) = rollout_cwd(path) else {
            continue;
        };
        if crate::chat::is_chat_sandbox_path(&cwd) || !matches_workspace(&cwd) {
            continue;
        }
        let workspace_name = Path::new(&cwd)
            .file_name()
            .map(|name| name.to_string_lossy().to_string())
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| cwd.clone());
        let title = rollout_title(path).unwrap_or_else(|| "Codex session".to_string());
        let updated_at = std::fs::metadata(path)
            .ok()
            .and_then(|meta| meta.modified().ok())
            .map(|time| chrono::DateTime::<chrono::Utc>::from(time).to_rfc3339())
            .unwrap_or_default();
        seen.insert(id.clone());
        sessions.push(PastCliSession {
            session_id: id,
            cwd,
            workspace_name,
            title: title.clone(),
            original_title: Some(title),
            custom_title: None,
            updated_at,
            already_open: false,
            pinned: false,
            pinned_at: None,
        });
    }
    crate::state::sort_past_cli_sessions(&mut sessions);
    Ok(sessions)
}

pub struct CodexAdapter;

pub static CODEX_ADAPTER: CodexAdapter = CodexAdapter;

fn cached_cli_version() -> Option<String> {
    static VERSION: OnceLock<Option<String>> = OnceLock::new();
    VERSION
        .get_or_init(|| {
            let cli = resolve_cli_path()?;
            let output = silent_std_command(cli).arg("--version").output().ok()?;
            if !output.status.success() {
                return None;
            }
            let raw = String::from_utf8_lossy(&output.stdout);
            raw.split_whitespace()
                .find(|part| part.chars().next().is_some_and(|c| c.is_ascii_digit()))
                .map(str::to_string)
        })
        .clone()
}

fn codex_tier_cache() -> &'static Mutex<Option<String>> {
    static TIER: OnceLock<Mutex<Option<String>>> = OnceLock::new();
    TIER.get_or_init(|| Mutex::new(None))
}

fn cached_account_tier() -> Option<String> {
    let state_path = crate::agy_hooks::nova_data_dir().join("state.json");
    if let Ok(raw) = std::fs::read_to_string(state_path) {
        if let Ok(state) = serde_json::from_str::<Value>(&raw) {
            let config = state.pointer("/settings/agentConfigs/codex_cli");
            if let Some(active) = config
                .and_then(|v| v.get("activeAccountId"))
                .and_then(Value::as_str)
            {
                if active != "default" {
                    return config
                        .and_then(|v| v.get("accounts"))
                        .and_then(Value::as_array)
                        .and_then(|accounts| {
                            accounts
                                .iter()
                                .find(|a| a.get("id").and_then(Value::as_str) == Some(active))
                        })
                        .and_then(|account| account.get("planType"))
                        .and_then(Value::as_str)
                        .and_then(|tier| format_plan_type(Some(tier)));
                }
            }
        }
    }
    codex_tier_cache().lock().ok()?.clone()
}

pub fn set_cached_account_tier(tier: Option<String>) -> bool {
    if let Ok(mut cached) = codex_tier_cache().lock() {
        if *cached == tier {
            return false;
        }
        *cached = tier;
        return true;
    }
    false
}

pub fn resolve_cli_path() -> Option<PathBuf> {
    static CODEX_CLI_PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
    CODEX_CLI_PATH
        .get_or_init(|| {
            let out = silent_std_command("where.exe")
                .arg("codex.exe")
                .output()
                .ok()?;
            if !out.status.success() {
                return None;
            }
            let candidate = String::from_utf8_lossy(&out.stdout)
                .lines()
                .map(str::trim)
                .find(|line| !line.is_empty())
                .map(PathBuf::from)?;
            candidate.is_file().then_some(candidate)
        })
        .clone()
}

/// Normalizes a requested Codex service/speed tier into a valid `service_tier` config value.
pub fn resolve_codex_service_tier(raw: Option<&str>) -> Option<&'static str> {
    match raw
        .map(str::trim)
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "priority" | "fast" => Some("priority"),
        "flex" => Some("flex"),
        _ => None,
    }
}

/// Parses `codex debug models --bundled` JSON stdout into `AgentModelOption` entries
/// including `supported_efforts`, `service_tiers` (e.g. Fast / `priority`), and `default_service_tier`.
pub fn parse_codex_bundled_models(raw: &[u8]) -> Vec<AgentModelOption> {
    let Ok(catalog) = serde_json::from_slice::<Value>(raw) else {
        return Vec::new();
    };
    let Some(models) = catalog.get("models").and_then(Value::as_array) else {
        return Vec::new();
    };
    models
        .iter()
        .filter(|model| model.get("visibility").and_then(Value::as_str) == Some("list"))
        .filter_map(|model| {
            let id = model.get("slug")?.as_str()?.to_string();
            let name = model.get("display_name")?.as_str()?.to_string();
            let supported_efforts = model
                .get("supported_reasoning_levels")?
                .as_array()?
                .iter()
                .filter_map(|level| level.get("effort")?.as_str().map(str::to_string))
                .collect::<Vec<_>>();
            if supported_efforts.is_empty() {
                return None;
            }
            let default_effort = model
                .get("default_reasoning_level")
                .and_then(Value::as_str)
                .unwrap_or("medium")
                .to_string();
            let hint = model
                .get("description")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let service_tiers = model
                .get("service_tiers")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|tier| {
                            let tid = tier.get("id")?.as_str()?.trim();
                            let tname = tier.get("name")?.as_str()?.trim();
                            if tid.is_empty() || tname.is_empty() {
                                return None;
                            }
                            let tdesc = tier
                                .get("description")
                                .and_then(Value::as_str)
                                .map(str::trim)
                                .filter(|s| !s.is_empty())
                                .map(str::to_string);
                            Some(AgentServiceTierOption {
                                id: tid.to_string(),
                                name: tname.to_string(),
                                description: tdesc,
                            })
                        })
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            let default_service_tier = model
                .get("default_service_tier")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            Some(AgentModelOption {
                id,
                name,
                hint,
                supported_efforts,
                default_effort: Some(default_effort),
                effort_in_slug: false,
                service_tiers,
                default_service_tier,
                orchestrator: None,
            })
        })
        .collect()
}

pub fn model_catalog(cli_path: &Path) -> Vec<AgentModelOption> {
    static CODEX_MODELS: OnceLock<Vec<AgentModelOption>> = OnceLock::new();
    CODEX_MODELS
        .get_or_init(|| {
            let Ok(output) = silent_std_command(cli_path.as_os_str())
                .args(["debug", "models", "--bundled"])
                .output()
            else {
                return Vec::new();
            };
            if !output.status.success() {
                return Vec::new();
            }
            parse_codex_bundled_models(&output.stdout)
        })
        .clone()
}

pub fn legacy_model_catalog(cli_path: &Path) -> Vec<CodexModelOption> {
    model_catalog(cli_path)
        .into_iter()
        .map(|m| CodexModelOption {
            id: m.id,
            name: m.name,
            supported_efforts: m.supported_efforts,
            default_effort: m.default_effort.unwrap_or_else(|| "medium".to_string()),
        })
        .collect()
}

/// Maps a named Codex permission preset (`ask` | `smart` | `review` | `full_access`)
/// into `(sandbox_mode, approval_policy)`.
pub fn resolve_permission_preset(preset: &str) -> (&'static str, &'static str) {
    match preset.trim() {
        "smart" => ("workspace-write", "approve-for-me"),
        "review" => ("read-only", "on-request"),
        "full_access" => ("danger-full-access", "never"),
        _ => ("workspace-write", "on-request"),
    }
}

fn codex_permission_presets() -> Vec<AgentPermissionOption> {
    vec![
        AgentPermissionOption {
            id: "ask".into(),
            label: "Ask for approval".into(),
            hint: "Read and edit workspace files; ask before leaving the workspace.".into(),
        },
        AgentPermissionOption {
            id: "smart".into(),
            label: "Approve for me".into(),
            hint: "Codex automatically reviews approval requests.".into(),
        },
        AgentPermissionOption {
            id: "full_access".into(),
            label: "Full Access".into(),
            hint: "Disable sandboxing and command approvals.".into(),
        },
        AgentPermissionOption {
            id: "review".into(),
            label: "Read Only".into(),
            hint: "Read workspace files without making changes.".into(),
        },
    ]
}

fn push_codex_usage_windows(
    windows: &mut Vec<AgentUsageWindow>,
    snapshot: &Value,
    bucket_id: &str,
) {
    let raw_group = snapshot
        .get("limitName")
        .and_then(Value::as_str)
        .filter(|name| !name.is_empty())
        .unwrap_or(bucket_id);
    let group_label = if raw_group.eq_ignore_ascii_case("codex") {
        "Codex Models".to_string()
    } else {
        raw_group.to_string()
    };

    for (slot, fallback_name) in [("primary", "Primary"), ("secondary", "Secondary")] {
        let Some(window) = snapshot.get(slot).filter(|value| !value.is_null()) else {
            continue;
        };
        let Some(used) = window.get("usedPercent").and_then(Value::as_f64) else {
            continue;
        };
        let minutes = window
            .get("windowDurationMins")
            .and_then(Value::as_u64)
            .map(|v| v as u32);
        let (window_badge, window_title) = match minutes {
            Some(300) => ("5h".to_string(), "Five Hour Limit Remaining".to_string()),
            Some(10_080) => ("weekly".to_string(), "Weekly Limit Remaining".to_string()),
            Some(value) if value >= 1_440 && value % 1_440 == 0 => {
                let d = value / 1_440;
                (format!("{d}d"), format!("{d}-Day Limit Remaining"))
            }
            Some(value) if value >= 60 && value % 60 == 0 => {
                let h = value / 60;
                (format!("{h}h"), format!("{h}-Hour Limit Remaining"))
            }
            Some(value) => (
                format!("{value}m"),
                format!("{value}-Minute Limit Remaining"),
            ),
            None => (
                fallback_name.to_ascii_lowercase(),
                format!("{fallback_name} Limit Remaining"),
            ),
        };
        let resets_at = window
            .get("resetsAt")
            .and_then(Value::as_i64)
            .and_then(|seconds| chrono::DateTime::from_timestamp(seconds, 0))
            .map(|timestamp| timestamp.to_rfc3339());
        windows.push(AgentUsageWindow {
            id: format!("{bucket_id}-{slot}"),
            name: window_title,
            group: Some(group_label.clone()),
            window: Some(window_badge),
            remaining_percent: (100.0 - used).round().clamp(0.0, 100.0) as u8,
            resets_at,
        });
    }
}

impl AgentAdapter for CodexAdapter {
    fn provider(&self) -> AgentProvider {
        AgentProvider::CodexCli
    }

    fn id(&self) -> &'static str {
        "codex_cli"
    }

    fn display_name(&self) -> &'static str {
        "Codex CLI"
    }

    fn short_name(&self) -> &'static str {
        "Codex"
    }

    fn icon_path(&self) -> &'static str {
        "/agent-codex.png"
    }

    fn capabilities(&self) -> AgentCapabilities {
        AgentCapabilities {
            persistent_stream: false,
            resume: true,
            model_selection: true,
            effort_selection: true,
            ide_hook_observation: false,
            image_attachments: true,
            usage_tracking: true,
        }
    }

    fn resolve_cli_path(&self) -> Option<PathBuf> {
        resolve_cli_path()
    }

    fn missing_cli_error(&self) -> &'static str {
        "Codex CLI (codex.exe) was not found on PATH."
    }

    fn list_models(&self, cli_path: Option<&Path>) -> Vec<AgentModelOption> {
        cli_path.map(model_catalog).unwrap_or_default()
    }

    fn permission_presets(&self) -> Vec<AgentPermissionOption> {
        codex_permission_presets()
    }

    fn default_permission_preset(&self) -> &'static str {
        "ask"
    }

    fn cli_version(&self) -> Option<String> {
        cached_cli_version()
    }

    fn account_tier(&self) -> Option<String> {
        cached_account_tier()
    }

    fn format_prompt_with_images(&self, prompt: &str, images: &[PathBuf]) -> String {
        // Codex CLI attaches images natively via `--image <path>`; do NOT inject AGY's `read_file` prompt text.
        let base = prompt.trim();
        if base.is_empty() && !images.is_empty() {
            "Inspect the attached image(s) and address what they show.".to_string()
        } else {
            base.to_string()
        }
    }

    fn spawn_turn(&self, cli_path: &Path, req: &AgentTurnRequest<'_>) -> Result<Child, String> {
        let sandbox = match req.sandbox_mode.unwrap_or("workspace-write") {
            "read-only" => "read-only",
            "danger-full-access" => "danger-full-access",
            _ => "workspace-write",
        };
        let approval = match req.approval_policy.unwrap_or("on-request") {
            "approve-for-me" => "approve-for-me",
            "never" => "never",
            _ => "on-request",
        };

        let mut cmd = silent_std_command(cli_path.as_os_str());
        cmd.current_dir(req.workspace_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        if let Some(home) = req.account_home {
            cmd.env("CODEX_HOME", home);
        }

        let has_resume = req
            .resume_conversation_id
            .is_some_and(|value| !value.trim().is_empty());

        if has_resume {
            if req.fork_session {
                cmd.args(["exec", "fork", "--json", "--skip-git-repo-check"]);
            } else {
                cmd.args(["exec", "resume", "--json"]);
            }
            cmd.args(["--config", &format!("sandbox_mode=\"{sandbox}\"")]);
            if approval == "never" {
                cmd.arg("--dangerously-bypass-approvals-and-sandbox");
            } else {
                let resume_approval = if approval == "approve-for-me" {
                    "on-request"
                } else {
                    approval
                };
                cmd.args([
                    "--config",
                    &format!("approval_policy=\"{resume_approval}\""),
                ]);
            }
        } else {
            cmd.args([
                "exec",
                "--json",
                "--sandbox",
                sandbox,
                "--skip-git-repo-check",
            ]);
            if approval == "approve-for-me" {
                cmd.arg("--approve-for-me");
            } else if approval == "never" {
                cmd.arg("--dangerously-bypass-approvals-and-sandbox");
            } else {
                cmd.args(["--config", &format!("approval_policy=\"{approval}\"")]);
            }
        }

        if let Some(model) = req
            .model
            .map(str::trim)
            .filter(|v| !v.is_empty() && !v.eq_ignore_ascii_case("auto"))
        {
            cmd.args(["--model", model]);
        }
        if let Some(effort) = req
            .effort
            .map(str::trim)
            .filter(|v| matches!(*v, "low" | "medium" | "high" | "xhigh" | "max" | "ultra"))
        {
            cmd.args(["--config", &format!("model_reasoning_effort=\"{effort}\"")]);
        }
        if let Some(tier) = resolve_codex_service_tier(req.service_tier) {
            cmd.args(["--config", &format!("service_tier=\"{tier}\"")]);
        }
        for image in req.images {
            cmd.arg("--image").arg(image);
        }
        if let Some(thread_id) = req
            .resume_conversation_id
            .map(str::trim)
            .filter(|v| !v.is_empty())
        {
            cmd.arg(thread_id);
        }
        cmd.arg(req.prompt);

        cmd.spawn()
            .map_err(|error| format!("Failed to start Codex CLI (codex exec): {error}"))
    }

    fn parse_stream_line(&self, line: &str) -> Option<AgentStreamEvent> {
        let event: Value = serde_json::from_str(line).ok()?;
        let kind = event.get("type")?.as_str()?;
        match kind {
            "thread.started" => Some(AgentStreamEvent::Init {
                conversation_id: event
                    .get("thread_id")
                    .and_then(Value::as_str)
                    .map(str::to_string),
                model: event
                    .get("model")
                    .and_then(Value::as_str)
                    .map(str::to_string),
            }),
            "turn.started" => Some(AgentStreamEvent::UserInputAccepted),
            "item.started" | "item.updated" | "item.completed" => {
                let item = event.get("item")?;
                let item_type = item.get("type")?.as_str()?;
                let call_id = item.get("id").and_then(Value::as_str).map(str::to_string);
                match item_type {
                    "agent_message" if kind == "item.completed" => {
                        let text = item.get("text").and_then(Value::as_str).unwrap_or_default();
                        if text.is_empty() {
                            return None;
                        }
                        Some(AgentStreamEvent::TextDelta {
                            delta: text.to_string(),
                        })
                    }
                    "reasoning" if kind != "item.started" => {
                        let text = item.get("text").and_then(Value::as_str).unwrap_or_default();
                        if text.trim().is_empty() {
                            return None;
                        }
                        Some(AgentStreamEvent::Reasoning {
                            text: text.to_string(),
                        })
                    }
                    "command_execution" => {
                        let command = item
                            .get("command")
                            .and_then(Value::as_str)
                            .unwrap_or("Codex command");
                        if kind == "item.completed" {
                            let exit_code = item.get("exit_code").and_then(Value::as_i64);
                            let status = if exit_code.unwrap_or(0) == 0 {
                                "done"
                            } else {
                                "error"
                            };
                            let detail = item
                                .get("aggregated_output")
                                .and_then(Value::as_str)
                                .map(str::trim)
                                .filter(|s| !s.is_empty())
                                .map(|s| s.chars().take(1_200).collect());
                            Some(AgentStreamEvent::ToolCompleted {
                                call_id,
                                tool_name: "run_command".into(),
                                summary: command.to_string(),
                                detail,
                                status: status.into(),
                                file_path: None,
                            })
                        } else {
                            Some(AgentStreamEvent::ToolStarted {
                                call_id,
                                tool_name: "run_command".into(),
                                summary: command.to_string(),
                                detail: None,
                                verb: "Ran".into(),
                                file_path: None,
                            })
                        }
                    }
                    "file_change" if kind == "item.completed" => {
                        let changes = item.get("changes").and_then(Value::as_array);
                        if let Some(first) = changes.and_then(|arr| arr.first()) {
                            let fp = first
                                .get("path")
                                .and_then(Value::as_str)
                                .unwrap_or("file")
                                .to_string();
                            let change_kind = first
                                .get("kind")
                                .and_then(Value::as_str)
                                .unwrap_or("update");
                            let diff_text = first
                                .get("diff")
                                .or_else(|| first.get("patch"))
                                .and_then(Value::as_str)
                                .unwrap_or("");
                            if !diff_text.trim().is_empty() {
                                let added = diff_text
                                    .lines()
                                    .filter(|l| l.starts_with('+') && !l.starts_with("+++"))
                                    .count();
                                let removed = diff_text
                                    .lines()
                                    .filter(|l| l.starts_with('-') && !l.starts_with("---"))
                                    .count();
                                return Some(AgentStreamEvent::FileEdited {
                                    file_path: fp,
                                    added_lines: added,
                                    removed_lines: removed,
                                    unified_diff: diff_text.to_string(),
                                });
                            }
                            let label = Path::new(&fp)
                                .file_name()
                                .map(|n| n.to_string_lossy().to_string())
                                .unwrap_or_else(|| fp.clone());
                            return Some(AgentStreamEvent::ToolCompleted {
                                call_id,
                                tool_name: "edit_file".into(),
                                summary: format!("{label} ({change_kind})"),
                                detail: None,
                                status: "done".into(),
                                file_path: Some(fp),
                            });
                        }
                        Some(AgentStreamEvent::ToolCompleted {
                            call_id,
                            tool_name: "edit_file".into(),
                            summary: "Applied file changes".into(),
                            detail: None,
                            status: "done".into(),
                            file_path: None,
                        })
                    }
                    "file_change" => Some(AgentStreamEvent::ToolStarted {
                        call_id,
                        tool_name: "edit_file".into(),
                        summary: "Editing workspace files".into(),
                        detail: None,
                        verb: "Edited".into(),
                        file_path: None,
                    }),
                    "mcp_tool_call" | "web_search" => {
                        let name = item
                            .get("tool")
                            .or_else(|| item.get("name"))
                            .and_then(Value::as_str)
                            .unwrap_or(item_type);
                        if kind == "item.completed" {
                            Some(AgentStreamEvent::ToolCompleted {
                                call_id,
                                tool_name: name.to_string(),
                                summary: name.to_string(),
                                detail: None,
                                status: "done".into(),
                                file_path: None,
                            })
                        } else {
                            Some(AgentStreamEvent::ToolStarted {
                                call_id,
                                tool_name: name.to_string(),
                                summary: name.to_string(),
                                detail: None,
                                verb: if item_type == "web_search" {
                                    "Searched".into()
                                } else {
                                    "Called".into()
                                },
                                file_path: None,
                            })
                        }
                    }
                    _ => None,
                }
            }
            "turn.completed" => {
                let used_tokens = event.get("usage").and_then(|u| {
                    let input = u.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
                    let output = u.get("output_tokens").and_then(Value::as_u64).unwrap_or(0);
                    let total = input.saturating_add(output);
                    (total > 0).then_some(total)
                });
                let window_tokens = used_tokens.map(|_| 272_000);
                Some(AgentStreamEvent::TurnResult {
                    ok: true,
                    response: None,
                    error: None,
                    used_tokens,
                    window_tokens,
                    cost_usd: None,
                })
            }
            "turn.failed" | "error" => Some(AgentStreamEvent::TurnResult {
                ok: false,
                response: None,
                error: Some(
                    event
                        .pointer("/error/message")
                        .and_then(Value::as_str)
                        .or_else(|| event.get("message").and_then(Value::as_str))
                        .unwrap_or("Codex CLI failed")
                        .to_string(),
                ),
                used_tokens: None,
                window_tokens: None,
                cost_usd: None,
            }),
            _ => None,
        }
    }

    fn parse_non_json_error(&self, line: &str) -> Option<String> {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("error:") {
            let msg = rest.trim();
            if !msg.is_empty() {
                return Some(msg.to_string());
            }
        }
        None
    }

    fn read_usage<'a>(&'a self) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        self.read_usage_for_home(None)
    }

    fn read_usage_for_home<'a>(
        &'a self,
        account_home: Option<PathBuf>,
    ) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        Box::pin(async move {
            let probe = probe_codex_account_and_usage(account_home).await;
            set_cached_account_tier(probe.plan_type.clone());
            if let Some(usage) = probe.usage {
                return Ok(usage);
            }
            if !probe.signed_in {
                return Err("This Codex account is not signed in yet.".to_string());
            }
            Err(probe.error.unwrap_or_else(|| {
                "Codex did not return account rate-limit windows for this login.".to_string()
            }))
        })
    }
}

// ============================================================================
// Active account profile management
// ============================================================================

#[derive(Debug, Clone)]
pub struct CodexAccountProbe {
    pub signed_in: bool,
    pub email: Option<String>,
    pub plan_type: Option<String>,
    pub workspace_name: Option<String>,
    pub usage: Option<AgentUsageSnapshot>,
    pub error: Option<String>,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexLoginStatus {
    pub active: bool,
    pub account_id: Option<String>,
    /// "idle" | "awaiting_browser" | "completed" | "failed" | "cancelled"
    pub phase: String,
    pub auth_url: Option<String>,
    pub message: Option<String>,
}

impl Default for CodexLoginStatus {
    fn default() -> Self {
        Self {
            active: false,
            account_id: None,
            phase: "idle".to_string(),
            auth_url: None,
            message: None,
        }
    }
}

struct CodexAccountsUsageCache {
    fetched_at: Option<std::time::Instant>,
    entries: Vec<AgentAccountUsageEntry>,
}

fn accounts_usage_cache() -> &'static Mutex<CodexAccountsUsageCache> {
    static CACHE: OnceLock<Mutex<CodexAccountsUsageCache>> = OnceLock::new();
    CACHE.get_or_init(|| {
        Mutex::new(CodexAccountsUsageCache {
            fetched_at: None,
            entries: Vec::new(),
        })
    })
}

pub fn clear_accounts_usage_cache() {
    set_cached_account_tier(None);
    if let Ok(mut g) = accounts_usage_cache().lock() {
        g.fetched_at = None;
        g.entries.clear();
    }
}

pub fn logout_codex_profile(codex_home: Option<&Path>) -> Result<(), String> {
    let cli = resolve_cli_path().ok_or_else(|| "Codex CLI was not found.".to_string())?;
    let mut command = silent_std_command(cli);
    command.arg("logout");
    if let Some(home) = codex_home {
        command.env("CODEX_HOME", home);
    }
    let output = command
        .output()
        .map_err(|e| format!("Could not sign out of Codex: {e}"))?;
    clear_accounts_usage_cache();
    super::clear_usage_cache(AgentProvider::CodexCli);
    if output.status.success() {
        Ok(())
    } else {
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
        let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
        Err(if !stderr.is_empty() {
            stderr
        } else if !stdout.is_empty() {
            stdout
        } else {
            "Codex sign-out did not succeed.".to_string()
        })
    }
}

fn user_home_dir() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
}

pub fn nova_codex_profiles_root() -> Result<PathBuf, String> {
    let home =
        user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    Ok(home.join(".nova").join("profiles").join("codex"))
}

fn is_valid_profile_id(id: &str) -> bool {
    !id.is_empty()
        && id != "default"
        && id != NOVA_DEFAULT_CODEX_PROFILE_ID
        && id.len() <= 40
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

pub fn slugify_profile_id(label: &str, existing: &[AgentAccountProfile]) -> String {
    let mut base = String::new();
    let mut prev_dash = false;
    for ch in label.trim().chars() {
        if ch.is_ascii_alphanumeric() {
            base.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !prev_dash && !base.is_empty() {
            base.push('-');
            prev_dash = true;
        }
        if base.len() >= 28 {
            break;
        }
    }
    let base = base.trim_matches('-').to_string();
    let base = if base.is_empty() || base == "default" {
        "account".to_string()
    } else {
        base
    };

    let mut candidate = base.clone();
    let mut suffix = 2usize;
    while candidate == "default" || existing.iter().any(|p| p.id == candidate) {
        candidate = format!("{base}-{suffix}");
        suffix += 1;
    }
    candidate
}

pub fn ensure_codex_profile_dir(profile_id: &str) -> Result<PathBuf, String> {
    if profile_id != NOVA_DEFAULT_CODEX_PROFILE_ID && !is_valid_profile_id(profile_id) {
        return Err("Invalid Codex profile ID.".to_string());
    }
    let root = nova_codex_profiles_root()?;
    let dir = root.join(profile_id);
    std::fs::create_dir_all(&dir)
        .map_err(|e| format!("Could not create Codex profile directory: {e}"))?;

    let config_path = dir.join("config.toml");
    let existing = std::fs::read_to_string(&config_path).unwrap_or_default();
    let mut config = existing.parse::<toml_edit::Document>().map_err(|e| {
        format!("Could not initialize profile config.toml because it is invalid TOML: {e}")
    })?;
    if config
        .get("cli_auth_credentials_store")
        .and_then(|item| item.as_str())
        != Some("file")
    {
        config["cli_auth_credentials_store"] = toml_edit::value("file");
        std::fs::write(&config_path, config.to_string())
            .map_err(|e| format!("Could not initialize profile config.toml: {e}"))?;
    }
    Ok(dir)
}

pub fn resolve_codex_profile_home(
    settings: &NovaSettings,
    account_id: Option<&str>,
) -> Option<PathBuf> {
    let id = account_id.map(str::trim).filter(|s| !s.is_empty());
    if id.is_none() || id == Some("default") {
        return default_codex_home();
    }
    let id = id?;
    if !is_valid_profile_id(id) {
        return None;
    }
    let cfg = settings.agent_configs.get("codex_cli")?;
    let profile = cfg.accounts.iter().find(|p| p.id == id)?;
    let root = nova_codex_profiles_root().ok()?;
    let candidate = profile
        .codex_home
        .as_deref()
        .map(PathBuf::from)
        .unwrap_or_else(|| root.join(&profile.id));
    if candidate.parent() == Some(root.as_path()) {
        Some(candidate)
    } else {
        Some(root.join(&profile.id))
    }
}

pub fn resolve_active_codex_home(settings: &NovaSettings) -> Option<PathBuf> {
    let active_id = settings
        .agent_configs
        .get("codex_cli")
        .and_then(|config| config.active_account_id.as_deref());
    resolve_codex_profile_home(settings, active_id)
}

pub fn remove_codex_profile_dir(profile_id: &str) -> Result<(), String> {
    if !is_valid_profile_id(profile_id) || profile_id == NOVA_DEFAULT_CODEX_PROFILE_ID {
        return Err("Cannot delete the default Codex profile.".to_string());
    }
    let root = nova_codex_profiles_root()?;
    let target = root.join(profile_id);
    if target.parent() != Some(root.as_path()) {
        return Err("Invalid profile directory path.".to_string());
    }
    if target.exists() {
        std::fs::remove_dir_all(&target)
            .map_err(|e| format!("Could not remove profile directory: {e}"))?;
    }
    Ok(())
}

fn format_plan_type(raw: Option<&str>) -> Option<String> {
    let trimmed = raw?.trim();
    if trimmed.is_empty() {
        return None;
    }
    let formatted = match trimmed.to_ascii_lowercase().as_str() {
        "plus" => "Plus".to_string(),
        "pro" => "Pro".to_string(),
        "team" => "Team".to_string(),
        "enterprise" => "Enterprise".to_string(),
        "free" => "Free".to_string(),
        "edu" => "Edu".to_string(),
        other => {
            let mut chars = other.chars();
            match chars.next() {
                Some(first) => format!("{}{}", first.to_ascii_uppercase(), chars.as_str()),
                None => return None,
            }
        }
    };
    Some(formatted)
}

pub async fn probe_codex_account_and_usage(codex_home: Option<PathBuf>) -> CodexAccountProbe {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

    let now_iso = chrono::Utc::now().to_rfc3339();
    let empty_err = |msg: String| CodexAccountProbe {
        signed_in: false,
        email: None,
        plan_type: None,
        workspace_name: None,
        usage: None,
        error: Some(msg),
        updated_at: chrono::Utc::now().to_rfc3339(),
    };

    let Some(cli) = resolve_cli_path() else {
        return empty_err("Codex CLI was not found.".to_string());
    };

    let mut command = silent_tokio_command(cli);
    command
        .args(["app-server", "--stdio"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    if let Some(ref home) = codex_home {
        command.env("CODEX_HOME", home);
    }

    let mut server = match command.spawn() {
        Ok(child) => child,
        Err(error) => return empty_err(format!("Could not start Codex app-server: {error}")),
    };
    let Some(mut stdin) = server.stdin.take() else {
        return empty_err("Codex app-server stdin unavailable.".to_string());
    };
    let Some(stdout) = server.stdout.take() else {
        return empty_err("Codex app-server stdout unavailable.".to_string());
    };
    let mut lines = BufReader::new(stdout).lines();

    let probe_fut = async {
        stdin
            .write_all(
                format!(
                    "{}\n",
                    json!({
                        "id": 1,
                        "method": "initialize",
                        "params": { "clientInfo": { "name": "NOVA", "version": env!("CARGO_PKG_VERSION") } }
                    })
                )
                .as_bytes(),
            )
            .await
            .map_err(|error| format!("Could not initialize Codex app-server: {error}"))?;
        stdin.flush().await.map_err(|error| error.to_string())?;

        let mut initialized = false;
        while let Some(line) = lines.next_line().await.map_err(|error| error.to_string())? {
            let Ok(message) = serde_json::from_str::<Value>(&line) else {
                continue;
            };
            if message.get("id").and_then(Value::as_i64) == Some(1) {
                if let Some(error) = message.get("error") {
                    return Err(error
                        .get("message")
                        .and_then(Value::as_str)
                        .unwrap_or("Codex app-server initialization failed.")
                        .to_string());
                }
                initialized = true;
                break;
            }
        }
        if !initialized {
            return Err("Codex app-server closed before initialization completed.".to_string());
        }

        stdin
            .write_all(b"{\"method\":\"initialized\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin
            .write_all(b"{\"id\":2,\"method\":\"account/read\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin
            .write_all(b"{\"id\":3,\"method\":\"account/rateLimits/read\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin.flush().await.map_err(|error| error.to_string())?;

        let mut got_account = false;
        let mut got_limits = false;
        let mut signed_in = false;
        let mut email: Option<String> = None;
        let mut plan_type: Option<String> = None;
        let mut workspace_name: Option<String> = None;
        let mut usage: Option<AgentUsageSnapshot> = None;
        let mut limits_error: Option<String> = None;

        while let Some(line) = lines.next_line().await.map_err(|error| error.to_string())? {
            let Ok(message) = serde_json::from_str::<Value>(&line) else {
                continue;
            };
            match message.get("id").and_then(Value::as_i64) {
                Some(2) => {
                    got_account = true;
                    if let Some(account) =
                        message.pointer("/result/account").filter(|v| v.is_object())
                    {
                        signed_in = true;
                        email = account
                            .get("email")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string);
                        plan_type = format_plan_type(
                            account
                                .get("planType")
                                .and_then(Value::as_str)
                                .or_else(|| account.get("type").and_then(Value::as_str)),
                        );
                        workspace_name = account
                            .get("workspaceName")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string);
                    }
                }
                Some(3) => {
                    got_limits = true;
                    if let Some(error) = message.get("error") {
                        limits_error = Some(
                            error
                                .get("message")
                                .and_then(Value::as_str)
                                .unwrap_or("Codex usage request failed.")
                                .to_string(),
                        );
                    } else if let Some(result) = message.get("result") {
                        if plan_type.is_none() {
                            plan_type = format_plan_type(
                                result
                                    .pointer("/rateLimits/planType")
                                    .and_then(Value::as_str),
                            );
                        }
                        let mut windows = Vec::new();
                        let buckets = result
                            .get("rateLimitsByLimitId")
                            .and_then(Value::as_object)
                            .filter(|buckets| !buckets.is_empty());
                        if let Some(buckets) = buckets {
                            let mut ordered = buckets.iter().collect::<Vec<_>>();
                            ordered.sort_by(|a, b| a.0.cmp(b.0));
                            for (bucket_id, snapshot) in ordered {
                                push_codex_usage_windows(&mut windows, snapshot, bucket_id);
                            }
                        } else if let Some(snapshot) = result.get("rateLimits") {
                            push_codex_usage_windows(&mut windows, snapshot, "codex");
                        }
                        if !windows.is_empty() {
                            signed_in = true;
                            usage = Some(AgentUsageSnapshot {
                                provider: AgentProvider::CodexCli,
                                windows,
                                updated_at: chrono::Utc::now().to_rfc3339(),
                            });
                        }
                    }
                }
                _ => {}
            }
            if got_account && got_limits {
                break;
            }
        }

        let final_error = if !signed_in {
            None
        } else if usage.is_some() {
            None
        } else {
            limits_error.or_else(|| {
                Some("Codex did not return account rate-limit windows for this login.".to_string())
            })
        };

        Ok(CodexAccountProbe {
            signed_in,
            email,
            plan_type,
            workspace_name,
            usage,
            error: final_error,
            updated_at: now_iso,
        })
    };

    match tokio::time::timeout(Duration::from_secs(16), probe_fut).await {
        Ok(Ok(probe)) => probe,
        Ok(Err(msg)) => empty_err(msg),
        Err(_) => empty_err("Codex usage request timed out.".to_string()),
    }
}

pub async fn read_all_codex_accounts_usage(
    settings: &NovaSettings,
    force: bool,
) -> Vec<AgentAccountUsageEntry> {
    let cfg = settings.agent_configs.get("codex_cli");
    let active_id = cfg
        .and_then(|c| c.active_account_id.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("default")
        .to_string();

    let default_label = cfg
        .and_then(|c| c.default_account_label.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Default")
        .to_string();

    let mut targets: Vec<(String, String, Option<PathBuf>, bool)> = Vec::new();
    targets.push((
        "default".to_string(),
        default_label,
        default_codex_home(),
        true,
    ));
    if let Some(cfg) = cfg {
        for profile in &cfg.accounts {
            if let Some(home) = resolve_codex_profile_home(settings, Some(&profile.id)) {
                targets.push((profile.id.clone(), profile.label.clone(), Some(home), false));
            }
        }
    }

    if !force {
        if let Ok(g) = accounts_usage_cache().lock() {
            if let Some(ts) = g.fetched_at {
                if ts.elapsed() < Duration::from_secs(45) && !g.entries.is_empty() {
                    let cached_ids: Vec<&str> =
                        g.entries.iter().map(|e| e.id.as_str()).collect();
                    let target_ids: Vec<&str> =
                        targets.iter().map(|(id, _, _, _)| id.as_str()).collect();
                    if cached_ids == target_ids {
                        let mut entries = g.entries.clone();
                        for entry in &mut entries {
                            entry.is_active = entry.id == active_id;
                        }
                        return entries;
                    }
                }
            }
        }
    }

    let futs = targets.into_iter().map(|(id, label, home, is_default)| {
        let active_id = active_id.clone();
        async move {
            let probe = probe_codex_account_and_usage(home).await;
            AgentAccountUsageEntry {
                is_active: id == active_id,
                id,
                label,
                is_default,
                signed_in: probe.signed_in,
                email: probe.email,
                plan_type: probe.plan_type,
                workspace_name: probe.workspace_name,
                usage: probe.usage,
                error: probe.error,
                updated_at: probe.updated_at,
            }
        }
    });

    let entries = futures_util::future::join_all(futs).await;
    if let Ok(mut g) = accounts_usage_cache().lock() {
        g.fetched_at = Some(std::time::Instant::now());
        g.entries = entries.clone();
    }
    entries
}

// ============================================================================
// Official Codex CLI Guided OAuth Login Flow (`codex login`)
// ============================================================================

struct CodexLoginState {
    status: CodexLoginStatus,
    cancel_tx: Option<tokio::sync::oneshot::Sender<()>>,
}

fn codex_login_state() -> &'static Arc<Mutex<CodexLoginState>> {
    static STATE: OnceLock<Arc<Mutex<CodexLoginState>>> = OnceLock::new();
    STATE.get_or_init(|| {
        Arc::new(Mutex::new(CodexLoginState {
            status: CodexLoginStatus::default(),
            cancel_tx: None,
        }))
    })
}

fn extract_openai_auth_url(text: &str) -> Option<String> {
    for prefix in ["https://auth.openai.com/", "https://chatgpt.com/"] {
        if let Some(start) = text.find(prefix) {
            let rest = &text[start..];
            let end = rest
                .find(|c: char| c.is_whitespace() || matches!(c, '"' | '\'' | '<' | '>' | ')'))
                .unwrap_or(rest.len());
            let candidate = rest[..end].trim_end_matches(['.', ',', ';']);
            if candidate.len() > prefix.len() {
                return Some(candidate.to_string());
            }
        }
    }
    None
}

pub fn get_codex_login_status() -> CodexLoginStatus {
    codex_login_state()
        .lock()
        .map(|g| g.status.clone())
        .unwrap_or_default()
}

pub fn cancel_codex_profile_login() -> bool {
    let mut guard = match codex_login_state().lock() {
        Ok(g) => g,
        Err(_) => return false,
    };
    let had_active = guard.cancel_tx.is_some() || guard.status.active;
    if let Some(tx) = guard.cancel_tx.take() {
        let _ = tx.send(());
    }
    if had_active {
        guard.status = CodexLoginStatus {
            active: false,
            account_id: guard.status.account_id.clone(),
            phase: "cancelled".to_string(),
            auth_url: None,
            message: Some("Sign-in cancelled.".to_string()),
        };
    }
    had_active
}

pub async fn start_codex_profile_login(
    account_id: String,
    codex_home: Option<PathBuf>,
) -> Result<CodexLoginStatus, String> {
    use tokio::io::{AsyncBufReadExt, BufReader};

    let cli = resolve_cli_path().ok_or_else(|| "Codex CLI was not found.".to_string())?;
    cancel_codex_profile_login();

    let mut command = silent_tokio_command(cli);
    command.arg("login");
    if let Some(ref home) = codex_home {
        command
            .args(["-c", "cli_auth_credentials_store=\"file\""])
            .env("CODEX_HOME", home);
    }
    command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let mut child = command
        .spawn()
        .map_err(|e| format!("Failed starting `codex login`: {e}"))?;

    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let (cancel_tx, mut cancel_rx) = tokio::sync::oneshot::channel::<()>();

    let state = codex_login_state().clone();
    {
        let mut guard = state.lock().unwrap();
        guard.cancel_tx = Some(cancel_tx);
        guard.status = CodexLoginStatus {
            active: true,
            account_id: Some(account_id.clone()),
            phase: "awaiting_browser".to_string(),
            auth_url: None,
            message: Some("Complete sign-in in your browser.".to_string()),
        };
    }

    let state_out = state.clone();
    let last_err_line = Arc::new(Mutex::new(String::new()));
    let err_out_a = last_err_line.clone();
    if let Some(out) = stdout {
        tokio::spawn(async move {
            let mut lines = BufReader::new(out).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                if let Some(url) = extract_openai_auth_url(&line) {
                    if let Ok(mut g) = state_out.lock() {
                        if g.status.active && g.status.auth_url.is_none() {
                            g.status.auth_url = Some(url);
                        }
                    }
                }
                let trimmed = line.trim();
                if !trimmed.is_empty() {
                    if let Ok(mut last) = err_out_a.lock() {
                        *last = trimmed.to_string();
                    }
                }
            }
        });
    }

    let state_err = state.clone();
    let err_out_b = last_err_line.clone();
    if let Some(err) = stderr {
        tokio::spawn(async move {
            let mut lines = BufReader::new(err).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                if let Some(url) = extract_openai_auth_url(&line) {
                    if let Ok(mut g) = state_err.lock() {
                        if g.status.active && g.status.auth_url.is_none() {
                            g.status.auth_url = Some(url);
                        }
                    }
                }
                let trimmed = line.trim();
                if !trimmed.is_empty() {
                    if let Ok(mut last) = err_out_b.lock() {
                        *last = trimmed.to_string();
                    }
                }
            }
        });
    }

    let state_wait = state.clone();
    tokio::spawn(async move {
        let outcome = tokio::select! {
            _ = &mut cancel_rx => {
                let _ = child.kill().await;
                return;
            }
            wait_res = tokio::time::timeout(Duration::from_secs(300), child.wait()) => wait_res
        };

        let next_status = match outcome {
            Ok(Ok(status)) if status.success() => {
                super::clear_usage_cache(AgentProvider::CodexCli);
                CodexLoginStatus {
                    active: false,
                    account_id: Some(account_id),
                    phase: "completed".to_string(),
                    auth_url: None,
                    message: Some("Signed in successfully.".to_string()),
                }
            }
            Ok(Ok(_)) => {
                let detail = last_err_line
                    .lock()
                    .ok()
                    .map(|s| s.clone())
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| "Codex sign-in did not complete.".to_string());
                CodexLoginStatus {
                    active: false,
                    account_id: Some(account_id),
                    phase: "failed".to_string(),
                    auth_url: None,
                    message: Some(detail),
                }
            }
            Ok(Err(e)) => CodexLoginStatus {
                active: false,
                account_id: Some(account_id),
                phase: "failed".to_string(),
                auth_url: None,
                message: Some(format!("Codex login process failed: {e}")),
            },
            Err(_) => {
                let _ = child.kill().await;
                CodexLoginStatus {
                    active: false,
                    account_id: Some(account_id),
                    phase: "failed".to_string(),
                    auth_url: None,
                    message: Some("Codex sign-in timed out after 5 minutes.".to_string()),
                }
            }
        };

        if let Ok(mut g) = state_wait.lock() {
            g.cancel_tx = None;
            if g.status.phase != "cancelled" {
                g.status = next_status;
            }
        }
    });

    // Brief wait so we can immediately include the captured OAuth URL if printed promptly
    for _ in 0..12 {
        tokio::time::sleep(Duration::from_millis(100)).await;
        let current = get_codex_login_status();
        if current.auth_url.is_some() || !current.active {
            return Ok(current);
        }
    }

    Ok(get_codex_login_status())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slugifies_and_validates_codex_profile_ids_safely() {
        let existing = vec![AgentAccountProfile {
            id: "work".to_string(),
            label: "Work".to_string(),
            codex_home: None,
            claude_config_dir: None,
            email: None,
            plan_type: None,
            workspace_name: None,
        }];
        assert_eq!(slugify_profile_id("Work", &existing), "work-2");
        assert_eq!(slugify_profile_id("Default", &existing), "account");
        assert_eq!(slugify_profile_id("Personal #2!", &existing), "personal-2");
        assert!(!is_valid_profile_id("default"));
        assert!(!is_valid_profile_id("../escape"));
        assert!(!is_valid_profile_id("a/b"));
        assert!(is_valid_profile_id("work-2"));
        assert_eq!(format_plan_type(Some("plus")).as_deref(), Some("Plus"));
        assert_eq!(
            extract_openai_auth_url(
                "Open https://auth.openai.com/oauth/authorize?client_id=abc in browser"
            ),
            Some("https://auth.openai.com/oauth/authorize?client_id=abc".to_string())
        );
    }

    #[test]
    fn default_codex_home_is_private_to_nova() {
        let settings = NovaSettings::default();
        let private_home =
            default_codex_home().expect("NOVA profile root should be available");
        let profiles_root =
            nova_codex_profiles_root().expect("NOVA profile root should be available");
        let app_home = user_home_dir().map(|home| home.join(".codex"));
        let profile_config = std::fs::read_to_string(private_home.join("config.toml"))
            .expect("NOVA default should have its own profile configuration");

        assert_eq!(private_home, profiles_root.join(NOVA_DEFAULT_CODEX_PROFILE_ID));
        assert_eq!(
            resolve_codex_profile_home(&settings, None),
            Some(private_home.clone())
        );
        assert_eq!(
            resolve_codex_profile_home(&settings, Some("default")),
            Some(private_home.clone())
        );
        assert_ne!(Some(private_home), app_home);
        assert!(profile_config.contains("cli_auth_credentials_store = \"file\""));
        assert!(!is_valid_profile_id(NOVA_DEFAULT_CODEX_PROFILE_ID));
    }

    #[test]
    fn codex_history_uses_session_index_and_rollout_workspace() {
        let root =
            std::env::temp_dir().join(format!("nova-codex-history-{}", uuid::Uuid::new_v4()));
        let sessions = root.join("sessions").join("2026").join("12").join("04");
        std::fs::create_dir_all(&sessions).unwrap();
        let id = "01abc123-def4-5678-9abc-def012345678";
        let index_row = json!({"id": id, "thread_name": "Fixture session", "updated_at": "2026-12-04T10:00:00Z"});
        std::fs::write(root.join("session_index.jsonl"), format!("{}\n", index_row)).unwrap();
        let rollout = sessions.join(format!("rollout-2026-12-04T10-00-00-{id}.jsonl"));
        std::fs::write(
            &rollout,
            format!(
                "{}\n",
                json!({"type":"session_meta", "payload":{"cwd":"C:\\work\\fixture"}})
            ),
        )
        .unwrap();

        let unindexed_id = "01abc123-def4-5678-9abc-def012345679";
        let unindexed = sessions.join(format!("rollout-2026-12-04T11-00-00-{unindexed_id}.jsonl"));
        std::fs::write(
            &unindexed,
            format!(
                "{}\n{}\n",
                json!({"type":"session_meta", "payload":{"cwd":"C:\\work\\fixture"}}),
                json!({"type":"response_item", "payload":{"role":"user", "content":[{"type":"input_text", "text":"Unindexed CLI prompt"}]}}),
            ),
        ).unwrap();

        let listed = list_past_codex_sessions(Some(root.clone()), None).unwrap();
        assert_eq!(listed.len(), 2);
        assert!(listed.iter().any(|session| session.session_id == id
            && session.cwd == "C:\\work\\fixture"
            && session.title == "Fixture session"));
        assert!(listed
            .iter()
            .any(|session| session.session_id == unindexed_id
                && session.title == "Unindexed CLI prompt"));
        assert!(
            list_past_codex_sessions(Some(root.clone()), Some("C:\\work\\other"))
                .unwrap()
                .is_empty()
        );
        std::fs::remove_file(root.join("session_index.jsonl")).unwrap();
        assert_eq!(
            list_past_codex_sessions(Some(root.clone()), None)
                .unwrap()
                .len(),
            2
        );
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn turn_completed_extracts_codex_token_usage() {
        let line = r#"{"type":"turn.completed","usage":{"input_tokens":1420,"cached_input_tokens":800,"output_tokens":380}}"#;
        match CODEX_ADAPTER.parse_stream_line(line) {
            Some(AgentStreamEvent::TurnResult {
                ok: true,
                used_tokens: Some(1800),
                window_tokens: Some(272_000),
                cost_usd: None,
                ..
            }) => {}
            other => panic!("expected TurnResult with usage, got {other:?}"),
        }

        let no_usage = r#"{"type":"turn.completed"}"#;
        assert!(matches!(
            CODEX_ADAPTER.parse_stream_line(no_usage),
            Some(AgentStreamEvent::TurnResult {
                ok: true,
                used_tokens: None,
                window_tokens: None,
                ..
            })
        ));
    }
}
