use super::*;

pub(super) fn disabled_plugin_names() -> HashSet<String> {
    let mut disabled = HashSet::new();
    let cfg_path = gemini_root_dir().join("config").join("config.json");
    let Ok(raw) = fs::read_to_string(&cfg_path) else {
        return disabled;
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return disabled;
    };
    if let Some(map) = val.get("plugins").and_then(|v| v.as_object()) {
        for (name, obj) in map {
            if obj.get("enabled").and_then(|v| v.as_bool()) == Some(false) {
                disabled.insert(name.to_ascii_lowercase());
            }
        }
    }
    disabled
}

/// Scans installed builtin, user, and enabled plugin `SKILL.md` files so `/` autocomplete
/// has the complete command + skill catalog on boot before the first ACP turn runs.
pub fn preload_installed_agy_skills() -> Vec<SlashCommandItem> {
    let root = gemini_root_dir();
    let disabled = disabled_plugin_names();
    let mut discovered: Vec<SlashCommandItem> = Vec::new();

    // 1. Built-in skills
    collect_skills_in_dir(
        &root.join("antigravity").join("builtin").join("skills"),
        0,
        &mut discovered,
    );
    // 2. User global skills
    collect_skills_in_dir(&root.join("config").join("skills"), 0, &mut discovered);
    // 3. Enabled plugin skills
    let plugins_dir = root.join("config").join("plugins");
    if let Ok(entries) = fs::read_dir(&plugins_dir) {
        for entry in entries.flatten() {
            if !entry.file_type().is_ok_and(|ft| ft.is_dir()) {
                continue;
            }
            let plugin_name = entry.file_name().to_string_lossy().to_string();
            if disabled.contains(&plugin_name.to_ascii_lowercase()) {
                continue;
            }
            let skills_dir = entry.path().join("skills");
            if skills_dir.is_dir() {
                collect_skills_in_dir(&skills_dir, 0, &mut discovered);
            }
        }
    }

    // Deduplicate and sort alphabetically after built-in slash commands
    let mut seen: HashSet<String> = HashSet::new();
    let mut merged = agy::default_agy_slash_commands();
    for c in &merged {
        seen.insert(c.name.to_ascii_lowercase());
    }
    discovered.sort_by_key(|a| a.name.to_ascii_lowercase());
    for item in discovered {
        let key = item.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(item);
        }
    }
    merged
}

pub(super) fn read_user_mcp_servers() -> Vec<AgyMcpServerEntry> {
    let raw = fs::read_to_string(mcp_config_path()).unwrap_or_default();
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(map) = val.get("mcpServers").and_then(|v| v.as_object()) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for (name, cfg) in map {
        let disabled = cfg
            .get("disabled")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        let command = cfg
            .get("command")
            .and_then(|v| v.as_str())
            .map(str::to_string);
        let url = cfg
            .get("serverUrl")
            .or_else(|| cfg.get("url"))
            .and_then(|v| v.as_str())
            .map(str::to_string);
        let args = read_string_array(cfg, "args");
        let mut env_keys: Vec<String> = cfg
            .get("env")
            .and_then(|v| v.as_object())
            .map(|m| m.keys().cloned().collect())
            .unwrap_or_default();
        env_keys.sort();
        let mut header_keys: Vec<String> = cfg
            .get("headers")
            .and_then(|v| v.as_object())
            .map(|m| m.keys().cloned().collect())
            .unwrap_or_default();
        header_keys.sort();
        out.push(AgyMcpServerEntry {
            name: name.clone(),
            source: "user".to_string(),
            enabled: !disabled,
            command,
            url,
            args,
            env_keys,
            header_keys,
            managed_by_plugin: false,
        });
    }
    out.sort_by(|a, b| a.name.cmp(&b.name));
    out
}

pub(super) fn discover_plugin_rules(plugin_path: &str) -> Vec<String> {
    if plugin_path.trim().is_empty() {
        return Vec::new();
    }
    let rules_dir = Path::new(plugin_path).join("rules");
    let Ok(entries) = fs::read_dir(&rules_dir) else {
        return Vec::new();
    };
    let mut rules: Vec<String> = entries
        .flatten()
        .filter(|e| e.path().is_file())
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    rules.sort();
    rules
}

/// Discovers declared auth providers from `<plugin_path>/auth.json` without reading secrets/tokens.
pub fn discover_plugin_auth_providers(plugin_path: &str) -> Vec<AgyPluginAuthProvider> {
    let clean = plugin_path.trim();
    if clean.is_empty() {
        return Vec::new();
    }
    let auth_path = Path::new(clean).join("auth.json");
    let Ok(raw) = fs::read_to_string(&auth_path) else {
        return Vec::new();
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(providers) = val.get("providers").and_then(|v| v.as_object()) else {
        return Vec::new();
    };
    let mut out: Vec<AgyPluginAuthProvider> = providers
        .iter()
        .map(|(provider, cfg)| {
            let auth_type = cfg
                .get("type")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or("oauth2")
                .to_string();
            let clis = read_string_array(cfg, "clis");
            let domains = read_string_array(cfg, "domains");
            AgyPluginAuthProvider {
                provider: provider.clone(),
                auth_type,
                clis,
                domains,
            }
        })
        .collect();
    out.sort_by(|a, b| a.provider.cmp(&b.provider));
    out
}

pub fn parse_agy_plugins_json(raw: &str) -> Vec<AgyPluginEntry> {
    let Ok(arr) = serde_json::from_str::<Vec<Value>>(raw) else {
        return Vec::new();
    };
    arr.into_iter()
        .filter_map(|item| {
            let name = item.get("name").and_then(|v| v.as_str())?.to_string();
            let enabled = item
                .get("enabled")
                .and_then(|v| v.as_bool())
                .unwrap_or(true);
            let version = item
                .get("version")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            let source = item
                .get("source")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            let path = item
                .get("path")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            let is_builtin = path.to_ascii_lowercase().contains("\\builtin\\")
                || path.to_ascii_lowercase().contains("/builtin/");
            let rules = discover_plugin_rules(&path);
            let auth_providers = discover_plugin_auth_providers(&path);
            let str_list = |key: &str| -> Vec<String> {
                item.get(key)
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|s| s.as_str().map(str::to_string))
                            .collect()
                    })
                    .unwrap_or_default()
            };
            Some(AgyPluginEntry {
                name,
                enabled,
                version,
                source,
                path,
                is_builtin,
                skills: str_list("skills"),
                mcp_servers: str_list("mcpServers"),
                agents: str_list("agents"),
                rules,
                auth_providers,
            })
        })
        .collect()
}

pub fn read_agy_sidecars() -> Vec<AgySidecarEntry> {
    let raw = fs::read_to_string(agy_shared_config_path()).unwrap_or_default();
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(map) = val.get("sidecars").and_then(|v| v.as_object()) else {
        return Vec::new();
    };
    let mut out: Vec<AgySidecarEntry> = map
        .iter()
        .map(|(id, cfg)| {
            let plugin = id.split('/').next().unwrap_or(id.as_str()).to_string();
            let project_id = cfg
                .get("projectId")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let schema_version = cfg.get("schemaVersion").and_then(Value::as_u64);
            AgySidecarEntry {
                id: id.clone(),
                plugin,
                project_id,
                schema_version,
            }
        })
        .collect();
    out.sort_by(|a, b| a.id.cmp(&b.id));
    out
}

pub fn read_agy_hook_groups_from_path(hooks_path: &Path) -> Vec<AgyHookGroupEntry> {
    let raw = fs::read_to_string(hooks_path).unwrap_or_default();
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(map) = val.as_object() else {
        return Vec::new();
    };
    let mut out: Vec<AgyHookGroupEntry> = map
        .iter()
        .filter_map(|(name, cfg)| {
            let obj = cfg.as_object()?;
            let enabled = obj.get("enabled").and_then(Value::as_bool).unwrap_or(true);
            let mut events: Vec<String> = obj
                .keys()
                .filter(|k| k.as_str() != "enabled")
                .cloned()
                .collect();
            events.sort();
            Some(AgyHookGroupEntry {
                name: name.clone(),
                enabled,
                events,
                is_nova: name == "nova",
            })
        })
        .collect();
    out.sort_by(|a, b| match (a.is_nova, b.is_nova) {
        (true, false) => std::cmp::Ordering::Less,
        (false, true) => std::cmp::Ordering::Greater,
        _ => a
            .name
            .to_ascii_lowercase()
            .cmp(&b.name.to_ascii_lowercase()),
    });
    out
}

pub fn read_agy_hook_groups() -> Vec<AgyHookGroupEntry> {
    read_agy_hook_groups_from_path(&crate::agy_hooks::antigravity_hooks_json_path())
}

pub fn toggle_agy_hook_group(
    group_name: &str,
    enabled: bool,
) -> Result<Vec<AgyHookGroupEntry>, String> {
    let clean = group_name.trim();
    if clean.is_empty() || clean.chars().any(|c| c.is_control()) {
        return Err("Hook group name cannot be empty".into());
    }
    let hooks_path = crate::agy_hooks::antigravity_hooks_json_path();
    let raw =
        fs::read_to_string(&hooks_path).map_err(|e| format!("Failed reading hooks.json: {e}"))?;
    let mut root: Map<String, Value> = serde_json::from_str::<Value>(&raw)
        .map_err(|e| format!("Malformed hooks.json: {e}"))?
        .as_object()
        .cloned()
        .ok_or_else(|| "hooks.json root must be a JSON object".to_string())?;
    let Some(group_val) = root.get_mut(clean).and_then(|v| v.as_object_mut()) else {
        return Err(format!("Hook group '{clean}' not found in hooks.json"));
    };
    group_val.insert("enabled".to_string(), Value::Bool(enabled));
    write_dated_json_backup(&hooks_path, 5);
    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing hooks.json: {e}"))?;
    crate::fs_utils::atomic_write_text(&hooks_path, &format!("{serialized}\n"))?;
    Ok(read_agy_hook_groups())
}

/// Enables or disables a plugin via `agy.exe plugin enable|disable <name>` and refreshes skills.
pub async fn toggle_agy_plugin(
    name: &str,
    enable: bool,
    workspace_path: Option<&str>,
) -> Result<AgyAdminOverview, String> {
    let clean = name.trim();
    if clean.is_empty() || clean.contains([' ', ';', '&', '|']) {
        return Err("Invalid plugin name".into());
    }
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let sub = if enable { "enable" } else { "disable" };
    let _ = run_agy_subcommand(&cli, &["plugin", sub, clean], 15).await?;

    if let Ok(preloaded) = tokio::task::spawn_blocking(preload_installed_agy_skills).await {
        agy::replace_live_commands(preloaded);
    }
    Ok(inspect_agy_admin_overview(workspace_path).await)
}

/// Installs, uninstalls, imports, or validates AGY plugins via `agy.exe plugin ...`.
pub async fn manage_agy_plugin_with_marketplace(
    action: &str,
    target: &str,
    marketplace: Option<&str>,
    workspace_path: Option<&str>,
) -> Result<(String, AgyAdminOverview), String> {
    let clean = target.trim();
    if clean.is_empty() || clean.chars().any(|c| c.is_control()) || clean.contains([';', '&', '|'])
    {
        return Err("Invalid plugin target".into());
    }
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let output = match action {
        "install" => run_agy_subcommand(&cli, &["plugin", "install", clean], 45).await?,
        "uninstall" => {
            if clean.contains(' ') {
                return Err("Invalid plugin name".into());
            }
            run_agy_subcommand(&cli, &["plugin", "uninstall", clean], 20).await?
        }
        "import" => {
            if !matches!(clean, "gemini" | "claude") {
                return Err("Import source must be `claude` or `gemini`".into());
            }
            run_agy_subcommand(&cli, &["plugin", "import", clean], 30).await?
        }
        "validate" => {
            run_agy_subcommand(&cli, &["plugin", "validate", clean, "--json"], 20).await?
        }
        "link" => {
            let mp = marketplace
                .map(str::trim)
                .filter(|s| {
                    !s.is_empty()
                        && !s.chars().any(|c| c.is_control())
                        && !s.contains([';', '&', '|'])
                })
                .ok_or_else(|| "Marketplace name is required to link a plugin".to_string())?;
            run_agy_subcommand(&cli, &["plugin", "link", mp, clean], 20).await?
        }
        other => return Err(format!("Unsupported plugin action: {other}")),
    };

    if let Ok(preloaded) = tokio::task::spawn_blocking(preload_installed_agy_skills).await {
        agy::replace_live_commands(preloaded);
    }
    let overview = inspect_agy_admin_overview(workspace_path).await;
    Ok((output, overview))
}

/// Builds exact CLI args for `agy.exe mcp add` with `--type`, `--header`, and `--env` before `<name>`.
pub fn build_agy_mcp_add_args(
    name: &str,
    target: &str,
    args: &[String],
    env_vars: &[String],
    headers: &[String],
) -> Result<Vec<String>, String> {
    let clean = name.trim();
    if clean.is_empty() || clean.contains([' ', ';', '&', '|']) {
        return Err("Invalid MCP server name".into());
    }
    let clean_target = target.trim();
    if clean_target.is_empty() {
        return Err("Command or URL is required to add an MCP server".into());
    }

    let is_http = clean_target.starts_with("http://") || clean_target.starts_with("https://");
    let mut cli_args: Vec<String> = vec![
        "mcp".into(),
        "add".into(),
        "--type".into(),
        if is_http { "http" } else { "stdio" }.into(),
    ];

    for h in headers {
        let trimmed = h.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.chars().any(|c| c.is_control()) {
            return Err("HTTP header contains invalid control characters".into());
        }
        let Some((k, _)) = trimmed.split_once(':') else {
            return Err(format!(
                "Invalid HTTP header '{trimmed}' (expected Key: Value)"
            ));
        };
        if k.trim().is_empty() {
            return Err(format!(
                "Invalid HTTP header '{trimmed}' (missing header name)"
            ));
        }
        cli_args.push("--header".into());
        cli_args.push(trimmed.to_string());
    }

    for e in env_vars {
        let trimmed = e.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.chars().any(|c| c.is_control()) {
            return Err("Environment variable contains invalid control characters".into());
        }
        let Some((k, _)) = trimmed.split_once('=') else {
            return Err(format!(
                "Invalid env entry '{trimmed}' (expected KEY=VALUE)"
            ));
        };
        if k.trim().is_empty() {
            return Err(format!("Invalid env entry '{trimmed}' (missing key name)"));
        }
        cli_args.push("--env".into());
        cli_args.push(trimmed.to_string());
    }

    cli_args.push(clean.to_string());
    if is_http {
        cli_args.push(clean_target.to_string());
    } else {
        cli_args.push("--".into());
        cli_args.push(clean_target.to_string());
        for a in args {
            if !a.trim().is_empty() {
                cli_args.push(a.clone());
            }
        }
    }
    Ok(cli_args)
}

/// Manages a user MCP server via `agy.exe mcp enable|disable|remove|add`.
pub async fn manage_agy_mcp(
    action: &str,
    name: &str,
    command_or_url: Option<&str>,
    args: &[String],
    env_vars: &[String],
    headers: &[String],
    workspace_path: Option<&str>,
) -> Result<AgyAdminOverview, String> {
    let clean = name.trim();
    if clean.is_empty() || clean.contains([' ', ';', '&', '|']) {
        return Err("Invalid MCP server name".into());
    }
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    match action {
        "enable" | "disable" | "remove" => {
            let _ = run_agy_subcommand(&cli, &["mcp", action, clean], 15).await?;
        }
        "add" => {
            let target = command_or_url.unwrap_or_default();
            let cli_args = build_agy_mcp_add_args(clean, target, args, env_vars, headers)?;
            let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
            let _ = run_agy_subcommand(&cli, &refs, 15).await?;
        }
        other => return Err(format!("Unsupported MCP action: {other}")),
    }

    Ok(inspect_agy_admin_overview(workspace_path).await)
}
