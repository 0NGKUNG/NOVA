use crate::models::AgyHookStatus;
use crate::risk::render_line_diff;
use serde_json::{json, Map, Value};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

pub fn nova_data_dir() -> PathBuf {
    let mut base = env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .or_else(|| env::var_os("USERPROFILE").map(|p| PathBuf::from(p).join("AppData\\Local")))
        .unwrap_or_else(env::temp_dir);
    base.push("NOVA");
    let _ = fs::create_dir_all(&base);
    base
}

pub fn installed_hook_exe_path() -> PathBuf {
    let bin_dir = nova_data_dir().join("bin");
    let _ = fs::create_dir_all(&bin_dir);
    bin_dir.join("nova-hook.exe")
}

/// Ensures `nova-hook.exe` is copied into `%LOCALAPPDATA%\NOVA\bin\nova-hook.exe`
/// from the newest available build (`target/debug`, `target/release`, or sibling of `nova.exe`)
/// so hooks survive rebuilds and directory moves without letting a stale release binary
/// shadow a freshly compiled dev binary.
pub fn sync_hook_binary() -> PathBuf {
    let dest = installed_hook_exe_path();
    let mut candidates: Vec<PathBuf> = Vec::new();

    if let Ok(exe) = env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("nova-hook.exe"));
        }
    }
    if let Ok(cwd) = env::current_dir() {
        candidates.push(cwd.join("target").join("release").join("nova-hook.exe"));
        candidates.push(cwd.join("target").join("debug").join("nova-hook.exe"));
        if let Some(parent) = cwd.parent() {
            candidates.push(parent.join("target").join("release").join("nova-hook.exe"));
            candidates.push(parent.join("target").join("debug").join("nova-hook.exe"));
        }
    }

    let newest = candidates
        .into_iter()
        .filter(|src| src.is_file() && src != &dest)
        .filter_map(|src| {
            let meta = fs::metadata(&src).ok()?;
            let mtime = meta.modified().ok().unwrap_or(std::time::UNIX_EPOCH);
            Some((src, mtime, meta.len()))
        })
        .max_by_key(|(_, mtime, _)| *mtime);

    if let Some((src, src_mtime, src_len)) = newest {
        let should_copy = match fs::metadata(&dest) {
            Ok(dst_meta) => {
                let dst_mtime = dst_meta.modified().ok().unwrap_or(std::time::UNIX_EPOCH);
                src_mtime > dst_mtime || src_len != dst_meta.len()
            }
            Err(_) => true,
        };
        if should_copy {
            let _ = fs::copy(&src, &dest);
        }
    }
    upgrade_existing_pretool_timeout_if_installed();
    dest
}

/// Keeps an already-installed `hooks.json` `nova.PreToolUse` timeout at >=180s so interactive
/// `ask_question` prompts in NOVA never cut off prematurely after 10s/120s.
fn upgrade_existing_pretool_timeout_if_installed() {
    let hooks_path = antigravity_hooks_json_path();
    let Ok(raw) = fs::read_to_string(&hooks_path) else {
        return;
    };
    if raw.trim().is_empty() {
        return;
    }
    let Ok(mut root) = serde_json::from_str::<Value>(&raw) else {
        return;
    };
    let mut updated = false;
    if let Some(pre_arr) = root
        .get_mut("nova")
        .and_then(|n| n.get_mut("PreToolUse"))
        .and_then(|v| v.as_array_mut())
    {
        for matcher_entry in pre_arr {
            if let Some(hooks) = matcher_entry.get_mut("hooks").and_then(|h| h.as_array_mut()) {
                for hk in hooks {
                    let cur_t = hk.get("timeout").and_then(|t| t.as_u64()).unwrap_or(0);
                    if cur_t > 0 && cur_t < 180 {
                        hk["timeout"] = json!(300);
                        updated = true;
                    }
                }
            }
        }
    }
    if updated {
        if let Ok(serialized) = serde_json::to_string_pretty(&root) {
            let _ = fs::write(&hooks_path, format!("{serialized}\n"));
        }
    }
}

pub fn antigravity_hooks_json_path() -> PathBuf {
    let home = env::var_os("USERPROFILE")
        .or_else(|| env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join(".gemini").join("config").join("hooks.json")
}

fn build_nova_hook_group(hook_exe: &str, approve_in_island: bool) -> Value {
    let pre_timeout = if approve_in_island { 300 } else { 180 };
    let quoted_exe = if hook_exe.contains(' ') {
        format!("\"{hook_exe}\"")
    } else {
        hook_exe.to_string()
    };

    json!({
        "enabled": true,
        "SessionStart": [
            {
                "type": "command",
                "command": format!("{quoted_exe} --agent antigravity SessionStart"),
                "timeout": 10
            }
        ],
        "PreToolUse": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": format!("{quoted_exe} --agent antigravity PreToolUse"),
                        "timeout": pre_timeout
                    }
                ]
            }
        ],
        "PostToolUse": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": format!("{quoted_exe} --agent antigravity PostToolUse"),
                        "timeout": 10
                    }
                ]
            }
        ],
        "PreInvocation": [
            {
                "type": "command",
                "command": format!("{quoted_exe} --agent antigravity PreInvocation"),
                "timeout": 10
            }
        ],
        "PostInvocation": [
            {
                "type": "command",
                "command": format!("{quoted_exe} --agent antigravity PostInvocation"),
                "timeout": 10
            }
        ],
        "Stop": [
            {
                "type": "command",
                "command": format!("{quoted_exe} --agent antigravity Stop"),
                "timeout": 10
            }
        ]
    })
}

pub fn inspect_antigravity_hooks(approve_in_island: bool) -> AgyHookStatus {
    let hooks_path = antigravity_hooks_json_path();
    let hook_bin = sync_hook_binary();
    inspect_antigravity_hooks_at(&hooks_path, &hook_bin, approve_in_island)
}

pub fn inspect_antigravity_hooks_at(
    hooks_path: &Path,
    hook_bin: &Path,
    approve_in_island: bool,
) -> AgyHookStatus {
    let hook_bin_str = hook_bin.to_string_lossy().to_string();

    let raw_existing = fs::read_to_string(hooks_path).unwrap_or_default();
    let mut root_map: Map<String, Value> = if raw_existing.trim().is_empty() {
        Map::new()
    } else {
        serde_json::from_str::<Value>(&raw_existing)
            .ok()
            .and_then(|v| v.as_object().cloned())
            .unwrap_or_default()
    };

    let nova_installed = root_map.contains_key("nova");
    let nova_enabled = root_map
        .get("nova")
        .and_then(|v| v.get("enabled"))
        .and_then(|b| b.as_bool())
        .unwrap_or(nova_installed);

    let coucou_detected = root_map.contains_key("coucou");
    let coucou_enabled = root_map
        .get("coucou")
        .and_then(|v| v.get("enabled"))
        .and_then(|b| b.as_bool())
        .unwrap_or(coucou_detected);

    root_map.insert(
        "nova".to_string(),
        build_nova_hook_group(&hook_bin_str, approve_in_island),
    );
    let proposed_json =
        serde_json::to_string_pretty(&Value::Object(root_map)).unwrap_or_else(|_| "{}".into());

    let diff = render_line_diff(
        &hooks_path.to_string_lossy(),
        if raw_existing.is_empty() {
            "{}\n"
        } else {
            &raw_existing
        },
        &proposed_json,
    );

    AgyHookStatus {
        hooks_json_path: hooks_path.to_string_lossy().to_string(),
        hook_binary_path: hook_bin_str,
        hook_binary_exists: hook_bin.exists(),
        nova_installed,
        nova_enabled,
        coucou_detected,
        coucou_enabled,
        detected_app_preset: read_antigravity_app_permission_preset("").to_string(),
        diff_preview: diff.unified_diff,
        proposed_json,
    }
}

/// Applies a reviewed hook mutation (`install`, `uninstall`, or `toggle_coucou`)
/// only after writing a timestamped backup alongside `hooks.json`.
pub fn apply_antigravity_hooks(
    action: &str,
    approve_in_island: bool,
) -> Result<(AgyHookStatus, Option<String>), String> {
    let hooks_path = antigravity_hooks_json_path();
    let hook_bin = sync_hook_binary();
    apply_antigravity_hooks_at(&hooks_path, &hook_bin, action, approve_in_island)
}

pub fn apply_antigravity_hooks_at(
    hooks_path: &Path,
    hook_bin: &Path,
    action: &str,
    approve_in_island: bool,
) -> Result<(AgyHookStatus, Option<String>), String> {
    if let Some(parent) = hooks_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed to create config dir: {e}"))?;
    }

    let raw_existing = fs::read_to_string(hooks_path).unwrap_or_default();
    let mut root_map: Map<String, Value> = if raw_existing.trim().is_empty() {
        Map::new()
    } else {
        serde_json::from_str::<Value>(&raw_existing)
            .map_err(|e| format!("Refusing to modify malformed hooks.json: {e}"))?
            .as_object()
            .cloned()
            .ok_or_else(|| "hooks.json root must be a JSON object".to_string())?
    };

    let backup_path = if hooks_path.exists() {
        let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
        let bak = hooks_path.with_file_name(format!("hooks.json.nova-bak-{stamp}"));
        fs::write(&bak, &raw_existing)
            .map_err(|e| format!("Failed to write dated backup before editing hooks.json: {e}"))?;
        prune_old_nova_hook_backups(hooks_path, 3);
        Some(bak.to_string_lossy().to_string())
    } else {
        None
    };

    let hook_bin_str = hook_bin.to_string_lossy().to_string();

    match action {
        "install" => {
            root_map.insert(
                "nova".to_string(),
                build_nova_hook_group(&hook_bin_str, approve_in_island),
            );
        }
        "uninstall" => {
            root_map.remove("nova");
        }
        "disable_coucou" => {
            if let Some(coucou_obj) = root_map.get_mut("coucou").and_then(|v| v.as_object_mut()) {
                coucou_obj.insert("enabled".to_string(), Value::Bool(false));
            }
        }
        "enable_coucou" => {
            if let Some(coucou_obj) = root_map.get_mut("coucou").and_then(|v| v.as_object_mut()) {
                coucou_obj.insert("enabled".to_string(), Value::Bool(true));
            }
        }
        other => return Err(format!("Unsupported hook action: {other}")),
    }

    let serialized = serde_json::to_string_pretty(&Value::Object(root_map))
        .map_err(|e| format!("Serialization error: {e}"))?;
    fs::write(hooks_path, format!("{serialized}\n"))
        .map_err(|e| format!("Failed writing hooks.json: {e}"))?;

    Ok((
        inspect_antigravity_hooks_at(hooks_path, hook_bin, approve_in_island),
        backup_path,
    ))
}

fn gemini_config_dir() -> PathBuf {
    let home = env::var_os("USERPROFILE")
        .or_else(|| env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join(".gemini").join("config")
}

fn normalize_fs_path_for_match(raw: &str) -> String {
    let mut s = raw.trim().replace('/', "\\");
    if let Some(rest) = s.strip_prefix("\\\\?\\") {
        s = rest.to_string();
    }
    while s.len() > 3 && s.ends_with('\\') {
        s.pop();
    }
    s.to_ascii_lowercase()
}

pub fn decode_file_uri_raw(uri: &str) -> Option<String> {
    let stripped = uri
        .trim()
        .strip_prefix("file:///")
        .or_else(|| uri.trim().strip_prefix("file://"))?;
    let bytes = stripped.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    let decoded = String::from_utf8(out).ok()?;
    let mut s = decoded.trim().replace('/', "\\");
    while s.len() > 3 && s.ends_with('\\') {
        s.pop();
    }
    Some(s)
}

fn decode_file_uri_path(uri: &str) -> Option<String> {
    decode_file_uri_raw(uri).map(|raw| normalize_fs_path_for_match(&raw))
}

pub fn normalize_antigravity_app_preset(raw: Option<&str>) -> &'static str {
    let lower = raw.unwrap_or_default().trim().to_ascii_lowercase();
    if lower.contains("turbo") {
        "turbo"
    } else if lower.contains("request_review") || lower.contains("request-review") {
        "request_review"
    } else if lower.contains("auto") {
        "auto"
    } else {
        "default"
    }
}

/// Keeps at most `keep_max` newest `hooks.json.nova-bak-*` files in the same directory.
pub fn prune_old_nova_hook_backups(hooks_path: &Path, keep_max: usize) {
    let Some(parent) = hooks_path.parent() else {
        return;
    };
    let Ok(entries) = fs::read_dir(parent) else {
        return;
    };
    let mut backups: Vec<(String, std::time::SystemTime, PathBuf)> = entries
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            if !path.is_file() {
                return None;
            }
            let name = entry.file_name().to_string_lossy().to_string();
            if !name.starts_with("hooks.json.nova-bak-") {
                return None;
            }
            let mtime = entry
                .metadata()
                .ok()
                .and_then(|m| m.modified().ok())
                .unwrap_or(std::time::UNIX_EPOCH);
            Some((name, mtime, path))
        })
        .collect();

    if backups.len() <= keep_max {
        return;
    }
    // Sort newest first (by mtime descending, then filename descending as tie-breaker)
    backups.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| b.0.cmp(&a.0)));
    for (_, _, old_path) in backups.into_iter().skip(keep_max) {
        let _ = fs::remove_file(old_path);
    }
}

/// Extracts all folder URIs from an Antigravity Desktop App `projects/*.json` payload,
/// supporting both plain `{ "folderUri": ... }` and Git repo `{ "gitFolder": { "folderUri": ... } }`.
pub fn extract_project_folder_uris(val: &Value) -> Vec<String> {
    let Some(arr) = val
        .get("projectResources")
        .and_then(|pr| pr.get("resources"))
        .and_then(|r| r.as_array())
    else {
        return Vec::new();
    };
    arr.iter()
        .filter_map(|item| {
            item.get("folderUri")
                .or_else(|| item.get("gitFolder").and_then(|g| g.get("folderUri")))
                .and_then(|u| u.as_str())
                .map(str::to_string)
        })
        .collect()
}

/// Reads Antigravity Desktop App's effective permission preset (`turbo`, `auto`, `default`,
/// or `request_review`) from `~/.gemini/config/projects/*.json` (project override matching
/// `workspace_path`) falling back to `~/.gemini/config/config.json` (`userSettings.permissionPreset`).
pub fn read_antigravity_app_permission_preset(workspace_path: &str) -> &'static str {
    let cfg_dir = gemini_config_dir();
    let target_ws = normalize_fs_path_for_match(workspace_path);

    if !target_ws.is_empty() {
        let projects_dir = cfg_dir.join("projects");
        if let Ok(entries) = fs::read_dir(&projects_dir) {
            for entry in entries.flatten() {
                let p = entry.path();
                if p.extension().and_then(|e| e.to_str()) != Some("json") {
                    continue;
                }
                let Ok(raw) = fs::read_to_string(&p) else {
                    continue;
                };
                let Ok(val) = serde_json::from_str::<Value>(&raw) else {
                    continue;
                };
                let matches_ws = extract_project_folder_uris(&val).iter().any(|uri| {
                    decode_file_uri_path(uri).is_some_and(|decoded| decoded == target_ws)
                });
                if matches_ws {
                    if let Some(override_preset) = val
                        .get("settings")
                        .and_then(|s| s.get("permissionPreset"))
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.trim().is_empty())
                    {
                        return normalize_antigravity_app_preset(Some(override_preset));
                    }
                    break;
                }
            }
        }
    }

    let global_raw = fs::read_to_string(cfg_dir.join("config.json")).unwrap_or_default();
    let global_preset = serde_json::from_str::<Value>(&global_raw)
        .ok()
        .and_then(|v| {
            v.get("userSettings")
                .and_then(|u| u.get("permissionPreset"))
                .and_then(|p| p.as_str())
                .map(|s| s.to_string())
        });
    normalize_antigravity_app_preset(global_preset.as_deref())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_windows_folder_uri_for_project_matching() {
        let decoded = decode_file_uri_path("file:///c%3A/Users/ongch/Desktop/NOVA").unwrap();
        assert_eq!(decoded, normalize_fs_path_for_match(r"C:\Users\ongch\Desktop\NOVA\"));
    }

    #[test]
    fn extracts_both_plain_and_git_folder_uris() {
        let sample = json!({
            "projectResources": {
                "resources": [
                    { "folderUri": "file:///c%3A/Users/ongch/Desktop/NOVA" },
                    { "gitFolder": { "folderUri": "file:///c%3A/Users/ongch/Desktop/Project/Project-Nova" } }
                ]
            }
        });
        let uris = extract_project_folder_uris(&sample);
        assert_eq!(uris.len(), 2);
        assert_eq!(uris[0], "file:///c%3A/Users/ongch/Desktop/NOVA");
        assert_eq!(uris[1], "file:///c%3A/Users/ongch/Desktop/Project/Project-Nova");
    }

    #[test]
    fn prunes_old_nova_hook_backups_to_keep_max() {
        let tmp = env::temp_dir().join(format!("nova-bak-prune-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        let hooks_path = tmp.join("hooks.json");
        fs::write(&hooks_path, "{}\n").unwrap();
        for i in 1..=5 {
            let bak = tmp.join(format!("hooks.json.nova-bak-20261203-00000{i}"));
            fs::write(&bak, "{}\n").unwrap();
            std::thread::sleep(std::time::Duration::from_millis(15));
        }
        prune_old_nova_hook_backups(&hooks_path, 3);
        let remaining: Vec<String> = fs::read_dir(&tmp)
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().to_string())
            .filter(|n| n.starts_with("hooks.json.nova-bak-"))
            .collect();
        assert_eq!(remaining.len(), 3);
        assert!(remaining.iter().any(|n| n.ends_with("000005")));
        assert!(remaining.iter().any(|n| n.ends_with("000004")));
        assert!(remaining.iter().any(|n| n.ends_with("000003")));
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn normalizes_antigravity_app_permission_presets() {
        assert_eq!(
            normalize_antigravity_app_preset(Some("AGENT_PERMISSION_PRESET_TURBO")),
            "turbo"
        );
        assert_eq!(
            normalize_antigravity_app_preset(Some("AGENT_PERMISSION_PRESET_AUTO")),
            "auto"
        );
        assert_eq!(
            normalize_antigravity_app_preset(Some("AGENT_PERMISSION_PRESET_REQUEST_REVIEW")),
            "request_review"
        );
        assert_eq!(
            normalize_antigravity_app_preset(Some("AGENT_PERMISSION_PRESET_DEFAULT")),
            "default"
        );
        assert_eq!(normalize_antigravity_app_preset(None), "default");
    }

    #[test]
    fn hook_group_builder_and_full_install_uninstall_coucou_lifecycle() {
        let tmp = env::temp_dir().join(format!("nova-hooks-life-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        let hooks_path = tmp.join("hooks.json");
        let hook_bin = tmp.join("Path With Spaces").join("nova-hook.exe");

        // Group builder covers all 6 lifecycle hooks, quoting spaces, and approval timeout differences
        let grp_island = build_nova_hook_group(&hook_bin.to_string_lossy(), true);
        let pre_cmd = grp_island["PreToolUse"][0]["hooks"][0]["command"].as_str().unwrap();
        assert!(pre_cmd.starts_with('"') && pre_cmd.contains("nova-hook.exe\" --agent antigravity PreToolUse"));
        assert_eq!(grp_island["PreToolUse"][0]["hooks"][0]["timeout"], 300);
        for key in ["SessionStart", "PreToolUse", "PostToolUse", "PreInvocation", "PostInvocation", "Stop"] {
            assert!(grp_island.get(key).is_some(), "missing hook group key {key}");
        }
        let grp_no_island = build_nova_hook_group("nova-hook.exe", false);
        assert_eq!(grp_no_island["PreToolUse"][0]["hooks"][0]["timeout"], 180);

        // Seed existing coucou hooks file
        fs::write(
            &hooks_path,
            serde_json::to_string_pretty(&json!({ "coucou": { "enabled": true } })).unwrap(),
        )
        .unwrap();

        let (st_installed, bak1) =
            apply_antigravity_hooks_at(&hooks_path, &hook_bin, "install", true).unwrap();
        assert!(bak1.is_some());
        assert!(st_installed.nova_installed);
        assert!(st_installed.nova_enabled);
        assert!(st_installed.coucou_detected);
        assert!(st_installed.coucou_enabled);

        let (st_disabled, _) =
            apply_antigravity_hooks_at(&hooks_path, &hook_bin, "disable_coucou", true).unwrap();
        assert!(!st_disabled.coucou_enabled);

        let (st_enabled, _) =
            apply_antigravity_hooks_at(&hooks_path, &hook_bin, "enable_coucou", true).unwrap();
        assert!(st_enabled.coucou_enabled);

        let (st_uninstalled, _) =
            apply_antigravity_hooks_at(&hooks_path, &hook_bin, "uninstall", true).unwrap();
        assert!(!st_uninstalled.nova_installed);
        assert!(st_uninstalled.coucou_detected);

        assert!(apply_antigravity_hooks_at(&hooks_path, &hook_bin, "invalid_op", true).is_err());

        // Malformed hooks.json must be rejected without overwriting
        fs::write(&hooks_path, "{ not valid json").unwrap();
        assert!(apply_antigravity_hooks_at(&hooks_path, &hook_bin, "install", true).is_err());

        let _ = fs::remove_dir_all(&tmp);
    }
}
