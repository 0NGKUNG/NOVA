//! Anthropic Claude Code CLI integration.
use super::codex_cli::CodexLoginStatus;
use super::{
    silent_std_command, silent_tokio_command, AgentAdapter, AgentProvider, AgentStreamEvent,
    AgentTurnRequest, BoxFuture,
};
use crate::models::{
    AgentAccountUsageEntry, AgentCapabilities, AgentModelOption, AgentPermissionOption,
    AgentUsageSnapshot, NovaSettings,
};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

pub static CLAUDE_ADAPTER: ClaudeAdapter = ClaudeAdapter;
pub struct ClaudeAdapter;
static AUTH_PAUSED: AtomicBool = AtomicBool::new(false);
const NOVA_DEFAULT_CLAUDE_PROFILE_ID: &str = "__nova-default";

pub fn is_auth_paused() -> bool {
    AUTH_PAUSED.load(Ordering::Relaxed)
}
pub fn clear_auth_pause() {
    AUTH_PAUSED.store(false, Ordering::Relaxed);
}

fn user_home_dir() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
}

pub fn nova_claude_profiles_root() -> Result<PathBuf, String> {
    let home =
        user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    Ok(home.join(".nova").join("profiles").join("claude"))
}

fn valid_profile_id(id: &str) -> bool {
    !id.is_empty()
        && id != "default"
        && id != NOVA_DEFAULT_CLAUDE_PROFILE_ID
        && id.len() <= 40
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

pub fn ensure_claude_profile_dir(profile_id: &str) -> Result<PathBuf, String> {
    if profile_id != NOVA_DEFAULT_CLAUDE_PROFILE_ID && !valid_profile_id(profile_id) {
        return Err("Invalid Claude profile ID.".to_string());
    }
    let dir = nova_claude_profiles_root()?.join(profile_id);
    std::fs::create_dir_all(&dir)
        .map_err(|e| format!("Could not create Claude profile directory: {e}"))?;
    Ok(dir)
}

pub fn default_claude_config_dir() -> Option<PathBuf> {
    ensure_claude_profile_dir(NOVA_DEFAULT_CLAUDE_PROFILE_ID).ok()
}

pub fn ensure_nova_default_claude_config_dir() -> Result<PathBuf, String> {
    ensure_claude_profile_dir(NOVA_DEFAULT_CLAUDE_PROFILE_ID)
}

pub fn resolve_claude_profile_config_dir(
    settings: &NovaSettings,
    account_id: Option<&str>,
) -> Option<PathBuf> {
    let id = account_id.map(str::trim).filter(|id| !id.is_empty());
    if id.is_none() || id == Some("default") {
        return default_claude_config_dir();
    }
    let id = id?;
    if !valid_profile_id(id) {
        return None;
    }
    let root = nova_claude_profiles_root().ok()?;
    let profile = settings
        .agent_configs
        .get("claude_cli")?
        .accounts
        .iter()
        .find(|p| p.id == id)?;
    let expected = root.join(id);
    let candidate = profile
        .claude_config_dir
        .as_deref()
        .map(PathBuf::from)
        .unwrap_or_else(|| expected.clone());
    if candidate.parent() == Some(root.as_path()) {
        Some(candidate)
    } else {
        Some(expected)
    }
}

pub fn resolve_active_claude_config_dir(settings: &NovaSettings) -> Option<PathBuf> {
    let active_id = settings
        .agent_configs
        .get("claude_cli")
        .and_then(|config| config.active_account_id.as_deref());
    resolve_claude_profile_config_dir(settings, active_id)
}

pub fn remove_claude_profile_dir(profile_id: &str) -> Result<(), String> {
    if !valid_profile_id(profile_id) {
        return Err("Invalid Claude profile ID.".to_string());
    }
    let root = nova_claude_profiles_root()?;
    let dir = root.join(profile_id);
    if dir.exists() {
        std::fs::remove_dir_all(&dir)
            .map_err(|e| format!("Could not remove Claude profile: {e}"))?;
    }
    Ok(())
}

#[derive(Debug, Clone)]
pub struct ClaudeAccountProbe {
    pub signed_in: bool,
    pub email: Option<String>,
    pub plan_type: Option<String>,
    pub workspace_name: Option<String>,
    pub error: Option<String>,
}

fn non_empty_str(v: Option<&Value>) -> Option<String> {
    v.and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
}

pub fn probe_claude_account_at(cli: &Path, config_dir: Option<&Path>) -> ClaudeAccountProbe {
    let mut command = super::silent_std_command(cli);
    if let Some(config_dir) = config_dir {
        command.env("CLAUDE_CONFIG_DIR", config_dir);
    }
    match command.args(["auth", "status"]).output() {
        Ok(output) if output.status.success() => {
            if let Ok(v) = serde_json::from_slice::<Value>(&output.stdout) {
                let signed_in = v.get("loggedIn").and_then(Value::as_bool).unwrap_or(false);
                ClaudeAccountProbe {
                    signed_in,
                    email: non_empty_str(v.get("email")),
                    plan_type: non_empty_str(v.get("subscriptionType"))
                        .or_else(|| non_empty_str(v.get("plan")))
                        .or_else(|| non_empty_str(v.get("billingType"))),
                    workspace_name: non_empty_str(v.get("orgName"))
                        .or_else(|| non_empty_str(v.get("organizationName"))),
                    error: None,
                }
            } else {
                ClaudeAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    error: None,
                }
            }
        }
        Ok(_) => ClaudeAccountProbe {
            signed_in: false,
            email: None,
            plan_type: None,
            workspace_name: None,
            error: None,
        },
        Err(e) => ClaudeAccountProbe {
            signed_in: false,
            email: None,
            plan_type: None,
            workspace_name: None,
            error: Some(format!("Could not inspect Claude auth status: {e}")),
        },
    }
}

pub fn probe_signed_in_at(cli: &Path, config_dir: Option<&Path>) -> bool {
    probe_claude_account_at(cli, config_dir).signed_in
}

pub fn probe_signed_in(cli: &Path) -> bool {
    default_claude_config_dir()
        .map(|dir| probe_signed_in_at(cli, Some(&dir)))
        .unwrap_or(false)
}

pub async fn read_all_claude_accounts_status(
    settings: &NovaSettings,
) -> Vec<AgentAccountUsageEntry> {
    let cfg = settings.agent_configs.get("claude_cli");
    let active_id = cfg
        .and_then(|c| c.active_account_id.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("default")
        .to_string();

    let default_label = cfg
        .and_then(|c| c.default_account_label.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Default")
        .to_string();

    let mut targets: Vec<(String, String, Option<PathBuf>, bool)> = Vec::new();
    targets.push((
        "default".to_string(),
        default_label,
        default_claude_config_dir(),
        true,
    ));
    if let Some(cfg) = cfg {
        for profile in &cfg.accounts {
            if let Some(dir) = resolve_claude_profile_config_dir(settings, Some(&profile.id)) {
                targets.push((profile.id.clone(), profile.label.clone(), Some(dir), false));
            }
        }
    }

    let cli_opt = resolve_cli_path();
    let futs = targets.into_iter().map(|(id, label, dir, is_default)| {
        let active_id = active_id.clone();
        let cli_opt = cli_opt.clone();
        async move {
            let now_iso = chrono::Utc::now().to_rfc3339();
            let probe = match (cli_opt, dir) {
                (Some(cli), Some(dir)) => tokio::task::spawn_blocking(move || {
                    probe_claude_account_at(&cli, Some(&dir))
                })
                .await
                .unwrap_or_else(|e| ClaudeAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    error: Some(format!("Auth status probe failed: {e}")),
                }),
                (None, _) => ClaudeAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    error: Some("Claude Code CLI (claude.exe) was not found.".to_string()),
                },
                (_, None) => ClaudeAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    error: Some("Could not determine Claude profile directory.".to_string()),
                },
            };
            AgentAccountUsageEntry {
                is_active: id == active_id,
                id,
                label,
                is_default,
                signed_in: probe.signed_in,
                email: probe.email,
                plan_type: probe.plan_type,
                workspace_name: probe.workspace_name,
                usage: None,
                error: probe.error,
                updated_at: now_iso,
            }
        }
    });

    futures_util::future::join_all(futs).await
}

pub fn logout_claude_profile(config_dir: Option<&Path>) -> Result<(), String> {
    let cli = resolve_cli_path().ok_or_else(|| "Claude Code CLI was not found.".to_string())?;
    let mut command = super::silent_std_command(cli);
    command.args(["auth", "logout"]);
    if let Some(dir) = config_dir {
        command.env("CLAUDE_CONFIG_DIR", dir);
    }
    let output = command
        .output()
        .map_err(|e| format!("Could not sign out of Claude Code: {e}"))?;
    clear_auth_pause();
    super::clear_usage_cache(AgentProvider::ClaudeCli);
    if output.status.success() {
        Ok(())
    } else {
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
        let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
        Err(if !stderr.is_empty() {
            stderr
        } else if !stdout.is_empty() {
            stdout
        } else {
            "Claude sign-out did not succeed.".to_string()
        })
    }
}

pub fn resolve_cli_path() -> Option<PathBuf> {
    if let Ok(path) = std::env::var("CLAUDE_CLI_PATH") {
        let p = PathBuf::from(path);
        if p.is_file() {
            return Some(p);
        }
    }
    if let Some(home) = std::env::var_os("USERPROFILE") {
        let p = PathBuf::from(home).join(".local/bin/claude.exe");
        if p.is_file() {
            return Some(p);
        }
    }
    if let Some(appdata) = std::env::var_os("APPDATA") {
        let p = PathBuf::from(appdata).join("npm/claude.cmd");
        if p.is_file() {
            return Some(p);
        }
    }
    for bin in ["claude.exe", "claude"] {
        if let Ok(out) = super::silent_std_command("where.exe").arg(bin).output() {
            if out.status.success() {
                if let Some(p) = String::from_utf8_lossy(&out.stdout).lines().next() {
                    let p = PathBuf::from(p.trim());
                    if p.is_file() {
                        return Some(p);
                    }
                }
            }
        }
    }
    None
}

struct ClaudeLoginState {
    status: CodexLoginStatus,
    cancel_tx: Option<tokio::sync::oneshot::Sender<()>>,
}

fn claude_login_state() -> &'static Arc<Mutex<ClaudeLoginState>> {
    static STATE: OnceLock<Arc<Mutex<ClaudeLoginState>>> = OnceLock::new();
    STATE.get_or_init(|| {
        Arc::new(Mutex::new(ClaudeLoginState {
            status: CodexLoginStatus::default(),
            cancel_tx: None,
        }))
    })
}

pub fn get_claude_login_status() -> CodexLoginStatus {
    claude_login_state()
        .lock()
        .map(|guard| guard.status.clone())
        .unwrap_or_default()
}

pub fn cancel_claude_profile_login() -> bool {
    let mut guard = match claude_login_state().lock() {
        Ok(guard) => guard,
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

fn extract_claude_auth_url(text: &str) -> Option<String> {
    for prefix in ["https://claude.ai/", "https://console.anthropic.com/", "https://"] {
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

pub async fn start_claude_profile_login(
    account_id: String,
    config_dir: PathBuf,
) -> Result<CodexLoginStatus, String> {
    use tokio::io::{AsyncBufReadExt, BufReader};

    cancel_claude_profile_login();
    let cli = resolve_cli_path().ok_or_else(|| "Claude Code CLI was not found.".to_string())?;
    let mut command = silent_tokio_command(cli);
    command
        .args(["auth", "login"])
        .env("CLAUDE_CONFIG_DIR", &config_dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    let mut child = command
        .spawn()
        .map_err(|error| format!("Failed starting `claude auth login`: {error}"))?;
    let (cancel_tx, mut cancel_rx) = tokio::sync::oneshot::channel::<()>();
    let state = claude_login_state().clone();
    {
        let mut guard = state.lock().unwrap();
        guard.cancel_tx = Some(cancel_tx);
        guard.status = CodexLoginStatus {
            active: true,
            account_id: Some(account_id.clone()),
            phase: "awaiting_browser".to_string(),
            auth_url: None,
            message: Some("Complete Claude sign-in in the browser.".to_string()),
        };
    }

    let last_err_line = Arc::new(Mutex::new(String::new()));
    if let Some(stdout) = child.stdout.take() {
        let state_out = state.clone();
        tokio::spawn(async move {
            let mut reader = BufReader::new(stdout).lines();
            while let Ok(Some(line)) = reader.next_line().await {
                if let Some(url) = extract_claude_auth_url(&line) {
                    if let Ok(mut guard) = state_out.lock() {
                        if guard.status.active && guard.status.auth_url.is_none() {
                            guard.status.auth_url = Some(url);
                        }
                    }
                }
            }
        });
    }
    if let Some(stderr) = child.stderr.take() {
        let state_err = state.clone();
        let err_buf = last_err_line.clone();
        tokio::spawn(async move {
            let mut reader = BufReader::new(stderr).lines();
            while let Ok(Some(line)) = reader.next_line().await {
                let trimmed = line.trim();
                if !trimmed.is_empty() {
                    if let Ok(mut eb) = err_buf.lock() {
                        *eb = trimmed.to_string();
                    }
                }
                if let Some(url) = extract_claude_auth_url(&line) {
                    if let Ok(mut guard) = state_err.lock() {
                        if guard.status.active && guard.status.auth_url.is_none() {
                            guard.status.auth_url = Some(url);
                        }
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
            result = tokio::time::timeout(Duration::from_secs(300), child.wait()) => result,
        };
        let next_status = match outcome {
            Ok(Ok(status)) if status.success() => {
                clear_auth_pause();
                super::clear_usage_cache(AgentProvider::ClaudeCli);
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
                    .unwrap_or_else(|| "Claude sign-in did not complete.".to_string());
                CodexLoginStatus {
                    active: false,
                    account_id: Some(account_id),
                    phase: "failed".to_string(),
                    auth_url: None,
                    message: Some(detail),
                }
            }
            Ok(Err(error)) => CodexLoginStatus {
                active: false,
                account_id: Some(account_id),
                phase: "failed".to_string(),
                auth_url: None,
                message: Some(format!("Claude login process failed: {error}")),
            },
            Err(_) => {
                let _ = child.kill().await;
                CodexLoginStatus {
                    active: false,
                    account_id: Some(account_id),
                    phase: "failed".to_string(),
                    auth_url: None,
                    message: Some("Claude sign-in timed out after 5 minutes.".to_string()),
                }
            }
        };
        if let Ok(mut guard) = state_wait.lock() {
            guard.cancel_tx = None;
            if guard.status.phase != "cancelled" {
                guard.status = next_status;
            }
        }
    });

    for _ in 0..12 {
        tokio::time::sleep(Duration::from_millis(100)).await;
        let current = get_claude_login_status();
        if current.auth_url.is_some() || !current.active {
            return Ok(current);
        }
    }

    Ok(get_claude_login_status())
}

pub fn list_past_claude_sessions(
    home: Option<PathBuf>,
    workspace: Option<&str>,
) -> Result<Vec<crate::models::PastCliSession>, String> {
    use std::io::{BufRead, BufReader};
    let home = home.ok_or("Could not determine active NOVA Claude profile directory")?;
    let projects = home.join("projects");
    let mut rows = Vec::new();
    let want = workspace.map(|s| s.trim_end_matches(['\\', '/']).to_ascii_lowercase());
    let dirs =
        std::fs::read_dir(projects).map_err(|e| format!("Could not list Claude projects: {e}"))?;
    for d in dirs.flatten() {
        let Ok(files) = std::fs::read_dir(d.path()) else {
            continue;
        };
        for f in files.flatten() {
            let p = f.path();
            if p.extension().and_then(|x| x.to_str()) != Some("jsonl") {
                continue;
            }
            let Ok(file) = std::fs::File::open(&p) else {
                continue;
            };
            let mut title = None;
            let mut cwd = None;
            let mut id = p
                .file_stem()
                .unwrap_or_default()
                .to_string_lossy()
                .to_string();
            for l in BufReader::new(file).lines().take(80).flatten() {
                let Ok(v) = serde_json::from_str::<Value>(&l) else {
                    continue;
                };
                if let Some(s) = v.get("cwd").and_then(Value::as_str) {
                    cwd = Some(s.to_string())
                }
                if let Some(s) = v.get("sessionId").and_then(Value::as_str) {
                    id = s.to_string()
                }
                if title.is_none() && v.get("type").and_then(Value::as_str) == Some("user") {
                    title = v
                        .pointer("/message/content/0/text")
                        .and_then(Value::as_str)
                        .or_else(|| v.pointer("/message/content").and_then(Value::as_str))
                        .map(|s| s.lines().next().unwrap_or(s).chars().take(120).collect())
                }
            }
            let cwd = cwd.unwrap_or_else(|| d.file_name().to_string_lossy().replace('-', "\\"));
            if crate::chat::is_chat_sandbox_path(&cwd)
                || want
                    .as_ref()
                    .is_some_and(|w| cwd.trim_end_matches(['\\', '/']).to_ascii_lowercase() != *w)
            {
                continue;
            }
            let name = Path::new(&cwd)
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_string();
            let updated = std::fs::metadata(&p)
                .ok()
                .and_then(|m| m.modified().ok())
                .map(|t| chrono::DateTime::<chrono::Utc>::from(t).to_rfc3339())
                .unwrap_or_default();
            rows.push(crate::models::PastCliSession {
                session_id: id,
                cwd,
                workspace_name: name,
                title: title.unwrap_or_else(|| "Claude session".into()),
                original_title: None,
                custom_title: None,
                updated_at: updated,
                already_open: false,
                pinned: false,
                pinned_at: None,
            });
        }
    }
    rows.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
    Ok(rows)
}

pub fn custom_agents_in(config_dir: Option<&Path>, workspace: Option<&Path>) -> Vec<String> {
    let mut names = Vec::new();
    let mut push_dir = |dir: PathBuf| {
        for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let p = entry.path();
            if p.extension().and_then(|x| x.to_str()) == Some("md") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    let s = stem.to_string();
                    if !names.contains(&s) {
                        names.push(s);
                    }
                }
            }
        }
    };
    if let Some(ws) = workspace {
        push_dir(ws.join(".claude").join("agents"));
    }
    if let Some(dir) = config_dir {
        push_dir(dir.join("agents"));
    }
    names
}

fn sum_claude_usage_tokens(usage: &Value) -> Option<u64> {
    let obj = usage.as_object()?;
    let total = [
        "input_tokens",
        "cache_read_input_tokens",
        "cache_creation_input_tokens",
        "output_tokens",
    ]
    .iter()
    .filter_map(|k| obj.get(*k).and_then(Value::as_u64))
    .sum::<u64>();
    (total > 0).then_some(total)
}

fn claude_tool_summary(name: &str, input: Option<&Value>) -> (String, String, Option<String>) {
    let file_path = input
        .and_then(|v| {
            v.get("file_path")
                .or_else(|| v.get("path"))
                .and_then(Value::as_str)
        })
        .map(str::to_string);
    let base = file_path
        .as_deref()
        .and_then(|p| Path::new(p).file_name().and_then(|n| n.to_str()))
        .map(str::to_string);
    match name {
        "Read" => (
            "Read".into(),
            base.unwrap_or_else(|| "file".into()),
            file_path,
        ),
        "Edit" | "MultiEdit" | "Write" | "NotebookEdit" => (
            "Edited".into(),
            base.unwrap_or_else(|| name.to_string()),
            file_path,
        ),
        "Bash" => {
            let cmd = input
                .and_then(|v| v.get("command").and_then(Value::as_str))
                .map(|s| s.lines().next().unwrap_or(s).chars().take(72).collect())
                .unwrap_or_else(|| "shell command".into());
            ("Ran".into(), cmd, None)
        }
        "Glob" | "Grep" | "WebSearch" | "WebFetch" => {
            let q = input
                .and_then(|v| {
                    v.get("pattern")
                        .or_else(|| v.get("query"))
                        .or_else(|| v.get("url"))
                        .and_then(Value::as_str)
                })
                .map(|s| s.chars().take(60).collect())
                .unwrap_or_else(|| name.to_string());
            ("Searched".into(), q, file_path)
        }
        _ => (
            "Using".into(),
            base.unwrap_or_else(|| name.to_string()),
            file_path,
        ),
    }
}

impl AgentAdapter for ClaudeAdapter {
    fn provider(&self) -> AgentProvider {
        AgentProvider::ClaudeCli
    }
    fn id(&self) -> &'static str {
        "claude_cli"
    }
    fn display_name(&self) -> &'static str {
        "Claude Code"
    }
    fn short_name(&self) -> &'static str {
        "Claude"
    }
    fn icon_path(&self) -> &'static str {
        "/agent-claude.svg"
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
        "Claude Code CLI (claude.exe) was not found."
    }
    fn list_models(&self, _: Option<&Path>) -> Vec<AgentModelOption> {
        [
            ("default", "Default"),
            ("sonnet", "Claude Sonnet"),
            ("opus", "Claude Opus"),
            ("haiku", "Claude Haiku"),
        ]
        .into_iter()
        .map(|(id, name)| AgentModelOption {
            id: id.into(),
            name: name.into(),
            hint: None,
            supported_efforts: vec![
                "low".into(),
                "medium".into(),
                "high".into(),
                "xhigh".into(),
                "max".into(),
            ],
            default_effort: Some("high".into()),
            effort_in_slug: false,
            service_tiers: vec![],
            default_service_tier: None,
            orchestrator: None,
        })
        .collect()
    }
    fn permission_presets(&self) -> Vec<AgentPermissionOption> {
        [
            ("default", "Default", "Use Claude Code permission prompts."),
            (
                "acceptEdits",
                "Accept edits",
                "Automatically allow file edits.",
            ),
            ("plan", "Plan", "Plan without making changes."),
            (
                "bypassPermissions",
                "Bypass permissions",
                "Run without permission prompts.",
            ),
        ]
        .into_iter()
        .map(|(id, label, hint)| AgentPermissionOption {
            id: id.into(),
            label: label.into(),
            hint: hint.into(),
        })
        .collect()
    }
    fn default_permission_preset(&self) -> &'static str {
        "default"
    }
    fn slash_commands(&self) -> Vec<crate::models::SlashCommandItem> {
        [
            "compact",
            "clear",
            "help",
            "model",
            "permissions",
            "review",
            "init",
        ]
        .into_iter()
        .map(|n| crate::models::SlashCommandItem {
            name: format!("/{n}"),
            description: "Claude Code command".into(),
        })
        .collect()
    }
    fn custom_agents(&self) -> Vec<String> {
        custom_agents_in(default_claude_config_dir().as_deref(), None)
    }
    fn format_prompt_with_images(&self, prompt: &str, images: &[PathBuf]) -> String {
        let mut p = prompt.trim().to_string();
        if !images.is_empty() {
            p.push_str("\n\nAttached image files: ");
            p.push_str(
                &images
                    .iter()
                    .map(|x| x.to_string_lossy())
                    .collect::<Vec<_>>()
                    .join(", "),
            );
        }
        p
    }
    fn format_stream_input_line(&self, prompt: &str) -> Result<String, String> {
        serde_json::to_string(&serde_json::json!({
            "type": "user",
            "message": { "role": "user", "content": prompt }
        }))
        .map(|line| format!("{line}\n"))
        .map_err(|e| format!("Failed serializing Claude stream-json prompt: {e}"))
    }
    fn spawn_turn(&self, cli: &Path, req: &AgentTurnRequest<'_>) -> Result<Child, String> {
        let Some(config_dir) = req.account_home else {
            return Err("Could not determine the active NOVA Claude profile directory.".into());
        };
        if !probe_signed_in_at(cli, Some(config_dir)) {
            AUTH_PAUSED.store(true, Ordering::Relaxed);
            return Err(
                "This NOVA Claude profile is signed out. Sign in to the selected profile and retry."
                    .into(),
            );
        }
        clear_auth_pause();
        let (args, uses_stdin_stream) = build_claude_spawn_args(req);
        let mut c = silent_std_command(cli);
        c.env("CLAUDE_CONFIG_DIR", config_dir);
        c.current_dir(req.workspace_dir)
            .stdin(if uses_stdin_stream {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .args(&args);
        c.spawn()
            .map_err(|e| format!("Failed to start Claude Code: {e}"))
    }
    fn parse_stream_line(&self, line: &str) -> Option<AgentStreamEvent> {
        let v: Value = serde_json::from_str(line).ok()?;
        let t = v.get("type")?.as_str()?;
        match t {
            "system" if v.get("subtype").and_then(Value::as_str) == Some("init") => {
                Some(AgentStreamEvent::Init {
                    conversation_id: v
                        .get("session_id")
                        .and_then(Value::as_str)
                        .map(str::to_string),
                    model: v.get("model").and_then(Value::as_str).map(str::to_string),
                })
            }
            "stream_event" => {
                let e = v.get("event")?;
                match e.get("type")?.as_str()? {
                    "message_start" => {
                        let used = e.pointer("/message/usage").and_then(sum_claude_usage_tokens)?;
                        Some(AgentStreamEvent::UsageUpdate {
                            used_tokens: used,
                            window_tokens: Some(200_000),
                            cost_usd: None,
                        })
                    }
                    "message_delta" => {
                        let used = e.get("usage").and_then(sum_claude_usage_tokens)?;
                        Some(AgentStreamEvent::UsageUpdate {
                            used_tokens: used,
                            window_tokens: Some(200_000),
                            cost_usd: None,
                        })
                    }
                    "content_block_delta" => {
                        let d = e.get("delta")?;
                        match d.get("type")?.as_str()? {
                            "text_delta" => Some(AgentStreamEvent::TextDelta {
                                delta: d.get("text")?.as_str()?.into(),
                            }),
                            "thinking_delta" => Some(AgentStreamEvent::Reasoning {
                                text: d.get("thinking")?.as_str()?.into(),
                            }),
                            _ => None,
                        }
                    }
                    "content_block_start" => {
                        let b = e.get("content_block")?;
                        if b.get("type")?.as_str()? == "tool_use" {
                            let name = b.get("name")?.as_str()?;
                            let (verb, summary, file_path) =
                                claude_tool_summary(name, b.get("input"));
                            Some(AgentStreamEvent::ToolStarted {
                                call_id: b.get("id").and_then(Value::as_str).map(str::to_string),
                                tool_name: name.to_string(),
                                summary,
                                detail: None,
                                verb,
                                file_path,
                            })
                        } else {
                            None
                        }
                    }
                    _ => None,
                }
            }
            "assistant" => {
                if let Some(content) = v.pointer("/message/content").and_then(Value::as_array) {
                    if let Some(tool) = content
                        .iter()
                        .find(|b| b.get("type").and_then(Value::as_str) == Some("tool_use"))
                    {
                        if let Some(name) = tool.get("name").and_then(Value::as_str) {
                            let input = tool.get("input");
                            let (verb, summary, file_path) = claude_tool_summary(name, input);
                            if matches!(name, "Edit" | "Write") {
                                if let Some(inp) = input {
                                    if let Some(dp) = crate::risk::build_file_diff_preview(
                                        name,
                                        file_path.as_deref(),
                                        inp,
                                    ) {
                                        return Some(AgentStreamEvent::FileEdited {
                                            file_path: dp.file_path,
                                            added_lines: dp.added_lines,
                                            removed_lines: dp.removed_lines,
                                            unified_diff: dp.unified_diff,
                                        });
                                    }
                                }
                            }
                            return Some(AgentStreamEvent::ToolStarted {
                                call_id: tool.get("id").and_then(Value::as_str).map(str::to_string),
                                tool_name: name.to_string(),
                                summary,
                                detail: tool
                                    .pointer("/input/command")
                                    .and_then(Value::as_str)
                                    .map(str::to_string),
                                verb,
                                file_path,
                            });
                        }
                    }
                }
                Some(AgentStreamEvent::ResponseStarted)
            }
            "result" => {
                let err = v.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                let message = v.get("result").and_then(Value::as_str).map(str::to_string);
                if err
                    && message
                        .as_deref()
                        .unwrap_or("")
                        .to_ascii_lowercase()
                        .contains("not logged")
                {
                    AUTH_PAUSED.store(true, Ordering::Relaxed)
                }
                let used_tokens = v.get("usage").and_then(sum_claude_usage_tokens);
                let window_tokens = v
                    .get("modelUsage")
                    .and_then(Value::as_object)
                    .and_then(|models| {
                        models
                            .values()
                            .find_map(|m| m.get("contextWindow").and_then(Value::as_u64))
                    })
                    .or_else(|| used_tokens.map(|_| 200_000));
                let cost_usd = v.get("total_cost_usd").and_then(Value::as_f64);
                Some(AgentStreamEvent::TurnResult {
                    ok: !err,
                    response: message.clone(),
                    error: if err { message } else { None },
                    used_tokens,
                    window_tokens,
                    cost_usd,
                })
            }
            "user" => {
                let content = v.pointer("/message/content")?.as_array()?;
                let b = content
                    .iter()
                    .find(|x| x.get("type").and_then(Value::as_str) == Some("tool_result"))?;
                Some(AgentStreamEvent::ToolCompleted {
                    call_id: b
                        .get("tool_use_id")
                        .and_then(Value::as_str)
                        .map(str::to_string),
                    tool_name: "tool".into(),
                    summary: "Tool result".into(),
                    detail: b.get("content").and_then(Value::as_str).map(str::to_string),
                    status: if b.get("is_error").and_then(Value::as_bool).unwrap_or(false) {
                        "error"
                    } else {
                        "done"
                    }
                    .into(),
                    file_path: None,
                })
            }
            _ => None,
        }
    }
    fn parse_non_json_error(&self, line: &str) -> Option<String> {
        let s = line.trim();
        if s.is_empty() {
            return None;
        }
        if s.to_ascii_lowercase().contains("not logged")
            || s.to_ascii_lowercase().contains("authentication")
        {
            AUTH_PAUSED.store(true, Ordering::Relaxed)
        }
        Some(s.into())
    }
    fn read_usage<'a>(&'a self) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        self.read_usage_for_home(None)
    }
    fn read_usage_for_home<'a>(
        &'a self,
        config_dir: Option<PathBuf>,
    ) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        Box::pin(async move {
            let cli = resolve_cli_path().ok_or("Claude Code CLI was not found")?;
            let config_dir =
                config_dir.ok_or("Could not determine the active NOVA Claude profile directory")?;
            if !probe_signed_in_at(&cli, Some(&config_dir)) {
                return Err(
                    "This NOVA Claude profile is signed out. Sign in to refresh usage.".into(),
                );
            }
            Err(
                "Claude Code CLI does not expose account usage through a non-interactive command."
                    .into(),
            )
        })
    }
}

fn build_claude_spawn_args(req: &AgentTurnRequest<'_>) -> (Vec<String>, bool) {
    let uses_stdin_stream = req.persistent_stream && !req.fork_session;
    let mut args = vec![
        "-p".to_string(),
        "--output-format".to_string(),
        "stream-json".to_string(),
        "--verbose".to_string(),
        "--include-partial-messages".to_string(),
    ];
    if uses_stdin_stream {
        args.push("--input-format".to_string());
        args.push("stream-json".to_string());
    }
    if let Some(id) = req.resume_conversation_id.filter(|s| !s.trim().is_empty()) {
        args.push("--resume".to_string());
        args.push(id.to_string());
        if req.fork_session {
            args.push("--fork-session".to_string());
        }
    }
    if let Some(m) = req.model.filter(|s| !s.is_empty() && *s != "default") {
        args.push("--model".to_string());
        args.push(m.to_string());
    }
    if let Some(e) = req
        .effort
        .filter(|s| matches!(*s, "low" | "medium" | "high" | "xhigh" | "max"))
    {
        args.push("--effort".to_string());
        args.push(e.to_string());
    }
    if let Some(p) = req
        .permission_preset
        .filter(|s| matches!(*s, "default" | "acceptEdits" | "plan" | "bypassPermissions"))
    {
        args.push("--permission-mode".to_string());
        args.push(p.to_string());
    }
    if let Some(a) = req
        .custom_agent
        .or(req.orchestrator_executor)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        args.push("--agent".to_string());
        args.push(a.to_string());
    }
    if req.disable_slash_commands {
        args.push("--disable-slash-commands".to_string());
    }
    if let Some(schema) = req.json_schema.map(str::trim).filter(|s| !s.is_empty()) {
        args.push("--json-schema".to_string());
        args.push(schema.to_string());
    }
    args.push("--add-dir".to_string());
    args.push(req.workspace_dir.to_string_lossy().to_string());
    for extra in req.extra_dirs {
        let trimmed = extra.trim();
        if !trimmed.is_empty() {
            args.push("--add-dir".to_string());
            args.push(trimmed.to_string());
        }
    }
    if !uses_stdin_stream {
        args.push(req.prompt.to_string());
    }
    (args, uses_stdin_stream)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn provider_aliases_and_catalog() {
        assert_eq!(
            AgentProvider::parse(Some("claude_code")).unwrap(),
            AgentProvider::ClaudeCli
        );
        assert_eq!(CLAUDE_ADAPTER.list_models(None).len(), 4);
        assert_eq!(CLAUDE_ADAPTER.permission_presets().len(), 4);
    }
    #[test]
    fn claude_profile_ids_reject_reserved_and_path_like_values() {
        assert!(valid_profile_id("work-account-2"));
        for invalid in [
            "",
            "default",
            NOVA_DEFAULT_CLAUDE_PROFILE_ID,
            "../other",
            "a/b",
            "Upper",
        ] {
            assert!(
                !valid_profile_id(invalid),
                "accepted invalid profile id: {invalid}"
            );
        }
    }
    #[test]
    fn stream_json_fixtures_cover_text_thinking_tool_and_result() {
        let a = &CLAUDE_ADAPTER;
        assert!(matches!(
            a.parse_stream_line(
                r#"{"type":"system","subtype":"init","session_id":"s-1","model":"sonnet"}"#
            ),
            Some(AgentStreamEvent::Init { .. })
        ));
        assert!(
            matches!(a.parse_stream_line(r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello"}}}"#),Some(AgentStreamEvent::TextDelta{delta}) if delta=="Hello")
        );
        assert!(matches!(a.parse_stream_line(r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Reason"}}}"#),Some(AgentStreamEvent::Reasoning{..})));
        assert!(matches!(a.parse_stream_line(r#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"a"}}}}"#),Some(AgentStreamEvent::ToolStarted{..})));
        assert!(matches!(
            a.parse_stream_line(
                r#"{"type":"result","subtype":"success","is_error":false,"result":"OK"}"#
            ),
            Some(AgentStreamEvent::TurnResult { ok: true, .. })
        ));
    }
    #[test]
    fn signed_out_error_pauses_auth_probe() {
        clear_auth_pause();
        CLAUDE_ADAPTER.parse_non_json_error("Not logged in");
        assert!(is_auth_paused());
        clear_auth_pause();
    }
    #[test]
    fn extracts_oauth_url_and_summarizes_assistant_tool_use() {
        let auth_line = "Open your browser to https://claude.ai/oauth/authorize?code=true&client_id=abc)";
        assert_eq!(
            extract_claude_auth_url(auth_line).as_deref(),
            Some("https://claude.ai/oauth/authorize?code=true&client_id=abc")
        );
        assert_eq!(extract_claude_auth_url("plain status output"), None);

        let assistant_tool = r#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu-1","name":"Bash","input":{"command":"git status --short"}}]}}"#;
        match CLAUDE_ADAPTER.parse_stream_line(assistant_tool) {
            Some(AgentStreamEvent::ToolStarted {
                call_id,
                tool_name,
                summary,
                detail,
                verb,
                file_path,
            }) => {
                assert_eq!(call_id.as_deref(), Some("tu-1"));
                assert_eq!(tool_name, "Bash");
                assert_eq!(verb, "Ran");
                assert_eq!(summary, "git status --short");
                assert_eq!(detail.as_deref(), Some("git status --short"));
                assert_eq!(file_path, None);
            }
            other => panic!("expected ToolStarted, got {other:?}"),
        }
    }

    #[test]
    fn parses_claude_usage_cost_and_edit_diff_events() {
        let a = &CLAUDE_ADAPTER;

        let start = r#"{"type":"stream_event","event":{"type":"message_start","message":{"usage":{"input_tokens":1200,"cache_read_input_tokens":400,"cache_creation_input_tokens":100,"output_tokens":50}}}}"#;
        assert!(matches!(
            a.parse_stream_line(start),
            Some(AgentStreamEvent::UsageUpdate {
                used_tokens: 1750,
                window_tokens: Some(200_000),
                cost_usd: None,
            })
        ));

        let delta = r#"{"type":"stream_event","event":{"type":"message_delta","usage":{"input_tokens":1200,"output_tokens":200}}}"#;
        assert!(matches!(
            a.parse_stream_line(delta),
            Some(AgentStreamEvent::UsageUpdate {
                used_tokens: 1400,
                window_tokens: Some(200_000),
                cost_usd: None,
            })
        ));

        let result = r#"{"type":"result","subtype":"success","is_error":false,"result":"Done","total_cost_usd":0.0425,"usage":{"input_tokens":2000,"cache_read_input_tokens":500,"output_tokens":300},"modelUsage":{"claude-sonnet-4-6":{"contextWindow":1000000}}}"#;
        match a.parse_stream_line(result) {
            Some(AgentStreamEvent::TurnResult {
                ok: true,
                used_tokens: Some(2800),
                window_tokens: Some(1_000_000),
                cost_usd: Some(c),
                ..
            }) => assert!((c - 0.0425).abs() < 1e-6),
            other => panic!("expected TurnResult with telemetry, got {other:?}"),
        }

        let edit_tool = r#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu-edit","name":"Edit","input":{"file_path":"src/demo.ts","old_string":"const a = 1;","new_string":"const a = 2;\nconst b = 3;"}}]}}"#;
        match a.parse_stream_line(edit_tool) {
            Some(AgentStreamEvent::FileEdited {
                file_path,
                added_lines,
                removed_lines,
                unified_diff,
            }) => {
                assert_eq!(file_path, "src/demo.ts");
                assert_eq!(added_lines, 2);
                assert_eq!(removed_lines, 1);
                assert!(unified_diff.contains("+const a = 2;"));
            }
            other => panic!("expected FileEdited for Edit tool, got {other:?}"),
        }
    }

    #[test]
    fn claude_persistent_stream_formats_ndjson_and_spawn_args() {
        assert!(CLAUDE_ADAPTER.capabilities().persistent_stream);
        let ndjson = CLAUDE_ADAPTER.format_stream_input_line("hello").unwrap();
        let parsed: Value = serde_json::from_str(ndjson.trim()).unwrap();
        assert_eq!(parsed["type"], "user");
        assert_eq!(parsed["message"]["role"], "user");
        assert_eq!(parsed["message"]["content"], "hello");

        let ws = PathBuf::from(".");
        let warm_req = AgentTurnRequest {
            workspace_dir: &ws,
            resume_conversation_id: None,
            prompt: "warm prompt",
            model: Some("sonnet"),
            effort: Some("high"),
            permission_preset: Some("acceptEdits"),
            sandbox_mode: None,
            approval_policy: None,
            images: &[],
            persistent_stream: true,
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
        };
        let (warm_args, uses_stdin) = build_claude_spawn_args(&warm_req);
        assert!(uses_stdin);
        assert!(warm_args.windows(2).any(|w| w == ["--input-format", "stream-json"]));
        assert!(!warm_args.iter().any(|a| a == "warm prompt"));

        let fork_req = AgentTurnRequest {
            resume_conversation_id: Some("sess-1"),
            fork_session: true,
            ..warm_req
        };
        let (fork_args, fork_stdin) = build_claude_spawn_args(&fork_req);
        assert!(!fork_stdin);
        assert!(!fork_args.iter().any(|a| a == "--input-format"));
        assert!(fork_args.iter().any(|a| a == "--fork-session"));
        assert_eq!(fork_args.last().map(String::as_str), Some("warm prompt"));
    }
}
