//! Antigravity CLI (`agy.exe`) Workspace Admin & Customization Bridge.
//!
//! Owns:
//! - Boot-time skill preloading (`SKILL.md` frontmatter from builtin, user, and enabled plugins)
//!   so `/` autocomplete exposes all ~124 real commands & skills immediately before Turn 1
//! - Custom agent discovery (`agy agents`) & CLI version / update (`agy --version`, `agy update`)
//! - Native `~/.gemini/antigravity-cli/settings.json` `permissions.{allow,ask,deny}` editor
//! - Plugin list & enable/disable (`agy plugin list --json`, `agy plugin enable|disable`)
//! - MCP server inspection & management (`~/.gemini/config/mcp_config.json`, plugin MCPs, `agy mcp`)

use crate::agents::acp::{AcpClient, AcpLaunchConfig};
use crate::agents::{agy, silent_tokio_command};
use crate::models::{
    AgyAdminOverview, AgyCliPermissionsConfig, AgyMcpServerEntry, AgyPluginEntry, SlashCommandItem,
};
use crate::system_tools::{kill_owned_child_tree, open_url_or_path};
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{OnceLock, RwLock};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::{mpsc, Mutex as AsyncMutex};

fn gemini_root_dir() -> PathBuf {
    let home = env::var_os("USERPROFILE")
        .or_else(|| env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join(".gemini")
}

pub fn agy_cli_settings_path() -> PathBuf {
    gemini_root_dir()
        .join("antigravity-cli")
        .join("settings.json")
}

fn mcp_config_path() -> PathBuf {
    gemini_root_dir().join("config").join("mcp_config.json")
}

fn cached_cli_version_store() -> &'static RwLock<Option<String>> {
    static STORE: OnceLock<RwLock<Option<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(None))
}

fn cached_custom_agents_store() -> &'static RwLock<Vec<String>> {
    static STORE: OnceLock<RwLock<Vec<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(Vec::new()))
}

fn cached_account_tier_store() -> &'static RwLock<Option<String>> {
    static STORE: OnceLock<RwLock<Option<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(None))
}

pub fn cached_cli_version() -> Option<String> {
    cached_cli_version_store().read().ok().and_then(|g| g.clone())
}

pub fn cached_custom_agents() -> Vec<String> {
    cached_custom_agents_store()
        .read()
        .map(|g| g.clone())
        .unwrap_or_default()
}

pub fn cached_account_tier() -> Option<String> {
    cached_account_tier_store().read().ok().and_then(|g| g.clone())
}

pub fn set_cached_account_tier(tier: Option<String>) {
    if let Some(clean) = tier.map(|s| s.trim().to_string()).filter(|s| !s.is_empty()) {
        if let Ok(mut g) = cached_account_tier_store().write() {
            *g = Some(clean);
        }
    }
}

pub fn clear_cached_account_tier() {
    if let Ok(mut g) = cached_account_tier_store().write() {
        *g = None;
    }
}

/// Parses `name:` and `description:` from YAML frontmatter of a `SKILL.md` file.
pub fn parse_skill_md_frontmatter(raw: &str) -> Option<(String, String)> {
    let trimmed = raw.trim_start_matches('\u{feff}').trim_start();
    if !trimmed.starts_with("---") {
        return None;
    }
    let after_first = &trimmed[3..];
    let end_idx = after_first.find("\n---").or_else(|| after_first.find("\r\n---"))?;
    let fm = &after_first[..end_idx];

    let mut name: Option<String> = None;
    let mut desc: Option<String> = None;

    for raw_line in fm.lines() {
        let line = raw_line.trim();
        if let Some(rest) = line.strip_prefix("name:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if !v.is_empty() {
                name = Some(v.to_string());
            }
        } else if let Some(rest) = line.strip_prefix("description:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if !v.is_empty() && v != ">" && v != "|" {
                desc = Some(v.to_string());
            }
        }
    }
    Some((name?, desc.unwrap_or_default()))
}

fn collect_skills_in_dir(dir: &Path, depth: usize, out: &mut Vec<SlashCommandItem>) {
    if depth > 4 || !dir.is_dir() {
        return;
    }
    let skill_md = dir.join("SKILL.md");
    if skill_md.is_file() {
        if let Ok(raw) = fs::read_to_string(&skill_md) {
            if let Some((name, description)) = parse_skill_md_frontmatter(&raw) {
                out.push(SlashCommandItem { name, description });
            }
        }
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_type().is_ok_and(|ft| ft.is_dir()) {
            collect_skills_in_dir(&entry.path(), depth + 1, out);
        }
    }
}

fn disabled_plugin_names() -> HashSet<String> {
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
    collect_skills_in_dir(&root.join("antigravity").join("builtin").join("skills"), 0, &mut discovered);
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
    discovered.sort_by(|a, b| a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()));
    for item in discovered {
        let key = item.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(item);
        }
    }
    merged
}

/// Refreshes boot-time AGY CLI metadata (version, custom agents, and preloaded skills).
pub async fn warm_agy_cli_metadata_async() -> bool {
    let mut changed = false;

    // Preload skills on a blocking thread so boot stays instant
    if let Ok(preloaded) = tokio::task::spawn_blocking(preload_installed_agy_skills).await {
        if agy::seed_preloaded_commands_if_empty(preloaded) {
            changed = true;
        }
    }

    let Some(cli) = agy::resolve_cli_path() else {
        return changed;
    };

    // Fetch `agy --version`
    if let Ok(out) = run_agy_subcommand(&cli, &["--version"], 8).await {
        let ver = out.lines().next().unwrap_or("").trim().to_string();
        if !ver.is_empty() {
            if let Ok(mut g) = cached_cli_version_store().write() {
                if g.as_deref() != Some(ver.as_str()) {
                    *g = Some(ver);
                    changed = true;
                }
            }
        }
    }

    // Fetch `agy agents`
    if let Ok(out) = run_agy_subcommand(&cli, &["agents"], 10).await {
        let agents: Vec<String> = out
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
            .map(str::to_string)
            .collect();
        if let Ok(mut g) = cached_custom_agents_store().write() {
            if *g != agents {
                *g = agents;
                changed = true;
            }
        }
    }

    // Probe live account tier (e.g. "Google AI Pro") via fast ephemeral ACP auth (~300ms)
    if cached_account_tier().is_none() && probe_agy_account_tier().await.is_some() {
        changed = true;
    }

    changed
}

/// Probes the active Antigravity CLI account tier (e.g. `"Google AI Pro"`) using a fast
/// ephemeral `agy acp --stdio` `initialize` + `authenticate` handshake, then cleans up.
pub async fn probe_agy_account_tier() -> Option<String> {
    if !agy::has_agy_auth_credential() {
        return None;
    }
    let cli = agy::resolve_cli_path()?;
    let cwd_dir = env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let launch = AcpLaunchConfig {
        program: cli,
        args: vec!["acp".into(), "--stdio".into()],
        workspace_dir: cwd_dir,
        auth_method_id: Some("oauth-personal".into()),
        resume_session_id: None,
        bypass_permissions: false,
    };
    let (client, _rx) = AcpClient::spawn(&launch).ok()?;
    let pid = client.pid();

    let _ = client
        .call(
            "initialize",
            json!({
                "protocolVersion": 1,
                "clientCapabilities": {
                    "fs": { "readTextFile": false, "writeTextFile": false },
                    "terminal": false
                },
                "clientInfo": { "name": "NOVA", "version": env!("CARGO_PKG_VERSION") }
            }),
            Duration::from_secs(12),
        )
        .await;

    let tier = match client
        .call(
            "authenticate",
            json!({ "methodId": "oauth-personal" }),
            Duration::from_secs(12),
        )
        .await
    {
        Ok(auth_res) => auth_res
            .pointer("/_meta/antigravity/tier/name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string),
        Err(_) => None,
    };

    let _ = kill_owned_child_tree(pid);
    if tier.is_some() {
        set_cached_account_tier(tier.clone());
    }
    tier
}

async fn run_agy_subcommand(cli: &Path, args: &[&str], timeout_secs: u64) -> Result<String, String> {
    let mut cmd = silent_tokio_command(cli);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = tokio::time::timeout(Duration::from_secs(timeout_secs), cmd.output())
        .await
        .map_err(|_| format!("Timed out running `agy {}`", args.join(" ")))?
        .map_err(|e| format!("Failed running `agy {}`: {e}", args.join(" ")))?;

    let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if output.status.success() {
        Ok(if stdout.is_empty() { stderr } else { stdout })
    } else {
        Err(if !stderr.is_empty() {
            stderr
        } else if !stdout.is_empty() {
            stdout
        } else {
            format!("`agy {}` exited with error", args.join(" "))
        })
    }
}

/// Reads `~/.gemini/antigravity-cli/settings.json` native `permissions.{allow,ask,deny}` lists.
pub fn read_agy_cli_permissions() -> AgyCliPermissionsConfig {
    let path = agy_cli_settings_path();
    let raw = fs::read_to_string(&path).unwrap_or_default();
    let val = serde_json::from_str::<Value>(&raw).unwrap_or_else(|_| json!({}));
    let perms = val.get("permissions").unwrap_or(&Value::Null);
    let read_list = |key: &str| -> Vec<String> {
        perms
            .get(key)
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|item| item.as_str().map(|s| s.trim().to_string()))
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default()
    };
    AgyCliPermissionsConfig {
        settings_path: path.to_string_lossy().to_string(),
        allow: read_list("allow"),
        ask: read_list("ask"),
        deny: read_list("deny"),
    }
}

/// Adds or removes a native `agy` CLI rule in `~/.gemini/antigravity-cli/settings.json`.
pub fn mutate_agy_cli_permission_rule(
    action: &str,
    list_name: &str,
    rule: &str,
) -> Result<AgyCliPermissionsConfig, String> {
    if !matches!(action, "add" | "remove") {
        return Err("Action must be `add` or `remove`".into());
    }
    if !matches!(list_name, "allow" | "ask" | "deny") {
        return Err("List must be `allow`, `ask`, or `deny`".into());
    }
    let clean_rule = rule.trim();
    if clean_rule.is_empty() {
        return Err("Permission rule cannot be empty".into());
    }

    let path = agy_cli_settings_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating settings dir: {e}"))?;
    }
    let raw = fs::read_to_string(&path).unwrap_or_default();
    let mut root: Map<String, Value> = if raw.trim().is_empty() {
        Map::new()
    } else {
        serde_json::from_str::<Value>(&raw)
            .map_err(|e| format!("Malformed settings.json: {e}"))?
            .as_object()
            .cloned()
            .ok_or_else(|| "settings.json root must be a JSON object".to_string())?
    };

    let mut perms_obj = root
        .get("permissions")
        .and_then(|v| v.as_object())
        .cloned()
        .unwrap_or_default();

    let mut list: Vec<String> = perms_obj
        .get(list_name)
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default();

    if action == "add" {
        if !list.iter().any(|existing| existing == clean_rule) {
            list.push(clean_rule.to_string());
        }
    } else {
        list.retain(|existing| existing != clean_rule);
    }

    perms_obj.insert(
        list_name.to_string(),
        Value::Array(list.into_iter().map(Value::String).collect()),
    );
    root.insert("permissions".to_string(), Value::Object(perms_obj));

    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing settings.json: {e}"))?;
    fs::write(&path, format!("{serialized}\n"))
        .map_err(|e| format!("Failed writing settings.json: {e}"))?;

    Ok(read_agy_cli_permissions())
}

fn read_user_mcp_servers() -> Vec<AgyMcpServerEntry> {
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
        out.push(AgyMcpServerEntry {
            name: name.clone(),
            source: "user".to_string(),
            enabled: !disabled,
            command,
            url,
            managed_by_plugin: false,
        });
    }
    out.sort_by(|a, b| a.name.cmp(&b.name));
    out
}

pub fn parse_agy_plugins_json(raw: &str) -> Vec<AgyPluginEntry> {
    let Ok(arr) = serde_json::from_str::<Vec<Value>>(raw) else {
        return Vec::new();
    };
    arr.into_iter()
        .filter_map(|item| {
            let name = item.get("name").and_then(|v| v.as_str())?.to_string();
            let enabled = item.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true);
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
                skills: str_list("skills"),
                mcp_servers: str_list("mcpServers"),
                agents: str_list("agents"),
            })
        })
        .collect()
}

/// Builds the full Antigravity CLI Admin Overview for Hub Settings -> Agents.
pub async fn inspect_agy_admin_overview() -> AgyAdminOverview {
    let cli = agy::resolve_cli_path();
    let mut version = cached_cli_version();
    let mut custom_agents = cached_custom_agents();
    let mut plugins = Vec::new();

    if let Some(ref cli_path) = cli {
        if version.is_none() {
            if let Ok(out) = run_agy_subcommand(cli_path, &["--version"], 8).await {
                let v = out.lines().next().unwrap_or("").trim().to_string();
                if !v.is_empty() {
                    if let Ok(mut g) = cached_cli_version_store().write() {
                        *g = Some(v.clone());
                    }
                    version = Some(v);
                }
            }
        }
        if let Ok(out) = run_agy_subcommand(cli_path, &["agents"], 10).await {
            let list: Vec<String> = out
                .lines()
                .map(str::trim)
                .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
                .map(str::to_string)
                .collect();
            if let Ok(mut g) = cached_custom_agents_store().write() {
                *g = list.clone();
            }
            custom_agents = list;
        }
        if let Ok(out) = run_agy_subcommand(cli_path, &["plugin", "list", "--json"], 12).await {
            plugins = parse_agy_plugins_json(&out);
        }
    }

    let mut mcp_servers = read_user_mcp_servers();
    let mut seen_mcp: HashMap<String, usize> = mcp_servers
        .iter()
        .enumerate()
        .map(|(i, m)| (m.name.to_ascii_lowercase(), i))
        .collect();
    for p in &plugins {
        for srv in &p.mcp_servers {
            let key = srv.to_ascii_lowercase();
            if !seen_mcp.contains_key(&key) {
                seen_mcp.insert(key, mcp_servers.len());
                mcp_servers.push(AgyMcpServerEntry {
                    name: srv.clone(),
                    source: format!("plugin:{}", p.name),
                    enabled: p.enabled,
                    command: None,
                    url: None,
                    managed_by_plugin: true,
                });
            }
        }
    }

    if cli.is_some() && cached_account_tier().is_none() {
        let _ = probe_agy_account_tier().await;
    }

    let permissions = read_agy_cli_permissions();

    AgyAdminOverview {
        cli_available: cli.is_some(),
        cli_version: version,
        account_tier: cached_account_tier(),
        custom_agents,
        plugins,
        mcp_servers,
        permissions,
    }
}

/// Enables or disables a plugin via `agy.exe plugin enable|disable <name>` and refreshes skills.
pub async fn toggle_agy_plugin(name: &str, enable: bool) -> Result<AgyAdminOverview, String> {
    let clean = name.trim();
    if clean.is_empty() || clean.contains([' ', ';', '&', '|']) {
        return Err("Invalid plugin name".into());
    }
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let sub = if enable { "enable" } else { "disable" };
    let _ = run_agy_subcommand(&cli, &["plugin", sub, clean], 15).await?;

    if let Ok(preloaded) = tokio::task::spawn_blocking(preload_installed_agy_skills).await {
        agy::replace_live_commands(preloaded);
    }
    Ok(inspect_agy_admin_overview().await)
}

/// Manages a user MCP server via `agy.exe mcp enable|disable|remove|add`.
pub async fn manage_agy_mcp(
    action: &str,
    name: &str,
    command_or_url: Option<&str>,
    args: &[String],
) -> Result<AgyAdminOverview, String> {
    let clean = name.trim();
    if clean.is_empty() || clean.contains([' ', ';', '&', '|']) {
        return Err("Invalid MCP server name".into());
    }
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    match action {
        "enable" | "disable" | "remove" => {
            let _ = run_agy_subcommand(&cli, &["mcp", action, clean], 15).await?;
        }
        "add" => {
            let target = command_or_url
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Command or URL is required to add an MCP server".to_string())?;
            let mut cli_args: Vec<String> = vec!["mcp".into(), "add".into()];
            if target.starts_with("http://") || target.starts_with("https://") {
                cli_args.push("--transport".into());
                cli_args.push("http".into());
                cli_args.push(clean.to_string());
                cli_args.push(target.to_string());
            } else {
                cli_args.push(clean.to_string());
                cli_args.push("--".into());
                cli_args.push(target.to_string());
                for a in args {
                    if !a.trim().is_empty() {
                        cli_args.push(a.clone());
                    }
                }
            }
            let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
            let _ = run_agy_subcommand(&cli, &refs, 15).await?;
        }
        other => return Err(format!("Unsupported MCP action: {other}")),
    }

    Ok(inspect_agy_admin_overview().await)
}

/// Runs `agy.exe update` and refreshes the cached CLI version.
pub async fn run_agy_cli_update() -> Result<(String, Option<String>), String> {
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let out = run_agy_subcommand(&cli, &["update"], 90).await?;
    let mut new_ver = cached_cli_version();
    if let Ok(v_out) = run_agy_subcommand(&cli, &["--version"], 8).await {
        let v = v_out.lines().next().unwrap_or("").trim().to_string();
        if !v.is_empty() {
            if let Ok(mut g) = cached_cli_version_store().write() {
                *g = Some(v.clone());
            }
            new_ver = Some(v);
        }
    }
    Ok((out, new_ver))
}

struct PendingAgyLogin {
    child: tokio::process::Child,
    stdin: tokio::process::ChildStdin,
    out_rx: mpsc::UnboundedReceiver<String>,
    auth_url: String,
}

fn pending_login_store() -> &'static AsyncMutex<Option<PendingAgyLogin>> {
    static STORE: OnceLock<AsyncMutex<Option<PendingAgyLogin>>> = OnceLock::new();
    STORE.get_or_init(|| AsyncMutex::new(None))
}

fn extract_google_auth_url(text: &str) -> Option<String> {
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

fn sanitize_login_error(raw: &str) -> String {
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

fn extract_email_from_login_output(raw: &str) -> Option<String> {
    for token in raw.split(|c: char| {
        c.is_whitespace() || matches!(c, '"' | '\'' | '<' | '>' | '(' | ')' | '[' | ']' | ',' | ';')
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
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_skill_md_frontmatter_cleanly() {
        let sample = "---\nname: supabase\ndescription: Use when doing ANY task involving Supabase.\n---\n# Body";
        let (name, desc) = parse_skill_md_frontmatter(sample).unwrap();
        assert_eq!(name, "supabase");
        assert_eq!(desc, "Use when doing ANY task involving Supabase.");
    }

    #[test]
    fn parses_agy_plugin_list_json() {
        let sample = r#"[
            {
                "name": "canva",
                "enabled": true,
                "version": "1.0.0",
                "source": "antigravity-plugins-partners",
                "skills": ["canva-edit-design"],
                "mcpServers": ["canva"]
            }
        ]"#;
        let plugins = parse_agy_plugins_json(sample);
        assert_eq!(plugins.len(), 1);
        assert_eq!(plugins[0].name, "canva");
        assert!(plugins[0].enabled);
        assert_eq!(plugins[0].skills, vec!["canva-edit-design"]);
        assert_eq!(plugins[0].mcp_servers, vec!["canva"]);
    }

    #[test]
    fn extracts_google_oauth_url_and_cleans_login_errors() {
        let raw = "Open this link in a browser to log in with Google: https://accounts.google.com/o/oauth2/auth?client_id=123&scope=email\nThen paste the authorization code, or the full URL of the page you land on, and press Enter: login cancelled: no authorization code was entered";
        let url = extract_google_auth_url(raw).expect("must extract google url");
        assert_eq!(
            url,
            "https://accounts.google.com/o/oauth2/auth?client_id=123&scope=email"
        );
        let err = sanitize_login_error(raw);
        assert_eq!(err, "login cancelled: no authorization code was entered");
        assert!(!err.contains("https://accounts.google.com/"));
    }

    #[test]
    fn extracts_optional_email_from_login_completion_output() {
        assert_eq!(
            extract_email_from_login_output("Signed in successfully as user.name+1@gmail.com.\n"),
            Some("user.name+1@gmail.com".to_string())
        );
        assert_eq!(
            extract_email_from_login_output("Open https://accounts.google.com/o/oauth2/auth"),
            None
        );
        assert_eq!(
            extract_email_from_login_output("Authentication complete."),
            None
        );
    }
}
