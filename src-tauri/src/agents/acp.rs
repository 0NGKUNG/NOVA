//! Reusable Agent Client Protocol (ACP) JSON-RPC 2.0 client over stdio.
//!
//! Speaks the open ACP specification used natively by `agy acp`, `gemini --acp`,
//! `opencode acp`, and official ACP adapters (`claude-agent-acp`, `codex-acp`).
//! Gives NOVA real native CLI execution, native mode/model switching, streaming
//! tool/diff/plan telemetry, clean cancellation, and real `session/request_permission`
//! approvals without fragile hook guesswork.

use super::silent_std_command;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{ChildStdin, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{mpsc, oneshot};

/// Configuration for spawning an ACP-compliant CLI server process.
#[derive(Debug, Clone)]
pub struct AcpLaunchConfig {
    pub program: PathBuf,
    pub args: Vec<String>,
    pub workspace_dir: PathBuf,
    pub auth_method_id: Option<String>,
    pub resume_session_id: Option<String>,
    pub bypass_permissions: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AcpPermissionOption {
    pub option_id: String,
    pub name: String,
    pub kind: String, // "allow_once" | "allow_always" | "reject_once" | "reject_always"
}

#[derive(Debug, Clone)]
pub struct AcpPermissionRequest {
    pub rpc_id: Value,
    pub session_id: String,
    pub tool_call_id: Option<String>,
    pub tool_name: String,
    pub title: Option<String>,
    pub kind: Option<String>,
    pub args: Value,
    pub command_line: Option<String>,
    pub target_file: Option<String>,
    pub options: Vec<AcpPermissionOption>,
}

#[derive(Debug, Clone)]
pub enum AcpPermissionDecision {
    Selected(String),
    Cancelled,
}

#[derive(Debug, Clone)]
pub struct AcpDiffEntry {
    pub path: String,
    pub old_text: Option<String>,
    pub new_text: String,
}

#[derive(Debug, Clone)]
pub enum AcpNotification {
    AgentMessageChunk {
        text: String,
    },
    AgentThoughtChunk {
        text: String,
    },
    SessionInfoUpdate {
        title: Option<String>,
    },
    PlanUpdate {
        entries: Vec<(String, String)>,
    },
    ToolCall {
        call_id: Option<String>,
        tool_name: String,
        title: Option<String>,
        kind: Option<String>,
        status: String,
        args: Value,
        command_line: Option<String>,
        target_file: Option<String>,
        output: Option<String>,
        diffs: Vec<AcpDiffEntry>,
    },
    ConfigOptionsUpdated {
        config_options: Value,
    },
    CurrentModeUpdated {
        mode_id: String,
    },
    UsageUpdate {
        used: u64,
        size: u64,
    },
    AvailableCommandsUpdated {
        commands: Vec<(String, String)>,
    },
    PermissionRequested {
        req: AcpPermissionRequest,
    },
    ProcessExited {
        stderr: String,
    },
}

#[derive(Debug, Clone)]
pub struct AcpListedSession {
    pub session_id: String,
    pub cwd: String,
    pub title: String,
    pub updated_at: String,
}

#[derive(Debug, Clone)]
pub struct AcpForkedSession {
    pub session_id: String,
    pub config_options: Value,
    pub current_mode_id: Option<String>,
    pub current_model_id: Option<String>,
}

/// Parses an ACP `session/fork` JSON-RPC response into `AcpForkedSession`.
pub fn parse_fork_session_response(res: &Value) -> Result<AcpForkedSession, String> {
    let session_id = res
        .get("sessionId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "ACP session/fork response did not include sessionId".to_string())?
        .to_string();
    let config_options = res.get("configOptions").cloned().unwrap_or(Value::Null);
    let current_mode_id = res
        .pointer("/modes/currentModeId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| extract_config_current_value(&config_options, "mode"));
    let current_model_id = res
        .pointer("/models/currentModelId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| extract_config_current_value(&config_options, "model"));
    Ok(AcpForkedSession {
        session_id,
        config_options,
        current_mode_id,
        current_model_id,
    })
}

/// Normalizes an ACP `cwd` string (e.g. `"/C:/Users/ongch/Desktop/NOVA"` -> `"C:\\Users\\ongch\\Desktop\\NOVA"`).
pub fn normalize_acp_cwd(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = if trimmed.len() >= 3
        && trimmed.starts_with('/')
        && trimmed.as_bytes()[1].is_ascii_alphabetic()
        && trimmed.as_bytes()[2] == b':'
    {
        &trimmed[1..]
    } else {
        trimmed
    };
    #[cfg(windows)]
    {
        stripped.replace('/', "\\")
    }
    #[cfg(not(windows))]
    {
        stripped.to_string()
    }
}

#[derive(Debug, Clone)]
pub struct AcpSessionMetadata {
    pub session_id: String,
    pub available_models: Value,
    pub config_options: Value,
    pub current_mode_id: Option<String>,
    pub current_model_id: Option<String>,
    pub supports_images: bool,
    pub account_tier: Option<String>,
}

/// Active stdio JSON-RPC 2.0 connection to a child ACP server process.
pub struct AcpClient {
    pid: u32,
    stdin: Mutex<ChildStdin>,
    next_id: AtomicU64,
    alive: AtomicBool,
    pending_calls: Arc<Mutex<HashMap<u64, oneshot::Sender<Result<Value, String>>>>>,
}

impl AcpClient {
    /// Spawns the ACP CLI process and starts dedicated stdout/stderr reader threads.
    pub fn spawn(
        cfg: &AcpLaunchConfig,
    ) -> Result<(Arc<Self>, mpsc::UnboundedReceiver<AcpNotification>), String> {
        let mut cmd = silent_std_command(cfg.program.as_os_str());
        super::agy::apply_no_browser_std_env(&mut cmd);
        cmd.args(&cfg.args)
            .current_dir(&cfg.workspace_dir)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Failed to spawn ACP CLI ({}): {e}", cfg.program.display()))?;
        let pid = child.id();
        let stdin = child
            .stdin
            .take()
            .ok_or_else(|| "ACP CLI did not expose stdin pipe".to_string())?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| "ACP CLI did not expose stdout pipe".to_string())?;
        let stderr = child.stderr.take();

        let pending_calls: Arc<Mutex<HashMap<u64, oneshot::Sender<Result<Value, String>>>>> =
            Arc::new(Mutex::new(HashMap::new()));
        let (notif_tx, notif_rx) = mpsc::unbounded_channel::<AcpNotification>();

        let client = Arc::new(Self {
            pid,
            stdin: Mutex::new(stdin),
            next_id: AtomicU64::new(1),
            alive: AtomicBool::new(true),
            pending_calls: pending_calls.clone(),
        });

        let stderr_lines: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
        if let Some(err_pipe) = stderr {
            let err_buf = stderr_lines.clone();
            std::thread::spawn(move || {
                let reader = BufReader::new(err_pipe);
                for line in reader.lines().map_while(Result::ok) {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() {
                        if let Ok(mut g) = err_buf.lock() {
                            g.push(trimmed.to_string());
                            if g.len() > 24 {
                                g.remove(0);
                            }
                        }
                    }
                }
            });
        }

        let reader_client = client.clone();
        let reader_pending = pending_calls;
        let reader_stderr = stderr_lines;
        std::thread::spawn(move || {
            let reader = BufReader::new(stdout);
            for line in reader.lines().map_while(Result::ok) {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    continue;
                }
                let Ok(msg) = serde_json::from_str::<Value>(trimmed) else {
                    continue;
                };

                let method_opt = msg.get("method").and_then(|v| v.as_str());
                let id_opt = msg.get("id").filter(|v| !v.is_null());

                if let (Some(method), Some(rpc_id)) = (method_opt, id_opt) {
                    // Server -> Client JSON-RPC Request
                    if method == "session/request_permission" {
                        if let Some(req) = parse_permission_request(rpc_id.clone(), &msg["params"])
                        {
                            let _ = notif_tx.send(AcpNotification::PermissionRequested { req });
                            continue;
                        }
                    }
                    // Reply with Method Not Found for unsupported server requests so ACP never stalls
                    let _ = reader_client.write_json(&json!({
                        "jsonrpc": "2.0",
                        "id": rpc_id,
                        "error": {
                            "code": -32601,
                            "message": format!("Method not supported by NOVA client: {method}")
                        }
                    }));
                } else if let Some(method) = method_opt {
                    // Server -> Client JSON-RPC Notification
                    if method == "session/update" {
                        if let Some(notif) = parse_session_update(&msg["params"]) {
                            let _ = notif_tx.send(notif);
                        }
                    }
                } else if let Some(id_val) = id_opt {
                    // Response to a Client -> Server JSON-RPC Request
                    let numeric_id = id_val
                        .as_u64()
                        .or_else(|| id_val.as_str().and_then(|s| s.parse::<u64>().ok()));
                    if let Some(id_num) = numeric_id {
                        let waiter = reader_pending
                            .lock()
                            .ok()
                            .and_then(|mut map| map.remove(&id_num));
                        if let Some(tx) = waiter {
                            if let Some(err) = msg.get("error").filter(|v| !v.is_null()) {
                                let err_msg = err
                                    .get("message")
                                    .and_then(|v| v.as_str())
                                    .unwrap_or("ACP JSON-RPC error")
                                    .to_string();
                                let _ = tx.send(Err(err_msg));
                            } else {
                                let _ = tx.send(Ok(msg.get("result").cloned().unwrap_or(Value::Null)));
                            }
                        }
                    }
                }
            }

            // Reap child process and wake any remaining pending calls
            let _ = child.wait();
            reader_client.alive.store(false, Ordering::SeqCst);
            let err_summary = reader_stderr
                .lock()
                .ok()
                .map(|v| v.join("\n"))
                .unwrap_or_default();
            if let Ok(mut map) = reader_pending.lock() {
                for (_, tx) in map.drain() {
                    let msg = if err_summary.is_empty() {
                        "ACP CLI process exited unexpectedly".to_string()
                    } else {
                        format!("ACP CLI exited: {err_summary}")
                    };
                    let _ = tx.send(Err(msg));
                }
            }
            let _ = notif_tx.send(AcpNotification::ProcessExited {
                stderr: err_summary,
            });
        });

        Ok((client, notif_rx))
    }

    pub fn pid(&self) -> u32 {
        self.pid
    }

    pub fn is_alive(&self) -> bool {
        self.alive.load(Ordering::SeqCst)
    }

    fn write_json(&self, value: &Value) -> Result<(), String> {
        let mut line =
            serde_json::to_string(value).map_err(|e| format!("Failed encoding JSON-RPC: {e}"))?;
        line.push('\n');
        let mut guard = self
            .stdin
            .lock()
            .map_err(|_| "ACP stdin lock poisoned".to_string())?;
        guard
            .write_all(line.as_bytes())
            .map_err(|e| format!("Failed writing to ACP stdin: {e}"))?;
        guard
            .flush()
            .map_err(|e| format!("Failed flushing ACP stdin: {e}"))?;
        Ok(())
    }

    /// Sends a JSON-RPC request and awaits its matching response.
    pub async fn call(
        &self,
        method: &str,
        params: Value,
        timeout: Duration,
    ) -> Result<Value, String> {
        if !self.is_alive() {
            return Err("ACP process is no longer running".to_string());
        }
        let id = self.next_id.fetch_add(1, Ordering::SeqCst);
        let (tx, rx) = oneshot::channel();
        {
            let mut map = self
                .pending_calls
                .lock()
                .map_err(|_| "ACP pending_calls lock poisoned".to_string())?;
            map.insert(id, tx);
        }
        if let Err(err) = self.write_json(&json!({
            "jsonrpc": "2.0",
            "id": id,
            "method": method,
            "params": params,
        })) {
            if let Ok(mut map) = self.pending_calls.lock() {
                map.remove(&id);
            }
            return Err(err);
        }

        match tokio::time::timeout(timeout, rx).await {
            Ok(Ok(res)) => res,
            Ok(Err(_)) => Err(format!("ACP connection closed while awaiting {method}")),
            Err(_) => {
                if let Ok(mut map) = self.pending_calls.lock() {
                    map.remove(&id);
                }
                Err(format!("Timed out waiting for ACP method `{method}`"))
            }
        }
    }

    /// Sends a JSON-RPC notification (no response expected).
    pub fn notify(&self, method: &str, params: Value) -> Result<(), String> {
        self.write_json(&json!({
            "jsonrpc": "2.0",
            "method": method,
            "params": params,
        }))
    }

    /// Replies to a server-initiated `session/request_permission` JSON-RPC request.
    pub fn respond_permission(
        &self,
        rpc_id: Value,
        decision: AcpPermissionDecision,
    ) -> Result<(), String> {
        let outcome = match decision {
            AcpPermissionDecision::Selected(option_id) => json!({
                "outcome": "selected",
                "optionId": option_id,
            }),
            AcpPermissionDecision::Cancelled => json!({
                "outcome": "cancelled",
            }),
        };
        self.write_json(&json!({
            "jsonrpc": "2.0",
            "id": rpc_id,
            "result": {
                "outcome": outcome,
            }
        }))
    }

    /// Cancels an active turn on the given ACP session.
    pub fn cancel_turn(&self, session_id: &str) -> Result<(), String> {
        self.notify("session/cancel", json!({ "sessionId": session_id }))
    }

    /// Updates a live session config option (`model`, `thought_level`, `mode`, etc.).
    pub async fn set_config_option(
        &self,
        session_id: &str,
        config_id: &str,
        value: &str,
    ) -> Result<Value, String> {
        self.call(
            "session/set_config_option",
            json!({
                "sessionId": session_id,
                "configId": config_id,
                "value": value,
            }),
            Duration::from_secs(15),
        )
        .await
    }

    /// Sends a user prompt turn (text + optional native image blocks) and waits until the turn finishes.
    pub async fn send_prompt(
        &self,
        session_id: &str,
        prompt_blocks: Vec<Value>,
    ) -> Result<Value, String> {
        self.call(
            "session/prompt",
            json!({
                "sessionId": session_id,
                "prompt": prompt_blocks,
            }),
            Duration::from_secs(3600),
        )
        .await
    }

    /// Lists saved CLI conversations from the ACP server via `session/list`.
    pub async fn list_sessions(&self, cwd: Option<&str>) -> Result<Vec<AcpListedSession>, String> {
        let params = match cwd.map(str::trim).filter(|s| !s.is_empty()) {
            Some(c) => json!({ "cwd": c }),
            None => json!({}),
        };
        let res = self
            .call("session/list", params, Duration::from_secs(15))
            .await?;
        let arr = res
            .get("sessions")
            .and_then(|v| v.as_array())
            .cloned()
            .unwrap_or_default();
        let mut out = Vec::with_capacity(arr.len());
        for item in arr {
            let Some(session_id) = item
                .get("sessionId")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            else {
                continue;
            };
            let raw_cwd = item
                .get("cwd")
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            let title = item
                .get("title")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or("Untitled chat")
                .to_string();
            let updated_at = item
                .get("updatedAt")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            out.push(AcpListedSession {
                session_id: session_id.to_string(),
                cwd: normalize_acp_cwd(raw_cwd),
                title,
                updated_at,
            });
        }
        Ok(out)
    }

    /// Branches an existing CLI conversation into a new independent ACP session via `session/fork`.
    pub async fn fork_session(&self, session_id: &str, cwd: &str) -> Result<AcpForkedSession, String> {
        let res = self
            .call(
                "session/fork",
                json!({
                    "sessionId": session_id,
                    "cwd": cwd,
                    "mcpServers": [],
                }),
                Duration::from_secs(20),
            )
            .await?;
        parse_fork_session_response(&res)
    }

    /// Closes an ACP session cleanly (best-effort).
    pub async fn close_session(&self, session_id: &str) {
        let _ = self
            .call(
                "session/close",
                json!({ "sessionId": session_id }),
                Duration::from_secs(3),
            )
            .await;
    }

    /// Performs `initialize` -> `authenticate` -> `session/resume` (or `session/new`).
    pub async fn bootstrap_session(
        &self,
        cfg: &AcpLaunchConfig,
    ) -> Result<AcpSessionMetadata, String> {
        let init_res = self
            .call(
                "initialize",
                json!({
                    "protocolVersion": 1,
                    "clientCapabilities": {
                        "fs": { "readTextFile": false, "writeTextFile": false },
                        "terminal": false
                    },
                    "clientInfo": {
                        "name": "NOVA",
                        "version": env!("CARGO_PKG_VERSION")
                    }
                }),
                Duration::from_secs(20),
            )
            .await?;

        let supports_images = init_res
            .pointer("/agentCapabilities/promptCapabilities/image")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);

        let mut account_tier: Option<String> = None;
        if let Some(method_id) = cfg.auth_method_id.as_deref() {
            // Cached OAuth authenticates in ~2ms; non-fatal if another auth method (API key / ADC) is active.
            if let Ok(auth_res) = self
                .call(
                    "authenticate",
                    json!({ "methodId": method_id }),
                    Duration::from_secs(20),
                )
                .await
            {
                account_tier = auth_res
                    .pointer("/_meta/antigravity/tier/name")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
            }
        }

        let cwd_str = cfg.workspace_dir.to_string_lossy().to_string();
        let mut sess_res: Option<Value> = None;

        if let Some(resume_id) = cfg.resume_session_id.as_deref().map(str::trim).filter(|s| {
            !s.is_empty()
                && !s.starts_with("pending-")
                && !s.starts_with("session-")
                && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        }) {
            if let Ok(resumed) = self
                .call(
                    "session/resume",
                    json!({
                        "sessionId": resume_id,
                        "cwd": cwd_str,
                        "mcpServers": []
                    }),
                    Duration::from_secs(20),
                )
                .await
            {
                sess_res = Some(resumed);
            }
        }

        let sess = match sess_res {
            Some(v) => v,
            None => {
                // Retry once after 300ms if the CLI backend is finishing its initial DB warm-up.
                match self
                    .call(
                        "session/new",
                        json!({ "cwd": cwd_str, "mcpServers": [] }),
                        Duration::from_secs(25),
                    )
                    .await
                {
                    Ok(v) => v,
                    Err(_) => {
                        tokio::time::sleep(Duration::from_millis(300)).await;
                        self.call(
                            "session/new",
                            json!({ "cwd": cwd_str, "mcpServers": [] }),
                            Duration::from_secs(25),
                        )
                        .await?
                    }
                }
            }
        };

        let session_id = sess
            .get("sessionId")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| "ACP session response did not include sessionId".to_string())?
            .to_string();

        let available_models = sess
            .pointer("/models/availableModels")
            .cloned()
            .unwrap_or(Value::Null);
        let config_options = sess.get("configOptions").cloned().unwrap_or(Value::Null);
        let current_mode_id = sess
            .pointer("/modes/currentModeId")
            .and_then(|v| v.as_str())
            .map(str::to_string)
            .or_else(|| extract_config_current_value(&config_options, "mode"));
        let current_model_id = sess
            .pointer("/models/currentModelId")
            .and_then(|v| v.as_str())
            .map(str::to_string)
            .or_else(|| extract_config_current_value(&config_options, "model"));
        let sess_tier = sess
            .pointer("/_meta/antigravity/tier/name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);

        Ok(AcpSessionMetadata {
            session_id,
            available_models,
            config_options,
            current_mode_id,
            current_model_id,
            supports_images,
            account_tier: sess_tier.or(account_tier),
        })
    }
}

/// Extracts the `currentValue` of a config option by `id` or `category`.
pub fn extract_config_current_value(config_options: &Value, id_or_cat: &str) -> Option<String> {
    let arr = config_options.as_array()?;
    for item in arr {
        let matches = item.get("id").and_then(|v| v.as_str()) == Some(id_or_cat)
            || item.get("category").and_then(|v| v.as_str()) == Some(id_or_cat);
        if matches {
            if let Some(val) = item.get("currentValue").and_then(|v| v.as_str()) {
                if !val.trim().is_empty() {
                    return Some(val.trim().to_string());
                }
            }
        }
    }
    None
}

/// Extracts valid option `value` strings for a given config option (`model`, `thought_level`, `mode`).
pub fn extract_config_allowed_values(config_options: &Value, id_or_cat: &str) -> Vec<String> {
    let Some(arr) = config_options.as_array() else {
        return Vec::new();
    };
    for item in arr {
        let matches = item.get("id").and_then(|v| v.as_str()) == Some(id_or_cat)
            || item.get("category").and_then(|v| v.as_str()) == Some(id_or_cat);
        if matches {
            if let Some(opts) = item.get("options").and_then(|v| v.as_array()) {
                return opts
                    .iter()
                    .filter_map(|o| o.get("value").and_then(|v| v.as_str()).map(str::to_string))
                    .collect();
            }
        }
    }
    Vec::new()
}

/// Picks the best matching ACP permission `optionId` for NOVA's decision (`allow` / `deny`).
pub fn pick_permission_option_id(
    options: &[AcpPermissionOption],
    decision: &str,
    prefer_always: bool,
) -> Option<String> {
    let find_kind = |k: &str| {
        options
            .iter()
            .find(|o| o.kind.eq_ignore_ascii_case(k))
            .map(|o| o.option_id.clone())
    };
    let find_id = |id: &str| {
        options
            .iter()
            .find(|o| o.option_id.eq_ignore_ascii_case(id))
            .map(|o| o.option_id.clone())
    };

    if decision == "deny" {
        return find_kind("reject_once")
            .or_else(|| find_kind("reject_always"))
            .or_else(|| find_id("deny"))
            .or_else(|| find_id("reject"))
            .or_else(|| options.last().map(|o| o.option_id.clone()));
    }

    if prefer_always {
        if let Some(always) = find_kind("allow_always") {
            return Some(always);
        }
    }
    find_kind("allow_once")
        .or_else(|| find_kind("allow_always"))
        .or_else(|| find_id("allow"))
        .or_else(|| options.first().map(|o| o.option_id.clone()))
}

fn extract_tool_command_line(args: &Value, title: Option<&str>, kind: Option<&str>) -> Option<String> {
    for key in ["CommandLine", "command_line", "command", "cmd"] {
        if let Some(s) = args
            .get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Some(s.to_string());
        }
    }
    if kind == Some("execute") {
        if let Some(t) = title.map(str::trim).filter(|s| !s.is_empty()) {
            return Some(t.to_string());
        }
    }
    None
}

fn extract_tool_target_file(args: &Value) -> Option<String> {
    for key in [
        "Path",
        "path",
        "TargetFile",
        "target_file",
        "AbsolutePath",
        "file_path",
        "filePath",
    ] {
        if let Some(s) = args
            .get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Some(s.to_string());
        }
    }
    None
}

fn parse_permission_request(rpc_id: Value, params: &Value) -> Option<AcpPermissionRequest> {
    let session_id = params
        .get("sessionId")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    let tc = params.get("toolCall").unwrap_or(&Value::Null);
    let tool_call_id = tc
        .get("toolCallId")
        .and_then(|v| v.as_str())
        .map(str::to_string);
    let title = tc.get("title").and_then(|v| v.as_str()).map(str::to_string);
    let kind = tc.get("kind").and_then(|v| v.as_str()).map(str::to_string);
    let tool_name = tc
        .get("name")
        .and_then(|v| v.as_str())
        .or_else(|| title.as_deref())
        .or_else(|| kind.as_deref())
        .unwrap_or("tool")
        .to_string();
    let args = tc
        .get("args")
        .filter(|v| !v.is_null())
        .or_else(|| tc.get("rawInput").filter(|v| !v.is_null()))
        .cloned()
        .unwrap_or_else(|| json!({}));
    let command_line = extract_tool_command_line(&args, title.as_deref(), kind.as_deref());
    let target_file = extract_tool_target_file(&args);

    let options: Vec<AcpPermissionOption> = params
        .get("options")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|item| {
                    let option_id = item.get("optionId").and_then(|v| v.as_str())?.to_string();
                    let name = item
                        .get("name")
                        .and_then(|v| v.as_str())
                        .unwrap_or(&option_id)
                        .to_string();
                    let kind = item
                        .get("kind")
                        .and_then(|v| v.as_str())
                        .unwrap_or("allow_once")
                        .to_string();
                    Some(AcpPermissionOption {
                        option_id,
                        name,
                        kind,
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    Some(AcpPermissionRequest {
        rpc_id,
        session_id,
        tool_call_id,
        tool_name,
        title,
        kind,
        args,
        command_line,
        target_file,
        options,
    })
}

fn parse_tool_content(update: &Value) -> (Option<String>, Vec<AcpDiffEntry>) {
    let mut text_parts: Vec<String> = Vec::new();
    let mut diffs: Vec<AcpDiffEntry> = Vec::new();

    if let Some(arr) = update.get("content").and_then(|v| v.as_array()) {
        for item in arr {
            let item_type = item.get("type").and_then(|v| v.as_str()).unwrap_or_default();
            if item_type == "diff" {
                if let (Some(path), Some(new_text)) = (
                    item.get("path").and_then(|v| v.as_str()),
                    item.get("newText").and_then(|v| v.as_str()),
                ) {
                    let old_text = item
                        .get("oldText")
                        .and_then(|v| v.as_str())
                        .map(str::to_string);
                    diffs.push(AcpDiffEntry {
                        path: path.to_string(),
                        old_text,
                        new_text: new_text.to_string(),
                    });
                }
            } else if let Some(txt) = item
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| item.get("text").and_then(|v| v.as_str()))
            {
                if !txt.trim().is_empty() {
                    text_parts.push(txt.to_string());
                }
            }
        }
    }

    if text_parts.is_empty() {
        if let Some(out) = update
            .pointer("/rawOutput/output")
            .and_then(|v| v.as_str())
            .or_else(|| update.pointer("/rawOutput/error").and_then(|v| v.as_str()))
            .or_else(|| update.get("rawOutput").and_then(|v| v.as_str()))
        {
            if !out.trim().is_empty() {
                text_parts.push(out.to_string());
            }
        }
    }

    let output = if text_parts.is_empty() {
        None
    } else {
        Some(text_parts.join("\n"))
    };
    (output, diffs)
}

pub fn parse_session_update(params: &Value) -> Option<AcpNotification> {
    let upd = params.get("update")?;
    let kind = upd.get("sessionUpdate").and_then(|v| v.as_str())?;

    match kind {
        "agent_message_chunk" => {
            let text = upd
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| upd.get("text").and_then(|v| v.as_str()))?;
            if text.is_empty() {
                return None;
            }
            Some(AcpNotification::AgentMessageChunk {
                text: text.to_string(),
            })
        }
        "agent_thought_chunk" => {
            let text = upd
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| upd.get("text").and_then(|v| v.as_str()))?;
            if text.is_empty() {
                return None;
            }
            Some(AcpNotification::AgentThoughtChunk {
                text: text.to_string(),
            })
        }
        "session_info_update" => {
            let title = upd
                .get("title")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            Some(AcpNotification::SessionInfoUpdate { title })
        }
        "plan" => {
            let entries = upd
                .get("entries")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|e| {
                            let content = e
                                .get("content")
                                .and_then(|v| v.as_str())
                                .map(str::trim)
                                .filter(|s| !s.is_empty())?
                                .to_string();
                            let status = match e
                                .get("status")
                                .and_then(|v| v.as_str())
                                .unwrap_or("pending")
                                .to_ascii_lowercase()
                                .as_str()
                            {
                                "completed" | "done" => "done",
                                "in_progress" | "running" => "in_progress",
                                "failed" | "error" => "failed",
                                "skipped" | "cancelled" => "skipped",
                                _ => "pending",
                            }
                            .to_string();
                            Some((content, status))
                        })
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            Some(AcpNotification::PlanUpdate { entries })
        }
        "tool_call" | "tool_call_update" => {
            let call_id = upd
                .get("toolCallId")
                .and_then(|v| v.as_str())
                .map(str::to_string);
            let title = upd.get("title").and_then(|v| v.as_str()).map(str::to_string);
            let tool_kind = upd.get("kind").and_then(|v| v.as_str()).map(str::to_string);
            let tool_name = upd
                .get("name")
                .and_then(|v| v.as_str())
                .or_else(|| title.as_deref())
                .or_else(|| tool_kind.as_deref())
                .unwrap_or("tool")
                .to_string();
            let status = upd
                .get("status")
                .and_then(|v| v.as_str())
                .unwrap_or(if kind == "tool_call" {
                    "in_progress"
                } else {
                    "completed"
                })
                .to_string();
            let args = upd
                .get("args")
                .filter(|v| !v.is_null())
                .or_else(|| upd.get("rawInput").filter(|v| !v.is_null()))
                .cloned()
                .unwrap_or_else(|| json!({}));
            let command_line =
                extract_tool_command_line(&args, title.as_deref(), tool_kind.as_deref());
            let target_file = extract_tool_target_file(&args);
            let (output, diffs) = parse_tool_content(upd);

            Some(AcpNotification::ToolCall {
                call_id,
                tool_name,
                title,
                kind: tool_kind,
                status,
                args,
                command_line,
                target_file,
                output,
                diffs,
            })
        }
        "config_option_update" => {
            let config_options = upd.get("configOptions").cloned().unwrap_or(Value::Null);
            Some(AcpNotification::ConfigOptionsUpdated { config_options })
        }
        "current_mode_update" => {
            let mode_id = upd
                .get("currentModeId")
                .or_else(|| upd.get("modeId"))
                .and_then(|v| v.as_str())?
                .to_string();
            Some(AcpNotification::CurrentModeUpdated { mode_id })
        }
        "usage_update" => {
            let used = upd.get("used").and_then(|v| v.as_u64()).unwrap_or(0);
            let size = upd.get("size").and_then(|v| v.as_u64()).unwrap_or(0);
            Some(AcpNotification::UsageUpdate { used, size })
        }
        "available_commands_update" => {
            let commands = upd
                .get("availableCommands")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|item| {
                            let name = item
                                .get("name")
                                .and_then(|v| v.as_str())
                                .map(str::trim)
                                .filter(|s| !s.is_empty())?
                                .to_string();
                            let desc = item
                                .get("description")
                                .and_then(|v| v.as_str())
                                .unwrap_or_default()
                                .trim()
                                .to_string();
                            Some((name, desc))
                        })
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            Some(AcpNotification::AvailableCommandsUpdated { commands })
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_real_agy_acp_permission_request_with_string_rpc_id() {
        let params = json!({
            "sessionId": "b46f4781-88ba-4a07-80b1-1ba2dcf655ae",
            "toolCall": {
                "sessionUpdate": "tool_call",
                "toolCallId": "call_123",
                "name": "run_command",
                "args": { "CommandLine": "Write-Output ACP_TEST_OK" },
                "status": "pending",
                "kind": "execute",
                "title": "Write-Output ACP_TEST_OK"
            },
            "options": [
                { "optionId": "allow", "name": "Allow", "kind": "allow_once" },
                { "optionId": "deny", "name": "Deny", "kind": "reject_once" }
            ]
        });
        let req = parse_permission_request(json!("1"), &params).unwrap();
        assert_eq!(req.rpc_id, json!("1"));
        assert_eq!(req.tool_name, "run_command");
        assert_eq!(req.command_line.as_deref(), Some("Write-Output ACP_TEST_OK"));
        assert_eq!(
            pick_permission_option_id(&req.options, "allow", false).as_deref(),
            Some("allow")
        );
        assert_eq!(
            pick_permission_option_id(&req.options, "deny", false).as_deref(),
            Some("deny")
        );
    }

    #[test]
    fn parses_real_agy_acp_session_updates() {
        let msg = parse_session_update(&json!({
            "update": {
                "sessionUpdate": "agent_message_chunk",
                "content": { "type": "text", "text": "DONE" }
            }
        }));
        assert!(matches!(msg, Some(AcpNotification::AgentMessageChunk { text }) if text == "DONE"));

        let tc = parse_session_update(&json!({
            "update": {
                "sessionUpdate": "tool_call_update",
                "toolCallId": "call_1",
                "name": "run_command",
                "args": { "CommandLine": "cargo test" },
                "status": "completed",
                "kind": "execute",
                "rawOutput": { "output": "ok", "exit_code": 0 }
            }
        }));
        match tc {
            Some(AcpNotification::ToolCall {
                tool_name,
                status,
                command_line,
                output,
                ..
            }) => {
                assert_eq!(tool_name, "run_command");
                assert_eq!(status, "completed");
                assert_eq!(command_line.as_deref(), Some("cargo test"));
                assert_eq!(output.as_deref(), Some("ok"));
            }
            other => panic!("unexpected notification: {other:?}"),
        }

        let cmds = parse_session_update(&json!({
            "update": {
                "sessionUpdate": "available_commands_update",
                "availableCommands": [
                    { "name": "compact", "description": "Compact history" },
                    { "name": "plan", "description": "Plan first" }
                ]
            }
        }));
        match cmds {
            Some(AcpNotification::AvailableCommandsUpdated { commands }) => {
                assert_eq!(commands.len(), 2);
                assert_eq!(commands[0].0, "compact");
            }
            other => panic!("unexpected commands notif: {other:?}"),
        }

        let norm = normalize_acp_cwd("/C:/Users/ongch/Desktop/NOVA");
        assert!(norm.eq_ignore_ascii_case(r"C:\Users\ongch\Desktop\NOVA") || norm == "C:/Users/ongch/Desktop/NOVA");
    }

    #[test]
    fn extracts_config_options_and_picks_permission_options_accurately() {
        let cfg = json!([
            {
                "id": "model",
                "category": "model",
                "currentValue": "gemini-4-neon",
                "options": [
                    { "value": "gemini-4-neon", "name": "Gemini 4 Neon" },
                    { "value": "gemini-4-carbon", "name": "Gemini 4 Carbon" }
                ]
            },
            {
                "id": "thought_level",
                "category": "thought_level",
                "currentValue": "high",
                "options": [
                    { "value": "low" },
                    { "value": "high" }
                ]
            }
        ]);
        assert_eq!(extract_config_current_value(&cfg, "model").as_deref(), Some("gemini-4-neon"));
        assert_eq!(
            extract_config_current_value(&cfg, "thought_level").as_deref(),
            Some("high")
        );
        assert_eq!(
            extract_config_allowed_values(&cfg, "model"),
            vec!["gemini-4-neon", "gemini-4-carbon"]
        );

        let opts = vec![
            AcpPermissionOption { option_id: "once".into(), name: "Allow once".into(), kind: "allow_once".into() },
            AcpPermissionOption { option_id: "always".into(), name: "Allow always".into(), kind: "allow_always".into() },
            AcpPermissionOption { option_id: "nope".into(), name: "Deny".into(), kind: "reject_once".into() },
        ];
        assert_eq!(pick_permission_option_id(&opts, "allow", false).as_deref(), Some("once"));
        assert_eq!(pick_permission_option_id(&opts, "allow", true).as_deref(), Some("always"));
        assert_eq!(pick_permission_option_id(&opts, "deny", false).as_deref(), Some("nope"));

        let fallback_opts = vec![
            AcpPermissionOption { option_id: "custom_allow".into(), name: "Yes".into(), kind: "other".into() },
            AcpPermissionOption { option_id: "reject".into(), name: "No".into(), kind: "other".into() },
        ];
        assert_eq!(
            pick_permission_option_id(&fallback_opts, "deny", false).as_deref(),
            Some("reject")
        );
    }

    #[test]
    fn parses_all_acp_session_update_variants_and_diffs() {
        let thought = parse_session_update(&json!({
            "update": { "sessionUpdate": "agent_thought_chunk", "content": { "text": "Thinking..." } }
        }));
        assert!(matches!(thought, Some(AcpNotification::AgentThoughtChunk { text }) if text == "Thinking..."));

        let info = parse_session_update(&json!({
            "update": { "sessionUpdate": "session_info_update", "title": "Fix login" }
        }));
        assert!(matches!(info, Some(AcpNotification::SessionInfoUpdate { title: Some(t) }) if t == "Fix login"));

        let plan = parse_session_update(&json!({
            "update": {
                "sessionUpdate": "plan",
                "entries": [
                    { "content": "A", "status": "completed" },
                    { "content": "B", "status": "in_progress" },
                    { "content": "C", "status": "failed" },
                    { "content": "D", "status": "skipped" },
                    { "content": "E", "status": "pending" }
                ]
            }
        }));
        match plan {
            Some(AcpNotification::PlanUpdate { entries }) => {
                assert_eq!(entries.len(), 5);
                assert_eq!(entries[0].1, "done");
                assert_eq!(entries[1].1, "in_progress");
                assert_eq!(entries[2].1, "failed");
                assert_eq!(entries[3].1, "skipped");
                assert_eq!(entries[4].1, "pending");
            }
            other => panic!("unexpected plan: {other:?}"),
        }

        let diff_call = parse_session_update(&json!({
            "update": {
                "sessionUpdate": "tool_call",
                "toolCallId": "c9",
                "name": "edit_file",
                "args": { "TargetFile": "src/main.rs" },
                "content": [
                    { "type": "diff", "path": "src/main.rs", "oldText": "a", "newText": "b" },
                    { "type": "content", "content": { "text": "Patched" } }
                ]
            }
        }));
        match diff_call {
            Some(AcpNotification::ToolCall { target_file, output, diffs, .. }) => {
                assert_eq!(target_file.as_deref(), Some("src/main.rs"));
                assert_eq!(output.as_deref(), Some("Patched"));
                assert_eq!(diffs.len(), 1);
                assert_eq!(diffs[0].new_text, "b");
            }
            other => panic!("unexpected diff tool_call: {other:?}"),
        }

        let mode = parse_session_update(&json!({
            "update": { "sessionUpdate": "current_mode_update", "currentModeId": "accept-edits" }
        }));
        assert!(matches!(mode, Some(AcpNotification::CurrentModeUpdated { mode_id }) if mode_id == "accept-edits"));

        let usage = parse_session_update(&json!({
            "update": { "sessionUpdate": "usage_update", "used": 1200, "size": 200000 }
        }));
        assert!(matches!(usage, Some(AcpNotification::UsageUpdate { used: 1200, size: 200000 })));

        assert_eq!(
            extract_tool_command_line(&json!({}), Some("git status"), Some("execute")).as_deref(),
            Some("git status")
        );
        assert_eq!(
            extract_tool_target_file(&json!({ "filePath": "src/lib.rs" })).as_deref(),
            Some("src/lib.rs")
        );
    }

    #[test]
    fn parses_fork_session_response_with_direct_and_config_option_fallbacks() {
        let direct = parse_fork_session_response(&json!({
            "sessionId": "fork-123",
            "modes": { "currentModeId": "auto" },
            "models": { "currentModelId": "gemini-4-neon" },
            "configOptions": []
        }))
        .unwrap();
        assert_eq!(direct.session_id, "fork-123");
        assert_eq!(direct.current_mode_id.as_deref(), Some("auto"));
        assert_eq!(direct.current_model_id.as_deref(), Some("gemini-4-neon"));

        let fallback = parse_fork_session_response(&json!({
            "sessionId": "fork-456",
            "configOptions": [
                { "id": "mode", "currentValue": "accept-edits" },
                { "id": "model", "currentValue": "gemini-4-carbon" }
            ]
        }))
        .unwrap();
        assert_eq!(fallback.session_id, "fork-456");
        assert_eq!(fallback.current_mode_id.as_deref(), Some("accept-edits"));
        assert_eq!(fallback.current_model_id.as_deref(), Some("gemini-4-carbon"));

        assert!(parse_fork_session_response(&json!({ "sessionId": "  " })).is_err());
        assert!(parse_fork_session_response(&json!({})).is_err());
    }
}
