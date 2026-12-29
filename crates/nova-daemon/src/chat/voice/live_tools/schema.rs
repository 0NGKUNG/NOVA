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

impl LiveToolOutcome {
    pub fn ok(response: Value, summary: impl Into<String>) -> Self {
        Self {
            response,
            post_action: None,
            summary: summary.into(),
            inline_image: None,
        }
    }

    pub fn err(error: impl Into<String>, summary: impl Into<String>) -> Self {
        Self {
            response: json!({ "ok": false, "error": error.into() }),
            post_action: None,
            summary: summary.into(),
            inline_image: None,
        }
    }
}

pub fn live_tool_system_hint() -> &'static str {
    concat!(
        "VOICE TOOLS: SILENT TOOL CALLS — NEVER speak a lead-in, guess, or refusal before calling a tool; emit the tool call silently FIRST, then reply ONCE after the result (never repeat confirmations). ",
        "Thai STT quirks: 'โน้ต/น็อต/นอต/นอร์ด' = Notch (use control_notch, NOT voice_notes!), 'เซ็น/เซน' = Zen (zen_browser), 'ety/ncy/เอจีวาย' = agy, 'โอสเพน/วอตส์แอป/เวิร์กสเปซ' = Workspace (list_workspaces/switch_workspace), 'โครเมียม' = Chromium. ",
        "Item vs Tab rule: 'อันที่ N / คลิปที่ N / รายการที่ N / ตัวที่ N' = the Nth item ON SCREEN (use computer_use(action='click', target=...), NEVER zen_browser(close_tab) or switch_tab!). ONLY call zen_browser(tab_control, switch_tab/close_tab) when the user explicitly says 'tab' / 'แท็บ'. ",
        "Opening websites: to open a website/URL (even if user says 'ในแท็บใหม่' / 'in a new tab', e.g. 'เปิด YouTube Music ในแท็บใหม่'), ALWAYS call zen_browser(action='open', url='https://music.youtube.com') — NEVER tab_control(command='new_tab'), which only opens a blank tab! To open a link, repo, or video already visible on the current webpage, use computer_use(action='click', target=...) — do NOT open a new URL. ",
        "Media vs Browser Page rule: ONLY call dev_apps(media_action, play/pause/next) to control an already-playing media player (Spotify / paused video). When the user is on a YouTube/browser page and says 'เปิดเพลงในหน้านี้ / กดอันที่ 2 / เล่นคลิปที่ 3', NEVER call dev_apps(play) (it resumes a background browser like Zen!) — call computer_use(action='click', target='2nd YouTube video thumbnail') directly! ",
        "Notch Thai synonyms: 'ขยายตัวเธอ/เปิดโน้ต/น็อต/นอต' -> control_notch(open); 'ย่อ/พับ/ปิดตัวเธอ/เก็บ Notch' -> control_notch(close); ",
        "'แท็บโฟกัส/ระบบ/มอนิเตอร์/แชท/เอเจนต์/คลิป' -> control_notch(switch, page=...) ('มอนิเตอร์/monitor' -> page='apps', NOT system! NEVER zen_browser for Notch tabs!). ",
        "Memory rule: when user says 'มาร์คไว้/จำไว้/บันทึกไว้' (mark/remember/save a note or TODO idea), ALWAYS call remember_fact silently first — never say saved without calling remember_fact! ",
        "System panels & Bluetooth: 'กดปุ่ม Wi-Fi/Bluetooth/Sound/Display/Notifs' -> notch_system(action='open_panel', panel='wifi'|'bluetooth'|'sound'|'display'|'notifs'|'close'). For one BT device use bluetooth_connect/bluetooth_disconnect(name=...); NEVER turn off wifi or bluetooth adapter without confirm=true after asking the user. Settings hub/sub-pages use open_settings(page=..., sub_page=...); shortcut lookups use list_shortcuts(query=...) — never guess keybinds. ",
        "Window moving rule: when moving an app to a workspace, ALWAYS pass app='...' to hypr_window(action='move_workspace', app=..., workspace=N). Saying 'ย้ายไป workspace N' without an app name means switch_workspace(N). ",
        "Monitor: notch_monitor supports summary, focus_metric, unfocus (returns to overview), focus_peak (pin spike 1-3 or step prev/next/clear), set_range, filter, pause/resume, nvme_smart, list_processes, expand_process (on Monitor tab, 'expand/ขยาย <app>' = expand_process, NOT hypr_window fullscreen!), inspect_process, open_menu, and process_action (ask before end_task/end_tree confirm=true). ",
        "Agents & Chat: get_notch_state(page='agents') returns AGY lastReply & models; available Agent models include helium, neon, carbon, hydrogen, orchestrator (notch_utility(set_agent_model, model=...)); send_agy_prompt CAN dispatch coding/shell/file tasks to the Notch Agent (and desktop_files inspects files in ~); close_chat_tab(all=true) closes chat tabs into History; delete_chat needs confirm=true. ",
        "Clipboard UI filters: switching Clipboard tabs (pinned/images/text/all) uses notch_utility(action='clip_list', filter='pinned'|'images'|'text'|'all', open=true). ",
        "GUI clicking/typing: YES, you CAN see, find, click, scroll, type, and send hotkeys inside web pages or any app. (1) ALWAYS prefer fast keyboard shortcuts first when navigating (zen_browser tab_control address_bar + type_text + Return, or find/back/forward/reload/switch_tab; computer_use scroll dy=-8 over Page_Down). (2) To click ANY button, link, or video on screen, call computer_use(action='click', target='concise description of element, e.g. 2nd YouTube video thumbnail') directly — NOVA's dedicated vision grounder automatically locates, zooms, clicks, and checks if the screen changed in 1 step! NEVER guess raw x,y numbers unless target grounding fails. (3) To read, count, or list items on screen, call see_screen(question='...') and trust the structured analysis.items order (left-to-right, top-to-bottom). (4) If computer_use returns found=false or screenChanged=false, NEVER claim success — tell the user honestly or retry once with a clearer target description. (5) For switching/closing/reloading tabs in ANY browser (Zen, Chromium, Brave, Chrome, Firefox), ALWAYS use zen_browser(action='tab_control', ...) — NEVER click the tab bar. To close a specific tab N, call zen_browser(tab_control, command='close_tab', tab_index=N). To close an entire browser ('ปิด Chromium/Zen ทั้งหมด'), use close_window(app=..., all=true), NOT zen_browser(close_tab). Confirmations are VERBAL by voice (never a popup card): safe UI clicks run immediately, while terminals, typing, risky hotkeys, and destructive buttons return requiresConfirmation=true — ask the user in 1 short sentence to approve or deny, and retry with confirm=true ONLY if they verbally approve. ",
        "Other routing: notch_system (volume/mute/brightness/toggles/panels); zen_browser (universal active browser: URLs/search/tabs/close_tab/address_bar/back/forward/find/new_window across Zen/Chromium/Brave/Chrome/Firefox; list_tabs/search_history/search_bookmarks are Zen-only); dev_apps (media play/pause/next/previous with optional count=1..10 for 'ข้าม N เพลง', seek/info, IDE/Kitty); ",
        "see_screen (default target='screen'; ONLY when asked to look at the screen); ",
        "notch_calendar (for upcoming events/holidays use list scope='month' month='YYYY-MM' which returns repeating classes, events, specials, AND Thai public holidays in 1 call; navigate(step='next_day', count=5) jumps multiple days in 1 call — never claim it only moves 1 day; 'โฟกัสวันที่ X' / navigating to any past or future date uses navigate(date='YYYY-MM-DD', view='today') — NEVER switch to the Pomodoro Focus tab and NEVER claim Calendar is locked to today; special dates belong to the person named in title, never NOVA's birthday); ",
        "open_agy_terminal (new kitty agy window) vs send_agy_prompt (headless Notch Agent task); ",
        "nova_knowledge (NOVA wiki/architecture/shortcuts/recent commits). ",
        "STYLE: After a quick tool succeeds, confirm in 1-4 words (e.g. 'เรียบร้อยค่ะ', 'Done'). ",
        "HONESTY: If no tool matches or a tool returns ok=false, say honestly in 1 short sentence you cannot do it. Never bluff."
    )
}

pub fn live_function_declarations() -> Vec<Value> {
    super::registry::VoiceToolRegistry::global().declarations()
}

pub(super) fn raw_live_function_declarations() -> Vec<Value> {
    vec![
        json!({
            "name": "start_recording",
            "behavior": "BLOCKING",
            "description": "End live chat and start mic recording; transcript goes to Chat on stop.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "title": { "type": "STRING", "description": "Short label." },
                    "diarize": { "type": "BOOLEAN", "description": "Speaker labels." }
                }
            }
        }),
        json!({
            "name": "remember_fact",
            "behavior": "BLOCKING",
            "description": "Save a lasting fact (no secrets) to shared memory.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "fact": { "type": "STRING", "description": "Fact to remember." }
                },
                "required": ["fact"]
            }
        }),
        json!({
            "name": "forget_memory",
            "behavior": "BLOCKING",
            "description": "Remove memory entries matching a keyword.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "keyword": { "type": "STRING", "description": "Keyword to remove." }
                },
                "required": ["keyword"]
            }
        }),
        json!({
            "name": "open_app",
            "behavior": "BLOCKING",
            "description": "Launch a desktop app (zen, kitty, code, files, spotify, etc.).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "app": { "type": "STRING", "description": "App name." }
                },
                "required": ["app"]
            }
        }),
        json!({
            "name": "open_agy_terminal",
            "behavior": "BLOCKING",
            "description": "Open a NEW kitty window running interactive agy CLI (cannot type into existing terminal).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "project": { "type": "STRING", "description": "Folder in ~/Projects." },
                    "prompt": { "type": "STRING", "description": "Optional initial prompt." }
                }
            }
        }),
        json!({
            "name": "send_agy_prompt",
            "behavior": "BLOCKING",
            "description": "Send a headless task prompt to NOVA's Notch Agent tab (not a terminal).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "project": { "type": "STRING", "description": "Folder in ~/Projects." },
                    "prompt": { "type": "STRING", "description": "Task prompt." },
                    "model": { "type": "STRING", "description": "Optional alias: helium, neon, carbon, hydrogen, orchestrator." }
                },
                "required": ["prompt"]
            }
        }),
        json!({
            "name": "list_workspaces",
            "behavior": "BLOCKING",
            "description": "List active/open Hyprland workspaces, windows, free 1-10, and running AGY tasks."
        }),
        json!({
            "name": "switch_workspace",
            "behavior": "BLOCKING",
            "description": "Switch workspace (1-10, next, previous) or move active window there.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "workspace": { "type": "INTEGER", "description": "1-10." },
                    "direction": { "type": "STRING", "enum": ["next", "previous"] },
                    "move_window": { "type": "BOOLEAN", "description": "Move focused window." }
                }
            }
        }),
        json!({
            "name": "close_window",
            "behavior": "BLOCKING",
            "description": "Close focused window, a specific address, a matched window by app/workspace, or all matching windows (all=true).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "app": { "type": "STRING" },
                    "address": { "type": "STRING", "description": "0x..." },
                    "workspace": { "type": "INTEGER", "description": "1-10." },
                    "all": { "type": "BOOLEAN", "description": "Close all matching windows (requires app or workspace)." }
                }
            }
        }),
        json!({
            "name": "control_notch",
            "behavior": "BLOCKING",
            "description": "Open, close, toggle, or switch NOVA notch page (search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["open", "close", "toggle", "switch", "next", "previous"] },
                    "page": { "type": "STRING", "description": "Target page." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "get_notch_state",
            "behavior": "BLOCKING",
            "description": "Read NOVA notch state and page contents (pass page='all' for overview).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "page": { "type": "STRING", "description": "current, all, search, windows, agents, chat, system, calendar, notifs, power, apps, focus, clip." }
                }
            }
        }),
        json!({
            "name": "notch_system",
            "behavior": "BLOCKING",
            "description": "System controls: brightness, volume, mute, mic_mute, audio_sink, wifi, bluetooth, bluetooth_connect, bluetooth_disconnect, list_shortcuts, night_light, stay_awake, power_saver, charge_limit, auto_rotate, dnd, clear_notifs, display_mode, topbar, keyboard_layout, open_panel, open_settings.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["brightness", "volume", "mute", "mic_mute", "audio_sink", "wifi", "bluetooth", "bluetooth_connect", "bluetooth_disconnect", "list_shortcuts", "night_light", "stay_awake", "power_saver", "charge_limit", "auto_rotate", "dnd", "clear_notifs", "display_mode", "topbar", "keyboard_layout", "open_panel", "open_settings"]
                    },
                    "value": { "type": "NUMBER", "description": "Brightness 5-100 or volume 0-150." },
                    "delta": { "type": "NUMBER" },
                    "deltaK": { "type": "NUMBER" },
                    "enabled": { "type": "BOOLEAN", "description": "Omit to toggle." },
                    "mode": { "type": "STRING", "enum": ["extend", "mirror", "external", "laptop"] },
                    "name": { "type": "STRING", "description": "Audio sink or Bluetooth device name substring." },
                    "panel": { "type": "STRING", "enum": ["wifi", "bluetooth", "sound", "display", "notifs", "close"] },
                    "page": { "type": "STRING", "enum": ["api", "voice", "system", "agents", "memory", "shortcuts", "diagnostics"], "description": "Settings page for action='open_settings'." },
                    "sub_page": { "type": "STRING", "description": "Optional Settings sub-page (e.g. display, sound, network, bluetooth, power, account, models, extensions, sessions); omit for hub overview." },
                    "query": { "type": "STRING", "description": "Optional filter for action='list_shortcuts'." },
                    "confirm": { "type": "BOOLEAN", "description": "Required true before disabling Wi-Fi or Bluetooth adapter." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_focus",
            "behavior": "BLOCKING",
            "description": "Pomodoro timer (focus=25m, short=5m, long=15m).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["start", "pause", "toggle", "reset", "set_mode", "status"] },
                    "mode": { "type": "STRING", "enum": ["focus", "short", "long"] },
                    "open": { "type": "BOOLEAN" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_calendar",
            "behavior": "BLOCKING",
            "description": "Calendar items (repeating classes, todos, specials, holidays), view switching, navigate (returns full day schedule in 1 call), and timeline scroll.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["list", "add", "toggle_done", "delete", "set_view", "navigate", "scroll"] },
                    "id": { "type": "STRING" },
                    "title": { "type": "STRING" },
                    "date": { "type": "STRING", "description": "YYYY-MM-DD." },
                    "start": { "type": "STRING", "description": "HH:MM." },
                    "end": { "type": "STRING", "description": "HH:MM." },
                    "tag": { "type": "STRING" },
                    "note": { "type": "STRING" },
                    "special": { "type": "BOOLEAN", "description": "Yearly BD/Anni." },
                    "icon": { "type": "STRING", "enum": ["bd", "anni"] },
                    "limit": { "type": "INTEGER" },
                    "view": { "type": "STRING", "enum": ["today", "month", "repeat"] },
                    "step": { "type": "STRING", "enum": ["today", "prev_day", "next_day", "prev_week", "next_week", "prev_month", "next_month"] },
                    "count": { "type": "INTEGER", "description": "Steps to jump (default 1)." },
                    "scope": { "type": "STRING", "enum": ["day", "month"] },
                    "month": { "type": "STRING", "description": "YYYY-MM." },
                    "direction": { "type": "STRING", "enum": ["up", "down"] },
                    "hours": { "type": "INTEGER", "description": "1-12 (default 4)." },
                    "hour": { "type": "INTEGER", "description": "0-23." },
                    "to": { "type": "STRING", "enum": ["now", "top", "bottom"] }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_monitor",
            "behavior": "BLOCKING",
            "description": "Monitor stats, chart focus/unfocus (unfocus or focus_metric(metric='overview') returns to overview), peak spikes, range, process list/expand/inspect/right-click menu actions (confirm=true for end_task/end_tree), SMART.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["summary", "focus_metric", "unfocus", "focus_peak", "set_range", "filter", "pause", "resume", "nvme_smart", "signal_process", "list_processes", "expand_process", "inspect_process", "open_menu", "process_action"] },
                    "metric": { "type": "STRING", "enum": ["cpu", "memory", "disk", "network", "gpu", "overview"] },
                    "range": { "type": "STRING", "enum": ["3m", "15m", "1h", "24h"] },
                    "query": { "type": "STRING" },
                    "sort": { "type": "STRING", "enum": ["cpu", "ram", "disk", "net", "gpu", "name"] },
                    "limit": { "type": "INTEGER" },
                    "peak_index": { "type": "INTEGER", "description": "1-3." },
                    "step": { "type": "STRING", "enum": ["prev", "next", "clear"] },
                    "expanded": { "type": "BOOLEAN" },
                    "clear": { "type": "BOOLEAN" },
                    "close": { "type": "BOOLEAN" },
                    "pid": { "type": "INTEGER" },
                    "name": { "type": "STRING" },
                    "signal": { "type": "STRING", "enum": ["term", "stop", "cont"] },
                    "menu_action": { "type": "STRING", "enum": ["focus_window", "suspend", "resume", "efficiency", "priority", "end_task", "end_tree"] },
                    "nice": { "type": "INTEGER", "description": "-10..19." },
                    "confirm": { "type": "BOOLEAN" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "notch_utility",
            "behavior": "BLOCKING",
            "description": "Clipboard, calc/search, Agent/Chat (set_agent_model, close_chat_tab, delete_chat confirm=true; clip_clear confirm=true).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["clip_list", "clip_search", "clip_copy", "clip_pin", "clip_delete", "clip_clear", "calc", "search_query", "search_run", "approve", "deny", "skip_question", "new_chat", "new_agent", "switch_chat", "set_agent_model", "close_chat_tab", "delete_chat"]
                    },
                    "query": { "type": "STRING" },
                    "filter": { "type": "STRING", "enum": ["all", "pinned", "images", "text"] },
                    "index": { "type": "INTEGER", "description": "0-based." },
                    "id": { "type": "STRING" },
                    "title": { "type": "STRING" },
                    "model": { "type": "STRING" },
                    "all": { "type": "BOOLEAN" },
                    "expression": { "type": "STRING" },
                    "limit": { "type": "INTEGER" },
                    "open": { "type": "BOOLEAN" },
                    "confirm": { "type": "BOOLEAN" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "nova_knowledge",
            "behavior": "BLOCKING",
            "description": "Look up NOVA wiki (overview, architecture, notch-features, workflows-and-shortcuts) or recent git commits.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "topic": { "type": "STRING", "description": "list, overview, architecture, notch-features, workflows-and-shortcuts, recent." },
                    "query": { "type": "STRING" }
                }
            }
        }),
        json!({
            "name": "hypr_window",
            "behavior": "BLOCKING",
            "description": "Inspect or manipulate Hyprland windows (list, active, focus, move_workspace, swap, float, fullscreen, center, pin, toggle_split).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["list", "active", "focus", "move_workspace", "swap", "float", "fullscreen", "center", "pin", "toggle_split"]
                    },
                    "app": { "type": "STRING" },
                    "address": { "type": "STRING", "description": "0x..." },
                    "workspace": { "type": "INTEGER", "description": "1-10." },
                    "direction": { "type": "STRING", "enum": ["left", "right", "up", "down"] },
                    "mode": { "type": "STRING", "enum": ["toggle", "on", "off"] },
                    "silent": { "type": "BOOLEAN" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "hypr_monitor",
            "behavior": "BLOCKING",
            "description": "Manage monitors & projector presets (list, preset, focus, move_workspace, swap_monitors).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["list", "preset", "focus", "move_workspace", "swap_monitors"] },
                    "mode": { "type": "STRING", "enum": ["laptop", "extend", "mirror", "external"] },
                    "monitor": { "type": "STRING", "description": "e.g. eDP-1, HDMI-A-1." },
                    "direction": { "type": "STRING", "enum": ["left", "right", "up", "down"] },
                    "workspace": { "type": "INTEGER", "description": "1-10." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "see_screen",
            "behavior": "BLOCKING",
            "description": "Capture and analyze the screen with a dedicated vision model. Pass 'question' for what you want to read, count, or find on screen.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "target": { "type": "STRING", "enum": ["screen", "active_window", "window", "all", "zoom"] },
                    "question": { "type": "STRING", "description": "Specific question to answer from the screenshot (e.g. 'list the YouTube videos in order', 'what error is shown?')." },
                    "analyze": { "type": "BOOLEAN", "description": "Run structured vision analysis (default true for screen/window, false for zoom)." },
                    "app": { "type": "STRING" },
                    "workspace": { "type": "INTEGER", "description": "1-10." },
                    "monitor": { "type": "STRING" },
                    "detail": { "type": "STRING", "enum": ["normal", "high"] },
                    "grid": { "type": "BOOLEAN", "description": "Overlay 0..1000 coordinate grid (with 50-unit hairlines) for accurate clicking." },
                    "zoom_x": { "type": "INTEGER", "description": "0..1000 center X on last screenshot for target='zoom'." },
                    "zoom_y": { "type": "INTEGER", "description": "0..1000 center Y on last screenshot for target='zoom'." },
                    "zoom_size": { "type": "INTEGER", "description": "120..600 crop span in 0..1000 units (default 300 = ~3.3x zoom)." },
                    "marks": { "type": "BOOLEAN", "description": "Overlay numbered Set-of-Mark tags (#1, #2...) from AT-SPI clickable elements." }
                }
            }
        }),
        json!({
            "name": "zen_browser",
            "behavior": "BLOCKING",
            "description": "Universal browser control (auto-detects active Zen/Chromium/Brave/Chrome/Firefox): open URL/search/PDF, tab_control (focus, new_tab, new_window, reopen_tab, next_tab, prev_tab, reload, close_tab with optional tab_index 1-9, switch_tab 1-9, address_bar, back, forward, find). Zen-only: list_tabs, search_history, search_bookmarks.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["list_tabs", "search_history", "search_bookmarks", "open", "tab_control"] },
                    "browser": { "type": "STRING", "description": "Optional: auto, zen, chromium, brave, chrome, firefox." },
                    "query": { "type": "STRING" },
                    "url": { "type": "STRING" },
                    "path": { "type": "STRING" },
                    "command": { "type": "STRING", "enum": ["focus", "new_tab", "new_window", "reopen_tab", "next_tab", "prev_tab", "reload", "close_tab", "switch_tab", "address_bar", "back", "forward", "find"] },
                    "tab_index": { "type": "INTEGER", "description": "1-9." },
                    "tab_indices": { "type": "ARRAY", "items": { "type": "INTEGER" }, "description": "1-based tabs to close (closed in descending order)." },
                    "return_to_tab": { "type": "INTEGER", "description": "Optional 1-9 tab to switch back to after closing." },
                    "focus": { "type": "BOOLEAN" },
                    "limit": { "type": "INTEGER" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "desktop_files",
            "behavior": "BLOCKING",
            "description": "Find (fd), grep (rg), read_text/PDF (pdftotext), or open files inside ~ (blocks secrets).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["find", "grep", "read_text", "open"] },
                    "query": { "type": "STRING" },
                    "scope": { "type": "STRING", "description": "all, documents, downloads, projects, desktop, notes, or subdir." },
                    "extension": { "type": "STRING" },
                    "changed_within": { "type": "STRING", "description": "e.g. 24h, 7d." },
                    "path": { "type": "STRING" },
                    "app": { "type": "STRING", "enum": ["default", "rnote", "nautilus", "zen"] },
                    "page_start": { "type": "INTEGER" },
                    "page_end": { "type": "INTEGER" },
                    "max_chars": { "type": "INTEGER" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "voice_notes",
            "behavior": "BLOCKING",
            "description": "Manage saved voice/lecture notes in ~/.local/share/nova/voice_notes.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["list", "search", "read", "create"] },
                    "query": { "type": "STRING" },
                    "filename": { "type": "STRING" },
                    "title": { "type": "STRING" },
                    "content": { "type": "STRING" },
                    "limit": { "type": "INTEGER" },
                    "max_chars": { "type": "INTEGER" }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "dev_apps",
            "behavior": "BLOCKING",
            "description": "Open project/file in IDE/Kitty, or media_info/media_seek/media_action via native MPRIS2 D-Bus.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": { "type": "STRING", "enum": ["open_in_ide", "media_info", "media_seek", "media_action"] },
                    "project": { "type": "STRING" },
                    "path": { "type": "STRING" },
                    "target": { "type": "STRING", "enum": ["ide", "kitty"] },
                    "player": { "type": "STRING" },
                    "delta_seconds": { "type": "INTEGER" },
                    "position_seconds": { "type": "INTEGER" },
                    "command": { "type": "STRING", "enum": ["play_pause", "play", "pause", "next", "previous"] },
                    "count": { "type": "INTEGER", "description": "1-10 repeat count for next/previous." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "computer_use",
            "behavior": "BLOCKING",
            "description": "Control mouse & keyboard on screen. PREFERRED: pass target='description of UI element' (e.g. '2nd YouTube video thumbnail', 'Play button', 'Search bar') — NOVA automatically locates, zooms, clicks, and verifies it in 1 step! Safe clicks execute immediately; terminals, typing, and destructive buttons ask verbal confirmation first.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "action": {
                        "type": "STRING",
                        "enum": ["status", "pause", "resume", "move_cursor", "click", "double_click", "right_click", "middle_click", "scroll", "hotkey", "type_text"]
                    },
                    "target": { "type": "STRING", "description": "Human description of the UI element to click/hover (EN or TH, e.g. '2nd YouTube video thumbnail', 'คลิปที่ 3 แถวแรก', 'Subscribe button'). Preferred over raw x,y." },
                    "x": { "type": "INTEGER" },
                    "y": { "type": "INTEGER" },
                    "element_id": { "type": "INTEGER", "description": "1-based Set-of-Mark element ID from see_screen(marks=true)." },
                    "coord_space": { "type": "STRING", "enum": ["normalized", "pixels"], "description": "Default normalized (0..1000 on last screenshot)." },
                    "dx": { "type": "INTEGER", "description": "-30..30." },
                    "dy": { "type": "INTEGER", "description": "-30..30." },
                    "mods": { "type": "STRING", "description": "CTRL/SHIFT/ALT/SUPER." },
                    "key": { "type": "STRING" },
                    "text": { "type": "STRING" },
                    "app": { "type": "STRING" },
                    "address": { "type": "STRING", "description": "0x..." },
                    "verify": { "type": "BOOLEAN", "description": "Capture a post-action screenshot to verify the result." },
                    "settle_ms": { "type": "INTEGER", "description": "Delay before verify screenshot (0..2000ms, default 200)." },
                    "grid": { "type": "BOOLEAN", "description": "Overlay 0..1000 grid on verify screenshot." },
                    "confirm": { "type": "BOOLEAN", "description": "Set true ONLY after the user verbally approves." }
                },
                "required": ["action"]
            }
        }),
        json!({
            "name": "stop_session",
            "behavior": "BLOCKING",
            "description": "End the live voice session cleanly."
        }),
    ]
}
