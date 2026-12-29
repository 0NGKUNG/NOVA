use super::schema::LiveToolOutcome;
use serde_json::{json, Value};
use std::process::Command;

pub fn build_hypr_close_lua(address: Option<&str>) -> Result<String, String> {
    match address {
        None => Ok("hl.dsp.window.close()".to_string()),
        Some(addr) => {
            if !is_safe_hypr_address(addr) {
                return Err("Invalid Hyprland window address.".to_string());
            }
            Ok(format!(
                "hl.dsp.window.close({{ window = \"address:{addr}\" }})"
            ))
        }
    }
}

pub fn build_hypr_close_tab_lua(address: Option<&str>) -> Result<String, String> {
    match address {
        None => Ok("hl.dsp.send_shortcut({ mods = \"CTRL\", key = \"w\" })".to_string()),
        Some(addr) => {
            if !is_safe_hypr_address(addr) {
                return Err("Invalid Hyprland window address.".to_string());
            }
            Ok(format!(
                "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"w\", window = \"address:{addr}\" }})"
            ))
        }
    }
}

pub(super) fn is_safe_hypr_address(addr: &str) -> bool {
    addr.strip_prefix("0x")
        .map(|hex| !hex.is_empty() && hex.chars().all(|c| c.is_ascii_hexdigit()))
        .unwrap_or(false)
}

pub fn is_safe_monitor_name(name: &str) -> bool {
    let trimmed = name.trim();
    !trimmed.is_empty()
        && trimmed.len() <= 64
        && trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

pub fn normalize_direction(raw: &str) -> Result<&'static str, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "left" | "l" => Ok("left"),
        "right" | "r" => Ok("right"),
        "up" | "u" => Ok("up"),
        "down" | "d" => Ok("down"),
        other => Err(format!(
            "Invalid direction '{other}'. Use left, right, up, or down."
        )),
    }
}

pub fn build_hypr_focus_direction_lua(dir: &str) -> Result<String, String> {
    let d = normalize_direction(dir)?;
    Ok(format!("hl.dsp.focus({{ direction = \"{d}\" }})"))
}

pub fn build_hypr_focus_window_lua(addr: &str) -> Result<String, String> {
    if !is_safe_hypr_address(addr) {
        return Err("Invalid Hyprland window address.".to_string());
    }
    Ok(format!("hl.dsp.focus({{ window = \"address:{addr}\" }})"))
}

pub fn build_hypr_move_window_lua(
    workspace: i64,
    silent: bool,
    address: Option<&str>,
) -> Result<String, String> {
    if !(1..=10).contains(&workspace) {
        return Err("Workspace number must be between 1 and 10.".to_string());
    }
    let silent_str = if silent { "true" } else { "false" };
    match address {
        None => Ok(format!(
            "hl.dsp.window.move({{ workspace = {workspace}, silent = {silent_str} }})"
        )),
        Some(addr) => {
            if !is_safe_hypr_address(addr) {
                return Err("Invalid Hyprland window address.".to_string());
            }
            Ok(format!(
                "hl.dsp.window.move({{ workspace = {workspace}, silent = {silent_str}, window = \"address:{addr}\" }})"
            ))
        }
    }
}

pub fn build_hypr_swap_lua(dir: &str) -> Result<String, String> {
    let d = normalize_direction(dir)?;
    Ok(format!("hl.dsp.window.swap({{ direction = \"{d}\" }})"))
}

pub fn build_hypr_float_lua(mode: Option<&str>) -> Result<String, String> {
    let action = match mode
        .unwrap_or("toggle")
        .trim()
        .to_ascii_lowercase()
        .as_str()
    {
        "toggle" | "" => "toggle",
        "on" | "set" | "float" | "true" => "set",
        "off" | "unset" | "tile" | "false" => "unset",
        other => {
            return Err(format!(
                "Invalid float mode '{other}'. Use toggle, on, or off."
            ));
        }
    };
    Ok(format!("hl.dsp.window.float({{ action = \"{action}\" }})"))
}

pub fn build_hypr_focus_monitor_lua(target: &str) -> Result<String, String> {
    let clean = target.trim();
    if let Ok(d) = normalize_direction(clean) {
        return Ok(format!("hl.dsp.focus({{ monitor = \"{d}\" }})"));
    }
    if !is_safe_monitor_name(clean) {
        return Err("Invalid Hyprland monitor name or direction.".to_string());
    }
    Ok(format!("hl.dsp.focus({{ monitor = \"{clean}\" }})"))
}

pub fn build_hypr_move_workspace_to_monitor_lua(
    workspace: Option<i64>,
    monitor: &str,
) -> Result<String, String> {
    let clean = monitor.trim();
    let target = if let Ok(d) = normalize_direction(clean) {
        d
    } else if is_safe_monitor_name(clean) {
        clean
    } else {
        return Err("Invalid target monitor name or direction.".to_string());
    };
    match workspace {
        None => Ok(format!(
            "hl.dsp.workspace.move({{ monitor = \"{target}\" }})"
        )),
        Some(ws) => {
            if !(1..=10).contains(&ws) {
                return Err("Workspace number must be between 1 and 10.".to_string());
            }
            Ok(format!(
                "hl.dsp.workspace.move({{ workspace = {ws}, monitor = \"{target}\" }})"
            ))
        }
    }
}

pub(super) fn run_hypr_json(args: &[&str]) -> Result<Value, String> {
    let mut cmd = Command::new("hyprctl");
    super::apply_session_env(&mut cmd);
    let out = cmd
        .args(args)
        .output()
        .map_err(|e| format!("Failed running hyprctl {}: {e}", args.join(" ")))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            format!("hyprctl {} failed.", args.join(" "))
        } else {
            stderr
        });
    }
    serde_json::from_slice(&out.stdout)
        .map_err(|e| format!("Failed parsing hyprctl {} JSON: {e}", args.join(" ")))
}

pub fn summarize_monitors_json(raw: &Value) -> Value {
    let empty = Vec::new();
    let arr = raw.as_array().unwrap_or(&empty);
    let mut monitors = Vec::new();
    let mut internal_disabled = false;
    let mut has_external = false;
    let mut ext_disabled = false;
    let mut ext_mirroring = false;

    for m in arr {
        let name = m.get("name").and_then(Value::as_str).unwrap_or("");
        if name.is_empty() {
            continue;
        }
        let disabled = m.get("disabled").and_then(Value::as_bool).unwrap_or(false);
        let mirror_of = m.get("mirrorOf").and_then(Value::as_str).unwrap_or("none");
        let is_internal = name.starts_with("eDP") || name.starts_with("LVDS");
        if is_internal {
            internal_disabled = disabled;
        } else if !has_external {
            has_external = true;
            ext_disabled = disabled;
            ext_mirroring = !mirror_of.is_empty() && mirror_of != "none";
        }
        monitors.push(json!({
            "name": name,
            "description": m.get("description").and_then(Value::as_str).unwrap_or(""),
            "width": m.get("width").and_then(Value::as_i64).unwrap_or(0),
            "height": m.get("height").and_then(Value::as_i64).unwrap_or(0),
            "refreshRate": m.get("refreshRate").and_then(Value::as_f64).map(|r| r.round() as i64).unwrap_or(0),
            "scale": m.get("scale").and_then(Value::as_f64).unwrap_or(1.0),
            "x": m.get("x").and_then(Value::as_i64).unwrap_or(0),
            "y": m.get("y").and_then(Value::as_i64).unwrap_or(0),
            "focused": m.get("focused").and_then(Value::as_bool).unwrap_or(false),
            "disabled": disabled,
            "mirrorOf": mirror_of,
            "activeWorkspace": m.get("activeWorkspace").and_then(|w| w.get("id")).and_then(Value::as_i64),
        }));
    }

    let display_mode = if !has_external || ext_disabled {
        "laptop"
    } else if internal_disabled {
        "external"
    } else if ext_mirroring {
        "mirror"
    } else {
        "extend"
    };

    json!({
        "ok": true,
        "hasExternalMonitor": has_external,
        "displayMode": display_mode,
        "monitors": monitors,
    })
}

pub(super) fn client_matches_app(cls: &str, title: &str, raw_query: &str) -> bool {
    let q = raw_query.trim().to_ascii_lowercase();
    if q.is_empty() {
        return true;
    }
    let cls_l = cls.to_ascii_lowercase();
    let title_l = title.to_ascii_lowercase();
    let aliases: &[&str] = match q.as_str() {
        "files" | "file manager" | "explorer" | "จัดการไฟล์" => {
            &["nautilus", "dolphin", "thunar"]
        }
        "browser" | "web" | "เว็บ" => &[
            "zen",
            "chromium",
            "brave",
            "chrome",
            "firefox",
            "vivaldi",
            "edge",
            "opera",
            "librewolf",
        ],
        "terminal" | "term" => &["kitty", "alacritty", "foot", "wezterm"],
        "editor" | "vscode" | "vs code" => &["code"],
        _ => &[],
    };
    if !aliases.is_empty() {
        return aliases.iter().any(|a| cls_l.contains(a));
    }
    cls_l.contains(&q) || title_l.contains(&q)
}

pub(super) fn find_matching_windows(
    app: Option<&str>,
    workspace: Option<i64>,
) -> Result<Vec<(String, String)>, String> {
    let app_clean = app.map(str::trim).filter(|s| !s.is_empty());
    if app_clean.is_none() && workspace.is_none() {
        return Ok(Vec::new());
    }
    if let Some(ws) = workspace {
        if !(1..=10).contains(&ws) {
            return Err("Workspace number must be between 1 and 10.".to_string());
        }
    }
    let mut cmd = Command::new("hyprctl");
    super::apply_session_env(&mut cmd);
    let out = cmd
        .args(["clients", "-j"])
        .output()
        .map_err(|e| format!("Failed running hyprctl clients: {e}"))?;
    let clients: Vec<Value> = serde_json::from_slice(&out.stdout)
        .map_err(|e| format!("Failed parsing hyprctl clients JSON: {e}"))?;

    let mut matches: Vec<(String, String)> = Vec::new();
    for c in clients {
        let Some(addr) = c.get("address").and_then(Value::as_str) else {
            continue;
        };
        if !is_safe_hypr_address(addr) {
            continue;
        }
        let ws_id = c
            .get("workspace")
            .and_then(|w| w.get("id"))
            .and_then(Value::as_i64);
        if let Some(target_ws) = workspace {
            if ws_id != Some(target_ws) {
                continue;
            }
        }
        let cls = c.get("class").and_then(Value::as_str).unwrap_or("");
        let title = c.get("title").and_then(Value::as_str).unwrap_or("");
        if let Some(q) = app_clean {
            if !client_matches_app(cls, title, q) {
                continue;
            }
        }
        let short_title: String = title.chars().take(36).collect();
        let label = format!(
            "{cls}{} (ws {})",
            if short_title.is_empty() {
                String::new()
            } else {
                format!(" '{short_title}'")
            },
            ws_id.unwrap_or(0)
        );
        matches.push((addr.to_string(), label));
    }
    Ok(matches)
}

pub(super) fn find_target_window(
    app: Option<&str>,
    workspace: Option<i64>,
) -> Result<Option<(String, String)>, String> {
    let app_clean = app.map(str::trim).filter(|s| !s.is_empty());
    if app_clean.is_none() && workspace.is_none() {
        return Ok(None);
    }
    let mut matches = find_matching_windows(app, workspace)?;
    match matches.len() {
        0 => Err("No matching open window found.".to_string()),
        1 => Ok(Some(matches.remove(0))),
        _ => {
            let names = matches
                .iter()
                .map(|(_, label)| label.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            Err(format!(
                "Multiple windows matched ({names}). Pass address or all=true, or ask the user which workspace or app to target."
            ))
        }
    }
}

pub(super) fn run_hypr_dispatch(lua_expr: &str) -> Result<(), String> {
    let mut cmd = Command::new("hyprctl");
    super::apply_session_env(&mut cmd);
    let res = cmd
        .args(["dispatch", lua_expr])
        .output()
        .map_err(|e| format!("Failed running hyprctl: {e}"))?;
    if res.status.success() {
        Ok(())
    } else {
        let detail = format!(
            "{}{}",
            String::from_utf8_lossy(&res.stdout).trim(),
            String::from_utf8_lossy(&res.stderr).trim()
        );
        eprintln!("[nova-live] hyprctl failed for '{lua_expr}': {detail}");
        Err(if detail.is_empty() {
            "hyprctl dispatch failed.".to_string()
        } else {
            detail
        })
    }
}

pub fn build_hypr_workspace_lua(target: &str, move_window: bool) -> String {
    let lua_ws = if target.chars().all(|c| c.is_ascii_digit()) {
        target.to_string()
    } else {
        format!("\"{target}\"")
    };
    if move_window {
        format!("hl.dsp.window.move({{ workspace = {lua_ws} }})")
    } else {
        format!("hl.dsp.focus({{ workspace = {lua_ws} }})")
    }
}

pub fn compute_free_workspaces(used_ids: &[i64]) -> Vec<i64> {
    (1..=10).filter(|id| !used_ids.contains(id)).collect()
}

fn summarize_agent_tasks(core: &crate::state::AppCore) -> Vec<Value> {
    let Ok(guard) = core.inner.lock() else {
        return Vec::new();
    };
    let mut ranked: Vec<(u8, Value)> = guard
        .sessions
        .iter()
        .filter(|s| {
            matches!(
                s.status.as_str(),
                "active" | "waiting_approval" | "error" | "idle"
            )
        })
        .map(|s| {
            let prio = match s.status.as_str() {
                "waiting_approval" => 0,
                "active" => 1,
                "error" => 2,
                _ => 3,
            };
            let task_text = s
                .current_focus
                .as_deref()
                .or(s.custom_title.as_deref())
                .or(s.last_user_input.as_deref())
                .unwrap_or("")
                .trim();
            let short_task: String = task_text.chars().take(60).collect();
            (
                prio,
                json!({
                    "workspace": s.workspace_name,
                    "status": s.status,
                    "phase": s.phase,
                    "task": short_task,
                    "tool": s.active_tool,
                }),
            )
        })
        .collect();
    ranked.sort_by_key(|(p, _)| *p);
    ranked.into_iter().take(6).map(|(_, v)| v).collect()
}

fn summarize_hypr_workspaces(core: &crate::state::AppCore) -> Result<Value, String> {
    let mut ws_cmd = Command::new("hyprctl");
    super::apply_session_env(&mut ws_cmd);
    let ws_out = ws_cmd
        .args(["workspaces", "-j"])
        .output()
        .map_err(|e| format!("Failed running hyprctl workspaces: {e}"))?;
    let mut clients_cmd = Command::new("hyprctl");
    super::apply_session_env(&mut clients_cmd);
    let clients_out = clients_cmd
        .args(["clients", "-j"])
        .output()
        .map_err(|e| format!("Failed running hyprctl clients: {e}"))?;
    let mut active_cmd = Command::new("hyprctl");
    super::apply_session_env(&mut active_cmd);
    let active_out = active_cmd.args(["activeworkspace", "-j"]).output().ok();

    let active_id = active_out
        .as_ref()
        .filter(|o| o.status.success())
        .and_then(|o| serde_json::from_slice::<Value>(&o.stdout).ok())
        .and_then(|v| v.get("id").and_then(Value::as_i64));

    let workspaces: Vec<Value> = serde_json::from_slice(&ws_out.stdout).unwrap_or_default();
    let clients: Vec<Value> = serde_json::from_slice(&clients_out.stdout).unwrap_or_default();

    let mut items = Vec::new();
    let mut used_ids = Vec::new();
    for ws in workspaces {
        let Some(id) = ws.get("id").and_then(Value::as_i64) else {
            continue;
        };
        if id > 0 {
            used_ids.push(id);
        }
        let windows: Vec<String> = clients
            .iter()
            .filter(|c| {
                c.get("workspace")
                    .and_then(|w| w.get("id"))
                    .and_then(Value::as_i64)
                    == Some(id)
            })
            .map(|c| {
                let cls = c.get("class").and_then(Value::as_str).unwrap_or("app");
                let title = c.get("title").and_then(Value::as_str).unwrap_or("");
                let short: String = title.chars().take(40).collect();
                if short.is_empty() {
                    cls.to_string()
                } else {
                    format!("{cls} ({short})")
                }
            })
            .collect();
        items.push(json!({
            "id": id,
            "active": active_id == Some(id),
            "windows": windows,
        }));
    }
    items.sort_by_key(|v| v.get("id").and_then(Value::as_i64).unwrap_or(999));

    let free_ws = compute_free_workspaces(&used_ids);
    let next_free = free_ws.first().copied();
    let agent_tasks = summarize_agent_tasks(core);

    Ok(json!({
        "ok": true,
        "activeWorkspace": active_id,
        "workspaces": items,
        "freeWorkspaces": free_ws,
        "nextFreeWorkspace": next_free,
        "agentTasks": agent_tasks,
    }))
}

pub fn resolve_workspace_target(args: &Value) -> Result<String, String> {
    if let Some(num) = args.get("workspace").and_then(Value::as_i64) {
        if (1..=10).contains(&num) {
            return Ok(num.to_string());
        }
        return Err("Workspace number must be between 1 and 10.".to_string());
    }
    if let Some(dir) = args
        .get("direction")
        .and_then(Value::as_str)
        .map(|s| s.trim().to_ascii_lowercase())
    {
        return match dir.as_str() {
            "next" | "right" => Ok("e+1".to_string()),
            "previous" | "prev" | "left" => Ok("e-1".to_string()),
            other => Err(format!("Unknown workspace direction '{other}'.")),
        };
    }
    Err("Provide workspace (1-10) or direction (next/previous).".to_string())
}

fn ok_outcome(response: Value, summary: String) -> LiveToolOutcome {
    LiveToolOutcome {
        response,
        post_action: None,
        summary,
        inline_image: None,
    }
}

fn err_outcome(error: String, summary: String) -> LiveToolOutcome {
    LiveToolOutcome {
        response: json!({ "ok": false, "error": error }),
        post_action: None,
        summary,
        inline_image: None,
    }
}

fn resolve_optional_target_address(args: &Value) -> Result<Option<(String, String)>, String> {
    if let Some(addr) = args
        .get("address")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        if !is_safe_hypr_address(addr) {
            return Err("Invalid Hyprland window address.".to_string());
        }
        return Ok(Some((addr.to_string(), addr.to_string())));
    }
    let app = args.get("app").and_then(Value::as_str);
    let ws = args.get("workspace").and_then(Value::as_i64);
    find_target_window(app, ws)
}

fn exec_hypr_window(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    match action.as_str() {
        "list" => {
            let clients_val = match run_hypr_json(&["clients", "-j"]) {
                Ok(v) => v,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let active_addr = run_hypr_json(&["activewindow", "-j"])
                .ok()
                .and_then(|v| v.get("address").and_then(Value::as_str).map(str::to_string))
                .unwrap_or_default();
            let app_filter = args
                .get("app")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let ws_filter = args.get("workspace").and_then(Value::as_i64);
            if let Some(ws) = ws_filter {
                if !(1..=10).contains(&ws) {
                    let e = "Workspace number must be between 1 and 10.".to_string();
                    return err_outcome(e.clone(), e);
                }
            }
            let empty = Vec::new();
            let list: Vec<Value> = clients_val
                .as_array()
                .unwrap_or(&empty)
                .iter()
                .filter(|c| {
                    let ws_id = c
                        .get("workspace")
                        .and_then(|w| w.get("id"))
                        .and_then(Value::as_i64);
                    if let Some(target_ws) = ws_filter {
                        if ws_id != Some(target_ws) {
                            return false;
                        }
                    }
                    if let Some(q) = app_filter {
                        let cls = c.get("class").and_then(Value::as_str).unwrap_or("");
                        let title = c.get("title").and_then(Value::as_str).unwrap_or("");
                        if !client_matches_app(cls, title, q) {
                            return false;
                        }
                    }
                    true
                })
                .map(|c| {
                    let addr = c.get("address").and_then(Value::as_str).unwrap_or("");
                    let title: String = c
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .chars()
                        .take(60)
                        .collect();
                    json!({
                        "address": addr,
                        "class": c.get("class").and_then(Value::as_str).unwrap_or(""),
                        "title": title,
                        "workspace": c.get("workspace").and_then(|w| w.get("id")).and_then(Value::as_i64),
                        "monitor": c.get("monitor").and_then(Value::as_i64),
                        "floating": c.get("floating").and_then(Value::as_bool).unwrap_or(false),
                        "fullscreen": c.get("fullscreen").and_then(Value::as_i64).unwrap_or(0),
                        "pinned": c.get("pinned").and_then(Value::as_bool).unwrap_or(false),
                        "focused": !active_addr.is_empty() && addr == active_addr,
                        "at": c.get("at").cloned().unwrap_or(Value::Null),
                        "size": c.get("size").cloned().unwrap_or(Value::Null),
                    })
                })
                .collect();
            let count = list.len();
            ok_outcome(
                json!({ "ok": true, "count": count, "windows": list }),
                format!("Listed {count} windows"),
            )
        }
        "active" => match run_hypr_json(&["activewindow", "-j"]) {
            Ok(v) => {
                let addr = v.get("address").and_then(Value::as_str).unwrap_or("");
                if addr.is_empty() {
                    return ok_outcome(
                        json!({ "ok": true, "focused": false }),
                        "No active window".to_string(),
                    );
                }
                let title: String = v
                    .get("title")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .chars()
                    .take(60)
                    .collect();
                let cls = v.get("class").and_then(Value::as_str).unwrap_or("");
                ok_outcome(
                    json!({
                        "ok": true,
                        "focused": true,
                        "address": addr,
                        "class": cls,
                        "title": title,
                        "workspace": v.get("workspace").and_then(|w| w.get("id")).and_then(Value::as_i64),
                        "monitor": v.get("monitor").and_then(Value::as_i64),
                        "floating": v.get("floating").and_then(Value::as_bool).unwrap_or(false),
                        "fullscreen": v.get("fullscreen").and_then(Value::as_i64).unwrap_or(0),
                        "pinned": v.get("pinned").and_then(Value::as_bool).unwrap_or(false),
                        "at": v.get("at").cloned().unwrap_or(Value::Null),
                        "size": v.get("size").cloned().unwrap_or(Value::Null),
                    }),
                    format!("Active window: {cls}"),
                )
            }
            Err(e) => err_outcome(e.clone(), e),
        },
        "focus" => {
            if let Some(dir) = args
                .get("direction")
                .and_then(Value::as_str)
                .filter(|s| !s.trim().is_empty())
            {
                return match build_hypr_focus_direction_lua(dir)
                    .and_then(|expr| run_hypr_dispatch(&expr))
                {
                    Ok(()) => ok_outcome(
                        json!({ "ok": true, "direction": dir }),
                        format!("Focused {dir}"),
                    ),
                    Err(e) => err_outcome(e.clone(), "Focus failed".to_string()),
                };
            }
            match resolve_optional_target_address(args) {
                Ok(Some((addr, label))) => match build_hypr_focus_window_lua(&addr)
                    .and_then(|expr| run_hypr_dispatch(&expr))
                {
                    Ok(()) => ok_outcome(
                        json!({ "ok": true, "focused": label, "address": addr }),
                        format!("Focused {label}"),
                    ),
                    Err(e) => err_outcome(e.clone(), "Focus window failed".to_string()),
                },
                Ok(None) => {
                    let e = "Provide direction, app, workspace, or address to focus.".to_string();
                    err_outcome(e.clone(), e)
                }
                Err(e) => err_outcome(e.clone(), e),
            }
        }
        "move_workspace" => {
            let Some(ws) = args.get("workspace").and_then(Value::as_i64) else {
                let e = "Provide workspace (1-10) for move_workspace.".to_string();
                return err_outcome(e.clone(), e);
            };
            let silent = args.get("silent").and_then(Value::as_bool).unwrap_or(false);
            let target = if let Some(addr) = args
                .get("address")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                if !is_safe_hypr_address(addr) {
                    let e = "Invalid Hyprland window address.".to_string();
                    return err_outcome(e.clone(), e);
                }
                Some((addr.to_string(), addr.to_string()))
            } else if args
                .get("app")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .is_some()
            {
                match find_target_window(args.get("app").and_then(Value::as_str), None) {
                    Ok(t) => t,
                    Err(e) => return err_outcome(e.clone(), e),
                }
            } else {
                let has_active = run_hypr_json(&["activewindow", "-j"])
                    .ok()
                    .and_then(|v| {
                        v.get("address")
                            .and_then(Value::as_str)
                            .map(|s| !s.trim().is_empty())
                    })
                    .unwrap_or(false);
                if !has_active {
                    let e = "No focused window on the current workspace to move. Pass app='<name>' (e.g. app='chromium') to move a window from another workspace.".to_string();
                    return err_outcome(e.clone(), e);
                }
                None
            };
            let addr_opt = target.as_ref().map(|(a, _)| a.as_str());
            let label = target
                .as_ref()
                .map(|(_, l)| l.clone())
                .unwrap_or_else(|| "focused window".to_string());
            match build_hypr_move_window_lua(ws, silent, addr_opt)
                .and_then(|expr| run_hypr_dispatch(&expr))
            {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "moved": label, "workspace": ws, "silent": silent }),
                    format!("Moved {label} to ws {ws}"),
                ),
                Err(e) => err_outcome(e.clone(), "Move window failed".to_string()),
            }
        }
        "swap" => {
            let dir = args.get("direction").and_then(Value::as_str).unwrap_or("");
            match build_hypr_swap_lua(dir).and_then(|expr| run_hypr_dispatch(&expr)) {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "swapped": dir }),
                    format!("Swapped window {dir}"),
                ),
                Err(e) => err_outcome(e.clone(), "Swap window failed".to_string()),
            }
        }
        "float" | "fullscreen" | "center" | "pin" => {
            let target = match resolve_optional_target_address(args) {
                Ok(t) => t,
                Err(e) => return err_outcome(e.clone(), e),
            };
            if let Some((addr, _)) = &target {
                if let Err(e) =
                    build_hypr_focus_window_lua(addr).and_then(|expr| run_hypr_dispatch(&expr))
                {
                    return err_outcome(e.clone(), "Could not focus target window".to_string());
                }
            }
            let expr_res = match action.as_str() {
                "float" => build_hypr_float_lua(args.get("mode").and_then(Value::as_str)),
                "fullscreen" => Ok("hl.dsp.window.fullscreen()".to_string()),
                "center" => Ok("hl.dsp.window.center()".to_string()),
                "pin" => Ok("hl.dsp.window.pin()".to_string()),
                _ => unreachable!(),
            };
            let label = target
                .as_ref()
                .map(|(_, l)| l.clone())
                .unwrap_or_else(|| "focused window".to_string());
            match expr_res.and_then(|expr| run_hypr_dispatch(&expr)) {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "action": action, "window": label }),
                    format!("{action}: {label}"),
                ),
                Err(e) => err_outcome(e.clone(), format!("{action} failed")),
            }
        }
        "toggle_split" => match run_hypr_dispatch("hl.dsp.layout(\"togglesplit\")") {
            Ok(()) => ok_outcome(
                json!({ "ok": true, "action": "toggle_split" }),
                "Toggled split layout".to_string(),
            ),
            Err(e) => err_outcome(e.clone(), "Toggle split failed".to_string()),
        },
        other => {
            let e = format!(
                "Unknown hypr_window action '{other}'. Use list, active, focus, move_workspace, swap, float, fullscreen, center, pin, or toggle_split."
            );
            err_outcome(e.clone(), e)
        }
    }
}

fn exec_hypr_monitor(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    match action.as_str() {
        "list" => match run_hypr_json(&["monitors", "all", "-j"]) {
            Ok(raw) => {
                let summary = summarize_monitors_json(&raw);
                let count = summary["monitors"].as_array().map(|a| a.len()).unwrap_or(0);
                let mode = summary["displayMode"].as_str().unwrap_or("laptop");
                let msg = format!("{count} monitor(s) ({mode})");
                ok_outcome(summary, msg)
            }
            Err(e) => err_outcome(e.clone(), e),
        },
        "preset" => {
            let mode = args
                .get("mode")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_ascii_lowercase();
            if !matches!(mode.as_str(), "laptop" | "extend" | "mirror" | "external") {
                let e =
                    "Invalid display mode. Use laptop, extend, mirror, or external.".to_string();
                return err_outcome(e.clone(), e);
            }
            let monitors = match run_hypr_json(&["monitors", "all", "-j"]) {
                Ok(raw) => summarize_monitors_json(&raw),
                Err(e) => return err_outcome(e.clone(), e),
            };
            let has_ext = monitors["hasExternalMonitor"].as_bool().unwrap_or(false);
            if mode != "laptop" && !has_ext {
                let e = "No external monitor is connected.".to_string();
                return err_outcome(e.clone(), e);
            }
            let payload = json!({
                "domain": "system",
                "action": "display_mode",
                "mode": mode,
            })
            .to_string();
            match super::notch::call_island_ipc(&["action", &payload]) {
                Ok(raw) => match serde_json::from_str::<Value>(&raw) {
                    Ok(parsed) => {
                        let summary = parsed
                            .get("summary")
                            .or_else(|| parsed.get("error"))
                            .and_then(Value::as_str)
                            .unwrap_or("Display mode updated")
                            .to_string();
                        ok_outcome(parsed, summary)
                    }
                    Err(e) => err_outcome(
                        format!("Invalid display preset response: {e}"),
                        "Display preset failed".to_string(),
                    ),
                },
                Err(e) => err_outcome(e.clone(), e),
            }
        }
        "focus" => {
            let target = args
                .get("monitor")
                .or_else(|| args.get("direction"))
                .and_then(Value::as_str)
                .unwrap_or("");
            match build_hypr_focus_monitor_lua(target).and_then(|expr| run_hypr_dispatch(&expr)) {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "monitor": target }),
                    format!("Focused monitor {target}"),
                ),
                Err(e) => err_outcome(e.clone(), "Focus monitor failed".to_string()),
            }
        }
        "move_workspace" => {
            let target = args
                .get("monitor")
                .or_else(|| args.get("direction"))
                .and_then(Value::as_str)
                .unwrap_or("");
            let ws = args.get("workspace").and_then(Value::as_i64);
            match build_hypr_move_workspace_to_monitor_lua(ws, target)
                .and_then(|expr| run_hypr_dispatch(&expr))
            {
                Ok(()) => {
                    let msg = match ws {
                        Some(id) => format!("Moved workspace {id} to monitor {target}"),
                        None => format!("Moved active workspace to monitor {target}"),
                    };
                    ok_outcome(
                        json!({ "ok": true, "workspace": ws, "monitor": target }),
                        msg,
                    )
                }
                Err(e) => err_outcome(e.clone(), "Move workspace to monitor failed".to_string()),
            }
        }
        "swap_monitors" => match run_hypr_dispatch("hl.dsp.workspace.swap_monitors()") {
            Ok(()) => ok_outcome(
                json!({ "ok": true, "action": "swap_monitors" }),
                "Swapped workspaces between monitors".to_string(),
            ),
            Err(e) => err_outcome(e.clone(), "Swap monitors failed".to_string()),
        },
        other => {
            let e = format!(
                "Unknown hypr_monitor action '{other}'. Use list, preset, focus, move_workspace, or swap_monitors."
            );
            err_outcome(e.clone(), e)
        }
    }
}

pub(super) fn exec_hypr_tool(
    core: &crate::state::AppCore,
    call: &super::schema::LiveFunctionCall,
) -> LiveToolOutcome {
    match call.name.as_str() {
        "hypr_window" => exec_hypr_window(&call.args),
        "hypr_monitor" => exec_hypr_monitor(&call.args),
        "list_workspaces" => match summarize_hypr_workspaces(core) {
            Ok(data) => {
                let count = data["workspaces"].as_array().map(|a| a.len()).unwrap_or(0);
                ok_outcome(data, format!("Listed {count} workspaces"))
            }
            Err(e) => err_outcome(e.clone(), e),
        },
        "switch_workspace" => match resolve_workspace_target(&call.args) {
            Ok(target) => {
                let move_win = call
                    .args
                    .get("move_window")
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
                // This Hyprland setup uses Lua config mode, so `hyprctl dispatch` expects `hl.dsp.*(...)`.
                let lua_expr = build_hypr_workspace_lua(&target, move_win);
                let mut cmd = Command::new("hyprctl");
                super::apply_session_env(&mut cmd);
                let out = cmd.args(["dispatch", &lua_expr]).output();
                match out {
                    Ok(res) if res.status.success() => {
                        let msg = if move_win {
                            format!("Moved window to workspace {target}")
                        } else {
                            format!("Switched to workspace {target}")
                        };
                        ok_outcome(
                            json!({ "ok": true, "workspace": target, "moved": move_win, "result": msg }),
                            msg,
                        )
                    }
                    Ok(res) => {
                        let detail = format!(
                            "{}{}",
                            String::from_utf8_lossy(&res.stdout).trim(),
                            String::from_utf8_lossy(&res.stderr).trim()
                        );
                        eprintln!("[nova-live] hyprctl failed for '{lua_expr}': {detail}");
                        err_outcome(
                            if detail.is_empty() {
                                "hyprctl dispatch failed.".to_string()
                            } else {
                                detail
                            },
                            "Workspace switch failed".to_string(),
                        )
                    }
                    Err(e) => err_outcome(
                        format!("Failed running hyprctl: {e}"),
                        "Workspace switch failed".to_string(),
                    ),
                }
            }
            Err(e) => err_outcome(e.clone(), e),
        },
        "close_window" => {
            let app = call.args.get("app").and_then(Value::as_str);
            let workspace = call.args.get("workspace").and_then(Value::as_i64);
            let addr_arg = call
                .args
                .get("address")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let close_all = call
                .args
                .get("all")
                .and_then(Value::as_bool)
                .unwrap_or(false);

            if let Some(addr) = addr_arg {
                if !is_safe_hypr_address(addr) {
                    let e = "Invalid Hyprland window address.".to_string();
                    return err_outcome(e.clone(), e);
                }
                return match build_hypr_close_lua(Some(addr))
                    .and_then(|expr| run_hypr_dispatch(&expr))
                {
                    Ok(()) => ok_outcome(
                        json!({ "ok": true, "closed": addr }),
                        format!("Closed {addr}"),
                    ),
                    Err(e) => err_outcome(e, "Close window failed".to_string()),
                };
            }

            if close_all {
                if app.map(str::trim).filter(|s| !s.is_empty()).is_none() && workspace.is_none() {
                    let e = "Provide app or workspace when using all=true.".to_string();
                    return err_outcome(e.clone(), e);
                }
                return match find_matching_windows(app, workspace) {
                    Ok(matches) => {
                        if matches.is_empty() {
                            let e = "No matching open window found.".to_string();
                            return err_outcome(e.clone(), e);
                        }
                        let mut closed = Vec::new();
                        for (addr, label) in matches.into_iter().take(12) {
                            match build_hypr_close_lua(Some(&addr))
                                .and_then(|expr| run_hypr_dispatch(&expr))
                            {
                                Ok(()) => closed.push(label),
                                Err(e) => {
                                    return err_outcome(e, "Close window failed".to_string());
                                }
                            }
                        }
                        let count = closed.len();
                        ok_outcome(
                            json!({ "ok": true, "closedCount": count, "closed": closed }),
                            format!("Closed {count} window(s)"),
                        )
                    }
                    Err(e) => err_outcome(e.clone(), e),
                };
            }

            match find_target_window(app, workspace) {
                Ok(target) => {
                    let addr = target.as_ref().map(|(a, _)| a.as_str());
                    let label = target
                        .as_ref()
                        .map(|(_, l)| l.clone())
                        .unwrap_or_else(|| "focused window".to_string());
                    match build_hypr_close_lua(addr).and_then(|expr| run_hypr_dispatch(&expr)) {
                        Ok(()) => ok_outcome(
                            json!({ "ok": true, "closed": label }),
                            format!("Closed {label}"),
                        ),
                        Err(e) => err_outcome(e, "Close window failed".to_string()),
                    }
                }
                Err(e) => err_outcome(e.clone(), e),
            }
        }
        "close_tab" => {
            let app = call.args.get("app").and_then(Value::as_str);
            let workspace = call.args.get("workspace").and_then(Value::as_i64);
            match find_target_window(app, workspace) {
                Ok(target) => {
                    let addr = target.as_ref().map(|(a, _)| a.as_str());
                    let label = target
                        .as_ref()
                        .map(|(_, l)| l.clone())
                        .unwrap_or_else(|| "focused window".to_string());
                    match build_hypr_close_tab_lua(addr).and_then(|expr| run_hypr_dispatch(&expr)) {
                        Ok(()) => ok_outcome(
                            json!({ "ok": true, "closedTabIn": label }),
                            format!("Closed tab in {label}"),
                        ),
                        Err(e) => err_outcome(e, "Close tab failed".to_string()),
                    }
                }
                Err(e) => err_outcome(e.clone(), e),
            }
        }
        _ => unreachable!(),
    }
}
