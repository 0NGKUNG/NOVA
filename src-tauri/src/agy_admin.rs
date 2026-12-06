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
use crate::agy_hooks::{decode_file_uri_raw, extract_project_folder_uris, normalize_antigravity_app_preset};
use crate::models::{
    AgyAdminOverview, AgyCliPermissionsConfig, AgyConversationStorageItem,
    AgyConversationStorageOverview, AgyCustomAgentEntry, AgyCustomModelEntry,
    AgyDesktopAppPolicies, AgyDesktopProjectPolicy, AgyHookGroupEntry, AgyMcpServerEntry,
    AgyMicServeStatus, AgyPluginAuthProvider, AgyPluginEntry, AgyRemoteControlStatus,
    AgyRuleFileEntry, AgySidecarEntry, AgySkillEntry, SlashCommandItem,
};
use crate::system_tools::{kill_owned_child_tree, open_url_or_path};
use serde::Deserialize;
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::path::{Component, Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::{Mutex, OnceLock, RwLock};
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

pub fn agy_shared_config_path() -> PathBuf {
    gemini_root_dir().join("config").join("config.json")
}

fn mcp_config_path() -> PathBuf {
    gemini_root_dir().join("config").join("mcp_config.json")
}

pub fn agy_mcp_config_path() -> PathBuf {
    mcp_config_path()
}

fn core_agy_json_config_paths() -> [PathBuf; 4] {
    [
        canonicalize_preserving_tail(&agy_cli_settings_path()),
        canonicalize_preserving_tail(&agy_shared_config_path()),
        canonicalize_preserving_tail(&crate::agy_hooks::antigravity_hooks_json_path()),
        canonicalize_preserving_tail(&mcp_config_path()),
    ]
}

fn write_dated_json_backup(path: &Path, keep_max: usize) {
    if !path.is_file() {
        return;
    }
    let Some(parent) = path.parent() else {
        return;
    };
    let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
        return;
    };
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let prefix = format!("{fname}.nova-bak-");
    let bak = parent.join(format!("{prefix}{stamp}"));
    if fs::copy(path, &bak).is_ok() {
        if let Ok(entries) = fs::read_dir(parent) {
            let mut baks: Vec<PathBuf> = entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .and_then(|n| n.to_str())
                        .is_some_and(|n| n.starts_with(&prefix))
                })
                .collect();
            baks.sort();
            while baks.len() > keep_max {
                let oldest = baks.remove(0);
                let _ = fs::remove_file(oldest);
            }
        }
    }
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

/// Parses `name:` and `description:` from YAML frontmatter of a `SKILL.md` or agent `.md` file.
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
    let mut collecting_desc = false;
    let mut desc_lines: Vec<String> = Vec::new();

    for raw_line in fm.lines() {
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        let line = raw_line.trim();
        if collecting_desc {
            if !is_indented && line.contains(':') {
                collecting_desc = false;
                if !desc_lines.is_empty() {
                    desc = Some(desc_lines.join(" "));
                }
            } else {
                if !line.is_empty() {
                    desc_lines.push(line.to_string());
                }
                continue;
            }
        }
        if let Some(rest) = line.strip_prefix("name:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if !v.is_empty() {
                name = Some(v.to_string());
            }
        } else if let Some(rest) = line.strip_prefix("description:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if matches!(v, ">" | ">-" | "|" | "|-") {
                collecting_desc = true;
                desc_lines.clear();
            } else if !v.is_empty() {
                desc = Some(v.to_string());
            }
        }
    }
    if collecting_desc && !desc_lines.is_empty() && desc.is_none() {
        desc = Some(desc_lines.join(" "));
    }
    Some((name?, desc.unwrap_or_default()))
}

fn collect_skills_in_dir_with_paths(
    dir: &Path,
    depth: usize,
    out: &mut Vec<(SlashCommandItem, PathBuf)>,
) {
    if depth > 4 || !dir.is_dir() {
        return;
    }
    let skill_md = dir.join("SKILL.md");
    if skill_md.is_file() {
        if let Ok(raw) = fs::read_to_string(&skill_md) {
            if let Some((name, description)) = parse_skill_md_frontmatter(&raw) {
                out.push((SlashCommandItem { name, description }, skill_md));
            }
        }
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_type().is_ok_and(|ft| ft.is_dir()) {
            collect_skills_in_dir_with_paths(&entry.path(), depth + 1, out);
        }
    }
}

fn collect_skills_in_dir(dir: &Path, depth: usize, out: &mut Vec<SlashCommandItem>) {
    let mut pairs = Vec::new();
    collect_skills_in_dir_with_paths(dir, depth, &mut pairs);
    out.extend(pairs.into_iter().map(|(item, _)| item));
}

/// Walks from `workspace_path` up to the `.git` repository root (if any) and collects
/// `.agents/skills/*/SKILL.md` and `.agent/skills/*/SKILL.md`.
pub fn collect_workspace_skill_entries(workspace_path: &Path) -> Vec<AgySkillEntry> {
    if !workspace_path.is_dir() {
        return Vec::new();
    }
    let mut ancestor_dirs: Vec<PathBuf> = Vec::new();
    let mut cur = Some(workspace_path.to_path_buf());
    while let Some(dir) = cur {
        ancestor_dirs.push(dir.clone());
        if dir.join(".git").exists() {
            break;
        }
        cur = dir.parent().map(Path::to_path_buf);
    }

    let mut out = Vec::new();
    let mut seen_names: HashSet<String> = HashSet::new();
    for base in ancestor_dirs {
        for folder in [".agents", ".agent", "_agents", "_agent"] {
            let skills_dir = base.join(folder).join("skills");
            if !skills_dir.is_dir() {
                continue;
            }
            let mut pairs = Vec::new();
            collect_skills_in_dir_with_paths(&skills_dir, 0, &mut pairs);
            for (item, path) in pairs {
                let key = item.name.to_ascii_lowercase();
                if seen_names.insert(key) {
                    out.push(AgySkillEntry {
                        name: item.name,
                        description: item.description,
                        scope: "workspace".to_string(),
                        source_label: format!("Workspace ({folder})"),
                        file_path: path.to_string_lossy().to_string(),
                        editable: true,
                    });
                }
            }
        }
    }
    out.sort_by(|a, b| a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()));
    out
}

/// Returns merged `/` slash commands for a workspace (workspace skills first, then cached/preloaded global skills).
pub fn collect_workspace_agy_skills(workspace_path: &Path) -> Vec<SlashCommandItem> {
    let mut merged: Vec<SlashCommandItem> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for entry in collect_workspace_skill_entries(workspace_path) {
        let key = entry.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(SlashCommandItem {
                name: entry.name,
                description: entry.description,
            });
        }
    }
    for item in preload_installed_agy_skills() {
        let key = item.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(item);
        }
    }
    merged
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
    if !agy::has_agy_auth_credential() || agy::is_agy_auth_paused() {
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
        Err(err) => {
            if agy::looks_like_agy_auth_prompt(&err)
                || err.to_ascii_lowercase().contains("timed out")
            {
                agy::mark_agy_auth_required();
            }
            None
        }
    };

    let _ = kill_owned_child_tree(pid);
    if tier.is_some() {
        agy::clear_agy_auth_required();
        set_cached_account_tier(tier.clone());
    }
    tier
}

async fn run_agy_subcommand(cli: &Path, args: &[&str], timeout_secs: u64) -> Result<String, String> {
    let mut cmd = silent_tokio_command(cli);
    agy::apply_no_browser_tokio_env(&mut cmd);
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

fn atomic_write_text_file(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating dir: {e}"))?;
    }
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, content).map_err(|e| format!("Failed writing temp file: {e}"))?;
    let _ = fs::remove_file(path);
    fs::rename(&tmp, path).map_err(|e| format!("Failed committing file: {e}"))?;
    Ok(())
}

fn read_string_array(val: &Value, key: &str) -> Vec<String> {
    val.get(key)
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|item| item.as_str().map(|s| s.trim().to_string()))
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

fn load_agy_cli_settings_root() -> Result<(PathBuf, Map<String, Value>), String> {
    let path = agy_cli_settings_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating settings dir: {e}"))?;
    }
    let raw = fs::read_to_string(&path).unwrap_or_default();
    let root: Map<String, Value> = if raw.trim().is_empty() {
        Map::new()
    } else {
        serde_json::from_str::<Value>(&raw)
            .map_err(|e| format!("Malformed settings.json: {e}"))?
            .as_object()
            .cloned()
            .ok_or_else(|| "settings.json root must be a JSON object".to_string())?
    };
    Ok((path, root))
}

fn save_agy_cli_settings_root(path: &Path, root: Map<String, Value>) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing settings.json: {e}"))?;
    atomic_write_text_file(path, &format!("{serialized}\n"))
}

fn load_agy_shared_config_root() -> Result<(PathBuf, Map<String, Value>), String> {
    let path = agy_shared_config_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating config dir: {e}"))?;
    }
    let raw = match fs::read_to_string(&path) {
        Ok(s) => s,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(e) => return Err(format!("Failed reading config.json: {e}")),
    };
    let root: Map<String, Value> = if raw.trim().is_empty() {
        Map::new()
    } else {
        serde_json::from_str::<Value>(&raw)
            .map_err(|e| format!("Malformed config.json: {e}"))?
            .as_object()
            .cloned()
            .ok_or_else(|| "config.json root must be a JSON object".to_string())?
    };
    Ok((path, root))
}

fn save_agy_shared_config_root(path: &Path, root: Map<String, Value>) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing config.json: {e}"))?;
    atomic_write_text_file(path, &format!("{serialized}\n"))
}

/// Reads `orchestrator.planner` and `orchestrator.executor` from `~/.gemini/antigravity-cli/settings.json`.
pub fn read_agy_cli_orchestrator() -> (Option<String>, Option<String>) {
    let path = agy_cli_settings_path();
    let raw = fs::read_to_string(&path).unwrap_or_default();
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return (None, None);
    };
    let Some(orch) = val.get("orchestrator").and_then(|v| v.as_object()) else {
        return (None, None);
    };
    let planner = orch
        .get("planner")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let executor = orch
        .get("executor")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    (planner, executor)
}

/// Reads `~/.gemini/antigravity-cli/settings.json` native permissions, trusted workspaces, model, telemetry, and orchestrator config.
pub fn read_agy_cli_permissions() -> AgyCliPermissionsConfig {
    let path = agy_cli_settings_path();
    let raw = fs::read_to_string(&path).unwrap_or_default();
    let val = serde_json::from_str::<Value>(&raw).unwrap_or_else(|_| json!({}));
    let perms = val.get("permissions").unwrap_or(&Value::Null);
    let (orchestrator_planner, orchestrator_executor) = read_agy_cli_orchestrator();

    let shared_path = agy_shared_config_path();
    let shared_raw = fs::read_to_string(&shared_path).unwrap_or_default();
    let shared_val = serde_json::from_str::<Value>(&shared_raw).unwrap_or_else(|_| json!({}));
    let shared_grants = shared_val
        .pointer("/userSettings/globalPermissionGrants")
        .unwrap_or(&Value::Null);

    let custom_models: Vec<AgyCustomModelEntry> = val
        .get("customModels")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|item| {
                    let obj = item.as_object()?;
                    let id = obj.get("id").and_then(Value::as_str)?.trim().to_string();
                    if id.is_empty() {
                        return None;
                    }
                    let opt_str = |k: &str| {
                        obj.get(k)
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string)
                    };
                    Some(AgyCustomModelEntry {
                        id,
                        name: opt_str("name"),
                        url: opt_str("url").or_else(|| opt_str("baseUrl")),
                        api_key_env: opt_str("apiKeyEnv"),
                        thinking_level: opt_str("thinkingLevel"),
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    AgyCliPermissionsConfig {
        settings_path: path.to_string_lossy().to_string(),
        allow: read_string_array(perms, "allow"),
        ask: read_string_array(perms, "ask"),
        deny: read_string_array(perms, "deny"),
        trusted_workspaces: read_string_array(&val, "trustedWorkspaces"),
        cli_model: val
            .get("model")
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty()),
        enable_telemetry: val.get("enableTelemetry").and_then(|v| v.as_bool()),
        orchestrator_planner,
        orchestrator_executor,
        shared_config_path: shared_path.to_string_lossy().to_string(),
        shared_allow: read_string_array(shared_grants, "allow"),
        shared_ask: read_string_array(shared_grants, "ask"),
        shared_deny: read_string_array(shared_grants, "deny"),
        custom_models,
        color_scheme: val
            .get("colorScheme")
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty()),
        editor_mode: val
            .get("editorMode")
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty()),
    }
}

fn apply_permission_rule_to_settings_map(
    root: &mut Map<String, Value>,
    action: &str,
    list_name: &str,
    rule: &str,
) -> Result<(), String> {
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
    Ok(())
}

/// Adds or removes a native `agy` CLI rule in `~/.gemini/antigravity-cli/settings.json`.
pub fn mutate_agy_cli_permission_rule(
    action: &str,
    list_name: &str,
    rule: &str,
) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    apply_permission_rule_to_settings_map(&mut root, action, list_name, rule)?;
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

fn apply_shared_permission_rule_to_config_map(
    root: &mut Map<String, Value>,
    action: &str,
    list_name: &str,
    rule: &str,
) -> Result<(), String> {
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

    let mut user_settings = match root.get("userSettings") {
        None | Some(Value::Null) => Map::new(),
        Some(Value::Object(obj)) => obj.clone(),
        Some(_) => return Err("config.json `userSettings` must be a JSON object".into()),
    };

    let mut grants = match user_settings.get("globalPermissionGrants") {
        None | Some(Value::Null) => Map::new(),
        Some(Value::Object(obj)) => obj.clone(),
        Some(_) => {
            return Err(
                "config.json `userSettings.globalPermissionGrants` must be a JSON object".into(),
            )
        }
    };

    let mut list: Vec<String> = grants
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

    grants.insert(
        list_name.to_string(),
        Value::Array(list.into_iter().map(Value::String).collect()),
    );
    user_settings.insert("globalPermissionGrants".to_string(), Value::Object(grants));
    root.insert("userSettings".to_string(), Value::Object(user_settings));
    Ok(())
}

/// Adds or removes a shared (`~/.gemini/config/config.json`) or CLI-only permission rule.
pub fn mutate_agy_permission_rule(
    scope: &str,
    action: &str,
    list_name: &str,
    rule: &str,
) -> Result<AgyCliPermissionsConfig, String> {
    if scope.trim().eq_ignore_ascii_case("shared") {
        let (path, mut root) = load_agy_shared_config_root()?;
        apply_shared_permission_rule_to_config_map(&mut root, action, list_name, rule)?;
        save_agy_shared_config_root(&path, root)?;
        Ok(read_agy_cli_permissions())
    } else {
        mutate_agy_cli_permission_rule(action, list_name, rule)
    }
}

fn apply_trusted_workspace_to_settings_map(
    root: &mut Map<String, Value>,
    action: &str,
    workspace_path: &str,
) -> Result<(), String> {
    if !matches!(action, "add" | "remove") {
        return Err("Action must be `add` or `remove`".into());
    }
    let clean_path = workspace_path.trim().trim_end_matches(['\\', '/']).to_string();
    if clean_path.is_empty() {
        return Err("Workspace path cannot be empty".into());
    }
    let mut list = read_string_array(&Value::Object(root.clone()), "trustedWorkspaces");

    if action == "add" {
        if !list.iter().any(|existing| existing.eq_ignore_ascii_case(&clean_path)) {
            list.push(clean_path);
        }
    } else {
        list.retain(|existing| {
            let norm = existing.trim().trim_end_matches(['\\', '/']);
            !norm.eq_ignore_ascii_case(&clean_path)
        });
    }

    root.insert(
        "trustedWorkspaces".to_string(),
        Value::Array(list.into_iter().map(Value::String).collect()),
    );
    Ok(())
}

/// Adds or removes a trusted workspace path in `~/.gemini/antigravity-cli/settings.json`.
pub fn mutate_agy_cli_trusted_workspace(
    action: &str,
    workspace_path: &str,
) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    apply_trusted_workspace_to_settings_map(&mut root, action, workspace_path)?;
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

/// Updates `enableTelemetry` in `~/.gemini/antigravity-cli/settings.json`.
pub fn set_agy_cli_telemetry(enabled: bool) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    root.insert("enableTelemetry".to_string(), Value::Bool(enabled));
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

fn validate_thinking_level_opt(level: Option<&str>) -> Result<Option<String>, String> {
    let Some(clean) = level.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let lower = clean.to_ascii_lowercase();
    if !matches!(lower.as_str(), "low" | "medium" | "high" | "xhigh" | "max") {
        return Err(format!(
            "Invalid thinkingLevel '{clean}' (expected low, medium, high, xhigh, or max)"
        ));
    }
    Ok(Some(lower))
}

pub fn apply_custom_model_to_settings_map(
    root: &mut Map<String, Value>,
    entry: &AgyCustomModelEntry,
) -> Result<(), String> {
    let clean_id = entry.id.trim();
    if clean_id.is_empty() || clean_id.chars().any(|c| c.is_control()) {
        return Err("Custom model ID is required".into());
    }
    let validated_thinking = validate_thinking_level_opt(entry.thinking_level.as_deref())?;

    let mut list: Vec<Value> = root
        .get("customModels")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    let existing_idx = list.iter().position(|item| {
        item.get("id")
            .and_then(Value::as_str)
            .is_some_and(|s| s.trim().eq_ignore_ascii_case(clean_id))
    });

    let mut obj = existing_idx
        .and_then(|idx| list[idx].as_object().cloned())
        .unwrap_or_default();
    obj.insert("id".to_string(), Value::String(clean_id.to_string()));

    let apply_opt = |m: &mut Map<String, Value>, key: &str, val: Option<&str>| {
        if let Some(clean) = val.map(str::trim).filter(|s| !s.is_empty()) {
            m.insert(key.to_string(), Value::String(clean.to_string()));
        } else {
            m.remove(key);
        }
    };
    apply_opt(&mut obj, "name", entry.name.as_deref());
    apply_opt(&mut obj, "url", entry.url.as_deref());
    apply_opt(&mut obj, "apiKeyEnv", entry.api_key_env.as_deref());
    apply_opt(&mut obj, "thinkingLevel", validated_thinking.as_deref());

    if let Some(idx) = existing_idx {
        list[idx] = Value::Object(obj);
    } else {
        list.push(Value::Object(obj));
    }
    root.insert("customModels".to_string(), Value::Array(list));
    Ok(())
}

pub fn remove_custom_model_from_settings_map(
    root: &mut Map<String, Value>,
    id: &str,
) -> Result<(), String> {
    let clean_id = id.trim();
    if clean_id.is_empty() {
        return Err("Custom model ID cannot be empty".into());
    }
    let mut list: Vec<Value> = root
        .get("customModels")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    list.retain(|item| {
        !item
            .get("id")
            .and_then(Value::as_str)
            .is_some_and(|s| s.trim().eq_ignore_ascii_case(clean_id))
    });
    if list.is_empty() {
        root.remove("customModels");
    } else {
        root.insert("customModels".to_string(), Value::Array(list));
    }
    Ok(())
}

pub fn upsert_agy_custom_model(
    entry: AgyCustomModelEntry,
) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    apply_custom_model_to_settings_map(&mut root, &entry)?;
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

pub fn remove_agy_custom_model(id: &str) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    remove_custom_model_from_settings_map(&mut root, id)?;
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

pub fn set_agy_cli_default_model(model: Option<&str>) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    if let Some(clean) = model.map(str::trim).filter(|s| !s.is_empty()) {
        root.insert("model".to_string(), Value::String(clean.to_string()));
    } else {
        root.remove("model");
    }
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

pub fn apply_tui_prefs_to_settings_map(
    root: &mut Map<String, Value>,
    color_scheme: Option<&str>,
    editor_mode: Option<&str>,
) -> Result<(), String> {
    if let Some(raw) = color_scheme {
        let clean = raw.trim().to_ascii_lowercase();
        if clean.is_empty() {
            root.remove("colorScheme");
        } else if matches!(clean.as_str(), "auto" | "adaptive" | "dark" | "light") {
            root.insert("colorScheme".to_string(), Value::String(clean));
        } else {
            return Err(format!(
                "Invalid colorScheme '{raw}' (expected auto, adaptive, dark, or light)"
            ));
        }
    }
    if let Some(raw) = editor_mode {
        let clean = raw.trim().to_ascii_lowercase();
        if clean.is_empty() {
            root.remove("editorMode");
        } else if matches!(clean.as_str(), "default" | "vim") {
            root.insert("editorMode".to_string(), Value::String(clean));
        } else {
            return Err(format!(
                "Invalid editorMode '{raw}' (expected default or vim)"
            ));
        }
    }
    Ok(())
}

pub fn set_agy_cli_tui_prefs(
    color_scheme: Option<&str>,
    editor_mode: Option<&str>,
) -> Result<AgyCliPermissionsConfig, String> {
    let (path, mut root) = load_agy_cli_settings_root()?;
    apply_tui_prefs_to_settings_map(&mut root, color_scheme, editor_mode)?;
    save_agy_cli_settings_root(&path, root)?;
    Ok(read_agy_cli_permissions())
}

fn apply_orchestrator_to_settings_map(
    root: &mut Map<String, Value>,
    planner: Option<&str>,
    executor: Option<&str>,
) -> bool {
    let clean_planner = planner
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let clean_executor = executor
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    if clean_planner.is_none() && clean_executor.is_none() {
        return false;
    }

    let mut orch_obj = root
        .get("orchestrator")
        .and_then(|v| v.as_object())
        .cloned()
        .unwrap_or_default();

    let prev_planner = orch_obj
        .get("planner")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let prev_executor = orch_obj
        .get("executor")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);

    let mut changed = false;
    if let Some(p) = clean_planner {
        if prev_planner.as_deref() != Some(p.as_str()) {
            orch_obj.insert("planner".to_string(), Value::String(p));
            changed = true;
        }
    }
    if let Some(e) = clean_executor {
        if prev_executor.as_deref() != Some(e.as_str()) {
            orch_obj.insert("executor".to_string(), Value::String(e));
            changed = true;
        }
    }

    if changed {
        root.insert("orchestrator".to_string(), Value::Object(orch_obj));
    }
    changed
}

/// Updates `orchestrator.planner` and/or `orchestrator.executor` in `~/.gemini/antigravity-cli/settings.json`.
/// Returns `Ok(true)` if the on-disk orchestrator configuration changed, `Ok(false)` if unchanged.
pub fn set_agy_cli_orchestrator(
    planner: Option<&str>,
    executor: Option<&str>,
) -> Result<bool, String> {
    let clean_planner = planner
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let clean_executor = executor
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    if clean_planner.is_none() && clean_executor.is_none() {
        return Ok(false);
    }

    let (path, mut root) = load_agy_cli_settings_root()?;
    let changed = apply_orchestrator_to_settings_map(
        &mut root,
        clean_planner.as_deref(),
        clean_executor.as_deref(),
    );

    if changed {
        save_agy_cli_settings_root(&path, root)?;
    }

    Ok(changed)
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

fn discover_plugin_rules(plugin_path: &str) -> Vec<String> {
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

/// Lists all discoverable skills across global, workspace, enabled plugins, and builtin directories.
pub fn list_agy_skills(workspace_path: Option<&Path>) -> Vec<AgySkillEntry> {
    let root = gemini_root_dir();
    let disabled = disabled_plugin_names();
    let mut entries: Vec<AgySkillEntry> = Vec::new();

    if let Some(ws) = workspace_path {
        entries.extend(collect_workspace_skill_entries(ws));
    }

    // Global user skills (~/.gemini/config/skills)
    let mut global_pairs = Vec::new();
    collect_skills_in_dir_with_paths(&root.join("config").join("skills"), 0, &mut global_pairs);
    for (item, path) in global_pairs {
        entries.push(AgySkillEntry {
            name: item.name,
            description: item.description,
            scope: "global".to_string(),
            source_label: "Global (~/.gemini/config/skills)".to_string(),
            file_path: path.to_string_lossy().to_string(),
            editable: true,
        });
    }

    // Enabled plugin skills (~/.gemini/config/plugins/<plugin>/skills)
    let plugins_dir = root.join("config").join("plugins");
    if let Ok(dir_entries) = fs::read_dir(&plugins_dir) {
        for entry in dir_entries.flatten() {
            if !entry.file_type().is_ok_and(|ft| ft.is_dir()) {
                continue;
            }
            let plugin_name = entry.file_name().to_string_lossy().to_string();
            if disabled.contains(&plugin_name.to_ascii_lowercase()) {
                continue;
            }
            let skills_dir = entry.path().join("skills");
            if skills_dir.is_dir() {
                let mut plugin_pairs = Vec::new();
                collect_skills_in_dir_with_paths(&skills_dir, 0, &mut plugin_pairs);
                for (item, path) in plugin_pairs {
                    entries.push(AgySkillEntry {
                        name: item.name,
                        description: item.description,
                        scope: "plugin".to_string(),
                        source_label: format!("Plugin: {plugin_name}"),
                        file_path: path.to_string_lossy().to_string(),
                        editable: false,
                    });
                }
            }
        }
    }

    // Built-in skills (~/.gemini/antigravity/builtin/skills)
    let mut builtin_pairs = Vec::new();
    collect_skills_in_dir_with_paths(
        &root.join("antigravity").join("builtin").join("skills"),
        0,
        &mut builtin_pairs,
    );
    for (item, path) in builtin_pairs {
        entries.push(AgySkillEntry {
            name: item.name,
            description: item.description,
            scope: "builtin".to_string(),
            source_label: "Built-in".to_string(),
            file_path: path.to_string_lossy().to_string(),
            editable: false,
        });
    }

    entries
}

fn collect_agents_in_dir(
    dir: &Path,
    scope: &str,
    editable: bool,
    out: &mut Vec<AgyCustomAgentEntry>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let p = entry.path();
        if !p.is_file() || p.extension().and_then(|e| e.to_str()) != Some("md") {
            continue;
        }
        let fallback_name = p
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_string();
        let (name, description) = fs::read_to_string(&p)
            .ok()
            .and_then(|raw| parse_skill_md_frontmatter(&raw))
            .unwrap_or((fallback_name, String::new()));
        if !name.is_empty() {
            out.push(AgyCustomAgentEntry {
                name,
                description,
                scope: scope.to_string(),
                file_path: p.to_string_lossy().to_string(),
                editable,
            });
        }
    }
}

/// Lists custom agents from workspace `.agents/agents`, global `~/.gemini/config/agents`, enabled plugins,
/// and merges any names returned by `agy agents`.
pub fn list_agy_custom_agents(
    workspace_path: Option<&Path>,
    cli_agent_names: &[String],
) -> Vec<AgyCustomAgentEntry> {
    let root = gemini_root_dir();
    let disabled = disabled_plugin_names();
    let mut out = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    if let Some(ws) = workspace_path {
        for folder in [".agents", ".agent"] {
            collect_agents_in_dir(&ws.join(folder).join("agents"), "workspace", true, &mut out);
        }
    }
    collect_agents_in_dir(&root.join("config").join("agents"), "global", true, &mut out);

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
            collect_agents_in_dir(&entry.path().join("agents"), "plugin", false, &mut out);
        }
    }

    for item in &out {
        seen.insert(item.name.to_ascii_lowercase());
    }
    for name in cli_agent_names {
        let key = name.to_ascii_lowercase();
        if seen.insert(key) {
            out.push(AgyCustomAgentEntry {
                name: name.clone(),
                description: String::new(),
                scope: "plugin".to_string(),
                file_path: String::new(),
                editable: false,
            });
        }
    }
    out.sort_by(|a, b| a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()));
    out
}

fn find_leading_yaml_frontmatter_bounds(raw: &str) -> Option<(&str, &str)> {
    let trimmed = raw.trim_start_matches('\u{feff}').trim_start();
    let after_open = if let Some(rest) = trimmed.strip_prefix("---\r\n") {
        rest
    } else if let Some(rest) = trimmed.strip_prefix("---\n") {
        rest
    } else {
        return None;
    };

    let mut offset = 0usize;
    for line in after_open.split_inclusive('\n') {
        let line_trimmed = line.trim_end_matches(['\r', '\n']).trim();
        if line_trimmed == "---" {
            let fm = &after_open[..offset];
            let body = &after_open[offset + line.len()..];
            return Some((fm, body));
        }
        offset += line.len();
    }
    None
}

/// Strips an optional leading YAML frontmatter block (`--- ... ---`) from a Markdown file.
pub fn strip_leading_yaml_frontmatter(raw: &str) -> &str {
    find_leading_yaml_frontmatter_bounds(raw)
        .map(|(_, body)| body)
        .unwrap_or(raw)
}

/// Extracts optional `description:` or `summary:` from a rule Markdown file's YAML frontmatter.
pub fn parse_rule_md_frontmatter_summary(raw: &str) -> Option<String> {
    let (fm, _) = find_leading_yaml_frontmatter_bounds(raw)?;
    let mut description: Option<String> = None;
    let mut summary: Option<String> = None;
    let mut active_key: Option<&str> = None;
    let mut block_lines: Vec<String> = Vec::new();

    let flush_block = |key: Option<&str>,
                       lines: &mut Vec<String>,
                       desc_out: &mut Option<String>,
                       sum_out: &mut Option<String>| {
        if lines.is_empty() {
            return;
        }
        let joined = lines.join(" ");
        lines.clear();
        if joined.trim().is_empty() {
            return;
        }
        match key {
            Some("description") => *desc_out = Some(joined),
            Some("summary") => *sum_out = Some(joined),
            _ => {}
        }
    };

    for raw_line in fm.lines() {
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        let line = raw_line.trim();
        if active_key.is_some() {
            if !is_indented && line.contains(':') {
                flush_block(active_key, &mut block_lines, &mut description, &mut summary);
                active_key = None;
            } else {
                if !line.is_empty() {
                    block_lines.push(line.to_string());
                }
                continue;
            }
        }
        for (key, prefix) in [("description", "description:"), ("summary", "summary:")] {
            if let Some(rest) = line.strip_prefix(prefix) {
                let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
                if matches!(v, ">" | ">-" | "|" | "|-") {
                    active_key = Some(key);
                    block_lines.clear();
                } else if !v.is_empty() {
                    if key == "description" {
                        description = Some(v.to_string());
                    } else {
                        summary = Some(v.to_string());
                    }
                }
                break;
            }
        }
    }
    if active_key.is_some() {
        flush_block(active_key, &mut block_lines, &mut description, &mut summary);
    }

    description.or(summary)
}

fn build_rule_entry(id: &str, label: &str, scope: &str, path: PathBuf) -> AgyRuleFileEntry {
    let raw = fs::read_to_string(&path).ok();
    let exists = path.is_file() && raw.is_some();
    let content = raw.unwrap_or_default();
    let description = parse_rule_md_frontmatter_summary(&content);
    let body = strip_leading_yaml_frontmatter(&content);
    let line_count = if exists {
        content.lines().count().max(1)
    } else {
        0
    };
    let preview: String = body
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .take(2)
        .collect::<Vec<_>>()
        .join(" ");
    let preview = preview.chars().take(140).collect();
    AgyRuleFileEntry {
        id: id.to_string(),
        label: label.to_string(),
        scope: scope.to_string(),
        file_path: path.to_string_lossy().to_string(),
        exists,
        line_count,
        preview,
        description,
    }
}

/// Lists global and workspace rule files (`AGENTS.md`, `GEMINI.md`, `.agents/rules/*.md`).
pub fn list_agy_rule_files(workspace_path: Option<&Path>) -> Vec<AgyRuleFileEntry> {
    let cfg = gemini_root_dir().join("config");
    let mut out = vec![
        build_rule_entry(
            "global:AGENTS.md",
            "Global AGENTS.md",
            "global",
            cfg.join("AGENTS.md"),
        ),
        build_rule_entry(
            "global:GEMINI.md",
            "Global GEMINI.md",
            "global",
            cfg.join("GEMINI.md"),
        ),
    ];

    let global_rules_dir = cfg.join("rules");
    if let Ok(entries) = fs::read_dir(&global_rules_dir) {
        let mut extra: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_file() && p.extension().and_then(|e| e.to_str()) == Some("md"))
            .collect();
        extra.sort();
        for p in extra {
            let fname = p
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("rule.md");
            out.push(build_rule_entry(
                &format!("global:rules/{fname}"),
                &format!("Global rule · {fname}"),
                "global",
                p,
            ));
        }
    }

    if let Some(ws) = workspace_path.filter(|p| p.is_dir()) {
        out.push(build_rule_entry(
            "ws:AGENTS.md",
            "Workspace AGENTS.md",
            "workspace",
            ws.join("AGENTS.md"),
        ));
        out.push(build_rule_entry(
            "ws:GEMINI.md",
            "Workspace GEMINI.md",
            "workspace",
            ws.join("GEMINI.md"),
        ));

        for folder in [".agents", ".agent"] {
            let ws_rules = ws.join(folder).join("rules");
            if let Ok(entries) = fs::read_dir(&ws_rules) {
                let mut extra: Vec<PathBuf> = entries
                    .flatten()
                    .map(|e| e.path())
                    .filter(|p| p.is_file() && p.extension().and_then(|e| e.to_str()) == Some("md"))
                    .collect();
                extra.sort();
                for p in extra {
                    let fname = p
                        .file_name()
                        .and_then(|s| s.to_str())
                        .unwrap_or("rule.md");
                    out.push(build_rule_entry(
                        &format!("ws:{folder}/rules/{fname}"),
                        &format!("{folder}/rules/{fname}"),
                        "workspace",
                        p,
                    ));
                }
            }
        }
    }

    out
}

fn normalize_path_lexical(path: &Path) -> Result<PathBuf, String> {
    if path.as_os_str().to_string_lossy().contains('\0') {
        return Err("Path contains invalid null byte".into());
    }
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::ParentDir => {
                return Err("Parent directory traversal (`..`) is not permitted".into());
            }
            Component::CurDir => {}
            other => out.push(other),
        }
    }
    Ok(out)
}

fn normalize_path_compare_str(path: &Path) -> String {
    let s = path.to_string_lossy().replace('/', "\\");
    let stripped = s.strip_prefix(r"\\?\").unwrap_or(&s);
    stripped.trim_end_matches('\\').to_ascii_lowercase()
}

fn path_starts_with_ci(candidate: &Path, root: &Path) -> bool {
    let c = normalize_path_compare_str(candidate);
    let r = normalize_path_compare_str(root);
    if c == r {
        return true;
    }
    let prefix = format!("{r}\\");
    c.starts_with(&prefix)
}

fn path_equals_ci(a: &Path, b: &Path) -> bool {
    normalize_path_compare_str(a) == normalize_path_compare_str(b)
}

/// Canonicalizes the nearest existing ancestor of `candidate` and re-attaches the non-existent tail
/// so nested new customization paths resolve cleanly against canonical `\\?\` roots on Windows.
fn canonicalize_preserving_tail(candidate: &Path) -> PathBuf {
    if candidate.exists() {
        return fs::canonicalize(candidate).unwrap_or_else(|_| candidate.to_path_buf());
    }
    let mut missing_tail: Vec<std::ffi::OsString> = Vec::new();
    let mut cursor = Some(candidate);
    while let Some(cur) = cursor {
        if cur.exists() {
            let mut base = fs::canonicalize(cur).unwrap_or_else(|_| cur.to_path_buf());
            for comp in missing_tail.iter().rev() {
                base.push(comp);
            }
            return base;
        }
        if let Some(name) = cur.file_name() {
            missing_tail.push(name.to_os_string());
        } else {
            break;
        }
        cursor = cur.parent();
    }
    candidate.to_path_buf()
}

/// Validates that `file_path` is strictly inside an allowed AGY customization root.
/// When `allow_readonly_sources` is true, also permits reading plugin/builtin files.
pub fn validate_customization_path(
    file_path: &str,
    workspace_path: Option<&str>,
    allow_readonly_sources: bool,
) -> Result<PathBuf, String> {
    let raw = file_path.trim();
    if raw.is_empty() {
        return Err("File path cannot be empty".into());
    }
    let candidate = normalize_path_lexical(Path::new(raw))?;
    let resolved = canonicalize_preserving_tail(&candidate);

    let root = gemini_root_dir();
    let cfg = root.join("config");
    let canon_or_self = |p: PathBuf| -> PathBuf { canonicalize_preserving_tail(&p) };

    let mut allowed_dirs = vec![
        canon_or_self(cfg.join("skills")),
        canon_or_self(cfg.join("agents")),
        canon_or_self(cfg.join("rules")),
    ];
    let mut allowed_files = vec![
        canon_or_self(cfg.join("AGENTS.md")),
        canon_or_self(cfg.join("GEMINI.md")),
    ];
    allowed_files.extend(core_agy_json_config_paths());

    if allow_readonly_sources {
        allowed_dirs.push(canon_or_self(cfg.join("plugins")));
        allowed_dirs.push(canon_or_self(root.join("antigravity").join("builtin")));
    }

    if let Some(ws_raw) = workspace_path.map(str::trim).filter(|s| !s.is_empty()) {
        let ws = canon_or_self(normalize_path_lexical(Path::new(ws_raw))?);
        if ws.is_dir() {
            for folder in [".agents", ".agent", "_agents", "_agent"] {
                allowed_dirs.push(canon_or_self(ws.join(folder)));
            }
            allowed_files.push(canon_or_self(ws.join("AGENTS.md")));
            allowed_files.push(canon_or_self(ws.join("GEMINI.md")));
        }
    }

    let ok_dir = allowed_dirs.iter().any(|dir| path_starts_with_ci(&resolved, dir));
    let ok_file = allowed_files.iter().any(|file| path_equals_ci(&resolved, file));
    if !ok_dir && !ok_file {
        return Err("Refusing access outside allowed AGY customization directories.".into());
    }
    Ok(resolved)
}

pub fn read_customization_file(
    file_path: &str,
    workspace_path: Option<&str>,
) -> Result<String, String> {
    let path = validate_customization_path(file_path, workspace_path, true)?;
    if !path.is_file() {
        return Ok(String::new());
    }
    fs::read_to_string(&path).map_err(|e| format!("Failed reading customization file: {e}"))
}

pub fn write_customization_file(
    file_path: &str,
    content: &str,
    workspace_path: Option<&str>,
) -> Result<(), String> {
    let path = validate_customization_path(file_path, workspace_path, false)?;
    if path
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("json"))
    {
        let parsed: Value = serde_json::from_str(content)
            .map_err(|e| format!("Invalid JSON: {e}"))?;
        if !parsed.is_object() {
            return Err("JSON configuration root must be a JSON object ({ ... })".into());
        }
        let shared_cfg = canonicalize_preserving_tail(&agy_shared_config_path());
        let hooks_cfg = canonicalize_preserving_tail(&crate::agy_hooks::antigravity_hooks_json_path());
        if path_equals_ci(&path, &shared_cfg) || path_equals_ci(&path, &hooks_cfg) {
            write_dated_json_backup(&path, 5);
        }
    }
    atomic_write_text_file(&path, content)?;
    if let Ok(preloaded) = std::thread::spawn(preload_installed_agy_skills).join() {
        agy::replace_live_commands(preloaded);
    }
    Ok(())
}

pub fn delete_customization_file(
    file_path: &str,
    workspace_path: Option<&str>,
) -> Result<(), String> {
    let path = validate_customization_path(file_path, workspace_path, false)?;
    if core_agy_json_config_paths()
        .iter()
        .any(|core| path_equals_ci(&path, core))
    {
        return Err("Core AGY configuration JSON files cannot be deleted from NOVA.".into());
    }
    if path.is_file() {
        fs::remove_file(&path).map_err(|e| format!("Failed deleting customization file: {e}"))?;
        if path.file_name().and_then(|n| n.to_str()) == Some("SKILL.md") {
            if let Some(parent) = path.parent() {
                if fs::read_dir(parent)
                    .map(|mut d| d.next().is_none())
                    .unwrap_or(false)
                {
                    let _ = fs::remove_dir(parent);
                }
            }
        }
    }
    let preloaded = preload_installed_agy_skills();
    agy::replace_live_commands(preloaded);
    Ok(())
}

fn slugify_kebab_name(raw: &str) -> Result<String, String> {
    let mut slug = String::new();
    let mut prev_dash = false;
    for ch in raw.trim().to_ascii_lowercase().chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch);
            prev_dash = false;
        } else if matches!(ch, '-' | '_' | ' ') && !slug.is_empty() && !prev_dash {
            slug.push('-');
            prev_dash = true;
        }
    }
    let clean = slug.trim_matches('-').to_string();
    if clean.is_empty() {
        return Err("Name must contain at least one letter or digit".into());
    }
    Ok(clean)
}

pub fn create_agy_skill(
    scope: &str,
    workspace_path: Option<&str>,
    name: &str,
    description: &str,
    body: &str,
) -> Result<String, String> {
    let slug = slugify_kebab_name(name)?;
    let desc = description.trim();
    if desc.is_empty() {
        return Err("Skill description is required".into());
    }
    let base_dir = match scope {
        "workspace" => {
            let ws = workspace_path
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Select a workspace folder for workspace skills".to_string())?;
            PathBuf::from(ws).join(".agents").join("skills").join(&slug)
        }
        "global" => gemini_root_dir().join("config").join("skills").join(&slug),
        _ => return Err("Scope must be `global` or `workspace`".into()),
    };
    let target = base_dir.join("SKILL.md");
    if target.exists() {
        return Err(format!("Skill `{slug}` already exists at {}", target.display()));
    }
    let safe_desc = desc.replace('"', "\\\"");
    let body_text = if body.trim().is_empty() {
        format!("# {slug}\n\nDescribe the steps for this workflow.\n")
    } else {
        format!("{}\n", body.trim_end())
    };
    let content = format!("---\nname: {slug}\ndescription: \"{safe_desc}\"\n---\n\n{body_text}");
    write_customization_file(&target.to_string_lossy(), &content, workspace_path)?;
    Ok(target.to_string_lossy().to_string())
}

pub fn create_agy_custom_agent(
    scope: &str,
    workspace_path: Option<&str>,
    name: &str,
    description: &str,
    body: &str,
) -> Result<String, String> {
    let slug = slugify_kebab_name(name)?;
    let desc = description.trim();
    let base_dir = match scope {
        "workspace" => {
            let ws = workspace_path
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Select a workspace folder for workspace agents".to_string())?;
            PathBuf::from(ws).join(".agents").join("agents")
        }
        "global" => gemini_root_dir().join("config").join("agents"),
        _ => return Err("Scope must be `global` or `workspace`".into()),
    };
    let target = base_dir.join(format!("{slug}.md"));
    if target.exists() {
        return Err(format!("Agent `{slug}` already exists at {}", target.display()));
    }
    let safe_desc = if desc.is_empty() {
        format!("Custom {slug} agent")
    } else {
        desc.replace('"', "\\\"")
    };
    let body_text = if body.trim().is_empty() {
        format!("# {slug}\n\nYou are {slug}. Follow your domain instructions carefully.\n")
    } else {
        format!("{}\n", body.trim_end())
    };
    let content = format!("---\nname: {slug}\ndescription: \"{safe_desc}\"\n---\n\n{body_text}");
    write_customization_file(&target.to_string_lossy(), &content, workspace_path)?;
    Ok(target.to_string_lossy().to_string())
}

/// Parses `agy conversations list` output into structured storage overview.
pub fn parse_agy_conversations_list(raw: &str) -> AgyConversationStorageOverview {
    let mut count: usize = 0;
    let mut total_size = String::new();
    let mut items = Vec::new();

    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("Saved conversations:") {
            let parts: Vec<&str> = rest.trim().split_whitespace().collect();
            if let Some(num) = parts.first().and_then(|s| s.parse::<usize>().ok()) {
                count = num;
            }
            if let Some(start) = trimmed.find("(total ") {
                if let Some(end) = trimmed[start + 7..].find(')') {
                    total_size = trimmed[start + 7..start + 7 + end].trim().to_string();
                }
            }
            continue;
        }
        if trimmed.starts_with("ID ") || trimmed.starts_with("Showing ") {
            continue;
        }
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        if tokens.len() < 6 {
            continue;
        }
        let id = tokens[0];
        if id.len() < 8 || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
            continue;
        }
        // Format: <ID> <NUM> <UNIT> <YYYY-MM-DD> <HH:MM> <STATUS> <TITLE...>
        let (size, date_idx) = if tokens.len() >= 7
            && tokens[3].len() == 10
            && tokens[3].contains('-')
            && tokens[4].contains(':')
        {
            (format!("{} {}", tokens[1], tokens[2]), 3usize)
        } else if tokens[2].len() == 10 && tokens[2].contains('-') && tokens[3].contains(':') {
            (tokens[1].to_string(), 2usize)
        } else {
            continue;
        };
        if tokens.len() <= date_idx + 2 {
            continue;
        }
        let modified = format!("{} {}", tokens[date_idx], tokens[date_idx + 1]);
        let status = tokens[date_idx + 2].to_string();
        let title = tokens[date_idx + 3..].join(" ");
        items.push(AgyConversationStorageItem {
            id: id.to_string(),
            size,
            modified,
            status,
            title,
        });
    }

    AgyConversationStorageOverview {
        count,
        total_size,
        items,
    }
}

/// Parses `agy remote-control status` output.
pub fn parse_agy_remote_control_status(raw: &str) -> AgyRemoteControlStatus {
    let mut status_text = String::new();
    let mut instance_name: Option<String> = None;

    for line in raw.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("Daemon status:") {
            status_text = rest.trim().to_string();
        } else if let Some(rest) = trimmed.strip_prefix("Instance name:") {
            let val = rest.trim();
            if !val.is_empty() && !val.to_ascii_lowercase().starts_with("not assigned") {
                instance_name = Some(val.to_string());
            }
        }
    }

    let lower = status_text.to_ascii_lowercase();
    let registered = !lower.is_empty() && !lower.contains("not registered");
    let running = lower.contains("running") || lower.contains("active") || lower.contains("online");
    AgyRemoteControlStatus {
        registered,
        running,
        status_text: if status_text.is_empty() {
            "unknown".to_string()
        } else {
            status_text
        },
        instance_name,
    }
}

/// Reads Antigravity Desktop App's effective policies from `~/.gemini/config/config.json` and `projects/*.json`.
pub fn read_agy_desktop_app_policies() -> AgyDesktopAppPolicies {
    let cfg_dir = gemini_root_dir().join("config");
    read_agy_desktop_app_policies_from_dir(&cfg_dir)
}

pub fn read_agy_desktop_app_policies_from_dir(cfg_dir: &Path) -> AgyDesktopAppPolicies {
    let cfg_path = cfg_dir.join("config.json");
    let raw = fs::read_to_string(&cfg_path).unwrap_or_default();
    let val = serde_json::from_str::<Value>(&raw).unwrap_or_else(|_| json!({}));
    let user_settings = val.get("userSettings").unwrap_or(&Value::Null);

    let preset_raw = user_settings
        .get("permissionPreset")
        .and_then(|v| v.as_str());
    let permission_preset = normalize_antigravity_app_preset(preset_raw).to_string();

    let str_opt = |obj: &Value, key: &str| -> Option<String> {
        obj.get(key)
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    };

    let grants = user_settings
        .get("globalPermissionGrants")
        .unwrap_or(&Value::Null);
    let global_allow_grants = read_string_array(grants, "allow");
    let global_deny_grants = read_string_array(grants, "deny");

    let mut projects = Vec::new();
    let projects_dir = cfg_dir.join("projects");
    if let Ok(entries) = fs::read_dir(&projects_dir) {
        for entry in entries.flatten() {
            let p = entry.path();
            if p.extension().and_then(|e| e.to_str()) != Some("json") {
                continue;
            }
            let Ok(p_raw) = fs::read_to_string(&p) else {
                continue;
            };
            let Ok(p_val) = serde_json::from_str::<Value>(&p_raw) else {
                continue;
            };
            let id = p_val
                .get("id")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            let name = p_val
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            if name.is_empty() && id.is_empty() {
                continue;
            }
            let uris = extract_project_folder_uris(&p_val);
            let folder_path = uris.first().and_then(|u| decode_file_uri_raw(u));
            let p_settings = p_val.get("settings").unwrap_or(&Value::Null);
            let proj_preset = str_opt(p_settings, "permissionPreset")
                .map(|raw_p| normalize_antigravity_app_preset(Some(&raw_p)).to_string());
            let sandbox_enabled = p_settings
                .get("enableTerminalSandbox")
                .and_then(|v| v.as_bool());
            let file_access_policy = str_opt(p_settings, "nonWorkspaceFileAccessPolicy");
            let internet_access_policy = str_opt(p_settings, "internetAccessPolicy");
            if folder_path.is_some()
                || proj_preset.is_some()
                || sandbox_enabled.is_some()
                || file_access_policy.is_some()
                || internet_access_policy.is_some()
            {
                projects.push(AgyDesktopProjectPolicy {
                    id,
                    name,
                    folder_path,
                    permission_preset: proj_preset,
                    sandbox_enabled,
                    file_access_policy,
                    internet_access_policy,
                });
            }
        }
    }
    projects.sort_by(|a, b| a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()));

    AgyDesktopAppPolicies {
        config_path: cfg_path.to_string_lossy().to_string(),
        permission_preset,
        auto_execution_policy: str_opt(user_settings, "autoExecutionPolicy"),
        enable_terminal_sandbox: user_settings
            .get("enableTerminalSandbox")
            .and_then(|v| v.as_bool()),
        non_workspace_file_access_policy: str_opt(
            user_settings,
            "nonWorkspaceFileAccessPolicy",
        ),
        browser_js_execution_policy: str_opt(user_settings, "browserJsExecutionPolicy"),
        remote_control_enabled: user_settings
            .get("remoteControlEnabled")
            .and_then(|v| v.as_bool()),
        global_allow_grants,
        global_deny_grants,
        projects,
    }
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyDesktopPolicyPatch {
    #[serde(default)]
    pub permission_preset: Option<String>,
    #[serde(default)]
    pub auto_execution_policy: Option<String>,
    #[serde(default)]
    pub enable_terminal_sandbox: Option<bool>,
    #[serde(default)]
    pub non_workspace_file_access_policy: Option<String>,
    #[serde(default)]
    pub browser_js_execution_policy: Option<String>,
    #[serde(default)]
    pub remote_control_enabled: Option<bool>,
}

fn normalize_permission_preset_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "TURBO" | "FULL_ACCESS" | "AGENT_PERMISSION_PRESET_TURBO" => {
            Ok("AGENT_PERMISSION_PRESET_TURBO")
        }
        "AUTO" | "SMART" | "AGENT_PERMISSION_PRESET_AUTO" => Ok("AGENT_PERMISSION_PRESET_AUTO"),
        "REVIEW" | "ASK" | "AGENT_PERMISSION_PRESET_REVIEW" => {
            Ok("AGENT_PERMISSION_PRESET_REVIEW")
        }
        "PLAN" | "AGENT_PERMISSION_PRESET_PLAN" => Ok("AGENT_PERMISSION_PRESET_PLAN"),
        "CUSTOM" | "AGENT_PERMISSION_PRESET_CUSTOM" => Ok("AGENT_PERMISSION_PRESET_CUSTOM"),
        _ => Err(format!("Unsupported permissionPreset '{raw}'")),
    }
}

fn normalize_auto_execution_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "OFF" | "CASCADE_COMMANDS_AUTO_EXECUTION_OFF" => {
            Ok("CASCADE_COMMANDS_AUTO_EXECUTION_OFF")
        }
        "AUTO" | "CASCADE_COMMANDS_AUTO_EXECUTION_AUTO" => {
            Ok("CASCADE_COMMANDS_AUTO_EXECUTION_AUTO")
        }
        "EAGER" | "CASCADE_COMMANDS_AUTO_EXECUTION_EAGER" => {
            Ok("CASCADE_COMMANDS_AUTO_EXECUTION_EAGER")
        }
        _ => Err(format!("Unsupported autoExecutionPolicy '{raw}'")),
    }
}

fn normalize_file_access_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "ALLOW" | "AGENT_SETTING_POLICY_ALLOW" => Ok("AGENT_SETTING_POLICY_ALLOW"),
        "ASK" | "AGENT_SETTING_POLICY_ASK" => Ok("AGENT_SETTING_POLICY_ASK"),
        "DENY" | "AGENT_SETTING_POLICY_DENY" => Ok("AGENT_SETTING_POLICY_DENY"),
        _ => Err(format!("Unsupported nonWorkspaceFileAccessPolicy '{raw}'")),
    }
}

fn normalize_browser_js_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "DISABLED" | "BROWSER_JS_EXECUTION_POLICY_DISABLED" => {
            Ok("BROWSER_JS_EXECUTION_POLICY_DISABLED")
        }
        "ASK" | "BROWSER_JS_EXECUTION_POLICY_ASK" => Ok("BROWSER_JS_EXECUTION_POLICY_ASK"),
        "ENABLED" | "ALLOW_TRUSTED" | "BROWSER_JS_EXECUTION_POLICY_ENABLED" => {
            Ok("BROWSER_JS_EXECUTION_POLICY_ENABLED")
        }
        _ => Err(format!("Unsupported browserJsExecutionPolicy '{raw}'")),
    }
}

/// Applies Desktop App policy updates to `~/.gemini/config/config.json` while preserving all unknown keys.
pub fn apply_desktop_policy_patch_to_config_map(
    root: &mut Map<String, Value>,
    patch: &AgyDesktopPolicyPatch,
) -> Result<(), String> {
    let mut user_settings = root
        .get("userSettings")
        .and_then(|v| v.as_object())
        .cloned()
        .unwrap_or_default();

    if let Some(ref raw) = patch.permission_preset {
        let wire = normalize_permission_preset_wire(raw)?;
        user_settings.insert("permissionPreset".to_string(), Value::String(wire.to_string()));
    }
    if let Some(ref raw) = patch.auto_execution_policy {
        let wire = normalize_auto_execution_wire(raw)?;
        user_settings.insert(
            "autoExecutionPolicy".to_string(),
            Value::String(wire.to_string()),
        );
    }
    if let Some(enabled) = patch.enable_terminal_sandbox {
        user_settings.insert("enableTerminalSandbox".to_string(), Value::Bool(enabled));
    }
    if let Some(ref raw) = patch.non_workspace_file_access_policy {
        let wire = normalize_file_access_wire(raw)?;
        user_settings.insert(
            "nonWorkspaceFileAccessPolicy".to_string(),
            Value::String(wire.to_string()),
        );
    }
    if let Some(ref raw) = patch.browser_js_execution_policy {
        let wire = normalize_browser_js_wire(raw)?;
        user_settings.insert(
            "browserJsExecutionPolicy".to_string(),
            Value::String(wire.to_string()),
        );
    }
    if let Some(enabled) = patch.remote_control_enabled {
        user_settings.insert("remoteControlEnabled".to_string(), Value::Bool(enabled));
    }

    root.insert("userSettings".to_string(), Value::Object(user_settings));
    Ok(())
}

pub fn update_agy_desktop_policies(
    patch: &AgyDesktopPolicyPatch,
) -> Result<AgyDesktopAppPolicies, String> {
    let (path, mut root) = load_agy_shared_config_root()?;
    apply_desktop_policy_patch_to_config_map(&mut root, patch)?;
    write_dated_json_backup(&path, 5);
    save_agy_shared_config_root(&path, root)?;
    Ok(read_agy_desktop_app_policies())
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
            let enabled = obj
                .get("enabled")
                .and_then(Value::as_bool)
                .unwrap_or(true);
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
        _ => a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()),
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
    let raw = fs::read_to_string(&hooks_path)
        .map_err(|e| format!("Failed reading hooks.json: {e}"))?;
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
    atomic_write_text_file(&hooks_path, &format!("{serialized}\n"))?;
    Ok(read_agy_hook_groups())
}

/// Builds the full Antigravity CLI Admin Overview for Hub Settings -> Agents.
pub async fn inspect_agy_admin_overview(workspace_path: Option<&str>) -> AgyAdminOverview {
    let cli = agy::resolve_cli_path();
    let mut version = cached_cli_version();
    let mut custom_agents = cached_custom_agents();
    let mut plugins = Vec::new();
    let mut conversations = AgyConversationStorageOverview::default();
    let mut remote_control = AgyRemoteControlStatus::default();

    if let Some(ref cli_path) = cli {
        let ver_fut = async {
            if version.is_some() {
                return None;
            }
            run_agy_subcommand(cli_path, &["--version"], 8).await.ok()
        };
        let agents_fut = run_agy_subcommand(cli_path, &["agents"], 10);
        let plugins_fut = run_agy_subcommand(cli_path, &["plugin", "list", "--json"], 12);
        let conv_fut = run_agy_subcommand(
            cli_path,
            &["conversations", "list", "--limit", "10", "--sort", "size"],
            10,
        );
        let rc_fut = run_agy_subcommand(cli_path, &["remote-control", "status"], 8);

        let (ver_out, agents_out, plugins_out, conv_out, rc_out) =
            tokio::join!(ver_fut, agents_fut, plugins_fut, conv_fut, rc_fut);

        if let Some(out) = ver_out {
            let v = out.lines().next().unwrap_or("").trim().to_string();
            if !v.is_empty() {
                if let Ok(mut g) = cached_cli_version_store().write() {
                    *g = Some(v.clone());
                }
                version = Some(v);
            }
        }
        if let Ok(out) = agents_out {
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
        if let Ok(out) = plugins_out {
            plugins = parse_agy_plugins_json(&out);
        }
        if let Ok(out) = conv_out {
            conversations = parse_agy_conversations_list(&out);
        }
        if let Ok(out) = rc_out {
            remote_control = parse_agy_remote_control_status(&out);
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
                    args: Vec::new(),
                    env_keys: Vec::new(),
                    header_keys: Vec::new(),
                    managed_by_plugin: true,
                });
            }
        }
    }

    if cli.is_some() && cached_account_tier().is_none() {
        let _ = probe_agy_account_tier().await;
    }

    let ws_path_clean = workspace_path
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
    let ws_ref = ws_path_clean.as_deref();

    let permissions = read_agy_cli_permissions();
    let skills = list_agy_skills(ws_ref);
    let custom_agent_entries = list_agy_custom_agents(ws_ref, &custom_agents);
    let rules = list_agy_rule_files(ws_ref);
    let desktop_policies = read_agy_desktop_app_policies();
    let sidecars = read_agy_sidecars();
    let hook_groups = read_agy_hook_groups();
    let mic_serve = get_agy_mic_serve_status();
    let mcp_cfg = agy_mcp_config_path().to_string_lossy().to_string();
    let hooks_cfg = crate::agy_hooks::antigravity_hooks_json_path()
        .to_string_lossy()
        .to_string();

    AgyAdminOverview {
        cli_available: cli.is_some(),
        cli_version: version,
        account_tier: cached_account_tier(),
        workspace_path: ws_path_clean.map(|p| p.to_string_lossy().to_string()),
        custom_agents,
        custom_agent_entries,
        plugins,
        skills,
        rules,
        mcp_servers,
        permissions,
        conversations,
        remote_control,
        desktop_policies,
        sidecars,
        hook_groups,
        mic_serve,
        mcp_config_path: mcp_cfg,
        hooks_json_path: hooks_cfg,
    }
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
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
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
    if clean.is_empty() || clean.chars().any(|c| c.is_control()) || clean.contains([';', '&', '|']) {
        return Err("Invalid plugin target".into());
    }
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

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
        "validate" => run_agy_subcommand(&cli, &["plugin", "validate", clean, "--json"], 20).await?,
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

pub async fn manage_agy_plugin(
    action: &str,
    target: &str,
    workspace_path: Option<&str>,
) -> Result<(String, AgyAdminOverview), String> {
    manage_agy_plugin_with_marketplace(action, target, None, workspace_path).await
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
            return Err(format!("Invalid HTTP header '{trimmed}' (expected Key: Value)"));
        };
        if k.trim().is_empty() {
            return Err(format!("Invalid HTTP header '{trimmed}' (missing header name)"));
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
            return Err(format!("Invalid env entry '{trimmed}' (expected KEY=VALUE)"));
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
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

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

/// Runs `agy conversations compact|clean` safely with validation.
pub async fn run_agy_conversations_action(
    action: &str,
    older_than: Option<&str>,
    keep_recent: Option<u32>,
    dry_run: bool,
    ids: &[String],
) -> Result<(String, AgyConversationStorageOverview), String> {
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut cli_args: Vec<String> = vec!["conversations".into()];
    match action {
        "compact" => {
            cli_args.push("compact".into());
            if dry_run {
                cli_args.push("--dry-run".into());
            } else {
                cli_args.push("--yes".into());
            }
        }
        "delete_backups" => {
            cli_args.push("compact".into());
            cli_args.push("--delete-backups".into());
            cli_args.push("--yes".into());
        }
        "undo_compact" => {
            cli_args.push("compact".into());
            cli_args.push("--undo".into());
            cli_args.push("--yes".into());
        }
        "clean" => {
            cli_args.push("clean".into());
            if dry_run {
                cli_args.push("--dry-run".into());
            } else {
                cli_args.push("--yes".into());
            }
            if let Some(dur) = older_than.map(str::trim).filter(|s| !s.is_empty()) {
                if !dur.chars().all(|c| c.is_ascii_alphanumeric()) {
                    return Err("Invalid duration format".into());
                }
                cli_args.push("--older-than".into());
                cli_args.push(dur.to_string());
            }
            if let Some(keep) = keep_recent {
                cli_args.push("--keep-recent".into());
                cli_args.push(keep.to_string());
            }
        }
        other => return Err(format!("Unsupported conversations action: {other}")),
    }

    for id in ids {
        let clean_id = id.trim();
        if !clean_id.is_empty() {
            if !clean_id
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '-')
            {
                return Err(format!("Invalid conversation ID '{clean_id}'"));
            }
            cli_args.push(clean_id.to_string());
        }
    }

    let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
    let out = run_agy_subcommand(&cli, &refs, 45).await?;
    let list_out = run_agy_subcommand(
        &cli,
        &["conversations", "list", "--limit", "10", "--sort", "size"],
        10,
    )
    .await
    .unwrap_or_default();
    let overview = parse_agy_conversations_list(&list_out);
    Ok((out, overview))
}

/// Validates an Antigravity conversation ID before passing it to `agy conversations clean`.
pub fn validate_agy_conversation_id(raw: &str) -> Result<String, String> {
    let clean = raw.trim();
    if clean.len() < 4 || clean.len() > 128 || clean.starts_with('-') {
        return Err("Invalid Antigravity conversation ID.".into());
    }
    if !clean
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err("Invalid Antigravity conversation ID.".into());
    }
    Ok(clean.to_string())
}

/// Permanently deletes specific Antigravity conversations on disk via `agy conversations clean --yes <id...>`.
pub async fn delete_agy_conversations(
    ids: &[String],
) -> Result<(Vec<String>, Vec<(String, String)>), String> {
    let mut unique_ids = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for raw in ids {
        let valid = validate_agy_conversation_id(raw)?;
        if seen.insert(valid.clone()) {
            unique_ids.push(valid);
        }
    }
    if unique_ids.is_empty() {
        return Err("At least one conversation ID is required.".into());
    }
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut deleted = Vec::new();
    let mut failed = Vec::new();
    for chunk in unique_ids.chunks(25) {
        let mut args: Vec<&str> = vec!["conversations", "clean", "--yes"];
        args.extend(chunk.iter().map(String::as_str));
        match run_agy_subcommand(&cli, &args, 45).await {
            Ok(_) => deleted.extend(chunk.iter().cloned()),
            Err(_) => {
                // Fall back to single-ID clean so an already-deleted ID doesn't block valid siblings.
                for id in chunk {
                    match run_agy_subcommand(&cli, &["conversations", "clean", "--yes", id], 20)
                        .await
                    {
                        Ok(_) => deleted.push(id.clone()),
                        Err(err) if err.to_ascii_lowercase().contains("not found") => {
                            deleted.push(id.clone());
                        }
                        Err(err) => failed.push((id.clone(), err)),
                    }
                }
            }
        }
    }
    Ok((deleted, failed))
}

/// Starts or stops the `agy remote-control` background daemon.
pub async fn manage_agy_remote_control(
    action: &str,
    instance_name: Option<&str>,
    session_scoped: bool,
) -> Result<(String, AgyRemoteControlStatus), String> {
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let mut cli_args: Vec<String> = vec!["remote-control".into()];
    match action {
        "start" => {
            cli_args.push("start".into());
            if session_scoped {
                cli_args.push("--session".into());
            }
            if let Some(name) = instance_name.map(str::trim).filter(|s| !s.is_empty()) {
                if name.chars().any(|c| c.is_control()) || name.contains([';', '&', '|']) {
                    return Err("Invalid instance name".into());
                }
                cli_args.push("--name".into());
                cli_args.push(name.to_string());
            }
        }
        "stop" => cli_args.push("stop".into()),
        other => return Err(format!("Unsupported remote-control action: {other}")),
    }
    let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
    let out = run_agy_subcommand(&cli, &refs, 20).await?;
    let status_raw = run_agy_subcommand(&cli, &["remote-control", "status"], 8)
        .await
        .unwrap_or_default();
    Ok((out, parse_agy_remote_control_status(&status_raw)))
}

pub async fn read_agy_changelog() -> Result<String, String> {
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let out = run_agy_subcommand(&cli, &["changelog"], 12).await?;
    if out.chars().count() > 14_000 {
        let truncated: String = out.chars().take(14_000).collect();
        Ok(format!("{truncated}\n\n…(truncated to 14,000 characters)"))
    } else {
        Ok(out)
    }
}

pub async fn run_agy_install() -> Result<String, String> {
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    run_agy_subcommand(&cli, &["install"], 30).await
}

pub fn validate_mic_serve_addr(addr: &str) -> Result<String, String> {
    let clean = addr.trim();
    if clean.is_empty() {
        return Ok("127.0.0.1:4713".to_string());
    }
    let Some((host, port_str)) = clean.split_once(':') else {
        return Err("Mic-serve address must be `127.0.0.1:<port>` or `localhost:<port>`".into());
    };
    let host_lower = host.trim().to_ascii_lowercase();
    if host_lower != "127.0.0.1" && host_lower != "localhost" {
        return Err("Mic-serve address must bind strictly to loopback (`127.0.0.1` or `localhost`)".into());
    }
    let port: u16 = port_str
        .trim()
        .parse()
        .map_err(|_| "Mic-serve port must be a valid number between 1024 and 65535".to_string())?;
    if port < 1024 {
        return Err("Mic-serve port must be 1024 or higher".into());
    }
    Ok(format!("{host_lower}:{port}"))
}

struct ManagedMicServe {
    child: Child,
    addr: String,
    pid: u32,
}

fn managed_mic_serve_store() -> &'static Mutex<Option<ManagedMicServe>> {
    static STORE: OnceLock<Mutex<Option<ManagedMicServe>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(None))
}

pub fn get_agy_mic_serve_status() -> AgyMicServeStatus {
    let mut guard = managed_mic_serve_store().lock().unwrap();
    if let Some(ref mut proc_entry) = *guard {
        match proc_entry.child.try_wait() {
            Ok(None) => {
                return AgyMicServeStatus {
                    running: true,
                    addr: proc_entry.addr.clone(),
                    pid: Some(proc_entry.pid),
                };
            }
            _ => {
                *guard = None;
            }
        }
    }
    AgyMicServeStatus {
        running: false,
        addr: "127.0.0.1:4713".to_string(),
        pid: None,
    }
}

pub fn start_agy_mic_serve(addr: Option<&str>) -> Result<AgyMicServeStatus, String> {
    let clean_addr = validate_mic_serve_addr(addr.unwrap_or(""))?;
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut guard = managed_mic_serve_store().lock().unwrap();
    if let Some(ref mut existing) = *guard {
        if existing.child.try_wait().ok().flatten().is_none() {
            if existing.addr == clean_addr {
                return Ok(AgyMicServeStatus {
                    running: true,
                    addr: existing.addr.clone(),
                    pid: Some(existing.pid),
                });
            }
            let pid = existing.pid;
            let _ = kill_owned_child_tree(pid);
            let _ = existing.child.wait();
        }
        *guard = None;
    }

    let mut cmd = crate::agents::silent_std_command(cli);
    cmd.args(["mic-serve", "--addr", &clean_addr])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let child = cmd
        .spawn()
        .map_err(|e| format!("Failed starting `agy mic-serve`: {e}"))?;
    let pid = child.id();
    *guard = Some(ManagedMicServe {
        child,
        addr: clean_addr.clone(),
        pid,
    });
    Ok(AgyMicServeStatus {
        running: true,
        addr: clean_addr,
        pid: Some(pid),
    })
}

pub fn stop_agy_mic_serve() -> AgyMicServeStatus {
    let entry = {
        let mut guard = managed_mic_serve_store().lock().unwrap();
        guard.take()
    };
    if let Some(mut proc_entry) = entry {
        let _ = kill_owned_child_tree(proc_entry.pid);
        let _ = proc_entry.child.wait();
    }
    AgyMicServeStatus {
        running: false,
        addr: "127.0.0.1:4713".to_string(),
        pid: None,
    }
}

pub async fn ask_agy_btw(
    workspace_path: Option<&str>,
    conversation_id: Option<&str>,
    question: &str,
) -> Result<String, String> {
    let clean_q = question.trim();
    if clean_q.is_empty() {
        return Err("Question cannot be empty".into());
    }
    let cli = agy::resolve_cli_path()
        .ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut cmd = silent_tokio_command(cli);
    agy::apply_no_browser_tokio_env(&mut cmd);
    if let Some(ws) = workspace_path
        .map(str::trim)
        .filter(|s| !s.is_empty() && Path::new(s).is_dir())
    {
        cmd.current_dir(ws);
    }
    if let Some(cid) = conversation_id.map(str::trim).filter(|s| {
        !s.is_empty()
            && !s.starts_with("pending-")
            && !s.starts_with("session-")
            && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
    }) {
        cmd.args(["--conversation", cid]);
    }
    let prompt_arg = format!("/btw {clean_q}");
    cmd.args(["--output-format", "json", "-p", &prompt_arg])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = tokio::time::timeout(Duration::from_secs(60), cmd.output())
        .await
        .map_err(|_| "Timed out waiting for `/btw` answer".to_string())?
        .map_err(|e| format!("Failed running `/btw`: {e}"))?;

    let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if !output.status.success() && stdout.is_empty() {
        return Err(if stderr.is_empty() {
            "`agy /btw` exited with error".into()
        } else {
            stderr
        });
    }
    if let Ok(val) = serde_json::from_str::<Value>(&stdout) {
        for key in ["response", "result", "text", "content"] {
            if let Some(s) = val.get(key).and_then(Value::as_str).map(str::trim).filter(|s| !s.is_empty()) {
                return Ok(s.to_string());
            }
        }
        if let Some(s) = val.pointer("/command/data/response").and_then(Value::as_str).map(str::trim).filter(|s| !s.is_empty()) {
            return Ok(s.to_string());
        }
    }
    if stdout.is_empty() && !stderr.is_empty() {
        Ok(stderr)
    } else {
        Ok(stdout)
    }
}

pub fn refresh_cached_custom_agents_from_cli() {
    if let Some(cli_path) = agy::resolve_cli_path() {
        if let Ok(out) = crate::agents::silent_std_command(&cli_path).arg("agents").output() {
            if out.status.success() {
                let raw = String::from_utf8_lossy(&out.stdout);
                let list: Vec<String> = raw
                    .lines()
                    .map(str::trim)
                    .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
                    .map(str::to_string)
                    .collect();
                if let Ok(mut g) = cached_custom_agents_store().write() {
                    *g = list;
                }
            }
        }
    }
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

        let multiline = "---\nname: agy-custom\ndescription: >-\n  Multi-line description\n  with details.\n---\n# Body";
        let (m_name, m_desc) = parse_skill_md_frontmatter(multiline).unwrap();
        assert_eq!(m_name, "agy-custom");
        assert_eq!(m_desc, "Multi-line description with details.");
    }

    #[test]
    fn builds_agy_mcp_add_args_correctly_for_http_and_stdio() {
        let http_args = build_agy_mcp_add_args(
            "linear",
            "https://mcp.linear.app/mcp",
            &[],
            &[],
            &["Authorization: Bearer secret".to_string()],
        )
        .unwrap();
        assert_eq!(
            http_args,
            vec![
                "mcp",
                "add",
                "--type",
                "http",
                "--header",
                "Authorization: Bearer secret",
                "linear",
                "https://mcp.linear.app/mcp"
            ]
        );
        assert!(!http_args.contains(&"--transport".to_string()));

        let stdio_args = build_agy_mcp_add_args(
            "github",
            "npx",
            &["-y".to_string(), "@modelcontextprotocol/server-github".to_string()],
            &["GITHUB_TOKEN=ghp_123".to_string()],
            &[],
        )
        .unwrap();
        assert_eq!(
            stdio_args,
            vec![
                "mcp",
                "add",
                "--type",
                "stdio",
                "--env",
                "GITHUB_TOKEN=ghp_123",
                "github",
                "--",
                "npx",
                "-y",
                "@modelcontextprotocol/server-github"
            ]
        );
    }

    #[test]
    fn collects_workspace_skills_and_enforces_path_containment() {
        let tmp = env::temp_dir().join(format!("nova-ws-skill-{}", uuid::Uuid::new_v4()));
        let skill_dir = tmp.join(".agents").join("skills").join("deploy-check");
        fs::create_dir_all(&skill_dir).unwrap();
        let skill_file = skill_dir.join("SKILL.md");
        fs::write(
            &skill_file,
            "---\nname: deploy-check\ndescription: Run preflight checks\n---\n# Steps\n",
        )
        .unwrap();

        let skills = collect_workspace_skill_entries(&tmp);
        assert_eq!(skills.len(), 1);
        assert_eq!(skills[0].name, "deploy-check");
        assert_eq!(skills[0].scope, "workspace");

        let ws_str = tmp.to_string_lossy().to_string();
        assert!(validate_customization_path(
            &skill_file.to_string_lossy(),
            Some(&ws_str),
            false
        )
        .is_ok());

        let traversal = format!("{}\\.agents\\..\\outside.txt", tmp.display());
        assert!(validate_customization_path(&traversal, Some(&ws_str), false).is_err());

        let outside = env::temp_dir().join("outside-secret.txt");
        assert!(
            validate_customization_path(&outside.to_string_lossy(), Some(&ws_str), false).is_err()
        );

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn parses_conversations_list_and_remote_control_status() {
        let conv_raw = "Saved conversations: 93 (total 75.4 MB)\n\nID                                    SIZE     MODIFIED          STATUS  TITLE\n7a40568a-9360-471a-9c15-1592b917046e  11.5 MB  2026-11-25 14:13  idle    Nova Account Switcher\nShowing 1 of 93 conversations (use --limit 0 to show all).\n";
        let conv = parse_agy_conversations_list(conv_raw);
        assert_eq!(conv.count, 93);
        assert_eq!(conv.total_size, "75.4 MB");
        assert_eq!(conv.items.len(), 1);
        assert_eq!(conv.items[0].id, "7a40568a-9360-471a-9c15-1592b917046e");
        assert_eq!(conv.items[0].size, "11.5 MB");
        assert_eq!(conv.items[0].title, "Nova Account Switcher");

        let rc_stopped = parse_agy_remote_control_status(
            "Daemon status: not registered\nInstance name: not assigned yet; the daemon generates one on its first start.\n",
        );
        assert!(!rc_stopped.registered);
        assert!(!rc_stopped.running);
        assert_eq!(rc_stopped.instance_name, None);

        let rc_running = parse_agy_remote_control_status(
            "Daemon status: running (pid 1234)\nInstance name: ONGKUNG-LAPTOP\n",
        );
        assert!(rc_running.registered);
        assert!(rc_running.running);
        assert_eq!(rc_running.instance_name.as_deref(), Some("ONGKUNG-LAPTOP"));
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

    #[test]
    fn customization_crud_creates_reads_writes_deletes_nested_skills_agents_and_rules() {
        let tmp = env::temp_dir().join(format!("nova-agy-cust-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(tmp.join(".agents")).unwrap();
        let ws = tmp.to_string_lossy().to_string();

        // Slugify checks
        assert_eq!(slugify_kebab_name("  Deploy Check_v2 ").unwrap(), "deploy-check-v2");
        assert!(slugify_kebab_name("---").is_err());

        // Create nested workspace skill inside already-existing `.agents` dir (Windows \\?\ bug guard)
        let skill_path = create_agy_skill(
            "workspace",
            Some(&ws),
            "Deploy Check",
            "Run \"safe\" deploy",
            "# Steps\n1. Check\n",
        )
        .unwrap();
        assert!(Path::new(&skill_path).is_file());
        let skill_body = read_customization_file(&skill_path, Some(&ws)).unwrap();
        assert!(skill_body.contains("name: deploy-check"));

        // Duplicate creation fails cleanly
        assert!(create_agy_skill("workspace", Some(&ws), "Deploy Check", "Dup", "").is_err());

        // Write update & read back
        let updated_skill = format!("{skill_body}\n2. Verify\n");
        write_customization_file(&skill_path, &updated_skill, Some(&ws)).unwrap();
        assert!(read_customization_file(&skill_path, Some(&ws))
            .unwrap()
            .contains("2. Verify"));

        // Delete skill cleans empty parent directory
        let skill_parent = Path::new(&skill_path).parent().unwrap().to_path_buf();
        delete_customization_file(&skill_path, Some(&ws)).unwrap();
        assert!(!Path::new(&skill_path).exists());
        assert!(!skill_parent.exists());

        // Custom workspace agent create -> list -> delete
        let agent_path = create_agy_custom_agent(
            "workspace",
            Some(&ws),
            "Security Reviewer",
            "",
            "Review diffs carefully.",
        )
        .unwrap();
        let listed_agents = list_agy_custom_agents(Some(&tmp), &[]);
        assert!(listed_agents
            .iter()
            .any(|a| a.name == "security-reviewer" && a.scope == "workspace" && a.editable));
        delete_customization_file(&agent_path, Some(&ws)).unwrap();

        // Workspace rules listing + create/delete
        let ws_agents_md = tmp.join("AGENTS.md");
        write_customization_file(&ws_agents_md.to_string_lossy(), "# Workspace rules\nLine 2\n", Some(&ws))
            .unwrap();
        let rules = list_agy_rule_files(Some(&tmp));
        let ws_rule_entry = rules.iter().find(|r| r.id == "ws:AGENTS.md").unwrap();
        assert!(ws_rule_entry.exists);
        assert_eq!(ws_rule_entry.line_count, 2);

        // Path containment guards: null byte, traversal, outside path, readonly plugin write refusal
        assert!(validate_customization_path("bad\0path.md", Some(&ws), false).is_err());
        assert!(validate_customization_path(&format!("{}\\.agents\\..\\x.md", tmp.display()), Some(&ws), false).is_err());
        let readonly_plugin = gemini_root_dir().join("config").join("plugins").join("fake").join("SKILL.md");
        assert!(validate_customization_path(&readonly_plugin.to_string_lossy(), Some(&ws), false).is_err());

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn settings_mutations_preserve_existing_keys_and_detect_orchestrator_changes() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "model": "Gemini 4 Neon (High)",
            "colorScheme": "adaptive",
            "orchestrator": { "customFlag": true }
        }))
        .unwrap();

        // Orchestrator changes return true on first write, false on identical repeat
        assert!(apply_orchestrator_to_settings_map(
            &mut root,
            Some("gemini-4-neon-xhigh"),
            Some("claude-sonnet-5-5-high")
        ));
        assert!(!apply_orchestrator_to_settings_map(
            &mut root,
            Some("gemini-4-neon-xhigh"),
            Some("claude-sonnet-5-5-high")
        ));
        assert!(!apply_orchestrator_to_settings_map(&mut root, Some("  "), None));
        assert_eq!(root["orchestrator"]["planner"], "gemini-4-neon-xhigh");
        assert_eq!(root["orchestrator"]["executor"], "claude-sonnet-5-5-high");
        assert_eq!(root["orchestrator"]["customFlag"], true);
        assert_eq!(root["colorScheme"], "adaptive");

        // Permission rules add/dedup/remove & validation
        apply_permission_rule_to_settings_map(&mut root, "add", "allow", "command(git status)").unwrap();
        apply_permission_rule_to_settings_map(&mut root, "add", "allow", "command(git status)").unwrap();
        apply_permission_rule_to_settings_map(&mut root, "add", "deny", "command(rm -rf)").unwrap();
        assert_eq!(root["permissions"]["allow"], json!(["command(git status)"]));
        assert_eq!(root["permissions"]["deny"], json!(["command(rm -rf)"]));
        apply_permission_rule_to_settings_map(&mut root, "remove", "allow", "command(git status)").unwrap();
        assert_eq!(root["permissions"]["allow"], json!([]));
        assert!(apply_permission_rule_to_settings_map(&mut root, "add", "invalid", "x").is_err());
        assert!(apply_permission_rule_to_settings_map(&mut root, "nope", "allow", "x").is_err());
        assert!(apply_permission_rule_to_settings_map(&mut root, "add", "allow", "   ").is_err());

        // Trusted workspace case-insensitive dedup + trailing slash trim + removal
        apply_trusted_workspace_to_settings_map(&mut root, "add", r"C:\Repo\One\").unwrap();
        apply_trusted_workspace_to_settings_map(&mut root, "add", r"c:\repo\one").unwrap();
        assert_eq!(root["trustedWorkspaces"], json!([r"C:\Repo\One"]));
        apply_trusted_workspace_to_settings_map(&mut root, "remove", r"C:\REPO\ONE/").unwrap();
        assert_eq!(root["trustedWorkspaces"], json!([]));
    }

    #[test]
    fn mcp_add_args_rejects_invalid_inputs_and_parses_desktop_app_policies() {
        assert!(build_agy_mcp_add_args("", "npx", &[], &[], &[]).is_err());
        assert!(build_agy_mcp_add_args("srv", "", &[], &[], &[]).is_err());
        assert!(build_agy_mcp_add_args("srv", "npx", &[], &["NO_EQUALS".into()], &[]).is_err());
        assert!(build_agy_mcp_add_args("srv", "https://mcp.example.com", &[], &[], &["BadHeader".into()]).is_err());

        let tmp = env::temp_dir().join(format!("nova-app-pol-{}", uuid::Uuid::new_v4()));
        let projects_dir = tmp.join("projects");
        fs::create_dir_all(&projects_dir).unwrap();
        fs::write(
            tmp.join("config.json"),
            serde_json::to_string_pretty(&json!({
                "userSettings": {
                    "permissionPreset": "AGENT_PERMISSION_PRESET_AUTO",
                    "autoExecutionPolicy": "AUTO",
                    "enableTerminalSandbox": true,
                    "nonWorkspaceFileAccessPolicy": "ASK",
                    "browserJsExecutionPolicy": "ALLOW_TRUSTED",
                    "remoteControlEnabled": true,
                    "globalPermissionGrants": {
                        "allow": ["command(git status)"],
                        "deny": ["command(sudo)"]
                    }
                }
            }))
            .unwrap(),
        )
        .unwrap();
        fs::write(
            projects_dir.join("p1.json"),
            serde_json::to_string_pretty(&json!({
                "id": "p1",
                "name": "NOVA",
                "projectResources": {
                    "resources": [
                        { "gitFolder": { "folderUri": "file:///c%3A/Users/ongch/Desktop/NOVA" } }
                    ]
                },
                "settings": {
                    "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO",
                    "enableTerminalSandbox": false
                }
            }))
            .unwrap(),
        )
        .unwrap();

        let pol = read_agy_desktop_app_policies_from_dir(&tmp);
        assert_eq!(pol.permission_preset, "auto");
        assert_eq!(pol.enable_terminal_sandbox, Some(true));
        assert_eq!(pol.global_allow_grants, vec!["command(git status)"]);
        assert_eq!(pol.global_deny_grants, vec!["command(sudo)"]);
        assert_eq!(pol.projects.len(), 1);
        assert_eq!(pol.projects[0].name, "NOVA");
        assert_eq!(pol.projects[0].permission_preset.as_deref(), Some("turbo"));
        assert_eq!(pol.projects[0].sandbox_enabled, Some(false));
        assert!(pol.projects[0]
            .folder_path
            .as_deref()
            .unwrap()
            .to_ascii_lowercase()
            .ends_with("desktop\\nova"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn shared_permission_mutations_preserve_unrecognized_config_json_keys_and_handle_fresh_installs() {
        let mut rich = json!({
            "plugins": { "canva": { "enabled": true } },
            "sidecars": { "enabled": true },
            "customField": "keep-me",
            "userSettings": {
                "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO",
                "voiceName": "Tari",
                "globalPermissionGrants": {
                    "allow": ["command(git status)"]
                }
            }
        })
        .as_object()
        .unwrap()
        .clone();

        apply_shared_permission_rule_to_config_map(&mut rich, "add", "allow", "command(npm test)").unwrap();
        apply_shared_permission_rule_to_config_map(&mut rich, "add", "allow", "command(npm test)").unwrap();
        apply_shared_permission_rule_to_config_map(&mut rich, "add", "ask", "write_file(src/)").unwrap();
        assert_eq!(rich["plugins"]["canva"]["enabled"], true);
        assert_eq!(rich["sidecars"]["enabled"], true);
        assert_eq!(rich["customField"], "keep-me");
        assert_eq!(rich["userSettings"]["permissionPreset"], "AGENT_PERMISSION_PRESET_TURBO");
        assert_eq!(rich["userSettings"]["voiceName"], "Tari");
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["allow"],
            json!(["command(git status)", "command(npm test)"])
        );
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["ask"],
            json!(["write_file(src/)"])
        );

        apply_shared_permission_rule_to_config_map(&mut rich, "remove", "allow", "command(git status)").unwrap();
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["allow"],
            json!(["command(npm test)"])
        );

        let mut fresh = Map::new();
        apply_shared_permission_rule_to_config_map(&mut fresh, "add", "deny", "command(rm -rf /)").unwrap();
        assert_eq!(
            fresh["userSettings"]["globalPermissionGrants"]["deny"],
            json!(["command(rm -rf /)"])
        );
    }

    #[test]
    fn parses_rule_md_frontmatter_description_and_summary_and_skips_frontmatter_in_preview() {
        let with_desc = "---\ndescription: \"Workspace build & test rules\"\n---\n# Rules\nAlways run tests.";
        assert_eq!(
            parse_rule_md_frontmatter_summary(with_desc).as_deref(),
            Some("Workspace build & test rules")
        );
        assert_eq!(
            strip_leading_yaml_frontmatter(with_desc).trim(),
            "# Rules\nAlways run tests."
        );

        let with_multiline_summary = "---\nsummary: >-\n  Multi-line rule\n  guidance.\n---\nBody line";
        assert_eq!(
            parse_rule_md_frontmatter_summary(with_multiline_summary).as_deref(),
            Some("Multi-line rule guidance.")
        );
        assert_eq!(
            strip_leading_yaml_frontmatter(with_multiline_summary).trim(),
            "Body line"
        );

        let plain = "# Rules\nNo frontmatter here.";
        assert_eq!(parse_rule_md_frontmatter_summary(plain), None);
        assert_eq!(strip_leading_yaml_frontmatter(plain), plain);
    }

    #[test]
    fn discover_plugin_auth_providers_omits_secrets() {
        let tmp = env::temp_dir().join(format!("nova-plugin-auth-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        fs::write(
            tmp.join("auth.json"),
            serde_json::to_string_pretty(&json!({
                "providers": {
                    "google": {
                        "type": "oauth2",
                        "domains": ["gmail.googleapis.com"],
                        "clis": ["gmail"],
                        "oauth2": {
                            "clientId": "public-client-id",
                            "clientSecret": "SUPER_SECRET_DO_NOT_LEAK"
                        }
                    }
                }
            }))
            .unwrap(),
        )
        .unwrap();

        let providers = discover_plugin_auth_providers(&tmp.to_string_lossy());
        assert_eq!(providers.len(), 1);
        assert_eq!(providers[0].provider, "google");
        assert_eq!(providers[0].auth_type, "oauth2");
        assert_eq!(providers[0].clis, vec!["gmail"]);
        assert_eq!(providers[0].domains, vec!["gmail.googleapis.com"]);
        let serialized = serde_json::to_string(&providers).unwrap();
        assert!(!serialized.contains("SUPER_SECRET_DO_NOT_LEAK"));
        assert!(!serialized.contains("clientSecret"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn custom_models_and_tui_prefs_preserve_unknown_settings_keys() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "enableTelemetry": false,
            "unknownSetting": { "nested": 42 },
            "customModels": [
                {
                    "id": "gemini-api://gemini-2.5-pro",
                    "name": "Direct Pro",
                    "extraMeta": "keep"
                }
            ]
        }))
        .unwrap();

        apply_custom_model_to_settings_map(
            &mut root,
            &AgyCustomModelEntry {
                id: "gemini-api://gemini-2.5-pro".to_string(),
                name: Some("Direct Pro Updated".to_string()),
                url: Some("gemini-api://gemini-2.5-pro".to_string()),
                api_key_env: Some("GEMINI_API_KEY".to_string()),
                thinking_level: Some("xhigh".to_string()),
            },
        )
        .unwrap();
        apply_custom_model_to_settings_map(
            &mut root,
            &AgyCustomModelEntry {
                id: "local-qwen".to_string(),
                name: Some("Local Qwen".to_string()),
                url: Some("http://127.0.0.1:11434/v1".to_string()),
                api_key_env: None,
                thinking_level: Some("max".to_string()),
            },
        )
        .unwrap();

        assert_eq!(root["unknownSetting"]["nested"], 42);
        assert_eq!(root["enableTelemetry"], false);
        assert_eq!(root["customModels"].as_array().unwrap().len(), 2);
        assert_eq!(root["customModels"][0]["extraMeta"], "keep");
        assert_eq!(root["customModels"][0]["name"], "Direct Pro Updated");
        assert_eq!(root["customModels"][0]["thinkingLevel"], "xhigh");

        remove_custom_model_from_settings_map(&mut root, "local-qwen").unwrap();
        assert_eq!(root["customModels"].as_array().unwrap().len(), 1);

        apply_tui_prefs_to_settings_map(&mut root, Some("adaptive"), Some("vim")).unwrap();
        assert_eq!(root["colorScheme"], "adaptive");
        assert_eq!(root["editorMode"], "vim");
        assert!(apply_tui_prefs_to_settings_map(&mut root, Some("neon"), None).is_err());
        assert!(apply_tui_prefs_to_settings_map(&mut root, None, Some("emacs")).is_err());
    }

    #[test]
    fn desktop_policy_patch_preserves_unknown_config_keys() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "plugins": { "gmail": { "installedFrom": { "version": "0.0.7" } } },
            "sidecars": { "swarm/swarm_board": { "projectId": "p-1", "schemaVersion": 1 } },
            "userSettings": {
                "voiceName": "Tari",
                "customThemeSeedsDark": { "accent": "#fff" },
                "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO"
            }
        }))
        .unwrap();

        let patch = AgyDesktopPolicyPatch {
            permission_preset: Some("auto".to_string()),
            auto_execution_policy: Some("EAGER".to_string()),
            enable_terminal_sandbox: Some(true),
            non_workspace_file_access_policy: Some("ASK".to_string()),
            browser_js_execution_policy: Some("DISABLED".to_string()),
            remote_control_enabled: Some(false),
        };
        apply_desktop_policy_patch_to_config_map(&mut root, &patch).unwrap();

        assert_eq!(root["plugins"]["gmail"]["installedFrom"]["version"], "0.0.7");
        assert_eq!(root["sidecars"]["swarm/swarm_board"]["projectId"], "p-1");
        assert_eq!(root["userSettings"]["voiceName"], "Tari");
        assert_eq!(root["userSettings"]["customThemeSeedsDark"]["accent"], "#fff");
        assert_eq!(root["userSettings"]["permissionPreset"], "AGENT_PERMISSION_PRESET_AUTO");
        assert_eq!(root["userSettings"]["autoExecutionPolicy"], "CASCADE_COMMANDS_AUTO_EXECUTION_EAGER");
        assert_eq!(root["userSettings"]["enableTerminalSandbox"], true);
        assert_eq!(root["userSettings"]["nonWorkspaceFileAccessPolicy"], "AGENT_SETTING_POLICY_ASK");
        assert_eq!(root["userSettings"]["browserJsExecutionPolicy"], "BROWSER_JS_EXECUTION_POLICY_DISABLED");
        assert_eq!(root["userSettings"]["remoteControlEnabled"], false);

        let bad = AgyDesktopPolicyPatch {
            permission_preset: Some("bogus".to_string()),
            ..Default::default()
        };
        assert!(apply_desktop_policy_patch_to_config_map(&mut root, &bad).is_err());
    }

    #[test]
    fn core_json_configs_validate_json_and_block_delete() {
        let settings = agy_cli_settings_path();
        let config = agy_shared_config_path();
        let hooks = crate::agy_hooks::antigravity_hooks_json_path();
        let mcp = agy_mcp_config_path();

        for p in [&settings, &config, &hooks, &mcp] {
            let s = p.to_string_lossy().to_string();
            assert!(validate_customization_path(&s, None, false).is_ok());
            assert!(delete_customization_file(&s, None).is_err());
        }

        // Write validation rejects malformed JSON or array root without mutating real files
        let settings_str = settings.to_string_lossy().to_string();
        assert!(write_customization_file(&settings_str, "{ bad json", None).is_err());
        assert!(write_customization_file(&settings_str, "[1, 2, 3]", None).is_err());
    }

    #[test]
    fn mic_serve_addr_requires_loopback() {
        assert_eq!(validate_mic_serve_addr("").unwrap(), "127.0.0.1:4713");
        assert_eq!(
            validate_mic_serve_addr("localhost:4999").unwrap(),
            "localhost:4999"
        );
        assert!(validate_mic_serve_addr("0.0.0.0:4713").is_err());
        assert!(validate_mic_serve_addr("192.168.1.5:4713").is_err());
        assert!(validate_mic_serve_addr("127.0.0.1:80").is_err());
        assert!(validate_mic_serve_addr("127.0.0.1").is_err());
    }

    #[test]
    fn validate_agy_conversation_id_and_delete_guard() {
        assert_eq!(
            validate_agy_conversation_id(" 7a40568a-9360-471a-9c15-1592b917046e ").unwrap(),
            "7a40568a-9360-471a-9c15-1592b917046e"
        );
        for bad in ["", "abc", "--yes", "--older-than", "../foo", "a/b", "id with spaces"] {
            assert!(
                validate_agy_conversation_id(bad).is_err(),
                "expected invalid id rejection for {bad:?}"
            );
        }
    }
}
