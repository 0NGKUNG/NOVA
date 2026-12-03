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
    CodexModelOption, NovaSettings,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

pub struct CodexAdapter;

pub static CODEX_ADAPTER: CodexAdapter = CodexAdapter;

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
            Some(value) => (format!("{value}m"), format!("{value}-Minute Limit Remaining")),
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
            cmd.args(["exec", "resume", "--json"]);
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
                let call_id = item
                    .get("id")
                    .and_then(Value::as_str)
                    .map(str::to_string);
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
            "turn.completed" => Some(AgentStreamEvent::TurnResult {
                ok: true,
                response: None,
                error: None,
            }),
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
// Multi-Account CODEX_HOME Profile Management & Parallel Usage Monitor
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

struct CachedAccountsUsage {
    signature: String,
    entries: Vec<AgentAccountUsageEntry>,
    fetched_at: Instant,
}

const ACCOUNTS_USAGE_TTL: Duration = Duration::from_secs(30);

fn accounts_usage_cache() -> &'static Mutex<Option<CachedAccountsUsage>> {
    static CACHE: OnceLock<Mutex<Option<CachedAccountsUsage>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(None))
}

pub fn clear_accounts_usage_cache() {
    if let Ok(mut guard) = accounts_usage_cache().lock() {
        *guard = None;
    }
}

fn user_home_dir() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
}

pub fn nova_codex_profiles_root() -> Result<PathBuf, String> {
    let home = user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    Ok(home.join(".nova").join("profiles").join("codex"))
}

fn is_valid_profile_id(id: &str) -> bool {
    !id.is_empty()
        && id != "default"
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
    if !is_valid_profile_id(profile_id) {
        return Err("Invalid Codex profile ID.".to_string());
    }
    let root = nova_codex_profiles_root()?;
    let dir = root.join(profile_id);
    std::fs::create_dir_all(&dir)
        .map_err(|e| format!("Could not create Codex profile directory: {e}"))?;

    let config_path = dir.join("config.toml");
    let existing = std::fs::read_to_string(&config_path).unwrap_or_default();
    if !existing.contains("cli_auth_credentials_store") {
        let mut next = existing;
        if !next.is_empty() && !next.ends_with('\n') {
            next.push('\n');
        }
        next.push_str("cli_auth_credentials_store = \"file\"\n");
        std::fs::write(&config_path, next)
            .map_err(|e| format!("Could not initialize profile config.toml: {e}"))?;
    }
    Ok(dir)
}

pub fn resolve_codex_profile_home(
    settings: &NovaSettings,
    account_id: Option<&str>,
) -> Option<PathBuf> {
    let id = account_id.map(str::trim).filter(|s| !s.is_empty())?;
    if id == "default" || !is_valid_profile_id(id) {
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
        .and_then(|c| c.active_account_id.as_deref());
    resolve_codex_profile_home(settings, active_id)
}

pub fn remove_codex_profile_dir(profile_id: &str) -> Result<(), String> {
    if !is_valid_profile_id(profile_id) {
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
                    if let Some(account) = message
                        .pointer("/result/account")
                        .filter(|v| v.is_object())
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
                                result.pointer("/rateLimits/planType").and_then(Value::as_str),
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
    let codex_cfg = settings.agent_configs.get("codex_cli");
    let active_id = codex_cfg
        .and_then(|c| c.active_account_id.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("default")
        .to_string();

    let mut specs: Vec<(String, String, bool, Option<PathBuf>)> = vec![(
        "default".to_string(),
        "Default".to_string(),
        true,
        None,
    )];

    if let Some(cfg) = codex_cfg {
        for profile in &cfg.accounts {
            if !is_valid_profile_id(&profile.id) {
                continue;
            }
            let home = resolve_codex_profile_home(settings, Some(&profile.id));
            specs.push((profile.id.clone(), profile.label.clone(), false, home));
        }
    }

    let resolved_active_id = if specs.iter().any(|(id, _, _, _)| id == &active_id) {
        active_id
    } else {
        "default".to_string()
    };

    let signature = format!(
        "{}|{}",
        resolved_active_id,
        specs
            .iter()
            .map(|(id, label, _, _)| format!("{id}:{label}"))
            .collect::<Vec<_>>()
            .join(",")
    );

    if !force {
        if let Ok(guard) = accounts_usage_cache().lock() {
            if let Some(cached) = guard.as_ref() {
                if cached.signature == signature && cached.fetched_at.elapsed() < ACCOUNTS_USAGE_TTL
                {
                    return cached.entries.clone();
                }
            }
        }
    }

    let mut join_set = tokio::task::JoinSet::new();
    for (idx, (id, label, is_default, home)) in specs.into_iter().enumerate() {
        let is_active = id == resolved_active_id;
        join_set.spawn(async move {
            let probe = probe_codex_account_and_usage(home).await;
            (
                idx,
                AgentAccountUsageEntry {
                    id,
                    label,
                    is_default,
                    is_active,
                    signed_in: probe.signed_in,
                    email: probe.email,
                    plan_type: probe.plan_type,
                    workspace_name: probe.workspace_name,
                    usage: probe.usage,
                    error: probe.error,
                    updated_at: probe.updated_at,
                },
            )
        });
    }

    let mut indexed = Vec::new();
    while let Some(res) = join_set.join_next().await {
        if let Ok(item) = res {
            indexed.push(item);
        }
    }
    indexed.sort_by_key(|(idx, _)| *idx);
    let entries: Vec<AgentAccountUsageEntry> = indexed.into_iter().map(|(_, e)| e).collect();

    if let Ok(mut guard) = accounts_usage_cache().lock() {
        *guard = Some(CachedAccountsUsage {
            signature,
            entries: entries.clone(),
            fetched_at: Instant::now(),
        });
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
            extract_openai_auth_url("Open https://auth.openai.com/oauth/authorize?client_id=abc in browser"),
            Some("https://auth.openai.com/oauth/authorize?client_id=abc".to_string())
        );
    }
}
