//! Codex profile, workspace, MCP, permissions, and local storage administration.
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;
use toml_edit::{value, Array, Document, Item, Table};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexAdminEntry {
    pub name: String,
    pub path: String,
    pub scope: String,
    pub size_bytes: u64,
    pub modified: Option<String>,
    pub enabled: Option<bool>,
    pub customization_name: Option<String>,
    pub session_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct CodexPermissions {
    pub sandbox_mode: String,
    pub approval_policy: String,
    pub trusted_dirs: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexMcpServer {
    pub name: String,
    pub transport: String,
    pub command: Option<String>,
    pub url: Option<String>,
    pub args: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct CodexStorage {
    pub count: usize,
    pub total_bytes: u64,
    pub items: Vec<CodexAdminEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexAdminOverview {
    pub home: String,
    pub config_path: String,
    pub workspace_path: Option<String>,
    pub permissions: CodexPermissions,
    pub plugins: Vec<CodexAdminEntry>,
    pub skills: Vec<CodexAdminEntry>,
    pub agents: Vec<CodexAdminEntry>,
    pub rules: Vec<CodexAdminEntry>,
    pub mcp_servers: Vec<CodexMcpServer>,
    pub storage: CodexStorage,
    pub desktop_app_detected: bool,
    pub desktop_config_paths: Vec<String>,
}

fn resolve_home(home: Option<&Path>) -> Result<PathBuf, String> {
    home.map(Path::to_path_buf)
        .or_else(crate::agents::codex_cli::default_codex_home)
        .ok_or_else(|| "Could not determine the Codex home directory.".to_string())
}

fn read_doc(path: &Path) -> Result<Document, String> {
    let raw = fs::read_to_string(path).unwrap_or_default();
    raw.parse::<Document>()
        .map_err(|e| format!("Codex config.toml is invalid TOML: {e}"))
}

fn path_inside(path: &Path, root: &Path) -> bool {
    let candidate = canonicalize_with_missing_tail(path);
    let root = fs::canonicalize(root).unwrap_or_else(|_| root.to_path_buf());
    candidate.starts_with(root)
}

fn canonicalize_with_missing_tail(path: &Path) -> PathBuf {
    if let Ok(p) = fs::canonicalize(path) {
        return p;
    }
    let mut tail = Vec::new();
    let mut cur = path;
    while !cur.exists() {
        let Some(name) = cur.file_name() else { break };
        tail.push(name.to_os_string());
        let Some(parent) = cur.parent() else { break };
        cur = parent;
    }
    let mut out = fs::canonicalize(cur).unwrap_or_else(|_| cur.to_path_buf());
    for part in tail.into_iter().rev() {
        out.push(part);
    }
    out
}

fn entry(path: &Path, scope: &str) -> CodexAdminEntry {
    let name = path
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    let meta = fs::metadata(path).ok();
    CodexAdminEntry {
        name,
        path: path.to_string_lossy().to_string(),
        scope: scope.to_string(),
        size_bytes: meta
            .as_ref()
            .map(|m| if m.is_file() { m.len() } else { 0 })
            .unwrap_or(0),
        modified: meta.and_then(|m| m.modified().ok()).map(format_time),
        enabled: None,
        customization_name: None,
        session_id: path
            .file_name()
            .and_then(|name| name.to_str())
            .and_then(parse_rollout_session_id),
    }
}

fn parse_rollout_session_id(name: &str) -> Option<String> {
    let stem = name.strip_prefix("rollout-")?.strip_suffix(".jsonl")?;
    let parts = stem.rsplit('-').take(5).collect::<Vec<_>>();
    if parts.len() != 5 {
        return None;
    }
    let id = parts.into_iter().rev().collect::<Vec<_>>().join("-");
    let bytes = id.as_bytes();
    if bytes.len() == 36
        && [8, 13, 18, 23].iter().all(|&i| bytes[i] == b'-')
        && bytes
            .iter()
            .enumerate()
            .all(|(i, b)| [8, 13, 18, 23].contains(&i) || b.is_ascii_hexdigit())
    {
        Some(id)
    } else {
        None
    }
}

fn format_time(time: SystemTime) -> String {
    chrono::DateTime::<chrono::Utc>::from(time).to_rfc3339()
}

fn collect_named_files(root: &Path, scope: &str, extension: &str, out: &mut Vec<CodexAdminEntry>) {
    collect_named_files_in(root, root, scope, extension, out);
}

fn collect_named_files_in(
    base: &Path,
    dir: &Path,
    scope: &str,
    extension: &str,
    out: &mut Vec<CodexAdminEntry>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for item in entries.flatten() {
        let path = item.path();
        if item.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
            collect_named_files_in(base, &path, scope, extension, out);
        } else if path.extension().and_then(|v| v.to_str()) == Some(extension) {
            let mut found = entry(&path, scope);
            found.customization_name = path
                .strip_prefix(base)
                .ok()
                .map(|p| p.with_extension("").to_string_lossy().replace('\\', "/"));
            out.push(found);
        }
    }
}

fn collect_skill_files(root: &Path, scope: &str, out: &mut Vec<CodexAdminEntry>) {
    collect_skill_files_in(root, root, scope, out);
}

fn collect_skill_files_in(base: &Path, dir: &Path, scope: &str, out: &mut Vec<CodexAdminEntry>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for item in entries.flatten() {
        let path = item.path();
        if item.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
            collect_skill_files_in(base, &path, scope, out);
        } else if path.file_name().and_then(|v| v.to_str()) == Some("SKILL.md") {
            let mut found = entry(&path, scope);
            found.customization_name = path
                .parent()
                .and_then(|p| p.strip_prefix(base).ok())
                .map(|p| p.to_string_lossy().replace('\\', "/"));
            out.push(found);
        }
    }
}

fn parse_mcp_servers(doc: &Document) -> Vec<CodexMcpServer> {
    let Some(servers) = doc.get("mcp_servers").and_then(Item::as_table) else {
        return Vec::new();
    };
    servers
        .iter()
        .filter_map(|(name, item)| {
            let table = item.as_table()?;
            let command = table
                .get("command")
                .and_then(Item::as_str)
                .map(str::to_string);
            let url = table.get("url").and_then(Item::as_str).map(str::to_string);
            let args = table
                .get("args")
                .and_then(Item::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default();
            Some(CodexMcpServer {
                name: name.to_string(),
                transport: if url.is_some() { "http" } else { "stdio" }.into(),
                command,
                url,
                args,
            })
        })
        .collect()
}

fn scan_storage(home: &Path) -> CodexStorage {
    let mut files = Vec::new();
    collect_named_files(&home.join("sessions"), "global", "jsonl", &mut files);
    // The recursive scanner also sees JSONL payloads inside workspace-attached directories;
    // restrict the storage view to Codex's own sessions root.
    files.retain(|f| Path::new(&f.path).starts_with(home.join("sessions")));
    files.sort_by(|a, b| b.modified.cmp(&a.modified));
    let total_bytes = files.iter().map(|f| f.size_bytes).sum();
    CodexStorage {
        count: files.len(),
        total_bytes,
        items: files,
    }
}

pub fn inspect(home: Option<&Path>, workspace: Option<&str>) -> Result<CodexAdminOverview, String> {
    let home = resolve_home(home)?;
    let config_path = home.join("config.toml");
    let doc = read_doc(&config_path)?;
    let workspace = workspace
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .filter(|p| p.is_dir());
    let mut plugins = Vec::new();
    if let Some(table) = doc.get("plugins").and_then(Item::as_table) {
        for (name, item) in table.iter() {
            if let Some(table) = item.as_table() {
                let mut found = CodexAdminEntry {
                    name: name.to_string(),
                    path: config_path.to_string_lossy().to_string(),
                    scope: "global".into(),
                    size_bytes: 0,
                    modified: None,
                    enabled: table.get("enabled").and_then(Item::as_bool),
                    customization_name: None,
                    session_id: None,
                };
                if found.enabled.is_none() {
                    found.enabled = Some(true);
                }
                plugins.push(found);
            }
        }
    }
    let mut skills = Vec::new();
    collect_skill_files(&home.join("skills"), "global", &mut skills);
    let mut agents = Vec::new();
    collect_named_files(&home.join("agents"), "global", "md", &mut agents);
    let mut rules = Vec::new();
    let global_rules = home.join("AGENTS.md");
    if global_rules.is_file() {
        rules.push(entry(&global_rules, "global"));
    }
    if let Some(ws) = &workspace {
        collect_skill_files(&ws.join(".agents").join("skills"), "workspace", &mut skills);
        collect_named_files(
            &ws.join(".agents").join("agents"),
            "workspace",
            "md",
            &mut agents,
        );
        let workspace_rules = ws.join("AGENTS.md");
        if workspace_rules.is_file() {
            rules.push(entry(&workspace_rules, "workspace"));
        }
    }
    let permissions = CodexPermissions {
        sandbox_mode: doc
            .get("sandbox_mode")
            .and_then(Item::as_str)
            .unwrap_or("workspace-write")
            .to_string(),
        approval_policy: doc
            .get("approval_policy")
            .and_then(Item::as_str)
            .unwrap_or("on-request")
            .to_string(),
        trusted_dirs: doc
            .get("sandbox_workspace_write")
            .and_then(Item::as_table)
            .and_then(|t| t.get("writable_roots"))
            .and_then(Item::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default(),
    };
    let hooks = crate::codex_hooks::inspect(Some(&home))?;
    Ok(CodexAdminOverview {
        home: home.to_string_lossy().to_string(),
        config_path: config_path.to_string_lossy().to_string(),
        workspace_path: workspace.map(|p| p.to_string_lossy().to_string()),
        permissions,
        plugins,
        skills,
        agents,
        rules,
        mcp_servers: parse_mcp_servers(&doc),
        storage: scan_storage(&home),
        desktop_app_detected: hooks.desktop_app_detected,
        desktop_config_paths: hooks.desktop_config_paths,
    })
}

fn backup(path: &Path) -> Result<(), String> {
    if !path.is_file() {
        return Ok(());
    }
    let stamp = format!(
        "{}-{:03}",
        chrono::Local::now().format("%Y%m%d-%H%M%S"),
        SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default()
            .subsec_millis()
    );
    let backup = path.with_file_name(format!(
        "{}.nova-backup-{stamp}",
        path.file_name().unwrap_or_default().to_string_lossy()
    ));
    fs::copy(path, &backup).map_err(|e| format!("Could not back up {}: {e}", path.display()))?;
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    let prefix = format!(
        "{}.nova-backup-",
        path.file_name().unwrap_or_default().to_string_lossy()
    );
    let mut items = fs::read_dir(parent)
        .map_err(|e| e.to_string())?
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with(&prefix))
        .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
        .collect::<Vec<_>>();
    items.sort_by(|a, b| b.0.cmp(&a.0));
    for (_, old) in items.into_iter().skip(3) {
        let _ = fs::remove_file(old);
    }
    Ok(())
}

fn write_config(doc: &Document, path: &Path) -> Result<(), String> {
    backup(path)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    fs::write(path, doc.to_string()).map_err(|e| format!("Could not write Codex config: {e}"))
}

fn safe_name(raw: &str) -> Result<String, String> {
    let name = raw.trim();
    if name.is_empty()
        || name.len() > 64
        || !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
    {
        return Err("Use a name containing only letters, numbers, dashes, or underscores.".into());
    }
    Ok(name.to_string())
}

fn safe_relative_name(raw: &str) -> Result<PathBuf, String> {
    let trimmed = raw.trim().replace('\\', "/");
    if trimmed.is_empty() || trimmed.len() > 240 {
        return Err("A valid name is required.".into());
    }
    let mut path = PathBuf::new();
    for part in trimmed.split('/') {
        if part.is_empty()
            || part == "."
            || part == ".."
            || !part
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'))
        {
            return Err(
                "Use path segments containing only letters, numbers, dots, dashes, or underscores."
                    .into(),
            );
        }
        path.push(part);
    }
    Ok(path)
}

fn customization_path(
    home: &Path,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<PathBuf, String> {
    let base = match (kind, scope) {
        ("rules", "global") => return Ok(home.join("AGENTS.md")),
        ("rules", "workspace") => {
            return workspace
                .map(|w| PathBuf::from(w).join("AGENTS.md"))
                .ok_or_else(|| "Choose a workspace first.".into())
        }
        ("skill", "global") => home.join("skills"),
        ("skill", "workspace") => workspace
            .map(|w| PathBuf::from(w).join(".agents/skills"))
            .ok_or_else(|| "Choose a workspace first.".to_string())?,
        ("agent", "global") => home.join("agents"),
        ("agent", "workspace") => workspace
            .map(|w| PathBuf::from(w).join(".agents/agents"))
            .ok_or_else(|| "Choose a workspace first.".to_string())?,
        _ => return Err("Unsupported Codex customization kind or scope.".into()),
    };
    let name = safe_relative_name(name.ok_or_else(|| "A name is required.".to_string())?)?;
    Ok(if kind == "skill" {
        base.join(name).join("SKILL.md")
    } else {
        base.join(format!("{}.md", name.to_string_lossy()))
    })
}

pub fn read_customization(
    home: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<String, String> {
    let home = resolve_home(home)?;
    let path = customization_path(&home, workspace, kind, scope, name)?;
    let allowed_root = if scope == "global" {
        home.clone()
    } else {
        PathBuf::from(workspace.ok_or_else(|| "Choose a workspace first.".to_string())?)
    };
    if !path_inside(&path, &allowed_root) {
        return Err("Customization path escaped its allowed root.".into());
    }
    fs::read_to_string(path).map_err(|e| format!("Could not read customization: {e}"))
}

pub fn write_customization(
    home: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
    content: &str,
) -> Result<(), String> {
    let home = resolve_home(home)?;
    let path = customization_path(&home, workspace, kind, scope, name)?;
    let allowed_root = if scope == "global" {
        home.clone()
    } else {
        PathBuf::from(workspace.ok_or_else(|| "Choose a workspace first.".to_string())?)
    };
    if !path_inside(&path, &allowed_root) {
        return Err("Customization path escaped its allowed root.".into());
    }
    if content.len() > 1024 * 1024 {
        return Err("Customization content exceeds the 1 MB limit.".into());
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    backup(&path)?;
    fs::write(path, content).map_err(|e| format!("Could not save customization: {e}"))
}

pub fn delete_customization(
    home: Option<&Path>,
    workspace: Option<&str>,
    kind: &str,
    scope: &str,
    name: Option<&str>,
) -> Result<(), String> {
    let home = resolve_home(home)?;
    let path = customization_path(&home, workspace, kind, scope, name)?;
    let allowed_root = if scope == "global" {
        home.clone()
    } else {
        PathBuf::from(workspace.ok_or_else(|| "Choose a workspace first.".to_string())?)
    };
    if !path_inside(&path, &allowed_root) {
        return Err("Customization path escaped its allowed root.".into());
    }
    if path.is_file() {
        backup(&path)?;
        fs::remove_file(&path).map_err(|e| format!("Could not delete customization: {e}"))?;
    }
    Ok(())
}

pub fn save_permissions(home: Option<&Path>, permissions: CodexPermissions) -> Result<(), String> {
    let home = resolve_home(home)?;
    if !matches!(
        permissions.sandbox_mode.as_str(),
        "read-only" | "workspace-write" | "danger-full-access"
    ) {
        return Err("Unsupported Codex sandbox mode.".into());
    }
    if !matches!(
        permissions.approval_policy.as_str(),
        "untrusted" | "on-request" | "on-failure" | "never"
    ) {
        return Err("Unsupported Codex approval policy.".into());
    }
    if permissions
        .trusted_dirs
        .iter()
        .any(|p| p.trim().is_empty() || p.contains('\0'))
    {
        return Err("Trusted directories must be valid non-empty paths.".into());
    }
    let path = home.join("config.toml");
    let mut doc = read_doc(&path)?;
    doc["sandbox_mode"] = value(permissions.sandbox_mode);
    doc["approval_policy"] = value(permissions.approval_policy);
    if doc.get("sandbox_workspace_write").is_some() && !doc["sandbox_workspace_write"].is_table() {
        return Err(
            "sandbox_workspace_write config is not a TOML table; left it unchanged.".into(),
        );
    }
    if !doc
        .get("sandbox_workspace_write")
        .is_some_and(Item::is_table)
    {
        doc["sandbox_workspace_write"] = Item::Table(Table::new());
    }
    let mut roots = Array::new();
    for root in permissions.trusted_dirs {
        roots.push(root);
    }
    doc["sandbox_workspace_write"]["writable_roots"] = value(roots);
    write_config(&doc, &path)
}

pub fn manage_mcp(
    home: Option<&Path>,
    action: &str,
    server: Option<CodexMcpServer>,
) -> Result<(), String> {
    let home = resolve_home(home)?;
    let path = home.join("config.toml");
    let mut doc = read_doc(&path)?;
    if doc.get("mcp_servers").is_some() && !doc["mcp_servers"].is_table() {
        return Err("Codex mcp_servers config is not a TOML table; left it unchanged.".into());
    }
    if !doc.get("mcp_servers").is_some_and(Item::is_table) {
        doc["mcp_servers"] = Item::Table(Table::new());
    }
    match action {
        "remove" => {
            let name = safe_name(server.as_ref().map(|s| s.name.as_str()).unwrap_or_default())?;
            let table = doc["mcp_servers"]
                .as_table_mut()
                .ok_or("MCP configuration is invalid")?;
            if table.remove(&name).is_none() {
                return Err(format!("MCP server '{name}' was not found."));
            }
        }
        "add" => {
            let server = server.ok_or_else(|| "MCP server details are required.".to_string())?;
            let name = safe_name(&server.name)?;
            if doc["mcp_servers"]
                .as_table()
                .is_some_and(|table| table.contains_key(&name))
            {
                return Err(format!("MCP server '{name}' already exists."));
            }
            let mut table = Table::new();
            if server.transport == "http" {
                let url = server.url.as_deref().unwrap_or_default();
                if !(url.starts_with("http://") || url.starts_with("https://")) {
                    return Err("HTTP MCP servers need an http:// or https:// URL.".into());
                }
                table["url"] = value(url);
            } else if server.transport == "stdio" {
                let command = server
                    .command
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .ok_or_else(|| "A stdio MCP command is required.".to_string())?;
                table["command"] = value(command);
                let mut args = Array::new();
                for arg in server.args {
                    args.push(arg);
                }
                table["args"] = value(args);
            } else {
                return Err("MCP transport must be stdio or http.".into());
            }
            doc["mcp_servers"][&name] = Item::Table(table);
        }
        _ => return Err("Unsupported MCP action.".into()),
    }
    write_config(&doc, &path)
}

pub fn toggle_plugin(home: Option<&Path>, name: &str, enabled: bool) -> Result<(), String> {
    let home = resolve_home(home)?;
    let path = home.join("config.toml");
    let mut doc = read_doc(&path)?;
    let name = name.trim();
    if name.is_empty() || name.len() > 200 || name.chars().any(|c| matches!(c, '\0' | '\n' | '\r'))
    {
        return Err("Invalid Codex plugin name.".into());
    }
    let plugin = doc
        .get_mut("plugins")
        .and_then(Item::as_table_mut)
        .and_then(|table| table.get_mut(name))
        .and_then(Item::as_table_mut)
        .ok_or_else(|| format!("Codex plugin '{name}' is not configured."))?;
    plugin["enabled"] = value(enabled);
    write_config(&doc, &path)
}

pub fn remove_storage_session(home: Option<&Path>, session_id: &str) -> Result<(), String> {
    let home = resolve_home(home)?;
    let id = session_id.trim();
    if id.len() < 8
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err("Invalid Codex session ID.".into());
    }
    let sessions_root = home.join("sessions");
    let mut paths = Vec::new();
    collect_rollouts(&sessions_root, &mut paths);
    let Some(path) = paths.into_iter().find(|p| {
        p.file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.ends_with(&format!("{id}.jsonl")))
    }) else {
        return Err("Codex session file was not found.".into());
    };
    if !path_inside(&path, &sessions_root) {
        return Err("Refusing to delete a file outside Codex session storage.".into());
    }
    fs::remove_file(&path).map_err(|e| format!("Could not remove Codex session storage: {e}"))?;
    let index = home.join("session_index.jsonl");
    if let Ok(raw) = fs::read_to_string(&index) {
        let kept = raw
            .lines()
            .filter(|line| {
                serde_json::from_str::<Value>(line)
                    .ok()
                    .and_then(|v| v.get("id").and_then(Value::as_str).map(str::to_string))
                    .as_deref()
                    != Some(id)
            })
            .collect::<Vec<_>>()
            .join("\n");
        backup(&index)?;
        fs::write(
            index,
            if kept.is_empty() {
                String::new()
            } else {
                format!("{kept}\n")
            },
        )
        .map_err(|e| e.to_string())?;
    }
    Ok(())
}

fn collect_rollouts(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for item in entries.flatten() {
        let path = item.path();
        if item.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
            collect_rollouts(&path, out);
        } else if path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with("rollout-") && n.ends_with(".jsonl"))
        {
            out.push(path);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn customization_crud_is_contained_and_config_edits_keep_unrelated_toml() {
        let root = std::env::temp_dir().join(format!("nova-codex-admin-{}", uuid::Uuid::new_v4()));
        let home = root.join(".codex");
        let workspace = root.join("workspace");
        fs::create_dir_all(&home).unwrap();
        fs::create_dir_all(&workspace).unwrap();
        fs::write(home.join("config.toml"), "model = \"gpt-6-luna\"\n[mcp_servers.keep]\ncommand = \"keep\"\n[plugins.\"demo@market\"]\nenabled = true\n").unwrap();
        write_customization(
            Some(&home),
            Some(workspace.to_str().unwrap()),
            "skill",
            "workspace",
            Some("demo"),
            "name: demo\n",
        )
        .unwrap();
        assert!(read_customization(
            Some(&home),
            Some(workspace.to_str().unwrap()),
            "skill",
            "workspace",
            Some("demo")
        )
        .unwrap()
        .contains("name: demo"));
        let overview = inspect(Some(&home), Some(workspace.to_str().unwrap())).unwrap();
        assert!(overview
            .skills
            .iter()
            .any(|entry| entry.scope == "workspace"
                && entry.customization_name.as_deref() == Some("demo")));
        assert!(write_customization(
            Some(&home),
            Some(workspace.to_str().unwrap()),
            "skill",
            "workspace",
            Some("../escape"),
            "bad"
        )
        .is_err());
        save_permissions(
            Some(&home),
            CodexPermissions {
                sandbox_mode: "read-only".into(),
                approval_policy: "on-request".into(),
                trusted_dirs: vec![workspace.to_string_lossy().to_string()],
            },
        )
        .unwrap();
        let raw = fs::read_to_string(home.join("config.toml")).unwrap();
        assert!(
            raw.contains("gpt-6-luna")
                && raw.contains("[mcp_servers.keep]")
                && raw.contains("writable_roots")
        );
        manage_mcp(
            Some(&home),
            "add",
            Some(CodexMcpServer {
                name: "newserver".into(),
                transport: "stdio".into(),
                command: Some("demo-mcp".into()),
                url: None,
                args: vec!["--stdio".into()],
            }),
        )
        .unwrap();
        assert!(fs::read_to_string(home.join("config.toml"))
            .unwrap()
            .contains("demo-mcp"));
        assert!(manage_mcp(
            Some(&home),
            "add",
            Some(CodexMcpServer {
                name: "newserver".into(),
                transport: "stdio".into(),
                command: Some("replacement".into()),
                url: None,
                args: vec![]
            })
        )
        .is_err());
        toggle_plugin(Some(&home), "demo@market", false).unwrap();
        let updated = fs::read_to_string(home.join("config.toml")).unwrap();
        assert!(updated.contains("enabled = false"));
        manage_mcp(
            Some(&home),
            "remove",
            Some(CodexMcpServer {
                name: "newserver".into(),
                transport: "stdio".into(),
                command: None,
                url: None,
                args: vec![],
            }),
        )
        .unwrap();
        delete_customization(
            Some(&home),
            Some(workspace.to_str().unwrap()),
            "skill",
            "workspace",
            Some("demo"),
        )
        .unwrap();
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn storage_delete_removes_rollout_and_index_entry() {
        let root =
            std::env::temp_dir().join(format!("nova-codex-storage-{}", uuid::Uuid::new_v4()));
        let home = root.join(".codex");
        let sessions = home.join("sessions/2026/12/04");
        fs::create_dir_all(&sessions).unwrap();
        let id = "01234567-89ab-cdef-0123-456789abcdef";
        let rollout = sessions.join(format!("rollout-2026-12-04T10-00-00-{id}.jsonl"));
        fs::write(&rollout, "{}").unwrap();
        fs::write(
            home.join("session_index.jsonl"),
            format!(
                "{{\"id\":\"{id}\",\"thread_name\":\"demo\"}}\n{{\"id\":\"keep-this-session\"}}\n"
            ),
        )
        .unwrap();
        assert_eq!(entry(&rollout, "global").session_id.as_deref(), Some(id));
        remove_storage_session(Some(&home), id).unwrap();
        assert!(!rollout.exists());
        let index = fs::read_to_string(home.join("session_index.jsonl")).unwrap();
        assert!(!index.contains(id) && index.contains("keep-this-session"));
        let _ = fs::remove_dir_all(root);
    }
}
