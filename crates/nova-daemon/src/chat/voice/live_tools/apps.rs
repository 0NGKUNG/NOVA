use super::files::{home_dir, resolve_safe_user_path, to_portable_path};
use super::hypr::{find_target_window, is_safe_hypr_address, run_hypr_dispatch, run_hypr_json};
use super::schema::{LiveFunctionCall, LiveToolOutcome};
use super::system::resolve_project_dir_in_home;
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const MOZLZ4_MAGIC: &[u8; 8] = b"mozLz40\0";
const MAX_MOZLZ4_OUTPUT: usize = 32 * 1024 * 1024;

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

/// Pure-Rust Mozilla `mozLz40\0` block decompressor (zero extra deps, strict bounds checks).
pub fn decompress_mozlz4(input: &[u8]) -> Result<Vec<u8>, String> {
    if input.len() < 12 || &input[..8] != MOZLZ4_MAGIC {
        return Err("Invalid mozLz4 header.".to_string());
    }
    let expected = u32::from_le_bytes([input[8], input[9], input[10], input[11]]) as usize;
    if expected > MAX_MOZLZ4_OUTPUT {
        return Err("mozLz4 payload exceeds 32 MiB safety limit.".to_string());
    }
    let src = &input[12..];
    let mut out = Vec::with_capacity(expected.min(1024 * 1024));
    let mut ip = 0usize;

    while ip < src.len() {
        let token = src[ip];
        ip += 1;

        let mut lit_len = (token >> 4) as usize;
        if lit_len == 15 {
            loop {
                if ip >= src.len() {
                    return Err("Truncated mozLz4 literal length.".to_string());
                }
                let b = src[ip];
                ip += 1;
                lit_len = lit_len
                    .checked_add(b as usize)
                    .ok_or_else(|| "mozLz4 literal length overflow.".to_string())?;
                if b != 255 {
                    break;
                }
            }
        }
        let lit_end = ip
            .checked_add(lit_len)
            .ok_or_else(|| "mozLz4 literal slice overflow.".to_string())?;
        if lit_end > src.len() {
            return Err("Truncated mozLz4 literal bytes.".to_string());
        }
        if out.len().saturating_add(lit_len) > MAX_MOZLZ4_OUTPUT {
            return Err("mozLz4 decompressed data exceeded 32 MiB limit.".to_string());
        }
        out.extend_from_slice(&src[ip..lit_end]);
        ip = lit_end;

        if ip >= src.len() {
            break;
        }
        if ip + 2 > src.len() {
            return Err("Truncated mozLz4 match offset.".to_string());
        }
        let offset = u16::from_le_bytes([src[ip], src[ip + 1]]) as usize;
        ip += 2;
        if offset == 0 || offset > out.len() {
            return Err("Invalid mozLz4 match offset.".to_string());
        }

        let mut match_len = (token & 0x0f) as usize + 4;
        if (token & 0x0f) == 15 {
            loop {
                if ip >= src.len() {
                    return Err("Truncated mozLz4 match length.".to_string());
                }
                let b = src[ip];
                ip += 1;
                match_len = match_len
                    .checked_add(b as usize)
                    .ok_or_else(|| "mozLz4 match length overflow.".to_string())?;
                if b != 255 {
                    break;
                }
            }
        }
        if out.len().saturating_add(match_len) > MAX_MOZLZ4_OUTPUT {
            return Err("mozLz4 decompressed data exceeded 32 MiB limit.".to_string());
        }
        for _ in 0..match_len {
            let idx = out.len() - offset;
            let b = out[idx];
            out.push(b);
        }
    }

    Ok(out)
}

pub fn extract_zen_tabs_from_session(
    session_json: &Value,
    query: Option<&str>,
    limit: usize,
) -> Value {
    let q_lower = query
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_ascii_lowercase);
    let mut tabs = Vec::new();

    if let Some(windows) = session_json.get("windows").and_then(Value::as_array) {
        for (wi, win) in windows.iter().enumerate() {
            let selected_1b = win.get("selected").and_then(Value::as_u64).unwrap_or(0) as usize;
            let Some(tab_arr) = win.get("tabs").and_then(Value::as_array) else {
                continue;
            };
            for (ti, tab) in tab_arr.iter().enumerate() {
                let entries = match tab.get("entries").and_then(Value::as_array) {
                    Some(e) if !e.is_empty() => e,
                    _ => continue,
                };
                let idx_1b = tab
                    .get("index")
                    .and_then(Value::as_u64)
                    .unwrap_or(entries.len() as u64) as usize;
                let entry_idx = idx_1b.saturating_sub(1).min(entries.len() - 1);
                let entry = &entries[entry_idx];
                let url = entry
                    .get("url")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim();
                if url.is_empty() {
                    continue;
                }
                let title: String = entry
                    .get("title")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .chars()
                    .take(100)
                    .collect();
                if let Some(ref q) = q_lower {
                    if !title.to_ascii_lowercase().contains(q)
                        && !url.to_ascii_lowercase().contains(q)
                    {
                        continue;
                    }
                }
                let active = selected_1b > 0 && (ti + 1) == selected_1b;
                let pinned = tab.get("pinned").and_then(Value::as_bool).unwrap_or(false);
                tabs.push((
                    active,
                    pinned,
                    json!({
                        "title": title,
                        "url": url,
                        "active": active,
                        "pinned": pinned,
                        "windowIndex": wi + 1,
                        "tabIndex": ti + 1,
                    }),
                ));
            }
        }
    }

    tabs.sort_by_key(|(active, pinned, _)| (!*active, !*pinned));
    let total = tabs.len();
    let capped: Vec<Value> = tabs.into_iter().take(limit).map(|(_, _, v)| v).collect();
    json!({
        "ok": true,
        "totalTabs": total,
        "count": capped.len(),
        "tabs": capped,
    })
}

fn find_zen_profile_dir() -> Result<PathBuf, String> {
    let home = home_dir()?;
    let roots = [
        home.join(".config/zen"),
        home.join(".zen"),
        home.join(".mozilla/firefox"),
    ];
    let mut best: Option<(PathBuf, u8, std::time::SystemTime)> = None;
    for root in roots {
        if !root.is_dir() {
            continue;
        }
        let Ok(entries) = fs::read_dir(&root) else {
            continue;
        };
        for entry in entries.flatten() {
            let p = entry.path();
            if !p.is_dir() {
                continue;
            }
            let rec = p.join("sessionstore-backups/recovery.jsonlz4");
            let places = p.join("places.sqlite");
            let candidate = if rec.is_file() {
                let m = fs::metadata(&rec)
                    .and_then(|m| m.modified())
                    .unwrap_or(std::time::UNIX_EPOCH);
                Some((p, 2u8, m))
            } else if places.is_file() {
                let m = fs::metadata(&places)
                    .and_then(|m| m.modified())
                    .unwrap_or(std::time::UNIX_EPOCH);
                Some((p, 1u8, m))
            } else {
                None
            };
            if let Some((path, prio, mtime)) = candidate {
                let replace = match &best {
                    None => true,
                    Some((_, bp, bm)) => (prio, mtime) > (*bp, *bm),
                };
                if replace {
                    best = Some((path, prio, mtime));
                }
            }
        }
    }
    best.map(|(p, _, _)| p)
        .ok_or_else(|| "No Zen Browser (or Firefox) profile directory found.".to_string())
}

fn encode_sqlite_uri_path(path: &Path) -> String {
    let raw = path.to_string_lossy();
    let mut out = String::with_capacity(raw.len() + 16);
    for ch in raw.chars() {
        match ch {
            '?' => out.push_str("%3F"),
            '#' => out.push_str("%23"),
            '%' => out.push_str("%25"),
            _ => out.push(ch),
        }
    }
    out
}

fn query_zen_places(db_path: &Path, static_sql: &str) -> Result<Vec<Value>, String> {
    let uri = format!("file:{}?immutable=1", encode_sqlite_uri_path(db_path));
    let out = Command::new("sqlite3")
        .args(["-readonly", "-json", &uri, static_sql])
        .output()
        .map_err(|e| format!("Failed running sqlite3: {e}"))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            "sqlite3 query failed.".to_string()
        } else {
            stderr
        });
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    serde_json::from_str::<Vec<Value>>(trimmed)
        .map_err(|e| format!("Failed parsing sqlite3 JSON output: {e}"))
}

fn percent_encode_query(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            b' ' => out.push('+'),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn is_chromium_family(cls: &str) -> bool {
    let low = cls.to_ascii_lowercase();
    low.contains("chromium")
        || low.contains("chrome")
        || low.contains("brave")
        || low.contains("vivaldi")
        || low.contains("edge")
        || low.contains("opera")
}

fn is_browser_class(cls: &str) -> bool {
    let low = cls.to_ascii_lowercase();
    low.contains("zen")
        || low.contains("firefox")
        || low.contains("librewolf")
        || is_chromium_family(&low)
}

fn browser_launch_binary(preferred: Option<&str>, active_cls: Option<&str>) -> &'static str {
    let pick = preferred
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"))
        .or(active_cls)
        .unwrap_or("")
        .to_ascii_lowercase();
    if pick.contains("chromium") {
        "chromium"
    } else if pick.contains("brave") {
        "brave"
    } else if pick.contains("chrome") {
        "google-chrome-stable"
    } else if pick.contains("vivaldi") {
        "vivaldi"
    } else if pick.contains("firefox") {
        "firefox"
    } else if pick.contains("librewolf") {
        "librewolf"
    } else {
        "zen-browser"
    }
}

pub fn build_browser_switch_tab_lua(
    tab_index: i64,
    addr: &str,
    browser_class: &str,
) -> Result<String, String> {
    if !is_safe_hypr_address(addr) {
        return Err("Invalid Hyprland window address.".to_string());
    }
    if !(1..=9).contains(&tab_index) {
        return Err("tab_index must be between 1 and 9.".to_string());
    }
    let mods = if is_chromium_family(browser_class) {
        "CTRL"
    } else {
        "ALT"
    };
    Ok(format!(
        "hl.dsp.send_shortcut({{ mods = \"{mods}\", key = \"{tab_index}\", window = \"address:{addr}\" }})"
    ))
}

#[cfg(test)]
pub fn build_zen_switch_tab_lua(tab_index: i64, addr: &str) -> Result<String, String> {
    build_browser_switch_tab_lua(tab_index, addr, "zen")
}

pub fn build_zen_shortcut_lua(command: &str, addr: &str) -> Result<String, String> {
    if !is_safe_hypr_address(addr) {
        return Err("Invalid Hyprland window address.".to_string());
    }
    match command.trim().to_ascii_lowercase().as_str() {
        "focus" => Ok(format!("hl.dsp.focus({{ window = \"address:{addr}\" }})")),
        "new_tab" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"t\", window = \"address:{addr}\" }})"
        )),
        "new_window" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"n\", window = \"address:{addr}\" }})"
        )),
        "reopen_tab" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL SHIFT\", key = \"t\", window = \"address:{addr}\" }})"
        )),
        "next_tab" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"Tab\", window = \"address:{addr}\" }})"
        )),
        "prev_tab" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL SHIFT\", key = \"Tab\", window = \"address:{addr}\" }})"
        )),
        "reload" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"r\", window = \"address:{addr}\" }})"
        )),
        "close_tab" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"w\", window = \"address:{addr}\" }})"
        )),
        "address_bar" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"l\", window = \"address:{addr}\" }})"
        )),
        "back" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"ALT\", key = \"Left\", window = \"address:{addr}\" }})"
        )),
        "forward" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"ALT\", key = \"Right\", window = \"address:{addr}\" }})"
        )),
        "find" => Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"CTRL\", key = \"f\", window = \"address:{addr}\" }})"
        )),
        other => Err(format!(
            "Unknown tab command '{other}'. Use focus, new_tab, new_window, reopen_tab, next_tab, prev_tab, reload, close_tab, address_bar, back, forward, or find."
        )),
    }
}

fn find_browser_window_for_shortcut(preferred: Option<&str>) -> Result<(String, String), String> {
    let pref_clean = preferred
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"));
    if let Some(pref) = pref_clean {
        if let Ok(Some(pair)) = find_target_window(Some(pref), None) {
            return Ok(pair);
        }
    }
    if let Ok(active) = run_hypr_json(&["activewindow", "-j"]) {
        let cls = active
            .get("class")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_ascii_lowercase();
        let addr = active.get("address").and_then(Value::as_str).unwrap_or("");
        if is_browser_class(&cls) && is_safe_hypr_address(addr) {
            return Ok((addr.to_string(), cls));
        }
    }
    // Prefer a browser on the currently visible workspace when multiple browsers are open across workspaces.
    if let (Ok(mons_val), Ok(clients_val)) = (
        run_hypr_json(&["monitors", "-j"]),
        run_hypr_json(&["clients", "-j"]),
    ) {
        let visible_ws: Vec<i64> = mons_val
            .as_array()
            .into_iter()
            .flatten()
            .filter(|m| !m.get("disabled").and_then(Value::as_bool).unwrap_or(false))
            .filter_map(|m| {
                m.get("activeWorkspace")
                    .and_then(|w| w.get("id"))
                    .and_then(Value::as_i64)
            })
            .collect();
        let visible_browsers: Vec<(String, String)> = clients_val
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| {
                let ws_id = c
                    .get("workspace")
                    .and_then(|w| w.get("id"))
                    .and_then(Value::as_i64)?;
                if !visible_ws.contains(&ws_id) {
                    return None;
                }
                let cls = c
                    .get("class")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_ascii_lowercase();
                let addr = c.get("address").and_then(Value::as_str).unwrap_or("");
                if is_browser_class(&cls) && is_safe_hypr_address(addr) {
                    Some((addr.to_string(), cls))
                } else {
                    None
                }
            })
            .collect();
        if visible_browsers.len() == 1 {
            return Ok(visible_browsers.into_iter().next().unwrap());
        }
    }
    match find_target_window(Some("browser"), None)? {
        Some(pair) => Ok(pair),
        None => Err("No open browser window found.".to_string()),
    }
}

fn check_zen_only_browser_guard(args: &Value, feature: &str) -> Result<(), String> {
    let browser_arg = args.get("browser").and_then(Value::as_str);
    let browser_hint = browser_arg
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"))
        .map(str::to_string)
        .or_else(|| {
            find_browser_window_for_shortcut(browser_arg)
                .ok()
                .map(|(_, c)| c)
        })
        .unwrap_or_default();
    if is_chromium_family(&browser_hint) {
        return Err(format!(
            "{feature} only supports Zen Browser; active browser '{browser_hint}' does not expose live tabs/history/bookmarks on disk. Use see_screen or the active window title instead."
        ));
    }
    Ok(())
}

fn exec_zen_browser(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    match action.as_str() {
        "list_tabs" => {
            if let Err(e) = check_zen_only_browser_guard(args, "list_tabs") {
                return err_outcome(e.clone(), e);
            }
            let profile = match find_zen_profile_dir() {
                Ok(p) => p,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let rec_path = profile.join("sessionstore-backups/recovery.jsonlz4");
            let raw = match fs::read(&rec_path) {
                Ok(b) => b,
                Err(e) => {
                    return err_outcome(
                        format!("Could not read Zen session file: {e}"),
                        "Failed reading Zen tabs".to_string(),
                    );
                }
            };
            let decoded = match decompress_mozlz4(&raw) {
                Ok(b) => b,
                Err(e) => return err_outcome(e, "Failed decompressing Zen session".to_string()),
            };
            let parsed: Value = match serde_json::from_slice(&decoded) {
                Ok(v) => v,
                Err(e) => {
                    return err_outcome(
                        format!("Invalid Zen session JSON: {e}"),
                        "Failed parsing Zen session".to_string(),
                    );
                }
            };
            let query = args.get("query").and_then(Value::as_str);
            let limit = args
                .get("limit")
                .and_then(Value::as_u64)
                .unwrap_or(30)
                .clamp(1, 50) as usize;
            let mut res = extract_zen_tabs_from_session(&parsed, query, limit);
            let zen_open = find_target_window(Some("zen"), None)
                .map(|o| o.is_some())
                .unwrap_or(false);
            if let Some(obj) = res.as_object_mut() {
                obj.insert("browser".to_string(), json!("zen"));
                obj.insert("zenOpen".to_string(), json!(zen_open));
                if !zen_open {
                    obj.insert(
                        "warning".to_string(),
                        json!("Zen Browser is not currently open; these tabs are from Zen's last saved session."),
                    );
                }
            }
            let count = res["count"].as_u64().unwrap_or(0);
            ok_outcome(res, format!("Listed {count} Zen tab(s)"))
        }
        "search_history" => {
            if let Err(e) = check_zen_only_browser_guard(args, "search_history") {
                return err_outcome(e.clone(), e);
            }
            let profile = match find_zen_profile_dir() {
                Ok(p) => p,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let db_path = profile.join("places.sqlite");
            if !db_path.is_file() {
                let msg = "Zen places.sqlite database not found.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            const HISTORY_SQL: &str = "SELECT title, url, visit_count FROM moz_places WHERE title IS NOT NULL AND url NOT LIKE 'place:%' ORDER BY last_visit_date DESC LIMIT 500;";
            let rows = match query_zen_places(&db_path, HISTORY_SQL) {
                Ok(r) => r,
                Err(e) => return err_outcome(e, "Zen history query failed".to_string()),
            };
            let q_lower = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_ascii_lowercase);
            let limit = args
                .get("limit")
                .and_then(Value::as_u64)
                .unwrap_or(12)
                .clamp(1, 25) as usize;
            let items: Vec<Value> = rows
                .into_iter()
                .filter(|r| {
                    let Some(ref q) = q_lower else {
                        return true;
                    };
                    let t = r
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_ascii_lowercase();
                    let u = r
                        .get("url")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_ascii_lowercase();
                    t.contains(q) || u.contains(q)
                })
                .take(limit)
                .collect();
            let count = items.len();
            ok_outcome(
                json!({ "ok": true, "count": count, "items": items }),
                format!("Found {count} history item(s)"),
            )
        }
        "search_bookmarks" => {
            if let Err(e) = check_zen_only_browser_guard(args, "search_bookmarks") {
                return err_outcome(e.clone(), e);
            }
            let profile = match find_zen_profile_dir() {
                Ok(p) => p,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let db_path = profile.join("places.sqlite");
            if !db_path.is_file() {
                let msg = "Zen places.sqlite database not found.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            const BOOKMARKS_SQL: &str = "SELECT COALESCE(NULLIF(b.title, ''), p.title, '') AS title, p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id WHERE b.type = 1 AND p.url NOT LIKE 'place:%' ORDER BY b.lastModified DESC LIMIT 500;";
            let rows = match query_zen_places(&db_path, BOOKMARKS_SQL) {
                Ok(r) => r,
                Err(e) => return err_outcome(e, "Zen bookmarks query failed".to_string()),
            };
            let q_lower = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_ascii_lowercase);
            let limit = args
                .get("limit")
                .and_then(Value::as_u64)
                .unwrap_or(15)
                .clamp(1, 30) as usize;
            let items: Vec<Value> = rows
                .into_iter()
                .filter(|r| {
                    let Some(ref q) = q_lower else {
                        return true;
                    };
                    let t = r
                        .get("title")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_ascii_lowercase();
                    let u = r
                        .get("url")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_ascii_lowercase();
                    t.contains(q) || u.contains(q)
                })
                .take(limit)
                .collect();
            let count = items.len();
            ok_outcome(
                json!({ "ok": true, "count": count, "bookmarks": items }),
                format!("Found {count} bookmark(s)"),
            )
        }
        "open" => {
            let target = if let Some(raw_path) = args
                .get("path")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                let p = match resolve_safe_user_path(raw_path, true) {
                    Ok(p) => p,
                    Err(e) => return err_outcome(e.clone(), e),
                };
                let ext = p
                    .extension()
                    .and_then(|e| e.to_str())
                    .unwrap_or("")
                    .to_ascii_lowercase();
                if !matches!(
                    ext.as_str(),
                    "pdf" | "html" | "htm" | "svg" | "png" | "jpg" | "jpeg"
                ) {
                    let msg = "Only local PDF/HTML/image files can be opened directly in Zen."
                        .to_string();
                    return err_outcome(msg.clone(), msg);
                }
                p.to_string_lossy().to_string()
            } else if let Some(raw_url) = args
                .get("url")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                let low = raw_url.to_ascii_lowercase();
                if low.starts_with("http://") || low.starts_with("https://") {
                    raw_url.to_string()
                } else if !raw_url.contains("://")
                    && raw_url.contains('.')
                    && !raw_url.contains("..")
                    && !raw_url.chars().any(char::is_whitespace)
                {
                    format!("https://{raw_url}")
                } else {
                    let msg = "URL must start with http:// or https://.".to_string();
                    return err_outcome(msg.clone(), msg);
                }
            } else if let Some(q) = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                format!(
                    "https://www.google.com/search?q={}",
                    percent_encode_query(q)
                )
            } else {
                let msg = "Provide url, query, or path to open in Zen.".to_string();
                return err_outcome(msg.clone(), msg);
            };
            let browser_arg = args.get("browser").and_then(Value::as_str);
            let active_browser = find_browser_window_for_shortcut(browser_arg)
                .ok()
                .map(|(_, c)| c);
            let bin = browser_launch_binary(browser_arg, active_browser.as_deref());
            let mut cmd = Command::new("setsid");
            super::apply_session_env(&mut cmd);
            match cmd
                .arg("-f")
                .arg(bin)
                .arg(&target)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
            {
                Ok(_) => ok_outcome(
                    json!({ "ok": true, "opened": target, "browser": bin }),
                    format!("Opened in {bin}"),
                ),
                Err(e) => err_outcome(
                    format!("Failed launching {bin}: {e}"),
                    "Browser open failed".to_string(),
                ),
            }
        }
        "tab_control" => {
            let cmd = args
                .get("command")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            let has_open_target = ["url", "query", "path"].iter().any(|k| {
                args.get(*k)
                    .and_then(Value::as_str)
                    .is_some_and(|s| !s.trim().is_empty())
            });
            if cmd.eq_ignore_ascii_case("new_tab") && has_open_target {
                let mut open_args = args.clone();
                if let Some(obj) = open_args.as_object_mut() {
                    obj.insert("action".to_string(), json!("open"));
                }
                return exec_zen_browser(&open_args);
            }
            let browser_arg = args.get("browser").and_then(Value::as_str);
            let (addr, label) = match find_browser_window_for_shortcut(browser_arg) {
                Ok(pair) => pair,
                Err(e) => {
                    if cmd.eq_ignore_ascii_case("focus") {
                        let bin = browser_launch_binary(
                            args.get("browser").and_then(Value::as_str),
                            None,
                        );
                        let mut launch = Command::new("setsid");
                        super::apply_session_env(&mut launch);
                        return match launch
                            .arg("-f")
                            .arg(bin)
                            .stdin(Stdio::null())
                            .stdout(Stdio::null())
                            .stderr(Stdio::null())
                            .spawn()
                        {
                            Ok(_) => ok_outcome(
                                json!({ "ok": true, "command": "focus", "launched": true, "browser": bin }),
                                format!("Launched {bin}"),
                            ),
                            Err(le) => err_outcome(
                                format!("Failed launching {bin}: {le}"),
                                "Browser launch failed".to_string(),
                            ),
                        };
                    }
                    return err_outcome(e.clone(), e);
                }
            };
            if cmd.eq_ignore_ascii_case("switch_tab") {
                let idx = args.get("tab_index").and_then(Value::as_i64).unwrap_or(0);
                let focus_expr = format!("hl.dsp.focus({{ window = \"address:{addr}\" }})");
                if let Err(e) = run_hypr_dispatch(&focus_expr) {
                    return err_outcome(e.clone(), "Browser focus failed".to_string());
                }
                return match build_browser_switch_tab_lua(idx, &addr, &label)
                    .and_then(|expr| run_hypr_dispatch(&expr))
                {
                    Ok(()) => ok_outcome(
                        json!({ "ok": true, "command": "switch_tab", "tabIndex": idx, "window": label }),
                        format!("{label}: switched to tab {idx}"),
                    ),
                    Err(e) => err_outcome(e.clone(), "Browser switch_tab failed".to_string()),
                };
            }
            if cmd.eq_ignore_ascii_case("close_tab") {
                let mut indices = normalize_close_tab_indices(
                    args.get("tab_index").and_then(Value::as_i64),
                    args.get("tab_indices").and_then(Value::as_array),
                );
                if !indices.is_empty() {
                    let focus_expr = format!("hl.dsp.focus({{ window = \"address:{addr}\" }})");
                    if let Err(e) = run_hypr_dispatch(&focus_expr) {
                        return err_outcome(e.clone(), "Browser focus failed".to_string());
                    }
                    let mut closed = Vec::new();
                    for idx in indices.drain(..) {
                        if let Err(e) = build_browser_switch_tab_lua(idx, &addr, &label)
                            .and_then(|expr| run_hypr_dispatch(&expr))
                        {
                            return err_outcome(e.clone(), "Browser switch_tab failed".to_string());
                        }
                        std::thread::sleep(std::time::Duration::from_millis(60));
                        if let Err(e) = build_zen_shortcut_lua("close_tab", &addr)
                            .and_then(|expr| run_hypr_dispatch(&expr))
                        {
                            return err_outcome(e.clone(), "Browser close_tab failed".to_string());
                        }
                        closed.push(idx);
                        std::thread::sleep(std::time::Duration::from_millis(60));
                    }
                    let return_to = args
                        .get("return_to_tab")
                        .and_then(Value::as_i64)
                        .filter(|n| (1..=9).contains(n));
                    if let Some(rt) = return_to {
                        let _ = build_browser_switch_tab_lua(rt, &addr, &label)
                            .and_then(|expr| run_hypr_dispatch(&expr));
                    }
                    let summary = if closed.len() == 1 {
                        format!("{label}: closed tab {}", closed[0])
                    } else {
                        let s = closed
                            .iter()
                            .map(|n| n.to_string())
                            .collect::<Vec<_>>()
                            .join(", ");
                        format!("{label}: closed tabs {s}")
                    };
                    return ok_outcome(
                        json!({
                            "ok": true,
                            "command": "close_tab",
                            "closedTabs": closed,
                            "returnToTab": return_to,
                            "window": label
                        }),
                        summary,
                    );
                }
            }
            if args.get("focus").and_then(Value::as_bool).unwrap_or(false)
                && !cmd.eq_ignore_ascii_case("focus")
            {
                let _ =
                    run_hypr_dispatch(&format!("hl.dsp.focus({{ window = \"address:{addr}\" }})"));
            }
            match build_zen_shortcut_lua(cmd, &addr).and_then(|expr| run_hypr_dispatch(&expr)) {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "command": cmd, "window": label }),
                    format!("{label}: {cmd}"),
                ),
                Err(e) => err_outcome(e.clone(), "Browser tab control failed".to_string()),
            }
        }
        other => {
            let msg = format!(
                "Unknown zen_browser action '{other}'. Use list_tabs, search_history, search_bookmarks, open, or tab_control."
            );
            err_outcome(msg.clone(), msg)
        }
    }
}

fn is_safe_player_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

fn format_secs(secs: i64) -> String {
    let s = secs.max(0);
    let m = s / 60;
    let rem = s % 60;
    format!("{m}:{rem:02}")
}

fn mpris_short_name(bus: &str) -> String {
    let trimmed = bus.trim();
    let stripped = trimmed
        .strip_prefix("org.mpris.MediaPlayer2.")
        .unwrap_or(trimmed);
    stripped
        .split(".instance")
        .next()
        .unwrap_or(stripped)
        .to_string()
}

fn mpris_parse_player_entry(
    bus: &str,
    status_json: Option<&Value>,
    meta_json: Option<&Value>,
    pos_json: Option<&Value>,
) -> Value {
    let status = status_json
        .and_then(|v| v.get("data"))
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let meta = meta_json.and_then(|v| v.get("data"));
    let title = meta
        .and_then(|m| m.get("xesam:title"))
        .and_then(|v| v.get("data"))
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let artist = meta
        .and_then(|m| m.get("xesam:artist"))
        .and_then(|v| v.get("data"))
        .map(|d| {
            if let Some(arr) = d.as_array() {
                arr.iter()
                    .filter_map(Value::as_str)
                    .collect::<Vec<_>>()
                    .join(", ")
            } else {
                d.as_str().unwrap_or("").to_string()
            }
        })
        .unwrap_or_default();
    let len_us = meta
        .and_then(|m| m.get("mpris:length"))
        .and_then(|v| v.get("data"))
        .and_then(Value::as_i64);
    let track_id = meta
        .and_then(|m| m.get("mpris:trackid"))
        .and_then(|v| v.get("data"))
        .and_then(Value::as_str)
        .map(str::to_string);
    let pos_us = pos_json.and_then(|v| v.get("data")).and_then(Value::as_i64);
    let pos_secs = pos_us.map(|u| u / 1_000_000);
    let len_secs = len_us.map(|u| u / 1_000_000);
    json!({
        "player": mpris_short_name(bus),
        "bus": bus,
        "status": status,
        "artist": artist,
        "title": title,
        "trackId": track_id,
        "positionSecs": pos_secs,
        "lengthSecs": len_secs,
        "positionText": pos_secs.map(format_secs),
        "lengthText": len_secs.map(format_secs),
        "positionUs": pos_us,
    })
}

fn mpris_list_buses() -> Vec<String> {
    let Ok(out) = Command::new("busctl")
        .args(["--user", "list", "--no-legend"])
        .output()
    else {
        return Vec::new();
    };
    if !out.status.success() {
        return Vec::new();
    }
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .filter_map(|line| line.split_whitespace().next())
        .filter(|name| name.starts_with("org.mpris.MediaPlayer2."))
        .map(str::to_string)
        .collect()
}

fn mpris_get_prop_json(bus: &str, prop: &str) -> Option<Value> {
    let out = Command::new("busctl")
        .args([
            "--user",
            "--json=short",
            "get-property",
            bus,
            "/org/mpris/MediaPlayer2",
            "org.mpris.MediaPlayer2.Player",
            prop,
        ])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    serde_json::from_slice(&out.stdout).ok()
}

fn mpris_select_bus(requested: Option<&str>) -> Result<String, String> {
    let buses = mpris_list_buses();
    if buses.is_empty() {
        return Err("No active MPRIS2 media player found.".to_string());
    }
    if let Some(req) = requested.map(str::trim).filter(|s| !s.is_empty()) {
        let low = req.to_ascii_lowercase();
        if let Some(found) = buses.iter().find(|b| b.to_ascii_lowercase().contains(&low)) {
            return Ok(found.clone());
        }
        return Err(format!("No MPRIS2 media player matching '{req}'."));
    }
    for bus in &buses {
        let status = mpris_get_prop_json(bus, "PlaybackStatus")
            .and_then(|v| v.get("data").and_then(Value::as_str).map(str::to_string));
        if status
            .as_deref()
            .is_some_and(|s| s.eq_ignore_ascii_case("playing"))
        {
            return Ok(bus.clone());
        }
    }
    Ok(buses[0].clone())
}

fn mpris_call_method(bus: &str, method: &str, extra: &[&str]) -> Result<(), String> {
    let mut cmd = Command::new("busctl");
    cmd.args([
        "--user",
        "call",
        bus,
        "/org/mpris/MediaPlayer2",
        "org.mpris.MediaPlayer2.Player",
        method,
    ]);
    if !extra.is_empty() {
        cmd.args(extra);
    }
    let out = cmd
        .output()
        .map_err(|e| format!("Failed running busctl: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(if err.is_empty() {
            format!("busctl {method} failed")
        } else {
            err
        })
    }
}

fn mpris_media_info() -> Result<Value, String> {
    let buses = mpris_list_buses();
    let mut players = Vec::new();
    let mut active_idx: Option<usize> = None;
    for bus in &buses {
        let status = mpris_get_prop_json(bus, "PlaybackStatus");
        let meta = mpris_get_prop_json(bus, "Metadata");
        let pos = mpris_get_prop_json(bus, "Position");
        let entry = mpris_parse_player_entry(bus, status.as_ref(), meta.as_ref(), pos.as_ref());
        let is_playing = entry["status"]
            .as_str()
            .is_some_and(|s| s.eq_ignore_ascii_case("playing"));
        let idx = players.len();
        if is_playing || active_idx.is_none() {
            active_idx = Some(idx);
        }
        players.push(entry);
    }
    let active_player = active_idx
        .map(|i| players[i].clone())
        .unwrap_or(Value::Null);
    Ok(json!({
        "ok": true,
        "count": players.len(),
        "activePlayer": active_player,
        "players": players,
        "backend": "mpris",
    }))
}

pub fn parse_playerctl_metadata(stdout: &str) -> Value {
    let mut players = Vec::new();
    let mut active_idx: Option<usize> = None;

    for line in stdout.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let cols: Vec<&str> = trimmed.split('\t').collect();
        if cols.len() < 4 {
            continue;
        }
        let player = cols[0].trim();
        let status = cols[1].trim();
        let artist = cols[2].trim();
        let title = cols[3].trim();
        let pos_us = cols.get(4).and_then(|v| v.trim().parse::<i64>().ok());
        let len_us = cols.get(5).and_then(|v| v.trim().parse::<i64>().ok());
        let pos_secs = pos_us.map(|u| u / 1_000_000);
        let len_secs = len_us.map(|u| u / 1_000_000);

        let idx = players.len();
        if status.eq_ignore_ascii_case("playing") || active_idx.is_none() {
            active_idx = Some(idx);
        }

        players.push(json!({
            "player": player,
            "status": status,
            "artist": artist,
            "title": title,
            "positionSecs": pos_secs,
            "lengthSecs": len_secs,
            "positionText": pos_secs.map(format_secs),
            "lengthText": len_secs.map(format_secs),
        }));
    }

    let active_player = active_idx
        .map(|i| players[i].clone())
        .unwrap_or(Value::Null);
    json!({
        "ok": true,
        "count": players.len(),
        "activePlayer": active_player,
        "players": players,
    })
}

pub fn build_playerctl_seek_args(
    delta_seconds: Option<i64>,
    position_seconds: Option<i64>,
    player: Option<&str>,
) -> Result<Vec<String>, String> {
    let mut args = Vec::new();
    if let Some(p) = player.map(str::trim).filter(|s| !s.is_empty()) {
        if !is_safe_player_name(p) {
            return Err(format!("Invalid player name '{p}'."));
        }
        args.push("-p".to_string());
        args.push(p.to_string());
    }
    args.push("position".to_string());
    if let Some(pos) = position_seconds {
        if !(0..=86_400).contains(&pos) {
            return Err("position_seconds must be between 0 and 86400.".to_string());
        }
        args.push(pos.to_string());
    } else if let Some(delta) = delta_seconds {
        if !(-3600..=3600).contains(&delta) || delta == 0 {
            return Err("delta_seconds must be non-zero between -3600 and 3600.".to_string());
        }
        if delta > 0 {
            args.push(format!("{delta}+"));
        } else {
            args.push(format!("{}-", delta.abs()));
        }
    } else {
        return Err("Provide delta_seconds or position_seconds.".to_string());
    }
    Ok(args)
}

fn resolve_ide_binary() -> Option<PathBuf> {
    if let Ok(home) = home_dir() {
        for rel in [
            ".local/bin/antigravity-ide",
            "Applications/Antigravity-IDE/antigravity-ide",
            "Applications/Antigravity-x64/antigravity",
        ] {
            let p = home.join(rel);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    for name in ["antigravity-ide", "antigravity", "code"] {
        if let Ok(out) = Command::new("which").arg(name).output() {
            if out.status.success() {
                let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !s.is_empty() {
                    return Some(PathBuf::from(s));
                }
            }
        }
    }
    None
}

fn exec_dev_apps(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    match action.as_str() {
        "open_in_ide" => {
            let target_path = if let Some(raw_path) = args
                .get("path")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                match resolve_safe_user_path(raw_path, true) {
                    Ok(p) => p,
                    Err(e) => return err_outcome(e.clone(), e),
                }
            } else {
                let proj = args.get("project").and_then(Value::as_str);
                match resolve_project_dir_in_home(proj) {
                    Ok(d) => d,
                    Err(e) => return err_outcome(e.clone(), e),
                }
            };
            let target_kind = args
                .get("target")
                .and_then(Value::as_str)
                .unwrap_or("ide")
                .trim()
                .to_ascii_lowercase();
            let portable = to_portable_path(&target_path);
            let label = target_path
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("project")
                .to_string();

            if target_kind == "kitty" {
                let dir = if target_path.is_dir() {
                    target_path.clone()
                } else {
                    target_path
                        .parent()
                        .map(Path::to_path_buf)
                        .unwrap_or_else(|| target_path.clone())
                };
                let mut cmd = Command::new("setsid");
                super::apply_session_env(&mut cmd);
                match cmd
                    .arg("-f")
                    .arg("kitty")
                    .arg("--directory")
                    .arg(&dir)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                {
                    Ok(_) => ok_outcome(
                        json!({ "ok": true, "target": "kitty", "opened": portable }),
                        format!("Opened {label} in Kitty"),
                    ),
                    Err(e) => err_outcome(
                        format!("Failed launching kitty: {e}"),
                        "Kitty launch failed".to_string(),
                    ),
                }
            } else if target_kind == "ide" || target_kind.is_empty() {
                let Some(ide_bin) = resolve_ide_binary() else {
                    let msg = "No Antigravity IDE binary found.".to_string();
                    return err_outcome(msg.clone(), msg);
                };
                let mut cmd = Command::new("setsid");
                super::apply_session_env(&mut cmd);
                match cmd
                    .arg("-f")
                    .arg(&ide_bin)
                    .arg(&target_path)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                {
                    Ok(_) => ok_outcome(
                        json!({ "ok": true, "target": "ide", "opened": portable }),
                        format!("Opened {label} in IDE"),
                    ),
                    Err(e) => err_outcome(
                        format!("Failed launching IDE: {e}"),
                        "IDE launch failed".to_string(),
                    ),
                }
            } else {
                let msg = format!("Unknown target '{target_kind}'. Use 'ide' or 'kitty'.");
                err_outcome(msg.clone(), msg)
            }
        }
        "media_info" => {
            let parsed = match Command::new("playerctl")
                .args([
                    "-a",
                    "metadata",
                    "--format",
                    "{{playerName}}\t{{status}}\t{{artist}}\t{{title}}\t{{position}}\t{{mpris:length}}",
                ])
                .output()
            {
                Ok(o) if o.status.success() => {
                    parse_playerctl_metadata(&String::from_utf8_lossy(&o.stdout))
                }
                _ => match mpris_media_info() {
                    Ok(v) => v,
                    Err(e) => return err_outcome(e, "Media info failed".to_string()),
                },
            };
            let summary = if let Some(title) = parsed["activePlayer"]["title"]
                .as_str()
                .filter(|s| !s.is_empty())
            {
                let status = parsed["activePlayer"]["status"].as_str().unwrap_or("");
                format!("{status}: {title}")
            } else {
                "No active media player".to_string()
            };
            ok_outcome(parsed, summary)
        }
        "media_seek" => {
            let delta = args.get("delta_seconds").and_then(Value::as_i64);
            let pos = args.get("position_seconds").and_then(Value::as_i64);
            let player = args.get("player").and_then(Value::as_str);
            let pctl_args = match build_playerctl_seek_args(delta, pos, player) {
                Ok(a) => a,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let pctl_ok = Command::new("playerctl")
                .args(&pctl_args)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .is_ok_and(|s| s.success());
            if pctl_ok {
                return ok_outcome(
                    json!({ "ok": true, "args": pctl_args, "backend": "playerctl" }),
                    "Seeked media".to_string(),
                );
            }
            let bus = match mpris_select_bus(player) {
                Ok(b) => b,
                Err(e) => return err_outcome(e, "Seek failed".to_string()),
            };
            let seek_res = if let Some(target_secs) = pos {
                let target_us = target_secs * 1_000_000;
                let track_id = mpris_get_prop_json(&bus, "Metadata").and_then(|v| {
                    v.get("data")
                        .and_then(|m| m.get("mpris:trackid"))
                        .and_then(|t| t.get("data"))
                        .and_then(Value::as_str)
                        .map(str::to_string)
                });
                if let Some(tid) = track_id.filter(|s| !s.is_empty()) {
                    let target_str = target_us.to_string();
                    mpris_call_method(&bus, "SetPosition", &["o", &tid, "x", &target_str])
                } else {
                    let cur_us = mpris_get_prop_json(&bus, "Position")
                        .and_then(|v| v.get("data").and_then(Value::as_i64))
                        .unwrap_or(0);
                    let diff_str = (target_us - cur_us).to_string();
                    mpris_call_method(&bus, "Seek", &["x", &diff_str])
                }
            } else if let Some(d_secs) = delta {
                let diff_str = (d_secs * 1_000_000).to_string();
                mpris_call_method(&bus, "Seek", &["x", &diff_str])
            } else {
                Err("Missing seek target.".to_string())
            };
            match seek_res {
                Ok(()) => ok_outcome(
                    json!({ "ok": true, "player": mpris_short_name(&bus), "backend": "mpris" }),
                    "Seeked media".to_string(),
                ),
                Err(e) => err_outcome(e, "Seek failed".to_string()),
            }
        }
        "media_action" => {
            let command = args
                .get("command")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_ascii_lowercase();
            let (pctl_cmd, mpris_method) = match command.as_str() {
                "play_pause" | "toggle" => ("play-pause", "PlayPause"),
                "play" => ("play", "Play"),
                "pause" => ("pause", "Pause"),
                "next" => ("next", "Next"),
                "previous" | "prev" => ("previous", "Previous"),
                other => {
                    let msg = format!(
                        "Unknown media command '{other}'. Use play_pause, play, pause, next, or previous."
                    );
                    return err_outcome(msg.clone(), msg);
                }
            };
            let player_arg = args
                .get("player")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            if let Some(p) = player_arg {
                if !is_safe_player_name(p) {
                    let msg = format!("Invalid player name '{p}'.");
                    return err_outcome(msg.clone(), msg);
                }
            }
            let repeat_count = if matches!(pctl_cmd, "next" | "previous") {
                args.get("count")
                    .and_then(Value::as_i64)
                    .unwrap_or(1)
                    .clamp(1, 10)
            } else {
                1
            };
            let mut backend = "playerctl";
            let mut mpris_bus: Option<String> = None;
            for i in 0..repeat_count {
                let mut cmd = Command::new("playerctl");
                if let Some(p) = player_arg {
                    cmd.args(["-p", p]);
                }
                cmd.arg(pctl_cmd)
                    .stdout(Stdio::null())
                    .stderr(Stdio::null());
                let pctl_ok = cmd.status().is_ok_and(|s| s.success());
                if !pctl_ok {
                    let bus = match mpris_bus.as_deref() {
                        Some(b) => b.to_string(),
                        None => match mpris_select_bus(player_arg) {
                            Ok(b) => {
                                mpris_bus = Some(b.clone());
                                b
                            }
                            Err(e) => return err_outcome(e, "Media command failed".to_string()),
                        },
                    };
                    if let Err(e) = mpris_call_method(&bus, mpris_method, &[]) {
                        return err_outcome(e, "Media command failed".to_string());
                    }
                    backend = "mpris";
                }
                if i + 1 < repeat_count {
                    std::thread::sleep(std::time::Duration::from_millis(220));
                }
            }
            let summary = if repeat_count > 1 {
                format!("Media: {pctl_cmd} x{repeat_count}")
            } else {
                format!("Media: {pctl_cmd}")
            };
            ok_outcome(
                json!({ "ok": true, "command": pctl_cmd, "count": repeat_count, "backend": backend }),
                summary,
            )
        }
        other => {
            let msg = format!(
                "Unknown dev_apps action '{other}'. Use open_in_ide, media_info, media_seek, or media_action."
            );
            err_outcome(msg.clone(), msg)
        }
    }
}

fn normalize_close_tab_indices(single: Option<i64>, multi: Option<&Vec<Value>>) -> Vec<i64> {
    let mut out = Vec::new();
    if let Some(arr) = multi {
        for v in arr {
            if let Some(n) = v.as_i64() {
                if (1..=9).contains(&n) && !out.contains(&n) {
                    out.push(n);
                }
            }
        }
    }
    if let Some(n) = single {
        if (1..=9).contains(&n) && !out.contains(&n) {
            out.push(n);
        }
    }
    // Sort descending so closing higher-numbered tabs never shifts lower indices.
    out.sort_unstable_by(|a, b| b.cmp(a));
    out
}

pub(super) fn exec_apps_tool(call: &LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "zen_browser" => exec_zen_browser(&call.args),
        "dev_apps" => exec_dev_apps(&call.args),
        _ => unreachable!(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_close_tab_indices_descending_unique() {
        let arr = vec![json!(3), json!(4), json!(3), json!(0), json!(10)];
        assert_eq!(
            normalize_close_tab_indices(Some(2), Some(&arr)),
            vec![4, 3, 2]
        );
        assert_eq!(normalize_close_tab_indices(Some(4), None), vec![4]);
        assert!(normalize_close_tab_indices(None, None).is_empty());
    }

    #[test]
    fn parses_mpris_player_entry_and_short_name() {
        assert_eq!(
            mpris_short_name("org.mpris.MediaPlayer2.chromium.instance262597"),
            "chromium"
        );
        assert_eq!(
            mpris_short_name("org.mpris.MediaPlayer2.spotify"),
            "spotify"
        );
        let status = json!({ "type": "s", "data": "Playing" });
        let meta = json!({
            "type": "a{sv}",
            "data": {
                "xesam:title": { "type": "s", "data": "SEVENTH HEAVEN" },
                "xesam:artist": { "type": "as", "data": ["milet"] },
                "mpris:length": { "type": "x", "data": 238000000 },
                "mpris:trackid": { "type": "o", "data": "/org/chromium/Track1" }
            }
        });
        let pos = json!({ "type": "x", "data": 23889469 });
        let entry = mpris_parse_player_entry(
            "org.mpris.MediaPlayer2.chromium.instance262597",
            Some(&status),
            Some(&meta),
            Some(&pos),
        );
        assert_eq!(entry["player"], "chromium");
        assert_eq!(entry["status"], "Playing");
        assert_eq!(entry["title"], "SEVENTH HEAVEN");
        assert_eq!(entry["artist"], "milet");
        assert_eq!(entry["positionSecs"], 23);
        assert_eq!(entry["lengthSecs"], 238);
        assert_eq!(entry["positionText"], "0:23");
        assert_eq!(entry["lengthText"], "3:58");
    }
}
