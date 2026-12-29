//! Native Hyprland Lua/conf keybind parser, mutator, and pure-Rust Lua syntax validator
//! (retires `nova-hypr-binds.py` and `luac`).

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

const CUSTOM_MARKER: &str = "-- [NOVA Shortcut] ";
const CONF_CUSTOM_MARKER: &str = "# [NOVA Shortcut] ";
const MOD_ORDER: [&str; 4] = ["SUPER", "CTRL", "SHIFT", "ALT"];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct HyprBindItem {
    pub category: String,
    pub title: String,
    pub command: String,
    pub keys: Vec<String>,
    pub raw_rule: String,
    pub raw_key: String,
    pub line_no: usize,
    pub editable: bool,
    pub custom: bool,
}

fn is_conf_file(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("conf"))
}

pub fn resolve_hypr_config_path() -> Result<PathBuf, String> {
    let cfg_base = std::env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| nova_core::fs_utils::user_home_dir().map(|h| h.join(".config")))
        .ok_or_else(|| "Could not determine config directory.".to_string())?;
    let hypr_dir = cfg_base.join("hypr");
    let lua_path = hypr_dir.join("hyprland.lua");
    if lua_path.is_file() {
        Ok(lua_path)
    } else {
        Ok(hypr_dir.join("hyprland.conf"))
    }
}

fn extract_quoted_local(txt: &str, var_name: &str) -> Option<String> {
    for line in txt.lines() {
        let st = line.trim();
        let Some(rest) = st.strip_prefix("local ") else {
            continue;
        };
        let rest = rest.trim_start();
        let Some(after_name) = rest.strip_prefix(var_name) else {
            continue;
        };
        let after_eq = after_name.trim_start().strip_prefix('=')?;
        let val = after_eq.trim_start();
        if let Some(q) = val.chars().next().filter(|&c| c == '"' || c == '\'') {
            let inner = &val[1..];
            if let Some(end) = inner.find(q) {
                return Some(inner[..end].to_string());
            }
        }
    }
    None
}

fn extract_conf_var(txt: &str, var_name: &str) -> Option<String> {
    let prefix = format!("${var_name}");
    for line in txt.lines() {
        let st = line.trim();
        let Some(after) = st.strip_prefix(&prefix) else {
            continue;
        };
        let Some(rhs) = after.trim_start().strip_prefix('=') else {
            continue;
        };
        let val = rhs.trim();
        if !val.is_empty() {
            return Some(val.to_string());
        }
    }
    None
}

fn eval_lua_key_expr(raw_key: &str, main_mod: &str) -> Vec<String> {
    let mut joined = String::new();
    for seg in raw_key.split("..") {
        let s = seg.trim();
        if s.is_empty() {
            continue;
        }
        if s == "mainMod" {
            joined.push_str(main_mod);
        } else if s.len() >= 2
            && ((s.starts_with('"') && s.ends_with('"'))
                || (s.starts_with('\'') && s.ends_with('\'')))
        {
            joined.push_str(&s[1..s.len() - 1]);
        } else {
            joined.push_str(s.trim_matches(|c| c == '"' || c == '\''));
        }
    }
    joined
        .split('+')
        .map(|t| t.trim().trim_matches(|c| c == '"' || c == '\'').to_string())
        .filter(|t| !t.is_empty())
        .collect()
}

/// Locates `(arg_start, comma_pos, raw_key, rhs)` inside `hl.bind(key, rhs)`.
fn split_bind_args(line: &str) -> Option<(usize, usize, String, String)> {
    let bytes = line.as_bytes();
    let idx = line.find("hl.bind(")?;
    let arg_start = idx + "hl.bind(".len();
    let mut depth = 0usize;
    let mut in_str: Option<u8> = None;
    let mut escaped = false;
    let mut comma_pos: Option<usize> = None;
    let mut close_pos: Option<usize> = None;

    let mut i = arg_start;
    while i < bytes.len() {
        let ch = bytes[i];
        if let Some(q) = in_str {
            if q == b'[' {
                if ch == b']' && i + 1 < bytes.len() && bytes[i + 1] == b']' {
                    in_str = None;
                    i += 2;
                    continue;
                }
                i += 1;
                continue;
            }
            if escaped {
                escaped = false;
                i += 1;
                continue;
            }
            if ch == b'\\' {
                escaped = true;
                i += 1;
                continue;
            }
            if ch == q {
                in_str = None;
            }
            i += 1;
            continue;
        }
        match ch {
            b'"' | b'\'' => in_str = Some(ch),
            b'[' if i + 1 < bytes.len() && bytes[i + 1] == b'[' => {
                in_str = Some(b'[');
                i += 2;
                continue;
            }
            b'(' => depth += 1,
            b')' => {
                if depth == 0 {
                    close_pos = Some(i);
                    break;
                }
                depth -= 1;
            }
            b',' if depth == 0 && comma_pos.is_none() => comma_pos = Some(i),
            _ => {}
        }
        i += 1;
    }
    let cp = comma_pos?;
    let end = close_pos?;
    if cp <= arg_start {
        return None;
    }
    let raw_key = line[arg_start..cp].trim().to_string();
    let rhs = line[cp + 1..end].trim().to_string();
    Some((arg_start, cp, raw_key, rhs))
}

fn parse_conf_bind_line(line: &str) -> Option<(String, String, String, String, String)> {
    let st = line.trim();
    if st.is_empty() || st.starts_with('#') {
        return None;
    }
    let (lhs, rhs) = st.split_once('=')?;
    let kw = lhs.trim();
    let rest = kw.strip_prefix("bind")?;
    if !rest
        .chars()
        .all(|c| matches!(c, 'e' | 'l' | 'r' | 'n' | 'm'))
    {
        return None;
    }
    let parts: Vec<&str> = rhs.splitn(4, ',').map(str::trim).collect();
    if parts.len() < 3 {
        return None;
    }
    Some((
        kw.to_string(),
        parts[0].to_string(),
        parts[1].to_string(),
        parts[2].to_string(),
        parts.get(3).copied().unwrap_or("").to_string(),
    ))
}

fn eval_conf_key_tokens(mods_raw: &str, key_raw: &str, main_mod: &str) -> Vec<String> {
    let expanded = mods_raw.replace("$mainMod", main_mod);
    let mut tokens: Vec<String> = expanded
        .split(|c: char| c.is_whitespace() || c == '+')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect();
    if !key_raw.trim().is_empty() {
        tokens.push(key_raw.trim().to_string());
    }
    tokens
}

fn title_case(s: &str) -> String {
    let mut chars = s.chars();
    match chars.next() {
        None => String::new(),
        Some(f) => f.to_uppercase().collect::<String>() + chars.as_str(),
    }
}

fn extract_direction(expr: &str) -> String {
    if let Some(idx) = expr.find("direction") {
        let tail = &expr[idx + "direction".len()..];
        if let Some(eq) = tail.find('=') {
            let after = tail[eq + 1..].trim_start();
            if let Some(inner) = after.strip_prefix('"') {
                if let Some(end) = inner.find('"') {
                    return title_case(&inner[..end]);
                }
            }
        }
    }
    "Window".to_string()
}

fn collapse_ws(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn friendly_meta(expr: &str, key_label: &str, term: &str, fm: &str) -> (String, String, String) {
    let low = expr.to_ascii_lowercase();
    let tup = |c: &str, t: &str, d: &str| (c.to_string(), t.to_string(), d.to_string());
    if low.contains("island toggle agents") {
        return tup("NOVA", "Toggle Agents Tab", "Open or close Agents cockpit");
    }
    if low.contains("island toggle chat") {
        return tup("NOVA", "Toggle Chat Tab", "Open or close Quick Chat");
    }
    if low.contains("island toggle clip") {
        return tup("NOVA", "Toggle Clipboard", "Open clipboard history");
    }
    if low.contains("island toggle search") {
        return tup(
            "NOVA",
            "Toggle Search / Launcher",
            "Search apps, files & settings",
        );
    }
    if low.contains("island toggle windows") {
        return tup("NOVA", "Window Switcher", "Switch open windows");
    }
    if low.contains("island overview") {
        return tup(
            "NOVA",
            "Workspace Overview",
            "Open visual workspace & window overview",
        );
    }
    if low.contains("island toggle focus") {
        return tup("NOVA", "Toggle Focus Tab", "Timer and tasks");
    }
    if low.contains("island toggle notifs") {
        return tup("NOVA", "Toggle Notifications", "Open notification inbox");
    }
    if low.contains("island toggle system") {
        return tup("NOVA", "Toggle System Panel", "Quick controls & calendar");
    }
    if low.contains("island toggle power") {
        return tup(
            "NOVA",
            "Toggle Power Menu",
            "Lock, sleep, reboot or shutdown",
        );
    }
    if low.contains("island close") {
        return tup("NOVA", "Close NOVA Notch", "Dismiss open island panel");
    }
    if low.contains("island capture screen") {
        return tup(
            "NOVA",
            "Capture Full Screen",
            "Open NOVA Capture in screen mode",
        );
    }
    if low.contains("island capture record") {
        return tup("NOVA", "Screen Record", "Open NOVA Capture in record mode");
    }
    if low.contains("island capture") {
        return tup(
            "NOVA",
            "Capture / Record HUD",
            "Open NOVA notch capture & record picker",
        );
    }
    if low.contains("nova-voice live") {
        return tup("NOVA", "Live Voice Toggle", "Start or stop Live Voice");
    }
    if low.contains("prompt accept") {
        return tup(
            "NOVA",
            "Accept Pending Prompt",
            "Approve urgent card action",
        );
    }
    if low.contains("prompt reject") {
        return tup("NOVA", "Reject Pending Prompt", "Deny urgent card action");
    }
    if low.contains("prompt source") {
        return tup("NOVA", "Inspect Prompt Source", "Jump to requesting agent");
    }
    if low.contains("window.close") {
        return tup("Windows", "Close Active Window", "Close focused window");
    }
    if low.contains("window.float") {
        return tup("Windows", "Toggle Floating", "Switch tiled / floating");
    }
    if low.contains("window.fullscreen") {
        return tup("Windows", "Toggle Fullscreen", "Fullscreen focused window");
    }
    if low.contains("window.pseudo") {
        return tup(
            "Windows",
            "Toggle Pseudo Tile",
            "Keep window size in dwindle",
        );
    }
    if low.contains("togglesplit") {
        return tup(
            "Windows",
            "Toggle Split Direction",
            "Horizontal / vertical split",
        );
    }
    if low.contains("focus({ direction") {
        return (
            "Windows".to_string(),
            format!("Focus {}", extract_direction(expr)),
            "Move keyboard focus".to_string(),
        );
    }
    if low.contains("window.swap") {
        return (
            "Windows".to_string(),
            format!("Swap {}", extract_direction(expr)),
            "Swap window position".to_string(),
        );
    }
    if key_label.contains("mouse:272") {
        return tup("Windows", "Move Window (Drag)", "Hold left mouse button");
    }
    if key_label.contains("mouse:273") {
        return tup("Windows", "Resize Window (Drag)", "Hold right mouse button");
    }
    if expr.contains("workspace = \"e+1\"") {
        return tup("Workspaces", "Next Workspace", "Scroll down on desktop");
    }
    if expr.contains("workspace = \"e-1\"") {
        return tup("Workspaces", "Previous Workspace", "Scroll up on desktop");
    }
    if low.contains("wpctl set-volume") && expr.contains('+') {
        return tup("Media", "Volume Up", "Increase output volume 5%");
    }
    if low.contains("wpctl set-volume") && expr.contains('-') {
        return tup("Media", "Volume Down", "Decrease output volume 5%");
    }
    if low.contains("audio_sink@ toggle") {
        return tup("Media", "Mute Speakers", "Toggle default output mute");
    }
    if low.contains("audio_source@ toggle") {
        return tup("Media", "Mute Microphone", "Toggle default mic mute");
    }
    if low.contains("brightnessctl") && expr.contains('+') {
        return tup("Media", "Brightness Up", "Increase backlight 5%");
    }
    if low.contains("brightnessctl") && expr.contains('-') {
        return tup("Media", "Brightness Down", "Decrease backlight 5%");
    }
    if low.contains("playerctl next") {
        return tup("Media", "Next Track", "Skip forward media");
    }
    if low.contains("playerctl prev") {
        return tup("Media", "Previous Track", "Skip backward media");
    }
    if low.contains("playerctl play-pause") {
        return tup("Media", "Play / Pause", "Toggle media playback");
    }
    if low.contains("island lock") || low.contains("hyprlock") {
        return tup("System", "Lock Screen", "Lock session");
    }
    if low.contains("hyprshutdown") || low.contains("dsp.exit") {
        return tup("System", "Exit Hyprland", "Log out of session");
    }
    if low.contains("grim") && low.contains("slurp") && low.contains("last_capture_path") {
        return tup("System", "Capture Region (Save)", "Save & copy screenshot");
    }
    if low.contains("grim") && low.contains("slurp") {
        return tup("System", "Capture Region", "Copy screenshot region");
    }
    if low.contains("grim") {
        return tup(
            "System",
            "Capture Full Screen",
            "Copy full display screenshot",
        );
    }
    if expr.contains("exec_cmd(terminal)") {
        return tup("System", "Open Terminal", term);
    }
    if expr.contains("exec_cmd(fileManager)") {
        return tup("System", "Open File Manager", fm);
    }
    let clean = collapse_ws(expr);
    let short: String = clean.chars().take(80).collect();
    ("System".to_string(), key_label.to_string(), short)
}

fn friendly_conf_meta(
    dispatcher: &str,
    params: &str,
    key_label: &str,
    term: &str,
    fm: &str,
) -> (String, String, String) {
    let d = dispatcher.trim().to_ascii_lowercase();
    let p = params.trim();
    match d.as_str() {
        "killactive" => (
            "Windows".into(),
            "Close Active Window".into(),
            "Close focused window".into(),
        ),
        "togglefloating" => (
            "Windows".into(),
            "Toggle Floating".into(),
            "Switch tiled / floating".into(),
        ),
        "fullscreen" => (
            "Windows".into(),
            "Toggle Fullscreen".into(),
            "Fullscreen focused window".into(),
        ),
        "pseudo" => (
            "Windows".into(),
            "Toggle Pseudo Tile".into(),
            "Keep window size in dwindle".into(),
        ),
        "togglesplit" => (
            "Windows".into(),
            "Toggle Split Direction".into(),
            "Horizontal / vertical split".into(),
        ),
        "movefocus" => (
            "Windows".into(),
            format!("Focus {}", title_case(p)),
            "Move keyboard focus".into(),
        ),
        "swapwindow" => (
            "Windows".into(),
            format!("Swap {}", title_case(p)),
            "Swap window position".into(),
        ),
        "workspace" if p == "e+1" || p == "e-1" => (
            "Workspaces".into(),
            if p == "e+1" {
                "Next Workspace"
            } else {
                "Previous Workspace"
            }
            .into(),
            "Switch workspace".into(),
        ),
        "exec" if p == "$terminal" => ("System".into(), "Open Terminal".into(), term.into()),
        "exec" if p == "$fileManager" => ("System".into(), "Open File Manager".into(), fm.into()),
        "exec" => friendly_meta(p, key_label, term, fm),
        "exit" => (
            "System".into(),
            "Exit Hyprland".into(),
            "Log out of session".into(),
        ),
        _ => friendly_meta(&format!("{dispatcher} {params}"), key_label, term, fm),
    }
}

fn extract_exec_cmd_preview(rhs: &str) -> String {
    if let Some(idx) = rhs.find("hl.dsp.exec_cmd(") {
        let tail = rhs[idx + "hl.dsp.exec_cmd(".len()..].trim_start();
        if let Some(after) = tail.strip_prefix('"') {
            let mut out = String::new();
            let mut escaped = false;
            for ch in after.chars() {
                if escaped {
                    out.push(ch);
                    escaped = false;
                } else if ch == '\\' {
                    escaped = true;
                } else if ch == '"' {
                    return out;
                } else {
                    out.push(ch);
                }
            }
        }
    }
    collapse_ws(rhs).chars().take(80).collect()
}

fn normalize_combo(combo: &str) -> Result<(Vec<String>, String), String> {
    let mut mods: Vec<&'static str> = Vec::new();
    let mut key = String::new();
    for raw in combo.split('+').map(str::trim).filter(|s| !s.is_empty()) {
        match raw.to_ascii_uppercase().as_str() {
            "SUPER" | "META" | "WIN" | "LOGO" => {
                if !mods.contains(&"SUPER") {
                    mods.push("SUPER");
                }
            }
            "CTRL" | "CONTROL" => {
                if !mods.contains(&"CTRL") {
                    mods.push("CTRL");
                }
            }
            "SHIFT" => {
                if !mods.contains(&"SHIFT") {
                    mods.push("SHIFT");
                }
            }
            "ALT" => {
                if !mods.contains(&"ALT") {
                    mods.push("ALT");
                }
            }
            _ => key = raw.to_string(),
        }
    }
    if key.is_empty() {
        return Err("Pick a main key (e.g. Q, Space, Return, F10).".to_string());
    }
    if !key
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | ':' | '-'))
    {
        return Err(format!("Invalid key name '{key}'."));
    }
    let ordered: Vec<String> = MOD_ORDER
        .iter()
        .filter(|m| mods.contains(*m))
        .map(|m| m.to_string())
        .collect();
    Ok((ordered, key))
}

fn format_lua_key_expr(mods: &[String], key: &str, main_mod: &str, use_var: bool) -> String {
    if use_var && mods.iter().any(|m| m == main_mod) {
        let mut parts: Vec<&str> = mods
            .iter()
            .filter(|m| m.as_str() != main_mod)
            .map(String::as_str)
            .collect();
        parts.push(key);
        format!("mainMod .. \" + {}\"", parts.join(" + "))
    } else {
        let mut parts: Vec<&str> = mods.iter().map(String::as_str).collect();
        parts.push(key);
        format!("\"{}\"", parts.join(" + "))
    }
}

fn format_conf_key_parts(mods: &[String], key: &str, main_mod: &str, use_var: bool) -> String {
    let out_mods: Vec<&str> = mods
        .iter()
        .map(|m| {
            if use_var && m == main_mod {
                "$mainMod"
            } else {
                m.as_str()
            }
        })
        .collect();
    format!("{}, {key}", out_mods.join(" "))
}

fn lua_escape_dq(val: &str) -> String {
    val.replace('\\', "\\\\").replace('"', "\\\"")
}

/// Checks Lua long-bracket opening `[=*[` at `i`, returning `Some(eq_count)` and byte end after `[`.
fn match_long_bracket_open(b: &[u8], i: usize) -> Option<(usize, usize)> {
    if i >= b.len() || b[i] != b'[' {
        return None;
    }
    let mut j = i + 1;
    while j < b.len() && b[j] == b'=' {
        j += 1;
    }
    if j < b.len() && b[j] == b'[' {
        Some((j - i - 1, j + 1))
    } else {
        None
    }
}

/// Pure-Rust Lua lexical/block syntax validator (retires `luac -p` for keybind writes).
pub fn validate_lua_syntax(src: &str) -> Result<(), String> {
    let b = src.as_bytes();
    let mut i = 0usize;
    let mut delims: Vec<u8> = Vec::new();
    // Each entry tracks an open block that closes on `end` (or `until` for `repeat`).
    let mut blocks: Vec<&'static str> = Vec::new();
    let mut prev_is_dot_or_colon = false;

    while i < b.len() {
        let ch = b[i];

        // Comments: --[[ ... ]] or -- ... \n
        if ch == b'-' && i + 1 < b.len() && b[i + 1] == b'-' {
            i += 2;
            if let Some((eqs, after)) = match_long_bracket_open(b, i) {
                i = after;
                let close = format!("]{}]", "=".repeat(eqs));
                let cb = close.as_bytes();
                let mut closed = false;
                while i + cb.len() <= b.len() {
                    if &b[i..i + cb.len()] == cb {
                        i += cb.len();
                        closed = true;
                        break;
                    }
                    i += 1;
                }
                if !closed {
                    return Err("Unclosed Lua block comment.".to_string());
                }
            } else {
                while i < b.len() && b[i] != b'\n' {
                    i += 1;
                }
            }
            continue;
        }

        // Quoted strings: "..." or '...'
        if ch == b'"' || ch == b'\'' {
            let q = ch;
            i += 1;
            let mut closed = false;
            while i < b.len() {
                if b[i] == b'\\' {
                    i += 2;
                    continue;
                }
                if b[i] == b'\n' {
                    return Err("Unterminated Lua string literal.".to_string());
                }
                if b[i] == q {
                    i += 1;
                    closed = true;
                    break;
                }
                i += 1;
            }
            if !closed {
                return Err("Unterminated Lua string literal.".to_string());
            }
            prev_is_dot_or_colon = false;
            continue;
        }

        // Long bracket strings: [[...]] / [=[...]=]
        if ch == b'[' {
            if let Some((eqs, after)) = match_long_bracket_open(b, i) {
                i = after;
                let close = format!("]{}]", "=".repeat(eqs));
                let cb = close.as_bytes();
                let mut closed = false;
                while i + cb.len() <= b.len() {
                    if &b[i..i + cb.len()] == cb {
                        i += cb.len();
                        closed = true;
                        break;
                    }
                    i += 1;
                }
                if !closed {
                    return Err("Unclosed Lua long string literal.".to_string());
                }
                prev_is_dot_or_colon = false;
                continue;
            }
            delims.push(b'[');
            prev_is_dot_or_colon = false;
            i += 1;
            continue;
        }

        match ch {
            b'(' | b'{' => {
                delims.push(ch);
                prev_is_dot_or_colon = false;
                i += 1;
            }
            b')' | b'}' | b']' => {
                let expected = match ch {
                    b')' => b'(',
                    b'}' => b'{',
                    _ => b'[',
                };
                if delims.pop() != Some(expected) {
                    return Err(format!("Unmatched delimiter '{}'.", ch as char));
                }
                prev_is_dot_or_colon = false;
                i += 1;
            }
            b'.' | b':' => {
                prev_is_dot_or_colon = true;
                i += 1;
            }
            c if c.is_ascii_alphabetic() || c == b'_' => {
                let start = i;
                while i < b.len() && (b[i].is_ascii_alphanumeric() || b[i] == b'_') {
                    i += 1;
                }
                if !prev_is_dot_or_colon {
                    let word = &src[start..i];
                    match word {
                        "function" | "if" | "do" => blocks.push("end"),
                        "repeat" => blocks.push("until"),
                        // `for`/`while` are always paired with `do ... end`; only `do` pushes `"end"`.
                        "end" if blocks.pop() != Some("end") => {
                            return Err("Unexpected Lua 'end' keyword.".to_string());
                        }
                        "until" if blocks.pop() != Some("until") => {
                            return Err("Unexpected Lua 'until' keyword.".to_string());
                        }
                        "end" | "until" => {}
                        _ => {}
                    }
                }
                prev_is_dot_or_colon = false;
            }
            c if c.is_ascii_whitespace() => {
                i += 1;
            }
            _ => {
                prev_is_dot_or_colon = false;
                i += 1;
            }
        }
    }

    if let Some(d) = delims.last() {
        return Err(format!("Unclosed delimiter '{}'.", *d as char));
    }
    if let Some(expected) = blocks.last() {
        return Err(format!("Missing closing Lua '{expected}' keyword."));
    }
    Ok(())
}

fn safe_write_and_reload(cfg_path: &Path, new_text: &str) -> Result<(), String> {
    if !is_conf_file(cfg_path) {
        validate_lua_syntax(new_text)
            .map_err(|e| format!("Syntax check failed (config untouched): {e}"))?;
    }
    let name = cfg_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("hyprland.lua");
    let tmp_path = cfg_path.with_file_name(format!("{name}.nova-tmp"));
    let bak_path = cfg_path.with_file_name(format!("{name}.nova.bak"));
    fs::write(&tmp_path, new_text).map_err(|e| format!("Failed writing temp config: {e}"))?;
    if cfg_path.is_file() {
        let _ = fs::copy(cfg_path, &bak_path);
    }
    if let Err(e) = fs::rename(&tmp_path, cfg_path) {
        let _ = fs::remove_file(&tmp_path);
        return Err(format!("Failed committing config: {e}"));
    }
    // Reload Hyprland natively via `.socket.sock` (ignore errors in tests/headless).
    let _ = crate::hyprland_socket::hypr_reload();
    Ok(())
}

pub fn list_binds(cfg_path: &Path) -> Vec<HyprBindItem> {
    let mut items = Vec::new();
    let mut main_mod = "SUPER".to_string();

    if cfg_path.is_file() && is_conf_file(cfg_path) {
        let txt = fs::read_to_string(cfg_path).unwrap_or_default();
        main_mod = extract_conf_var(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let term = extract_conf_var(&txt, "terminal").unwrap_or_else(|| "terminal".to_string());
        let fm =
            extract_conf_var(&txt, "fileManager").unwrap_or_else(|| "file manager".to_string());
        let lines: Vec<&str> = txt.lines().collect();
        for (idx, line) in lines.iter().enumerate() {
            let line_no = idx + 1;
            let Some((_kw, mods_raw, key_raw, dispatcher, params)) = parse_conf_bind_line(line)
            else {
                continue;
            };
            let tokens = eval_conf_key_tokens(&mods_raw, &key_raw, &main_mod);
            if tokens.is_empty() {
                continue;
            }
            let k_label = tokens.join(" + ");
            let raw_key = format!("{mods_raw}, {key_raw}");
            let prev = if idx >= 1 { lines[idx - 1].trim() } else { "" };
            let is_custom = prev.starts_with(CONF_CUSTOM_MARKER);
            let (cat, title, cmd_desc) = if is_custom {
                let lbl = prev[CONF_CUSTOM_MARKER.len()..].trim();
                let desc = if dispatcher.eq_ignore_ascii_case("exec") {
                    params.clone()
                } else {
                    format!("{dispatcher} {params}").trim().to_string()
                };
                let c = if desc.to_ascii_lowercase().contains("qs -c nova") {
                    "NOVA"
                } else {
                    "System"
                };
                (
                    c.to_string(),
                    if lbl.is_empty() {
                        k_label.clone()
                    } else {
                        lbl.to_string()
                    },
                    desc,
                )
            } else {
                friendly_conf_meta(&dispatcher, &params, &k_label, &term, &fm)
            };
            let editable = !tokens.iter().any(|t| t.starts_with("mouse:"));
            items.push(HyprBindItem {
                category: cat,
                title,
                command: cmd_desc,
                keys: tokens,
                raw_rule: line.trim().to_string(),
                raw_key,
                line_no,
                editable,
                custom: is_custom,
            });
        }
    } else if cfg_path.is_file() {
        let txt = fs::read_to_string(cfg_path).unwrap_or_default();
        main_mod = extract_quoted_local(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let term = extract_quoted_local(&txt, "terminal").unwrap_or_else(|| "terminal".to_string());
        let fm =
            extract_quoted_local(&txt, "fileManager").unwrap_or_else(|| "file manager".to_string());
        let lines: Vec<&str> = txt.lines().collect();
        for (idx, line) in lines.iter().enumerate() {
            let line_no = idx + 1;
            let st = line.trim();
            if st.is_empty()
                || st.starts_with("--")
                || !st.contains("hl.bind(")
                || st.contains(".. key")
            {
                continue;
            }
            let Some((_start, _end, raw_key, rhs)) = split_bind_args(line) else {
                continue;
            };
            let tokens = eval_lua_key_expr(&raw_key, &main_mod);
            if tokens.is_empty() {
                continue;
            }
            let k_label = tokens.join(" + ");
            let prev = if idx >= 1 { lines[idx - 1].trim() } else { "" };
            let is_custom = prev.starts_with(CUSTOM_MARKER);
            let (cat, title, cmd_desc) = if is_custom {
                let lbl = prev[CUSTOM_MARKER.len()..].trim();
                let preview = extract_exec_cmd_preview(&rhs);
                let c = if preview.to_ascii_lowercase().contains("qs -c nova") {
                    "NOVA"
                } else {
                    "System"
                };
                (
                    c.to_string(),
                    if lbl.is_empty() {
                        k_label.clone()
                    } else {
                        lbl.to_string()
                    },
                    preview,
                )
            } else {
                friendly_meta(&rhs, &k_label, &term, &fm)
            };
            let editable = !tokens.iter().any(|t| t.starts_with("mouse:"));
            items.push(HyprBindItem {
                category: cat,
                title,
                command: cmd_desc,
                keys: tokens,
                raw_rule: st.to_string(),
                raw_key,
                line_no,
                editable,
                custom: is_custom,
            });
        }
    }

    if cfg_path.is_file() {
        items.push(HyprBindItem {
            category: "Workspaces".into(),
            title: "Switch Workspace (1–10)".into(),
            command: "Focus workspace 1 through 0".into(),
            keys: vec![main_mod.clone(), "1..0".into()],
            raw_rule: format!("{main_mod} + 1..0 -> focus workspace"),
            raw_key: String::new(),
            line_no: 0,
            editable: false,
            custom: false,
        });
        items.push(HyprBindItem {
            category: "Workspaces".into(),
            title: "Move Window to Workspace".into(),
            command: "Send focused window to workspace 1–10".into(),
            keys: vec![main_mod, "SHIFT".into(), "1..0".into()],
            raw_rule: "SUPER + SHIFT + 1..0 -> move window".into(),
            raw_key: String::new(),
            line_no: 0,
            editable: false,
            custom: false,
        });
    }

    for (title, desc, keys, raw) in [
        (
            "Toggle Settings Sidebar",
            "Expand / collapse NOVA Settings sidebar",
            vec!["Ctrl", "B"],
            "NOVA Settings: Ctrl + B",
        ),
        (
            "Search Settings",
            "Focus NOVA Settings search field",
            vec!["Ctrl", "K"],
            "NOVA Settings: Ctrl + K",
        ),
        (
            "Back / Close Settings",
            "Step back to hub or close window",
            vec!["Escape"],
            "NOVA Settings: Escape",
        ),
    ] {
        items.push(HyprBindItem {
            category: "NOVA".into(),
            title: title.into(),
            command: desc.into(),
            keys: keys.into_iter().map(str::to_string).collect(),
            raw_rule: raw.into(),
            raw_key: String::new(),
            line_no: 0,
            editable: false,
            custom: false,
        });
    }
    items
}

pub fn rebind(
    cfg_path: &Path,
    line_no: usize,
    old_raw_key: &str,
    combo: &str,
) -> Result<String, String> {
    if !cfg_path.is_file() {
        return Err(format!("Config file not found: {}", cfg_path.display()));
    }
    let (mods, key) = normalize_combo(combo)?;
    let txt = fs::read_to_string(cfg_path).map_err(|e| e.to_string())?;
    let mut lines: Vec<String> = txt.split_inclusive('\n').map(str::to_string).collect();
    if line_no < 1 || line_no > lines.len() {
        return Err(format!("Line {line_no} is out of range."));
    }
    let orig = lines[line_no - 1].clone();
    if is_conf_file(cfg_path) {
        let main_mod = extract_conf_var(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let use_var = extract_conf_var(&txt, "mainMod").is_some();
        let (kw, mods_raw, key_raw, dispatcher, params) = parse_conf_bind_line(&orig)
            .ok_or_else(|| format!("Line {line_no} is not a valid bind line."))?;
        if format!("{mods_raw}, {key_raw}") != old_raw_key.trim() {
            return Err("Keybind changed on disk — click Refresh and try again.".to_string());
        }
        let new_parts = format_conf_key_parts(&mods, &key, &main_mod, use_var);
        let tail = if params.is_empty() {
            String::new()
        } else {
            format!(", {params}")
        };
        let eol = if orig.ends_with('\n') { "\n" } else { "" };
        lines[line_no - 1] = format!("{kw} = {new_parts}, {dispatcher}{tail}{eol}");
    } else {
        let main_mod = extract_quoted_local(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let use_var = extract_quoted_local(&txt, "mainMod").is_some();
        let (arg_start, comma_pos, current_raw, _rhs) = split_bind_args(&orig)
            .ok_or_else(|| format!("Line {line_no} is not a valid hl.bind() entry."))?;
        if current_raw != old_raw_key.trim() {
            return Err("Keybind changed on disk — click Refresh and try again.".to_string());
        }
        let new_key = format_lua_key_expr(&mods, &key, &main_mod, use_var);
        lines[line_no - 1] = format!("{}{new_key}{}", &orig[..arg_start], &orig[comma_pos..]);
    }
    safe_write_and_reload(cfg_path, &lines.concat())?;
    let mut pretty = mods;
    pretty.push(key);
    Ok(format!(
        "Rebound to {} & reloaded Hyprland",
        pretty.join(" + ")
    ))
}

pub fn add_bind(cfg_path: &Path, label: &str, combo: &str, cmd: &str) -> Result<String, String> {
    if !cfg_path.is_file() {
        return Err(format!("Config file not found: {}", cfg_path.display()));
    }
    let clean_label = label.replace(['\r', '\n', '\0'], " ").trim().to_string();
    let clean_cmd = cmd.replace(['\r', '\n', '\0'], " ").trim().to_string();
    if clean_label.is_empty() {
        return Err("Enter a label for the shortcut.".to_string());
    }
    if clean_cmd.is_empty() {
        return Err("Enter a command to run.".to_string());
    }
    let (mods, key) = normalize_combo(combo)?;
    let txt = fs::read_to_string(cfg_path).map_err(|e| e.to_string())?;
    let sep = if txt.ends_with("\n\n") {
        ""
    } else if txt.ends_with('\n') {
        "\n"
    } else {
        "\n\n"
    };
    let block = if is_conf_file(cfg_path) {
        let main_mod = extract_conf_var(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let use_var = extract_conf_var(&txt, "mainMod").is_some();
        let kp = format_conf_key_parts(&mods, &key, &main_mod, use_var);
        format!("{sep}{CONF_CUSTOM_MARKER}{clean_label}\nbind = {kp}, exec, {clean_cmd}\n")
    } else {
        let main_mod = extract_quoted_local(&txt, "mainMod").unwrap_or_else(|| "SUPER".to_string());
        let use_var = extract_quoted_local(&txt, "mainMod").is_some();
        let lk = format_lua_key_expr(&mods, &key, &main_mod, use_var);
        let esc = lua_escape_dq(&clean_cmd);
        format!("{sep}{CUSTOM_MARKER}{clean_label}\nhl.bind({lk}, hl.dsp.exec_cmd(\"{esc}\"))\n")
    };
    safe_write_and_reload(cfg_path, &format!("{txt}{block}"))?;
    let mut pretty = mods;
    pretty.push(key);
    Ok(format!(
        "Added '{clean_label}' ({}) & reloaded",
        pretty.join(" + ")
    ))
}

pub fn delete_bind(cfg_path: &Path, line_no: usize, old_raw_key: &str) -> Result<String, String> {
    if !cfg_path.is_file() {
        return Err(format!("Config file not found: {}", cfg_path.display()));
    }
    let txt = fs::read_to_string(cfg_path).map_err(|e| e.to_string())?;
    let mut lines: Vec<String> = txt.split_inclusive('\n').map(str::to_string).collect();
    if line_no < 2 || line_no > lines.len() {
        return Err(format!("Line {line_no} cannot be deleted."));
    }
    let prev = lines[line_no - 2].trim();
    if is_conf_file(cfg_path) {
        if !prev.starts_with(CONF_CUSTOM_MARKER) {
            return Err("Only custom shortcuts added in NOVA Settings can be deleted.".to_string());
        }
        let (_, mr, kr, _, _) = parse_conf_bind_line(&lines[line_no - 1])
            .ok_or_else(|| "Keybind changed on disk — click Refresh and try again.".to_string())?;
        if format!("{mr}, {kr}") != old_raw_key.trim() {
            return Err("Keybind changed on disk — click Refresh and try again.".to_string());
        }
    } else {
        if !prev.starts_with(CUSTOM_MARKER) {
            return Err("Only custom shortcuts added in NOVA Settings can be deleted.".to_string());
        }
        let (_, _, cur_raw, _) = split_bind_args(&lines[line_no - 1])
            .ok_or_else(|| "Keybind changed on disk — click Refresh and try again.".to_string())?;
        if cur_raw != old_raw_key.trim() {
            return Err("Keybind changed on disk — click Refresh and try again.".to_string());
        }
    }
    lines.drain((line_no - 2)..line_no);
    safe_write_and_reload(cfg_path, &lines.concat())?;
    Ok("Deleted custom shortcut & reloaded Hyprland".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_lua_syntax_with_comments_long_strings_and_blocks() {
        let valid = r#"
local mainMod = "SUPER"
local terminal = "kitty"
-- comment with unmatched ( [ {
for i = 1, 9 do
    if i == 1 then
        print("one")
    elseif i == 2 then
        print([[two [nested] ]])
    else
        hl.bind(mainMod .. " + A", hl.dsp.exec_cmd([[bash -c 'echo ok']]))
    end
end
repeat
    local x = 1
until x == 1
"#;
        assert!(validate_lua_syntax(valid).is_ok());
        assert!(validate_lua_syntax("hl.bind(\"SUPER + A\", foo(").is_err());
        assert!(validate_lua_syntax("if true then print(1)").is_err());
        assert!(validate_lua_syntax("local s = \"unterminated").is_err());
        assert!(validate_lua_syntax("end").is_err());
    }

    #[test]
    fn lua_bind_list_rebind_add_delete_roundtrip() {
        let dir = std::env::temp_dir().join(format!("nova-binds-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("hyprland.lua");
        fs::write(
            &path,
            "local mainMod = \"SUPER\"\nlocal terminal = \"kitty\"\nhl.bind(mainMod .. \" + Q\", hl.dsp.exec_cmd(terminal))\n",
        )
        .unwrap();

        let binds = list_binds(&path);
        let term_bind = binds.iter().find(|b| b.title == "Open Terminal").unwrap();
        assert_eq!(term_bind.line_no, 3);
        assert_eq!(term_bind.keys, vec!["SUPER", "Q"]);

        rebind(&path, 3, &term_bind.raw_key, "SUPER+Return").unwrap();
        assert!(fs::read_to_string(&path)
            .unwrap()
            .contains("mainMod .. \" + Return\""));
        assert!(dir.join("hyprland.lua.nova.bak").is_file());

        add_bind(&path, "Quick Calc", "SUPER+ALT+C", "kitty -e python3").unwrap();
        let binds2 = list_binds(&path);
        let custom = binds2.iter().find(|b| b.title == "Quick Calc").unwrap();
        assert!(custom.custom);

        delete_bind(&path, custom.line_no, &custom.raw_key).unwrap();
        assert!(list_binds(&path).iter().all(|b| b.title != "Quick Calc"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn conf_bind_list_and_rebind_roundtrip() {
        let dir = std::env::temp_dir().join(format!("nova-conf-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("hyprland.conf");
        fs::write(
            &path,
            "$mainMod = SUPER\n$terminal = kitty\nbind = $mainMod, Q, killactive\n",
        )
        .unwrap();

        let binds = list_binds(&path);
        let close = binds
            .iter()
            .find(|b| b.title == "Close Active Window")
            .unwrap();
        assert_eq!(close.keys, vec!["SUPER", "Q"]);
        rebind(&path, close.line_no, &close.raw_key, "SUPER+SHIFT+Q").unwrap();
        assert!(fs::read_to_string(&path)
            .unwrap()
            .contains("bind = $mainMod SHIFT, Q, killactive"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn recognizes_native_nova_lock_bind() {
        let (cat, title, _) =
            friendly_meta("qs -c nova ipc call island lock", "", "kitty", "nautilus");
        assert_eq!(cat, "System");
        assert_eq!(title, "Lock Screen");
    }
}
