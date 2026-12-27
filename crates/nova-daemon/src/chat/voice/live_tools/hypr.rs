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

fn is_safe_hypr_address(addr: &str) -> bool {
    addr.strip_prefix("0x")
        .map(|hex| !hex.is_empty() && hex.chars().all(|c| c.is_ascii_hexdigit()))
        .unwrap_or(false)
}

fn client_matches_app(cls: &str, title: &str, raw_query: &str) -> bool {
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
        "browser" | "web" | "เว็บ" => &["zen", "firefox", "chromium", "chrome"],
        "terminal" | "term" => &["kitty", "alacritty", "foot", "wezterm"],
        "editor" | "vscode" | "vs code" => &["code"],
        _ => &[],
    };
    if !aliases.is_empty() {
        return aliases.iter().any(|a| cls_l.contains(a));
    }
    cls_l.contains(&q) || title_l.contains(&q)
}

pub(super) fn find_target_window(
    app: Option<&str>,
    workspace: Option<i64>,
) -> Result<Option<(String, String)>, String> {
    let app_clean = app.map(str::trim).filter(|s| !s.is_empty());
    if app_clean.is_none() && workspace.is_none() {
        return Ok(None);
    }
    if let Some(ws) = workspace {
        if !(1..=10).contains(&ws) {
            return Err("Workspace number must be between 1 and 10.".to_string());
        }
    }
    let out = Command::new("hyprctl")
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
                "Multiple windows matched ({names}). Ask the user which workspace or app to target."
            ))
        }
    }
}

pub(super) fn run_hypr_dispatch(lua_expr: &str) -> Result<(), String> {
    let res = Command::new("hyprctl")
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
    let ws_out = Command::new("hyprctl")
        .args(["workspaces", "-j"])
        .output()
        .map_err(|e| format!("Failed running hyprctl workspaces: {e}"))?;
    let clients_out = Command::new("hyprctl")
        .args(["clients", "-j"])
        .output()
        .map_err(|e| format!("Failed running hyprctl clients: {e}"))?;
    let active_out = Command::new("hyprctl")
        .args(["activeworkspace", "-j"])
        .output()
        .ok();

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

pub(super) fn exec_hypr_tool(
    core: &crate::state::AppCore,
    call: &super::schema::LiveFunctionCall,
) -> LiveToolOutcome {
    match call.name.as_str() {
        "list_workspaces" => match summarize_hypr_workspaces(core) {
            Ok(data) => {
                let count = data["workspaces"].as_array().map(|a| a.len()).unwrap_or(0);
                LiveToolOutcome {
                    response: data,
                    post_action: None,
                    summary: format!("Listed {count} workspaces"),
                }
            }
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
            },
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
                let out = Command::new("hyprctl")
                    .args(["dispatch", &lua_expr])
                    .output();
                match out {
                    Ok(res) if res.status.success() => {
                        let msg = if move_win {
                            format!("Moved window to workspace {target}")
                        } else {
                            format!("Switched to workspace {target}")
                        };
                        LiveToolOutcome {
                            response: json!({ "ok": true, "workspace": target, "moved": move_win, "result": msg }),
                            post_action: None,
                            summary: msg,
                        }
                    }
                    Ok(res) => {
                        let detail = format!(
                            "{}{}",
                            String::from_utf8_lossy(&res.stdout).trim(),
                            String::from_utf8_lossy(&res.stderr).trim()
                        );
                        eprintln!("[nova-live] hyprctl failed for '{lua_expr}': {detail}");
                        LiveToolOutcome {
                            response: json!({
                                "ok": false,
                                "error": if detail.is_empty() { "hyprctl dispatch failed.".to_string() } else { detail }
                            }),
                            post_action: None,
                            summary: "Workspace switch failed".to_string(),
                        }
                    }
                    Err(e) => LiveToolOutcome {
                        response: json!({ "ok": false, "error": format!("Failed running hyprctl: {e}") }),
                        post_action: None,
                        summary: "Workspace switch failed".to_string(),
                    },
                }
            }
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
            },
        },
        "close_window" => {
            let app = call.args.get("app").and_then(Value::as_str);
            let workspace = call.args.get("workspace").and_then(Value::as_i64);
            match find_target_window(app, workspace) {
                Ok(target) => {
                    let addr = target.as_ref().map(|(a, _)| a.as_str());
                    let label = target
                        .as_ref()
                        .map(|(_, l)| l.clone())
                        .unwrap_or_else(|| "focused window".to_string());
                    match build_hypr_close_lua(addr).and_then(|expr| run_hypr_dispatch(&expr)) {
                        Ok(()) => LiveToolOutcome {
                            response: json!({ "ok": true, "closed": label }),
                            post_action: None,
                            summary: format!("Closed {label}"),
                        },
                        Err(e) => LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: "Close window failed".to_string(),
                        },
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                },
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
                        Ok(()) => LiveToolOutcome {
                            response: json!({ "ok": true, "closedTabIn": label }),
                            post_action: None,
                            summary: format!("Closed tab in {label}"),
                        },
                        Err(e) => LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: "Close tab failed".to_string(),
                        },
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                },
            }
        }
        _ => unreachable!(),
    }
}
