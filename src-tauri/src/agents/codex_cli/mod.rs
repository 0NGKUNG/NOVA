//! OpenAI Codex CLI (`codex.exe`) adapter.
//!
//! Owns Codex binary discovery, bundled model catalog, one-shot/resumable JSONL
//! turn spawning, typed stream event parsing (commands, file changes, reasoning,
//! responses), native `--image` attachment handling, and `app-server` usage reads.

pub use super::cli_login::CodexLoginStatus;

mod history;
mod accounts;
pub use history::*;
pub use accounts::*;

use super::profiles::{self, profiles_root, resolve_where_binary};

use super::cli_login::{extract_url_with_prefixes, CliLogin};

use super::{
    silent_std_command, silent_tokio_command, AgentAdapter, AgentProvider, AgentStreamEvent,
    AgentTurnRequest, BoxFuture,
};

use crate::models::{
    AgentAccountProfile, AgentAccountUsageEntry, AgentCapabilities, AgentModelOption,
    AgentPermissionOption, AgentServiceTierOption, AgentUsageSnapshot, AgentUsageWindow,
    NovaSettings, PastCliSession,
};

use serde_json::{json, Value};

use std::path::{Path, PathBuf};

use std::process::{Child, Stdio};

use std::sync::{Mutex, OnceLock};

use std::time::Duration;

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

pub fn resolve_cli_path() -> Option<PathBuf> {
    static CODEX_CLI_PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
    CODEX_CLI_PATH
        .get_or_init(|| {
            resolve_where_binary("codex.exe")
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

// ============================================================================
// Official Codex CLI Guided OAuth Login Flow (`codex login`)
// ============================================================================

fn extract_openai_auth_url(text: &str) -> Option<String> {
    extract_url_with_prefixes(text, &["https://auth.openai.com/", "https://chatgpt.com/"])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fs_utils::user_home_dir;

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
