use super::hypr::{find_target_window, is_safe_hypr_address, run_hypr_dispatch, run_hypr_json};
use super::schema::{LiveFunctionCall, LiveToolOutcome};
use super::screen::{
    capture_fresh_grounding_image, capture_verification_image, find_last_mark,
    last_capture_context, last_capture_region, monitor_logical_region, record_capture_context,
    run_grim_ppm, validate_capture_freshness, CaptureContext, CaptureRegion, GrimTarget,
    ScreenMark,
};
use super::vision_grounder::{compute_ppm_diff_pct, ground_ui_target, GroundedTarget};
use crate::fs_utils::nova_data_dir;
use crate::state::AppCore;
use chrono::Utc;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const MAX_ACTIONS_PER_MINUTE: usize = 25;
const MAX_TYPE_TEXT_CHARS: usize = 500;
const DEFAULT_VERIFY_SETTLE_MS: u64 = 200;
const MAX_VERIFY_SETTLE_MS: u64 = 2000;
const AUDIT_FILE_NAME: &str = "computer_use_audit.jsonl";

pub fn clamp_settle_ms(raw: Option<i64>) -> u64 {
    match raw {
        Some(ms) if ms <= 0 => 0,
        Some(ms) => (ms as u64).min(MAX_VERIFY_SETTLE_MS),
        None => DEFAULT_VERIFY_SETTLE_MS,
    }
}

fn current_region_for_context(ctx: &CaptureContext) -> Option<CaptureRegion> {
    match ctx.target_kind.as_str() {
        "screen" => {
            let mons_val = run_hypr_json(&["monitors", "-j"]).ok()?;
            let mons = mons_val.as_array()?;
            let target = if let Some(ref name) = ctx.monitor_name {
                mons.iter()
                    .find(|m| m.get("name").and_then(Value::as_str) == Some(name.as_str()))
            } else {
                mons.iter()
                    .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
            }?;
            monitor_logical_region(target)
        }
        "window" | "active_window" => {
            let addr = ctx.window_address.as_deref()?;
            let clients_val = run_hypr_json(&["clients", "-j"]).ok()?;
            let win = clients_val
                .as_array()?
                .iter()
                .find(|c| c.get("address").and_then(Value::as_str) == Some(addr))?;
            let at = win.get("at")?.as_array()?;
            let sz = win.get("size")?.as_array()?;
            Some(CaptureRegion {
                origin_x: at.first()?.as_i64()?,
                origin_y: at.get(1)?.as_i64()?,
                width: sz.first()?.as_i64()?,
                height: sz.get(1)?.as_i64()?,
            })
        }
        _ => None,
    }
}

struct ComputerUseGuard {
    armed: bool,
    recent_timestamps: VecDeque<Instant>,
}

impl Default for ComputerUseGuard {
    fn default() -> Self {
        Self {
            armed: true,
            recent_timestamps: VecDeque::new(),
        }
    }
}

fn guard_state() -> &'static Mutex<ComputerUseGuard> {
    static STATE: OnceLock<Mutex<ComputerUseGuard>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(ComputerUseGuard::default()))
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

pub fn is_computer_use_armed() -> bool {
    guard_state().lock().map(|g| g.armed).unwrap_or(false)
}

pub fn set_computer_use_armed(armed: bool, core: Option<&AppCore>) -> usize {
    if let Ok(mut g) = guard_state().lock() {
        g.armed = armed;
    }
    if !armed {
        if let Some(c) = core {
            return c.cancel_local_approvals();
        }
    }
    0
}

fn check_and_record_rate_limit() -> Result<usize, String> {
    let mut g = guard_state()
        .lock()
        .map_err(|_| "Computer Use guard mutex poisoned.".to_string())?;
    let now = Instant::now();
    let window = Duration::from_secs(60);
    while g
        .recent_timestamps
        .front()
        .is_some_and(|t| now.duration_since(*t) > window)
    {
        g.recent_timestamps.pop_front();
    }
    if g.recent_timestamps.len() >= MAX_ACTIONS_PER_MINUTE {
        return Err(format!(
            "Rate limit reached ({MAX_ACTIONS_PER_MINUTE} computer-use actions/minute). Wait briefly or pause."
        ));
    }
    g.recent_timestamps.push_back(now);
    Ok(MAX_ACTIONS_PER_MINUTE - g.recent_timestamps.len())
}

fn rate_limit_remaining() -> usize {
    let Ok(mut g) = guard_state().lock() else {
        return 0;
    };
    let now = Instant::now();
    let window = Duration::from_secs(60);
    while g
        .recent_timestamps
        .front()
        .is_some_and(|t| now.duration_since(*t) > window)
    {
        g.recent_timestamps.pop_front();
    }
    MAX_ACTIONS_PER_MINUTE.saturating_sub(g.recent_timestamps.len())
}

fn command_exists(bin: &str) -> bool {
    Command::new("which")
        .arg(bin)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn current_uid_from_proc() -> Option<String> {
    let status = fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            return rest.split_whitespace().next().map(str::to_string);
        }
    }
    None
}

fn ydotoold_socket_path() -> Option<PathBuf> {
    if let Some(custom) = std::env::var_os("YDOTOOL_SOCKET").filter(|v| !v.is_empty()) {
        return Some(PathBuf::from(custom));
    }
    let uid = current_uid_from_proc()?;
    Some(PathBuf::from(format!("/run/user/{uid}/.ydotool_socket")))
}

fn ydotoold_socket_available() -> bool {
    ydotoold_socket_path().map(|p| p.exists()).unwrap_or(false)
}

fn audit_log_path() -> PathBuf {
    nova_data_dir().join(AUDIT_FILE_NAME)
}

fn append_audit_entry(action: &str, target_class: &str, approved: bool, ok: bool, summary: &str) {
    let path = audit_log_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let entry = json!({
        "ts": Utc::now().to_rfc3339(),
        "action": action,
        "targetClass": target_class,
        "approved": approved,
        "ok": ok,
        "summary": summary,
    });
    if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = writeln!(file, "{entry}");
    }
}

fn read_recent_audit(limit: usize) -> Vec<Value> {
    let path = audit_log_path();
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    raw.lines()
        .rev()
        .take(limit)
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .collect()
}

pub fn computer_use_status_json() -> Value {
    let wl = nova_platform::wayland::probe_wayland_capabilities();
    json!({
        "ok": true,
        "armed": is_computer_use_armed(),
        "rateLimitMaxPerMin": MAX_ACTIONS_PER_MINUTE,
        "rateLimitRemaining": rate_limit_remaining(),
        "backends": {
            "hyprSocket": nova_platform::hyprland_socket::socket_path().is_some(),
            "waylandScreencopy": wl.screencopy,
            "waylandVirtualPointer": wl.virtual_pointer,
            "waylandVirtualKeyboard": wl.virtual_keyboard,
            "wtype": command_exists("wtype"),
            "ydotool": command_exists("ydotool"),
            "ydotooldSocket": ydotoold_socket_available(),
        },
        "recentAudit": read_recent_audit(8),
    })
}

pub fn is_blocked_window_target(class: &str, title: &str) -> bool {
    let cls_l = class.trim().to_ascii_lowercase();
    let title_l = title.trim().to_ascii_lowercase();
    const BLOCKED_CLASSES: &[&str] = &[
        "polkit",
        "pinentry",
        "hyprlock",
        "gcr-prompter",
        "ssh-askpass",
        "kwallet",
        "keepass",
        "bitwarden",
        "1password",
        "seahorse",
    ];
    const BLOCKED_TITLES: &[&str] = &[
        "password",
        "passphrase",
        "authentication required",
        "authenticate",
        "unlock keyring",
        "sudo",
    ];
    BLOCKED_CLASSES.iter().any(|b| cls_l.contains(b))
        || BLOCKED_TITLES.iter().any(|b| title_l.contains(b))
}

pub fn is_terminal_window(class: &str) -> bool {
    let cls_l = class.trim().to_ascii_lowercase();
    const TERMINALS: &[&str] = &[
        "kitty",
        "alacritty",
        "foot",
        "wezterm",
        "konsole",
        "gnome-terminal",
        "xterm",
    ];
    TERMINALS.iter().any(|t| cls_l.contains(t))
}

fn normalize_mods(raw: Option<&str>) -> Result<String, String> {
    let Some(s) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(String::new());
    };
    let mut parts = Vec::new();
    for tok in s.split(|c: char| c.is_whitespace() || c == '+') {
        let t = tok.trim();
        if t.is_empty() {
            continue;
        }
        let norm = match t.to_ascii_uppercase().as_str() {
            "CTRL" | "CONTROL" => "CTRL",
            "SHIFT" => "SHIFT",
            "ALT" | "META" => "ALT",
            "SUPER" | "WIN" | "LOGO" => "SUPER",
            other => {
                return Err(format!(
                    "Invalid modifier '{other}'. Use CTRL, SHIFT, ALT, or SUPER."
                ));
            }
        };
        if !parts.contains(&norm) {
            parts.push(norm);
        }
    }
    Ok(parts.join(" "))
}

pub fn is_destructive_target_label(label: &str) -> bool {
    let low = label.trim().to_ascii_lowercase();
    if low.is_empty() {
        return false;
    }
    const DESTRUCTIVE_KEYWORDS: &[&str] = &[
        "delete",
        "remove",
        "trash",
        "discard",
        "send",
        "submit",
        "post",
        "publish",
        "pay",
        "buy",
        "purchase",
        "checkout",
        "place order",
        "confirm order",
        "logout",
        "log out",
        "sign out",
        "uninstall",
        "format",
        "erase",
        "wipe",
        "reset",
        "shutdown",
        "shut down",
        "reboot",
        "restart",
        "power off",
        "end task",
        "kill",
        "terminate",
        "approve",
        "grant",
        "ลบ",
        "ส่ง",
        "โพสต์",
        "จ่าย",
        "ชำระ",
        "ซื้อ",
        "สั่งซื้อ",
        "ออกจากระบบ",
        "ปิดเครื่อง",
        "รีสตาร์ท",
        "ถอนการติดตั้ง",
    ];
    DESTRUCTIVE_KEYWORDS.iter().any(|kw| low.contains(kw))
}

pub fn classify_computer_use_risk_smart(
    action: &str,
    mods: Option<&str>,
    key: Option<&str>,
    target_class: &str,
    target_label: Option<&str>,
    model_destructive: bool,
    require_click_confirm: bool,
) -> (&'static str, bool, String) {
    if is_terminal_window(target_class) && action != "move_cursor" {
        return (
            "high",
            true,
            format!("Input targets interactive terminal '{target_class}'"),
        );
    }
    match action {
        "move_cursor" | "scroll" => ("low", false, "Pointer movement/scroll".to_string()),
        "hotkey" => {
            let norm_mods = normalize_mods(mods).unwrap_or_default();
            let k = key.unwrap_or("").trim();
            let k_low = k.to_ascii_lowercase();
            let safe_unmod = norm_mods.is_empty()
                && matches!(
                    k_low.as_str(),
                    "tab"
                        | "escape"
                        | "left"
                        | "right"
                        | "up"
                        | "down"
                        | "page_up"
                        | "page_down"
                        | "home"
                        | "end"
                        | "space"
                        | "f5"
                );
            let safe_ctrl = norm_mods == "CTRL" && matches!(k_low.as_str(), "c" | "f" | "l" | "a");
            let safe_alt = norm_mods == "ALT" && matches!(k_low.as_str(), "left" | "right");
            if safe_unmod || safe_ctrl || safe_alt {
                ("low", false, "Safe navigation shortcut".to_string())
            } else {
                (
                    "medium",
                    true,
                    "Confirm keyboard shortcut before sending".to_string(),
                )
            }
        }
        "type_text" => (
            "medium",
            true,
            "Confirm typing text into active window".to_string(),
        ),
        "click" | "double_click" | "right_click" | "middle_click" => {
            if require_click_confirm {
                ("medium", true, "Confirm mouse click action".to_string())
            } else if model_destructive || target_label.is_some_and(is_destructive_target_label) {
                (
                    "high",
                    true,
                    "Confirm potentially destructive click".to_string(),
                )
            } else if target_label.is_none() {
                (
                    "medium",
                    true,
                    "Confirm unlabeled coordinate click".to_string(),
                )
            } else {
                ("low", false, "Safe UI click".to_string())
            }
        }
        _ => ("high", true, "Confirm computer-use action".to_string()),
    }
}

#[allow(dead_code)]
pub fn classify_computer_use_risk(
    action: &str,
    mods: Option<&str>,
    key: Option<&str>,
    target_class: &str,
) -> (&'static str, bool, String) {
    classify_computer_use_risk_smart(action, mods, key, target_class, None, false, true)
}

pub fn build_computer_use_hotkey_lua(
    mods: Option<&str>,
    key: &str,
    address: Option<&str>,
) -> Result<String, String> {
    let norm_mods = normalize_mods(mods)?;
    let clean_key = key.trim();
    if clean_key.is_empty()
        || clean_key.len() > 24
        || !clean_key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_')
    {
        return Err(format!("Invalid key name '{clean_key}'."));
    }
    if let Some(addr) = address {
        if !is_safe_hypr_address(addr) {
            return Err("Invalid Hyprland window address.".to_string());
        }
        Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"{norm_mods}\", key = \"{clean_key}\", window = \"address:{addr}\" }})"
        ))
    } else {
        Ok(format!(
            "hl.dsp.send_shortcut({{ mods = \"{norm_mods}\", key = \"{clean_key}\" }})"
        ))
    }
}

pub fn build_cursor_move_lua(x: i64, y: i64) -> Result<String, String> {
    if !(-10_000..=20_000).contains(&x) || !(-10_000..=20_000).contains(&y) {
        return Err("Cursor coordinates are out of safe bounds (-10000..20000).".to_string());
    }
    Ok(format!("hl.dsp.cursor.move({{ x = {x}, y = {y} }})"))
}

pub fn map_normalized_coords(x: i64, y: i64, region: CaptureRegion) -> Result<(i64, i64), String> {
    if region.width <= 0 || region.height <= 0 {
        return Err("Capture region has invalid dimensions.".to_string());
    }
    if !(-10..=1010).contains(&x) || !(-10..=1010).contains(&y) {
        return Err("Normalized coordinates must be in 0..1000.".to_string());
    }
    let nx = x.clamp(0, 1000) as f64 / 1000.0;
    let ny = y.clamp(0, 1000) as f64 / 1000.0;
    let lx = (region.origin_x + (nx * region.width as f64).round() as i64)
        .clamp(region.origin_x, region.origin_x + region.width - 1);
    let ly = (region.origin_y + (ny * region.height as f64).round() as i64)
        .clamp(region.origin_y, region.origin_y + region.height - 1);
    Ok((lx, ly))
}

pub fn resolve_pointer_coords(
    x: i64,
    y: i64,
    coord_space: Option<&str>,
    last_region: Option<CaptureRegion>,
    fallback_monitor: Option<CaptureRegion>,
) -> Result<(i64, i64, &'static str), String> {
    let mode = coord_space
        .map(str::trim)
        .map(str::to_ascii_lowercase)
        .unwrap_or_default();
    match mode.as_str() {
        "pixels" => Ok((x, y, "pixels")),
        "normalized" => {
            let region = last_region.or(fallback_monitor).ok_or_else(|| {
                "No capture region or monitor available for normalized coordinates.".to_string()
            })?;
            let (lx, ly) = map_normalized_coords(x, y, region)?;
            Ok((lx, ly, "normalized"))
        }
        "" => {
            if (0..=1000).contains(&x) && (0..=1000).contains(&y) {
                if let Some(region) = last_region.or(fallback_monitor) {
                    let (lx, ly) = map_normalized_coords(x, y, region)?;
                    return Ok((lx, ly, "normalized"));
                }
            }
            Ok((x, y, "pixels"))
        }
        other => Err(format!(
            "Unknown coord_space '{other}'. Use 'normalized' or 'pixels'."
        )),
    }
}

fn focused_monitor_logical_region() -> Option<CaptureRegion> {
    let val = run_hypr_json(&["monitors", "-j"]).ok()?;
    let mons = val.as_array()?;
    let target = mons
        .iter()
        .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
        .or_else(|| {
            mons.iter()
                .find(|m| !m.get("disabled").and_then(Value::as_bool).unwrap_or(false))
        })?;
    monitor_logical_region(target)
}

fn move_cursor_and_settle(x: i64, y: i64, for_click: bool) -> Result<(), String> {
    if for_click {
        let pre_x = if x > 0 { x - 1 } else { x + 1 };
        let pre_expr = build_cursor_move_lua(pre_x, y)?;
        run_hypr_dispatch(&pre_expr)?;
        std::thread::sleep(Duration::from_millis(10));
        let final_expr = build_cursor_move_lua(x, y)?;
        run_hypr_dispatch(&final_expr)?;
        std::thread::sleep(Duration::from_millis(25));
        // Best-effort 1px pointer nudge so Hyprland emits genuine wl_pointer.enter/motion/frame
        // events to Chromium, Electron, and QtWayland subsurfaces before clicking.
        if nova_platform::wayland::input::pointer_nudge_1px().is_err() {
            let _ = run_ydotool(&["mousemove".into(), "--".into(), "1".into(), "0".into()]);
            std::thread::sleep(Duration::from_millis(10));
            let _ = run_ydotool(&["mousemove".into(), "--".into(), "-1".into(), "0".into()]);
        }
        std::thread::sleep(Duration::from_millis(25));
    } else {
        let expr = build_cursor_move_lua(x, y)?;
        run_hypr_dispatch(&expr)?;
        std::thread::sleep(Duration::from_millis(25));
    }
    Ok(())
}

pub fn build_ydotool_click_args(action: &str) -> Result<Vec<String>, String> {
    match action {
        "click" => Ok(vec![
            "click".to_string(),
            "--next-delay".to_string(),
            "50".to_string(),
            "0xC0".to_string(),
        ]),
        "double_click" => Ok(vec![
            "click".to_string(),
            "--repeat".to_string(),
            "2".to_string(),
            "--next-delay".to_string(),
            "55".to_string(),
            "0xC0".to_string(),
        ]),
        "right_click" => Ok(vec![
            "click".to_string(),
            "--next-delay".to_string(),
            "50".to_string(),
            "0xC1".to_string(),
        ]),
        "middle_click" => Ok(vec![
            "click".to_string(),
            "--next-delay".to_string(),
            "50".to_string(),
            "0xC2".to_string(),
        ]),
        other => Err(format!("Unknown click action '{other}'.")),
    }
}

pub fn build_ydotool_scroll_args(dx: i64, dy: i64) -> Result<Vec<String>, String> {
    if dx == 0 && dy == 0 {
        return Err("Provide non-zero dx or dy for scroll.".to_string());
    }
    if !(-30..=30).contains(&dx) || !(-30..=30).contains(&dy) {
        return Err("Scroll delta must be between -30 and 30.".to_string());
    }
    Ok(vec![
        "mousemove".to_string(),
        "--wheel".to_string(),
        "--".to_string(),
        dx.to_string(),
        dy.to_string(),
    ])
}

fn run_ydotool(args: &[String]) -> Result<(), String> {
    if !command_exists("ydotool") {
        return Err("ydotool is not installed (sudo pacman -S ydotool).".to_string());
    }
    if !ydotoold_socket_available() {
        return Err(
            "ydotoold is not running. Start it with: systemctl --user enable --now ydotool.service"
                .to_string(),
        );
    }
    let mut cmd = Command::new("ydotool");
    super::apply_session_env(&mut cmd);
    if std::env::var_os("YDOTOOL_SOCKET").is_none_or(|v| v.is_empty()) {
        if let Some(sock) = ydotoold_socket_path() {
            cmd.env("YDOTOOL_SOCKET", sock);
        }
    }
    let out = cmd
        .args(args)
        .output()
        .map_err(|e| format!("Failed running ydotool: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(if stderr.is_empty() {
            "ydotool command failed.".to_string()
        } else {
            stderr
        })
    }
}

fn find_window_at_point(lx: i64, ly: i64) -> Option<(String, String, String)> {
    let mons_val = run_hypr_json(&["monitors", "-j"]).ok()?;
    let active_ws: Vec<i64> = mons_val
        .as_array()?
        .iter()
        .filter(|m| !m.get("disabled").and_then(Value::as_bool).unwrap_or(false))
        .filter_map(|m| {
            m.get("activeWorkspace")
                .and_then(|w| w.get("id"))
                .and_then(Value::as_i64)
        })
        .collect();
    let clients_val = run_hypr_json(&["clients", "-j"]).ok()?;
    let mut best: Option<(bool, String, String, String)> = None;
    for c in clients_val.as_array()? {
        if c.get("hidden").and_then(Value::as_bool).unwrap_or(false) {
            continue;
        }
        let ws_id = c
            .get("workspace")
            .and_then(|w| w.get("id"))
            .and_then(Value::as_i64)?;
        if !active_ws.contains(&ws_id) {
            continue;
        }
        let at = c.get("at")?.as_array()?;
        let sz = c.get("size")?.as_array()?;
        let x = at.first()?.as_i64()?;
        let y = at.get(1)?.as_i64()?;
        let w = sz.first()?.as_i64()?;
        let h = sz.get(1)?.as_i64()?;
        if lx < x || lx >= x + w || ly < y || ly >= y + h {
            continue;
        }
        let addr = c
            .get("address")
            .and_then(Value::as_str)
            .filter(|a| is_safe_hypr_address(a))?
            .to_string();
        let cls = c
            .get("class")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let title = c
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let floating = c.get("floating").and_then(Value::as_bool).unwrap_or(false);
        let replace = match &best {
            None => true,
            Some((bf, _, _, _)) => floating && !*bf,
        };
        if replace {
            best = Some((floating, addr, cls, title));
        }
    }
    best.map(|(_, addr, cls, title)| (addr, cls, title))
}

fn focus_window_at_point(lx: i64, ly: i64) -> Option<(String, String)> {
    let (addr, cls, title) = find_window_at_point(lx, ly)?;
    let active_addr = run_hypr_json(&["activewindow", "-j"])
        .ok()
        .and_then(|w| w.get("address").and_then(Value::as_str).map(str::to_string));
    if active_addr.as_deref() != Some(addr.as_str()) {
        let _ = run_hypr_dispatch(&format!("hl.dsp.focus({{ window = \"address:{addr}\" }})"));
        std::thread::sleep(Duration::from_millis(40));
    }
    Some((cls, title))
}

fn active_window_title_and_monitor() -> (String, Option<String>) {
    let title = run_hypr_json(&["activewindow", "-j"])
        .ok()
        .and_then(|w| w.get("title").and_then(Value::as_str).map(str::to_string))
        .unwrap_or_default();
    let mon = run_hypr_json(&["monitors", "-j"]).ok().and_then(|mv| {
        mv.as_array().and_then(|arr| {
            arr.iter()
                .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
                .or_else(|| arr.first())
                .and_then(|m| m.get("name").and_then(Value::as_str).map(str::to_string))
        })
    });
    (title, mon)
}

fn run_pointer_click(action: &str) -> Result<&'static str, String> {
    use nova_platform::wayland::input::{pointer_click, PointerButton};
    let (btn, repeat, hold_ms, inter_ms) = match action {
        "click" => (PointerButton::Left, 1, 50, 0),
        "double_click" => (PointerButton::Left, 2, 50, 55),
        "right_click" => (PointerButton::Right, 1, 50, 0),
        "middle_click" => (PointerButton::Middle, 1, 50, 0),
        other => return Err(format!("Unknown click action '{other}'.")),
    };
    if pointer_click(btn, repeat, hold_ms, inter_ms).is_ok() {
        return Ok("wayland-virtual-pointer");
    }
    let args_vec = build_ydotool_click_args(action)?;
    run_ydotool(&args_vec)?;
    Ok("ydotool")
}

fn run_pointer_scroll(dx: i64, dy: i64) -> Result<&'static str, String> {
    if nova_platform::wayland::input::pointer_scroll(dx, dy).is_ok() {
        return Ok("wayland-virtual-pointer");
    }
    let args_vec = build_ydotool_scroll_args(dx, dy)?;
    run_ydotool(&args_vec)?;
    Ok("ydotool")
}

fn run_type_text(
    text: &str,
    target_class: &str,
    addr: Option<&str>,
) -> Result<&'static str, String> {
    if text.is_ascii() {
        if nova_platform::wayland::input::keyboard_type_ascii(text).is_ok() {
            return Ok("wayland-virtual-keyboard");
        }
        if command_exists("wtype") {
            let mut cmd = Command::new("wtype");
            super::apply_session_env(&mut cmd);
            let out = cmd
                .arg("--")
                .arg(text)
                .output()
                .map_err(|e| format!("Failed running wtype: {e}"))?;
            if out.status.success() {
                return Ok("wtype");
            }
        }
    }
    // Fallback (and primary path for Thai / non-ASCII): wl-copy + paste shortcut
    let mut copy_cmd = Command::new("wl-copy");
    super::apply_session_env(&mut copy_cmd);
    let mut copy_child = copy_cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("wtype unavailable and wl-copy failed: {e}"))?;
    if let Some(mut stdin) = copy_child.stdin.take() {
        let _ = stdin.write_all(text.as_bytes());
    }
    let status = copy_child
        .wait()
        .map_err(|e| format!("wl-copy wait failed: {e}"))?;
    if !status.success() {
        return Err("wl-copy failed while pasting text.".to_string());
    }
    std::thread::sleep(Duration::from_millis(25));
    let mods = if is_terminal_window(target_class) {
        "CTRL SHIFT"
    } else {
        "CTRL"
    };
    let expr = build_computer_use_hotkey_lua(Some(mods), "v", addr)?;
    run_hypr_dispatch(&expr)?;
    Ok("wl-copy+paste")
}

fn inspect_target_window(args: &Value) -> Result<(Option<String>, String, String), String> {
    if let Some(addr) = args
        .get("address")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        if !is_safe_hypr_address(addr) {
            return Err("Invalid Hyprland window address.".to_string());
        }
        let clients = run_hypr_json(&["clients", "-j"])?;
        if let Some(win) = clients.as_array().and_then(|arr| {
            arr.iter()
                .find(|c| c.get("address").and_then(Value::as_str) == Some(addr))
        }) {
            let cls = win
                .get("class")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let title = win
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            return Ok((Some(addr.to_string()), cls, title));
        }
        return Ok((Some(addr.to_string()), String::new(), String::new()));
    }
    if let Some(app) = args
        .get("app")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let target = find_target_window(Some(app), None)?;
        if let Some((addr, label)) = target {
            let clients = run_hypr_json(&["clients", "-j"])?;
            let (cls, title) = clients
                .as_array()
                .and_then(|arr| {
                    arr.iter()
                        .find(|c| c.get("address").and_then(Value::as_str) == Some(&addr))
                })
                .map(|w| {
                    (
                        w.get("class")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_string(),
                        w.get("title")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_string(),
                    )
                })
                .unwrap_or((label, String::new()));
            return Ok((Some(addr), cls, title));
        }
    }
    if let Ok(active) = run_hypr_json(&["activewindow", "-j"]) {
        let addr = active
            .get("address")
            .and_then(Value::as_str)
            .filter(|a| is_safe_hypr_address(a))
            .map(str::to_string);
        let cls = active
            .get("class")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let title = active
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        return Ok((addr, cls, title));
    }
    Ok((None, String::new(), String::new()))
}

fn preview_for_approval(text: &str) -> String {
    let clean: String = text
        .chars()
        .take(48)
        .map(|c| if c == '\n' || c == '\r' { ' ' } else { c })
        .collect();
    if text.chars().count() > 48 {
        format!("{clean}…")
    } else {
        clean
    }
}

pub(super) fn exec_computer_use(core: &AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
    let action = call
        .args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    match action.as_str() {
        "status" => {
            let st = computer_use_status_json();
            let armed = st["armed"].as_bool().unwrap_or(false);
            return ok_outcome(
                st,
                if armed {
                    "Computer Use: armed".to_string()
                } else {
                    "Computer Use: paused".to_string()
                },
            );
        }
        "pause" => {
            let cancelled = set_computer_use_armed(false, Some(core));
            append_audit_entry("pause", "", false, true, "Kill switch activated");
            return ok_outcome(
                json!({ "ok": true, "armed": false, "cancelledApprovals": cancelled }),
                "Computer Use paused".to_string(),
            );
        }
        "resume" => {
            set_computer_use_armed(true, None);
            append_audit_entry("resume", "", false, true, "Resumed");
            return ok_outcome(
                json!({ "ok": true, "armed": true }),
                "Computer Use resumed".to_string(),
            );
        }
        "move_cursor" | "click" | "double_click" | "right_click" | "middle_click" | "scroll"
        | "hotkey" | "type_text" => {}
        other => {
            let msg = format!(
                "Unknown computer_use action '{other}'. Use status, pause, resume, move_cursor, click, double_click, right_click, middle_click, scroll, hotkey, or type_text."
            );
            return err_outcome(msg.clone(), msg);
        }
    }

    if !is_computer_use_armed() {
        let msg = "Computer Use is paused. Resume it first with computer_use(action='resume')."
            .to_string();
        return err_outcome(msg.clone(), msg);
    }

    let (target_addr, target_class, target_title) = match inspect_target_window(&call.args) {
        Ok(res) => res,
        Err(e) => return err_outcome(e.clone(), e),
    };

    if is_blocked_window_target(&target_class, &target_title) {
        let msg = format!("Blocked computer-use input on sensitive window '{target_class}'.");
        append_audit_entry(&action, &target_class, false, false, "blocked-sensitive");
        return err_outcome(msg.clone(), msg);
    }

    let mods_arg = call.args.get("mods").and_then(Value::as_str);
    let key_arg = call.args.get("key").and_then(Value::as_str);
    let coord_space_arg = call.args.get("coord_space").and_then(Value::as_str);
    let verify = call
        .args
        .get("verify")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let verify_grid = call
        .args
        .get("grid")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let settle_ms = clamp_settle_ms(call.args.get("settle_ms").and_then(Value::as_i64));
    let confirmed = call
        .args
        .get("confirm")
        .and_then(Value::as_bool)
        .unwrap_or(false);

    // Capture context used both for stale-region guard and post-action verification.
    let mut capture_ctx = last_capture_context();
    let mut target_class = target_class;
    let target_desc = call
        .args
        .get("target")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let element_id_arg = call
        .args
        .get("element_id")
        .and_then(Value::as_u64)
        .map(|v| v as u32);
    let mut resolved_mark: Option<ScreenMark> = None;
    let mut grounded_info: Option<GroundedTarget> = None;

    // Resolve pointer coordinates: (1) semantic vision target -> (2) AT-SPI mark ID -> (3) raw x,y.
    let raw_xy = match (
        call.args.get("x").and_then(Value::as_i64),
        call.args.get("y").and_then(Value::as_i64),
    ) {
        (Some(rx), Some(ry)) => Some((rx, ry)),
        _ => None,
    };
    let explicit_target_window = call
        .args
        .get("address")
        .and_then(Value::as_str)
        .is_some_and(|s| !s.trim().is_empty())
        || call
            .args
            .get("app")
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty());

    let resolved_xy: Option<(i64, i64, &'static str)> = if matches!(
        action.as_str(),
        "move_cursor" | "click" | "double_click" | "right_click" | "middle_click" | "scroll"
    ) {
        if let Some(desc) = target_desc {
            // Focus explicit target window before capturing if requested.
            let mut win_region = None;
            if explicit_target_window {
                if let Some(ref addr) = target_addr {
                    let _ = run_hypr_dispatch(&format!(
                        "hl.dsp.focus({{ window = \"address:{addr}\" }})"
                    ));
                    std::thread::sleep(Duration::from_millis(60));
                    win_region = current_region_for_context(&CaptureContext {
                        region: CaptureRegion {
                            origin_x: 0,
                            origin_y: 0,
                            width: 1,
                            height: 1,
                        },
                        target_kind: "window".to_string(),
                        monitor_name: None,
                        window_address: Some(addr.clone()),
                        marks: Vec::new(),
                    });
                }
            }
            let (jpeg, reg, mon_name) = match capture_fresh_grounding_image(None, win_region) {
                Ok(res) => res,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let grounded = match ground_ui_target(&jpeg, reg, desc, &target_class, &target_title) {
                Ok(g) => g,
                Err(e) => return err_outcome(e.clone(), e),
            };
            if !grounded.found {
                append_audit_entry(&action, &target_class, false, false, "target-not-found");
                return LiveToolOutcome {
                    response: json!({
                        "ok": false,
                        "found": false,
                        "target": desc,
                        "reason": grounded.reason,
                        "visionModel": grounded.model,
                        "error": format!("Could not find '{desc}' on screen: {}", grounded.reason),
                    }),
                    post_action: None,
                    summary: format!("Target not found: {desc}"),
                    inline_image: None,
                };
            }
            let new_ctx = CaptureContext {
                region: reg,
                target_kind: if win_region.is_some() {
                    "window".to_string()
                } else {
                    "screen".to_string()
                },
                monitor_name: mon_name,
                window_address: if win_region.is_some() {
                    target_addr.clone()
                } else {
                    None
                },
                marks: Vec::new(),
            };
            record_capture_context(new_ctx.clone());
            capture_ctx = Some(new_ctx);
            let coords = (grounded.logical_x, grounded.logical_y, "vision");
            grounded_info = Some(grounded);
            Some(coords)
        } else if let (Some(eid), None) = (element_id_arg, raw_xy) {
            let Some(mark) = find_last_mark(eid) else {
                let msg = format!(
                    "Element #{eid} not found in last capture. Call see_screen(marks=true) first."
                );
                return err_outcome(msg.clone(), msg);
            };
            if let Some(ref ctx) = capture_ctx {
                let cur_reg = current_region_for_context(ctx);
                let cur_addr = run_hypr_json(&["activewindow", "-j"])
                    .ok()
                    .and_then(|w| w.get("address").and_then(Value::as_str).map(str::to_string));
                if let Err(stale_msg) =
                    validate_capture_freshness(ctx, cur_addr.as_deref(), cur_reg)
                {
                    append_audit_entry(&action, &target_class, false, false, "stale-capture");
                    return LiveToolOutcome {
                        response: json!({
                            "ok": false,
                            "staleCapture": true,
                            "error": stale_msg,
                        }),
                        post_action: None,
                        summary: "Stale capture — re-run see_screen".to_string(),
                        inline_image: None,
                    };
                }
            }
            let (cx, cy) = mark.center();
            resolved_mark = Some(mark);
            Some((cx, cy, "element"))
        } else if let Some((rx, ry)) = raw_xy {
            let last_reg = capture_ctx
                .as_ref()
                .map(|c| c.region)
                .or_else(last_capture_region);
            let fallback_mon = if last_reg.is_none() {
                focused_monitor_logical_region()
            } else {
                None
            };
            let (lx, ly, space) =
                match resolve_pointer_coords(rx, ry, coord_space_arg, last_reg, fallback_mon) {
                    Ok(res) => res,
                    Err(e) => return err_outcome(e.clone(), e),
                };
            if space == "normalized" {
                if let Some(ref ctx) = capture_ctx {
                    let cur_reg = current_region_for_context(ctx);
                    let cur_addr = run_hypr_json(&["activewindow", "-j"])
                        .ok()
                        .and_then(|w| w.get("address").and_then(Value::as_str).map(str::to_string));
                    if let Err(stale_msg) =
                        validate_capture_freshness(ctx, cur_addr.as_deref(), cur_reg)
                    {
                        append_audit_entry(&action, &target_class, false, false, "stale-capture");
                        return LiveToolOutcome {
                            response: json!({
                                "ok": false,
                                "staleCapture": true,
                                "error": stale_msg,
                            }),
                            post_action: None,
                            summary: "Stale capture — re-run see_screen".to_string(),
                            inline_image: None,
                        };
                    }
                }
            }
            Some((lx, ly, space))
        } else {
            None
        }
    } else {
        None
    };

    // Block sensitive windows even when resolved by coordinates/vision onto another window.
    if let Some((lx, ly, _)) = resolved_xy {
        if let Some((_, under_cls, under_title)) = find_window_at_point(lx, ly) {
            if is_blocked_window_target(&under_cls, &under_title) {
                let msg = format!("Blocked computer-use input on sensitive window '{under_cls}'.");
                append_audit_entry(&action, &under_cls, false, false, "blocked-sensitive");
                return err_outcome(msg.clone(), msg);
            }
            if !under_cls.is_empty() {
                target_class = under_cls;
            }
        }
    }

    // Pre-validate action arguments before requesting voice confirmation or counting rate limit.
    let approval_cmd_label = match action.as_str() {
        "move_cursor" => {
            let Some((lx, ly, space)) = resolved_xy else {
                let msg =
                    "Provide target or integer x and y coordinates for move_cursor.".to_string();
                return err_outcome(msg.clone(), msg);
            };
            if let Err(e) = build_cursor_move_lua(lx, ly) {
                return err_outcome(e.clone(), e);
            }
            format!("move_cursor ({lx}, {ly} {space})")
        }
        "click" | "double_click" | "right_click" | "middle_click" => {
            if let Some(ref g) = grounded_info {
                let (lx, ly, _) = resolved_xy.unwrap_or((0, 0, "vision"));
                if let Err(e) = build_cursor_move_lua(lx, ly) {
                    return err_outcome(e.clone(), e);
                }
                let shown = if g.label.is_empty() {
                    target_desc.unwrap_or("target")
                } else {
                    g.label.as_str()
                };
                format!("{action} \"{shown}\" ({lx}, {ly}) in {target_class}")
            } else if let Some(ref m) = resolved_mark {
                let (lx, ly, _) = resolved_xy.unwrap_or((0, 0, "element"));
                if let Err(e) = build_cursor_move_lua(lx, ly) {
                    return err_outcome(e.clone(), e);
                }
                if m.name.is_empty() {
                    format!("{action} element #{} ({}) in {target_class}", m.id, m.role)
                } else {
                    format!(
                        "{action} element #{} \"{}\" in {target_class}",
                        m.id, m.name
                    )
                }
            } else if let Some((lx, ly, space)) = resolved_xy {
                if let Err(e) = build_cursor_move_lua(lx, ly) {
                    return err_outcome(e.clone(), e);
                }
                format!("{action} ({lx}, {ly} {space}) in {target_class}")
            } else {
                format!("{action} at cursor in {target_class}")
            }
        }
        "scroll" => {
            let dx = call
                .args
                .get("dx")
                .and_then(Value::as_i64)
                .unwrap_or(0)
                .clamp(-30, 30);
            let dy = call
                .args
                .get("dy")
                .and_then(Value::as_i64)
                .unwrap_or(0)
                .clamp(-30, 30);
            if let Err(e) = build_ydotool_scroll_args(dx, dy) {
                return err_outcome(e.clone(), e);
            }
            format!("scroll ({dx}, {dy})")
        }
        "hotkey" => {
            let k = key_arg.unwrap_or("");
            if let Err(e) = build_computer_use_hotkey_lua(mods_arg, k, target_addr.as_deref()) {
                return err_outcome(e.clone(), e);
            }
            let norm_m = normalize_mods(mods_arg).unwrap_or_default();
            if norm_m.is_empty() {
                format!("hotkey {k} in {target_class}")
            } else {
                format!("hotkey {norm_m}+{k} in {target_class}")
            }
        }
        "type_text" => {
            let text = call.args.get("text").and_then(Value::as_str).unwrap_or("");
            if text.is_empty() {
                let msg = "Text cannot be empty for type_text.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            if text.chars().count() > MAX_TYPE_TEXT_CHARS {
                let msg = format!("type_text exceeds {MAX_TYPE_TEXT_CHARS} character limit.");
                return err_outcome(msg.clone(), msg);
            }
            if text.chars().any(|c| c == '\0' || c == '\x1b') {
                let msg = "type_text rejects NUL and ESC control bytes.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            format!(
                "type ({} chars) into {target_class}: \"{}\"",
                text.chars().count(),
                preview_for_approval(text)
            )
        }
        _ => unreachable!(),
    };

    // Classify risk BEFORE rate limit so asking verbal voice confirmation does not burn a slot.
    let require_click_confirm =
        crate::chat::pool::load_voice_runtime_config().require_click_confirm;
    let label_for_risk = grounded_info
        .as_ref()
        .map(|g| g.label.as_str())
        .filter(|s| !s.is_empty())
        .or(target_desc);
    let model_destructive = grounded_info.as_ref().is_some_and(|g| g.destructive);
    let (risk_level, needs_approval, reason) = classify_computer_use_risk_smart(
        &action,
        mods_arg,
        key_arg,
        &target_class,
        label_for_risk,
        model_destructive,
        require_click_confirm,
    );
    let approved = !needs_approval || confirmed;
    if needs_approval && !confirmed {
        append_audit_entry(
            &action,
            &target_class,
            false,
            false,
            "awaiting-voice-confirm",
        );
        return LiveToolOutcome {
            response: json!({
                "ok": false,
                "requiresConfirmation": true,
                "riskLevel": risk_level,
                "pendingAction": approval_cmd_label,
                "reason": reason,
                "error": "Ask the user verbally in 1 short sentence to approve or deny this action, then call computer_use again with confirm=true ONLY if they approve."
            }),
            post_action: None,
            summary: format!("Awaiting voice confirm: {action}"),
            inline_image: None,
        };
    }

    if let Err(e) = check_and_record_rate_limit() {
        append_audit_entry(&action, &target_class, false, false, "rate-limited");
        return err_outcome(e.clone(), e);
    }

    // Focus explicit target window if requested before pointer/typing actions.
    if matches!(
        action.as_str(),
        "click" | "double_click" | "right_click" | "middle_click" | "scroll" | "type_text"
    ) && explicit_target_window
    {
        if let Some(ref addr) = target_addr {
            let _ = run_hypr_dispatch(&format!("hl.dsp.focus({{ window = \"address:{addr}\" }})"));
            std::thread::sleep(Duration::from_millis(25));
        }
    }

    // Track lightweight visual/title state around clicks to report honestly if a click missed.
    let is_click_action = matches!(action.as_str(), "click" | "double_click" | "right_click");
    let (before_title, active_mon_name) = if is_click_action {
        active_window_title_and_monitor()
    } else {
        (String::new(), None)
    };
    let before_ppm = if is_click_action {
        active_mon_name
            .as_deref()
            .and_then(|m| run_grim_ppm(&GrimTarget::Output(m.to_string()), "0.1").ok())
    } else {
        None
    };

    let exec_res: Result<(Value, String), String> = match action.as_str() {
        "move_cursor" => {
            let (lx, ly, space) = resolved_xy.unwrap_or((0, 0, "pixels"));
            build_cursor_move_lua(lx, ly)
                .and_then(|expr| run_hypr_dispatch(&expr))
                .map(|_| {
                    (
                        json!({ "ok": true, "action": "move_cursor", "logicalX": lx, "logicalY": ly, "coordSpace": space }),
                        format!("Moved cursor to ({lx}, {ly})"),
                    )
                })
        }
        "click" | "double_click" | "right_click" | "middle_click" => {
            if let Some((lx, ly, _)) = resolved_xy {
                focus_window_at_point(lx, ly);
            }
            let maybe_move = if let Some((lx, ly, _)) = resolved_xy {
                move_cursor_and_settle(lx, ly, true)
            } else {
                Ok(())
            };
            maybe_move
                .and_then(|_| run_pointer_click(&action))
                .map(|backend| {
                    let (lx, ly, space) = resolved_xy
                        .map(|(x, y, s)| (Some(x), Some(y), Some(s)))
                        .unwrap_or((None, None, None));
                    (
                        json!({
                            "ok": true,
                            "action": action,
                            "backend": backend,
                            "window": target_class,
                            "logicalX": lx,
                            "logicalY": ly,
                            "coordSpace": space,
                        }),
                        if let (Some(x), Some(y)) = (lx, ly) {
                            format!("{action} ({x}, {y}) in {target_class}")
                        } else {
                            format!("{action} ({target_class})")
                        },
                    )
                })
        }
        "scroll" => {
            let dx = call
                .args
                .get("dx")
                .and_then(Value::as_i64)
                .unwrap_or(0)
                .clamp(-30, 30);
            let dy = call
                .args
                .get("dy")
                .and_then(Value::as_i64)
                .unwrap_or(0)
                .clamp(-30, 30);
            let maybe_move = if let Some((lx, ly, _)) = resolved_xy {
                move_cursor_and_settle(lx, ly, false)
            } else if let Some((sx, sy)) =
                run_hypr_json(&["activewindow", "-j"]).ok().and_then(|w| {
                    let at = w.get("at")?.as_array()?;
                    let sz = w.get("size")?.as_array()?;
                    let x = at.first()?.as_i64()?;
                    let y = at.get(1)?.as_i64()?;
                    let ww = sz.first()?.as_i64()?;
                    let wh = sz.get(1)?.as_i64()?;
                    if ww <= 0 || wh <= 0 {
                        return None;
                    }
                    // Default to center-right (60% X, 50% Y) so scrolling hits main content, not left sidebars.
                    Some((x + (ww * 60) / 100, y + wh / 2))
                })
            {
                move_cursor_and_settle(sx, sy, false)
            } else {
                Ok(())
            };
            maybe_move
                .and_then(|_| run_pointer_scroll(dx, dy))
                .map(|backend| {
                    (
                        json!({ "ok": true, "action": "scroll", "backend": backend, "dx": dx, "dy": dy }),
                        format!("Scrolled ({dx}, {dy})"),
                    )
                })
        }
        "hotkey" => {
            let k = key_arg.unwrap_or("");
            build_computer_use_hotkey_lua(mods_arg, k, target_addr.as_deref())
                .and_then(|expr| run_hypr_dispatch(&expr))
                .map(|_| {
                    (
                        json!({ "ok": true, "action": "hotkey", "window": target_class }),
                        approval_cmd_label.clone(),
                    )
                })
        }
        "type_text" => {
            let text = call.args.get("text").and_then(Value::as_str).unwrap_or("");
            let char_count = text.chars().count();
            run_type_text(text, &target_class, target_addr.as_deref()).map(|backend| {
                (
                    json!({ "ok": true, "action": "type_text", "chars": char_count, "backend": backend, "window": target_class }),
                    format!("Typed {char_count} char(s) via {backend}"),
                )
            })
        }
        _ => unreachable!(),
    };

    match exec_res {
        Ok((mut resp, mut summary)) => {
            // Never log raw typed text into audit log
            let audit_summary = if action == "type_text" {
                summary.clone()
            } else {
                approval_cmd_label
            };
            let mut inline_image = None;
            if let Some(ref g) = grounded_info {
                if let Some(obj) = resp.as_object_mut() {
                    obj.insert("clickedLabel".to_string(), json!(g.label));
                    obj.insert("clickedAt".to_string(), json!([g.logical_x, g.logical_y]));
                    obj.insert("zoomed".to_string(), json!(g.zoomed));
                    obj.insert("visionModel".to_string(), json!(g.model));
                }
            }
            if let Some(ref m) = resolved_mark {
                if let Some(obj) = resp.as_object_mut() {
                    obj.insert("elementId".to_string(), json!(m.id));
                    obj.insert("elementName".to_string(), json!(m.name));
                    obj.insert("elementRole".to_string(), json!(m.role));
                }
            }
            if is_click_action {
                let wait_ms = if verify { settle_ms.max(120) } else { 350 };
                if wait_ms > 0 {
                    std::thread::sleep(Duration::from_millis(wait_ms));
                }
                let (after_title, _) = active_window_title_and_monitor();
                let title_changed = !before_title.is_empty() && before_title != after_title;
                let after_ppm = active_mon_name
                    .as_deref()
                    .and_then(|m| run_grim_ppm(&GrimTarget::Output(m.to_string()), "0.1").ok());
                let visual_diff_pct = match (before_ppm.as_deref(), after_ppm.as_deref()) {
                    (Some(b), Some(a)) => {
                        compute_ppm_diff_pct(b, a).map(|d| (d * 100.0).round() / 100.0)
                    }
                    _ => None,
                };
                let screen_changed = title_changed || visual_diff_pct.is_some_and(|d| d >= 0.35);
                if let Some(obj) = resp.as_object_mut() {
                    obj.insert("screenChanged".to_string(), json!(screen_changed));
                    obj.insert("titleChanged".to_string(), json!(title_changed));
                    obj.insert("visualDiffPct".to_string(), json!(visual_diff_pct));
                    obj.insert("afterTitle".to_string(), json!(after_title));
                    if !screen_changed {
                        obj.insert(
                            "warning".to_string(),
                            json!("Screen did not change after clicking. The click may have missed or hit a non-clickable area. Do NOT claim success — tell the user honestly or retry with a clearer target."),
                        );
                    }
                }
                if !screen_changed {
                    summary = format!("{summary} (no screen change)");
                }
            }
            if verify {
                if !is_click_action && settle_ms > 0 {
                    std::thread::sleep(Duration::from_millis(settle_ms));
                }
                let clicked_marker = if matches!(
                    action.as_str(),
                    "move_cursor" | "click" | "double_click" | "right_click" | "middle_click"
                ) {
                    resolved_xy.map(|(lx, ly, _)| (lx, ly))
                } else {
                    None
                };
                match capture_verification_image(capture_ctx.as_ref(), verify_grid, clicked_marker)
                {
                    Ok((img, _reg, grid_applied)) => {
                        if let Some(obj) = resp.as_object_mut() {
                            obj.insert("verified".to_string(), json!(true));
                            obj.insert("settleMs".to_string(), json!(settle_ms));
                            obj.insert("gridOverlay".to_string(), json!(grid_applied));
                        }
                        summary = format!("{summary} + verified");
                        inline_image = Some(img);
                    }
                    Err(ve) => {
                        if let Some(obj) = resp.as_object_mut() {
                            obj.insert("verified".to_string(), json!(false));
                            obj.insert("verifyError".to_string(), json!(ve));
                        }
                    }
                }
            }
            append_audit_entry(&action, &target_class, approved, true, &audit_summary);
            LiveToolOutcome {
                response: resp,
                post_action: None,
                summary,
                inline_image,
            }
        }
        Err(e) => {
            append_audit_entry(&action, &target_class, approved, false, &e);
            err_outcome(e.clone(), e)
        }
    }
}
