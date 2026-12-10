//! Shared guided OAuth sign-in runner for CLI agents (`claude auth login`, `codex login`).
//!
//! Spawns the CLI, scrapes the OAuth URL from its output, tracks status for the UI,
//! and supports cancel + a 5 minute timeout.

use super::AgentProvider;
use serde::{Deserialize, Serialize};
use std::process::Stdio;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncRead, BufReader};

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
        Self::new(false, None, "idle", None)
    }
}

impl CodexLoginStatus {
    fn new(active: bool, account_id: Option<String>, phase: &str, message: Option<String>) -> Self {
        Self {
            active,
            account_id,
            phase: phase.to_string(),
            auth_url: None,
            message,
        }
    }

    fn finished(account_id: String, phase: &str, message: String) -> Self {
        Self::new(false, Some(account_id), phase, Some(message))
    }
}

struct LoginState {
    status: CodexLoginStatus,
    cancel_tx: Option<tokio::sync::oneshot::Sender<()>>,
}

type SharedState = Arc<Mutex<LoginState>>;

/// Extracts the first URL that starts with one of `prefixes` (longest-prefix order given by caller).
pub fn extract_url_with_prefixes(text: &str, prefixes: &[&str]) -> Option<String> {
    for prefix in prefixes {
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

/// One guided sign-in session slot per CLI provider.
pub struct CliLogin {
    state: OnceLock<SharedState>,
    label: &'static str,
    provider: AgentProvider,
    extract_url: fn(&str) -> Option<String>,
    on_success: fn(),
}

impl CliLogin {
    pub const fn new(
        label: &'static str,
        provider: AgentProvider,
        extract_url: fn(&str) -> Option<String>,
        on_success: fn(),
    ) -> Self {
        Self {
            state: OnceLock::new(),
            label,
            provider,
            extract_url,
            on_success,
        }
    }

    fn shared(&self) -> &SharedState {
        self.state.get_or_init(|| {
            Arc::new(Mutex::new(LoginState {
                status: CodexLoginStatus::default(),
                cancel_tx: None,
            }))
        })
    }

    pub fn status(&self) -> CodexLoginStatus {
        self.shared()
            .lock()
            .map(|guard| guard.status.clone())
            .unwrap_or_default()
    }

    pub fn cancel(&self) -> bool {
        let mut guard = match self.shared().lock() {
            Ok(guard) => guard,
            Err(_) => return false,
        };
        let had_active = guard.cancel_tx.is_some() || guard.status.active;
        if let Some(tx) = guard.cancel_tx.take() {
            let _ = tx.send(());
        }
        if had_active {
            let account_id = guard.status.account_id.clone();
            guard.status = CodexLoginStatus::new(
                false,
                account_id,
                "cancelled",
                Some("Sign-in cancelled.".to_string()),
            );
        }
        had_active
    }

    /// Spawns `command` (already configured with args/env) and tracks its sign-in progress.
    pub async fn start(
        &'static self,
        mut command: tokio::process::Command,
        account_id: String,
    ) -> Result<CodexLoginStatus, String> {
        self.cancel();
        command
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        let label = self.label;
        let mut child = command
            .spawn()
            .map_err(|e| format!("Failed starting {label} sign-in: {e}"))?;
        let (cancel_tx, mut cancel_rx) = tokio::sync::oneshot::channel::<()>();
        let state = self.shared().clone();
        {
            let mut guard = state.lock().unwrap();
            guard.cancel_tx = Some(cancel_tx);
            guard.status = CodexLoginStatus::new(
                true,
                Some(account_id.clone()),
                "awaiting_browser",
                Some(format!("Complete {label} sign-in in the browser.")),
            );
        }

        let last_err_line = Arc::new(Mutex::new(String::new()));
        if let Some(stdout) = child.stdout.take() {
            spawn_line_reader(
                stdout,
                state.clone(),
                self.extract_url,
                last_err_line.clone(),
            );
        }
        if let Some(stderr) = child.stderr.take() {
            spawn_line_reader(
                stderr,
                state.clone(),
                self.extract_url,
                last_err_line.clone(),
            );
        }

        let on_success = self.on_success;
        let provider = self.provider;
        let state_wait = state.clone();
        tokio::spawn(async move {
            let outcome = tokio::select! {
                _ = &mut cancel_rx => {
                    let _ = child.kill().await;
                    return;
                }
                result = tokio::time::timeout(Duration::from_secs(300), child.wait()) => result,
            };
            let next_status = match outcome {
                Ok(Ok(status)) if status.success() => {
                    on_success();
                    super::clear_usage_cache(provider);
                    CodexLoginStatus::finished(
                        account_id,
                        "completed",
                        "Signed in successfully.".to_string(),
                    )
                }
                Ok(Ok(_)) => {
                    let detail = last_err_line
                        .lock()
                        .ok()
                        .map(|s| s.clone())
                        .filter(|s| !s.is_empty())
                        .unwrap_or_else(|| format!("{label} sign-in did not complete."));
                    CodexLoginStatus::finished(account_id, "failed", detail)
                }
                Ok(Err(e)) => CodexLoginStatus::finished(
                    account_id,
                    "failed",
                    format!("{label} login process failed: {e}"),
                ),
                Err(_) => {
                    let _ = child.kill().await;
                    CodexLoginStatus::finished(
                        account_id,
                        "failed",
                        format!("{label} sign-in timed out after 5 minutes."),
                    )
                }
            };
            if let Ok(mut guard) = state_wait.lock() {
                guard.cancel_tx = None;
                if guard.status.phase != "cancelled" {
                    guard.status = next_status;
                }
            }
        });

        // Brief wait so the captured OAuth URL can be returned immediately when printed promptly.
        for _ in 0..12 {
            tokio::time::sleep(Duration::from_millis(100)).await;
            let current = self.status();
            if current.auth_url.is_some() || !current.active {
                return Ok(current);
            }
        }
        Ok(self.status())
    }
}

fn spawn_line_reader<R>(
    stream: R,
    state: SharedState,
    extract_url: fn(&str) -> Option<String>,
    last_line: Arc<Mutex<String>>,
) where
    R: AsyncRead + Unpin + Send + 'static,
{
    tokio::spawn(async move {
        let mut lines = BufReader::new(stream).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            let trimmed = line.trim();
            if !trimmed.is_empty() {
                if let Ok(mut buf) = last_line.lock() {
                    *buf = trimmed.to_string();
                }
            }
            if let Some(url) = extract_url(&line) {
                if let Ok(mut guard) = state.lock() {
                    if guard.status.active && guard.status.auth_url.is_none() {
                        guard.status.auth_url = Some(url);
                    }
                }
            }
        }
    });
}
