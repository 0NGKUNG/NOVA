//! Native `org.freedesktop.UPower.PowerProfiles` D-Bus client & Power Saver preset controller.
//! Replaces `powerprofilesctl` and external `power-saver.sh` spawning.

use crate::compositor::HyprConfigMode;
use crate::dbus::backlight;
use crate::hyprland_socket::{hypr_eval, hypr_keyword, runtime_dir};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;
use zbus::{OwnedVariant, Variant};

const PROFILES_CANDIDATES: &[(&str, &str)] = &[
    (
        "org.freedesktop.UPower.PowerProfiles",
        "/org/freedesktop/UPower/PowerProfiles",
    ),
    ("net.hadess.PowerProfiles", "/net/hadess/PowerProfiles"),
];

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerSaverConfig {
    pub internal_monitor: String,
    pub mode_saver: String,
    pub mode_normal: String,
    pub scale: f64,
}

impl Default for PowerSaverConfig {
    fn default() -> Self {
        Self {
            internal_monitor: "eDP-1".to_string(),
            mode_saver: "2880x1800@48".to_string(),
            mode_normal: "2880x1800@120".to_string(),
            scale: 2.0,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerSaverStatus {
    pub ok: bool,
    pub active: bool,
    pub profile: String,
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct PowerSaverStateFile {
    active: bool,
    saved_brightness: Option<u32>,
}

fn state_file_path() -> Option<PathBuf> {
    runtime_dir().map(|rt| rt.join("nova-power-saver.json"))
}

fn legacy_flag_path() -> Option<PathBuf> {
    runtime_dir().map(|rt| rt.join("power-saver.active"))
}

fn read_state_file() -> PowerSaverStateFile {
    if let Some(p) = state_file_path() {
        if let Ok(raw) = fs::read_to_string(&p) {
            if let Ok(st) = serde_json::from_str::<PowerSaverStateFile>(&raw) {
                return st;
            }
        }
    }
    if legacy_flag_path().is_some_and(|p| p.exists()) {
        return PowerSaverStateFile {
            active: true,
            saved_brightness: None,
        };
    }
    PowerSaverStateFile::default()
}

fn write_state_file(st: &PowerSaverStateFile) {
    if let Some(p) = state_file_path() {
        if let Ok(raw) = serde_json::to_string(st) {
            let _ = fs::write(p, raw);
        }
    }
}

fn clear_state_files() {
    if let Some(p) = state_file_path() {
        let _ = fs::remove_file(p);
    }
    if let Some(p) = legacy_flag_path() {
        let _ = fs::remove_file(p);
    }
}

pub async fn get_active_profile() -> Result<String, String> {
    let conn = zbus::Connection::system()
        .await
        .map_err(|e| format!("System D-Bus unavailable: {e}"))?;
    let mut last_err = String::new();
    for &(dest, path) in PROFILES_CANDIDATES {
        match conn
            .call_method(
                Some(dest),
                path,
                Some("org.freedesktop.DBus.Properties"),
                "Get",
                &(dest, "ActiveProfile"),
            )
            .await
        {
            Ok(reply) => {
                let val: OwnedVariant = reply
                    .body()
                    .deserialize()
                    .map_err(|e| format!("Failed parsing ActiveProfile: {e}"))?;
                let profile = String::try_from(val)
                    .map_err(|e| format!("ActiveProfile is not a string: {e}"))?;
                return Ok(profile);
            }
            Err(e) => last_err = e.to_string(),
        }
    }
    Err(format!("PowerProfiles D-Bus unavailable: {last_err}"))
}

pub async fn set_active_profile(profile: &str) -> Result<(), String> {
    let clean = profile.trim();
    if !matches!(clean, "power-saver" | "balanced" | "performance") {
        return Err(format!("Invalid power profile: '{clean}'"));
    }
    let conn = zbus::Connection::system()
        .await
        .map_err(|e| format!("System D-Bus unavailable: {e}"))?;
    let mut last_err = String::new();
    for &(dest, path) in PROFILES_CANDIDATES {
        match conn
            .call_method(
                Some(dest),
                path,
                Some("org.freedesktop.DBus.Properties"),
                "Set",
                &(dest, "ActiveProfile", Variant::from(clean)),
            )
            .await
        {
            Ok(_) => return Ok(()),
            Err(e) => last_err = e.to_string(),
        }
    }
    Err(format!(
        "Failed setting power profile '{clean}': {last_err}"
    ))
}

fn is_safe_mon_token(s: &str) -> bool {
    !s.is_empty()
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | '@' | 'x'))
}

fn apply_internal_refresh_mode(monitor: &str, mode_str: &str, scale: f64) {
    let mon = monitor.trim();
    let mode_clean = mode_str.trim().trim_end_matches("Hz");
    if !is_safe_mon_token(mon) || !is_safe_mon_token(mode_clean) {
        return;
    }
    let sc = scale.clamp(0.5, 3.0);
    let hypr_mode = HyprConfigMode::detect();
    if hypr_mode == HyprConfigMode::Lua {
        let lua = format!(
            "hl.monitor({{ output = \"{mon}\", mode = \"{mode_clean}\", position = \"auto\", scale = {sc} }})"
        );
        let _ = hypr_eval(&lua);
    } else {
        let _ = hypr_keyword("monitor", &format!("{mon}, {mode_clean}, auto, {sc}"));
    }
}

pub async fn power_saver_status() -> PowerSaverStatus {
    let st = read_state_file();
    let profile = get_active_profile().await.unwrap_or_default();
    let active = st.active || profile == "power-saver";
    PowerSaverStatus {
        ok: true,
        active,
        profile,
    }
}

pub async fn set_power_saver(
    enabled: bool,
    cfg: &PowerSaverConfig,
) -> Result<PowerSaverStatus, String> {
    if enabled {
        let prev = read_state_file();
        if prev.active {
            return Ok(power_saver_status().await);
        }
        set_active_profile("power-saver").await?;
        let mut saved_brightness = None;
        if let Ok(bl) = backlight::read_backlight() {
            if bl.percent > 30 {
                saved_brightness = Some(bl.brightness);
                let _ = backlight::set_brightness_percent(30).await;
            }
        }
        apply_internal_refresh_mode(&cfg.internal_monitor, &cfg.mode_saver, cfg.scale);
        write_state_file(&PowerSaverStateFile {
            active: true,
            saved_brightness,
        });
        Ok(PowerSaverStatus {
            ok: true,
            active: true,
            profile: "power-saver".to_string(),
        })
    } else {
        let prev = read_state_file();
        set_active_profile("balanced").await?;
        if let Some(raw) = prev.saved_brightness {
            let _ = backlight::set_brightness_raw(raw).await;
        }
        apply_internal_refresh_mode(&cfg.internal_monitor, &cfg.mode_normal, cfg.scale);
        clear_state_files();
        Ok(PowerSaverStatus {
            ok: true,
            active: false,
            profile: "balanced".to_string(),
        })
    }
}
