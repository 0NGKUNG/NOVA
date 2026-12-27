//! Antigravity (`agy.exe`) CLI adapter.
//!
//! Owns AGY binary discovery, live `agy models` catalog (with static fallback),
//! CLI permission preset mapping, persistent NDJSON stream spawning, stream event
//! parsing, image prompt formatting, and `/usage` inspection.

use super::profiles::resolve_where_binary;

mod auth;
mod models;
pub use auth::*;
pub use models::*;

use super::{
    silent_std_command, silent_tokio_command, AgentAdapter, AgentProvider, AgentStreamEvent,
    AgentTurnRequest, BoxFuture,
};

use crate::models::{
    AgentCapabilities, AgentModelOption, AgentOrchestratorConfig, AgentOrchestratorRoleOption,
    AgentPermissionOption, AgentUsageSnapshot, AgentUsageWindow, SlashCommandItem,
};

use serde_json::{json, Value};

use std::collections::HashMap;

use std::path::{Path, PathBuf};

use std::process::{Child, Stdio};

use std::sync::atomic::{AtomicBool, Ordering};

use std::sync::{OnceLock, RwLock};

pub struct AgyAdapter;

pub static AGY_ADAPTER: AgyAdapter = AgyAdapter;

/// Normalizes an AGY CLI permission mode (including graceful migration from legacy presets).
pub fn normalize_permission_preset(raw: Option<&str>) -> &'static str {
    match raw
        .map(str::trim)
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "accept_edits" | "accept-edits" => "accept-edits",
        "default" | "review" | "request_review" | "ask" => "default",
        "plan" => "plan",
        "full_access" | "full-access" | "turbo" => "full_access",
        _ => "auto",
    }
}

/// Maps a normalized AGY CLI mode into `(optional ACP/CLI mode value, --dangerously-skip-permissions)`.
pub fn resolve_cli_flags_for_preset(preset: &str) -> (Option<&'static str>, bool) {
    match normalize_permission_preset(Some(preset)) {
        "full_access" => (None, true),
        "accept-edits" => (Some("accept-edits"), false),
        "default" => (Some("default"), false),
        "plan" => (Some("plan"), false),
        _ => (Some("auto"), false),
    }
}

/// Resolves and caches the installed headless Antigravity CLI path.
#[cfg(windows)]
pub fn resolve_cli_path() -> Option<PathBuf> {
    static AGY_CLI_PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
    AGY_CLI_PATH
        .get_or_init(|| {
            if let Some(local) = std::env::var_os("LOCALAPPDATA") {
                let p = PathBuf::from(local).join("agy").join("bin").join("agy.exe");
                if p.is_file() {
                    return Some(p);
                }
            }
            if let Some(home) = std::env::var_os("USERPROFILE") {
                let p = PathBuf::from(home)
                    .join("AppData")
                    .join("Local")
                    .join("agy")
                    .join("bin")
                    .join("agy.exe");
                if p.is_file() {
                    return Some(p);
                }
            }
            resolve_where_binary("agy.exe")
        })
        .clone()
}

#[cfg(not(windows))]
pub fn resolve_cli_path() -> Option<PathBuf> {
    static AGY_CLI_PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
    AGY_CLI_PATH
        .get_or_init(|| {
            if let Some(home) = crate::fs_utils::user_home_dir() {
                for p in [
                    home.join(".local").join("bin").join("agy"),
                    home.join(".gemini")
                        .join("antigravity-cli")
                        .join("bin")
                        .join("agy"),
                ] {
                    if p.is_file() {
                        return Some(p);
                    }
                }
            }
            resolve_where_binary("agy")
        })
        .clone()
}

fn agy_permission_presets() -> Vec<AgentPermissionOption> {
    vec![
        AgentPermissionOption {
            id: "auto".into(),
            label: "Auto".into(),
            hint: "Approve edits and safe commands; ask before irreversible actions.".into(),
        },
        AgentPermissionOption {
            id: "accept-edits".into(),
            label: "Accept edits".into(),
            hint: "Approve file edits in the workspace without asking.".into(),
        },
        AgentPermissionOption {
            id: "default".into(),
            label: "Default".into(),
            hint: "Ask before edits and commands, per your permission settings.".into(),
        },
        AgentPermissionOption {
            id: "plan".into(),
            label: "Plan".into(),
            hint: "Plan carefully before executing a task.".into(),
        },
        AgentPermissionOption {
            id: "full_access".into(),
            label: "Full Access".into(),
            hint: "Bypass all CLI permission prompts (--dangerously-skip-permissions).".into(),
        },
    ]
}

/// Builds exact `agy.exe` CLI arguments for a single-shot or persistent stream turn.
pub fn build_agy_spawn_args(req: &AgentTurnRequest<'_>) -> Vec<String> {
    let mut args = Vec::new();
    if let Some(cid) = req.resume_conversation_id.map(str::trim).filter(|s| {
        !s.is_empty()
            && !s.starts_with("pending-")
            && !s.starts_with("session-")
            && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
    }) {
        args.push("--conversation".to_string());
        args.push(cid.to_string());
    }

    let preset = normalize_permission_preset(req.permission_preset);
    let (mode_flag, skip_permissions) = resolve_cli_flags_for_preset(preset);
    if let Some(mode) = mode_flag {
        args.push("--mode".to_string());
        args.push(mode.to_string());
    }

    let clean_model = req
        .model
        .map(str::trim)
        .filter(|m| !m.is_empty() && !m.eq_ignore_ascii_case("auto"));
    let is_orch = clean_model.map(is_orchestrator_model_id).unwrap_or(false);
    if let Some(m) = clean_model {
        args.push("--model".to_string());
        if is_orch {
            args.push(resolve_orchestrator_wire_model(
                req.orchestrator_planner,
                &[],
            ));
        } else {
            args.push(m.to_string());
        }
    }

    if is_orch {
        let mut orch_settings = serde_json::Map::new();
        if let Some(p) = req
            .orchestrator_planner
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            orch_settings.insert("planner".to_string(), Value::String(p.to_string()));
        }
        if let Some(e) = req
            .orchestrator_executor
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            orch_settings.insert("executor".to_string(), Value::String(e.to_string()));
        }
        if !orch_settings.is_empty() {
            let settings_payload = json!({ "orchestrator": Value::Object(orch_settings) });
            args.push("--settings".to_string());
            args.push(settings_payload.to_string());
        }
    } else {
        // Suffixed `agy` slugs (e.g. `gemini-3.8-flash-medium`) fail if paired with `--effort`.
        let model_has_suffix = clean_model
            .map(model_slug_has_effort_suffix)
            .unwrap_or(false);
        if !model_has_suffix {
            if let Some(eff) = req
                .effort
                .map(str::trim)
                .filter(|e| matches!(*e, "low" | "medium" | "high" | "xhigh" | "max"))
            {
                args.push("--effort".to_string());
                args.push(eff.to_string());
            }
        }
    }

    if skip_permissions {
        args.push("--dangerously-skip-permissions".to_string());
    }
    if req.remote_agent {
        args.push("--remote-agent".to_string());
    }
    if req.new_project {
        args.push("--new-project".to_string());
    }
    if let Some(proj) = req
        .remote_project
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(|c| c.is_control()))
    {
        args.push("--project".to_string());
        args.push(proj.to_string());
    }
    if req.disable_slash_commands {
        args.push("--disable-slash-commands".to_string());
    }
    if let Some(schema) = req
        .json_schema
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(|c| c.is_control()))
    {
        args.push("--json-schema".to_string());
        args.push(schema.to_string());
    }
    if req.sandbox_enabled {
        args.push("--sandbox".to_string());
    }
    for dir in req.extra_dirs {
        let clean_dir = dir.trim();
        if !clean_dir.is_empty() && !clean_dir.chars().any(|c| c.is_control()) {
            args.push("--add-dir".to_string());
            args.push(clean_dir.to_string());
        }
    }
    if let Some(agent_name) = req.custom_agent.map(str::trim).filter(|s| {
        !s.is_empty() && !s.eq_ignore_ascii_case("default") && !s.chars().any(|c| c.is_control())
    }) {
        args.push("--agent".to_string());
        args.push(agent_name.to_string());
    }

    if req.persistent_stream {
        args.extend([
            "--input-format".to_string(),
            "stream-json".to_string(),
            "--output-format".to_string(),
            "stream-json".to_string(),
        ]);
    } else {
        args.extend([
            "--output-format".to_string(),
            "stream-json".to_string(),
            "-p".to_string(),
            req.prompt.to_string(),
        ]);
    }
    args
}

impl AgentAdapter for AgyAdapter {
    fn provider(&self) -> AgentProvider {
        AgentProvider::Agy
    }

    fn id(&self) -> &'static str {
        "agy"
    }

    fn display_name(&self) -> &'static str {
        "Antigravity CLI"
    }

    fn short_name(&self) -> &'static str {
        "AGY"
    }

    fn icon_path(&self) -> &'static str {
        "/agent-agy.svg"
    }

    fn capabilities(&self) -> AgentCapabilities {
        AgentCapabilities {
            persistent_stream: true,
            resume: true,
            model_selection: true,
            effort_selection: true,
            ide_hook_observation: true,
            image_attachments: true,
            usage_tracking: true,
        }
    }

    fn resolve_cli_path(&self) -> Option<PathBuf> {
        resolve_cli_path()
    }

    fn missing_cli_error(&self) -> &'static str {
        "Antigravity CLI (agy.exe) not found in %LOCALAPPDATA%\\agy\\bin"
    }

    fn list_models(&self, _cli_path: Option<&Path>) -> Vec<AgentModelOption> {
        agy_model_catalog()
    }

    fn permission_presets(&self) -> Vec<AgentPermissionOption> {
        agy_permission_presets()
    }

    fn default_permission_preset(&self) -> &'static str {
        "auto"
    }

    fn slash_commands(&self) -> Vec<SlashCommandItem> {
        agy_slash_commands()
    }

    fn custom_agents(&self) -> Vec<String> {
        crate::agy_admin::cached_custom_agents()
    }

    fn account_tier(&self) -> Option<String> {
        crate::agy_admin::cached_account_tier()
    }

    fn cli_version(&self) -> Option<String> {
        crate::agy_admin::cached_cli_version()
    }

    fn format_prompt_with_images(&self, prompt: &str, images: &[PathBuf]) -> String {
        let base = prompt.trim();
        if images.is_empty() {
            return base.to_string();
        }
        if images.len() == 1 {
            let sp = images[0].to_string_lossy();
            if base.is_empty() {
                format!(
                    "Inspect the attached screenshot at `{sp}` using read_file and fix any visual or UI issue you find."
                )
            } else {
                format!(
                    "{base}\n\n[Attached Screenshot: `{sp}` — inspect this image file with read_file]"
                )
            }
        } else {
            let bullets = images
                .iter()
                .map(|p| format!("- `{}`", p.to_string_lossy()))
                .collect::<Vec<_>>()
                .join("\n");
            if base.is_empty() {
                format!(
                    "Inspect the attached images using read_file and address what they show:\n{bullets}"
                )
            } else {
                format!(
                    "{base}\n\n[Attached Images — inspect each image file with read_file:\n{bullets}]"
                )
            }
        }
    }

    fn spawn_turn(&self, cli_path: &Path, req: &AgentTurnRequest<'_>) -> Result<Child, String> {
        let mut cmd = silent_std_command(cli_path.as_os_str());
        apply_no_browser_std_env(&mut cmd);
        cmd.current_dir(req.workspace_dir)
            .stdin(if req.persistent_stream {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        cmd.args(build_agy_spawn_args(req));
        cmd.spawn()
            .map_err(|e| format!("Failed to start headless agy.exe: {e}"))
    }

    fn parse_stream_line(&self, line: &str) -> Option<AgentStreamEvent> {
        let ev: Value = serde_json::from_str(line).ok()?;
        let kind = ev.get("event")?.as_str()?;
        match kind {
            "init" => Some(AgentStreamEvent::Init {
                conversation_id: ev
                    .get("conversation_id")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
                model: ev
                    .get("init")
                    .and_then(|i| i.get("model"))
                    .or_else(|| ev.get("model"))
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            }),
            "step_update" => {
                let su = ev.get("step_update")?;
                let step_type = su.get("step_type").and_then(Value::as_str).unwrap_or("");
                let delta = su
                    .get("text_delta")
                    .or_else(|| su.get("delta"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                if !delta.is_empty() {
                    return Some(AgentStreamEvent::TextDelta {
                        delta: delta.to_string(),
                    });
                }
                match step_type {
                    "user_input" => Some(AgentStreamEvent::UserInputAccepted),
                    "tool" => {
                        let tool_name = su
                            .get("tool_name")
                            .or_else(|| su.get("name"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .unwrap_or("tool");
                        Some(AgentStreamEvent::ToolStarted {
                            call_id: None,
                            tool_name: tool_name.to_string(),
                            summary: format!("Running {tool_name}…"),
                            detail: None,
                            verb: "Running".into(),
                            file_path: None,
                        })
                    }
                    "agent_response" => Some(AgentStreamEvent::ResponseStarted),
                    "error_message" => {
                        let detail = su
                            .get("error")
                            .or_else(|| su.get("message"))
                            .or_else(|| su.get("text"))
                            .or_else(|| ev.get("error"))
                            .or_else(|| ev.get("message"))
                            .or_else(|| ev.get("text"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .unwrap_or("The agent reported an error while running this turn.");
                        Some(AgentStreamEvent::ErrorMessage {
                            message: detail.to_string(),
                        })
                    }
                    _ => None,
                }
            }
            "result" => {
                let res = ev.get("result")?;
                let status_str = res.get("status").and_then(Value::as_str).unwrap_or("");
                let resp_str = res
                    .get("response")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
                let err_str = res
                    .get("error")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
                let ok = status_str.eq_ignore_ascii_case("SUCCESS")
                    || (resp_str.is_some() && err_str.is_none());
                Some(AgentStreamEvent::TurnResult {
                    ok,
                    response: resp_str,
                    error: err_str,
                    used_tokens: None,
                    window_tokens: None,
                    cost_usd: None,
                })
            }
            _ => None,
        }
    }

    fn parse_non_json_error(&self, line: &str) -> Option<String> {
        if let Some(rest) = line.strip_prefix("AGY_ERROR:") {
            if let Ok(v) = serde_json::from_str::<Value>(rest.trim()) {
                if let Some(se) = v
                    .get("short_error")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    return Some(se.to_string());
                }
            }
        } else if let Some(rest) = line.strip_prefix("error:") {
            let msg = rest.trim();
            if !msg.is_empty() {
                return Some(msg.to_string());
            }
        }
        None
    }

    fn read_usage<'a>(&'a self) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        Box::pin(async move {
            if !has_agy_auth_credential() {
                return Err(
                    "Antigravity is signed out — finish signing in to refresh usage.".to_string(),
                );
            }
            if is_agy_auth_paused() {
                return Err(
                    "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                        .to_string(),
                );
            }
            let cli = resolve_cli_path().ok_or_else(|| "AGY CLI was not found.".to_string())?;
            let mut command = silent_tokio_command(cli);
            apply_no_browser_tokio_env(&mut command);
            command
                .args(["usage", "--json"])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .kill_on_drop(true);

            let output =
                tokio::time::timeout(std::time::Duration::from_secs(18), command.output())
                    .await
                    .map_err(|_| {
                        mark_agy_auth_required();
                        "AGY usage refresh timed out — sign in under Settings → Agents → Antigravity if your session expired.".to_string()
                    })?
                    .map_err(|error| format!("Could not query AGY usage: {error}"))?;
            let stdout_str = String::from_utf8_lossy(&output.stdout);
            let stderr_str = String::from_utf8_lossy(&output.stderr);
            if looks_like_agy_auth_prompt(&stdout_str) || looks_like_agy_auth_prompt(&stderr_str) {
                mark_agy_auth_required();
                return Err(
                    "Antigravity sign-in required — sign in under Settings → Agents → Antigravity."
                        .to_string(),
                );
            }
            match parse_agy_usage_json(&output.stdout) {
                Ok(snapshot) => {
                    clear_agy_auth_required();
                    Ok(snapshot)
                }
                Err(err) => {
                    let stderr = stderr_str.trim().to_string();
                    if stderr.is_empty() || !err.starts_with("AGY returned unreadable usage data:")
                    {
                        Err(err)
                    } else {
                        Err(format!("AGY returned unreadable usage data: {stderr}"))
                    }
                }
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn empty_req<'a>(ws: &'a Path, prompt: &'a str) -> AgentTurnRequest<'a> {
        AgentTurnRequest {
            workspace_dir: ws,
            resume_conversation_id: None,
            prompt,
            model: None,
            effort: None,
            permission_preset: None,
            sandbox_mode: None,
            approval_policy: None,
            images: &[],
            persistent_stream: false,
            orchestrator_planner: None,
            orchestrator_executor: None,
            remote_agent: false,
            remote_project: None,
            new_project: false,
            disable_slash_commands: false,
            json_schema: None,
            sandbox_enabled: false,
            extra_dirs: &[],
            custom_agent: None,
            fork_session: false,
        }
    }

    #[test]
    fn nonexistent_credential_target_returns_false_safely() {
        assert!(!has_generic_credential_target(
            "__nova_nonexistent_test_target__"
        ));
    }

    #[test]
    fn auth_prompt_detector_and_circuit_breaker_work_accurately() {
        assert!(looks_like_agy_auth_prompt(
            "Open https://accounts.google.com/o/oauth2/auth in your browser"
        ));
        assert!(looks_like_agy_auth_prompt("oauth error: invalid_grant"));
        assert!(looks_like_agy_auth_prompt(
            "Please enter the authorization code."
        ));
        assert!(looks_like_agy_auth_prompt(
            "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in."
        ));
        assert!(looks_like_agy_auth_prompt(
            "Authentication required. Please visit the URL to log in:"
        ));
        assert!(!looks_like_agy_auth_prompt(r#"{"models":[]}"#));
        assert!(!looks_like_agy_auth_prompt(
            "request timed out connecting to endpoint"
        ));

        clear_agy_auth_required();
        assert!(!is_agy_auth_paused());
        mark_agy_auth_required();
        assert!(is_agy_auth_paused());
        clear_agy_auth_required();
        assert!(!is_agy_auth_paused());
    }

    #[test]
    fn parses_live_agy_usage_json_snapshot() {
        let sample = serde_json::json!({
            "conversation_id": "",
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {
                                    "id": "gemini-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 0.27129,
                                    "reset_time": "2026-12-09T08:29:03Z"
                                },
                                {
                                    "id": "gemini-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "remaining_fraction": 0.58078,
                                    "reset_time": "2026-12-03T21:05:23Z"
                                }
                            ]
                        },
                        {
                            "name": "Claude and GPT models",
                            "buckets": [
                                {
                                    "id": "3p-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 1.0,
                                    "reset_time": "1970-01-01T00:00:00Z"
                                },
                                {
                                    "id": "3p-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "remaining_fraction": 1.0,
                                    "reset_time": "1970-01-01T00:00:00Z"
                                }
                            ]
                        }
                    ]
                }
            }
        });
        let raw = serde_json::to_vec(&sample).unwrap();
        let snap = parse_agy_usage_json(&raw).unwrap();
        assert_eq!(snap.provider, AgentProvider::Agy);
        assert_eq!(snap.windows.len(), 4);
        assert_eq!(snap.windows[0].id, "gemini-weekly");
        assert_eq!(snap.windows[0].group.as_deref(), Some("Gemini Models"));
        assert_eq!(snap.windows[0].remaining_percent, 27);
        assert_eq!(snap.windows[1].id, "gemini-5h");
        assert_eq!(snap.windows[1].remaining_percent, 58);
        assert_eq!(snap.windows[2].id, "3p-weekly");
        assert_eq!(
            snap.windows[2].group.as_deref(),
            Some("Claude and GPT models")
        );
        assert_eq!(snap.windows[2].remaining_percent, 100);
        assert_eq!(snap.windows[3].id, "3p-5h");
        assert_eq!(snap.windows[3].remaining_percent, 100);
    }

    #[test]
    fn build_agy_spawn_args_covers_all_modes_models_and_orchestrator() {
        let ws = Path::new("c:\\repo");

        // 1. Normal base model + effort + single-shot prompt
        let mut req = empty_req(ws, "Fix bug");
        req.model = Some("gemini-4-neon");
        req.effort = Some("xhigh");
        req.permission_preset = Some("accept_edits");
        req.resume_conversation_id = Some("7a40568a-9360-471a-9c15-1592b917046e");
        let args = build_agy_spawn_args(&req);
        assert_eq!(
            args,
            vec![
                "--conversation",
                "7a40568a-9360-471a-9c15-1592b917046e",
                "--mode",
                "accept-edits",
                "--model",
                "gemini-4-neon",
                "--effort",
                "xhigh",
                "--output-format",
                "stream-json",
                "-p",
                "Fix bug",
            ]
        );

        // 2. Suffixed model suppresses `--effort`, full_access emits `--dangerously-skip-permissions`, pending-* resume ID skipped
        let mut req_suf = empty_req(ws, "Hello");
        req_suf.model = Some("gemini-3.8-flash-medium");
        req_suf.effort = Some("high");
        req_suf.permission_preset = Some("turbo");
        req_suf.resume_conversation_id = Some("pending-12345");
        req_suf.persistent_stream = true;
        let args_suf = build_agy_spawn_args(&req_suf);
        assert!(!args_suf.contains(&"--conversation".to_string()));
        assert!(!args_suf.contains(&"--mode".to_string()));
        assert!(!args_suf.contains(&"--effort".to_string()));
        assert!(args_suf.contains(&"--dangerously-skip-permissions".to_string()));
        assert!(args_suf.contains(&"--input-format".to_string()));

        // 3. Orchestrator resolves wire model from planner and emits `--settings` instead of `--effort`
        let mut req_orch = empty_req(ws, "Plan & execute");
        req_orch.model = Some("gemini-pro-orchestrator");
        req_orch.effort = Some("high");
        req_orch.orchestrator_planner = Some("gemini-4-carbon-high");
        req_orch.orchestrator_executor = Some("claude-sonnet-5-5-medium");
        let args_orch = build_agy_spawn_args(&req_orch);
        assert!(!args_orch.contains(&"--effort".to_string()));
        let model_idx = args_orch.iter().position(|a| a == "--model").unwrap();
        assert_eq!(args_orch[model_idx + 1], "gemini-pro-orchestrator");
        let settings_idx = args_orch.iter().position(|a| a == "--settings").unwrap();
        let parsed: Value = serde_json::from_str(&args_orch[settings_idx + 1]).unwrap();
        assert_eq!(parsed["orchestrator"]["planner"], "gemini-4-carbon-high");
        assert_eq!(
            parsed["orchestrator"]["executor"],
            "claude-sonnet-5-5-medium"
        );
    }

    #[test]
    fn parse_agy_usage_json_parses_groups_clamps_fractions_and_handles_errors() {
        let valid = br#"{
            "command": {
                "data": {
                    "groups": [
                        {
                            "name": "Gemini",
                            "buckets": [
                                { "id": "pro", "name": "Gemini 4 Pro", "window": "5h", "remaining_fraction": 0.544, "reset_time": "2026-12-03T20:00:00Z" },
                                { "id": "over", "name": "Over", "remaining_fraction": 1.25 },
                                { "id": "under", "name": "Under", "remaining_fraction": -0.1 },
                                { "id": "skip", "name": "MissingFraction" }
                            ]
                        }
                    ]
                }
            }
        }"#;
        let snap = parse_agy_usage_json(valid).unwrap();
        assert_eq!(snap.windows.len(), 3);
        assert_eq!(snap.windows[0].group.as_deref(), Some("Gemini"));
        assert_eq!(snap.windows[0].remaining_percent, 54);
        assert_eq!(snap.windows[1].remaining_percent, 100);
        assert_eq!(snap.windows[2].remaining_percent, 0);

        assert!(parse_agy_usage_json(br#"{"response":"Not signed in"}"#).is_err());
        assert!(parse_agy_usage_json(br#"not json"#).is_err());
    }

    #[test]
    fn stream_parser_non_json_errors_and_image_prompt_formatting() {
        let init = AGY_ADAPTER
            .parse_stream_line(
                r#"{"event":"init","conversation_id":"abc-123","init":{"model":"gemini-4-neon"}}"#,
            )
            .unwrap();
        assert!(
            matches!(init, AgentStreamEvent::Init { conversation_id: Some(c), model: Some(m) } if c == "abc-123" && m == "gemini-4-neon")
        );

        let delta = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"text_delta":"Hi "}}"#)
            .unwrap();
        assert!(matches!(delta, AgentStreamEvent::TextDelta { delta: d } if d == "Hi "));

        let ui = AGY_ADAPTER
            .parse_stream_line(
                r#"{"event":"step_update","step_update":{"step_type":"user_input"}}"#,
            )
            .unwrap();
        assert!(matches!(ui, AgentStreamEvent::UserInputAccepted));

        let tool = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"step_type":"tool","tool_name":"read_file"}}"#)
            .unwrap();
        assert!(
            matches!(tool, AgentStreamEvent::ToolStarted { tool_name, .. } if tool_name == "read_file")
        );

        let resp = AGY_ADAPTER
            .parse_stream_line(
                r#"{"event":"step_update","step_update":{"step_type":"agent_response"}}"#,
            )
            .unwrap();
        assert!(matches!(resp, AgentStreamEvent::ResponseStarted));

        let res_ok = AGY_ADAPTER
            .parse_stream_line(
                r#"{"event":"result","result":{"status":"SUCCESS","response":"Done"}}"#,
            )
            .unwrap();
        assert!(
            matches!(res_ok, AgentStreamEvent::TurnResult { ok: true, response: Some(r), .. } if r == "Done")
        );

        let res_err = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"result","result":{"status":"ERROR","error":"Boom"}}"#)
            .unwrap();
        assert!(
            matches!(res_err, AgentStreamEvent::TurnResult { ok: false, error: Some(e), .. } if e == "Boom")
        );

        assert_eq!(
            AGY_ADAPTER
                .parse_non_json_error(r#"AGY_ERROR:{"short_error":"Quota exhausted"}"#)
                .as_deref(),
            Some("Quota exhausted")
        );
        assert_eq!(
            AGY_ADAPTER
                .parse_non_json_error("error: something broke")
                .as_deref(),
            Some("something broke")
        );

        assert_eq!(AGY_ADAPTER.format_prompt_with_images(" hi ", &[]), "hi");
        let p1 = PathBuf::from("c:\\tmp\\shot.png");
        let single = AGY_ADAPTER.format_prompt_with_images("", std::slice::from_ref(&p1));
        assert!(single.contains("shot.png") && single.contains("read_file"));
        let p2 = PathBuf::from("c:\\tmp\\two.png");
        let multi = AGY_ADAPTER.format_prompt_with_images("Check both", &[p1, p2]);
        assert!(
            multi.contains("shot.png") && multi.contains("two.png") && multi.contains("Check both")
        );
    }

    #[test]
    fn acp_model_and_command_cache_helpers_work_safely() {
        let model_slot: RwLock<Option<Vec<AgentModelOption>>> = RwLock::new(None);
        let acp_models = json!([
            { "modelId": "gemini-4-neon-high", "name": "Gemini 4 Neon (High)" },
            { "modelId": "gemini-4-neon-xhigh", "name": "Gemini 4 Neon (XHigh)" },
            { "modelId": "gemini-pro-orchestrator-neon", "name": "Orchestrator (Neon)" }
        ]);
        assert!(update_live_models_in_slot(&model_slot, &acp_models));
        {
            let g = model_slot.read().unwrap();
            let list = g.as_ref().unwrap();
            let neon = list.iter().find(|m| m.id == "gemini-4-neon").unwrap();
            assert_eq!(neon.supported_efforts, vec!["high", "xhigh"]);
            assert!(list.iter().any(|m| m.id == "gemini-pro-orchestrator"));
        }

        // Guard must refuse effort-less downgrade once effort-rich catalog exists
        let effort_less = json!([
            { "modelId": "gemini-4-neon", "name": "Gemini 4 Neon" },
            { "modelId": "gemini-4-carbon", "name": "Gemini 4 Carbon" }
        ]);
        assert!(!update_live_models_in_slot(&model_slot, &effort_less));
        {
            let g = model_slot.read().unwrap();
            let neon = g
                .as_ref()
                .unwrap()
                .iter()
                .find(|m| m.id == "gemini-4-neon")
                .unwrap();
            assert_eq!(neon.supported_efforts, vec!["high", "xhigh"]);
        }

        let cmd_slot: RwLock<Option<Vec<SlashCommandItem>>> = RwLock::new(None);
        assert!(seed_commands_in_slot(
            &cmd_slot,
            vec![SlashCommandItem {
                name: "skill-a".into(),
                description: "First".into()
            }]
        ));
        assert!(!seed_commands_in_slot(
            &cmd_slot,
            vec![SlashCommandItem {
                name: "skill-b".into(),
                description: "Second".into()
            }]
        ));
        assert!(update_live_commands_in_slot(
            &cmd_slot,
            &[("/compact".to_string(), "Compact".to_string())]
        ));
        assert_eq!(
            cmd_slot.read().unwrap().as_ref().unwrap()[0].name,
            "compact"
        );

        let fb = fallback_model_catalog();
        let orch = fb.iter().find(|m| m.id == ORCHESTRATOR_MODEL_ID).unwrap();
        assert!(orch.orchestrator.as_ref().unwrap().planners.len() >= 3);
        assert!(orch.orchestrator.as_ref().unwrap().executors.len() >= 2);
    }

    #[test]
    fn builds_remote_agent_and_advanced_cli_flags() {
        let ws = Path::new("C:\\repo");
        let extra = vec!["C:\\shared".to_string()];
        let mut r = empty_req(ws, "Summarize architecture");
        r.remote_agent = true;
        r.new_project = true;
        r.remote_project = Some("proj-123");
        r.disable_slash_commands = true;
        r.json_schema = Some("{\"type\":\"object\"}");
        r.sandbox_enabled = true;
        r.extra_dirs = &extra;
        r.custom_agent = Some("reviewer");

        let args = build_agy_spawn_args(&r);
        assert!(args.contains(&"--remote-agent".to_string()));
        assert!(args.contains(&"--new-project".to_string()));
        assert!(args.windows(2).any(|w| w == ["--project", "proj-123"]));
        assert!(args.contains(&"--disable-slash-commands".to_string()));
        assert!(args
            .windows(2)
            .any(|w| w == ["--json-schema", "{\"type\":\"object\"}"]));
        assert!(args.contains(&"--sandbox".to_string()));
        assert!(args.windows(2).any(|w| w == ["--add-dir", "C:\\shared"]));
        assert!(args.windows(2).any(|w| w == ["--agent", "reviewer"]));
    }
}
