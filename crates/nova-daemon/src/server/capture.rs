//! HTTP endpoints for native Wayland screenshots (`POST /api/capture/screenshot`) and
//! safe image attachment loading (`POST /api/capture/file-attachment`) for NOVA Chat.

use crate::fs_utils::user_home_dir;
use crate::state::AppCore;
use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use base64::Engine;
use chrono::Local;
use nova_platform::wayland::capture::{capture_rgb, encode_rgb_png, CaptureTarget, LogicalRect};
use serde::Deserialize;
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use uuid::Uuid;

const MAX_ATTACHMENT_BYTES: u64 = 10_000_000;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScreenshotRequest {
    #[serde(default = "default_target")]
    pub target: String,
    #[serde(default)]
    pub output: Option<String>,
    #[serde(default)]
    pub x: Option<i32>,
    #[serde(default)]
    pub y: Option<i32>,
    #[serde(default)]
    pub width: Option<i32>,
    #[serde(default)]
    pub height: Option<i32>,
    #[serde(default = "default_true")]
    pub copy_to_clipboard: bool,
}

fn default_target() -> String {
    "screen".to_string()
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileAttachmentRequest {
    pub path: String,
}

fn is_safe_output_name(name: &str) -> bool {
    let t = name.trim();
    !t.is_empty()
        && t.len() <= 64
        && t.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

pub fn parse_screenshot_request(val: Value) -> Result<ScreenshotRequest, String> {
    if !val.is_object() {
        return Err("Screenshot request body must be a JSON object.".to_string());
    }
    serde_json::from_value(val).map_err(|e| format!("Invalid screenshot request: {e}"))
}

pub fn build_capture_target(req: &ScreenshotRequest) -> Result<CaptureTarget, String> {
    match req.target.trim().to_ascii_lowercase().as_str() {
        "region" => {
            let x = req
                .x
                .ok_or_else(|| "Missing region x coordinate.".to_string())?;
            let y = req
                .y
                .ok_or_else(|| "Missing region y coordinate.".to_string())?;
            let width = req
                .width
                .ok_or_else(|| "Missing region width.".to_string())?;
            let height = req
                .height
                .ok_or_else(|| "Missing region height.".to_string())?;
            if width <= 0 || height <= 0 {
                return Err("Region width and height must be positive.".to_string());
            }
            Ok(CaptureTarget::Region(LogicalRect {
                x,
                y,
                width,
                height,
            }))
        }
        "screen" | "output" => {
            let out = req
                .output
                .as_deref()
                .map(str::trim)
                .unwrap_or("")
                .to_string();
            if !out.is_empty() && !is_safe_output_name(&out) {
                return Err("Invalid output name.".to_string());
            }
            Ok(CaptureTarget::Output(out))
        }
        "all" => Ok(CaptureTarget::All),
        other => Err(format!(
            "Invalid capture target '{other}'. Use region, screen, or all."
        )),
    }
}

fn read_png_dimensions(bytes: &[u8]) -> (u32, u32) {
    if bytes.len() >= 24 && bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        let w = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let h = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
        return (w, h);
    }
    (0, 0)
}

fn capture_via_grim_png(target: &CaptureTarget) -> Result<(Vec<u8>, u32, u32), String> {
    let mut cmd = Command::new("grim");
    cmd.args(["-t", "png"]);
    match target {
        CaptureTarget::Output(name) if !name.is_empty() => {
            cmd.args(["-o", name]);
        }
        CaptureTarget::Region(r) => {
            cmd.args(["-g", &format!("{},{} {}x{}", r.x, r.y, r.width, r.height)]);
        }
        _ => {}
    }
    cmd.arg("-");
    let out = cmd
        .output()
        .map_err(|e| format!("Failed running grim fallback: {e}"))?;
    if !out.status.success() || out.stdout.is_empty() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            "grim fallback failed.".to_string()
        } else {
            format!("grim fallback failed: {err}")
        });
    }
    let (w, h) = read_png_dimensions(&out.stdout);
    Ok((out.stdout, w, h))
}

fn capture_dir() -> Result<PathBuf, String> {
    let home =
        user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    let dir = home.join("Pictures").join("capture");
    fs::create_dir_all(&dir).map_err(|e| format!("Failed creating capture dir: {e}"))?;
    Ok(dir)
}

fn write_last_capture_pointer(path: &Path) {
    let rt = std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir);
    let rdir = rt.join("nova");
    if fs::create_dir_all(&rdir).is_ok() {
        let _ = fs::write(
            rdir.join("last_capture_path"),
            path.to_string_lossy().as_bytes(),
        );
    }
}

pub fn validate_image_attachment_path(
    raw: &str,
    home: &Path,
) -> Result<(PathBuf, &'static str), String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("Attachment path cannot be empty.".to_string());
    }
    let canon_home =
        fs::canonicalize(home).map_err(|e| format!("Failed resolving home directory: {e}"))?;
    let canon_path =
        fs::canonicalize(trimmed).map_err(|e| format!("Attachment file not found: {e}"))?;
    if !canon_path.starts_with(&canon_home) {
        return Err("Attachment must be inside your home directory.".to_string());
    }
    let ext = canon_path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    let mime = match ext.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        other => {
            return Err(format!(
                "Unsupported attachment extension '.{other}'. Use png, jpg, jpeg, or webp."
            ));
        }
    };
    let meta = fs::metadata(&canon_path)
        .map_err(|e| format!("Failed reading attachment metadata: {e}"))?;
    if !meta.is_file() {
        return Err("Attachment path is not a regular file.".to_string());
    }
    if meta.len() > MAX_ATTACHMENT_BYTES {
        return Err("Attachment exceeds 10 MB limit.".to_string());
    }
    Ok((canon_path, mime))
}

pub async fn api_capture_screenshot(
    State(state): State<AppCore>,
    Json(raw): Json<Value>,
) -> (StatusCode, Json<Value>) {
    let req = match parse_screenshot_request(raw) {
        Ok(r) => r,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            )
        }
    };
    let wl_target = match build_capture_target(&req) {
        Ok(t) => t,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            )
        }
    };
    let copy_clip = req.copy_to_clipboard;

    let res = tokio::task::spawn_blocking(move || -> Result<Value, String> {
        let (png_bytes, width, height, backend) = match capture_rgb(&wl_target).and_then(|img| {
            let w = img.rgb.width();
            let h = img.rgb.height();
            let png = encode_rgb_png(&img.rgb)?;
            Ok((png, w, h))
        }) {
            Ok((png, w, h)) => (png, w, h, "wayland-screencopy"),
            Err(_native_err) => {
                let (png, w, h) = capture_via_grim_png(&wl_target)?;
                (png, w, h, "grim")
            }
        };

        let dir = capture_dir()?;
        let ts = Local::now().format("%Y%m%d_%H%M%S");
        let filename = format!("shot_{ts}.png");
        let mut out_path = dir.join(&filename);
        let mut final_name = filename;
        if out_path.exists() {
            let ms = Local::now().timestamp_subsec_millis();
            final_name = format!("shot_{ts}_{ms:03}.png");
            out_path = dir.join(&final_name);
        }
        fs::write(&out_path, &png_bytes).map_err(|e| format!("Failed saving screenshot: {e}"))?;
        write_last_capture_pointer(&out_path);

        let copied = if copy_clip {
            state
                .clipboard
                .copy_bytes("image/png", png_bytes.clone(), true)
                .is_ok()
        } else {
            false
        };

        Ok(json!({
            "ok": true,
            "path": out_path.to_string_lossy(),
            "filename": final_name,
            "width": width,
            "height": height,
            "sizeBytes": png_bytes.len(),
            "copied": copied,
            "backend": backend,
        }))
    })
    .await;

    match res {
        Ok(Ok(val)) => (StatusCode::OK, Json(val)),
        Ok(Err(e)) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Capture task failed: {e}") })),
        ),
    }
}

pub async fn api_capture_file_attachment(
    State(_state): State<AppCore>,
    Json(req): Json<FileAttachmentRequest>,
) -> (StatusCode, Json<Value>) {
    let raw_path = req.path;
    let res = tokio::task::spawn_blocking(move || -> Result<Value, String> {
        let home = user_home_dir()
            .ok_or_else(|| "Could not determine user home directory.".to_string())?;
        let (path, mime) = validate_image_attachment_path(&raw_path, &home)?;
        let bytes = fs::read(&path).map_err(|e| format!("Failed reading image: {e}"))?;
        let size = bytes.len() as u64;
        let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "screenshot.png".to_string());
        Ok(json!({
            "ok": true,
            "attachment": {
                "id": format!("att-{}", Uuid::new_v4().simple()),
                "name": name,
                "dataUrl": format!("data:{mime};base64,{b64}"),
                "kind": "image",
                "mimeType": mime,
                "size": size,
            }
        }))
    })
    .await;

    match res {
        Ok(Ok(val)) => (StatusCode::OK, Json(val)),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Attachment task failed: {e}") })),
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_and_validates_capture_targets() {
        let reg = build_capture_target(&ScreenshotRequest {
            target: "region".into(),
            output: None,
            x: Some(10),
            y: Some(20),
            width: Some(300),
            height: Some(200),
            copy_to_clipboard: true,
        })
        .unwrap();
        assert_eq!(
            reg,
            CaptureTarget::Region(LogicalRect {
                x: 10,
                y: 20,
                width: 300,
                height: 200
            })
        );

        assert!(build_capture_target(&ScreenshotRequest {
            target: "region".into(),
            output: None,
            x: Some(0),
            y: Some(0),
            width: Some(0),
            height: Some(100),
            copy_to_clipboard: false,
        })
        .is_err());

        let scr = build_capture_target(&ScreenshotRequest {
            target: "screen".into(),
            output: Some("eDP-1".into()),
            x: None,
            y: None,
            width: None,
            height: None,
            copy_to_clipboard: true,
        })
        .unwrap();
        assert_eq!(scr, CaptureTarget::Output("eDP-1".into()));

        assert!(build_capture_target(&ScreenshotRequest {
            target: "screen".into(),
            output: Some("../bad".into()),
            x: None,
            y: None,
            width: None,
            height: None,
            copy_to_clipboard: true,
        })
        .is_err());
    }

    #[test]
    fn validates_attachment_path_containment_and_extension() {
        let root = std::env::temp_dir().join(format!("nova-cap-att-{}", std::process::id()));
        let home = root.join("home");
        let outside = root.join("outside.png");
        let good = home.join("shot.png");
        let bad_ext = home.join("notes.txt");
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&home).unwrap();
        fs::write(&outside, b"png").unwrap();
        fs::write(&good, b"png").unwrap();
        fs::write(&bad_ext, b"txt").unwrap();

        assert!(validate_image_attachment_path(&outside.to_string_lossy(), &home).is_err());
        assert!(validate_image_attachment_path(&bad_ext.to_string_lossy(), &home).is_err());
        let (_p, mime) = validate_image_attachment_path(&good.to_string_lossy(), &home).unwrap();
        assert_eq!(mime, "image/png");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn rejects_non_object_screenshot_requests() {
        for bad in [json!([]), json!("screen"), json!(null), json!(123)] {
            assert!(
                parse_screenshot_request(bad.clone()).is_err(),
                "expected error for {bad}"
            );
        }
        let empty = parse_screenshot_request(json!({})).unwrap();
        assert_eq!(empty.target, "screen");
        assert!(empty.copy_to_clipboard);
        let region = parse_screenshot_request(json!({
            "target": "region",
            "x": 1,
            "y": 2,
            "width": 30,
            "height": 40,
            "copyToClipboard": false
        }))
        .unwrap();
        assert_eq!(region.target, "region");
        assert_eq!(region.width, Some(30));
        assert!(!region.copy_to_clipboard);
    }
}
