//! Antigravity (`agy.exe`) CLI adapter.
//!
//! Owns AGY binary discovery, model catalog, persistent NDJSON stream spawning,
//! stream event parsing, image prompt formatting, and `/usage` inspection.

use super::{
    silent_std_command, silent_tokio_command, AgentAdapter, AgentProvider, AgentStreamEvent,
    AgentTurnRequest, BoxFuture,
};
use crate::models::{
    AgentCapabilities, AgentModelOption, AgentPermissionOption, AgentUsageSnapshot,
    AgentUsageWindow,
};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::OnceLock;

pub struct AgyAdapter;

pub static AGY_ADAPTER: AgyAdapter = AgyAdapter;

/// Returns true if an `agy` model slug already carries an explicit reasoning-effort suffix.
pub fn model_slug_has_effort_suffix(model: &str) -> bool {
    let lower = model.trim().to_ascii_lowercase();
    lower.ends_with("-low")
        || lower.ends_with("-medium")
        || lower.ends_with("-high")
        || lower.ends_with("-xhigh")
}

/// Resolves and caches the installed headless Antigravity CLI (`agy.exe`) path on Windows.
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
            if let Ok(out) = silent_std_command("where.exe").arg("agy.exe").output() {
                if out.status.success() {
                    if let Some(first) = String::from_utf8_lossy(&out.stdout).lines().next() {
                        let pb = PathBuf::from(first.trim());
                        if pb.is_file() {
                            return Some(pb);
                        }
                    }
                }
            }
            None
        })
        .clone()
}

fn agy_model_catalog() -> Vec<AgentModelOption> {
    let mk = |id: &str, name: &str, hint: &str, efforts: &[&str], def_eff: Option<&str>| {
        AgentModelOption {
            id: id.to_string(),
            name: name.to_string(),
            hint: Some(hint.to_string()),
            supported_efforts: efforts.iter().map(|e| (*e).to_string()).collect(),
            default_effort: def_eff.map(str::to_string),
            effort_in_slug: !efforts.is_empty(),
        }
    };

    vec![
        mk(
            "gemini-4-carbon",
            "4 Carbon",
            "Frontier coding default",
            &["low", "medium", "high", "xhigh"],
            Some("low"),
        ),
        mk(
            "gemini-4-neon",
            "4 Neon",
            "General reasoning",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-4-argon",
            "4 Argon",
            "Alternative reasoning tier",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gemini-4-hydrogen",
            "4 Hydrogen",
            "Architecture & deep debug",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-pro-orchestrator",
            "Orchestrator",
            "Plan and route work",
            &[],
            None,
        ),
        mk(
            "gemini-3.8-flash",
            "3.8 Flash",
            "Lowest latency",
            &["low", "medium", "high"],
            Some("low"),
        ),
        mk(
            "claude-opus-5-5",
            "Claude Opus 5.5",
            "Anthropic Opus",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "claude-sonnet-5-5",
            "Claude Sonnet 5.5",
            "Anthropic Sonnet",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gpt-oss-120b-medium",
            "GPT-OSS 120B (Med)",
            "Open-weights coding/chat",
            &[],
            None,
        ),
    ]
}

fn agy_permission_presets() -> Vec<AgentPermissionOption> {
    vec![
        AgentPermissionOption {
            id: "follow_agy".into(),
            label: "Follow AGY".into(),
            hint: "Follow Antigravity IDE's Turbo / Auto / Review setting".into(),
            label_th: Some("ตาม AGY IDE".into()),
            hint_th: Some("ใช้การตั้งค่า Turbo / Auto / Review จาก Antigravity IDE".into()),
        },
        AgentPermissionOption {
            id: "turbo".into(),
            label: "Turbo".into(),
            hint: "Auto-approve commands without prompts".into(),
            label_th: Some("เทอร์โบ".into()),
            hint_th: Some("อนุมัติคำสั่งอัตโนมัติโดยไม่ถาม".into()),
        },
        AgentPermissionOption {
            id: "smart_auto".into(),
            label: "Smart".into(),
            hint: "Auto-approve safe actions; ask on risky commands".into(),
            label_th: Some("สมาร์ท".into()),
            hint_th: Some("อนุมัติคำสั่งปลอดภัยอัตโนมัติ และถามเมื่อมีความเสี่ยง".into()),
        },
        AgentPermissionOption {
            id: "request_review".into(),
            label: "Review".into(),
            hint: "Ask in NOVA before running commands".into(),
            label_th: Some("ตรวจก่อนรัน".into()),
            hint_th: Some("ขออนุมัติใน NOVA ก่อนรันคำสั่ง".into()),
        },
    ]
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
            modes: true,
            host_permission_controls: true,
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
        "follow_agy"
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
        cmd.current_dir(req.workspace_dir)
            .stdin(if req.persistent_stream {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        if let Some(cid) = req.resume_conversation_id.map(str::trim).filter(|s| {
            !s.is_empty()
                && !s.starts_with("pending-")
                && !s.starts_with("session-")
                && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        }) {
            cmd.args(["--conversation", cid]);
        }

        // Only pass explicit non-default modes (`--mode auto` emits an unsupported warning on some accounts)
        if matches!(req.mode, "accept-edits" | "plan") {
            cmd.args(["--mode", req.mode]);
        }

        let clean_model = req
            .model
            .map(str::trim)
            .filter(|m| !m.is_empty() && !m.eq_ignore_ascii_case("auto"));
        if let Some(m) = clean_model {
            cmd.args(["--model", m]);
        }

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
                cmd.args(["--effort", eff]);
            }
        }

        if req.skip_permissions {
            cmd.arg("--dangerously-skip-permissions");
        }

        if req.persistent_stream {
            cmd.args([
                "--input-format",
                "stream-json",
                "--output-format",
                "stream-json",
            ]);
        } else {
            cmd.args(["--output-format", "stream-json", "-p", req.prompt]);
        }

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
                        let detail = ev
                            .get("error")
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
            let cli = resolve_cli_path().ok_or_else(|| "AGY CLI was not found.".to_string())?;
            let mut command = silent_tokio_command(cli);
            command
                .args(["--print", "/usage", "--output-format", "json"])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .kill_on_drop(true);

            let output =
                tokio::time::timeout(std::time::Duration::from_secs(25), command.output())
                    .await
                    .map_err(|_| "AGY usage refresh timed out.".to_string())?
                    .map_err(|error| format!("Could not query AGY usage: {error}"))?;
            let response: Value = serde_json::from_slice(&output.stdout).map_err(|error| {
                let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
                if stderr.is_empty() {
                    format!("AGY returned unreadable usage data: {error}")
                } else {
                    format!("AGY returned unreadable usage data: {stderr}")
                }
            })?;
            let data = response.pointer("/command/data").ok_or_else(|| {
                response
                    .get("response")
                    .and_then(Value::as_str)
                    .unwrap_or("AGY did not return usage data.")
                    .to_string()
            })?;
            let groups = data
                .get("groups")
                .and_then(Value::as_array)
                .ok_or_else(|| "AGY usage response did not include groups.".to_string())?;

            let mut windows = Vec::new();
            for group in groups {
                let group_name = group.get("name").and_then(Value::as_str).map(str::to_string);
                for bucket in group
                    .get("buckets")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                {
                    let Some(remaining) =
                        bucket.get("remaining_fraction").and_then(Value::as_f64)
                    else {
                        continue;
                    };
                    let id = bucket
                        .get("id")
                        .and_then(Value::as_str)
                        .unwrap_or("agy-usage")
                        .to_string();
                    let name = bucket
                        .get("name")
                        .and_then(Value::as_str)
                        .unwrap_or("Usage")
                        .to_string();
                    windows.push(AgentUsageWindow {
                        id,
                        name,
                        group: group_name.clone(),
                        window: bucket
                            .get("window")
                            .and_then(Value::as_str)
                            .map(str::to_string),
                        remaining_percent: (remaining.clamp(0.0, 1.0) * 100.0).round() as u8,
                        resets_at: bucket
                            .get("reset_time")
                            .and_then(Value::as_str)
                            .map(str::to_string),
                    });
                }
            }

            Ok(AgentUsageSnapshot {
                provider: AgentProvider::Agy,
                windows,
                updated_at: chrono::Utc::now().to_rfc3339(),
            })
        })
    }
}
