use super::hypr::{client_matches_app, is_safe_hypr_address, is_safe_monitor_name, run_hypr_json};
use super::schema::{LiveFunctionCall, LiveToolOutcome, ToolInlineImage};
use base64::Engine;
use serde_json::{json, Value};
use std::process::Command;

const MAX_INLINE_IMAGE_BYTES: usize = 1_500_000;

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

fn extract_window_geometry(win: &Value) -> Result<String, String> {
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
    build_grim_geometry(x, y, w, h)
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
    let (scale, quality) = match detail.as_str() {
        "high" => ("1.0", "85"),
        "normal" | "" => ("0.75", "78"),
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

    let (grim_target, monitor_name, geom_str, label, active_meta) = match target_kind.as_str() {
        "screen" | "" => {
            let requested = call
                .args
                .get("monitor")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let mon_name = if let Some(m) = requested {
                if !is_safe_monitor_name(m) {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": format!("Invalid monitor name '{m}'.") }),
                        post_action: None,
                        summary: "Invalid monitor name".to_string(),
                        inline_image: None,
                    };
                }
                m.to_string()
            } else {
                monitors
                    .iter()
                    .find(|m| m.get("focused").and_then(Value::as_bool).unwrap_or(false))
                    .or_else(|| monitors.first())
                    .and_then(|m| m.get("name"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string()
            };
            if mon_name.is_empty() || !is_safe_monitor_name(&mon_name) {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": "Could not determine active monitor." }),
                    post_action: None,
                    summary: "No active monitor".to_string(),
                    inline_image: None,
                };
            }
            let meta = active_win
                .as_ref()
                .filter(|w| w.get("address").and_then(Value::as_str).is_some())
                .map(compact_window_meta)
                .unwrap_or(Value::Null);
            (
                GrimTarget::Output(mon_name.clone()),
                Some(mon_name.clone()),
                None,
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
            (
                GrimTarget::All,
                None,
                None,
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

    let bytes = jpeg.len();
    let base64_data = base64::engine::general_purpose::STANDARD.encode(&jpeg);
    let kb = bytes.div_ceil(1024);
    let summary = format!("Captured {label} ({kb} KB)");

    LiveToolOutcome {
        response: json!({
            "ok": true,
            "target": target_kind,
            "monitor": monitor_name,
            "geometry": geom_str,
            "activeWindow": active_meta,
            "bytes": bytes,
            "downscaled": downscaled,
            "mimeType": "image/jpeg",
            "note": "Screen capture attached for visual inspection."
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
