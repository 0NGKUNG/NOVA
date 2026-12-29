//! Direct `sysfs` backlight reader & `org.freedesktop.login1.Session.SetBrightness` writer.
//! Replaces `brightnessctl` with zero subprocess spawning.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use zbus::OwnedObjectPath;

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct BacklightInfo {
    pub device: String,
    pub brightness: u32,
    pub max_brightness: u32,
    pub percent: u8,
}

fn read_u32_file(path: &Path) -> Result<u32, String> {
    let raw =
        fs::read_to_string(path).map_err(|e| format!("Failed reading {}: {e}", path.display()))?;
    raw.trim()
        .parse::<u32>()
        .map_err(|e| format!("Invalid integer in {}: {e}", path.display()))
}

pub fn discover_backlight_device() -> Option<(String, PathBuf)> {
    let base = Path::new("/sys/class/backlight");
    let rd = fs::read_dir(base).ok()?;
    let mut candidates: Vec<(u8, String, PathBuf)> = Vec::new();
    for entry in rd.flatten() {
        let path = entry.path();
        if !path.join("brightness").is_file() || !path.join("max_brightness").is_file() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        let rank = if name == "intel_backlight" {
            0
        } else if name.starts_with("amdgpu_bl") {
            1
        } else if name.starts_with("acpi_video") {
            2
        } else {
            3
        };
        candidates.push((rank, name, path));
    }
    candidates.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    candidates.into_iter().next().map(|(_, n, p)| (n, p))
}

pub fn raw_to_percent(cur: u32, max: u32) -> u8 {
    if max == 0 {
        return 0;
    }
    let pct = ((cur as u64).saturating_mul(100) + (max as u64 / 2)) / max as u64;
    pct.min(100) as u8
}

pub fn percent_to_raw(pct: u8, max: u32) -> u32 {
    if max == 0 {
        return 0;
    }
    let clamped = pct.clamp(1, 100) as u64;
    let raw = (clamped.saturating_mul(max as u64) + 50) / 100;
    raw.clamp(1, max as u64) as u32
}

pub fn read_backlight() -> Result<BacklightInfo, String> {
    let (device, dir) =
        discover_backlight_device().ok_or_else(|| "No backlight device found.".to_string())?;
    let max_brightness = read_u32_file(&dir.join("max_brightness"))?;
    let brightness = read_u32_file(&dir.join("brightness"))?;
    Ok(BacklightInfo {
        device,
        brightness,
        max_brightness,
        percent: raw_to_percent(brightness, max_brightness),
    })
}

fn current_uid_num() -> u32 {
    crate::hyprland_socket::current_uid()
        .and_then(|s| s.parse::<u32>().ok())
        .unwrap_or(1000)
}

pub async fn resolve_logind_session_path(conn: &zbus::Connection) -> OwnedObjectPath {
    let fallback = OwnedObjectPath::try_from("/org/freedesktop/login1/session/auto").unwrap();
    let uid = current_uid_num();
    let Ok(reply) = conn
        .call_method(
            Some("org.freedesktop.login1"),
            "/org/freedesktop/login1",
            Some("org.freedesktop.login1.Manager"),
            "ListSessions",
            &(),
        )
        .await
    else {
        return fallback;
    };
    let Ok(sessions) = reply
        .body()
        .deserialize::<Vec<(String, u32, String, String, OwnedObjectPath)>>()
    else {
        return fallback;
    };
    // Prefer active seat session for current UID (e.g. seat0 over SSH/background session)
    if let Some((_, _, _, _, path)) = sessions
        .iter()
        .find(|(_, s_uid, _, seat, _)| *s_uid == uid && !seat.is_empty())
    {
        return path.clone();
    }
    if let Some((_, _, _, _, path)) = sessions.iter().find(|(_, s_uid, _, _, _)| *s_uid == uid) {
        return path.clone();
    }
    fallback
}

pub async fn set_brightness_raw(raw: u32) -> Result<BacklightInfo, String> {
    let current = read_backlight()?;
    let target = raw.min(current.max_brightness);
    let conn = zbus::Connection::system()
        .await
        .map_err(|e| format!("System D-Bus unavailable: {e}"))?;
    let session_path = resolve_logind_session_path(&conn).await;
    conn.call_method(
        Some("org.freedesktop.login1"),
        session_path,
        Some("org.freedesktop.login1.Session"),
        "SetBrightness",
        &("backlight", current.device.as_str(), target),
    )
    .await
    .map_err(|e| format!("logind SetBrightness failed: {e}"))?;
    read_backlight()
}

pub async fn set_brightness_percent(pct: u8) -> Result<BacklightInfo, String> {
    let current = read_backlight()?;
    let raw = percent_to_raw(pct.clamp(5, 100), current.max_brightness);
    set_brightness_raw(raw).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_percent_and_raw_cleanly() {
        assert_eq!(raw_to_percent(0, 400), 0);
        assert_eq!(raw_to_percent(200, 400), 50);
        assert_eq!(raw_to_percent(400, 400), 100);
        assert_eq!(raw_to_percent(164, 400), 41);
        assert_eq!(percent_to_raw(50, 400), 200);
        assert_eq!(percent_to_raw(100, 400), 400);
        assert_eq!(percent_to_raw(5, 400), 20);
        assert_eq!(percent_to_raw(30, 400), 120);
    }
}
