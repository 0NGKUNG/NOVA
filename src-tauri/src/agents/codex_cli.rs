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
    AgentCapabilities, AgentModelOption, AgentPermissionOption, AgentUsageSnapshot,
    AgentUsageWindow, CodexModelOption,
};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::OnceLock;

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
            let Ok(catalog) = serde_json::from_slice::<Value>(&output.stdout) else {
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
                    Some(AgentModelOption {
                        id,
                        name,
                        hint,
                        supported_efforts,
                        default_effort: Some(default_effort),
                        effort_in_slug: false,
                    })
                })
                .collect()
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
            label_th: Some("ขออนุมัติ".into()),
            hint_th: Some("แก้ไขไฟล์ใน workspace และขออนุมัติเมื่อต้องทำเกินขอบเขต".into()),
        },
        AgentPermissionOption {
            id: "smart".into(),
            label: "Approve for me".into(),
            hint: "Codex automatically reviews approval requests.".into(),
            label_th: Some("อนุมัติแทนฉัน".into()),
            hint_th: Some("ให้ Codex ตรวจสอบคำขออนุมัติโดยอัตโนมัติ".into()),
        },
        AgentPermissionOption {
            id: "full_access".into(),
            label: "Full Access".into(),
            hint: "Disable sandboxing and command approvals.".into(),
            label_th: Some("สิทธิ์เต็ม".into()),
            hint_th: Some("ปิด sandbox และไม่ขออนุมัติคำสั่ง".into()),
        },
        AgentPermissionOption {
            id: "review".into(),
            label: "Read Only".into(),
            hint: "Read workspace files without making changes.".into(),
            label_th: Some("อ่านอย่างเดียว".into()),
            hint_th: Some("อ่านไฟล์ใน workspace โดยไม่แก้ไข".into()),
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
            modes: false,
            host_permission_controls: false,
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
        Box::pin(async move {
            use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

            let cli = resolve_cli_path().ok_or_else(|| "Codex CLI was not found.".to_string())?;
            let mut command = silent_tokio_command(cli);
            command
                .args(["app-server", "--stdio"])
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .kill_on_drop(true);

            let mut server = command
                .spawn()
                .map_err(|error| format!("Could not start Codex app-server: {error}"))?;
            let mut stdin = server
                .stdin
                .take()
                .ok_or("Codex app-server stdin unavailable.")?;
            let stdout = server
                .stdout
                .take()
                .ok_or("Codex app-server stdout unavailable.")?;
            let mut lines = BufReader::new(stdout).lines();

            let result = tokio::time::timeout(std::time::Duration::from_secs(15), async {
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
                    let message: Value =
                        serde_json::from_str(&line).map_err(|error| error.to_string())?;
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
                    return Err(
                        "Codex app-server closed before initialization completed.".to_string()
                    );
                }

                stdin
                    .write_all(b"{\"method\":\"initialized\",\"params\":{}}\n")
                    .await
                    .map_err(|error| error.to_string())?;
                stdin
                    .write_all(
                        b"{\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}\n",
                    )
                    .await
                    .map_err(|error| error.to_string())?;
                stdin.flush().await.map_err(|error| error.to_string())?;

                while let Some(line) = lines.next_line().await.map_err(|error| error.to_string())? {
                    let message: Value =
                        serde_json::from_str(&line).map_err(|error| error.to_string())?;
                    if message.get("id").and_then(Value::as_i64) != Some(2) {
                        continue;
                    }
                    if let Some(error) = message.get("error") {
                        return Err(error
                            .get("message")
                            .and_then(Value::as_str)
                            .unwrap_or("Codex usage request failed.")
                            .to_string());
                    }
                    let result = message
                        .get("result")
                        .ok_or("Codex usage response was empty.")?;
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
                    if windows.is_empty() {
                        return Err(
                            "Codex did not return account rate-limit windows for this login."
                                .to_string(),
                        );
                    }
                    return Ok(AgentUsageSnapshot {
                        provider: AgentProvider::CodexCli,
                        windows,
                        updated_at: chrono::Utc::now().to_rfc3339(),
                    });
                }
                Err("Codex app-server closed before returning usage.".to_string())
            })
            .await
            .map_err(|_| "Codex usage request timed out.".to_string())??;

            Ok(result)
        })
    }
}
