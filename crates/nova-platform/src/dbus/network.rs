//! Native `org.freedesktop.NetworkManager` D-Bus Wi-Fi controller.
//! Replaces `nmcli` and `shell/scripts/nova-wifi-helper.py` with zero argv secret leakage.

use serde::Serialize;
use std::collections::HashMap;
use std::time::{Duration, Instant};
use zbus::{OwnedObjectPath, OwnedVariant, Variant};

const NM_BUS: &str = "org.freedesktop.NetworkManager";
const NM_PATH: &str = "/org/freedesktop/NetworkManager";
const NM_SETTINGS_PATH: &str = "/org/freedesktop/NetworkManager/Settings";
const NM_IFACE: &str = "org.freedesktop.NetworkManager";
const SETTINGS_IFACE: &str = "org.freedesktop.NetworkManager.Settings";
const CONN_IFACE: &str = "org.freedesktop.NetworkManager.Settings.Connection";
const DEV_IFACE: &str = "org.freedesktop.NetworkManager.Device";
const WIFI_IFACE: &str = "org.freedesktop.NetworkManager.Device.Wireless";
const AP_IFACE: &str = "org.freedesktop.NetworkManager.AccessPoint";
const AC_IFACE: &str = "org.freedesktop.NetworkManager.Connection.Active";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";

const NM_DEVICE_TYPE_WIFI: u32 = 2;
const NM_AC_STATE_ACTIVATED: u32 = 2;
const NM_AC_STATE_DEACTIVATED: u32 = 4;

type NmSettings = HashMap<String, HashMap<String, OwnedVariant>>;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WifiActionResult {
    pub ok: bool,
    pub status: String, // "ok" | "need_psk" | "auth_failed" | "error"
    pub message: String,
    pub ssid: String,
}

impl WifiActionResult {
    fn ok(ssid: &str, msg: &str) -> Self {
        Self {
            ok: true,
            status: "ok".to_string(),
            message: msg.to_string(),
            ssid: ssid.to_string(),
        }
    }
    fn need_psk(ssid: &str) -> Self {
        Self {
            ok: false,
            status: "need_psk".to_string(),
            message: "Password required".to_string(),
            ssid: ssid.to_string(),
        }
    }
    fn auth_failed(ssid: &str, msg: &str) -> Self {
        Self {
            ok: false,
            status: "auth_failed".to_string(),
            message: msg.to_string(),
            ssid: ssid.to_string(),
        }
    }
    fn err(ssid: &str, msg: impl Into<String>) -> Self {
        Self {
            ok: false,
            status: "error".to_string(),
            message: msg.into(),
            ssid: ssid.to_string(),
        }
    }
}

pub fn is_valid_iface(raw: &str) -> bool {
    !raw.is_empty()
        && raw
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | ':' | '-'))
}

pub fn is_secrets_err(msg: &str) -> bool {
    let low = msg.to_ascii_lowercase();
    [
        "nosecrets",
        "secret",
        "password",
        "auth",
        "key-mgmt",
        "security",
    ]
    .iter()
    .any(|k| low.contains(k))
}

fn short_err(err: &str, fallback: &str) -> String {
    let trimmed = err
        .lines()
        .map(str::trim)
        .rfind(|l| !l.is_empty())
        .unwrap_or(fallback);
    trimmed.chars().take(96).collect()
}

fn ssid_bytes_to_str(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).to_string()
}

async fn get_prop(
    conn: &zbus::Connection,
    path: &str,
    iface: &str,
    prop: &str,
) -> Result<OwnedVariant, zbus::Error> {
    let reply = conn
        .call_method(Some(NM_BUS), path, Some(PROPS_IFACE), "Get", &(iface, prop))
        .await?;
    reply.body().deserialize::<OwnedVariant>()
}

fn var_u32(v: &OwnedVariant) -> u32 {
    u32::try_from(v.clone())
        .or_else(|_| i32::try_from(v.clone()).map(|n| n.max(0) as u32))
        .or_else(|_| u8::try_from(v.clone()).map(|n| n as u32))
        .unwrap_or(0)
}

async fn find_wifi_device(
    conn: &zbus::Connection,
    preferred_iface: &str,
) -> Option<OwnedObjectPath> {
    let reply = conn
        .call_method(Some(NM_BUS), NM_PATH, Some(NM_IFACE), "GetDevices", &())
        .await
        .ok()?;
    let devices = reply.body().deserialize::<Vec<OwnedObjectPath>>().ok()?;
    let mut fallback: Option<OwnedObjectPath> = None;
    for dev in devices {
        let Ok(dt) = get_prop(conn, dev.as_str(), DEV_IFACE, "DeviceType").await else {
            continue;
        };
        if var_u32(&dt) != NM_DEVICE_TYPE_WIFI {
            continue;
        }
        let iface = get_prop(conn, dev.as_str(), DEV_IFACE, "Interface")
            .await
            .ok()
            .and_then(|v| String::try_from(v).ok())
            .unwrap_or_default();
        if !preferred_iface.is_empty() && iface == preferred_iface {
            return Some(dev);
        }
        if fallback.is_none() {
            fallback = Some(dev);
        }
    }
    fallback
}

async fn find_active_wifi_device(
    conn: &zbus::Connection,
    preferred_iface: &str,
) -> Option<OwnedObjectPath> {
    let reply = conn
        .call_method(Some(NM_BUS), NM_PATH, Some(NM_IFACE), "GetDevices", &())
        .await
        .ok()?;
    let devices = reply.body().deserialize::<Vec<OwnedObjectPath>>().ok()?;
    for dev in devices {
        let Ok(dt) = get_prop(conn, dev.as_str(), DEV_IFACE, "DeviceType").await else {
            continue;
        };
        if var_u32(&dt) != NM_DEVICE_TYPE_WIFI {
            continue;
        }
        let iface = get_prop(conn, dev.as_str(), DEV_IFACE, "Interface")
            .await
            .ok()
            .and_then(|v| String::try_from(v).ok())
            .unwrap_or_default();
        if !preferred_iface.is_empty() && iface != preferred_iface {
            continue;
        }
        let state = get_prop(conn, dev.as_str(), DEV_IFACE, "State")
            .await
            .map(|v| var_u32(&v))
            .unwrap_or(0);
        let ac = get_prop(conn, dev.as_str(), DEV_IFACE, "ActiveConnection")
            .await
            .ok()
            .and_then(|v| OwnedObjectPath::try_from(v).ok())
            .map(|p| p.to_string())
            .unwrap_or_else(|| "/".to_string());
        if state >= 100 || ac != "/" {
            return Some(dev);
        }
    }
    None
}

async fn find_wifi_profiles(
    conn: &zbus::Connection,
    ssid: &str,
) -> Vec<(OwnedObjectPath, NmSettings)> {
    let Ok(reply) = conn
        .call_method(
            Some(NM_BUS),
            NM_SETTINGS_PATH,
            Some(SETTINGS_IFACE),
            "ListConnections",
            &(),
        )
        .await
    else {
        return Vec::new();
    };
    let Ok(paths) = reply.body().deserialize::<Vec<OwnedObjectPath>>() else {
        return Vec::new();
    };
    let mut matches = Vec::new();
    for path in paths {
        let Ok(cfg_reply) = conn
            .call_method(
                Some(NM_BUS),
                path.as_ref(),
                Some(CONN_IFACE),
                "GetSettings",
                &(),
            )
            .await
        else {
            continue;
        };
        let Ok(cfg) = cfg_reply.body().deserialize::<NmSettings>() else {
            continue;
        };
        let is_wifi = cfg
            .get("connection")
            .and_then(|c| c.get("type"))
            .and_then(|v| String::try_from(v.clone()).ok())
            .is_some_and(|t| t == "802-11-wireless");
        if !is_wifi {
            continue;
        }
        let prof_ssid = cfg
            .get("802-11-wireless")
            .and_then(|w| w.get("ssid"))
            .and_then(|v| Vec::<u8>::try_from(v.clone()).ok())
            .map(|b| ssid_bytes_to_str(&b))
            .unwrap_or_default();
        if prof_ssid == ssid {
            matches.push((path, cfg));
        }
    }
    matches
}

async fn find_best_ap(
    conn: &zbus::Connection,
    dev_path: &OwnedObjectPath,
    ssid: &str,
) -> (OwnedObjectPath, u32) {
    let root_path = OwnedObjectPath::try_from("/").unwrap();
    let Ok(reply) = conn
        .call_method(
            Some(NM_BUS),
            dev_path.as_ref(),
            Some(WIFI_IFACE),
            "GetAllAccessPoints",
            &(),
        )
        .await
    else {
        return (root_path, 0);
    };
    let Ok(aps) = reply.body().deserialize::<Vec<OwnedObjectPath>>() else {
        return (root_path, 0);
    };
    let mut best_path = root_path;
    let mut best_strength: i32 = -1;
    let mut best_flags: u32 = 0;
    for ap in aps {
        let Ok(ssid_var) = get_prop(conn, ap.as_str(), AP_IFACE, "Ssid").await else {
            continue;
        };
        let Ok(raw_ssid) = Vec::<u8>::try_from(ssid_var) else {
            continue;
        };
        if ssid_bytes_to_str(&raw_ssid) != ssid {
            continue;
        }
        let strength = get_prop(conn, ap.as_str(), AP_IFACE, "Strength")
            .await
            .map(|v| var_u32(&v) as i32)
            .unwrap_or(0);
        if strength > best_strength {
            let f1 = get_prop(conn, ap.as_str(), AP_IFACE, "Flags")
                .await
                .map(|v| var_u32(&v))
                .unwrap_or(0);
            let f2 = get_prop(conn, ap.as_str(), AP_IFACE, "WpaFlags")
                .await
                .map(|v| var_u32(&v))
                .unwrap_or(0);
            let f3 = get_prop(conn, ap.as_str(), AP_IFACE, "RsnFlags")
                .await
                .map(|v| var_u32(&v))
                .unwrap_or(0);
            best_strength = strength;
            best_flags = f1 | f2 | f3;
            best_path = ap;
        }
    }
    (best_path, best_flags)
}

async fn wait_for_activation(
    conn: &zbus::Connection,
    ac_path: &OwnedObjectPath,
    timeout: Duration,
) -> (&'static str, String) {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        match get_prop(conn, ac_path.as_str(), AC_IFACE, "State").await {
            Ok(st_var) => {
                let state = var_u32(&st_var);
                if state == NM_AC_STATE_ACTIVATED {
                    return ("ok", "Connected".to_string());
                }
                if state == NM_AC_STATE_DEACTIVATED {
                    let reason = get_prop(conn, ac_path.as_str(), AC_IFACE, "StateReason")
                        .await
                        .map(|v| var_u32(&v))
                        .unwrap_or(0);
                    if reason == 7 || reason == 10 {
                        return (
                            "secrets",
                            "Wrong password or authentication failed".to_string(),
                        );
                    }
                    let msg = if reason > 0 {
                        format!("Connection failed (reason {reason})")
                    } else {
                        "Connection failed".to_string()
                    };
                    return ("error", msg);
                }
            }
            Err(_) => {
                return (
                    "secrets",
                    "Authentication failed or connection dropped".to_string(),
                );
            }
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    ("timeout", "Connection timed out".to_string())
}

pub fn strip_readonly_ip_fields(cfg: &mut NmSettings) {
    for sec in ["ipv4", "ipv6"] {
        if let Some(map) = cfg.get_mut(sec) {
            for key in ["addresses", "routes", "address-data", "route-data"] {
                map.remove(key);
            }
        }
    }
}

pub async fn wifi_rescan() -> Result<(), String> {
    let conn = zbus::Connection::system()
        .await
        .map_err(|e| format!("System D-Bus unavailable: {e}"))?;
    let dev = find_wifi_device(&conn, "")
        .await
        .ok_or_else(|| "No Wi-Fi adapter found".to_string())?;
    let opts: HashMap<&str, Variant<'_>> = HashMap::new();
    conn.call_method(
        Some(NM_BUS),
        dev.as_ref(),
        Some(WIFI_IFACE),
        "RequestScan",
        &(opts,),
    )
    .await
    .map_err(|e| format!("Wi-Fi rescan failed: {e}"))?;
    Ok(())
}

pub async fn wifi_connect(ssid: &str) -> WifiActionResult {
    let clean = ssid.trim();
    if clean.is_empty() {
        return WifiActionResult::err("", "Missing SSID");
    }
    let conn = match zbus::Connection::system().await {
        Ok(c) => c,
        Err(e) => return WifiActionResult::err(clean, format!("System D-Bus unavailable: {e}")),
    };
    let Some(dev) = find_wifi_device(&conn, "").await else {
        return WifiActionResult::err(clean, "No Wi-Fi adapter found");
    };
    let (ap_path, sec_flags) = find_best_ap(&conn, &dev, clean).await;
    let profiles = find_wifi_profiles(&conn, clean).await;
    if let Some((conn_path, _)) = profiles.first() {
        let reply = conn
            .call_method(
                Some(NM_BUS),
                NM_PATH,
                Some(NM_IFACE),
                "ActivateConnection",
                &(conn_path.as_ref(), dev.as_ref(), ap_path.as_ref()),
            )
            .await;
        let ac_path = match reply {
            Ok(r) => match r.body().deserialize::<OwnedObjectPath>() {
                Ok(p) => p,
                Err(e) => return WifiActionResult::err(clean, e.to_string()),
            },
            Err(e) => {
                let s = e.to_string();
                if is_secrets_err(&s) {
                    return WifiActionResult::need_psk(clean);
                }
                return WifiActionResult::err(clean, short_err(&s, "Connection failed"));
            }
        };
        let (st, msg) = wait_for_activation(&conn, &ac_path, Duration::from_secs(20)).await;
        return match st {
            "ok" => WifiActionResult::ok(clean, &msg),
            "secrets" => WifiActionResult::need_psk(clean),
            _ => WifiActionResult::err(clean, msg),
        };
    }

    if sec_flags != 0 {
        return WifiActionResult::need_psk(clean);
    }

    // Open Wi-Fi network
    let id_uuid = uuid::Uuid::new_v4().to_string();
    let ssid_bytes: Vec<u8> = clean.as_bytes().to_vec();
    let mut c_sec: HashMap<&str, Variant<'_>> = HashMap::new();
    c_sec.insert("id", Variant::from(clean));
    c_sec.insert("type", Variant::from("802-11-wireless"));
    c_sec.insert("uuid", Variant::from(id_uuid.as_str()));
    c_sec.insert("autoconnect", Variant::from(true));

    let mut w_sec: HashMap<&str, Variant<'_>> = HashMap::new();
    w_sec.insert("ssid", Variant::from(ssid_bytes));
    w_sec.insert("mode", Variant::from("infrastructure"));

    let mut cfg: HashMap<&str, HashMap<&str, Variant<'_>>> = HashMap::new();
    cfg.insert("connection", c_sec);
    cfg.insert("802-11-wireless", w_sec);

    let reply = conn
        .call_method(
            Some(NM_BUS),
            NM_PATH,
            Some(NM_IFACE),
            "AddAndActivateConnection",
            &(cfg, dev.as_ref(), ap_path.as_ref()),
        )
        .await;
    let ac_path = match reply {
        Ok(r) => match r.body().deserialize::<(OwnedObjectPath, OwnedObjectPath)>() {
            Ok((_, ac)) => ac,
            Err(e) => return WifiActionResult::err(clean, e.to_string()),
        },
        Err(e) => {
            let s = e.to_string();
            if is_secrets_err(&s) {
                return WifiActionResult::need_psk(clean);
            }
            return WifiActionResult::err(clean, short_err(&s, "Connection failed"));
        }
    };
    let (st, msg) = wait_for_activation(&conn, &ac_path, Duration::from_secs(20)).await;
    match st {
        "ok" => WifiActionResult::ok(clean, &msg),
        "secrets" => WifiActionResult::need_psk(clean),
        _ => WifiActionResult::err(clean, msg),
    }
}

pub async fn wifi_connect_psk(ssid: &str, psk: &str) -> WifiActionResult {
    let clean = ssid.trim();
    if clean.is_empty() {
        return WifiActionResult::err("", "Missing SSID");
    }
    if psk.is_empty() {
        return WifiActionResult::err(clean, "Enter a password");
    }
    let conn = match zbus::Connection::system().await {
        Ok(c) => c,
        Err(e) => return WifiActionResult::err(clean, format!("System D-Bus unavailable: {e}")),
    };
    let Some(dev) = find_wifi_device(&conn, "").await else {
        return WifiActionResult::err(clean, "No Wi-Fi adapter found");
    };
    let (ap_path, _) = find_best_ap(&conn, &dev, clean).await;
    let profiles = find_wifi_profiles(&conn, clean).await;

    if let Some((existing_path, existing_cfg)) = profiles.into_iter().next() {
        let mut prev_cfg = existing_cfg.clone();
        strip_readonly_ip_fields(&mut prev_cfg);
        let mut updated = prev_cfg.clone();
        let sec = updated
            .entry("802-11-wireless-security".to_string())
            .or_default();
        sec.insert(
            "key-mgmt".to_string(),
            OwnedVariant::try_from(Variant::from("wpa-psk")).unwrap(),
        );
        sec.insert(
            "psk".to_string(),
            OwnedVariant::try_from(Variant::from(psk)).unwrap(),
        );

        if let Err(e) = conn
            .call_method(
                Some(NM_BUS),
                existing_path.as_ref(),
                Some(CONN_IFACE),
                "Update",
                &(updated,),
            )
            .await
        {
            let _ = conn
                .call_method(
                    Some(NM_BUS),
                    existing_path.as_ref(),
                    Some(CONN_IFACE),
                    "Update",
                    &(prev_cfg,),
                )
                .await;
            let s = e.to_string();
            return if is_secrets_err(&s) {
                WifiActionResult::auth_failed(clean, "Wrong password or authentication failed")
            } else {
                WifiActionResult::err(clean, short_err(&s, "Connection failed"))
            };
        }

        let ac_path = match conn
            .call_method(
                Some(NM_BUS),
                NM_PATH,
                Some(NM_IFACE),
                "ActivateConnection",
                &(existing_path.as_ref(), dev.as_ref(), ap_path.as_ref()),
            )
            .await
        {
            Ok(r) => match r.body().deserialize::<OwnedObjectPath>() {
                Ok(p) => p,
                Err(e) => return WifiActionResult::err(clean, e.to_string()),
            },
            Err(e) => {
                let _ = conn
                    .call_method(
                        Some(NM_BUS),
                        existing_path.as_ref(),
                        Some(CONN_IFACE),
                        "Update",
                        &(prev_cfg,),
                    )
                    .await;
                let s = e.to_string();
                return if is_secrets_err(&s) {
                    WifiActionResult::auth_failed(clean, "Wrong password or authentication failed")
                } else {
                    WifiActionResult::err(clean, short_err(&s, "Connection failed"))
                };
            }
        };
        let (st, msg) = wait_for_activation(&conn, &ac_path, Duration::from_secs(25)).await;
        if st == "ok" {
            return WifiActionResult::ok(clean, &msg);
        }
        if st == "secrets" {
            let _ = conn
                .call_method(
                    Some(NM_BUS),
                    existing_path.as_ref(),
                    Some(CONN_IFACE),
                    "Update",
                    &(prev_cfg,),
                )
                .await;
            return WifiActionResult::auth_failed(clean, "Wrong password or authentication failed");
        }
        return WifiActionResult::err(clean, msg);
    }

    // Fresh WPA-PSK profile
    let id_uuid = uuid::Uuid::new_v4().to_string();
    let ssid_bytes: Vec<u8> = clean.as_bytes().to_vec();
    let mut c_sec: HashMap<&str, Variant<'_>> = HashMap::new();
    c_sec.insert("id", Variant::from(clean));
    c_sec.insert("type", Variant::from("802-11-wireless"));
    c_sec.insert("uuid", Variant::from(id_uuid.as_str()));
    c_sec.insert("autoconnect", Variant::from(true));

    let mut w_sec: HashMap<&str, Variant<'_>> = HashMap::new();
    w_sec.insert("ssid", Variant::from(ssid_bytes));
    w_sec.insert("mode", Variant::from("infrastructure"));

    let mut s_sec: HashMap<&str, Variant<'_>> = HashMap::new();
    s_sec.insert("key-mgmt", Variant::from("wpa-psk"));
    s_sec.insert("psk", Variant::from(psk));

    let mut cfg: HashMap<&str, HashMap<&str, Variant<'_>>> = HashMap::new();
    cfg.insert("connection", c_sec);
    cfg.insert("802-11-wireless", w_sec);
    cfg.insert("802-11-wireless-security", s_sec);

    let (new_cpath, ac_path) = match conn
        .call_method(
            Some(NM_BUS),
            NM_PATH,
            Some(NM_IFACE),
            "AddAndActivateConnection",
            &(cfg, dev.as_ref(), ap_path.as_ref()),
        )
        .await
    {
        Ok(r) => match r.body().deserialize::<(OwnedObjectPath, OwnedObjectPath)>() {
            Ok(pair) => pair,
            Err(e) => return WifiActionResult::err(clean, e.to_string()),
        },
        Err(e) => {
            let s = e.to_string();
            return if is_secrets_err(&s) {
                WifiActionResult::auth_failed(clean, "Wrong password or authentication failed")
            } else {
                WifiActionResult::err(clean, short_err(&s, "Connection failed"))
            };
        }
    };

    let (st, msg) = wait_for_activation(&conn, &ac_path, Duration::from_secs(25)).await;
    if st == "ok" {
        return WifiActionResult::ok(clean, &msg);
    }
    if st == "secrets" {
        let _ = conn
            .call_method(
                Some(NM_BUS),
                new_cpath.as_ref(),
                Some(CONN_IFACE),
                "Delete",
                &(),
            )
            .await;
        return WifiActionResult::auth_failed(clean, "Wrong password or authentication failed");
    }
    WifiActionResult::err(clean, msg)
}

pub async fn wifi_disconnect(iface: Option<&str>) -> WifiActionResult {
    let pref = iface.unwrap_or("").trim();
    if !pref.is_empty() && !is_valid_iface(pref) {
        return WifiActionResult::err("", "Invalid interface name");
    }
    let conn = match zbus::Connection::system().await {
        Ok(c) => c,
        Err(e) => return WifiActionResult::err("", format!("System D-Bus unavailable: {e}")),
    };
    let Some(dev) = find_active_wifi_device(&conn, pref).await else {
        return WifiActionResult::err("", "No active Wi-Fi interface found");
    };
    match conn
        .call_method(
            Some(NM_BUS),
            dev.as_ref(),
            Some(DEV_IFACE),
            "Disconnect",
            &(),
        )
        .await
    {
        Ok(_) => WifiActionResult::ok("", "Disconnected"),
        Err(e) => WifiActionResult::err("", short_err(&e.to_string(), "Disconnect failed")),
    }
}

pub async fn wifi_forget(ssid: &str) -> WifiActionResult {
    let clean = ssid.trim();
    if clean.is_empty() {
        return WifiActionResult::err("", "Missing SSID");
    }
    let conn = match zbus::Connection::system().await {
        Ok(c) => c,
        Err(e) => return WifiActionResult::err(clean, format!("System D-Bus unavailable: {e}")),
    };
    let profiles = find_wifi_profiles(&conn, clean).await;
    if profiles.is_empty() {
        return WifiActionResult::ok(clean, "Forgotten");
    }
    let total = profiles.len();
    let mut failed = 0usize;
    for (path, _) in profiles {
        if conn
            .call_method(Some(NM_BUS), path.as_ref(), Some(CONN_IFACE), "Delete", &())
            .await
            .is_err()
        {
            failed += 1;
        }
    }
    if failed == total {
        return WifiActionResult::err(clean, "Could not remove saved Wi-Fi profile");
    }
    WifiActionResult::ok(clean, "Forgotten")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_interfaces_and_secrets_errors() {
        assert!(is_valid_iface("wlan0"));
        assert!(is_valid_iface("wlp0s20f3"));
        assert!(!is_valid_iface("wlan0; rm -rf /"));
        assert!(!is_valid_iface(""));
        assert!(is_secrets_err(
            "org.freedesktop.NetworkManager.Settings.NoSecrets"
        ));
        assert!(is_secrets_err("Wrong password provided"));
        assert!(!is_secrets_err("Device disconnected"));
    }

    #[test]
    fn strips_readonly_ip_fields_safely() {
        let mut cfg: NmSettings = HashMap::new();
        let mut ipv4 = HashMap::new();
        ipv4.insert(
            "method".to_string(),
            OwnedVariant::try_from(Variant::from("auto")).unwrap(),
        );
        ipv4.insert(
            "addresses".to_string(),
            OwnedVariant::try_from(Variant::from(Vec::<u32>::new())).unwrap(),
        );
        ipv4.insert(
            "address-data".to_string(),
            OwnedVariant::try_from(Variant::from(Vec::<u32>::new())).unwrap(),
        );
        cfg.insert("ipv4".to_string(), ipv4);
        strip_readonly_ip_fields(&mut cfg);
        assert!(cfg["ipv4"].contains_key("method"));
        assert!(!cfg["ipv4"].contains_key("addresses"));
        assert!(!cfg["ipv4"].contains_key("address-data"));
    }
}
