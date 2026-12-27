use super::schema::LiveToolOutcome;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::process::Command;
use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Default)]
struct NotchFollowState {
    open: bool,
    active_tab: String,
    system_sub_tab: String,
    updated_unix_ms: u64,
    recent_transitions: VecDeque<String>,
}

fn notch_follow_store() -> &'static Mutex<NotchFollowState> {
    static STORE: OnceLock<Mutex<NotchFollowState>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(NotchFollowState::default()))
}

fn now_unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Records notch expand/collapse and page changes reported by Quickshell so Live voice follows along.
pub fn update_notch_context(open: bool, active_tab: &str, system_sub_tab: &str) {
    let tab = active_tab.trim();
    let sub = system_sub_tab.trim();
    let Ok(mut st) = notch_follow_store().lock() else {
        return;
    };
    let page_label = if tab == "system" && sub == "notifs" {
        "system (notifs)".to_string()
    } else {
        tab.to_string()
    };
    let event = if !open && st.open {
        "closed notch".to_string()
    } else if open && !st.open {
        format!("opened {page_label}")
    } else if open && (st.active_tab != tab || st.system_sub_tab != sub) {
        format!("switched to {page_label}")
    } else {
        String::new()
    };
    st.open = open;
    st.active_tab = tab.to_string();
    st.system_sub_tab = sub.to_string();
    st.updated_unix_ms = now_unix_ms();
    if !event.is_empty() {
        st.recent_transitions.push_back(event);
        while st.recent_transitions.len() > 8 {
            st.recent_transitions.pop_front();
        }
    }
}

pub fn notch_context_snapshot() -> Value {
    let Ok(st) = notch_follow_store().lock() else {
        return json!({ "recentTransitions": [] });
    };
    json!({
        "lastOpen": st.open,
        "lastTab": st.active_tab,
        "lastSystemSubTab": st.system_sub_tab,
        "updatedUnixMs": st.updated_unix_ms,
        "recentTransitions": st.recent_transitions.iter().cloned().collect::<Vec<_>>(),
    })
}

/// Strict allowlist for NOVA Dynamic Island (notch) page names.
pub fn normalize_notch_page(raw: &str, allow_all: bool) -> Result<String, String> {
    let key = raw.trim().to_ascii_lowercase();
    let mapped = match key.as_str() {
        "" | "current" => return Ok("current".to_string()),
        "search" | "apps_search" | "launcher" => "search",
        "windows" | "window" => "windows",
        "agents" | "agent" | "agy" => "agents",
        "chat" => "chat",
        "system" | "controls" | "control" | "settings" => "system",
        "calendar" | "agenda" | "schedule" => "calendar",
        "notifs" | "notif" | "notifications" | "notification" => "notifs",
        "power" => "power",
        "apps" | "tasks" | "task" | "processes" | "monitor" | "มอนิเตอร์" => {
            "apps"
        }
        "focus" | "timer" | "pomodoro" | "todo" => "focus",
        "clip" | "clipboard" | "shelf" => "clip",
        "all" if allow_all => "all",
        other => {
            return Err(format!(
                "Unknown notch page '{other}'. Valid pages: search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip."
            ));
        }
    };
    Ok(mapped.to_string())
}

pub(super) fn call_island_ipc(args: &[&str]) -> Result<String, String> {
    let mut cmd_args = vec!["-c", "nova", "ipc", "call", "island"];
    cmd_args.extend_from_slice(args);
    let mut cmd = Command::new("qs");
    super::apply_session_env(&mut cmd);
    let out = cmd
        .args(&cmd_args)
        .output()
        .map_err(|e| format!("Failed calling qs IPC: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        let out_s = String::from_utf8_lossy(&out.stdout).trim().to_string();
        return Err(if !err.is_empty() {
            err
        } else if !out_s.is_empty() {
            out_s
        } else {
            "qs IPC call failed.".to_string()
        });
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub(super) fn query_notch_state(page: &str) -> Result<Value, String> {
    let raw = call_island_ipc(&["state", page])?;
    let mut parsed: Value =
        serde_json::from_str(&raw).map_err(|e| format!("Invalid notch state JSON: {e}"))?;
    if let Some(obj) = parsed.as_object_mut() {
        obj.insert("followAlong".to_string(), notch_context_snapshot());
    }
    Ok(parsed)
}

pub(super) fn exec_control_notch(call: &super::schema::LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "control_notch" => {
            let action = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_ascii_lowercase();
            let raw_page = call.args.get("page").and_then(Value::as_str).unwrap_or("");
            let ipc_res = match action.as_str() {
                "close" | "collapse" => call_island_ipc(&["close"]).map(|_| "current".to_string()),
                "next" => call_island_ipc(&["step", "1"]).map(|_| "current".to_string()),
                "previous" | "prev" => call_island_ipc(&["step", "-1"]).map(|_| "current".to_string()),
                "open" | "expand" | "toggle" | "switch" => {
                    let norm = match normalize_notch_page(raw_page, false) {
                        Ok(p) => p,
                        Err(e) => {
                            return LiveToolOutcome {
                                response: json!({ "ok": false, "error": e }),
                                post_action: None,
                                summary: e,
                                inline_image: None,
                            };
                        }
                    };
                    let target_arg = if norm == "current" {
                        "search"
                    } else if norm == "calendar" {
                        "system"
                    } else {
                        norm.as_str()
                    };
                    let ipc_verb = if action == "toggle" { "toggle" } else { "open" };
                    call_island_ipc(&[ipc_verb, target_arg]).map(|_| norm)
                }
                other => Err(format!(
                    "Unknown notch action '{other}'. Use open, close, toggle, switch, next, or previous."
                )),
            };
            match ipc_res {
                Ok(state_page) => {
                    let tab_res = call_island_ipc(&["debug_focus"])
                        .ok()
                        .and_then(|raw| serde_json::from_str::<Value>(&raw).ok());
                    let open = tab_res
                        .as_ref()
                        .and_then(|v| v.get("open"))
                        .and_then(Value::as_bool)
                        .unwrap_or(action != "close" && action != "collapse");
                    let active_tab = tab_res
                        .as_ref()
                        .and_then(|v| v.get("activeTab"))
                        .and_then(Value::as_str)
                        .unwrap_or(state_page.as_str())
                        .to_string();
                    let sub_tab = if state_page == "notifs" {
                        "notifs"
                    } else {
                        "controls"
                    };
                    update_notch_context(open, &active_tab, sub_tab);
                    let summary = if action == "close" || action == "collapse" {
                        "Closed notch".to_string()
                    } else {
                        format!("Notch {action}: {state_page}")
                    };
                    LiveToolOutcome {
                        response: json!({
                            "ok": true,
                            "action": action,
                            "open": open,
                            "activeTab": active_tab,
                            "page": state_page,
                        }),
                        post_action: None,
                        summary,
                        inline_image: None,
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Notch {action} failed"),
                    inline_image: None,
                },
            }
        }
        _ => unreachable!(),
    }
}

pub(super) fn exec_get_notch_state(call: &super::schema::LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "get_notch_state" => {
            let raw_page = call.args.get("page").and_then(Value::as_str).unwrap_or("");
            let page = match normalize_notch_page(raw_page, true) {
                Ok(p) => p,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
                        inline_image: None,
                    };
                }
            };
            match query_notch_state(&page) {
                Ok(snapshot) => {
                    if let Some(open) = snapshot.get("open").and_then(Value::as_bool) {
                        let tab = snapshot
                            .get("activeTab")
                            .and_then(Value::as_str)
                            .unwrap_or("");
                        let sub = snapshot
                            .get("systemSubTab")
                            .and_then(Value::as_str)
                            .unwrap_or("");
                        update_notch_context(open, tab, sub);
                    }
                    LiveToolOutcome {
                        response: json!({ "ok": true, "notch": snapshot }),
                        post_action: None,
                        summary: format!("Read notch ({page})"),
                        inline_image: None,
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: "Read notch failed".to_string(),
                    inline_image: None,
                },
            }
        }
        _ => unreachable!(),
    }
}
