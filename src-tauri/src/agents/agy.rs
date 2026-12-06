//! Antigravity (`agy.exe`) CLI adapter.
//!
//! Owns AGY binary discovery, live `agy models` catalog (with static fallback),
//! CLI permission preset mapping, persistent NDJSON stream spawning, stream event
//! parsing, image prompt formatting, and `/usage` inspection.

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

const EFFORT_ORDER: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];
pub const ORCHESTRATOR_MODEL_ID: &str = "gemini-pro-orchestrator";
const ORCHESTRATOR_PLANNER_ORDER: [&str; 4] = [
    "gemini-4-neon",
    "gemini-4-carbon",
    "gemini-4-argon",
    "claude-opus-5-5",
];
const ORCHESTRATOR_EXECUTOR_ORDER: [&str; 3] =
    ["gemini-4-hydrogen", "gemini-4-neon", "claude-sonnet-5-5"];

pub fn is_orchestrator_model_id(id: &str) -> bool {
    matches!(
        id.trim().to_ascii_lowercase().as_str(),
        "gemini-pro-orchestrator"
            | "gemini-pro-orchestrator-neon"
            | "gemini-pro-orchestrator-argon"
            | "orchestrator"
    )
}

fn build_orchestrator_roles(
    order: &[&str],
    base_models: &[AgentModelOption],
) -> Vec<AgentOrchestratorRoleOption> {
    let mut roles = Vec::new();
    for base_id in order {
        if let Some(m) = base_models.iter().find(|m| m.id == *base_id) {
            let preferred_default = if m.supported_efforts.iter().any(|e| e == "high") {
                Some("high".to_string())
            } else {
                m.default_effort
                    .clone()
                    .or_else(|| m.supported_efforts.first().cloned())
            };
            roles.push(AgentOrchestratorRoleOption {
                id: m.id.clone(),
                name: m.name.clone(),
                supported_efforts: m.supported_efforts.clone(),
                default_effort: preferred_default,
            });
        }
    }
    roles
}

pub fn build_orchestrator_config(
    base_models: &[AgentModelOption],
    cli_planner: Option<String>,
    cli_executor: Option<String>,
) -> AgentOrchestratorConfig {
    let planners = build_orchestrator_roles(&ORCHESTRATOR_PLANNER_ORDER, base_models);
    let executors = build_orchestrator_roles(&ORCHESTRATOR_EXECUTOR_ORDER, base_models);
    let default_planner = planners.first().map(|r| {
        if let Some(ref eff) = r.default_effort {
            format!("{}-{eff}", r.id)
        } else {
            r.id.clone()
        }
    });
    let default_executor = executors.first().map(|r| {
        if let Some(ref eff) = r.default_effort {
            format!("{}-{eff}", r.id)
        } else {
            r.id.clone()
        }
    });
    AgentOrchestratorConfig {
        planners,
        executors,
        default_planner,
        default_executor,
        cli_planner,
        cli_executor,
    }
}

/// Maps a selected Orchestrator Planner slug onto the corresponding concrete `agy` ACP/CLI wire model ID.
pub fn resolve_orchestrator_wire_model(
    planner_slug: Option<&str>,
    allowed_models: &[String],
) -> String {
    let has_allowed = |candidate: &str| -> bool {
        allowed_models.is_empty()
            || allowed_models
                .iter()
                .any(|m| m.eq_ignore_ascii_case(candidate))
    };

    if let Some(raw) = planner_slug.map(str::trim).filter(|s| !s.is_empty()) {
        let lower = raw.to_ascii_lowercase();
        if lower.starts_with("gemini-4-neon") && has_allowed("gemini-pro-orchestrator-neon") {
            return "gemini-pro-orchestrator-neon".to_string();
        }
        if lower.starts_with("gemini-4-carbon") && has_allowed("gemini-pro-orchestrator") {
            return "gemini-pro-orchestrator".to_string();
        }
        if lower.starts_with("gemini-4-argon") && has_allowed("gemini-pro-orchestrator-argon") {
            return "gemini-pro-orchestrator-argon".to_string();
        }
    }

    for fallback in [
        "gemini-pro-orchestrator-neon",
        "gemini-pro-orchestrator",
        "gemini-pro-orchestrator-argon",
    ] {
        if has_allowed(fallback) {
            return fallback.to_string();
        }
    }
    "gemini-pro-orchestrator-neon".to_string()
}

/// Returns true if an `agy` model slug already carries an explicit reasoning-effort suffix.
pub fn model_slug_has_effort_suffix(model: &str) -> bool {
    let lower = model.trim().to_ascii_lowercase();
    lower.ends_with("-low")
        || lower.ends_with("-medium")
        || lower.ends_with("-high")
        || lower.ends_with("-xhigh")
        || lower.ends_with("-max")
}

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

/// Resolves a NOVA `(model, effort)` pair into `(configId="model" value, optional configId="thought_level" value)`
/// validated against `agy.exe acp`'s live `configOptions`.
pub fn resolve_acp_model_and_effort(
    raw_model: Option<&str>,
    raw_effort: Option<&str>,
    config_options: &Value,
) -> (Option<String>, Option<String>) {
    resolve_acp_model_and_effort_with_orchestrator(raw_model, raw_effort, None, config_options)
}

/// Resolves a NOVA `(model, effort, orchestrator_planner)` into `(model_id, thought_level)`
/// validated against `agy.exe acp`'s live `configOptions`.
pub fn resolve_acp_model_and_effort_with_orchestrator(
    raw_model: Option<&str>,
    raw_effort: Option<&str>,
    planner_slug: Option<&str>,
    config_options: &Value,
) -> (Option<String>, Option<String>) {
    let clean_model = raw_model
        .map(str::trim)
        .filter(|m| !m.is_empty() && !m.eq_ignore_ascii_case("auto"));
    let clean_effort = raw_effort
        .map(str::trim)
        .filter(|e| !e.is_empty())
        .map(|e| e.to_ascii_lowercase());

    let Some(model_str) = clean_model else {
        return (None, clean_effort);
    };

    let allowed_models = super::acp::extract_config_allowed_values(config_options, "model");
    if is_orchestrator_model_id(model_str) {
        return (
            Some(resolve_orchestrator_wire_model(planner_slug, &allowed_models)),
            None,
        );
    }

    if allowed_models
        .iter()
        .any(|m| m.eq_ignore_ascii_case(model_str))
    {
        let exact = allowed_models
            .into_iter()
            .find(|m| m.eq_ignore_ascii_case(model_str))
            .unwrap_or_else(|| model_str.to_string());
        return (Some(exact), clean_effort);
    }

    // Split legacy suffixed slug (e.g. `gemini-4-neon-high` -> `gemini-4-neon` + `high`)
    let lower = model_str.to_ascii_lowercase();
    for suffix in EFFORT_ORDER {
        let needle = format!("-{suffix}");
        if lower.ends_with(&needle) && model_str.len() > needle.len() {
            let base = &model_str[..model_str.len() - needle.len()];
            return (
                Some(base.to_string()),
                clean_effort.or_else(|| Some(suffix.to_string())),
            );
        }
    }

    (Some(model_str.to_string()), clean_effort)
}

/// Returns `true` if the named Generic credential exists in Windows Credential Manager
/// without inspecting or copying its secret blob.
#[cfg(windows)]
pub fn has_generic_credential_target(target_name: &str) -> bool {
    use std::ffi::c_void;
    use windows::core::PCWSTR;
    use windows::Win32::Security::Credentials::{CredFree, CredReadW, CREDENTIALW, CRED_TYPE_GENERIC};

    let wide: Vec<u16> = target_name
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let mut cred_ptr: *mut CREDENTIALW = std::ptr::null_mut();
    // SAFETY: `wide` is null-terminated and valid for the duration of `CredReadW`;
    // any returned pointer is freed immediately via `CredFree` without reading `CredentialBlob`.
    let ok = unsafe { CredReadW(PCWSTR(wide.as_ptr()), CRED_TYPE_GENERIC, 0, &mut cred_ptr) }.is_ok();
    if !cred_ptr.is_null() {
        unsafe { CredFree(cred_ptr as *const c_void) };
    }
    ok
}

#[cfg(not(windows))]
pub fn has_generic_credential_target(_target_name: &str) -> bool {
    true
}

/// Checks whether Antigravity CLI currently has non-interactive authentication
/// configured (API key / ADC env var, or the shared `gemini:antigravity` Windows credential).
/// Prevents background `agy.exe` calls from triggering an interactive browser OAuth popup
/// while the user is signed out or switching accounts in Antigravity Desktop App.
pub fn has_agy_auth_credential() -> bool {
    for var in ["GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_APPLICATION_CREDENTIALS"] {
        if std::env::var_os(var)
            .map(|v| !v.to_string_lossy().trim().is_empty())
            .unwrap_or(false)
        {
            return true;
        }
    }
    has_generic_credential_target("gemini:antigravity")
}

static AGY_AUTH_PAUSED: AtomicBool = AtomicBool::new(false);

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

fn live_models_store() -> &'static RwLock<Option<Vec<AgentModelOption>>> {
    static LIVE_MODELS: OnceLock<RwLock<Option<Vec<AgentModelOption>>>> = OnceLock::new();
    LIVE_MODELS.get_or_init(|| RwLock::new(None))
}

fn model_family_hint(base_id: &str) -> Option<&'static str> {
    match base_id {
        "gemini-4-carbon" => Some("Frontier coding default"),
        "gemini-4-neon" => Some("General reasoning"),
        "gemini-4-argon" => Some("Alternative reasoning tier"),
        "gemini-4-hydrogen" => Some("Architecture & deep debug"),
        "gemini-pro-orchestrator"
        | "gemini-pro-orchestrator-neon"
        | "gemini-pro-orchestrator-argon" => Some("Plan and route work"),
        "gemini-3.8-flash" => Some("Lowest latency"),
        "claude-opus-5-5" => Some("Anthropic Opus"),
        "claude-sonnet-5-5" => Some("Anthropic Sonnet"),
        "gpt-oss-120b" | "gpt-oss-120b-medium" => Some("Open-weights coding & chat"),
        _ => None,
    }
}

fn split_slug_effort(slug: &str) -> Option<(&str, &'static str)> {
    let lower = slug.to_ascii_lowercase();
    for eff in EFFORT_ORDER {
        let suffix = format!("-{eff}");
        if lower.ends_with(&suffix) && slug.len() > suffix.len() {
            return Some((&slug[..slug.len() - suffix.len()], eff));
        }
    }
    None
}

fn strip_display_effort_suffix(display_name: &str) -> String {
    let trimmed = display_name.trim();
    for suffix in ["(Low)", "(Medium)", "(High)", "(XHigh)", "(Max)"] {
        if let Some(stripped) = trimmed.strip_suffix(suffix) {
            let clean = stripped.trim();
            if !clean.is_empty() {
                return clean.to_string();
            }
        }
    }
    trimmed.to_string()
}

/// Parses tab-separated output from `agy.exe models` into grouped `AgentModelOption` entries.
pub fn parse_agy_models_output(raw: &str) -> Vec<AgentModelOption> {
    struct RawRow {
        slug: String,
        display_name: String,
    }

    let mut rows: Vec<RawRow> = Vec::new();
    for line in raw.lines() {
        let trimmed = line.trim();
        let Some((slug, name)) = trimmed.split_once('\t') else {
            continue;
        };
        let slug = slug.trim();
        let name = name.trim();
        if slug.is_empty() || name.is_empty() || slug.contains(' ') {
            continue;
        }
        rows.push(RawRow {
            slug: slug.to_string(),
            display_name: name.to_string(),
        });
    }

    // Count how many effort variants share each base slug so single-variant slugs
    // like `gpt-oss-120b-medium` stay selectable in one click without a 1-item submenu.
    let mut base_counts: HashMap<String, usize> = HashMap::new();
    for row in &rows {
        if let Some((base, _)) = split_slug_effort(&row.slug) {
            *base_counts.entry(base.to_string()).or_insert(0) += 1;
        }
    }

    let mut order: Vec<String> = Vec::new();
    let mut grouped: HashMap<String, AgentModelOption> = HashMap::new();
    let mut saw_orchestrator = false;
    let mut orchestrator_insert_idx: Option<usize> = None;

    for row in rows {
        if is_orchestrator_model_id(&row.slug) {
            if !saw_orchestrator {
                saw_orchestrator = true;
                orchestrator_insert_idx = Some(order.len());
            }
            continue;
        }

        if let Some((base, eff)) = split_slug_effort(&row.slug) {
            if base_counts.get(base).copied().unwrap_or(0) > 1 {
                let entry = grouped.entry(base.to_string()).or_insert_with(|| {
                    order.push(base.to_string());
                    AgentModelOption {
                        id: base.to_string(),
                        name: strip_display_effort_suffix(&row.display_name),
                        hint: model_family_hint(base).map(str::to_string),
                        supported_efforts: Vec::new(),
                        default_effort: None,
                        effort_in_slug: true,
                        service_tiers: Vec::new(),
                        default_service_tier: None,
                        orchestrator: None,
                    }
                });
                if !entry.supported_efforts.iter().any(|e| e == eff) {
                    entry.supported_efforts.push(eff.to_string());
                }
                continue;
            }
        }

        if !grouped.contains_key(&row.slug) {
            order.push(row.slug.clone());
            grouped.insert(
                row.slug.clone(),
                AgentModelOption {
                    id: row.slug.clone(),
                    name: row.display_name,
                    hint: model_family_hint(&row.slug).map(str::to_string),
                    supported_efforts: Vec::new(),
                    default_effort: None,
                    effort_in_slug: false,
                    service_tiers: Vec::new(),
                    default_service_tier: None,
                    orchestrator: None,
                },
            );
        }
    }

    let mut out = Vec::with_capacity(order.len() + usize::from(saw_orchestrator));
    for key in order {
        if let Some(mut opt) = grouped.remove(&key) {
            if !opt.supported_efforts.is_empty() {
                opt.supported_efforts.sort_by_key(|e| {
                    EFFORT_ORDER
                        .iter()
                        .position(|ord| *ord == e.as_str())
                        .unwrap_or(EFFORT_ORDER.len())
                });
                let preferred = if opt.supported_efforts.iter().any(|e| e == "medium") {
                    Some("medium".to_string())
                } else if opt.supported_efforts.iter().any(|e| e == "high") {
                    Some("high".to_string())
                } else {
                    opt.supported_efforts.first().cloned()
                };
                opt.default_effort = preferred;
            }
            out.push(opt);
        }
    }

    if saw_orchestrator {
        let orch_cfg = build_orchestrator_config(&out, None, None);
        let orch_opt = AgentModelOption {
            id: ORCHESTRATOR_MODEL_ID.to_string(),
            name: "Orchestrator".to_string(),
            hint: Some("Plan with one model, execute with another".to_string()),
            supported_efforts: Vec::new(),
            default_effort: None,
            effort_in_slug: false,
            service_tiers: Vec::new(),
            default_service_tier: None,
            orchestrator: Some(orch_cfg),
        };
        let insert_at = orchestrator_insert_idx.unwrap_or(out.len()).min(out.len());
        out.insert(insert_at, orch_opt);
    }

    out
}

/// Refreshes the cached AGY model catalog asynchronously by running `agy.exe models`.
/// Returns `true` if a non-empty live model list was parsed and stored.
pub async fn refresh_live_models_async() -> bool {
    if !has_agy_auth_credential() || is_agy_auth_paused() {
        return false;
    }
    let Some(cli) = resolve_cli_path() else {
        return false;
    };
    let mut cmd = silent_tokio_command(cli);
    apply_no_browser_tokio_env(&mut cmd);
    cmd.arg("models")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = match tokio::time::timeout(std::time::Duration::from_secs(10), cmd.output()).await
    {
        Ok(Ok(out)) => out,
        _ => return false,
    };
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    if looks_like_agy_auth_prompt(&stdout) || looks_like_agy_auth_prompt(&stderr) {
        mark_agy_auth_required();
        return false;
    }
    if !output.status.success() {
        return false;
    }
    let parsed = parse_agy_models_output(&stdout);
    if parsed.is_empty() {
        return false;
    }
    clear_agy_auth_required();
    if let Ok(mut guard) = live_models_store().write() {
        *guard = Some(parsed);
        return true;
    }
    false
}

/// Updates the given model slot directly from `agy.exe acp`'s `models.availableModels`.
/// Avoids downgrading an existing effort-rich catalog (from `agy models`) with effort-less ACP base slugs.
pub fn update_live_models_in_slot(
    slot: &RwLock<Option<Vec<AgentModelOption>>>,
    available_models: &Value,
) -> bool {
    let Some(arr) = available_models.as_array() else {
        return false;
    };
    let mut lines = Vec::with_capacity(arr.len());
    for item in arr {
        let Some(slug) = item.get("modelId").and_then(|v| v.as_str()).map(str::trim) else {
            continue;
        };
        let name = item
            .get("name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(slug);
        if !slug.is_empty() {
            lines.push(format!("{slug}\t{name}"));
        }
    }
    if lines.is_empty() {
        return false;
    }
    let parsed = parse_agy_models_output(&lines.join("\n"));
    if parsed.is_empty() {
        return false;
    }
    let incoming_has_efforts = parsed.iter().any(|m| !m.supported_efforts.is_empty());
    if let Ok(mut guard) = slot.write() {
        if let Some(ref existing) = *guard {
            let existing_has_efforts = existing.iter().any(|m| !m.supported_efforts.is_empty());
            if existing_has_efforts && !incoming_has_efforts {
                return false;
            }
        }
        *guard = Some(parsed);
        return true;
    }
    false
}

/// Updates the cached AGY model catalog directly from `agy.exe acp`'s `models.availableModels`.
pub fn update_live_models_from_acp(available_models: &Value) -> bool {
    update_live_models_in_slot(live_models_store(), available_models)
}

fn live_commands_store() -> &'static RwLock<Option<Vec<SlashCommandItem>>> {
    static LIVE_COMMANDS: OnceLock<RwLock<Option<Vec<SlashCommandItem>>>> = OnceLock::new();
    LIVE_COMMANDS.get_or_init(|| RwLock::new(None))
}

pub fn default_agy_slash_commands() -> Vec<SlashCommandItem> {
    let mk = |name: &str, description: &str| SlashCommandItem {
        name: name.to_string(),
        description: description.to_string(),
    };
    vec![
        mk("compact", "Compact conversation history to free up context window."),
        mk("plan", "Plan carefully before executing a task."),
        mk("goal", "Run until the specified goal is completely finished."),
        mk("grill-me", "Interview me to align on a plan and resolve design decisions."),
        mk("learn", "Capture recent successes or corrections as reusable skills or rules."),
        mk("boost", "Invoke deep multi-agent reasoning for complex coding or research tasks."),
        mk("browser", "Invoke a browser agent for live web tasks."),
        mk("schedule", "Run an instruction on a recurring schedule or one-time timer."),
        mk("teamwork", "Invoke a team of agents to tackle a large project."),
    ]
}

pub fn seed_commands_in_slot(
    slot: &RwLock<Option<Vec<SlashCommandItem>>>,
    items: Vec<SlashCommandItem>,
) -> bool {
    if items.is_empty() {
        return false;
    }
    if let Ok(mut guard) = slot.write() {
        if guard.is_none() {
            *guard = Some(items);
            return true;
        }
    }
    false
}

/// Seeds the slash command & skill cache on boot if live ACP commands haven't arrived yet.
pub fn seed_preloaded_commands_if_empty(items: Vec<SlashCommandItem>) -> bool {
    seed_commands_in_slot(live_commands_store(), items)
}

/// Replaces the slash command & skill cache (e.g. after enabling/disabling a plugin).
pub fn replace_live_commands(items: Vec<SlashCommandItem>) {
    if !items.is_empty() {
        if let Ok(mut guard) = live_commands_store().write() {
            *guard = Some(items);
        }
    }
}

pub fn update_live_commands_in_slot(
    slot: &RwLock<Option<Vec<SlashCommandItem>>>,
    raw: &[(String, String)],
) -> bool {
    if raw.is_empty() {
        return false;
    }
    let items: Vec<SlashCommandItem> = raw
        .iter()
        .filter_map(|(name, desc)| {
            let n = name.trim().trim_start_matches('/');
            if n.is_empty() {
                return None;
            }
            Some(SlashCommandItem {
                name: n.to_string(),
                description: desc.trim().to_string(),
            })
        })
        .collect();
    if items.is_empty() {
        return false;
    }
    if let Ok(mut guard) = slot.write() {
        *guard = Some(items);
        return true;
    }
    false
}

/// Updates the cached live slash command & skill catalog received from `agy.exe acp`.
pub fn update_live_commands_from_acp(raw: &[(String, String)]) -> bool {
    update_live_commands_in_slot(live_commands_store(), raw)
}

pub fn agy_slash_commands() -> Vec<SlashCommandItem> {
    if let Ok(guard) = live_commands_store().read() {
        if let Some(ref live) = *guard {
            if !live.is_empty() {
                return live.clone();
            }
        }
    }
    default_agy_slash_commands()
}

fn fallback_model_catalog() -> Vec<AgentModelOption> {
    let mk = |id: &str, name: &str, hint: &str, efforts: &[&str], def_eff: Option<&str>| {
        AgentModelOption {
            id: id.to_string(),
            name: name.to_string(),
            hint: Some(hint.to_string()),
            supported_efforts: efforts.iter().map(|e| (*e).to_string()).collect(),
            default_effort: def_eff.map(str::to_string),
            effort_in_slug: !efforts.is_empty(),
            service_tiers: Vec::new(),
            default_service_tier: None,
            orchestrator: None,
        }
    };

    let base = vec![
        mk(
            "gemini-4-neon",
            "Gemini 4 Neon",
            "General reasoning",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-4-carbon",
            "Gemini 4 Carbon",
            "Frontier coding default",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gemini-4-argon",
            "Gemini 4 Argon",
            "Alternative reasoning tier",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gemini-4-hydrogen",
            "Gemini 4 Hydrogen",
            "Architecture & deep debug",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-3.8-flash",
            "Gemini 3.8 Flash",
            "Lowest latency",
            &["low", "medium", "high"],
            Some("medium"),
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
            "GPT-OSS 120B (Medium)",
            "Open-weights coding & chat",
            &[],
            None,
        ),
    ];

    let orch_cfg = build_orchestrator_config(&base, None, None);
    let mut out = Vec::with_capacity(base.len() + 1);
    for (idx, item) in base.into_iter().enumerate() {
        out.push(item);
        if idx == 3 {
            out.push(AgentModelOption {
                id: ORCHESTRATOR_MODEL_ID.to_string(),
                name: "Orchestrator".to_string(),
                hint: Some("Plan with one model, execute with another".to_string()),
                supported_efforts: Vec::new(),
                default_effort: None,
                effort_in_slug: false,
                service_tiers: Vec::new(),
                default_service_tier: None,
                orchestrator: Some(orch_cfg.clone()),
            });
        }
    }
    out
}

fn agy_model_catalog() -> Vec<AgentModelOption> {
    let mut catalog = if let Ok(guard) = live_models_store().read() {
        if let Some(ref live) = *guard {
            if !live.is_empty() {
                live.clone()
            } else {
                fallback_model_catalog()
            }
        } else {
            fallback_model_catalog()
        }
    } else {
        fallback_model_catalog()
    };

    let (cli_planner, cli_executor) = crate::agy_admin::read_agy_cli_orchestrator();
    for opt in &mut catalog {
        if let Some(ref mut orch) = opt.orchestrator {
            orch.cli_planner = cli_planner.clone();
            orch.cli_executor = cli_executor.clone();
        }
    }
    catalog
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
            args.push(resolve_orchestrator_wire_model(req.orchestrator_planner, &[]));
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
    if let Some(agent_name) = req
        .custom_agent
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("default") && !s.chars().any(|c| c.is_control()))
    {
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
        let group_name = group.get("name").and_then(Value::as_str).map(str::to_string);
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
            account_home: None,
            service_tier: None,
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
        assert!(!has_generic_credential_target("__nova_nonexistent_test_target__"));
    }

    #[test]
    fn auth_prompt_detector_and_circuit_breaker_work_accurately() {
        assert!(looks_like_agy_auth_prompt(
            "Open https://accounts.google.com/o/oauth2/auth in your browser"
        ));
        assert!(looks_like_agy_auth_prompt("oauth error: invalid_grant"));
        assert!(looks_like_agy_auth_prompt("Please enter the authorization code."));
        assert!(looks_like_agy_auth_prompt(
            "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in."
        ));
        assert!(looks_like_agy_auth_prompt(
            "Authentication required. Please visit the URL to log in:"
        ));
        assert!(!looks_like_agy_auth_prompt(r#"{"models":[]}"#));
        assert!(!looks_like_agy_auth_prompt("request timed out connecting to endpoint"));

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
        assert_eq!(snap.windows[2].group.as_deref(), Some("Claude and GPT models"));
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
        assert_eq!(parsed["orchestrator"]["executor"], "claude-sonnet-5-5-medium");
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
            .parse_stream_line(r#"{"event":"init","conversation_id":"abc-123","init":{"model":"gemini-4-neon"}}"#)
            .unwrap();
        assert!(matches!(init, AgentStreamEvent::Init { conversation_id: Some(c), model: Some(m) } if c == "abc-123" && m == "gemini-4-neon"));

        let delta = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"text_delta":"Hi "}}"#)
            .unwrap();
        assert!(matches!(delta, AgentStreamEvent::TextDelta { delta: d } if d == "Hi "));

        let ui = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"step_type":"user_input"}}"#)
            .unwrap();
        assert!(matches!(ui, AgentStreamEvent::UserInputAccepted));

        let tool = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"step_type":"tool","tool_name":"read_file"}}"#)
            .unwrap();
        assert!(matches!(tool, AgentStreamEvent::ToolStarted { tool_name, .. } if tool_name == "read_file"));

        let resp = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"step_update","step_update":{"step_type":"agent_response"}}"#)
            .unwrap();
        assert!(matches!(resp, AgentStreamEvent::ResponseStarted));

        let res_ok = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"result","result":{"status":"SUCCESS","response":"Done"}}"#)
            .unwrap();
        assert!(matches!(res_ok, AgentStreamEvent::TurnResult { ok: true, response: Some(r), .. } if r == "Done"));

        let res_err = AGY_ADAPTER
            .parse_stream_line(r#"{"event":"result","result":{"status":"ERROR","error":"Boom"}}"#)
            .unwrap();
        assert!(matches!(res_err, AgentStreamEvent::TurnResult { ok: false, error: Some(e), .. } if e == "Boom"));

        assert_eq!(
            AGY_ADAPTER.parse_non_json_error(r#"AGY_ERROR:{"short_error":"Quota exhausted"}"#).as_deref(),
            Some("Quota exhausted")
        );
        assert_eq!(
            AGY_ADAPTER.parse_non_json_error("error: something broke").as_deref(),
            Some("something broke")
        );

        assert_eq!(AGY_ADAPTER.format_prompt_with_images(" hi ", &[]), "hi");
        let p1 = PathBuf::from("c:\\tmp\\shot.png");
        let single = AGY_ADAPTER.format_prompt_with_images("", std::slice::from_ref(&p1));
        assert!(single.contains("shot.png") && single.contains("read_file"));
        let p2 = PathBuf::from("c:\\tmp\\two.png");
        let multi = AGY_ADAPTER.format_prompt_with_images("Check both", &[p1, p2]);
        assert!(multi.contains("shot.png") && multi.contains("two.png") && multi.contains("Check both"));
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
            let neon = g.as_ref().unwrap().iter().find(|m| m.id == "gemini-4-neon").unwrap();
            assert_eq!(neon.supported_efforts, vec!["high", "xhigh"]);
        }

        let cmd_slot: RwLock<Option<Vec<SlashCommandItem>>> = RwLock::new(None);
        assert!(seed_commands_in_slot(
            &cmd_slot,
            vec![SlashCommandItem { name: "skill-a".into(), description: "First".into() }]
        ));
        assert!(!seed_commands_in_slot(
            &cmd_slot,
            vec![SlashCommandItem { name: "skill-b".into(), description: "Second".into() }]
        ));
        assert!(update_live_commands_in_slot(
            &cmd_slot,
            &[("/compact".to_string(), "Compact".to_string())]
        ));
        assert_eq!(cmd_slot.read().unwrap().as_ref().unwrap()[0].name, "compact");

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
