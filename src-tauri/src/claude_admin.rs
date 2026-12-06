//! Claude Code settings, customization, MCP/plugin/permission admin, and Desktop App inspection.
//! Settings and file writes are explicit, backed up with timestamps, and strictly contained within
//! the active Claude profile directory (`CLAUDE_CONFIG_DIR`) or chosen workspace.
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::BTreeSet;
use std::fs;
use std::path::{Component, Path, PathBuf};

fn home() -> Result<PathBuf, String> {
    std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
        .ok_or_else(|| "USERPROFILE is unavailable".into())
}

fn resolve_config_dir(config_dir: Option<&Path>) -> Result<PathBuf, String> {
    config_dir
        .map(PathBuf::from)
        .ok_or_else(|| "Could not determine the active NOVA Claude profile directory".to_string())
}

fn config_path(config_dir: Option<&Path>) -> Result<PathBuf, String> {
    Ok(resolve_config_dir(config_dir)?.join("settings.json"))
}

fn claude_json_path(config_dir: Option<&Path>) -> Result<PathBuf, String> {
    Ok(resolve_config_dir(config_dir)?.join(".claude.json"))
}

fn hook_binary() -> Option<PathBuf> {
    std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .map(|p| p.join("NOVA/bin/nova-hook.exe"))
        .filter(|p| p.is_file())
}

pub fn desktop_paths() -> Vec<PathBuf> {
    let mut v = Vec::new();
    if let Some(a) = std::env::var_os("APPDATA") {
        v.push(PathBuf::from(a).join("Claude/claude_desktop_config.json"))
    }
    if let Some(l) = std::env::var_os("LOCALAPPDATA") {
        v.push(PathBuf::from(l).join(
            "Packages/Claude_pzs8sxrjxfjjc/LocalCache/Roaming/Claude/claude_desktop_config.json",
        ))
    }
    v
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaudeAdminEntry {
    pub name: String,
    pub path: String,
    pub scope: String,
    pub size_bytes: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modified: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub customization_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ClaudePermissions {
    pub default_mode: String,
    #[serde(default)]
    pub allow: Vec<String>,
    #[serde(default)]
    pub ask: Vec<String>,
    #[serde(default)]
    pub deny: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaudeMcpServer {
    pub name: String,
    pub transport: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default)]
    pub args: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ClaudeStorage {
    pub count: usize,
    pub total_bytes: u64,
    #[serde(default)]
    pub items: Vec<ClaudeAdminEntry>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Overview {
    pub home: String,
    pub config_dir: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub workspace_path: Option<String>,
    pub settings_path: String,
    pub settings_exists: bool,
    pub authenticated: Option<bool>,
    pub desktop_app_detected: bool,
    pub desktop_config_paths: Vec<String>,
    pub hook_binary_path: Option<String>,
    pub hook_binary_exists: bool,
    pub hooks_installed: bool,
    pub backup_files: Vec<String>,
    pub skills: Vec<ClaudeAdminEntry>,
    pub agents: Vec<ClaudeAdminEntry>,
    pub rules: Vec<ClaudeAdminEntry>,
    pub plugins: Vec<ClaudeAdminEntry>,
    pub mcp_servers: Vec<ClaudeMcpServer>,
    pub permissions: ClaudePermissions,
    pub storage: ClaudeStorage,
}

fn path_inside(path: &Path, root: &Path) -> bool {
    let normalize = |target: &Path| -> Option<PathBuf> {
        let mut prefix = Vec::new();
        let mut tail = Vec::new();
        let mut cur = target;
        while !cur.exists() {
            let name = cur.file_name()?.to_os_string();
            tail.push(name);
            cur = cur.parent()?;
        }
        let mut base = fs::canonicalize(cur).ok()?;
        for part in tail.into_iter().rev() {
            base.push(part);
        }
        for comp in base.components() {
            prefix.push(comp);
        }
        Some(prefix.into_iter().collect())
    };
    let (Some(p), Some(r)) = (normalize(path), normalize(root)) else {
        return false;
    };
    p.starts_with(r)
}

fn safe_relative_name(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 80 {
        return Err("Name must be 1-80 characters.".into());
    }
    let rel = Path::new(trimmed);
    if rel.is_absolute()
        || trimmed.contains('\\')
        || trimmed.contains('/')
        || trimmed.contains('\0')
    {
        return Err("Name cannot contain path separators or traversal.".into());
    }
    for comp in rel.components() {
        match comp {
            Component::Normal(s) if s != "." && s != ".." => {}
            _ => return Err("Name contains invalid path segments.".into()),
        }
    }
    Ok(trimmed.to_string())
}

fn safe_identifier(raw: &str, kind: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > 80
        || trimmed.chars().any(|c| matches!(c, '\0' | '\n' | '\r' | '/' | '\\'))
    {
        return Err(format!("Invalid {kind} name."));
    }
    Ok(trimmed.to_string())
}

fn backup_file(path: &Path) -> Result<(), String> {
    if !path.is_file() {
        return Ok(());
    }
    let Some(parent) = path.parent() else {
        return Ok(());
    };
    let fname = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("file");
    let stamp = chrono::Utc::now().format("%Y%m%d-%H%M%S-%3f");
    let backup = parent.join(format!("{fname}.nova-backup-{stamp}"));
    fs::copy(path, &backup).map_err(|e| format!("Could not back up {fname}: {e}"))?;
    let mut old: Vec<_> = fs::read_dir(parent)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| {
            e.file_name()
                .to_string_lossy()
                .starts_with(&format!("{fname}.nova-backup-"))
        })
        .collect();
    old.sort_by_key(|e| e.metadata().and_then(|m| m.modified()).ok());
    while old.len() > 12 {
        let e = old.remove(0);
        let _ = fs::remove_file(e.path());
    }
    Ok(())
}

fn read_json_object(path: &Path) -> Result<Value, String> {
    if !path.exists() {
        return Ok(json!({}));
    }
    let bytes = fs::read(path).map_err(|e| format!("Could not read {}: {e}", path.display()))?;
    let val = serde_json::from_slice::<Value>(&bytes)
        .map_err(|e| format!("Invalid JSON in {}: {e}", path.display()))?;
    if !val.is_object() {
        return Err(format!("Expected JSON object in {}", path.display()));
    }
    Ok(val)
}

fn write_json_object(path: &Path, val: &Value) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Could not create directory: {e}"))?;
    }
    backup_file(path)?;
    let bytes = serde_json::to_vec_pretty(val).map_err(|e| e.to_string())?;
    fs::write(path, bytes).map_err(|e| format!("Could not write {}: {e}", path.display()))
}

fn entry_from_file(
    name: String,
    path: PathBuf,
    scope: &str,
    customization_name: Option<String>,
    session_id: Option<String>,
) -> Option<ClaudeAdminEntry> {
    let meta = fs::metadata(&path).ok()?;
    let modified = meta
        .modified()
        .ok()
        .map(|t| chrono::DateTime::<chrono::Utc>::from(t).to_rfc3339());
    Some(ClaudeAdminEntry {
        name,
        path: path.to_string_lossy().to_string(),
        scope: scope.to_string(),
        size_bytes: meta.len(),
        modified,
        enabled: None,
        customization_name,
        session_id,
    })
}

fn collect_skills_in_root(root: &Path, scope: &str, out: &mut Vec<ClaudeAdminEntry>) {
    // <root>/skills/<name>/SKILL.md
    if let Ok(dirs) = fs::read_dir(root.join("skills")) {
        for dir in dirs.flatten() {
            let p = dir.path();
            if p.is_dir() {
                let skill_file = p.join("SKILL.md");
                if skill_file.is_file() {
                    let cname = dir.file_name().to_string_lossy().to_string();
                    if let Some(e) = entry_from_file(
                        format!("{cname}/SKILL.md"),
                        skill_file,
                        scope,
                        Some(cname),
                        None,
                    ) {
                        out.push(e);
                    }
                }
            } else if p.extension().and_then(|x| x.to_str()) == Some("md") {
                let cname = p
                    .file_stem()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                if let Some(e) = entry_from_file(
                    dir.file_name().to_string_lossy().to_string(),
                    p,
                    scope,
                    Some(cname),
                    None,
                ) {
                    out.push(e);
                }
            }
        }
    }
    // <root>/commands/<name>.md
    if let Ok(files) = fs::read_dir(root.join("commands")) {
        for f in files.flatten() {
            let p = f.path();
            if p.is_file() && p.extension().and_then(|x| x.to_str()) == Some("md") {
                let cname = p
                    .file_stem()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                if let Some(e) = entry_from_file(
                    f.file_name().to_string_lossy().to_string(),
                    p,
                    scope,
                    Some(cname),
                    None,
                ) {
                    out.push(e);
                }
            }
        }
    }
}

fn collect_agents_in_root(root: &Path, scope: &str, out: &mut Vec<ClaudeAdminEntry>) {
    if let Ok(files) = fs::read_dir(root.join("agents")) {
        for f in files.flatten() {
            let p = f.path();
            if p.is_file() && p.extension().and_then(|x| x.to_str()) == Some("md") {
                let cname = p
                    .file_stem()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                if let Some(e) = entry_from_file(
                    f.file_name().to_string_lossy().to_string(),
                    p,
                    scope,
                    Some(cname),
                    None,
                ) {
                    out.push(e);
                }
            }
        }
    }
}

fn parse_mcp_servers(val: &Value, out: &mut Vec<ClaudeMcpServer>, seen: &mut BTreeSet<String>) {
    let Some(obj) = val.get("mcpServers").and_then(Value::as_object) else {
        return;
    };
    for (name, cfg) in obj {
        if !seen.insert(name.clone()) {
            continue;
        }
        let url = cfg
            .get("url")
            .and_then(Value::as_str)
            .map(str::to_string);
        let command = cfg
            .get("command")
            .and_then(Value::as_str)
            .map(str::to_string);
        let transport = if url.is_some() {
            cfg.get("type")
                .or_else(|| cfg.get("transport"))
                .and_then(Value::as_str)
                .unwrap_or("http")
                .to_string()
        } else {
            "stdio".to_string()
        };
        let args = cfg
            .get("args")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default();
        out.push(ClaudeMcpServer {
            name: name.clone(),
            transport,
            command,
            url,
            args,
        });
    }
}

fn collect_storage_jsonl(dir: &Path, out: &mut Vec<ClaudeAdminEntry>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let p = entry.path();
        if p.is_dir() {
            collect_storage_jsonl(&p, out);
        } else if p.extension().and_then(|x| x.to_str()) == Some("jsonl") {
            let sid = p
                .file_stem()
                .map(|s| s.to_string_lossy().to_string())
                .filter(|s| !s.is_empty());
            if let Some(item) = entry_from_file(
                entry.file_name().to_string_lossy().to_string(),
                p,
                "global",
                None,
                sid,
            ) {
                out.push(item);
            }
        }
    }
}

/// Fast non-blocking check for whether NOVA's Claude hooks are configured in `config_dir/settings.json`.
pub fn are_hooks_installed(config_dir: Option<&Path>) -> bool {
    let Ok(p) = config_path(config_dir) else {
        return false;
    };
    let Ok(bytes) = fs::read(&p) else {
        return false;
    };
    let Ok(settings) = serde_json::from_slice::<Value>(&bytes) else {
        return false;
    };
    settings
        .pointer("/hooks")
        .and_then(Value::as_object)
        .map(|o| {
            o.values()
                .any(|x| x.to_string().contains("--source claude"))
        })
        .unwrap_or(false)
}

pub fn inspect_with_workspace(
    config_dir: Option<&Path>,
    workspace: Option<&str>,
) -> Result<Overview, String> {
    let h = home().unwrap_or_else(|_| PathBuf::from("."));
    let cfg_root = resolve_config_dir(config_dir)?;
    let p = cfg_root.join("settings.json");
    let cj_path = cfg_root.join(".claude.json");
    let settings = fs::read(&p)
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .unwrap_or_default();
    let claude_json = fs::read(&cj_path)
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .unwrap_or_default();
    let paths = desktop_paths();
    let hook = hook_binary();
    let entries = are_hooks_installed(Some(&cfg_root));
    let backups = fs::read_dir(&cfg_root)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| {
            e.file_name()
                .to_string_lossy()
                .starts_with("settings.json.nova-backup-")
        })
        .map(|e| e.path().to_string_lossy().to_string())
        .collect();

    let ws_clean = workspace
        .map(str::trim)
        .filter(|s| !s.is_empty() && Path::new(s).is_dir())
        .map(str::to_string);

    let mut skills = Vec::new();
    collect_skills_in_root(&cfg_root, "global", &mut skills);
    if let Some(ref ws) = ws_clean {
        collect_skills_in_root(&Path::new(ws).join(".claude"), "workspace", &mut skills);
    }

    let mut agents = Vec::new();
    collect_agents_in_root(&cfg_root, "global", &mut agents);
    if let Some(ref ws) = ws_clean {
        collect_agents_in_root(&Path::new(ws).join(".claude"), "workspace", &mut agents);
    }

    let mut rules = Vec::new();
    let global_claude_md = cfg_root.join("CLAUDE.md");
    if global_claude_md.is_file() {
        if let Some(e) = entry_from_file("CLAUDE.md".into(), global_claude_md, "global", None, None)
        {
            rules.push(e);
        }
    }
    if let Some(ref ws) = ws_clean {
        let ws_root = Path::new(ws);
        let top_md = ws_root.join("CLAUDE.md");
        if top_md.is_file() {
            if let Some(e) = entry_from_file("CLAUDE.md".into(), top_md, "workspace", None, None) {
                rules.push(e);
            }
        }
        let nested_md = ws_root.join(".claude").join("CLAUDE.md");
        if nested_md.is_file() {
            if let Some(e) =
                entry_from_file(".claude/CLAUDE.md".into(), nested_md, "workspace", None, None)
            {
                rules.push(e);
            }
        }
    }

    let mut plugin_names = BTreeSet::new();
    let mut plugins = Vec::new();
    if let Some(ep) = settings.get("enabledPlugins").and_then(Value::as_object) {
        for (name, val) in ep {
            plugin_names.insert(name.clone());
            plugins.push(ClaudeAdminEntry {
                name: name.clone(),
                path: p.to_string_lossy().to_string(),
                scope: "global".to_string(),
                size_bytes: 0,
                modified: None,
                enabled: Some(val.as_bool().unwrap_or(false)),
                customization_name: Some(name.clone()),
                session_id: None,
            });
        }
    }
    let installed_plugins_path = cfg_root.join("plugins").join("installed_plugins.json");
    if let Ok(bytes) = fs::read(&installed_plugins_path) {
        if let Ok(ip) = serde_json::from_slice::<Value>(&bytes) {
            if let Some(obj) = ip
                .get("plugins")
                .and_then(Value::as_object)
                .or_else(|| ip.as_object())
            {
                for name in obj.keys() {
                    if !plugin_names.contains(name) {
                        plugin_names.insert(name.clone());
                        plugins.push(ClaudeAdminEntry {
                            name: name.clone(),
                            path: installed_plugins_path.to_string_lossy().to_string(),
                            scope: "global".to_string(),
                            size_bytes: 0,
                            modified: None,
                            enabled: Some(false),
                            customization_name: Some(name.clone()),
                            session_id: None,
                        });
                    }
                }
            }
        }
    }

    let mut mcp_servers = Vec::new();
    let mut mcp_seen = BTreeSet::new();
    parse_mcp_servers(&claude_json, &mut mcp_servers, &mut mcp_seen);
    parse_mcp_servers(&settings, &mut mcp_servers, &mut mcp_seen);

    let perm_obj = settings.get("permissions").and_then(Value::as_object);
    let read_str_list = |key: &str| -> Vec<String> {
        perm_obj
            .and_then(|o| o.get(key))
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default()
    };
    let permissions = ClaudePermissions {
        default_mode: perm_obj
            .and_then(|o| o.get("defaultMode"))
            .and_then(Value::as_str)
            .unwrap_or("default")
            .to_string(),
        allow: read_str_list("allow"),
        ask: read_str_list("ask"),
        deny: read_str_list("deny"),
    };

    let mut storage_items = Vec::new();
    collect_storage_jsonl(&cfg_root.join("projects"), &mut storage_items);
    storage_items.sort_by(|a, b| b.modified.cmp(&a.modified));
    let total_bytes: u64 = storage_items.iter().map(|i| i.size_bytes).sum();
    let storage = ClaudeStorage {
        count: storage_items.len(),
        total_bytes,
        items: storage_items,
    };

    Ok(Overview {
        home: h.to_string_lossy().into(),
        config_dir: cfg_root.to_string_lossy().into(),
        workspace_path: ws_clean,
        settings_path: p.to_string_lossy().into(),
        settings_exists: p.exists(),
        authenticated: crate::agents::claude_cli::resolve_cli_path()
            .map(|cli| crate::agents::claude_cli::probe_signed_in_at(&cli, config_dir)),
        desktop_app_detected: paths.iter().any(|x| x.exists()),
        desktop_config_paths: paths
            .iter()
            .map(|x| x.to_string_lossy().to_string())
            .collect(),
        hook_binary_path: hook.as_ref().map(|x| x.to_string_lossy().to_string()),
        hook_binary_exists: hook.is_some(),
        hooks_installed: entries,
        backup_files: backups,
        skills,
        agents,
        rules,
        plugins,
        mcp_servers,
        permissions,
        storage,
    })
}

pub fn inspect(config_dir: Option<&Path>) -> Result<Overview, String> {
    inspect_with_workspace(config_dir, None)
}

pub fn collect_workspace_skills(
    config_dir: Option<&Path>,
    workspace: Option<&str>,
) -> Vec<crate::models::SlashCommandItem> {
    let mut seen = BTreeSet::new();
    let mut items = Vec::new();
    let mut push_entries = |entries: Vec<ClaudeAdminEntry>, desc: &str| {
        for e in entries {
            if let Some(name) = e.customization_name {
                let slash = if name.starts_with('/') {
                    name
                } else {
                    format!("/{name}")
                };
                if seen.insert(slash.clone()) {
                    items.push(crate::models::SlashCommandItem {
                        name: slash,
                        description: format!("{} ({})", desc, e.scope),
                    });
                }
            }
        }
    };
    let mut global_skills = Vec::new();
    if let Some(dir) = config_dir {
        collect_skills_in_root(dir, "global", &mut global_skills);
    }
    push_entries(global_skills, "Claude skill");

    if let Some(ws) = workspace.map(str::trim).filter(|s| !s.is_empty()) {
        let mut ws_skills = Vec::new();
        collect_skills_in_root(&Path::new(ws).join(".claude"), "workspace", &mut ws_skills);
        push_entries(ws_skills, "Claude workspace skill");
    }
    items
}

fn customization_target(
    cfg_root: &Path,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<(PathBuf, PathBuf), String> {
    let allowed_root = match scope {
        "global" => cfg_root.to_path_buf(),
        "workspace" => {
            let ws = workspace
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Choose a workspace first.".to_string())?;
            let ws_path = PathBuf::from(ws);
            if !ws_path.is_dir() {
                return Err("Selected workspace directory does not exist.".into());
            }
            ws_path
        }
        _ => return Err("Unsupported customization scope.".into()),
    };

    let base_root = if scope == "global" {
        cfg_root.to_path_buf()
    } else {
        allowed_root.join(".claude")
    };

    let target = match kind {
        "rules" => {
            if scope == "global" {
                cfg_root.join("CLAUDE.md")
            } else {
                let top = allowed_root.join("CLAUDE.md");
                if top.is_file() {
                    top
                } else {
                    allowed_root.join(".claude").join("CLAUDE.md")
                }
            }
        }
        "skill" => {
            let clean = safe_relative_name(
                name.ok_or_else(|| "A skill name is required.".to_string())?,
            )?;
            let dir_skill = base_root.join("skills").join(&clean).join("SKILL.md");
            let cmd_skill = base_root.join("commands").join(format!("{clean}.md"));
            if !dir_skill.is_file() && cmd_skill.is_file() {
                cmd_skill
            } else {
                dir_skill
            }
        }
        "agent" => {
            let clean = safe_relative_name(
                name.ok_or_else(|| "An agent name is required.".to_string())?,
            )?;
            base_root.join("agents").join(format!("{clean}.md"))
        }
        _ => return Err("Unsupported Claude customization kind.".into()),
    };

    if !path_inside(&target, &allowed_root) {
        return Err("Customization path escaped its allowed root.".into());
    }
    Ok((target, allowed_root))
}

pub fn read_customization(
    config_dir: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<String, String> {
    let cfg_root = resolve_config_dir(config_dir)?;
    let (path, _) = customization_target(&cfg_root, workspace, kind, scope, name)?;
    fs::read_to_string(path).map_err(|e| format!("Could not read customization: {e}"))
}

pub fn write_customization(
    config_dir: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
    content: &str,
) -> Result<(), String> {
    if content.len() > 1024 * 1024 {
        return Err("Customization content exceeds the 1 MB limit.".into());
    }
    let cfg_root = resolve_config_dir(config_dir)?;
    let (path, _) = customization_target(&cfg_root, workspace, kind, scope, name)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    backup_file(&path)?;
    fs::write(path, content).map_err(|e| format!("Could not save customization: {e}"))
}

pub fn delete_customization(
    config_dir: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<(), String> {
    let cfg_root = resolve_config_dir(config_dir)?;
    let (path, _) = customization_target(&cfg_root, workspace, kind, scope, name)?;
    if path.is_file() {
        backup_file(&path)?;
        fs::remove_file(path).map_err(|e| format!("Could not delete customization: {e}"))?;
    }
    Ok(())
}

pub fn save_permissions(
    config_dir: Option<&Path>,
    permissions: ClaudePermissions,
) -> Result<(), String> {
    if !matches!(
        permissions.default_mode.as_str(),
        "default" | "acceptEdits" | "plan" | "bypassPermissions"
    ) {
        return Err("Unsupported Claude permission mode.".into());
    }
    let sanitize_rules = |list: Vec<String>| -> Result<Vec<Value>, String> {
        list.into_iter()
            .map(|r| {
                let s = r.trim().to_string();
                if s.is_empty() || s.contains('\0') {
                    Err("Permission rules must be non-empty valid strings.".into())
                } else {
                    Ok(Value::String(s))
                }
            })
            .collect()
    };
    let allow = sanitize_rules(permissions.allow)?;
    let ask = sanitize_rules(permissions.ask)?;
    let deny = sanitize_rules(permissions.deny)?;

    let path = config_path(config_dir)?;
    let mut root = read_json_object(&path)?;
    let obj = root.as_object_mut().ok_or("Invalid settings object")?;
    let perm_val = obj.entry("permissions").or_insert_with(|| json!({}));
    if !perm_val.is_object() {
        return Err("Claude permissions config is not a JSON object; left unchanged.".into());
    }
    let perm_map = perm_val.as_object_mut().unwrap();
    perm_map.insert("defaultMode".into(), Value::String(permissions.default_mode));
    perm_map.insert("allow".into(), Value::Array(allow));
    perm_map.insert("ask".into(), Value::Array(ask));
    perm_map.insert("deny".into(), Value::Array(deny));
    write_json_object(&path, &root)
}

pub fn manage_mcp(
    config_dir: Option<&Path>,
    action: &str,
    server: Option<ClaudeMcpServer>,
) -> Result<(), String> {
    let path = claude_json_path(config_dir)?;
    let mut root = read_json_object(&path)?;
    let obj = root.as_object_mut().ok_or("Invalid .claude.json root")?;
    let servers_val = obj.entry("mcpServers").or_insert_with(|| json!({}));
    let servers = servers_val
        .as_object_mut()
        .ok_or("Claude mcpServers must be a JSON object.")?;

    match action {
        "remove" => {
            let name = safe_identifier(
                server.as_ref().map(|s| s.name.as_str()).unwrap_or_default(),
                "MCP server",
            )?;
            if servers.remove(&name).is_none() {
                // Also remove from settings.json if present there
                let s_path = config_path(config_dir)?;
                if s_path.is_file() {
                    let mut s_root = read_json_object(&s_path)?;
                    if s_root
                        .get_mut("mcpServers")
                        .and_then(Value::as_object_mut)
                        .and_then(|m| m.remove(&name))
                        .is_some()
                    {
                        return write_json_object(&s_path, &s_root);
                    }
                }
                return Err(format!("MCP server '{name}' was not found."));
            }
        }
        "add" => {
            let server = server.ok_or_else(|| "MCP server details are required.".to_string())?;
            let name = safe_identifier(&server.name, "MCP server")?;
            if servers.contains_key(&name) {
                return Err(format!("MCP server '{name}' already exists."));
            }
            let entry = if server.transport == "http" {
                let url = server.url.as_deref().unwrap_or_default().trim();
                if !(url.starts_with("http://") || url.starts_with("https://")) {
                    return Err("HTTP MCP servers need an http:// or https:// URL.".into());
                }
                json!({ "type": "http", "url": url })
            } else if server.transport == "stdio" {
                let command = server
                    .command
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .ok_or_else(|| "A stdio MCP command is required.".to_string())?;
                json!({ "command": command, "args": server.args })
            } else {
                return Err("MCP transport must be stdio or http.".into());
            };
            servers.insert(name, entry);
        }
        _ => return Err("Unsupported MCP action.".into()),
    }
    write_json_object(&path, &root)
}

pub fn toggle_plugin(config_dir: Option<&Path>, name: &str, enabled: bool) -> Result<(), String> {
    let clean = safe_identifier(name, "plugin")?;
    let path = config_path(config_dir)?;
    let mut root = read_json_object(&path)?;
    let obj = root.as_object_mut().ok_or("Invalid settings object")?;
    let ep_val = obj
        .entry("enabledPlugins")
        .or_insert_with(|| Value::Object(Map::new()));
    let ep = ep_val
        .as_object_mut()
        .ok_or("Claude enabledPlugins config must be a JSON object.")?;
    ep.insert(clean, Value::Bool(enabled));
    write_json_object(&path, &root)
}

pub fn remove_storage_session(config_dir: Option<&Path>, session_id: &str) -> Result<(), String> {
    let cfg_root = resolve_config_dir(config_dir)?;
    let id = session_id.trim();
    if id.len() < 4
        || id.len() > 120
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err("Invalid Claude session ID.".into());
    }
    let projects_root = cfg_root.join("projects");
    let mut items = Vec::new();
    collect_storage_jsonl(&projects_root, &mut items);
    let Some(item) = items
        .into_iter()
        .find(|i| i.session_id.as_deref() == Some(id))
    else {
        return Err("Claude session file was not found.".into());
    };
    let path = PathBuf::from(item.path);
    if !path_inside(&path, &projects_root) {
        return Err("Refusing to delete a file outside Claude session storage.".into());
    }
    fs::remove_file(&path).map_err(|e| format!("Could not remove Claude session storage: {e}"))?;
    let companion_dir = path.with_extension("");
    if companion_dir.is_dir() && path_inside(&companion_dir, &projects_root) {
        let _ = fs::remove_dir_all(&companion_dir);
    }
    Ok(())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HookReq {
    pub install: bool,
}

pub fn preview_hooks(install: bool, config_dir: Option<&Path>) -> Result<String, String> {
    let p = config_path(config_dir)?;
    let mut root = if p.exists() {
        serde_json::from_slice::<Value>(&fs::read(&p).map_err(|e| e.to_string())?)
            .map_err(|e| e.to_string())?
    } else {
        json!({})
    };
    if !root.is_object() {
        return Err("Claude settings root must be a JSON object".into());
    }
    let binary = hook_binary().ok_or("NOVA hook binary is missing; build and sync it first")?;
    let cmd = format!(
        "\"{}\" --source claude",
        binary.display().to_string().replace('\\', "/")
    );
    let events = [
        "PreToolUse",
        "PostToolUse",
        "Notification",
        "Stop",
        "SubagentStop",
    ];
    if install {
        let hooks = root
            .as_object_mut()
            .unwrap()
            .entry("hooks")
            .or_insert_with(|| json!({}));
        if !hooks.is_object() {
            return Err("Claude hooks must be an object".into());
        }
        for event in events {
            let list = hooks
                .as_object_mut()
                .unwrap()
                .entry(event)
                .or_insert_with(|| json!([]));
            if !list.is_array() {
                return Err(format!("Claude hooks.{event} must be an array"));
            }
            if !list
                .as_array()
                .unwrap()
                .iter()
                .any(|x| x.to_string().contains("--source claude"))
            {
                list.as_array_mut()
                    .unwrap()
                    .push(json!({"matcher":"*","hooks":[{"type":"command","command":cmd}]}));
            }
        }
    } else if let Some(h) = root.get_mut("hooks").and_then(Value::as_object_mut) {
        for e in events {
            if let Some(a) = h.get_mut(e).and_then(Value::as_array_mut) {
                a.retain(|x| !x.to_string().contains("--source claude"));
            }
        }
    }
    let before = fs::read_to_string(&p).unwrap_or_else(|_| "{}".into());
    let after = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    let a = before.lines().collect::<Vec<_>>();
    let b = after.lines().collect::<Vec<_>>();
    let mut out = format!(
        "--- a/settings.json\n+++ b/settings.json\n@@ -1,{} +1,{} @@\n",
        a.len(),
        b.len()
    );
    for l in a {
        out.push('-');
        out.push_str(l);
        out.push('\n')
    }
    for l in b {
        out.push('+');
        out.push_str(l);
        out.push('\n')
    }
    Ok(out)
}

pub fn set_hooks(install: bool, config_dir: Option<&Path>) -> Result<Value, String> {
    let p = config_path(config_dir)?;
    let mut root = if p.exists() {
        serde_json::from_slice::<Value>(&fs::read(&p).map_err(|e| e.to_string())?)
            .map_err(|e| format!("Invalid Claude settings JSON: {e}"))?
    } else {
        json!({})
    };
    if !root.is_object() {
        return Err("Claude settings root must be a JSON object".into());
    }
    let binary = hook_binary().ok_or("NOVA hook binary is missing; build and sync it first")?;
    let cmd = format!(
        "\"{}\" --source claude",
        binary.display().to_string().replace('\\', "/")
    );
    let events = [
        "PreToolUse",
        "PostToolUse",
        "Notification",
        "Stop",
        "SubagentStop",
    ];
    if install {
        let hooks = root
            .as_object_mut()
            .unwrap()
            .entry("hooks")
            .or_insert_with(|| json!({}));
        if !hooks.is_object() {
            return Err("Claude hooks setting must be an object".into());
        }
        for event in events {
            let arr = hooks
                .as_object_mut()
                .unwrap()
                .entry(event)
                .or_insert_with(|| json!([]));
            if !arr.is_array() {
                return Err(format!("Claude hooks.{event} must be an array"));
            }
            let list = arr.as_array_mut().unwrap();
            if !list
                .iter()
                .any(|x| x.to_string().contains("--source claude"))
            {
                list.push(json!({"matcher":"*","hooks":[{"type":"command","command":cmd}]}));
            }
        }
    } else if let Some(hooks) = root.get_mut("hooks").and_then(Value::as_object_mut) {
        for event in events {
            if let Some(arr) = hooks.get_mut(event).and_then(Value::as_array_mut) {
                arr.retain(|x| !x.to_string().contains("--source claude"));
            }
        }
    }
    let parent = p.parent().unwrap();
    fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    backup_file(&p)?;
    fs::write(
        &p,
        serde_json::to_vec_pretty(&root).map_err(|e| e.to_string())?,
    )
    .map_err(|e| format!("Could not replace Claude settings: {e}"))?;
    Ok(
        json!({"ok":true,"installed":install,"path":p,"preview":"NOVA Claude Code hook entries updated; existing settings and unrelated hooks preserved."}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!(
            "nova-claude-admin-test-{tag}-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn inspects_and_mutates_claude_admin_with_backups_and_containment() {
        let cfg = temp_dir("cfg");
        let ws = temp_dir("ws");

        write_customization(
            Some(&cfg),
            None,
            "skill",
            "global",
            Some("code-review"),
            "# Review Skill\n",
        )
        .unwrap();
        write_customization(
            Some(&cfg),
            Some(&ws.to_string_lossy()),
            "agent",
            "workspace",
            Some("security-auditor"),
            "# Security Auditor\n",
        )
        .unwrap();
        write_customization(
            Some(&cfg),
            Some(&ws.to_string_lossy()),
            "rules",
            "workspace",
            None,
            "# Workspace Rules\n",
        )
        .unwrap();

        assert!(read_customization(Some(&cfg), None, "skill", "global", Some("../escape")).is_err());

        save_permissions(
            Some(&cfg),
            ClaudePermissions {
                default_mode: "acceptEdits".into(),
                allow: vec!["Bash(git status*)".into()],
                ask: vec!["Bash(rm *)".into()],
                deny: vec![],
            },
        )
        .unwrap();

        manage_mcp(
            Some(&cfg),
            "add",
            Some(ClaudeMcpServer {
                name: "context7".into(),
                transport: "http".into(),
                command: None,
                url: Some("https://mcp.context7.com/mcp".into()),
                args: vec![],
            }),
        )
        .unwrap();
        toggle_plugin(Some(&cfg), "demo-plugin", true).unwrap();

        let proj_dir = cfg.join("projects").join("C--repo");
        fs::create_dir_all(&proj_dir).unwrap();
        let sess_file = proj_dir.join("sess-1234.jsonl");
        fs::write(&sess_file, "{\"type\":\"user\"}\n").unwrap();
        let sess_dir = proj_dir.join("sess-1234");
        fs::create_dir_all(&sess_dir).unwrap();
        fs::write(sess_dir.join("agent-sub.jsonl"), "{}\n").unwrap();

        let ov = inspect_with_workspace(Some(&cfg), Some(&ws.to_string_lossy())).unwrap();
        assert_eq!(ov.skills.len(), 1);
        assert_eq!(ov.agents.len(), 1);
        assert_eq!(ov.rules.len(), 1);
        assert_eq!(ov.permissions.default_mode, "acceptEdits");
        assert_eq!(ov.mcp_servers.len(), 1);
        assert_eq!(ov.plugins.len(), 1);
        assert_eq!(ov.storage.count, 2);

        remove_storage_session(Some(&cfg), "sess-1234").unwrap();
        assert!(!sess_file.exists());
        assert!(!sess_dir.exists());
        let ov_after = inspect_with_workspace(Some(&cfg), Some(&ws.to_string_lossy())).unwrap();
        assert_eq!(ov_after.storage.count, 0);

        let _ = fs::remove_dir_all(&cfg);
        let _ = fs::remove_dir_all(&ws);
    }
}
