use super::*;

pub(super) const NOVA_DEFAULT_CODEX_PROFILE_ID: &str = "__nova-default";

pub fn default_codex_home() -> Option<PathBuf> {
    ensure_nova_default_codex_home().ok()
}

pub fn ensure_nova_default_codex_home() -> Result<PathBuf, String> {
    ensure_codex_profile_dir(NOVA_DEFAULT_CODEX_PROFILE_ID)
}

pub(super) fn codex_tier_cache() -> &'static Mutex<Option<String>> {
    static TIER: OnceLock<Mutex<Option<String>>> = OnceLock::new();
    TIER.get_or_init(|| Mutex::new(None))
}

pub(super) fn cached_account_tier() -> Option<String> {
    let state_path = crate::fs_utils::nova_data_dir().join("state.json");
    if let Ok(raw) = std::fs::read_to_string(state_path) {
        if let Ok(state) = serde_json::from_str::<Value>(&raw) {
            let config = state.pointer("/settings/agentConfigs/codex_cli");
            if let Some(active) = config
                .and_then(|v| v.get("activeAccountId"))
                .and_then(Value::as_str)
            {
                if active != "default" {
                    return config
                        .and_then(|v| v.get("accounts"))
                        .and_then(Value::as_array)
                        .and_then(|accounts| {
                            accounts
                                .iter()
                                .find(|a| a.get("id").and_then(Value::as_str) == Some(active))
                        })
                        .and_then(|account| account.get("planType"))
                        .and_then(Value::as_str)
                        .and_then(|tier| format_plan_type(Some(tier)));
                }
            }
        }
    }
    codex_tier_cache().lock().ok()?.clone()
}

pub fn set_cached_account_tier(tier: Option<String>) -> bool {
    if let Ok(mut cached) = codex_tier_cache().lock() {
        if *cached == tier {
            return false;
        }
        *cached = tier;
        return true;
    }
    false
}

pub(super) struct CodexAccountsUsageCache {
    pub(super) fetched_at: Option<std::time::Instant>,
    pub(super) entries: Vec<AgentAccountUsageEntry>,
}

pub(super) fn accounts_usage_cache() -> &'static Mutex<CodexAccountsUsageCache> {
    static CACHE: OnceLock<Mutex<CodexAccountsUsageCache>> = OnceLock::new();
    CACHE.get_or_init(|| {
        Mutex::new(CodexAccountsUsageCache {
            fetched_at: None,
            entries: Vec::new(),
        })
    })
}

pub fn clear_accounts_usage_cache() {
    set_cached_account_tier(None);
    if let Ok(mut g) = accounts_usage_cache().lock() {
        g.fetched_at = None;
        g.entries.clear();
    }
}

pub fn logout_codex_profile(codex_home: Option<&Path>) -> Result<(), String> {
    let cli = resolve_cli_path().ok_or_else(|| "Codex CLI was not found.".to_string())?;
    let mut command = silent_std_command(cli);
    command.arg("logout");
    if let Some(home) = codex_home {
        command.env("CODEX_HOME", home);
    }
    let output = command
        .output()
        .map_err(|e| format!("Could not sign out of Codex: {e}"))?;
    clear_accounts_usage_cache();
    crate::agents::clear_usage_cache(AgentProvider::CodexCli);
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
            "Codex sign-out did not succeed.".to_string()
        })
    }
}

pub fn nova_codex_profiles_root() -> Result<PathBuf, String> {
    profiles_root("codex")
}

pub(super) fn is_valid_profile_id(id: &str) -> bool {
    profiles::is_valid_profile_id(id, NOVA_DEFAULT_CODEX_PROFILE_ID)
}

pub fn slugify_profile_id(label: &str, existing: &[AgentAccountProfile]) -> String {
    let mut base = String::new();
    let mut prev_dash = false;
    for ch in label.trim().chars() {
        if ch.is_ascii_alphanumeric() {
            base.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !prev_dash && !base.is_empty() {
            base.push('-');
            prev_dash = true;
        }
        if base.len() >= 28 {
            break;
        }
    }
    let base = base.trim_matches('-').to_string();
    let base = if base.is_empty() || base == "default" {
        "account".to_string()
    } else {
        base
    };

    let mut candidate = base.clone();
    let mut suffix = 2usize;
    while candidate == "default" || existing.iter().any(|p| p.id == candidate) {
        candidate = format!("{base}-{suffix}");
        suffix += 1;
    }
    candidate
}

pub fn ensure_codex_profile_dir(profile_id: &str) -> Result<PathBuf, String> {
    if profile_id != NOVA_DEFAULT_CODEX_PROFILE_ID && !is_valid_profile_id(profile_id) {
        return Err("Invalid Codex profile ID.".to_string());
    }
    let root = nova_codex_profiles_root()?;
    let dir = root.join(profile_id);
    std::fs::create_dir_all(&dir)
        .map_err(|e| format!("Could not create Codex profile directory: {e}"))?;

    let config_path = dir.join("config.toml");
    let existing = std::fs::read_to_string(&config_path).unwrap_or_default();
    let mut config = existing.parse::<toml_edit::Document>().map_err(|e| {
        format!("Could not initialize profile config.toml because it is invalid TOML: {e}")
    })?;
    if config
        .get("cli_auth_credentials_store")
        .and_then(|item| item.as_str())
        != Some("file")
    {
        config["cli_auth_credentials_store"] = toml_edit::value("file");
        std::fs::write(&config_path, config.to_string())
            .map_err(|e| format!("Could not initialize profile config.toml: {e}"))?;
    }
    Ok(dir)
}

pub fn resolve_codex_profile_home(
    settings: &NovaSettings,
    account_id: Option<&str>,
) -> Option<PathBuf> {
    let id = account_id.map(str::trim).filter(|s| !s.is_empty());
    if id.is_none() || id == Some("default") {
        return default_codex_home();
    }
    let id = id?;
    if !is_valid_profile_id(id) {
        return None;
    }
    let cfg = settings.agent_configs.get("codex_cli")?;
    let profile = cfg.accounts.iter().find(|p| p.id == id)?;
    let root = nova_codex_profiles_root().ok()?;
    let candidate = profile
        .codex_home
        .as_deref()
        .map(PathBuf::from)
        .unwrap_or_else(|| root.join(&profile.id));
    if candidate.parent() == Some(root.as_path()) {
        Some(candidate)
    } else {
        Some(root.join(&profile.id))
    }
}

pub fn resolve_active_codex_home(settings: &NovaSettings) -> Option<PathBuf> {
    let active_id = settings
        .agent_configs
        .get("codex_cli")
        .and_then(|config| config.active_account_id.as_deref());
    resolve_codex_profile_home(settings, active_id)
}

pub fn remove_codex_profile_dir(profile_id: &str) -> Result<(), String> {
    if !is_valid_profile_id(profile_id) || profile_id == NOVA_DEFAULT_CODEX_PROFILE_ID {
        return Err("Cannot delete the default Codex profile.".to_string());
    }
    let root = nova_codex_profiles_root()?;
    let target = root.join(profile_id);
    if target.parent() != Some(root.as_path()) {
        return Err("Invalid profile directory path.".to_string());
    }
    if target.exists() {
        std::fs::remove_dir_all(&target)
            .map_err(|e| format!("Could not remove profile directory: {e}"))?;
    }
    Ok(())
}

pub(super) fn format_plan_type(raw: Option<&str>) -> Option<String> {
    let trimmed = raw?.trim();
    if trimmed.is_empty() {
        return None;
    }
    let formatted = match trimmed.to_ascii_lowercase().as_str() {
        "plus" => "Plus".to_string(),
        "pro" => "Pro".to_string(),
        "team" => "Team".to_string(),
        "enterprise" => "Enterprise".to_string(),
        "free" => "Free".to_string(),
        "edu" => "Edu".to_string(),
        other => {
            let mut chars = other.chars();
            let first = chars.next()?;
            format!("{}{}", first.to_ascii_uppercase(), chars.as_str())
        }
    };
    Some(formatted)
}

pub async fn probe_codex_account_and_usage(codex_home: Option<PathBuf>) -> CodexAccountProbe {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

    let now_iso = chrono::Utc::now().to_rfc3339();
    let empty_err = |msg: String| CodexAccountProbe {
        signed_in: false,
        email: None,
        plan_type: None,
        workspace_name: None,
        usage: None,
        error: Some(msg),
        updated_at: chrono::Utc::now().to_rfc3339(),
    };

    let Some(cli) = resolve_cli_path() else {
        return empty_err("Codex CLI was not found.".to_string());
    };

    let mut command = silent_tokio_command(cli);
    command
        .args(["app-server", "--stdio"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    if let Some(ref home) = codex_home {
        command.env("CODEX_HOME", home);
    }

    let mut server = match command.spawn() {
        Ok(child) => child,
        Err(error) => return empty_err(format!("Could not start Codex app-server: {error}")),
    };
    let Some(mut stdin) = server.stdin.take() else {
        return empty_err("Codex app-server stdin unavailable.".to_string());
    };
    let Some(stdout) = server.stdout.take() else {
        return empty_err("Codex app-server stdout unavailable.".to_string());
    };
    let mut lines = BufReader::new(stdout).lines();

    let probe_fut = async {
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
            let Ok(message) = serde_json::from_str::<Value>(&line) else {
                continue;
            };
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
            return Err("Codex app-server closed before initialization completed.".to_string());
        }

        stdin
            .write_all(b"{\"method\":\"initialized\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin
            .write_all(b"{\"id\":2,\"method\":\"account/read\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin
            .write_all(b"{\"id\":3,\"method\":\"account/rateLimits/read\",\"params\":{}}\n")
            .await
            .map_err(|error| error.to_string())?;
        stdin.flush().await.map_err(|error| error.to_string())?;

        let mut got_account = false;
        let mut got_limits = false;
        let mut signed_in = false;
        let mut email: Option<String> = None;
        let mut plan_type: Option<String> = None;
        let mut workspace_name: Option<String> = None;
        let mut usage: Option<AgentUsageSnapshot> = None;
        let mut limits_error: Option<String> = None;

        while let Some(line) = lines.next_line().await.map_err(|error| error.to_string())? {
            let Ok(message) = serde_json::from_str::<Value>(&line) else {
                continue;
            };
            match message.get("id").and_then(Value::as_i64) {
                Some(2) => {
                    got_account = true;
                    if let Some(account) =
                        message.pointer("/result/account").filter(|v| v.is_object())
                    {
                        signed_in = true;
                        email = account
                            .get("email")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string);
                        plan_type = format_plan_type(
                            account
                                .get("planType")
                                .and_then(Value::as_str)
                                .or_else(|| account.get("type").and_then(Value::as_str)),
                        );
                        workspace_name = account
                            .get("workspaceName")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string);
                    }
                }
                Some(3) => {
                    got_limits = true;
                    if let Some(error) = message.get("error") {
                        limits_error = Some(
                            error
                                .get("message")
                                .and_then(Value::as_str)
                                .unwrap_or("Codex usage request failed.")
                                .to_string(),
                        );
                    } else if let Some(result) = message.get("result") {
                        if plan_type.is_none() {
                            plan_type = format_plan_type(
                                result
                                    .pointer("/rateLimits/planType")
                                    .and_then(Value::as_str),
                            );
                        }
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
                        if !windows.is_empty() {
                            signed_in = true;
                            usage = Some(AgentUsageSnapshot {
                                provider: AgentProvider::CodexCli,
                                windows,
                                updated_at: chrono::Utc::now().to_rfc3339(),
                            });
                        }
                    }
                }
                _ => {}
            }
            if got_account && got_limits {
                break;
            }
        }

        let final_error = if !signed_in || usage.is_some() {
            None
        } else {
            limits_error.or_else(|| {
                Some("Codex did not return account rate-limit windows for this login.".to_string())
            })
        };

        Ok(CodexAccountProbe {
            signed_in,
            email,
            plan_type,
            workspace_name,
            usage,
            error: final_error,
            updated_at: now_iso,
        })
    };

    match tokio::time::timeout(Duration::from_secs(16), probe_fut).await {
        Ok(Ok(probe)) => probe,
        Ok(Err(msg)) => empty_err(msg),
        Err(_) => empty_err("Codex usage request timed out.".to_string()),
    }
}

pub async fn read_all_codex_accounts_usage(
    settings: &NovaSettings,
    force: bool,
) -> Vec<AgentAccountUsageEntry> {
    let cfg = settings.agent_configs.get("codex_cli");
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
        default_codex_home(),
        true,
    ));
    if let Some(cfg) = cfg {
        for profile in &cfg.accounts {
            if let Some(home) = resolve_codex_profile_home(settings, Some(&profile.id)) {
                targets.push((profile.id.clone(), profile.label.clone(), Some(home), false));
            }
        }
    }

    if !force {
        if let Ok(g) = accounts_usage_cache().lock() {
            if let Some(ts) = g.fetched_at {
                if ts.elapsed() < Duration::from_secs(45) && !g.entries.is_empty() {
                    let cached_ids: Vec<&str> =
                        g.entries.iter().map(|e| e.id.as_str()).collect();
                    let target_ids: Vec<&str> =
                        targets.iter().map(|(id, _, _, _)| id.as_str()).collect();
                    if cached_ids == target_ids {
                        let mut entries = g.entries.clone();
                        for entry in &mut entries {
                            entry.is_active = entry.id == active_id;
                        }
                        return entries;
                    }
                }
            }
        }
    }

    let futs = targets.into_iter().map(|(id, label, home, is_default)| {
        let active_id = active_id.clone();
        async move {
            let probe = probe_codex_account_and_usage(home).await;
            AgentAccountUsageEntry {
                is_active: id == active_id,
                id,
                label,
                is_default,
                signed_in: probe.signed_in,
                email: probe.email,
                plan_type: probe.plan_type,
                workspace_name: probe.workspace_name,
                usage: probe.usage,
                error: probe.error,
                updated_at: probe.updated_at,
            }
        }
    });

    let entries = futures_util::future::join_all(futs).await;
    if let Ok(mut g) = accounts_usage_cache().lock() {
        g.fetched_at = Some(std::time::Instant::now());
        g.entries = entries.clone();
    }
    entries
}

pub(super) static CODEX_LOGIN: CliLogin = CliLogin::new(
    "Codex",
    AgentProvider::CodexCli,
    extract_openai_auth_url,
    || {},
);

pub fn get_codex_login_status() -> CodexLoginStatus {
    CODEX_LOGIN.status()
}

pub fn cancel_codex_profile_login() -> bool {
    CODEX_LOGIN.cancel()
}

pub async fn start_codex_profile_login(
    account_id: String,
    codex_home: Option<PathBuf>,
) -> Result<CodexLoginStatus, String> {
    let cli = resolve_cli_path().ok_or_else(|| "Codex CLI was not found.".to_string())?;
    let mut command = silent_tokio_command(cli);
    command.arg("login");
    if let Some(ref home) = codex_home {
        command
            .args(["-c", "cli_auth_credentials_store=\"file\""])
            .env("CODEX_HOME", home);
    }
    CODEX_LOGIN.start(command, account_id).await
}
