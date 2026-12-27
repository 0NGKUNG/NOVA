use super::*;

pub(super) fn read_string_array(val: &Value, key: &str) -> Vec<String> {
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

pub(super) fn load_agy_cli_settings_root() -> Result<(PathBuf, Map<String, Value>), String> {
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

pub(super) fn save_agy_cli_settings_root(
    path: &Path,
    root: Map<String, Value>,
) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing settings.json: {e}"))?;
    crate::fs_utils::atomic_write_text(path, &format!("{serialized}\n"))
}

pub(super) fn load_agy_shared_config_root() -> Result<(PathBuf, Map<String, Value>), String> {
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

pub(super) fn save_agy_shared_config_root(
    path: &Path,
    root: Map<String, Value>,
) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(&Value::Object(root))
        .map_err(|e| format!("Failed serializing config.json: {e}"))?;
    crate::fs_utils::atomic_write_text(path, &format!("{serialized}\n"))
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

pub(super) fn apply_permission_rule_to_settings_map(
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

pub(super) fn apply_shared_permission_rule_to_config_map(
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

pub(super) fn apply_trusted_workspace_to_settings_map(
    root: &mut Map<String, Value>,
    action: &str,
    workspace_path: &str,
) -> Result<(), String> {
    if !matches!(action, "add" | "remove") {
        return Err("Action must be `add` or `remove`".into());
    }
    let clean_path = workspace_path
        .trim()
        .trim_end_matches(['\\', '/'])
        .to_string();
    if clean_path.is_empty() {
        return Err("Workspace path cannot be empty".into());
    }
    let mut list = read_string_array(&Value::Object(root.clone()), "trustedWorkspaces");

    if action == "add" {
        if !list
            .iter()
            .any(|existing| existing.eq_ignore_ascii_case(&clean_path))
        {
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

pub(super) fn validate_thinking_level_opt(level: Option<&str>) -> Result<Option<String>, String> {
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

pub(super) fn apply_orchestrator_to_settings_map(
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
    projects.sort_by_key(|a| a.name.to_ascii_lowercase());

    AgyDesktopAppPolicies {
        config_path: cfg_path.to_string_lossy().to_string(),
        permission_preset,
        auto_execution_policy: str_opt(user_settings, "autoExecutionPolicy"),
        enable_terminal_sandbox: user_settings
            .get("enableTerminalSandbox")
            .and_then(|v| v.as_bool()),
        non_workspace_file_access_policy: str_opt(user_settings, "nonWorkspaceFileAccessPolicy"),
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

pub(super) fn normalize_permission_preset_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "TURBO" | "FULL_ACCESS" | "AGENT_PERMISSION_PRESET_TURBO" => {
            Ok("AGENT_PERMISSION_PRESET_TURBO")
        }
        "AUTO" | "SMART" | "AGENT_PERMISSION_PRESET_AUTO" => Ok("AGENT_PERMISSION_PRESET_AUTO"),
        "REVIEW" | "ASK" | "AGENT_PERMISSION_PRESET_REVIEW" => Ok("AGENT_PERMISSION_PRESET_REVIEW"),
        "PLAN" | "AGENT_PERMISSION_PRESET_PLAN" => Ok("AGENT_PERMISSION_PRESET_PLAN"),
        "CUSTOM" | "AGENT_PERMISSION_PRESET_CUSTOM" => Ok("AGENT_PERMISSION_PRESET_CUSTOM"),
        _ => Err(format!("Unsupported permissionPreset '{raw}'")),
    }
}

pub(super) fn normalize_auto_execution_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "OFF" | "CASCADE_COMMANDS_AUTO_EXECUTION_OFF" => Ok("CASCADE_COMMANDS_AUTO_EXECUTION_OFF"),
        "AUTO" | "CASCADE_COMMANDS_AUTO_EXECUTION_AUTO" => {
            Ok("CASCADE_COMMANDS_AUTO_EXECUTION_AUTO")
        }
        "EAGER" | "CASCADE_COMMANDS_AUTO_EXECUTION_EAGER" => {
            Ok("CASCADE_COMMANDS_AUTO_EXECUTION_EAGER")
        }
        _ => Err(format!("Unsupported autoExecutionPolicy '{raw}'")),
    }
}

pub(super) fn normalize_file_access_wire(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "ALLOW" | "AGENT_SETTING_POLICY_ALLOW" => Ok("AGENT_SETTING_POLICY_ALLOW"),
        "ASK" | "AGENT_SETTING_POLICY_ASK" => Ok("AGENT_SETTING_POLICY_ASK"),
        "DENY" | "AGENT_SETTING_POLICY_DENY" => Ok("AGENT_SETTING_POLICY_DENY"),
        _ => Err(format!("Unsupported nonWorkspaceFileAccessPolicy '{raw}'")),
    }
}

pub(super) fn normalize_browser_js_wire(raw: &str) -> Result<&'static str, String> {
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
        user_settings.insert(
            "permissionPreset".to_string(),
            Value::String(wire.to_string()),
        );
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
