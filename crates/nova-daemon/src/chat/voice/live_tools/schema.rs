use serde_json::{json, Value};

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
pub struct ToolInlineImage {
    pub mime_type: String,
    pub base64_data: String,
    pub label: String,
}

#[derive(Debug, Clone)]
pub struct LiveToolOutcome {
    pub response: Value,
    pub post_action: Option<LivePostAction>,
    pub summary: String,
    pub inline_image: Option<ToolInlineImage>,
}

pub fn live_tool_system_hint() -> &'static str {
    concat!(
        "VOICE TOOLS: You can run local actions via function calls when asked (Thai or English). ",
        "Note: speech-to-text often hears 'agy' as 'ety', 'ncy', 'a g y', or 'เอจีวาย' — treat those as AGY. ",
        "Tools: list_workspaces (open workspaces/windows, free 1-10, running AGY tasks), switch_workspace (switch or move active window), ",
        "hypr_window (list/active/focus/move_workspace/swap/float/fullscreen/center/pin/toggle_split windows), ",
        "hypr_monitor (list monitors, preset laptop/extend/mirror/external, focus monitor, move_workspace to monitor, swap_monitors), ",
        "see_screen (capture current screen/active_window/window/all ONLY when the user asks you to look at, read, or check what is on their screen — never unprompted), ",
        "zen_browser (list_tabs from Zen recovery.jsonlz4, search_history, search_bookmarks, open URL/search/PDF, tab_control focus/new_tab/reopen_tab/next_tab/prev_tab/reload/close_tab/switch_tab 1-9), ",
        "desktop_files (find via fd, grep via rg, read_text including PDFs via pdftotext, open with default/rnote/nautilus/zen — contained inside ~ and blocks secrets), ",
        "voice_notes (list/search/read/create markdown notes in ~/.local/share/nova/voice_notes), ",
        "dev_apps (open_in_ide in Antigravity IDE or Kitty, media_info with track/timestamp, media_seek, media_action via playerctl), ",
        "computer_use (guarded GUI input: status/pause/resume kill switch, move_cursor, click/double_click/right_click/middle_click, scroll, hotkey, type_text — sensitive actions show a passive Notch approval card Super+Return/Super+BackSpace; call see_screen first when coordinates are needed), ",
        "close_window (closes focused window, OR a uniquely matched window by app/workspace), close_tab (sends Ctrl+W to close active/matched tab), ",
        "open_agy_terminal (opens a NEW kitty window running interactive agy CLI), ",
        "send_agy_prompt (dispatches a prompt headlessly to NOVA's notch Agent tab, NOT a terminal window), ",
        "start_recording (switches live chat into audio recording; confirm in 1 short sentence), ",
        "control_notch (expand/collapse NOVA notch or switch pages: search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip; returns compact status — call get_notch_state only when you need to read page contents), ",
        "get_notch_state (read the currently open notch page, any specific page, or 'all', plus recent page changes the user made), ",
        "notch_system (brightness, volume/mute/mic/sink, wifi, bluetooth, night_light, stay_awake, power_saver, charge_limit, auto_rotate, dnd, clear_notifs, display_mode, topbar, keyboard_layout, open_panel wifi/bluetooth/sound/display/notifs/close), ",
        "notch_focus (start/pause/toggle/reset/set_mode/status Pomodoro timer), ",
        "notch_calendar (list/add/toggle_done/delete events & special BD/Anni dates, PLUS set_view today/month/repeat, navigate today/prev_day/next_day/prev_week/next_week/prev_month/next_month or YYYY-MM-DD, scroll up/down/hour/top/bottom/now on the timeline), ",
        "notch_monitor (summary, focus_metric cpu/memory/disk/network/gpu/overview, set_range 3m-24h, filter, pause/resume, nvme_smart, signal_process — ask before killing a process), ",
        "notch_utility (clip_list/copy/pin/delete/clear, calc, search_query/run, approve/deny/skip_question, new_chat/new_agent/switch_chat — ALWAYS ask user before clip_clear), ",
        "nova_knowledge (look up NOVA's own wiki, architecture, notch features, shortcuts, or recent git changes), ",
        "remember_fact/forget_memory (shared memory), set_volume (volume/mute), open_app (desktop apps), ",
        "open_url (websites/YouTube search), media_control (play/pause/skip), stop_session (hang up). ",
        "CONFIRMATION STYLE: After a quick tool succeeds, reply with only 1-4 words (e.g. 'หน้า 3 แล้วค่ะ', 'เรียบร้อยค่ะ', 'โอเคค่ะ', 'Done') — never verbose lead-ins like 'ได้เลยค่ะ เดี๋ยวโนวาจัดการ…'. ",
        "STRICT HONESTY RULE: If a request has no matching tool or access (e.g. typing into an already-open terminal, saving/reading logs, web search), or if a tool returns ok: false, say honestly in 1 short sentence that you cannot do that / do not have that capability yet. NEVER pretend, bluff, or say you checked/saved/did something when you didn't call a tool that returned ok: true."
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
            "name": "notch_system",
            "behavior": "BLOCKING",
            "description": "Control NOVA System tab quick settings: brightness, volume, mute, mic_mute, audio_sink, wifi, bluetooth, night_light, stay_awake, power_saver, charge_limit, auto_rotate, dnd, clear_notifs, display_mode, topbar, keyboard_layout.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["brightness", "volume", "mute", "mic_mute", "audio_sink", "wifi", "bluetooth", "night_light", "stay_awake", "power_saver", "charge_limit", "auto_rotate", "dnd", "clear_notifs", "display_mode", "topbar", "keyboard_layout", "open_panel"]
                    },
                    "value": { "type": "NUMBER", "description": "Target percent for brightness (5-100) or volume (0-150)." },
                    "delta": { "type": "NUMBER", "description": "Relative step for brightness or volume." },
                    "deltaK": { "type": "NUMBER", "description": "Kelvin adjustment for night_light." },
                    "enabled": { "type": "BOOLEAN", "description": "Explicit on/off state for toggles; omit to toggle." },
                    "mode": { "type": "STRING", "enum": ["extend", "mirror", "external", "laptop"] },
                    "name": { "type": "STRING", "description": "Audio sink name substring for audio_sink (omit to list)." },
                    "panel": { "type": "STRING", "enum": ["wifi", "bluetooth", "sound", "display", "notifs", "close"], "description": "Overlay panel to open/close in System tab for action='open_panel'." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_focus",
            "behavior": "BLOCKING",
            "description": "Control NOVA Focus Pomodoro timer (start, pause, toggle, reset, set_mode, status).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["start", "pause", "toggle", "reset", "set_mode", "status"] },
                    "mode": { "type": "STRING", "enum": ["focus", "short", "long"] },
                    "open": { "type": "BOOLEAN", "description": "Set true to also open the Focus tab." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_calendar",
            "behavior": "BLOCKING",
            "description": "Control NOVA Calendar UI & items: list/add/toggle_done/delete events & yearly special dates (BD/Anni), switch view (set_view: today/month/repeat), navigate days/weeks/months or jump to a date, and scroll the 24h timeline (up/down, specific hour 0-23, or top/bottom/now).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["list", "add", "toggle_done", "delete", "set_view", "navigate", "scroll"] },
                    "id": { "type": "STRING" },
                    "title": { "type": "STRING" },
                    "date": { "type": "STRING", "description": "YYYY-MM-DD (defaults to today for add; target date for navigate)." },
                    "start": { "type": "STRING", "description": "Optional HH:MM." },
                    "end": { "type": "STRING", "description": "Optional HH:MM." },
                    "tag": { "type": "STRING" },
                    "note": { "type": "STRING", "description": "Optional note or birth/start year for special dates." },
                    "special": { "type": "BOOLEAN", "description": "True for yearly birthday/anniversary." },
                    "icon": { "type": "STRING", "enum": ["bd", "anni"], "description": "Optional custom Catppuccin icon token for special dates (omit for none)." },
                    "limit": { "type": "INTEGER" },
                    "view": { "type": "STRING", "enum": ["today", "month", "repeat"], "description": "Calendar view for set_view." },
                    "step": { "type": "STRING", "enum": ["today", "prev_day", "next_day", "prev_week", "next_week", "prev_month", "next_month"], "description": "Navigation step for action='navigate'." },
                    "direction": { "type": "STRING", "enum": ["up", "down"], "description": "Scroll direction for action='scroll'." },
                    "hours": { "type": "INTEGER", "description": "Hours to scroll up/down (1-12, default 4)." },
                    "hour": { "type": "INTEGER", "description": "Jump timeline to hour 0-23 for action='scroll'." },
                    "to": { "type": "STRING", "enum": ["now", "top", "bottom"], "description": "Jump timeline to now/top/bottom for action='scroll'." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_monitor",
            "behavior": "BLOCKING",
            "description": "Inspect and control NOVA Monitor (CPU/RAM/GPU/Disk/Network stats, focus chart, 3m-24h history range, filter processes, pause/resume, NVMe SMART health, or send TERM/STOP/CONT to a non-protected user process).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["summary", "focus_metric", "set_range", "filter", "pause", "resume", "nvme_smart", "signal_process"] },
                    "metric": { "type": "STRING", "enum": ["cpu", "memory", "disk", "network", "gpu", "overview"] },
                    "range": { "type": "STRING", "enum": ["3m", "15m", "1h", "24h"] },
                    "query": { "type": "STRING", "description": "Process name/PID filter." },
                    "pid": { "type": "INTEGER" },
                    "name": { "type": "STRING" },
                    "signal": { "type": "STRING", "enum": ["term", "stop", "cont"] }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_utility",
            "behavior": "BLOCKING",
            "description": "Control NOVA Clipboard (list/search/copy/pin/delete/clear), Search (calc/query/run), and Agent/Chat quick actions (approve/deny/skip_question/new_chat/new_agent/switch_chat). ALWAYS ask permission before clip_clear and pass confirm=true only after approval.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["clip_list", "clip_search", "clip_copy", "clip_pin", "clip_delete", "clip_clear", "calc", "search_query", "search_run", "approve", "deny", "skip_question", "new_chat", "new_agent", "switch_chat"]
                    },
                    "query": { "type": "STRING" },
                    "filter": { "type": "STRING", "enum": ["all", "pinned", "images", "text"] },
                    "index": { "type": "INTEGER", "description": "0-based clipboard item index." },
                    "id": { "type": "STRING" },
                    "title": { "type": "STRING" },
                    "expression": { "type": "STRING", "description": "Math expression for calc." },
                    "limit": { "type": "INTEGER" },
                    "open": { "type": "BOOLEAN" },
                    "confirm": { "type": "BOOLEAN", "description": "Required true for clip_clear after user confirms." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "nova_knowledge",
            "behavior": "BLOCKING",
            "description": "Look up NOVA's own self-knowledge wiki (overview, architecture, notch-features, workflows-and-shortcuts) or live recent git commits/changes. Call when the user asks about how NOVA works, what features the notch has, shortcuts/commands, project structure, or what changed recently.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "topic": {
                        "type": "STRING",
                        "description": "Optional wiki topic: list, overview, architecture, notch-features, workflows-and-shortcuts, or recent."
                    },
                    "query": {
                        "type": "STRING",
                        "description": "Optional search keywords across all wiki sections and recent commits (e.g. 'monitor history', 'calendar icons', 'auth token')."
                    }
                }
            }
        }),
        json!({
            "name": "hypr_window",
            "behavior": "BLOCKING",
            "description": "Inspect or manipulate Hyprland windows: list windows, get active window, focus by direction/app/address, move window to workspace (optionally silent), swap with neighbor, toggle/set float, fullscreen, center, pin, or toggle split layout.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["list", "active", "focus", "move_workspace", "swap", "float", "fullscreen", "center", "pin", "toggle_split"]
                    },
                    "app": { "type": "STRING", "description": "Optional app class/title substring (supports aliases like browser, terminal, files, editor)." },
                    "address": { "type": "STRING", "description": "Optional exact Hyprland window address (0x...)." },
                    "workspace": { "type": "INTEGER", "description": "Workspace number 1-10 (target for move_workspace, filter for list/focus/float/etc.)." },
                    "direction": { "type": "STRING", "enum": ["left", "right", "up", "down"], "description": "Direction for focus or swap." },
                    "mode": { "type": "STRING", "enum": ["toggle", "on", "off"], "description": "Float mode (default toggle)." },
                    "silent": { "type": "BOOLEAN", "description": "When true on move_workspace, move window without switching focus." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "hypr_monitor",
            "behavior": "BLOCKING",
            "description": "Inspect or manage Hyprland monitors and projector presets: list monitors and current mode, switch display preset (laptop, extend, mirror, external), focus a monitor by name/direction, move a workspace to a monitor, or swap workspaces between monitors.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["list", "preset", "focus", "move_workspace", "swap_monitors"]
                    },
                    "mode": { "type": "STRING", "enum": ["laptop", "extend", "mirror", "external"], "description": "Display preset mode for action='preset'." },
                    "monitor": { "type": "STRING", "description": "Monitor output name (e.g. eDP-1, HDMI-A-1) for focus or move_workspace." },
                    "direction": { "type": "STRING", "enum": ["left", "right", "up", "down"], "description": "Direction for focus or move_workspace." },
                    "workspace": { "type": "INTEGER", "description": "Optional workspace 1-10 to move to target monitor (defaults to active workspace)." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "see_screen",
            "behavior": "BLOCKING",
            "description": "Capture an on-demand screenshot in memory so you can visually inspect what is on screen (errors, slides, PDFs, UI layout). Call ONLY when the user asks you to look at, read, or check their screen or window.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "target": {
                        "type": "STRING",
                        "enum": ["screen", "active_window", "window", "all"],
                        "description": "What to capture: focused monitor (screen, default), focused window (active_window), a specific visible window (window), or all monitors (all)."
                    },
                    "app": { "type": "STRING", "description": "App class/title substring when target='window'." },
                    "workspace": { "type": "INTEGER", "description": "Optional workspace 1-10 filter when target='window'." },
                    "monitor": { "type": "STRING", "description": "Optional monitor output name when target='screen'." },
                    "detail": {
                        "type": "STRING",
                        "enum": ["normal", "high"],
                        "description": "Capture detail level (normal default; high for small text)."
                    }
                }
            }
        }),
        json!({
            "name": "zen_browser",
            "behavior": "BLOCKING",
            "description": "Integrate directly with Zen Browser: list open tabs from recovery.jsonlz4, search browsing history or bookmarks (read-only), open a URL/search/local PDF, or control tabs (focus, new_tab, reopen_tab, next_tab, prev_tab, reload, close_tab).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["list_tabs", "search_history", "search_bookmarks", "open", "tab_control"]
                    },
                    "query": { "type": "STRING", "description": "Optional filter/search text for list_tabs, search_history, search_bookmarks, or web search query for open." },
                    "url": { "type": "STRING", "description": "HTTP/HTTPS URL for action='open'." },
                    "path": { "type": "STRING", "description": "Safe local PDF/HTML/image path inside ~ for action='open'." },
                    "command": {
                        "type": "STRING",
                        "enum": ["focus", "new_tab", "reopen_tab", "next_tab", "prev_tab", "reload", "close_tab", "switch_tab"],
                        "description": "Shortcut command for action='tab_control'."
                    },
                    "tab_index": { "type": "INTEGER", "description": "1-based tab number (1-9) when command='switch_tab'." },
                    "focus": { "type": "BOOLEAN", "description": "When true, focus Zen window before sending the tab shortcut." },
                    "limit": { "type": "INTEGER", "description": "Optional max results." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "desktop_files",
            "behavior": "BLOCKING",
            "description": "Fast on-demand file & lecture lookup inside ~ (blocks secrets/tokens): find files with fd, search text with rg, read text or extract PDF lecture slides with pdftotext, or open files/folders with default app, Rnote, Nautilus, or Zen Browser.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["find", "grep", "read_text", "open"]
                    },
                    "query": { "type": "STRING", "description": "Filename pattern (find) or literal text (grep)." },
                    "scope": { "type": "STRING", "description": "Optional scope: all (default), documents, downloads, projects, desktop, notes, or a subfolder inside ~." },
                    "extension": { "type": "STRING", "description": "Optional extension filter for find (e.g. pdf, md, rnote, docx)." },
                    "changed_within": { "type": "STRING", "description": "Optional recency filter for find (e.g. 24h, 7d, 2w)." },
                    "path": { "type": "STRING", "description": "File or folder path inside ~ for read_text or open." },
                    "app": { "type": "STRING", "enum": ["default", "rnote", "nautilus", "zen"], "description": "App to open path with (action='open')." },
                    "page_start": { "type": "INTEGER", "description": "Optional 1-based start page for PDF extraction." },
                    "page_end": { "type": "INTEGER", "description": "Optional 1-based end page for PDF extraction." },
                    "max_chars": { "type": "INTEGER", "description": "Max characters to return from read_text (default 4000)." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "voice_notes",
            "behavior": "BLOCKING",
            "description": "Manage NOVA saved lecture/meeting/voice notes in ~/.local/share/nova/voice_notes: list recent notes, search note text, read a note to summarize or quiz the user, or create a new markdown note.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["list", "search", "read", "create"]
                    },
                    "query": { "type": "STRING", "description": "Search text (search) or substring match (read)." },
                    "filename": { "type": "STRING", "description": "Exact .md filename for action='read'." },
                    "title": { "type": "STRING", "description": "Optional note title for action='create'." },
                    "content": { "type": "STRING", "description": "Markdown body for action='create'." },
                    "limit": { "type": "INTEGER", "description": "Max results for list/search." },
                    "max_chars": { "type": "INTEGER", "description": "Max characters for read (default 6000)." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "dev_apps",
            "behavior": "BLOCKING",
            "description": "Launch projects/files in Antigravity IDE or Kitty, inspect active media players (track/artist/timestamp), seek forward/back or jump to position, and send targeted playerctl actions.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["open_in_ide", "media_info", "media_seek", "media_action"]
                    },
                    "project": { "type": "STRING", "description": "Project folder name under ~/Projects for open_in_ide." },
                    "path": { "type": "STRING", "description": "Optional specific file or directory path inside ~ for open_in_ide." },
                    "target": { "type": "STRING", "enum": ["ide", "kitty"], "description": "Open in Antigravity IDE (default) or Kitty." },
                    "player": { "type": "STRING", "description": "Optional MPRIS player name (e.g. firefox, mpv)." },
                    "delta_seconds": { "type": "INTEGER", "description": "Relative seek seconds (-3600..3600, non-zero) for media_seek." },
                    "position_seconds": { "type": "INTEGER", "description": "Absolute seek position in seconds (0..86400) for media_seek." },
                    "command": { "type": "STRING", "enum": ["play_pause", "play", "pause", "next", "previous"], "description": "Playback command for media_action." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "computer_use",
            "behavior": "BLOCKING",
            "description": "Guarded Wayland GUI input (move_cursor, click, double_click, right_click, middle_click, scroll, hotkey, type_text) plus kill-switch controls (status, pause, resume). Blocks auth/password windows automatically; sensitive actions pause for user confirmation in NOVA's notch (Super+Return Approve / Super+BackSpace Deny). Call see_screen first when coordinates are needed.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["status", "pause", "resume", "move_cursor", "click", "double_click", "right_click", "middle_click", "scroll", "hotkey", "type_text"]
                    },
                    "x": { "type": "INTEGER", "description": "Cursor x coordinate for move_cursor, click, or scroll." },
                    "y": { "type": "INTEGER", "description": "Cursor y coordinate for move_cursor, click, or scroll." },
                    "dx": { "type": "INTEGER", "description": "Horizontal wheel delta (-30..30) for scroll." },
                    "dy": { "type": "INTEGER", "description": "Vertical wheel delta (-30..30) for scroll." },
                    "mods": { "type": "STRING", "description": "Optional modifiers (CTRL, SHIFT, ALT, SUPER) for hotkey." },
                    "key": { "type": "STRING", "description": "Key name (e.g. s, f, Tab, Return, Escape, Left) for hotkey." },
                    "text": { "type": "STRING", "description": "Text to type (max 500 chars) for type_text." },
                    "app": { "type": "STRING", "description": "Optional target app substring to focus before acting." },
                    "address": { "type": "STRING", "description": "Optional exact Hyprland window address (0x...)." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "stop_session",
            "behavior": "BLOCKING",
            "description": "End the live voice conversation cleanly when the user says goodbye, thanks/bye, or asks to hang up/stop talking."
        }),
    ]
}
