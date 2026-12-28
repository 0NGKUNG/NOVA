use super::hypr::{client_matches_app, is_safe_hypr_address, is_safe_monitor_name, run_hypr_json};
use super::schema::{LiveFunctionCall, LiveToolOutcome, ToolInlineImage};
use base64::Engine;
use serde_json::{json, Value};
use std::io::Write;
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};

const MAX_INLINE_IMAGE_BYTES: usize = 1_500_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CaptureRegion {
    pub origin_x: i64,
    pub origin_y: i64,
    pub width: i64,
    pub height: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CaptureContext {
    pub region: CaptureRegion,
    pub target_kind: String,
    pub monitor_name: Option<String>,
    pub window_address: Option<String>,
}

fn last_capture_store() -> &'static Mutex<Option<CaptureContext>> {
    static STORE: OnceLock<Mutex<Option<CaptureContext>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(None))
}

pub fn record_capture_context(ctx: CaptureContext) {
    if let Ok(mut g) = last_capture_store().lock() {
        *g = Some(ctx);
    }
}

pub fn record_capture_region(region: CaptureRegion) {
    record_capture_context(CaptureContext {
        region,
        target_kind: "screen".to_string(),
        monitor_name: None,
        window_address: None,
    });
}

pub fn last_capture_context() -> Option<CaptureContext> {
    last_capture_store().lock().ok().and_then(|g| g.clone())
}

pub fn last_capture_region() -> Option<CaptureRegion> {
    last_capture_context().map(|c| c.region)
}

pub fn validate_capture_freshness(
    last: &CaptureContext,
    current_window_address: Option<&str>,
    current_region: Option<CaptureRegion>,
) -> Result<(), String> {
    if matches!(last.target_kind.as_str(), "window" | "active_window") {
        if let (Some(expected_addr), Some(actual_addr)) =
            (last.window_address.as_deref(), current_window_address)
        {
            if !expected_addr.is_empty() && expected_addr != actual_addr {
                return Err(format!(
                    "Stale capture: target window changed ({expected_addr} -> {actual_addr}). Call see_screen(grid=true) again before clicking."
                ));
            }
        }
    }
    if let Some(cur) = current_region {
        if cur != last.region {
            return Err(format!(
                "Stale capture: region changed ({}x{} at {},{} -> {}x{} at {},{}). Call see_screen(grid=true) again before clicking.",
                last.region.width,
                last.region.height,
                last.region.origin_x,
                last.region.origin_y,
                cur.width,
                cur.height,
                cur.origin_x,
                cur.origin_y,
            ));
        }
    }
    Ok(())
}

pub fn capture_verification_image(
    ctx: Option<&CaptureContext>,
    grid: bool,
) -> Result<(ToolInlineImage, Option<CaptureRegion>, bool), String> {
    let (target, label, updated_region) = if let Some(c) = ctx {
        match c.target_kind.as_str() {
            "screen" => {
                if let Some(ref mon) = c.monitor_name {
                    if is_safe_monitor_name(mon) {
                        (
                            GrimTarget::Output(mon.clone()),
                            format!("verify screen ({mon})"),
                            Some(c.region),
                        )
                    } else {
                        let geom = build_grim_geometry(
                            c.region.origin_x,
                            c.region.origin_y,
                            c.region.width,
                            c.region.height,
                        )?;
                        (
                            GrimTarget::Geometry(geom),
                            "verify region".to_string(),
                            Some(c.region),
                        )
                    }
                } else {
                    let geom = build_grim_geometry(
                        c.region.origin_x,
                        c.region.origin_y,
                        c.region.width,
                        c.region.height,
                    )?;
                    (
                        GrimTarget::Geometry(geom),
                        "verify region".to_string(),
                        Some(c.region),
                    )
                }
            }
            "all" => (
                GrimTarget::All,
                "verify all monitors".to_string(),
                Some(c.region),
            ),
            _ => {
                let geom = build_grim_geometry(
                    c.region.origin_x,
                    c.region.origin_y,
                    c.region.width,
                    c.region.height,
                )?;
                (
                    GrimTarget::Geometry(geom),
                    "verify window".to_string(),
                    Some(c.region),
                )
            }
        }
    } else {
        let monitors_val = run_hypr_json(&["monitors", "-j"])?;
        let monitors = monitors_val.as_array().cloned().unwrap_or_default();
        let mon_obj = monitors
            .iter()
            .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
            .or_else(|| monitors.first());
        let mon_name = mon_obj
            .and_then(|m| m.get("name"))
            .and_then(Value::as_str)
            .filter(|n| is_safe_monitor_name(n))
            .ok_or_else(|| "Could not determine active monitor for verification.".to_string())?;
        let reg = mon_obj.and_then(monitor_logical_region);
        (
            GrimTarget::Output(mon_name.to_string()),
            format!("verify screen ({mon_name})"),
            reg,
        )
    };

    let (scale, quality) = if grid { ("1.0", "80") } else { ("0.75", "74") };
    let mut jpeg = run_grim_jpeg(&target, scale, quality)?;
    if jpeg.len() > MAX_INLINE_IMAGE_BYTES {
        if let Ok(smaller) = run_grim_jpeg(&target, "0.75", "65") {
            jpeg = smaller;
        }
    }
    let mut grid_applied = false;
    if grid {
        if let Ok(gridded) = overlay_coordinate_grid_jpeg(&jpeg) {
            if gridded.len() <= MAX_INLINE_IMAGE_BYTES {
                jpeg = gridded;
                grid_applied = true;
            }
        }
    }
    if let (Some(c), Some(reg)) = (ctx, updated_region) {
        let mut next = c.clone();
        next.region = reg;
        record_capture_context(next);
    } else if let Some(reg) = updated_region {
        record_capture_region(reg);
    }
    let base64_data = base64::engine::general_purpose::STANDARD.encode(&jpeg);
    Ok((
        ToolInlineImage {
            mime_type: "image/jpeg".to_string(),
            base64_data,
            label,
        },
        updated_region,
        grid_applied,
    ))
}

pub fn monitor_logical_region(mon: &Value) -> Option<CaptureRegion> {
    let x = mon.get("x").and_then(Value::as_i64).unwrap_or(0);
    let y = mon.get("y").and_then(Value::as_i64).unwrap_or(0);
    let raw_w = mon.get("width").and_then(Value::as_i64)?;
    let raw_h = mon.get("height").and_then(Value::as_i64)?;
    if raw_w <= 0 || raw_h <= 0 {
        return None;
    }
    let scale = mon
        .get("scale")
        .and_then(Value::as_f64)
        .filter(|s| *s > 0.0)
        .unwrap_or(1.0);
    let transform = mon.get("transform").and_then(Value::as_i64).unwrap_or(0);
    let (phys_w, phys_h) = if transform.rem_euclid(2) == 1 {
        (raw_h, raw_w)
    } else {
        (raw_w, raw_h)
    };
    let width = ((phys_w as f64) / scale).round() as i64;
    let height = ((phys_h as f64) / scale).round() as i64;
    if width <= 0 || height <= 0 {
        return None;
    }
    Some(CaptureRegion {
        origin_x: x,
        origin_y: y,
        width,
        height,
    })
}

fn all_monitors_bounding_region(monitors: &[Value]) -> Option<CaptureRegion> {
    let mut min_x = i64::MAX;
    let mut min_y = i64::MAX;
    let mut max_x = i64::MIN;
    let mut max_y = i64::MIN;
    for m in monitors {
        if m.get("disabled").and_then(Value::as_bool).unwrap_or(false) {
            continue;
        }
        if let Some(r) = monitor_logical_region(m) {
            min_x = min_x.min(r.origin_x);
            min_y = min_y.min(r.origin_y);
            max_x = max_x.max(r.origin_x + r.width);
            max_y = max_y.max(r.origin_y + r.height);
        }
    }
    if min_x < max_x && min_y < max_y {
        Some(CaptureRegion {
            origin_x: min_x,
            origin_y: min_y,
            width: max_x - min_x,
            height: max_y - min_y,
        })
    } else {
        None
    }
}

pub fn parse_jpeg_dimensions(data: &[u8]) -> Option<(u32, u32)> {
    if data.len() < 4 || data[0] != 0xFF || data[1] != 0xD8 {
        return None;
    }
    let mut i = 2usize;
    while i + 3 < data.len() {
        if data[i] != 0xFF {
            i += 1;
            continue;
        }
        while i < data.len() && data[i] == 0xFF {
            i += 1;
        }
        if i >= data.len() {
            break;
        }
        let marker = data[i];
        i += 1;
        if marker == 0xD9 || marker == 0xDA {
            break;
        }
        if marker == 0x01 || (0xD0..=0xD8).contains(&marker) {
            continue;
        }
        if i + 1 >= data.len() {
            break;
        }
        let seg_len = u16::from_be_bytes([data[i], data[i + 1]]) as usize;
        if seg_len < 2 || i + seg_len > data.len() {
            break;
        }
        if matches!(marker, 0xC0..=0xC2) && i + 6 < data.len() {
            let h = u16::from_be_bytes([data[i + 3], data[i + 4]]) as u32;
            let w = u16::from_be_bytes([data[i + 5], data[i + 6]]) as u32;
            if w > 0 && h > 0 {
                return Some((w, h));
            }
        }
        i += seg_len;
    }
    None
}

pub fn overlay_coordinate_grid_jpeg(jpeg: &[u8]) -> Result<Vec<u8>, String> {
    let (w, h) = parse_jpeg_dimensions(jpeg)
        .ok_or_else(|| "Could not parse JPEG dimensions for grid overlay.".to_string())?;
    let mut draw_cmds = String::with_capacity(2048);
    // Subtle 100..900 lines (center 500 slightly stronger)
    for step in (100..=900).step_by(100) {
        let px = ((step as f64 / 1000.0) * w as f64).round() as u32;
        let py = ((step as f64 / 1000.0) * h as f64).round() as u32;
        let color = if step == 500 {
            "rgba(137,180,250,0.52)"
        } else {
            "rgba(137,180,250,0.32)"
        };
        draw_cmds.push_str(&format!(
            "stroke {color} stroke-width 1 line {px},0 {px},{h} line 0,{py} {w},{py} "
        ));
    }
    // Readable edge labels along top & left with dark stroke halo
    draw_cmds.push_str("font-size 12 font-weight 700 ");
    for step in (100..=900).step_by(100) {
        let px = ((step as f64 / 1000.0) * w as f64).round() as i64;
        let py = ((step as f64 / 1000.0) * h as f64).round() as i64;
        let lx = (px + 3).min(w as i64 - 28).max(2);
        let ly = (py - 3).max(14).min(h as i64 - 4);
        draw_cmds.push_str(&format!(
            "fill rgba(205,214,244,0.95) stroke rgba(17,17,27,0.90) stroke-width 3 text {lx},14 '{step}' stroke none text {lx},14 '{step}' "
        ));
        draw_cmds.push_str(&format!(
            "fill rgba(205,214,244,0.95) stroke rgba(17,17,27,0.90) stroke-width 3 text 4,{ly} '{step}' stroke none text 4,{ly} '{step}' "
        ));
    }

    let mut child = Command::new("magick")
        .args(["jpeg:-", "-draw", &draw_cmds, "-quality", "82", "jpeg:-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed launching magick for grid overlay: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(jpeg)
            .map_err(|e| format!("Failed writing JPEG to magick stdin: {e}"))?;
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("Failed waiting for magick: {e}"))?;
    if !out.status.success() || out.stdout.is_empty() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            "magick failed to render coordinate grid.".to_string()
        } else {
            format!("magick grid overlay failed: {stderr}")
        });
    }
    Ok(out.stdout)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GrimTarget {
    Output(String),
    Geometry(String),
    All,
}

pub fn build_grim_geometry(at_x: i64, at_y: i64, w: i64, h: i64) -> Result<String, String> {
    if w <= 0 || h <= 0 {
        return Err("Capture region must have positive width and height.".to_string());
    }
    Ok(format!("{at_x},{at_y} {w}x{h}"))
}

pub fn build_grim_args(target: &GrimTarget, scale: &str, quality: &str) -> Vec<String> {
    let mut args = vec![
        "-t".to_string(),
        "jpeg".to_string(),
        "-q".to_string(),
        quality.to_string(),
        "-s".to_string(),
        scale.to_string(),
    ];
    match target {
        GrimTarget::Output(name) => {
            args.push("-o".to_string());
            args.push(name.clone());
        }
        GrimTarget::Geometry(geom) => {
            args.push("-g".to_string());
            args.push(geom.clone());
        }
        GrimTarget::All => {}
    }
    args.push("-".to_string());
    args
}

fn extract_window_region(win: &Value) -> Result<CaptureRegion, String> {
    let at = win
        .get("at")
        .and_then(Value::as_array)
        .filter(|a| a.len() >= 2)
        .ok_or_else(|| "Window has no valid position.".to_string())?;
    let size = win
        .get("size")
        .and_then(Value::as_array)
        .filter(|a| a.len() >= 2)
        .ok_or_else(|| "Window has no valid size.".to_string())?;
    let x = at[0]
        .as_i64()
        .ok_or_else(|| "Window x coordinate is invalid.".to_string())?;
    let y = at[1]
        .as_i64()
        .ok_or_else(|| "Window y coordinate is invalid.".to_string())?;
    let w = size[0]
        .as_i64()
        .ok_or_else(|| "Window width is invalid.".to_string())?;
    let h = size[1]
        .as_i64()
        .ok_or_else(|| "Window height is invalid.".to_string())?;
    if w <= 0 || h <= 0 {
        return Err("Capture region must have positive width and height.".to_string());
    }
    Ok(CaptureRegion {
        origin_x: x,
        origin_y: y,
        width: w,
        height: h,
    })
}

fn extract_window_geometry(win: &Value) -> Result<String, String> {
    let r = extract_window_region(win)?;
    build_grim_geometry(r.origin_x, r.origin_y, r.width, r.height)
}

fn compact_window_meta(win: &Value) -> Value {
    let title: String = win
        .get("title")
        .and_then(Value::as_str)
        .unwrap_or("")
        .chars()
        .take(60)
        .collect();
    json!({
        "class": win.get("class").and_then(Value::as_str).unwrap_or(""),
        "title": title,
        "workspace": win.get("workspace").and_then(|w| w.get("id")).and_then(Value::as_i64),
    })
}

fn run_grim_jpeg(target: &GrimTarget, scale: &str, quality: &str) -> Result<Vec<u8>, String> {
    let args = build_grim_args(target, scale, quality);
    let mut cmd = Command::new("grim");
    super::apply_session_env(&mut cmd);
    let out = cmd
        .args(&args)
        .output()
        .map_err(|e| format!("Failed running grim: {e}"))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            "grim failed to capture screen.".to_string()
        } else {
            format!("grim failed: {stderr}")
        });
    }
    if out.stdout.is_empty() {
        return Err("grim returned an empty image.".to_string());
    }
    Ok(out.stdout)
}

fn find_visible_window_for_capture(
    clients: &[Value],
    monitors: &[Value],
    app: Option<&str>,
    workspace: Option<i64>,
) -> Result<(Value, String), String> {
    let app_clean = app.map(str::trim).filter(|s| !s.is_empty());
    if app_clean.is_none() && workspace.is_none() {
        return Err("Provide app or workspace when target is 'window'.".to_string());
    }
    if let Some(ws) = workspace {
        if !(1..=10).contains(&ws) {
            return Err("Workspace number must be between 1 and 10.".to_string());
        }
    }

    let visible_ws: Vec<i64> = monitors
        .iter()
        .filter(|m| !m.get("disabled").and_then(Value::as_bool).unwrap_or(false))
        .filter_map(|m| {
            m.get("activeWorkspace")
                .and_then(|w| w.get("id"))
                .and_then(Value::as_i64)
        })
        .collect();

    let mut matches: Vec<(Value, String, Option<i64>)> = Vec::new();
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
        matches.push((c.clone(), label, ws_id));
    }

    match matches.len() {
        0 => Err("No matching open window found.".to_string()),
        1 => {
            let (win, label, ws_id) = matches.remove(0);
            if let Some(id) = ws_id {
                if !visible_ws.contains(&id) {
                    return Err(format!(
                        "Window {label} is on hidden workspace {id}. Switch to workspace {id} first before capturing it."
                    ));
                }
            }
            Ok((win, label))
        }
        _ => {
            if workspace.is_none() {
                let visible_matches: Vec<(Value, String, Option<i64>)> = matches
                    .iter()
                    .filter(|(_, _, ws_id)| ws_id.is_some_and(|id| visible_ws.contains(&id)))
                    .cloned()
                    .collect();
                if visible_matches.len() == 1 {
                    let (win, label, _) = visible_matches.into_iter().next().unwrap();
                    return Ok((win, label));
                }
            }
            let names = matches
                .iter()
                .map(|(_, l, _)| l.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            Err(format!(
                "Multiple windows matched ({names}). Specify workspace or a clearer app name."
            ))
        }
    }
}

pub(super) fn exec_see_screen(call: &LiveFunctionCall) -> LiveToolOutcome {
    let raw_target_kind = call
        .args
        .get("target")
        .and_then(Value::as_str)
        .unwrap_or("screen")
        .trim()
        .to_ascii_lowercase();
    let has_app = call
        .args
        .get("app")
        .and_then(Value::as_str)
        .is_some_and(|s| !s.trim().is_empty());
    let has_ws = call.args.get("workspace").and_then(Value::as_i64).is_some();
    let target_kind = if raw_target_kind == "window" && !has_app && !has_ws {
        "active_window".to_string()
    } else {
        raw_target_kind
    };
    let detail = call
        .args
        .get("detail")
        .and_then(Value::as_str)
        .unwrap_or("normal")
        .trim()
        .to_ascii_lowercase();
    let grid = call
        .args
        .get("grid")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let (scale, quality) = match detail.as_str() {
        "high" => ("1.0", "85"),
        "normal" | "" => {
            if grid {
                ("1.0", "82")
            } else {
                ("0.75", "78")
            }
        }
        other => {
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": format!("Unknown detail '{other}'. Use 'normal' or 'high'.") }),
                post_action: None,
                summary: "Invalid see_screen detail".to_string(),
                inline_image: None,
            };
        }
    };

    let monitors_val = match run_hypr_json(&["monitors", "-j"]) {
        Ok(v) => v,
        Err(e) => {
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: "Screen capture failed".to_string(),
                inline_image: None,
            };
        }
    };
    let monitors = monitors_val.as_array().cloned().unwrap_or_default();
    let active_win = run_hypr_json(&["activewindow", "-j"]).ok();

    let (grim_target, monitor_name, geom_str, capture_region, label, active_meta) =
        match target_kind.as_str() {
            "screen" | "" => {
                let requested = call
                    .args
                    .get("monitor")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                let mon_obj = if let Some(m) = requested {
                    if !is_safe_monitor_name(m) {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": format!("Invalid monitor name '{m}'.") }),
                            post_action: None,
                            summary: "Invalid monitor name".to_string(),
                            inline_image: None,
                        };
                    }
                    monitors
                        .iter()
                        .find(|obj| obj.get("name").and_then(Value::as_str) == Some(m))
                } else {
                    monitors
                        .iter()
                        .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
                        .or_else(|| monitors.first())
                };
                let mon_name = requested
                    .map(str::to_string)
                    .or_else(|| {
                        mon_obj
                            .and_then(|m| m.get("name"))
                            .and_then(Value::as_str)
                            .map(str::to_string)
                    })
                    .unwrap_or_default();
                if mon_name.is_empty() || !is_safe_monitor_name(&mon_name) {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": "Could not determine active monitor." }),
                        post_action: None,
                        summary: "No active monitor".to_string(),
                        inline_image: None,
                    };
                }
                let region = mon_obj.and_then(monitor_logical_region);
                let meta = active_win
                    .as_ref()
                    .filter(|w| w.get("address").and_then(Value::as_str).is_some())
                    .map(compact_window_meta)
                    .unwrap_or(Value::Null);
                (
                    GrimTarget::Output(mon_name.clone()),
                    Some(mon_name.clone()),
                    None,
                    region,
                    format!("screen ({mon_name})"),
                    meta,
                )
            }
            "active_window" => {
                let Some(ref win) = active_win else {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": "No focused window found." }),
                        post_action: None,
                        summary: "No focused window".to_string(),
                        inline_image: None,
                    };
                };
                if win
                    .get("address")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .is_empty()
                {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": "No focused window is currently active." }),
                        post_action: None,
                        summary: "No focused window".to_string(),
                        inline_image: None,
                    };
                }
                let region = match extract_window_region(win) {
                    Ok(r) => r,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: e,
                            inline_image: None,
                        };
                    }
                };
                let geom = match extract_window_geometry(win) {
                    Ok(g) => g,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: e,
                            inline_image: None,
                        };
                    }
                };
                let meta = compact_window_meta(win);
                let cls = win.get("class").and_then(Value::as_str).unwrap_or("window");
                (
                    GrimTarget::Geometry(geom.clone()),
                    None,
                    Some(geom),
                    Some(region),
                    format!("window ({cls})"),
                    meta,
                )
            }
            "window" => {
                let clients_val = match run_hypr_json(&["clients", "-j"]) {
                    Ok(v) => v,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: "Screen capture failed".to_string(),
                            inline_image: None,
                        };
                    }
                };
                let clients = clients_val.as_array().cloned().unwrap_or_default();
                let app = call.args.get("app").and_then(Value::as_str);
                let ws = call.args.get("workspace").and_then(Value::as_i64);
                let (win, win_label) =
                    match find_visible_window_for_capture(&clients, &monitors, app, ws) {
                        Ok(res) => res,
                        Err(e) => {
                            return LiveToolOutcome {
                                response: json!({ "ok": false, "error": e }),
                                post_action: None,
                                summary: e,
                                inline_image: None,
                            };
                        }
                    };
                let region = match extract_window_region(&win) {
                    Ok(r) => r,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: e,
                            inline_image: None,
                        };
                    }
                };
                let geom = match extract_window_geometry(&win) {
                    Ok(g) => g,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: e,
                            inline_image: None,
                        };
                    }
                };
                let meta = compact_window_meta(&win);
                (
                    GrimTarget::Geometry(geom.clone()),
                    None,
                    Some(geom),
                    Some(region),
                    win_label,
                    meta,
                )
            }
            "all" => {
                let meta = active_win
                    .as_ref()
                    .filter(|w| w.get("address").and_then(Value::as_str).is_some())
                    .map(compact_window_meta)
                    .unwrap_or(Value::Null);
                let region = all_monitors_bounding_region(&monitors);
                (
                    GrimTarget::All,
                    None,
                    None,
                    region,
                    "all monitors".to_string(),
                    meta,
                )
            }
            other => {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": format!("Unknown target '{other}'. Use screen, active_window, window, or all.") }),
                    post_action: None,
                    summary: "Invalid see_screen target".to_string(),
                    inline_image: None,
                };
            }
        };

    let mut jpeg = match run_grim_jpeg(&grim_target, scale, quality) {
        Ok(b) => b,
        Err(e) => {
            return LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: "Screen capture failed".to_string(),
                inline_image: None,
            };
        }
    };

    let mut downscaled = false;
    if jpeg.len() > MAX_INLINE_IMAGE_BYTES {
        if let Ok(smaller) = run_grim_jpeg(&grim_target, "0.75", "68") {
            jpeg = smaller;
            downscaled = true;
        }
    }

    let mut grid_applied = false;
    if grid {
        match overlay_coordinate_grid_jpeg(&jpeg) {
            Ok(gridded) if gridded.len() <= MAX_INLINE_IMAGE_BYTES => {
                jpeg = gridded;
                grid_applied = true;
            }
            Ok(_) => {
                eprintln!(
                    "[nova-live] see_screen grid image exceeded inline limit; using plain capture"
                );
            }
            Err(e) => {
                eprintln!("[nova-live] see_screen grid overlay skipped: {e}");
            }
        }
    }

    if let Some(region) = capture_region {
        let win_addr = match target_kind.as_str() {
            "active_window" => active_win
                .as_ref()
                .and_then(|w| w.get("address"))
                .and_then(Value::as_str)
                .map(str::to_string),
            "window" => run_hypr_json(&["clients", "-j"]).ok().and_then(|cv| {
                cv.as_array().and_then(|arr| {
                    arr.iter()
                        .find(|w| extract_window_region(w).ok() == Some(region))
                        .and_then(|w| w.get("address"))
                        .and_then(Value::as_str)
                        .map(str::to_string)
                })
            }),
            _ => None,
        };
        record_capture_context(CaptureContext {
            region,
            target_kind: target_kind.clone(),
            monitor_name: monitor_name.clone(),
            window_address: win_addr,
        });
    }

    let (img_w, img_h) = parse_jpeg_dimensions(&jpeg).unwrap_or((0, 0));
    let region_json = capture_region.map(|r| {
        json!({
            "originX": r.origin_x,
            "originY": r.origin_y,
            "width": r.width,
            "height": r.height,
        })
    });

    let bytes = jpeg.len();
    let base64_data = base64::engine::general_purpose::STANDARD.encode(&jpeg);
    let kb = bytes.div_ceil(1024);
    let summary = format!(
        "Captured {label}{} ({kb} KB)",
        if grid_applied { " + grid" } else { "" }
    );

    LiveToolOutcome {
        response: json!({
            "ok": true,
            "target": target_kind,
            "monitor": monitor_name,
            "geometry": geom_str,
            "captureRegion": region_json,
            "imageWidth": img_w,
            "imageHeight": img_h,
            "gridOverlay": grid_applied,
            "coordinateSystem": "normalized_1000",
            "activeWindow": active_meta,
            "bytes": bytes,
            "downscaled": downscaled,
            "mimeType": "image/jpeg",
            "note": "Screen capture attached. Pass normalized x,y in 0..1000 (left-to-right, top-to-bottom) relative to THIS screenshot directly to computer_use."
        }),
        post_action: None,
        summary,
        inline_image: Some(ToolInlineImage {
            mime_type: "image/jpeg".to_string(),
            base64_data,
            label,
        }),
    }
}
