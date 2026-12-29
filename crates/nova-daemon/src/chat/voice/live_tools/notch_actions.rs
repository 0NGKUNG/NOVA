use super::notch::call_island_ipc;
use super::schema::{LiveFunctionCall, LiveToolOutcome};
use serde_json::{json, Map, Value};

const SYSTEM_ACTIONS: &[&str] = &[
    "brightness",
    "volume",
    "mute",
    "mic_mute",
    "audio_sink",
    "wifi",
    "bluetooth",
    "bluetooth_connect",
    "bluetooth_disconnect",
    "list_shortcuts",
    "night_light",
    "stay_awake",
    "power_saver",
    "charge_limit",
    "auto_rotate",
    "dnd",
    "clear_notifs",
    "display_mode",
    "topbar",
    "keyboard_layout",
    "open_panel",
    "open_settings",
];

const FOCUS_ACTIONS: &[&str] = &["start", "pause", "toggle", "reset", "set_mode", "status"];

const CALENDAR_ACTIONS: &[&str] = &[
    "list",
    "add",
    "toggle_done",
    "delete",
    "set_view",
    "navigate",
    "scroll",
];

const MONITOR_ACTIONS: &[&str] = &[
    "summary",
    "focus_metric",
    "unfocus",
    "focus_peak",
    "set_range",
    "filter",
    "pause",
    "resume",
    "nvme_smart",
    "signal_process",
    "list_processes",
    "expand_process",
    "inspect_process",
    "open_menu",
    "process_action",
];

const PROCESS_MENU_ACTIONS: &[&str] = &[
    "focus_window",
    "suspend",
    "resume",
    "efficiency",
    "priority",
    "end_task",
    "end_tree",
];

const PROTECTED_PROCS: &[&str] = &[
    "systemd",
    "hyprland",
    "qs",
    "quickshell",
    "nova-daemon",
    "dbus-broker",
    "dbus-broker-lau",
    "pipewire",
    "wireplumber",
    "xwayland",
    "login",
    "sddm",
    "agetty",
    "kwin",
    "init",
];

fn is_protected_process(name: &str) -> bool {
    let low = name.trim().to_ascii_lowercase();
    PROTECTED_PROCS.contains(&low.as_str())
}

fn copy_optional_fields(src: &Value, dst: &mut Map<String, Value>, keys: &[&str]) {
    let Some(obj) = src.as_object() else {
        return;
    };
    for &k in keys {
        if let Some(v) = obj.get(k) {
            if !v.is_null() {
                dst.insert(k.to_string(), v.clone());
            }
        }
    }
}

/// Validates and normalizes a grouped `notch_*` live tool call into an `island action <json>` payload.
pub fn build_notch_action_payload(tool_name: &str, args: &Value) -> Result<Value, String> {
    let raw_action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    if raw_action.is_empty() {
        return Err(format!("Missing required 'action' for {tool_name}."));
    }

    let mut payload = Map::new();

    match tool_name {
        "notch_system" => {
            if !SYSTEM_ACTIONS.contains(&raw_action.as_str()) {
                return Err(format!(
                    "Invalid notch_system action '{raw_action}'. Valid: {}.",
                    SYSTEM_ACTIONS.join(", ")
                ));
            }
            payload.insert("domain".into(), json!("system"));
            payload.insert("action".into(), json!(raw_action));
            copy_optional_fields(
                args,
                &mut payload,
                &[
                    "value", "delta", "deltaK", "enabled", "mode", "name", "panel", "page",
                    "sub_page", "query",
                ],
            );
            if raw_action == "wifi"
                && args.get("enabled").and_then(Value::as_bool) != Some(true)
                && args.get("confirm").and_then(Value::as_bool) != Some(true)
            {
                return Err(
                    "Turning off Wi-Fi disconnects the internet and Live Voice. If the user meant closing the Wi-Fi panel, call notch_system(action='open_panel', panel='close') instead. Otherwise ask the user to confirm first and retry with confirm=true."
                        .into(),
                );
            }
            if raw_action == "bluetooth"
                && args.get("enabled").and_then(Value::as_bool) != Some(true)
                && args.get("confirm").and_then(Value::as_bool) != Some(true)
            {
                return Err(
                    "Turning off the Bluetooth adapter disconnects all Bluetooth devices. To disconnect one device (e.g. headphones or controller), call notch_system(action='bluetooth_disconnect', name=...) instead. To close the Bluetooth panel, call open_panel(panel='close'). Otherwise ask the user to confirm first and retry with confirm=true."
                        .into(),
                );
            }
            if matches!(
                raw_action.as_str(),
                "bluetooth_connect" | "bluetooth_disconnect"
            ) && args
                .get("name")
                .and_then(Value::as_str)
                .map(str::trim)
                .unwrap_or("")
                .is_empty()
            {
                return Err(
                    "Provide device name or MAC substring (e.g. 'Headphones', 'Controller')."
                        .into(),
                );
            }
            if raw_action == "open_panel" {
                let p = payload
                    .get("panel")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .to_ascii_lowercase();
                if !matches!(
                    p.as_str(),
                    "wifi" | "bluetooth" | "sound" | "display" | "notifs" | "close"
                ) {
                    return Err(
                        "Invalid panel. Use: wifi, bluetooth, sound, display, notifs, close."
                            .into(),
                    );
                }
                payload.insert("panel".into(), json!(p));
            }
            if raw_action == "brightness" {
                if let Some(v) = payload.get("value").and_then(Value::as_f64) {
                    payload.insert("value".into(), json!(v.round().clamp(5.0, 100.0) as i64));
                }
            }
            if raw_action == "volume" {
                if let Some(v) = payload.get("value").and_then(Value::as_f64) {
                    payload.insert("value".into(), json!(v.round().clamp(0.0, 150.0) as i64));
                }
            }
            if raw_action == "display_mode" {
                let m = payload
                    .get("mode")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .to_ascii_lowercase();
                if !matches!(m.as_str(), "extend" | "mirror" | "external" | "laptop") {
                    return Err(
                        "Invalid display_mode. Use: extend, mirror, external, laptop.".into(),
                    );
                }
                payload.insert("mode".into(), json!(m));
            }
        }
        "notch_focus" => {
            if !FOCUS_ACTIONS.contains(&raw_action.as_str()) {
                return Err(format!(
                    "Invalid notch_focus action '{raw_action}'. Valid: {}.",
                    FOCUS_ACTIONS.join(", ")
                ));
            }
            payload.insert("domain".into(), json!("focus"));
            payload.insert("action".into(), json!(raw_action));
            copy_optional_fields(args, &mut payload, &["mode", "open"]);
        }
        "notch_calendar" => {
            if !CALENDAR_ACTIONS.contains(&raw_action.as_str()) {
                return Err(format!(
                    "Invalid notch_calendar action '{raw_action}'. Valid: {}.",
                    CALENDAR_ACTIONS.join(", ")
                ));
            }
            payload.insert("domain".into(), json!("calendar"));
            payload.insert("action".into(), json!(raw_action));
            copy_optional_fields(
                args,
                &mut payload,
                &[
                    "id",
                    "title",
                    "date",
                    "start",
                    "end",
                    "tag",
                    "note",
                    "special",
                    "icon",
                    "limit",
                    "view",
                    "step",
                    "count",
                    "scope",
                    "month",
                    "direction",
                    "hours",
                    "hour",
                    "to",
                ],
            );
        }
        "notch_monitor" => {
            if !MONITOR_ACTIONS.contains(&raw_action.as_str()) {
                return Err(format!(
                    "Invalid notch_monitor action '{raw_action}'. Valid: {}.",
                    MONITOR_ACTIONS.join(", ")
                ));
            }
            if raw_action == "signal_process" {
                if let Some(pid) = args.get("pid").and_then(Value::as_i64) {
                    if pid <= 1 {
                        return Err("Refusing to signal PID <= 1.".into());
                    }
                }
                if let Some(name) = args.get("name").and_then(Value::as_str) {
                    if is_protected_process(name) {
                        return Err(format!(
                            "Protected system process '{name}' cannot be signaled."
                        ));
                    }
                }
            }
            if raw_action == "process_action" {
                let menu_act = args
                    .get("menu_action")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .to_ascii_lowercase();
                if !PROCESS_MENU_ACTIONS.contains(&menu_act.as_str()) {
                    return Err(format!(
                        "Invalid menu_action '{menu_act}'. Valid: {}.",
                        PROCESS_MENU_ACTIONS.join(", ")
                    ));
                }
                if matches!(menu_act.as_str(), "end_task" | "end_tree")
                    && args.get("confirm").and_then(Value::as_bool) != Some(true)
                {
                    return Err(
                        "Ending a process or process tree requires confirm=true after asking the user."
                            .into(),
                    );
                }
                if matches!(menu_act.as_str(), "suspend" | "end_task" | "end_tree") {
                    if let Some(pid) = args.get("pid").and_then(Value::as_i64) {
                        if pid <= 1 {
                            return Err("Refusing to act on PID <= 1.".into());
                        }
                    }
                    if let Some(name) = args.get("name").and_then(Value::as_str) {
                        if is_protected_process(name) {
                            return Err(format!(
                                "Protected system process '{name}' cannot be modified."
                            ));
                        }
                    }
                }
                if menu_act == "priority" {
                    let nice = args.get("nice").and_then(Value::as_i64).unwrap_or(0);
                    if !(-10..=19).contains(&nice) {
                        return Err("nice must be between -10 and 19.".into());
                    }
                }
            }
            payload.insert("domain".into(), json!("monitor"));
            payload.insert("action".into(), json!(raw_action));
            copy_optional_fields(
                args,
                &mut payload,
                &[
                    "metric",
                    "range",
                    "query",
                    "pid",
                    "name",
                    "signal",
                    "sort",
                    "limit",
                    "peak_index",
                    "step",
                    "expanded",
                    "clear",
                    "close",
                    "menu_action",
                    "nice",
                    "confirm",
                ],
            );
        }
        "notch_utility" => match raw_action.as_str() {
            "clip_list" | "clip_search" => {
                payload.insert("domain".into(), json!("clip"));
                payload.insert("action".into(), json!("search"));
                copy_optional_fields(args, &mut payload, &["query", "filter", "limit", "open"]);
            }
            "clip_copy" => {
                payload.insert("domain".into(), json!("clip"));
                payload.insert("action".into(), json!("copy"));
                copy_optional_fields(args, &mut payload, &["index", "id", "query"]);
            }
            "clip_pin" => {
                payload.insert("domain".into(), json!("clip"));
                payload.insert("action".into(), json!("pin"));
                copy_optional_fields(args, &mut payload, &["index", "id", "query"]);
            }
            "clip_delete" => {
                payload.insert("domain".into(), json!("clip"));
                payload.insert("action".into(), json!("delete"));
                copy_optional_fields(args, &mut payload, &["index", "id"]);
            }
            "clip_clear" => {
                if args.get("confirm").and_then(Value::as_bool) != Some(true) {
                    return Err(
                        "Clearing clipboard history requires confirm=true after asking the user."
                            .into(),
                    );
                }
                payload.insert("domain".into(), json!("clip"));
                payload.insert("action".into(), json!("clear"));
                payload.insert("confirm".into(), json!(true));
            }
            "calc" => {
                payload.insert("domain".into(), json!("search"));
                payload.insert("action".into(), json!("calc"));
                copy_optional_fields(args, &mut payload, &["expression"]);
            }
            "search_query" => {
                payload.insert("domain".into(), json!("search"));
                payload.insert("action".into(), json!("query"));
                copy_optional_fields(args, &mut payload, &["query", "open"]);
            }
            "search_run" => {
                payload.insert("domain".into(), json!("search"));
                payload.insert("action".into(), json!("run"));
                copy_optional_fields(args, &mut payload, &["query"]);
            }
            "approve" | "deny" | "skip_question" | "new_chat" | "new_agent" | "switch_chat"
            | "set_agent_model" | "close_chat_tab" => {
                payload.insert("domain".into(), json!("agent_chat"));
                payload.insert("action".into(), json!(raw_action));
                copy_optional_fields(args, &mut payload, &["id", "title", "model", "all", "open"]);
            }
            "delete_chat" => {
                if args.get("confirm").and_then(Value::as_bool) != Some(true) {
                    return Err(
                        "Deleting a chat thread requires confirm=true after asking the user."
                            .into(),
                    );
                }
                payload.insert("domain".into(), json!("agent_chat"));
                payload.insert("action".into(), json!("delete_chat"));
                copy_optional_fields(args, &mut payload, &["id", "title"]);
                payload.insert("confirm".into(), json!(true));
            }
            other => {
                return Err(format!(
                    "Invalid notch_utility action '{other}'. Valid: clip_list, clip_search, clip_copy, clip_pin, clip_delete, clip_clear, calc, search_query, search_run, approve, deny, skip_question, new_chat, new_agent, switch_chat, set_agent_model, close_chat_tab, delete_chat."
                ));
            }
        },
        other => return Err(format!("Unsupported notch action tool '{other}'.")),
    }

    Ok(Value::Object(payload))
}

fn exec_list_shortcuts(query: Option<&str>) -> LiveToolOutcome {
    let home = std::env::var("HOME").unwrap_or_default();
    let script_candidates = [
        format!("{home}/.config/quickshell/nova/scripts/nova-hypr-binds.py"),
        format!("{home}/Projects/NOVA/shell/scripts/nova-hypr-binds.py"),
    ];
    let Some(script) = script_candidates
        .iter()
        .find(|p| std::path::Path::new(p).is_file())
    else {
        let msg = "nova-hypr-binds.py not found.".to_string();
        return LiveToolOutcome {
            response: json!({ "ok": false, "error": msg }),
            post_action: None,
            summary: msg,
            inline_image: None,
        };
    };
    let lua_path = format!("{home}/.config/hypr/hyprland.lua");
    let conf_path = format!("{home}/.config/hypr/hyprland.conf");
    let config_path = if std::path::Path::new(&lua_path).is_file() {
        lua_path
    } else {
        conf_path
    };
    let out = match std::process::Command::new("python3")
        .args([script.as_str(), "list", config_path.as_str()])
        .output()
    {
        Ok(o) if o.status.success() => o,
        Ok(o) => {
            let stderr = String::from_utf8_lossy(&o.stderr).trim().to_string();
            let msg = if stderr.is_empty() {
                "Failed reading Hyprland shortcuts.".to_string()
            } else {
                format!("Failed reading shortcuts: {stderr}")
            };
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": msg }),
                post_action: None,
                summary: msg,
                inline_image: None,
            };
        }
        Err(e) => {
            let msg = format!("Failed running nova-hypr-binds.py: {e}");
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": msg }),
                post_action: None,
                summary: msg,
                inline_image: None,
            };
        }
    };
    let binds: Vec<Value> = match serde_json::from_slice(&out.stdout) {
        Ok(Value::Array(arr)) => arr,
        _ => {
            let msg = "Invalid JSON from nova-hypr-binds.py.".to_string();
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": msg }),
                post_action: None,
                summary: msg,
                inline_image: None,
            };
        }
    };
    let q = query
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_ascii_lowercase());
    let matches: Vec<Value> = binds
        .into_iter()
        .filter(|b| {
            let Some(ref needle) = q else {
                return true;
            };
            let title = b.get("title").and_then(Value::as_str).unwrap_or("");
            let cmd = b.get("command").and_then(Value::as_str).unwrap_or("");
            let cat = b.get("category").and_then(Value::as_str).unwrap_or("");
            let keys = b
                .get("keys")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(Value::as_str)
                        .collect::<Vec<_>>()
                        .join(" + ")
                })
                .unwrap_or_default();
            format!("{title} {cmd} {cat} {keys}")
                .to_ascii_lowercase()
                .contains(needle)
        })
        .take(20)
        .map(|b| {
            let combo = b
                .get("keys")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(Value::as_str)
                        .collect::<Vec<_>>()
                        .join(" + ")
                })
                .unwrap_or_default();
            json!({
                "title": b.get("title").and_then(Value::as_str).unwrap_or(""),
                "combo": combo,
                "category": b.get("category").and_then(Value::as_str).unwrap_or(""),
                "command": b.get("command").and_then(Value::as_str).unwrap_or(""),
            })
        })
        .collect();
    let count = matches.len();
    LiveToolOutcome {
        response: json!({ "ok": true, "count": count, "shortcuts": matches }),
        post_action: None,
        summary: format!("Found {count} shortcut(s)"),
        inline_image: None,
    }
}

pub(super) fn exec_notch_action_tool(call: &LiveFunctionCall) -> LiveToolOutcome {
    if call.name == "notch_system"
        && call
            .args
            .get("action")
            .and_then(Value::as_str)
            .is_some_and(|a| a.trim().eq_ignore_ascii_case("list_shortcuts"))
    {
        return exec_list_shortcuts(call.args.get("query").and_then(Value::as_str));
    }

    let payload = match build_notch_action_payload(&call.name, &call.args) {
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

    let json_str = payload.to_string();
    match call_island_ipc(&["action", &json_str]) {
        Ok(raw) => match serde_json::from_str::<Value>(&raw) {
            Ok(parsed) => {
                let summary = parsed
                    .get("summary")
                    .or_else(|| parsed.get("error"))
                    .and_then(Value::as_str)
                    .unwrap_or("Done")
                    .to_string();
                LiveToolOutcome {
                    response: parsed,
                    post_action: None,
                    summary,
                    inline_image: None,
                }
            }
            Err(e) => {
                let msg = format!("Invalid island action JSON: {e}");
                LiveToolOutcome {
                    response: json!({ "ok": false, "error": msg, "raw": raw }),
                    post_action: None,
                    summary: msg,
                    inline_image: None,
                }
            }
        },
        Err(e) => LiveToolOutcome {
            response: json!({ "ok": false, "error": e }),
            post_action: None,
            summary: e,
            inline_image: None,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_and_clamps_system_and_focus_payloads() {
        let br = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "brightness", "value": 150 }),
        )
        .unwrap();
        assert_eq!(br["domain"], "system");
        assert_eq!(br["value"], 100);

        let vol =
            build_notch_action_payload("notch_system", &json!({ "action": "volume", "value": -5 }))
                .unwrap();
        assert_eq!(vol["value"], 0);

        let bad_disp = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "display_mode", "mode": "tv" }),
        );
        assert!(bad_disp.is_err());

        let focus = build_notch_action_payload(
            "notch_focus",
            &json!({ "action": "start", "mode": "short", "open": true }),
        )
        .unwrap();
        assert_eq!(focus["domain"], "focus");
        assert_eq!(focus["mode"], "short");
        assert_eq!(focus["open"], true);
    }

    #[test]
    fn enforces_safety_gates_for_monitor_and_clipboard() {
        let bad_pid = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "signal_process", "pid": 1, "signal": "term" }),
        );
        assert!(bad_pid.is_err());

        let protected = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "signal_process", "name": "Hyprland", "signal": "term" }),
        );
        assert!(protected.is_err());

        let unconfirmed =
            build_notch_action_payload("notch_utility", &json!({ "action": "clip_clear" }));
        assert!(unconfirmed.is_err());

        let confirmed = build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "clip_clear", "confirm": true }),
        )
        .unwrap();
        assert_eq!(confirmed["domain"], "clip");
        assert_eq!(confirmed["action"], "clear");
        assert_eq!(confirmed["confirm"], true);
    }

    #[test]
    fn maps_calendar_and_utility_domains_cleanly() {
        let cal = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "add", "title": "Team Sync", "date": "2026-10-15", "special": true, "icon": "bd" }),
        )
        .unwrap();
        assert_eq!(cal["domain"], "calendar");
        assert_eq!(cal["special"], true);
        assert_eq!(cal["icon"], "bd");

        let calc = build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "calc", "expression": "2^10" }),
        )
        .unwrap();
        assert_eq!(calc["domain"], "search");
        assert_eq!(calc["action"], "calc");

        let appr =
            build_notch_action_payload("notch_utility", &json!({ "action": "approve" })).unwrap();
        assert_eq!(appr["domain"], "agent_chat");
        assert_eq!(appr["action"], "approve");

        let panel = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "open_panel", "panel": "wifi" }),
        )
        .unwrap();
        assert_eq!(panel["domain"], "system");
        assert_eq!(panel["panel"], "wifi");
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "open_panel", "panel": "invalid" }),
        )
        .is_err());

        // Wi-Fi off / blind toggle requires confirm=true; enabling Wi-Fi is always allowed.
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "wifi", "enabled": false })
        )
        .is_err());
        assert!(build_notch_action_payload("notch_system", &json!({ "action": "wifi" })).is_err());
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "wifi", "enabled": false, "confirm": true }),
        )
        .is_ok());
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "wifi", "enabled": true }),
        )
        .is_ok());

        let cal_view = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "set_view", "view": "month" }),
        )
        .unwrap();
        assert_eq!(cal_view["view"], "month");

        let cal_nav = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "navigate", "step": "next_month" }),
        )
        .unwrap();
        assert_eq!(cal_nav["step"], "next_month");

        let cal_scroll = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "scroll", "hour": 20 }),
        )
        .unwrap();
        assert_eq!(cal_scroll["hour"], 20);

        let cal_multi = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "navigate", "step": "next_day", "count": 5, "view": "today" }),
        )
        .unwrap();
        assert_eq!(cal_multi["count"], 5);
        assert_eq!(cal_multi["view"], "today");

        let cal_month = build_notch_action_payload(
            "notch_calendar",
            &json!({ "action": "list", "scope": "month", "month": "2027-01" }),
        )
        .unwrap();
        assert_eq!(cal_month["scope"], "month");
        assert_eq!(cal_month["month"], "2027-01");

        let peak = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "focus_peak", "metric": "gpu", "peak_index": 1, "range": "15m" }),
        )
        .unwrap();
        assert_eq!(peak["domain"], "monitor");
        assert_eq!(peak["action"], "focus_peak");
        assert_eq!(peak["peak_index"], 1);
        assert_eq!(peak["range"], "15m");

        let procs = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "list_processes", "sort": "ram", "limit": 8 }),
        )
        .unwrap();
        assert_eq!(procs["sort"], "ram");
        assert_eq!(procs["limit"], 8);

        let exp = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "expand_process", "name": "kitty", "expanded": true }),
        )
        .unwrap();
        assert_eq!(exp["action"], "expand_process");
        assert_eq!(exp["expanded"], true);

        let menu = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "open_menu", "name": "kitty" }),
        )
        .unwrap();
        assert_eq!(menu["action"], "open_menu");

        let prio = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "kitty", "menu_action": "priority", "nice": 10 }),
        )
        .unwrap();
        assert_eq!(prio["menu_action"], "priority");
        assert_eq!(prio["nice"], 10);

        let eff = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "kitty", "menu_action": "efficiency" }),
        )
        .unwrap();
        assert_eq!(eff["menu_action"], "efficiency");

        assert!(build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "kitty", "menu_action": "end_task" }),
        )
        .is_err());

        let end_ok = build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "kitty", "menu_action": "end_task", "confirm": true }),
        )
        .unwrap();
        assert_eq!(end_ok["confirm"], true);

        assert!(build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "Hyprland", "menu_action": "end_task", "confirm": true }),
        )
        .is_err());
        assert!(build_notch_action_payload(
            "notch_monitor",
            &json!({ "action": "process_action", "name": "kitty", "menu_action": "priority", "nice": -20 }),
        )
        .is_err());

        let set_model = build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "set_agent_model", "model": "helium", "open": true }),
        )
        .unwrap();
        assert_eq!(set_model["domain"], "agent_chat");
        assert_eq!(set_model["action"], "set_agent_model");
        assert_eq!(set_model["model"], "helium");

        let close_tabs = build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "close_chat_tab", "all": true }),
        )
        .unwrap();
        assert_eq!(close_tabs["action"], "close_chat_tab");
        assert_eq!(close_tabs["all"], true);

        assert!(build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "delete_chat", "title": "Old" }),
        )
        .is_err());
        let del_ok = build_notch_action_payload(
            "notch_utility",
            &json!({ "action": "delete_chat", "title": "Old", "confirm": true }),
        )
        .unwrap();
        assert_eq!(del_ok["confirm"], true);
    }

    #[test]
    fn enforces_bluetooth_off_guard_and_device_names() {
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth", "enabled": false }),
        )
        .is_err());
        assert!(
            build_notch_action_payload("notch_system", &json!({ "action": "bluetooth" })).is_err()
        );
        let bt_on = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth", "enabled": true }),
        )
        .unwrap();
        assert_eq!(bt_on["enabled"], true);
        let bt_off_ok = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth", "enabled": false, "confirm": true }),
        )
        .unwrap();
        assert_eq!(bt_off_ok["enabled"], false);

        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth_connect" }),
        )
        .is_err());
        assert!(build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth_disconnect", "name": "   " }),
        )
        .is_err());
        let bt_disc = build_notch_action_payload(
            "notch_system",
            &json!({ "action": "bluetooth_disconnect", "name": "Xbox" }),
        )
        .unwrap();
        assert_eq!(bt_disc["action"], "bluetooth_disconnect");
        assert_eq!(bt_disc["name"], "Xbox");

        let unfocus =
            build_notch_action_payload("notch_monitor", &json!({ "action": "unfocus" })).unwrap();
        assert_eq!(unfocus["domain"], "monitor");
        assert_eq!(unfocus["action"], "unfocus");
    }
}
