use serde_json::{json, Value};
use std::collections::VecDeque;
use std::process::{Command, Stdio};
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
        "apps" | "tasks" | "task" | "processes" | "monitor" => "apps",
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

fn call_island_ipc(args: &[&str]) -> Result<String, String> {
    let mut cmd_args = vec!["-c", "nova", "ipc", "call", "island"];
    cmd_args.extend_from_slice(args);
    let out = Command::new("qs")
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

fn query_notch_state(page: &str) -> Result<Value, String> {
    let raw = call_island_ipc(&["state", page])?;
    let mut parsed: Value =
        serde_json::from_str(&raw).map_err(|e| format!("Invalid notch state JSON: {e}"))?;
    if let Some(obj) = parsed.as_object_mut() {
        obj.insert("followAlong".to_string(), notch_context_snapshot());
    }
    Ok(parsed)
}

#[derive(Debug, Clone, PartialEq)]
pub struct LiveFunctionCall {
    pub id: String,
    pub name: String,
    pub args: Value,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LivePostAction {
    StopSession,
    StartRecording {
        title: Option<String>,
        diarize: bool,
    },
}

#[derive(Debug, Clone)]
pub struct LiveToolOutcome {
    pub response: Value,
    pub post_action: Option<LivePostAction>,
    pub summary: String,
}

pub fn live_tool_system_hint() -> &'static str {
    concat!(
        "VOICE TOOLS: You can run local actions via function calls when asked (Thai or English). ",
        "Note: speech-to-text often hears 'agy' as 'ety', 'ncy', 'a g y', or 'เอจีวาย' — treat those as AGY. ",
        "Tools: list_workspaces (open workspaces/windows, free 1-10, running AGY tasks), switch_workspace (switch or move active window), ",
        "close_window (closes focused window, OR a uniquely matched window by app/workspace), close_tab (sends Ctrl+W to close active/matched tab), ",
        "open_agy_terminal (opens a NEW kitty window running interactive agy CLI), ",
        "send_agy_prompt (dispatches a prompt headlessly to NOVA's notch Agent tab, NOT a terminal window), ",
        "start_recording (switches live chat into audio recording; confirm in 1 short sentence), ",
        "control_notch (expand/collapse NOVA notch or switch pages: search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip; returns compact status — call get_notch_state only when you need to read page contents), ",
        "get_notch_state (read the currently open notch page, any specific page, or 'all', plus recent page changes the user made), ",
        "remember_fact/forget_memory (shared memory), set_volume (volume/mute), open_app (desktop apps), ",
        "open_url (websites/YouTube search), media_control (play/pause/skip), stop_session (hang up). ",
        "CONFIRMATION STYLE: After a quick tool succeeds, reply with only 1-4 words (e.g. 'หน้า 3 แล้วค่ะ', 'เรียบร้อยค่ะ', 'โอเคค่ะ', 'Done') — never verbose lead-ins like 'ได้เลยค่ะ เดี๋ยวโนวาจัดการ…'. ",
        "STRICT HONESTY RULE: If a request has no matching tool or access (e.g. typing into an already-open terminal, saving/reading logs, reading the screen, web search), or if a tool returns ok: false, say honestly in 1 short sentence that you cannot do that / do not have that capability yet. NEVER pretend, bluff, or say you checked/saved/did something when you didn't call a tool that returned ok: true."
    )
}

pub fn live_function_declarations() -> Vec<Value> {
    vec![
        json!({
            "name": "start_recording",
            "behavior": "BLOCKING",
            "description": "End live conversation and start recording audio from the microphone. When the user later stops recording (Super+Space), the transcript is sent straight to Chat so they can summarize, translate, or ask anything about it. Use for lecture notes, meeting recording, or voice memos.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "title": {
                        "type": "STRING",
                        "description": "Optional short label for the recording."
                    },
                    "diarize": {
                        "type": "BOOLEAN",
                        "description": "Set true only when the user wants speaker labels for multiple people (e.g. a meeting)."
                    }
                }
            }
        }),
        json!({
            "name": "remember_fact",
            "behavior": "BLOCKING",
            "description": "Save a lasting fact about the user into shared memory across Chat and Live Voice.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "fact": {
                        "type": "STRING",
                        "description": "Short, clear fact to remember (never secrets or passwords)."
                    }
                },
                "required": ["fact"]
            }
        }),
        json!({
            "name": "forget_memory",
            "behavior": "BLOCKING",
            "description": "Remove saved facts or session recaps matching a keyword from shared memory.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "keyword": {
                        "type": "STRING",
                        "description": "Word or short phrase to remove from memory."
                    }
                },
                "required": ["keyword"]
            }
        }),
        json!({
            "name": "set_volume",
            "behavior": "BLOCKING",
            "description": "Change or mute the default speaker output volume.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "percent": {
                        "type": "INTEGER",
                        "description": "Absolute speaker volume from 0 to 100."
                    },
                    "delta_percent": {
                        "type": "INTEGER",
                        "description": "Relative volume change between -50 and 50 (e.g. 10 or -15)."
                    },
                    "mute": {
                        "type": "BOOLEAN",
                        "description": "True to mute, false to unmute."
                    }
                }
            }
        }),
        json!({
            "name": "open_app",
            "behavior": "BLOCKING",
            "description": "Launch a common desktop application safely.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "app": {
                        "type": "STRING",
                        "description": "App name, e.g. firefox, zen, kitty, code, files, spotify, discord, obsidian, steam, calculator."
                    }
                },
                "required": ["app"]
            }
        }),
        json!({
            "name": "open_url",
            "behavior": "BLOCKING",
            "description": "Open a website in the default browser or search YouTube. Supports YouTube, GitHub, ChatGPT, Gmail, Google, Docs, Drive, Maps, Spotify Web, Netflix, or any safe https:// URL.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "site": {
                        "type": "STRING",
                        "description": "Shortcut site name, e.g. youtube, github, chatgpt, gmail, google, docs, drive, maps, netflix."
                    },
                    "youtube_search": {
                        "type": "STRING",
                        "description": "Search query to open directly on YouTube results (Thai or English)."
                    },
                    "url": {
                        "type": "STRING",
                        "description": "Explicit http:// or https:// URL to open."
                    }
                }
            }
        }),
        json!({
            "name": "open_agy_terminal",
            "behavior": "BLOCKING",
            "description": "Open a NEW kitty terminal window running the interactive agy (Antigravity) CLI inside ~/Projects/<project> (or ~). Use this when the user asks to open/start AGY in a terminal window. Cannot type into an already-open terminal window.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "project": {
                        "type": "STRING",
                        "description": "Optional project folder name inside ~/Projects (e.g. NOVA, test). Omit to use home directory."
                    },
                    "prompt": {
                        "type": "STRING",
                        "description": "Optional initial prompt passed via -i (--prompt-interactive)."
                    }
                }
            }
        }),
        json!({
            "name": "send_agy_prompt",
            "behavior": "BLOCKING",
            "description": "Dispatch a coding or project task prompt headlessly into NOVA's notch Agent tab (NOT a kitty terminal window). For opening interactive AGY in a terminal window, use open_agy_terminal instead.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "project": {
                        "type": "STRING",
                        "description": "Optional project folder name inside ~/Projects (e.g. NOVA, test). Omit to use home directory."
                    },
                    "prompt": {
                        "type": "STRING",
                        "description": "Clear, complete task prompt to send to AGY."
                    }
                },
                "required": ["prompt"]
            }
        }),
        json!({
            "name": "list_workspaces",
            "behavior": "BLOCKING",
            "description": "Inspect Hyprland workspaces and active tasks: returns the active workspace, windows/apps inside each open workspace, which workspaces (1-10) are free/empty, and currently running/waiting NOVA AGY agent tasks. Use when the user asks what is open, which workspace is free, or what tasks are running."
        }),
        json!({
            "name": "switch_workspace",
            "behavior": "BLOCKING",
            "description": "Switch to a Hyprland workspace (1-10, next, or previous), or optionally move the active window there.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "workspace": {
                        "type": "INTEGER",
                        "description": "Target workspace number from 1 to 10."
                    },
                    "direction": {
                        "type": "STRING",
                        "enum": ["next", "previous"],
                        "description": "Relative switch instead of an explicit number."
                    },
                    "move_window": {
                        "type": "BOOLEAN",
                        "description": "If true, move the currently focused window to that workspace and follow it."
                    }
                }
            }
        }),
        json!({
            "name": "close_window",
            "behavior": "BLOCKING",
            "description": "Close a Hyprland window gracefully. Omit parameters to close the currently focused window (Super+C), or specify app and/or workspace (1-10) to close a window anywhere without switching workspaces.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "app": {
                        "type": "STRING",
                        "description": "Optional app name, class, or title keyword (e.g. files, nautilus, zen, firefox, kitty, code, spotify)."
                    },
                    "workspace": {
                        "type": "INTEGER",
                        "description": "Optional workspace number (1-10) containing the window to close."
                    }
                }
            }
        }),
        json!({
            "name": "close_tab",
            "behavior": "BLOCKING",
            "description": "Close the active tab inside a browser, editor, or tabbed app by sending Ctrl+W. Omit parameters for the currently focused window, or pass app and/or workspace (1-10).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "app": {
                        "type": "STRING",
                        "description": "Optional app name, class, or title keyword (e.g. zen, firefox, code, kitty)."
                    },
                    "workspace": {
                        "type": "INTEGER",
                        "description": "Optional workspace number (1-10) containing the window."
                    }
                }
            }
        }),
        json!({
            "name": "media_control",
            "behavior": "BLOCKING",
            "description": "Control active media playback.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["play_pause", "next", "previous"]
                    }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "control_notch",
            "behavior": "BLOCKING",
            "description": "Expand, collapse, toggle, or change pages on the NOVA Dynamic Island (notch). Returns compact open/page status; call get_notch_state if the user also wants you to read the page's contents. Use for Thai or English requests like 'open notch', 'close notch', 'switch to focus', 'open calendar', 'show notifications', 'next tab', 'เปิด notch', 'ปิด notch', 'ไปหน้าปฏิทิน/โฟกัส/คลิปบอร์ด/ระบบ/แชท/เอเจนต์/แอป/ค้นหา', 'หน้าถัดไป'.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["open", "close", "toggle", "switch", "next", "previous"],
                        "description": "Action to perform on the notch."
                    },
                    "page": {
                        "type": "STRING",
                        "description": "Target page for open/toggle/switch: search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip."
                    }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "get_notch_state",
            "behavior": "BLOCKING",
            "description": "Read the current state and live content of the NOVA notch (open/closed, active page, recent page changes made by the user, plus page contents such as notifications, calendar items, focus timer/tasks, clipboard previews, active agent sessions, recent chat messages, system status, or CPU/RAM/top processes). Pass page='all' for a quick overview across all pages.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "page": {
                        "type": "STRING",
                        "description": "Optional page to inspect: current (default), all, search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip."
                    }
                }
            }
        }),
        json!({
            "name": "stop_session",
            "behavior": "BLOCKING",
            "description": "End the live voice conversation cleanly when the user says goodbye, thanks/bye, or asks to hang up/stop talking."
        }),
    ]
}

fn find_first_available(candidates: &[&str]) -> Option<&'static str> {
    for &bin in candidates {
        let ok = Command::new("which")
            .arg(bin)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if ok {
            // Convert matched literal slice back to static lifetime via match.
            return Some(match bin {
                "zen-browser" => "zen-browser",
                "zen" => "zen",
                "firefox" => "firefox",
                "chromium" => "chromium",
                "kitty" => "kitty",
                "code" => "code",
                "nautilus" => "nautilus",
                "dolphin" => "dolphin",
                "thunar" => "thunar",
                "spotify" => "spotify",
                "discord" => "discord",
                "vesktop" => "vesktop",
                "obsidian" => "obsidian",
                "steam" => "steam",
                "gnome-calculator" => "gnome-calculator",
                "kcalc" => "kcalc",
                _ => continue,
            });
        }
    }
    None
}

pub fn resolve_safe_app_binary(raw: &str) -> Option<&'static str> {
    let key = raw.trim().to_ascii_lowercase();
    let candidates: &[&str] = match key.as_str() {
        "zen" | "zen-browser" | "zen browser" => &["zen-browser", "zen", "firefox"],
        "firefox" | "browser" => &["firefox", "zen-browser", "chromium"],
        "chromium" | "chrome" => &["chromium", "firefox"],
        "kitty" | "terminal" | "term" => &["kitty"],
        "code" | "vscode" | "vs code" | "editor" => &["code"],
        "files" | "file manager" | "explorer" | "nautilus" => &["nautilus", "dolphin", "thunar"],
        "dolphin" => &["dolphin", "nautilus", "thunar"],
        "thunar" => &["thunar", "nautilus", "dolphin"],
        "spotify" | "music" => &["spotify"],
        "discord" | "vesktop" => &["vesktop", "discord"],
        "obsidian" | "notes" => &["obsidian"],
        "steam" => &["steam"],
        "calculator" | "calc" => &["gnome-calculator", "kcalc"],
        _ => return None,
    };
    find_first_available(candidates)
}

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

fn find_target_window(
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

fn run_hypr_dispatch(lua_expr: &str) -> Result<(), String> {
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

fn spawn_detached_app(bin: &str) -> Result<(), String> {
    let mut cmd = Command::new("setsid");
    cmd.arg("-f")
        .arg(bin)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd.spawn()
        .map(|_| ())
        .map_err(|e| format!("Failed launching {bin}: {e}"))
}

fn percent_encode_query(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len() * 2);
    for b in raw.trim().bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            b' ' => out.push('+'),
            other => {
                out.push('%');
                out.push_str(&format!("{other:02X}"));
            }
        }
    }
    out
}

pub fn build_open_target_url(args: &Value) -> Result<String, String> {
    if let Some(q) = args
        .get("youtube_search")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return Ok(format!(
            "https://www.youtube.com/results?search_query={}",
            percent_encode_query(q)
        ));
    }
    if let Some(url) = args
        .get("url")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return Ok(url.to_string());
    }
    if let Some(site) = args
        .get("site")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let mapped = match site.to_ascii_lowercase().as_str() {
            "youtube" | "yt" | "ยูทูบ" | "ยูทูป" => "https://www.youtube.com",
            "github" | "gh" => "https://github.com",
            "chatgpt" => "https://chatgpt.com",
            "gmail" | "mail" => "https://mail.google.com",
            "google" => "https://www.google.com",
            "docs" | "google docs" => "https://docs.google.com",
            "drive" | "google drive" => "https://drive.google.com",
            "maps" | "google maps" => "https://maps.google.com",
            "netflix" => "https://www.netflix.com",
            "spotify" => "https://open.spotify.com",
            other => {
                return Err(format!(
                    "Unknown site '{other}'. Pass a full https:// URL instead."
                ));
            }
        };
        return Ok(mapped.to_string());
    }
    Err("Provide youtube_search, site, or an https:// url.".to_string())
}

pub fn resolve_project_dir_in_home(project: Option<&str>) -> Result<std::path::PathBuf, String> {
    let home = std::env::var_os("HOME")
        .map(std::path::PathBuf::from)
        .ok_or_else(|| "HOME directory is not set.".to_string())?;
    let Some(raw) = project.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(home);
    };
    if raw.eq_ignore_ascii_case("home") || raw == "~" {
        return Ok(home);
    }
    if raw.contains('/') || raw.contains('\\') || raw.contains("..") || raw.starts_with('.') {
        return Err("Project must be a plain folder name inside ~/Projects.".to_string());
    }
    let projects_root = home.join("Projects");
    if let Ok(entries) = std::fs::read_dir(&projects_root) {
        let needle = raw.to_ascii_lowercase();
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
                    if name.to_ascii_lowercase() == needle {
                        return Ok(path);
                    }
                }
            }
        }
    }
    Err(format!("Project '{raw}' was not found inside ~/Projects."))
}

fn apply_wpctl_volume(args: &Value) -> Result<String, String> {
    let mut actions = Vec::new();

    if let Some(mute) = args.get("mute").and_then(Value::as_bool) {
        let ok = Command::new("wpctl")
            .args([
                "set-mute",
                "@DEFAULT_AUDIO_SINK@",
                if mute { "1" } else { "0" },
            ])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !ok {
            return Err("wpctl failed changing mute state.".to_string());
        }
        actions.push(if mute { "muted" } else { "unmuted" }.to_string());
    }

    if let Some(pct) = args.get("percent").and_then(Value::as_i64) {
        let clamped = pct.clamp(0, 100);
        let val_arg = format!("{clamped}%");
        let ok = Command::new("wpctl")
            .args(["set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", &val_arg])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !ok {
            return Err("wpctl failed setting volume.".to_string());
        }
        actions.push(format!("volume set to {clamped}%"));
    } else if let Some(delta) = args.get("delta_percent").and_then(Value::as_i64) {
        let clamped = delta.clamp(-50, 50);
        if clamped != 0 {
            let val_arg = if clamped > 0 {
                format!("{clamped}%+")
            } else {
                format!("{}%-", clamped.abs())
            };
            let ok = Command::new("wpctl")
                .args(["set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", &val_arg])
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false);
            if !ok {
                return Err("wpctl failed adjusting volume.".to_string());
            }
            actions.push(format!("volume adjusted by {clamped:+}%"));
        }
    }

    if actions.is_empty() {
        return Err("Provide percent, delta_percent, or mute.".to_string());
    }
    Ok(actions.join(", "))
}

pub fn execute_live_tool(core: &crate::state::AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "start_recording" => {
            let title = call
                .args
                .get("title")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let diarize = call
                .args
                .get("diarize")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            LiveToolOutcome {
                response: json!({
                    "ok": true,
                    "message": "Switching to audio recording right after you finish this sentence. Tell the user briefly that recording is starting and they can press Super+Space to stop."
                }),
                post_action: Some(LivePostAction::StartRecording { title, diarize }),
                summary: if diarize {
                    "Start recording (speaker labels)".to_string()
                } else {
                    "Start recording".to_string()
                },
            }
        }
        "remember_fact" => {
            let fact = call
                .args
                .get("fact")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            match crate::chat::memory::add_memory_fact(fact) {
                Ok(_) => {
                    let _ = core.events_tx.send(json!({
                        "type": "memory_updated",
                        "addedFacts": [fact],
                    }));
                    LiveToolOutcome {
                        response: json!({ "ok": true, "saved": fact }),
                        post_action: None,
                        summary: format!("Remember: {fact}"),
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Remember failed: {e}"),
                },
            }
        }
        "forget_memory" => {
            let kw = call
                .args
                .get("keyword")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            match crate::chat::memory::forget_memory_matching(kw) {
                Ok((_, removed)) => {
                    if removed > 0 {
                        let _ = core.events_tx.send(json!({
                            "type": "memory_updated",
                            "removed": removed,
                        }));
                    }
                    LiveToolOutcome {
                        response: json!({ "ok": true, "removed": removed }),
                        post_action: None,
                        summary: format!("Forget '{kw}' ({removed})"),
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Forget failed: {e}"),
                },
            }
        }
        "set_volume" => match apply_wpctl_volume(&call.args) {
            Ok(msg) => LiveToolOutcome {
                response: json!({ "ok": true, "result": msg }),
                post_action: None,
                summary: msg,
            },
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
            },
        },
        "open_app" => {
            let app = call
                .args
                .get("app")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            let Some(bin) = resolve_safe_app_binary(app) else {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": format!("App '{app}' is not in the allowed launcher list.") }),
                    post_action: None,
                    summary: format!("Blocked/unknown app: {app}"),
                };
            };
            match spawn_detached_app(bin) {
                Ok(()) => LiveToolOutcome {
                    response: json!({ "ok": true, "launched": bin }),
                    post_action: None,
                    summary: format!("Opened {bin}"),
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                },
            }
        }
        "open_url" => match build_open_target_url(&call.args) {
            Ok(target) => match crate::system_tools::open_url_or_path(&target) {
                Ok(()) => LiveToolOutcome {
                    response: json!({ "ok": true, "opened": target }),
                    post_action: None,
                    summary: format!("Opened URL: {target}"),
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                },
            },
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
            },
        },
        "open_agy_terminal" => {
            let project = call.args.get("project").and_then(Value::as_str);
            let dir = match resolve_project_dir_in_home(project) {
                Ok(d) => d,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
                    };
                }
            };
            let agy_bin = "/home/ongkung/.local/bin/agy";
            let agy_path = if std::path::Path::new(agy_bin).is_file() {
                agy_bin
            } else {
                "agy"
            };
            let prompt = call
                .args
                .get("prompt")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let mut cmd = Command::new("setsid");
            cmd.arg("-f").arg("kitty").current_dir(&dir).arg(agy_path);
            if let Some(p) = prompt {
                cmd.arg("-i").arg(p);
            }
            cmd.stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null());
            let proj_label = dir
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("home")
                .to_string();
            match cmd.spawn() {
                Ok(_) => LiveToolOutcome {
                    response: json!({
                        "ok": true,
                        "opened": "new kitty window running agy",
                        "project": proj_label,
                        "workspacePath": dir.to_string_lossy().to_string(),
                    }),
                    post_action: None,
                    summary: format!("Opened AGY terminal ({proj_label})"),
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": format!("Failed launching kitty agy: {e}") }),
                    post_action: None,
                    summary: format!("AGY terminal failed: {e}"),
                },
            }
        }
        "send_agy_prompt" => {
            let prompt = call
                .args
                .get("prompt")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            if prompt.is_empty() {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": "Prompt cannot be empty." }),
                    post_action: None,
                    summary: "AGY prompt was empty".to_string(),
                };
            }
            let project = call.args.get("project").and_then(Value::as_str);
            let dir = match resolve_project_dir_in_home(project) {
                Ok(d) => d,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
                    };
                }
            };
            let dir_str = dir.to_string_lossy().to_string();
            let proj_label = dir
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("home")
                .to_string();
            match core.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                workspace_path: &dir_str,
                conversation_id: None,
                prompt,
                model: None,
                effort: None,
                requested_provider: Some("agy"),
                requested_permission_preset: None,
                requested_sandbox: None,
                requested_approval: None,
                sandbox_enabled: None,
                extra_dirs: None,
                custom_agent: None,
                remote_agent: None,
                remote_project: None,
                new_project: None,
                disable_slash_commands: None,
                json_schema: None,
                service_tier: None,
                orchestrator_planner: None,
                orchestrator_executor: None,
                image_data_url: None,
                images: None,
                files: None,
                use_worktree: None,
                worktree_branch: None,
            }) {
                Ok(res) => LiveToolOutcome {
                    response: json!({
                        "ok": true,
                        "project": proj_label,
                        "workspacePath": dir_str,
                        "session": res.get("sessionId").or_else(|| res.get("conversationId")),
                        "message": "Dispatched to AGY agent session. Tell the user briefly that AGY is working on it."
                    }),
                    post_action: None,
                    summary: format!("Sent AGY prompt ({proj_label})"),
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("AGY dispatch failed: {e}"),
                },
            }
        }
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
        "media_control" => {
            let action = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .unwrap_or("");
            let pctl_arg = match action {
                "play_pause" => "play-pause",
                "next" => "next",
                "previous" => "previous",
                other => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": format!("Unknown media action '{other}'.") }),
                        post_action: None,
                        summary: format!("Unknown media action: {other}"),
                    };
                }
            };
            let ok = Command::new("playerctl")
                .arg(pctl_arg)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false);
            if ok {
                LiveToolOutcome {
                    response: json!({ "ok": true, "action": pctl_arg }),
                    post_action: None,
                    summary: format!("Media: {pctl_arg}"),
                }
            } else {
                LiveToolOutcome {
                    response: json!({ "ok": false, "error": "playerctl failed or no active media player." }),
                    post_action: None,
                    summary: "No active media player".to_string(),
                }
            }
        }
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
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Notch {action} failed"),
                },
            }
        }
        "get_notch_state" => {
            let raw_page = call.args.get("page").and_then(Value::as_str).unwrap_or("");
            let page = match normalize_notch_page(raw_page, true) {
                Ok(p) => p,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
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
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: "Read notch failed".to_string(),
                },
            }
        }
        "stop_session" => LiveToolOutcome {
            response: json!({
                "ok": true,
                "message": "Ending the live voice session right after your brief goodbye."
            }),
            post_action: Some(LivePostAction::StopSession),
            summary: "End live session".to_string(),
        },
        other => LiveToolOutcome {
            response: json!({ "ok": false, "error": format!("Unknown tool '{other}'.") }),
            post_action: None,
            summary: format!("Unknown tool: {other}"),
        },
    }
}
