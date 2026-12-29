use super::hypr::{client_matches_app, is_safe_hypr_address, is_safe_monitor_name, run_hypr_json};
use super::schema::{LiveFunctionCall, LiveToolOutcome, ToolInlineImage};
use base64::Engine;
use serde_json::{json, Value};
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const MAX_INLINE_IMAGE_BYTES: usize = 1_500_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CaptureRegion {
    pub origin_x: i64,
    pub origin_y: i64,
    pub width: i64,
    pub height: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScreenMark {
    pub id: u32,
    pub role: String,
    pub name: String,
    pub x: i64,
    pub y: i64,
    pub w: i64,
    pub h: i64,
}

impl ScreenMark {
    pub fn center(&self) -> (i64, i64) {
        (self.x + self.w / 2, self.y + self.h / 2)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CaptureContext {
    pub region: CaptureRegion,
    pub target_kind: String,
    pub monitor_name: Option<String>,
    pub window_address: Option<String>,
    pub marks: Vec<ScreenMark>,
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
        marks: Vec::new(),
    });
}

pub fn last_capture_context() -> Option<CaptureContext> {
    last_capture_store().lock().ok().and_then(|g| g.clone())
}

pub fn last_capture_region() -> Option<CaptureRegion> {
    last_capture_context().map(|c| c.region)
}

pub fn find_last_mark(id: u32) -> Option<ScreenMark> {
    last_capture_context().and_then(|c| c.marks.into_iter().find(|m| m.id == id))
}

pub fn compute_zoom_region(
    parent: CaptureRegion,
    zoom_x: i64,
    zoom_y: i64,
    zoom_size: i64,
) -> Result<CaptureRegion, String> {
    if parent.width <= 0 || parent.height <= 0 {
        return Err("Parent capture region has invalid dimensions.".to_string());
    }
    if !(0..=1000).contains(&zoom_x) || !(0..=1000).contains(&zoom_y) {
        return Err("zoom_x and zoom_y must be in 0..1000.".to_string());
    }
    let size = zoom_size.clamp(120, 600);
    let min_w = 60.min(parent.width);
    let min_h = 60.min(parent.height);
    let zw =
        ((parent.width as f64 * size as f64 / 1000.0).round() as i64).clamp(min_w, parent.width);
    let zh =
        ((parent.height as f64 * size as f64 / 1000.0).round() as i64).clamp(min_h, parent.height);
    let cx = parent.origin_x + ((zoom_x as f64 / 1000.0) * parent.width as f64).round() as i64;
    let cy = parent.origin_y + ((zoom_y as f64 / 1000.0) * parent.height as f64).round() as i64;
    let ox = (cx - zw / 2).clamp(parent.origin_x, parent.origin_x + parent.width - zw);
    let oy = (cy - zh / 2).clamp(parent.origin_y, parent.origin_y + parent.height - zh);
    Ok(CaptureRegion {
        origin_x: ox,
        origin_y: oy,
        width: zw,
        height: zh,
    })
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
    marker_logical: Option<(i64, i64)>,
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
    let crosshair_norm = match (marker_logical, updated_region) {
        (Some((lx, ly)), Some(reg)) if reg.width > 0 && reg.height > 0 => Some((
            (lx - reg.origin_x) as f64 / reg.width as f64,
            (ly - reg.origin_y) as f64 / reg.height as f64,
        )),
        _ => None,
    };
    let mut grid_applied = false;
    if grid || crosshair_norm.is_some() {
        if let Ok(annotated) =
            overlay_annotated_jpeg(&jpeg, grid, crosshair_norm, updated_region, &[])
        {
            if annotated.len() <= MAX_INLINE_IMAGE_BYTES {
                jpeg = annotated;
                grid_applied = grid;
            }
        }
    }
    if let (Some(c), Some(reg)) = (ctx, updated_region) {
        let mut next = c.clone();
        next.region = reg;
        next.marks.clear();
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

pub fn overlay_annotated_jpeg(
    jpeg: &[u8],
    draw_grid: bool,
    crosshair_norm: Option<(f64, f64)>,
    region: Option<CaptureRegion>,
    marks: &[ScreenMark],
) -> Result<Vec<u8>, String> {
    if !draw_grid && crosshair_norm.is_none() && marks.is_empty() {
        return Ok(jpeg.to_vec());
    }
    let (w, h) = parse_jpeg_dimensions(jpeg)
        .ok_or_else(|| "Could not parse JPEG dimensions for annotation overlay.".to_string())?;
    let mut draw_cmds = String::with_capacity(4096);

    if draw_grid {
        // Subtle 50-unit minor hairlines for fine grounding
        for step in (50..=950).step_by(100) {
            let px = ((step as f64 / 1000.0) * w as f64).round() as u32;
            let py = ((step as f64 / 1000.0) * h as f64).round() as u32;
            draw_cmds.push_str(&format!(
                "stroke rgba(137,180,250,0.14) stroke-width 1 line {px},0 {px},{h} line 0,{py} {w},{py} "
            ));
        }
        // Major 100..900 lines (center 500 slightly stronger)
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
    }

    if !marks.is_empty() {
        if let Some(reg) = region {
            if reg.width > 0 && reg.height > 0 {
                let sx = w as f64 / reg.width as f64;
                let sy = h as f64 / reg.height as f64;
                draw_cmds.push_str("font-size 11 font-weight 700 ");
                for m in marks {
                    let x1 = (((m.x - reg.origin_x) as f64) * sx).round() as i64;
                    let y1 = (((m.y - reg.origin_y) as f64) * sy).round() as i64;
                    let x2 = (((m.x + m.w - reg.origin_x) as f64) * sx).round() as i64;
                    let y2 = (((m.y + m.h - reg.origin_y) as f64) * sy).round() as i64;
                    let x1c = x1.clamp(0, w as i64 - 1);
                    let y1c = y1.clamp(0, h as i64 - 1);
                    let x2c = x2.clamp(x1c + 1, w as i64 - 1);
                    let y2c = y2.clamp(y1c + 1, h as i64 - 1);
                    let id_num = m.id;
                    let id_str = id_num.to_string();
                    let pill_w = 8 + (id_str.len() as i64) * 7;
                    let px2 = (x1c + pill_w).min(w as i64 - 1);
                    let py2 = (y1c + 15).min(h as i64 - 1);
                    let tx = x1c + 3;
                    let ty = (y1c + 11).min(h as i64 - 2);
                    draw_cmds.push_str(&format!(
                        "fill none stroke rgba(250,179,135,0.85) stroke-width 1.5 rectangle {x1c},{y1c} {x2c},{y2c} \
                         fill rgba(17,17,27,0.88) stroke rgba(250,179,135,0.95) stroke-width 1 roundrectangle {x1c},{y1c} {px2},{py2} 3,3 \
                         fill rgba(250,179,135,1.0) stroke none text {tx},{ty} '{id_num}' "
                    ));
                }
            }
        }
    }

    if let Some((nx, ny)) = crosshair_norm {
        let cnx = nx.clamp(0.0, 1.0);
        let cny = ny.clamp(0.0, 1.0);
        let cx = (cnx * (w as f64)).round() as i64;
        let cy = (cny * (h as f64)).round() as i64;
        let cx_c = cx.clamp(0, w as i64 - 1);
        let cy_c = cy.clamp(0, h as i64 - 1);
        let rx = (cx_c + 10).min(w as i64 - 1);
        let tx1 = (cx_c - 18).max(0);
        let tx2 = (cx_c + 18).min(w as i64 - 1);
        let ty1 = (cy_c - 18).max(0);
        let ty2 = (cy_c + 18).min(h as i64 - 1);
        draw_cmds.push_str(&format!(
            "fill none stroke rgba(255,255,255,0.95) stroke-width 4 circle {cx_c},{cy_c} {rx},{cy_c} \
             line {tx1},{cy_c} {tx2},{cy_c} line {cx_c},{ty1} {cx_c},{ty2} \
             stroke rgba(243,139,168,0.98) stroke-width 2 circle {cx_c},{cy_c} {rx},{cy_c} \
             line {tx1},{cy_c} {tx2},{cy_c} line {cx_c},{ty1} {cx_c},{ty2} "
        ));
    }

    let mut child = Command::new("magick")
        .args(["jpeg:-", "-draw", &draw_cmds, "-quality", "82", "jpeg:-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed launching magick for annotation overlay: {e}"))?;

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
            "magick failed to render annotation overlay.".to_string()
        } else {
            format!("magick annotation overlay failed: {stderr}")
        });
    }
    Ok(out.stdout)
}

#[allow(dead_code)]
pub fn overlay_coordinate_grid_jpeg(jpeg: &[u8]) -> Result<Vec<u8>, String> {
    overlay_annotated_jpeg(jpeg, true, None, None, &[])
}

fn find_a11y_marks_script() -> Option<PathBuf> {
    if let Some(dir) = std::env::var_os("NOVA_SHELL_DIR").filter(|v| !v.is_empty()) {
        let p = PathBuf::from(dir)
            .join("scripts")
            .join("nova-a11y-marks.py");
        if p.is_file() {
            return Some(p);
        }
    }
    if let Some(home) = std::env::var_os("HOME").filter(|v| !v.is_empty()) {
        let p = PathBuf::from(&home).join(".config/quickshell/nova/scripts/nova-a11y-marks.py");
        if p.is_file() {
            return Some(p);
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        for anc in exe.ancestors().take(5) {
            let p = anc.join("shell/scripts/nova-a11y-marks.py");
            if p.is_file() {
                return Some(p);
            }
        }
    }
    None
}

fn collect_atspi_marks(app_class: &str, region: CaptureRegion) -> Vec<ScreenMark> {
    let Some(script) = find_a11y_marks_script() else {
        return Vec::new();
    };
    let mut cmd = Command::new("python3");
    super::apply_session_env(&mut cmd);
    cmd.arg(&script)
        .args([
            "--app-class",
            app_class,
            "--win-x",
            &region.origin_x.to_string(),
            "--win-y",
            &region.origin_y.to_string(),
            "--win-w",
            &region.width.to_string(),
            "--win-h",
            &region.height.to_string(),
            "--max",
            "60",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    let Ok(mut child) = cmd.spawn() else {
        return Vec::new();
    };
    let deadline = Instant::now() + Duration::from_millis(2500);
    let mut exited = false;
    while Instant::now() < deadline {
        match child.try_wait() {
            Ok(Some(_)) => {
                exited = true;
                break;
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(25)),
            Err(_) => break,
        }
    }
    if !exited {
        let _ = child.kill();
        let _ = child.wait();
        return Vec::new();
    }
    let Ok(out) = child.wait_with_output() else {
        return Vec::new();
    };
    let Ok(arr) = serde_json::from_slice::<Vec<Value>>(&out.stdout) else {
        return Vec::new();
    };
    let mut marks = Vec::new();
    for item in arr {
        let (Some(id), Some(x), Some(y), Some(w), Some(h)) = (
            item.get("id").and_then(Value::as_u64),
            item.get("x").and_then(Value::as_i64),
            item.get("y").and_then(Value::as_i64),
            item.get("w").and_then(Value::as_i64),
            item.get("h").and_then(Value::as_i64),
        ) else {
            continue;
        };
        if w <= 0 || h <= 0 {
            continue;
        }
        let m = ScreenMark {
            id: id as u32,
            role: item
                .get("role")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string(),
            name: item
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string(),
            x,
            y,
            w,
            h,
        };
        let (cx, cy) = m.center();
        if cx >= region.origin_x
            && cx < region.origin_x + region.width
            && cy >= region.origin_y
            && cy < region.origin_y + region.height
        {
            marks.push(m);
        }
    }
    marks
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

fn to_wayland_target(
    target: &GrimTarget,
) -> Result<nova_platform::wayland::capture::CaptureTarget, String> {
    use nova_platform::wayland::capture::{parse_geometry_str, CaptureTarget};
    match target {
        GrimTarget::Output(name) => Ok(CaptureTarget::Output(name.clone())),
        GrimTarget::Geometry(geom) => Ok(CaptureTarget::Region(parse_geometry_str(geom)?)),
        GrimTarget::All => Ok(CaptureTarget::All),
    }
}

pub(super) fn run_grim_jpeg(
    target: &GrimTarget,
    scale: &str,
    quality: &str,
) -> Result<Vec<u8>, String> {
    if let Ok(wl_target) = to_wayland_target(target) {
        let scale_f = scale.trim().parse::<f32>().unwrap_or(1.0);
        let quality_u8 = quality.trim().parse::<u8>().unwrap_or(80).clamp(1, 100);
        if let Ok(bytes) =
            nova_platform::wayland::capture::capture_jpeg(&wl_target, scale_f, quality_u8)
        {
            if !bytes.is_empty() {
                return Ok(bytes);
            }
        }
    }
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

pub(super) fn run_grim_ppm(target: &GrimTarget, scale: &str) -> Result<Vec<u8>, String> {
    if let Ok(wl_target) = to_wayland_target(target) {
        let scale_f = scale.trim().parse::<f32>().unwrap_or(1.0);
        if let Ok(bytes) = nova_platform::wayland::capture::capture_ppm(&wl_target, scale_f) {
            if !bytes.is_empty() {
                return Ok(bytes);
            }
        }
    }
    let mut args = vec![
        "-t".to_string(),
        "ppm".to_string(),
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
    let mut cmd = Command::new("grim");
    super::apply_session_env(&mut cmd);
    let out = cmd
        .args(&args)
        .output()
        .map_err(|e| format!("Failed running grim (ppm): {e}"))?;
    if !out.status.success() || out.stdout.is_empty() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            "grim ppm capture returned empty output.".to_string()
        } else {
            format!("grim ppm failed: {stderr}")
        });
    }
    Ok(out.stdout)
}

pub(super) fn capture_fresh_grounding_image(
    monitor_name: Option<&str>,
    target_window_region: Option<CaptureRegion>,
) -> Result<(Vec<u8>, CaptureRegion, Option<String>), String> {
    if let Some(reg) = target_window_region {
        let geom = build_grim_geometry(reg.origin_x, reg.origin_y, reg.width, reg.height)?;
        let jpeg = run_grim_jpeg(&GrimTarget::Geometry(geom), "0.75", "75")?;
        return Ok((jpeg, reg, monitor_name.map(str::to_string)));
    }
    let monitors_val = run_hypr_json(&["monitors", "-j"])?;
    let monitors = monitors_val.as_array().cloned().unwrap_or_default();
    let mon_obj = if let Some(m) = monitor_name
        .map(str::trim)
        .filter(|s| !s.is_empty() && is_safe_monitor_name(s))
    {
        monitors
            .iter()
            .find(|obj| obj.get("name").and_then(Value::as_str) == Some(m))
    } else {
        monitors
            .iter()
            .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
            .or_else(|| monitors.first())
    };
    let mon_name = mon_obj
        .and_then(|m| m.get("name"))
        .and_then(Value::as_str)
        .filter(|n| is_safe_monitor_name(n))
        .ok_or_else(|| "Could not determine active monitor for vision grounding.".to_string())?;
    let reg = mon_obj.and_then(monitor_logical_region).ok_or_else(|| {
        "Could not determine monitor dimensions for vision grounding.".to_string()
    })?;
    let jpeg = run_grim_jpeg(&GrimTarget::Output(mon_name.to_string()), "0.75", "75")?;
    Ok((jpeg, reg, Some(mon_name.to_string())))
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
    let marks_requested = call
        .args
        .get("marks")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let mut grid = call
        .args
        .get("grid")
        .and_then(Value::as_bool)
        .unwrap_or(target_kind == "zoom");
    let (scale, quality) = match detail.as_str() {
        "high" => ("1.0", "85"),
        "normal" | "" => {
            if target_kind == "zoom" {
                ("2.0", "85")
            } else if grid || marks_requested {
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
            "zoom" => {
                let (Some(zx), Some(zy)) = (
                    call.args.get("zoom_x").and_then(Value::as_i64),
                    call.args.get("zoom_y").and_then(Value::as_i64),
                ) else {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": "Provide integer zoom_x and zoom_y (0..1000) when target='zoom'." }),
                        post_action: None,
                        summary: "Missing zoom coordinates".to_string(),
                        inline_image: None,
                    };
                };
                let zsize = call
                    .args
                    .get("zoom_size")
                    .and_then(Value::as_i64)
                    .unwrap_or(300);
                let prev_ctx = last_capture_context();
                let parent_opt = prev_ctx.as_ref().map(|c| c.region).or_else(|| {
                    monitors
                        .iter()
                        .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
                        .or_else(|| monitors.first())
                        .and_then(monitor_logical_region)
                });
                let Some(parent) = parent_opt else {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": "No parent capture region or monitor available for zoom." }),
                        post_action: None,
                        summary: "No region for zoom".to_string(),
                        inline_image: None,
                    };
                };
                let zoom_reg = match compute_zoom_region(parent, zx, zy, zsize) {
                    Ok(r) => r,
                    Err(e) => {
                        return LiveToolOutcome {
                            response: json!({ "ok": false, "error": e }),
                            post_action: None,
                            summary: "Invalid zoom region".to_string(),
                            inline_image: None,
                        };
                    }
                };
                let geom = match build_grim_geometry(
                    zoom_reg.origin_x,
                    zoom_reg.origin_y,
                    zoom_reg.width,
                    zoom_reg.height,
                ) {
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
                let meta = active_win
                    .as_ref()
                    .filter(|w| w.get("address").and_then(Value::as_str).is_some())
                    .map(compact_window_meta)
                    .unwrap_or(Value::Null);
                let mon_name = prev_ctx.as_ref().and_then(|c| c.monitor_name.clone());
                (
                    GrimTarget::Geometry(geom.clone()),
                    mon_name,
                    Some(geom),
                    Some(zoom_reg),
                    format!("zoom ({zx},{zy})"),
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

    let question = call
        .args
        .get("question")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let analyze_requested = call
        .args
        .get("analyze")
        .and_then(Value::as_bool)
        .unwrap_or(target_kind != "zoom");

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
        let (fb_scale, fb_quality) = if target_kind == "zoom" {
            ("1.0", "72")
        } else {
            ("0.75", "68")
        };
        if let Ok(smaller) = run_grim_jpeg(&grim_target, fb_scale, fb_quality) {
            jpeg = smaller;
            downscaled = true;
        }
    }

    // Run dedicated vision analysis on clean (pre-grid) JPEG bytes so overlays never obscure text.
    let vision_analysis = if analyze_requested {
        let app_cls = active_meta
            .get("class")
            .and_then(Value::as_str)
            .unwrap_or("");
        let app_title = active_meta
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("");
        match super::vision_grounder::analyze_screen(&jpeg, question, app_cls, app_title) {
            Ok(a) => Some(a),
            Err(e) => {
                eprintln!("[nova-live] see_screen vision analysis skipped: {e}");
                None
            }
        }
    } else {
        None
    };

    let mut marks_vec: Vec<ScreenMark> = Vec::new();
    let mut marks_applied = false;
    let mut marks_note: Option<String> = None;
    if marks_requested {
        if let Some(reg) = capture_region {
            let app_cls = active_meta
                .get("class")
                .and_then(Value::as_str)
                .unwrap_or("");
            marks_vec = collect_atspi_marks(app_cls, reg);
            if marks_vec.is_empty() {
                grid = true;
                marks_note = Some(
                    "No AT-SPI elements exposed by active window (toolkit-accessibility may be disabled); coordinate grid attached instead — use zoom/grid.".to_string(),
                );
            } else {
                marks_applied = true;
            }
        }
    }

    let mut grid_applied = false;
    if grid || marks_applied {
        match overlay_annotated_jpeg(&jpeg, grid, None, capture_region, &marks_vec) {
            Ok(annotated) if annotated.len() <= MAX_INLINE_IMAGE_BYTES => {
                jpeg = annotated;
                grid_applied = grid;
            }
            Ok(_) => {
                marks_applied = false;
                marks_vec.clear();
                eprintln!(
                    "[nova-live] see_screen annotated image exceeded inline limit; using plain capture"
                );
            }
            Err(e) => {
                marks_applied = false;
                marks_vec.clear();
                eprintln!("[nova-live] see_screen overlay skipped: {e}");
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
            "zoom" => last_capture_context().and_then(|c| c.window_address),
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
            marks: marks_vec.clone(),
        });
    }

    let elements_json: Vec<Value> = marks_vec
        .iter()
        .map(|m| json!({ "id": m.id, "role": m.role, "name": m.name }))
        .collect();
    let marks_count = elements_json.len();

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
        "Captured {label}{}{}{} ({kb} KB)",
        if vision_analysis.is_some() {
            " + vision"
        } else {
            ""
        },
        if marks_applied {
            format!(" + {marks_count} marks")
        } else {
            String::new()
        },
        if grid_applied { " + grid" } else { "" }
    );

    let mut resp = json!({
        "ok": true,
        "target": target_kind,
        "monitor": monitor_name,
        "geometry": geom_str,
        "captureRegion": region_json,
        "imageWidth": img_w,
        "imageHeight": img_h,
        "gridOverlay": grid_applied,
        "marksApplied": marks_applied,
        "marksCount": marks_count,
        "coordinateSystem": "normalized_1000",
        "activeWindow": active_meta,
        "bytes": bytes,
        "downscaled": downscaled,
        "mimeType": "image/jpeg",
        "note": if vision_analysis.is_some() {
            "Structured vision analysis attached in 'analysis' (trust analysis.items order left-to-right, top-to-bottom). To click an item, prefer computer_use(action='click', target='<description>')."
        } else if marks_applied {
            "Numbered Set-of-Mark tags attached. Prefer computer_use(action='click', element_id=N) for exact pixel clicks."
        } else if target_kind == "zoom" {
            "Zoomed capture attached. Pass normalized x,y in 0..1000 relative to THIS zoomed image directly to computer_use."
        } else {
            "Screen capture attached. Pass normalized x,y in 0..1000 (left-to-right, top-to-bottom) relative to THIS screenshot directly to computer_use."
        }
    });
    if let Some(obj) = resp.as_object_mut() {
        if let Some(ref a) = vision_analysis {
            obj.insert("analysis".to_string(), a.to_json());
        }
        if marks_applied {
            obj.insert("elements".to_string(), json!(elements_json));
        }
        if let Some(note) = marks_note {
            obj.insert("marksNote".to_string(), json!(note));
        }
    }

    LiveToolOutcome {
        response: resp,
        post_action: None,
        summary,
        inline_image: Some(ToolInlineImage {
            mime_type: "image/jpeg".to_string(),
            base64_data,
            label,
        }),
    }
}
