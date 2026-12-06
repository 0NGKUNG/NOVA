//! Safe Codex CLI notify integration. Codex `notify` currently emits agent-turn-complete;
//! it cannot observe individual tool approvals, so this integration mirrors completion only.
use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use toml_edit::{value, Array, Document};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexHookStatus {
    pub config_path: String,
    pub hook_binary_path: String,
    pub hook_binary_exists: bool,
    pub installed: bool,
    pub can_install: bool,
    pub current_notify: Vec<String>,
    pub desktop_app_detected: bool,
    pub desktop_config_paths: Vec<String>,
}

fn config_path(home: Option<&Path>) -> Result<PathBuf, String> {
    let root = home
        .map(Path::to_path_buf)
        .or_else(crate::agents::codex_cli::default_codex_home)
        .ok_or_else(|| "Could not determine Codex home directory.".to_string())?;
    Ok(root.join("config.toml"))
}

fn hook_command() -> Vec<String> {
    vec![
        crate::agy_hooks::installed_hook_exe_path()
            .to_string_lossy()
            .to_string(),
        "--source".into(),
        "codex".into(),
    ]
}

fn read_doc(path: &Path) -> Result<Document, String> {
    let raw = fs::read_to_string(path).unwrap_or_default();
    raw.parse::<Document>()
        .map_err(|e| format!("Codex config.toml is invalid TOML: {e}"))
}

fn current_notify(doc: &Document) -> Vec<String> {
    doc.get("notify")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default()
}

pub fn inspect(home: Option<&Path>) -> Result<CodexHookStatus, String> {
    let path = config_path(home)?;
    let doc = read_doc(&path)?;
    let command = hook_command();
    let existing = current_notify(&doc);
    let installed = existing == command;
    let can_install = existing.is_empty() || installed;
    let appdata = std::env::var_os("APPDATA").map(PathBuf::from);
    let local = std::env::var_os("LOCALAPPDATA").map(PathBuf::from);
    let mut desktop_configs = Vec::new();
    if let Some(path) = appdata.map(|p| p.join("Codex").join("codex_desktop_config.json")) {
        desktop_configs.push(path);
    }
    if let Some(base) = &local {
        desktop_configs.push(base.join("Packages/OpenAI.Codex_2p2nqsd0c76g0/LocalCache/Roaming/Codex/codex_desktop_config.json"));
    }
    let desktop_app_detected = local.as_ref().is_some_and(|base| {
        base.join("Packages/OpenAI.Codex_2p2nqsd0c76g0").is_dir()
            || base.join("Programs/OpenAI/Codex").is_dir()
    });
    Ok(CodexHookStatus {
        config_path: path.to_string_lossy().to_string(),
        hook_binary_path: command[0].clone(),
        hook_binary_exists: Path::new(&command[0]).is_file(),
        installed,
        can_install,
        current_notify: existing,
        desktop_app_detected,
        desktop_config_paths: desktop_configs
            .iter()
            .map(|p| p.to_string_lossy().to_string())
            .collect(),
    })
}

fn backup_and_prune(path: &Path) -> Result<(), String> {
    if !path.exists() {
        return Ok(());
    }
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let backup = path.with_file_name(format!("config.toml.nova-backup-{stamp}"));
    fs::copy(path, &backup).map_err(|e| format!("Could not back up Codex config: {e}"))?;
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    let mut backups = fs::read_dir(parent)
        .map_err(|e| e.to_string())?
        .flatten()
        .filter(|entry| {
            entry
                .file_name()
                .to_string_lossy()
                .starts_with("config.toml.nova-backup-")
        })
        .filter_map(|entry| {
            let modified = entry.metadata().ok()?.modified().ok()?;
            Some((modified, entry.path()))
        })
        .collect::<Vec<_>>();
    backups.sort_by(|a, b| b.0.cmp(&a.0));
    for (_, old) in backups.into_iter().skip(3) {
        let _ = fs::remove_file(old);
    }
    Ok(())
}

pub fn set_installed(home: Option<&Path>, enabled: bool) -> Result<CodexHookStatus, String> {
    let path = config_path(home)?;
    let mut doc = read_doc(&path)?;
    let command = hook_command();
    let existing = current_notify(&doc);
    if enabled {
        if !existing.is_empty() && existing != command {
            return Err("Codex already has a custom `notify` command. NOVA left it unchanged; merge the commands manually to preserve your notifier.".into());
        }
        if existing == command {
            return inspect(home);
        }
        let mut arr = Array::new();
        for item in command {
            arr.push(item);
        }
        doc["notify"] = value(arr);
    } else {
        if existing != command {
            return Err("NOVA's Codex notify command is not installed, so the existing setting was left unchanged.".into());
        }
        doc.remove("notify");
    }
    backup_and_prune(&path)?;
    fs::write(&path, doc.to_string())
        .map_err(|e| format!("Could not update Codex config.toml: {e}"))?;
    inspect(home)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_other_toml_keys_and_refuses_to_replace_custom_notify() {
        let dir = std::env::temp_dir().join(format!("nova-codex-hooks-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("config.toml");
        fs::write(
            &path,
            "model = \"gpt-6-luna\"\n[mcp_servers.demo]\ncommand = \"demo\"\n",
        )
        .unwrap();
        let enabled = set_installed(Some(&dir), true).unwrap();
        assert!(enabled.installed);
        let raw = fs::read_to_string(&path).unwrap();
        assert!(raw.contains("gpt-6-luna"));
        assert!(raw.contains("[mcp_servers.demo]"));
        assert!(raw.contains("nova-hook.exe"));
        set_installed(Some(&dir), false).unwrap();
        let removed = fs::read_to_string(&path).unwrap();
        assert!(!removed.contains("notify ="));
        assert!(removed.contains("[mcp_servers.demo]"));

        fs::write(&path, "notify = [\"custom.exe\"]\n").unwrap();
        assert!(set_installed(Some(&dir), true).is_err());
        assert!(fs::read_to_string(&path).unwrap().contains("custom.exe"));
        let _ = fs::remove_dir_all(dir);
    }
}
