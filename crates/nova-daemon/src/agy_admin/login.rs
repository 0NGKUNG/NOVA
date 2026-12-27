use super::*;

pub(super) struct PendingAgyLogin {
    pub(super) child: tokio::process::Child,
    pub(super) stdin: tokio::process::ChildStdin,
    pub(super) out_rx: mpsc::UnboundedReceiver<String>,
    pub(super) auth_url: String,
}

pub(super) fn pending_login_store() -> &'static AsyncMutex<Option<PendingAgyLogin>> {
    static STORE: OnceLock<AsyncMutex<Option<PendingAgyLogin>>> = OnceLock::new();
    STORE.get_or_init(|| AsyncMutex::new(None))
}

pub(super) fn extract_google_auth_url(text: &str) -> Option<String> {
    let idx = text
        .find("https://accounts.google.com/")
        .or_else(|| text.find("https://"))?;
    let rest = &text[idx..];
    // Wait until a whitespace/newline terminates the URL so we never return a half-streamed chunk
    let end = rest.find(|c: char| c.is_whitespace())?;
    let candidate = rest[..end].trim_end_matches(['.', ',', ')', ']']);
    if candidate.starts_with("https://") && candidate.len() > 24 {
        Some(candidate.to_string())
    } else {
        None
    }
}

pub(super) fn sanitize_login_error(raw: &str) -> String {
    let after_prompt = raw
        .rsplit_once("press Enter:")
        .map(|(_, tail)| tail)
        .unwrap_or(raw);
    let cleaned_lines: Vec<&str> = after_prompt
        .lines()
        .map(str::trim)
        .filter(|l| {
            !l.is_empty()
                && !l.contains("https://accounts.google.com/")
                && !l.starts_with("Open this link")
                && !l.starts_with("Then paste")
        })
        .collect();
    if let Some(last) = cleaned_lines.last() {
        let s = last.trim_start_matches("error:").trim();
        if !s.is_empty() {
            return s.to_string();
        }
    }
    "Google sign-in did not complete. Please verify the authorization code or callback URL and try again.".to_string()
}

pub(super) fn extract_email_from_login_output(raw: &str) -> Option<String> {
    for token in raw.split(|c: char| {
        c.is_whitespace()
            || matches!(
                c,
                '"' | '\'' | '<' | '>' | '(' | ')' | '[' | ']' | ',' | ';'
            )
    }) {
        let candidate = token.trim_matches(|c: char| matches!(c, '.' | ':' | '!'));
        if candidate.len() < 5 || candidate.len() > 120 || candidate.contains("://") {
            continue;
        }
        let Some((local, domain)) = candidate.split_once('@') else {
            continue;
        };
        if local.is_empty()
            || domain.len() < 3
            || domain.contains('@')
            || !domain.contains('.')
            || domain.starts_with('.')
            || domain.ends_with('.')
        {
            continue;
        }
        let valid_local = local
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-' | b'+'));
        let valid_domain = domain
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-'));
        if valid_local && valid_domain {
            return Some(candidate.to_string());
        }
    }
    None
}

pub enum AgyLoginStartOutcome {
    AwaitingCode {
        auth_url: String,
    },
    Completed {
        message: String,
        detected_email: Option<String>,
    },
}

pub struct AgyLoginCompleteOutcome {
    pub message: String,
    pub detected_email: Option<String>,
}

/// Starts the official `agy.exe acp --login` interactive OAuth flow without blocking stdin,
/// opens the Google Sign-In URL in the default browser, and keeps the child waiting for the
/// authorization code or callback URL from the user.
pub async fn start_agy_acp_login() -> Result<AgyLoginStartOutcome, String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    // Clean up any previous abandoned login process first
    cancel_agy_acp_login().await;

    let mut cmd = silent_tokio_command(cli);
    cmd.args(["acp", "--login"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed starting `agy acp --login`: {e}"))?;
    let stdin = child
        .stdin
        .take()
        .ok_or_else(|| "Failed capturing stdin for `agy acp --login`".to_string())?;
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();

    let (tx, mut rx) = mpsc::unbounded_channel::<String>();
    if let Some(mut out) = stdout {
        let tx_out = tx.clone();
        tokio::spawn(async move {
            let mut buf = [0u8; 2048];
            while let Ok(n) = out.read(&mut buf).await {
                if n == 0 {
                    break;
                }
                let _ = tx_out.send(String::from_utf8_lossy(&buf[..n]).to_string());
            }
        });
    }
    if let Some(mut err) = stderr {
        let tx_err = tx.clone();
        tokio::spawn(async move {
            let mut buf = [0u8; 2048];
            while let Ok(n) = err.read(&mut buf).await {
                if n == 0 {
                    break;
                }
                let _ = tx_err.send(String::from_utf8_lossy(&buf[..n]).to_string());
            }
        });
    }
    drop(tx);

    let mut collected = String::new();
    let deadline = tokio::time::Instant::now() + Duration::from_secs(12);
    let mut found_url: Option<String> = None;

    while tokio::time::Instant::now() < deadline {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        match tokio::time::timeout(remaining, rx.recv()).await {
            Ok(Some(chunk)) => {
                collected.push_str(&chunk);
                if let Some(url) = extract_google_auth_url(&collected) {
                    found_url = Some(url);
                    break;
                }
            }
            Ok(None) => {
                // Process closed both streams early
                break;
            }
            Err(_) => break,
        }
    }

    if let Some(url) = found_url {
        let _ = open_url_or_path(&url);
        let mut guard = pending_login_store().lock().await;
        *guard = Some(PendingAgyLogin {
            child,
            stdin,
            out_rx: rx,
            auth_url: url.clone(),
        });
        return Ok(AgyLoginStartOutcome::AwaitingCode { auth_url: url });
    }

    // Either finished immediately without needing a code, or errored early
    match tokio::time::timeout(Duration::from_secs(3), child.wait()).await {
        Ok(Ok(status)) if status.success() => {
            clear_cached_account_tier();
            let _ = probe_agy_account_tier().await;
            let detected_email = extract_email_from_login_output(&collected);
            Ok(AgyLoginStartOutcome::Completed {
                message: "Signed in with Google via Antigravity CLI.".to_string(),
                detected_email,
            })
        }
        _ => {
            let _ = child.kill().await;
            Err(sanitize_login_error(&collected))
        }
    }
}

/// Submits the user's pasted authorization code or landing callback URL to the waiting
/// `agy.exe acp --login` process and verifies completion.
pub async fn complete_agy_acp_login(code_or_url: &str) -> Result<AgyLoginCompleteOutcome, String> {
    let clean_code = code_or_url.trim();
    if clean_code.is_empty() {
        return Err("Paste the authorization code or landing page URL from your browser.".into());
    }

    let pending = {
        let mut guard = pending_login_store().lock().await;
        guard.take()
    };
    let Some(mut login) = pending else {
        return Err("No active sign-in session. Click \"Switch account\" to start again.".into());
    };

    let _ = &login.auth_url;
    let payload = format!("{clean_code}\n");
    if let Err(e) = login.stdin.write_all(payload.as_bytes()).await {
        let _ = login.child.kill().await;
        return Err(format!("Could not deliver code to Antigravity CLI: {e}"));
    }
    let _ = login.stdin.flush().await;
    drop(login.stdin);

    let mut tail_output = String::new();
    let wait_res = tokio::time::timeout(Duration::from_secs(35), async {
        let status = login.child.wait().await;
        while let Ok(chunk) = login.out_rx.try_recv() {
            tail_output.push_str(&chunk);
        }
        // Drain any remaining buffered stream briefly
        while let Ok(Some(chunk)) =
            tokio::time::timeout(Duration::from_millis(120), login.out_rx.recv()).await
        {
            tail_output.push_str(&chunk);
        }
        status
    })
    .await;

    match wait_res {
        Ok(Ok(status)) if status.success() => {
            clear_cached_account_tier();
            let detected_email = extract_email_from_login_output(&tail_output);
            Ok(AgyLoginCompleteOutcome {
                message: "Signed in with Google via Antigravity CLI.".to_string(),
                detected_email,
            })
        }
        Ok(Ok(_)) => Err(sanitize_login_error(&tail_output)),
        Ok(Err(e)) => Err(format!("Sign-in process error: {e}")),
        Err(_) => {
            let _ = login.child.kill().await;
            Err("Timed out waiting for Google sign-in confirmation.".into())
        }
    }
}

/// Cancels any active waiting `agy.exe acp --login` process cleanly.
pub async fn cancel_agy_acp_login() -> bool {
    let pending = {
        let mut guard = pending_login_store().lock().await;
        guard.take()
    };
    if let Some(mut login) = pending {
        drop(login.stdin);
        let _ = login.child.kill().await;
        return true;
    }
    false
}
