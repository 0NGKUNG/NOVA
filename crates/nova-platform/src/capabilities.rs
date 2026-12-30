//! Host hardware, compositor, and locale capability probing for portable production runs.

use crate::env::resolve_user_bin;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct HostCapabilities {
    pub has_battery: bool,
    pub has_backlight: bool,
    pub has_wifi: bool,
    pub has_bluetooth: bool,
    pub has_auto_rotate: bool,
    pub charge_limit_backend: String, // "sysfs" | "hp-charge-limit-rs" | "none"
    pub charge_limit_path: Option<String>,
    pub internal_monitor: String,
    pub gpu_driver: String,
    pub hypr_config_mode: String, // "lua" | "conf"
    pub default_language_codes: Vec<String>,
    pub default_holiday_country: String,
    pub wayland_screencopy: bool,
    pub wayland_virtual_pointer: bool,
    pub wayland_virtual_keyboard: bool,
    pub wayland_data_control: bool,
    pub wayland_gamma_control: bool,
    pub screen_recorder: String, // "gpu-screen-recorder" | "wf-recorder" | "wl-screenrec" | "none"
    pub annotator: String,       // "satty" | "swappy" | "none"
    pub has_vaapi: bool,
    pub native_hypr_socket: bool,
    pub native_dbus: bool,
}

fn dir_has_prefix(dir: &Path, prefix: &str) -> bool {
    fs::read_dir(dir)
        .ok()
        .map(|rd| {
            rd.flatten()
                .any(|e| e.file_name().to_string_lossy().starts_with(prefix))
        })
        .unwrap_or(false)
}

fn dir_non_empty(dir: &Path) -> bool {
    fs::read_dir(dir)
        .ok()
        .map(|mut rd| rd.next().is_some())
        .unwrap_or(false)
}

/// Parses POSIX `LANG` (e.g. `th_TH.UTF-8`, `en_US.UTF-8`, `ja_JP.UTF-8`) into BCP-47 speech codes.
pub fn detect_language_codes_from_env(lang: Option<&str>) -> Vec<String> {
    let raw = lang
        .unwrap_or("")
        .trim()
        .split('.')
        .next()
        .unwrap_or("")
        .split('@')
        .next()
        .unwrap_or("")
        .trim();
    if raw.is_empty() || raw.eq_ignore_ascii_case("C") || raw.eq_ignore_ascii_case("POSIX") {
        return vec!["en-US".to_string()];
    }
    let normalized = raw.replace('_', "-");
    if normalized.to_ascii_lowercase().starts_with("en") {
        vec![normalized]
    } else {
        vec![normalized, "en-US".to_string()]
    }
}

/// Extracts ISO-3166 country code from POSIX `LANG` (e.g. `th_TH.UTF-8` -> `TH`), else `GLOBAL`.
pub fn detect_holiday_country_from_env(lang: Option<&str>) -> String {
    let raw = lang
        .unwrap_or("")
        .trim()
        .split('.')
        .next()
        .unwrap_or("")
        .split('@')
        .next()
        .unwrap_or("")
        .trim();
    if let Some((_lang, region)) = raw.split_once('_') {
        let code = region.trim().to_ascii_uppercase();
        if code.len() == 2 && code.chars().all(|c| c.is_ascii_alphabetic()) {
            return code;
        }
    }
    "GLOBAL".to_string()
}

pub fn detect_hypr_config_mode() -> &'static str {
    let cfg_base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| nova_core::fs_utils::user_home_dir().map(|h| h.join(".config")));
    if let Some(base) = cfg_base {
        if base.join("hypr").join("hyprland.lua").is_file() {
            return "lua";
        }
    }
    "conf"
}

pub fn detect_charge_limit_backend() -> (String, Option<String>) {
    if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
        for entry in rd.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if !name.starts_with("BAT") {
                continue;
            }
            let base = entry.path();
            for file in ["charge_control_end_threshold", "charge_stop_threshold"] {
                let cand = base.join(file);
                if cand.is_file() {
                    return (
                        "sysfs".to_string(),
                        Some(cand.to_string_lossy().to_string()),
                    );
                }
            }
        }
    }
    let hp_resolved = resolve_user_bin("hp-charge-limit-rs");
    if Path::new(&hp_resolved).is_file() || Path::new("/usr/bin/hp-charge-limit-rs").is_file() {
        return ("hp-charge-limit-rs".to_string(), None);
    }
    ("none".to_string(), None)
}

fn detect_has_wifi() -> bool {
    fs::read_dir("/sys/class/net")
        .ok()
        .map(|rd| {
            rd.flatten()
                .any(|e| e.path().join("wireless").exists() || e.path().join("phy80211").exists())
        })
        .unwrap_or(false)
}

fn detect_has_auto_rotate() -> bool {
    let Ok(out) = Command::new("systemctl")
        .args([
            "--user",
            "list-unit-files",
            "auto-rotate.service",
            "--no-legend",
        ])
        .output()
    else {
        return false;
    };
    out.status.success() && !String::from_utf8_lossy(&out.stdout).trim().is_empty()
}

fn detect_gpu_driver() -> String {
    let Ok(rd) = fs::read_dir("/sys/class/drm") else {
        return String::new();
    };
    let mut fallback = String::new();
    for entry in rd.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.starts_with("card") || name.contains('-') {
            continue;
        }
        let drv_link = entry.path().join("device").join("driver");
        if let Ok(target) = fs::read_link(drv_link) {
            if let Some(drv) = target.file_name().map(|n| n.to_string_lossy().to_string()) {
                if matches!(drv.as_str(), "xe" | "i915" | "amdgpu" | "nvidia") {
                    return drv;
                }
                if fallback.is_empty() {
                    fallback = drv;
                }
            }
        }
    }
    fallback
}

fn detect_internal_monitor() -> String {
    let Ok(Value::Array(mons)) = crate::hyprland_socket::hypr_json("monitors all") else {
        return String::new();
    };
    let mut first_name = String::new();
    for m in mons {
        let name = m
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        if name.is_empty() {
            continue;
        }
        if first_name.is_empty() {
            first_name = name.clone();
        }
        if name.starts_with("eDP-") || name.starts_with("LVDS-") {
            return name;
        }
    }
    first_name
}

fn detect_first_bin(candidates: &[&str]) -> String {
    for &bin in candidates {
        let resolved = resolve_user_bin(bin);
        if Path::new(&resolved).is_file() {
            return bin.to_string();
        }
    }
    "none".to_string()
}

pub fn probe_host_capabilities() -> HostCapabilities {
    let lang = std::env::var("LC_ALL")
        .or_else(|_| std::env::var("LANG"))
        .ok();
    let (charge_limit_backend, charge_limit_path) = detect_charge_limit_backend();
    let wl = crate::wayland::probe_wayland_capabilities();
    let vaapi = crate::vaapi::probe_vaapi();
    HostCapabilities {
        has_battery: dir_has_prefix(Path::new("/sys/class/power_supply"), "BAT"),
        has_backlight: dir_non_empty(Path::new("/sys/class/backlight")),
        has_wifi: detect_has_wifi(),
        has_bluetooth: dir_non_empty(Path::new("/sys/class/bluetooth")),
        has_auto_rotate: detect_has_auto_rotate(),
        charge_limit_backend,
        charge_limit_path,
        internal_monitor: detect_internal_monitor(),
        gpu_driver: detect_gpu_driver(),
        hypr_config_mode: detect_hypr_config_mode().to_string(),
        default_language_codes: detect_language_codes_from_env(lang.as_deref()),
        default_holiday_country: detect_holiday_country_from_env(lang.as_deref()),
        wayland_screencopy: wl.screencopy,
        wayland_virtual_pointer: wl.virtual_pointer,
        wayland_virtual_keyboard: wl.virtual_keyboard,
        wayland_data_control: wl.data_control,
        wayland_gamma_control: wl.gamma_control,
        screen_recorder: if vaapi.available {
            "nova-vaapi".to_string()
        } else {
            "nova-sw".to_string()
        },
        annotator: detect_first_bin(&["satty", "swappy"]),
        has_vaapi: vaapi.available,
        native_hypr_socket: crate::hyprland_socket::socket_path().is_some(),
        native_dbus: Path::new("/run/dbus/system_bus_socket").exists(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_locale_language_codes_and_holiday_country() {
        assert_eq!(
            detect_language_codes_from_env(Some("th_TH.UTF-8")),
            vec!["th-TH", "en-US"]
        );
        assert_eq!(
            detect_language_codes_from_env(Some("en_US.UTF-8")),
            vec!["en-US"]
        );
        assert_eq!(
            detect_language_codes_from_env(Some("ja_JP.UTF-8")),
            vec!["ja-JP", "en-US"]
        );
        assert_eq!(detect_language_codes_from_env(Some("C")), vec!["en-US"]);

        assert_eq!(detect_holiday_country_from_env(Some("th_TH.UTF-8")), "TH");
        assert_eq!(detect_holiday_country_from_env(Some("en_US.UTF-8")), "US");
        assert_eq!(detect_holiday_country_from_env(Some("C")), "GLOBAL");
        assert_eq!(detect_holiday_country_from_env(None), "GLOBAL");
    }
}
