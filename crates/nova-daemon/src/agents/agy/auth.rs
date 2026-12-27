use super::*;

/// Returns `true` if the named Generic credential exists in Windows Credential Manager
/// without inspecting or copying its secret blob.
#[cfg(windows)]
pub fn has_generic_credential_target(target_name: &str) -> bool {
    use std::ffi::c_void;
    use windows::core::PCWSTR;
    use windows::Win32::Security::Credentials::{
        CredFree, CredReadW, CREDENTIALW, CRED_TYPE_GENERIC,
    };

    let wide: Vec<u16> = target_name
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let mut cred_ptr: *mut CREDENTIALW = std::ptr::null_mut();
    // SAFETY: `wide` is null-terminated and valid for the duration of `CredReadW`;
    // any returned pointer is freed immediately via `CredFree` without reading `CredentialBlob`.
    let ok =
        unsafe { CredReadW(PCWSTR(wide.as_ptr()), CRED_TYPE_GENERIC, 0, &mut cred_ptr) }.is_ok();
    if !cred_ptr.is_null() {
        unsafe { CredFree(cred_ptr as *const c_void) };
    }
    ok
}

#[cfg(not(windows))]
pub fn has_generic_credential_target(target_name: &str) -> bool {
    target_name == "gemini:antigravity"
}

/// Checks whether Antigravity CLI currently has non-interactive authentication
/// configured (API key / ADC env var, or the shared `gemini:antigravity` Windows credential).
/// Prevents background `agy.exe` calls from triggering an interactive browser OAuth popup
/// while the user is signed out or switching accounts in Antigravity Desktop App.
pub fn has_agy_auth_credential() -> bool {
    for var in [
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "GOOGLE_APPLICATION_CREDENTIALS",
    ] {
        if std::env::var_os(var)
            .map(|v| !v.to_string_lossy().trim().is_empty())
            .unwrap_or(false)
        {
            return true;
        }
    }
    has_generic_credential_target("gemini:antigravity")
}

pub(super) static AGY_AUTH_PAUSED: AtomicBool = AtomicBool::new(false);

pub fn is_agy_auth_paused() -> bool {
    AGY_AUTH_PAUSED.load(Ordering::Acquire)
}

pub fn mark_agy_auth_required() {
    AGY_AUTH_PAUSED.store(true, Ordering::Release);
}

pub fn clear_agy_auth_required() {
    AGY_AUTH_PAUSED.store(false, Ordering::Release);
}

pub fn looks_like_agy_auth_prompt(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    lower.contains("accounts.google.com")
        || lower.contains("oauth2")
        || lower.contains("authentication required")
        || lower.contains("authorization code")
        || lower.contains("manualauthurl")
        || lower.contains("invalid_grant")
        || lower.contains("unauthenticated")
        || lower.contains("not authenticated")
        || lower.contains("login required")
        || lower.contains("please sign in")
        || lower.contains("re-authenticate")
        || lower.contains("token expired")
}

/// Prevents `agy.exe` from auto-launching Chrome (`rundll32 url.dll,FileProtocolHandler`)
/// during non-interactive probes or headless turns when a stored token is expired/revoked.
///
/// NOTE: Never set `SSH_CONNECTION`, `SSH_TTY`, or `SSH_CLIENT` here — when those env vars
/// are present, `agy.exe` assumes an SSH session and ignores Windows Credential Manager
/// (`gemini:antigravity`), causing every CLI invocation to appear signed out.
pub fn apply_no_browser_tokio_env(cmd: &mut tokio::process::Command) {
    cmd.env("NO_BROWSER", "1").env("BROWSER", "none");
}

pub fn apply_no_browser_std_env(cmd: &mut std::process::Command) {
    cmd.env("NO_BROWSER", "1").env("BROWSER", "none");
}

/// Parses `agy usage --json` stdout into normalized quota windows.
pub fn parse_agy_usage_json(raw: &[u8]) -> Result<AgentUsageSnapshot, String> {
    let response: Value = serde_json::from_slice(raw)
        .map_err(|error| format!("AGY returned unreadable usage data: {error}"))?;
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
        let group_name = group
            .get("name")
            .and_then(Value::as_str)
            .map(str::to_string);
        for bucket in group
            .get("buckets")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            let Some(remaining) = bucket.get("remaining_fraction").and_then(Value::as_f64) else {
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
}
