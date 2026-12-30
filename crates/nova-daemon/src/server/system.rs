//! Native system endpoints backed by direct Hyprland Unix sockets and Rust `zbus 6.6` D-Bus.

use crate::state::AppCore;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use nova_platform::compositor::HyprConfigMode;
use nova_platform::dbus::power::PowerSaverConfig;
use nova_platform::{dbus, hyprland_socket};
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const CAPABILITIES_CACHE_TTL: Duration = Duration::from_secs(30);

fn capabilities_cache(
) -> &'static Mutex<Option<(Instant, nova_platform::capabilities::HostCapabilities)>> {
    static CACHE: OnceLock<
        Mutex<Option<(Instant, nova_platform::capabilities::HostCapabilities)>>,
    > = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(None))
}

pub(crate) fn invalidate_capabilities_cache() {
    *crate::lock_unpoisoned(capabilities_cache()) = None;
}

pub(super) async fn api_system_capabilities() -> Response {
    if let Some((ts, cached)) = crate::lock_unpoisoned(capabilities_cache()).as_ref() {
        if ts.elapsed() < CAPABILITIES_CACHE_TTL {
            return (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "capabilities": cached,
                })),
            )
                .into_response();
        }
    }
    let caps = tokio::task::spawn_blocking(nova_platform::capabilities::probe_host_capabilities)
        .await
        .unwrap_or_else(|_| nova_platform::capabilities::probe_host_capabilities());
    *crate::lock_unpoisoned(capabilities_cache()) = Some((Instant::now(), caps.clone()));
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "capabilities": caps,
        })),
    )
        .into_response()
}

#[derive(Deserialize)]
pub(super) struct MonitorsQuery {
    #[serde(default)]
    all: Option<String>,
}

pub(super) async fn api_hypr_monitors(Query(q): Query<MonitorsQuery>) -> Response {
    let want_all = matches!(q.all.as_deref(), Some("1") | Some("true") | Some("yes"));
    let endpoint = if want_all { "monitors all" } else { "monitors" };
    let res = tokio::task::spawn_blocking(move || hyprland_socket::hypr_json(endpoint)).await;
    match res {
        Ok(Ok(val)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "monitors": val }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

pub(super) async fn api_hypr_clients() -> Response {
    let res = tokio::task::spawn_blocking(|| hyprland_socket::hypr_json("clients")).await;
    match res {
        Ok(Ok(val)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "clients": val }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

pub(super) async fn api_hypr_devices() -> Response {
    let res = tokio::task::spawn_blocking(|| hyprland_socket::hypr_json("devices")).await;
    match res {
        Ok(Ok(val)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "devices": val }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct HyprDispatchReq {
    mode: String,
    #[serde(default)]
    lua: Option<String>,
    #[serde(default)]
    key: Option<String>,
    #[serde(default)]
    value: Option<String>,
    #[serde(default)]
    command: Option<String>,
    #[serde(default)]
    device: Option<String>,
    #[serde(default)]
    action: Option<String>,
    #[serde(default)]
    address: Option<String>,
    #[serde(default)]
    workspace_id: Option<i64>,
    #[serde(default)]
    silent: bool,
    #[serde(default)]
    preserve_cursor: bool,
}

pub(super) async fn api_hypr_dispatch(Json(req): Json<HyprDispatchReq>) -> Response {
    let mode_str = req.mode.trim().to_ascii_lowercase();
    let res = tokio::task::spawn_blocking(move || match mode_str.as_str() {
        "eval" => {
            let lua = req.lua.as_deref().unwrap_or("").trim();
            if lua.is_empty() {
                return Err("Missing lua expression".to_string());
            }
            hyprland_socket::hypr_eval(lua)
        }
        "keyword" => {
            let key = req.key.as_deref().unwrap_or("").trim();
            let val = req.value.as_deref().unwrap_or("").trim();
            if key.is_empty() || val.is_empty() {
                return Err("Missing keyword key or value".to_string());
            }
            hyprland_socket::hypr_keyword(key, val)
        }
        "dispatch" => {
            let cmd = req.command.as_deref().unwrap_or("").trim();
            if cmd.is_empty() {
                return Err("Missing dispatch command".to_string());
            }
            hyprland_socket::hypr_dispatch_raw(cmd)
        }
        "switchxkblayout" => {
            let dev = req.device.as_deref().unwrap_or("all");
            let act = req.action.as_deref().unwrap_or("next");
            hyprland_socket::hypr_switch_xkb_layout(dev, act)
        }
        "reload" => hyprland_socket::hypr_reload(),
        "move_window" | "close_window" => {
            let addr = req.address.as_deref().unwrap_or("");
            let hypr_mode = HyprConfigMode::detect();
            if req.preserve_cursor {
                hyprland_socket::hypr_move_or_close_preserving_cursor(
                    &mode_str,
                    addr,
                    req.workspace_id,
                    req.silent,
                    hypr_mode,
                )
            } else if mode_str == "move_window" {
                let id = req
                    .workspace_id
                    .ok_or_else(|| "Missing workspaceId".to_string())?;
                if !hyprland_socket::is_safe_hypr_address(addr) {
                    return Err("Invalid window address".to_string());
                }
                let expr = if req.silent {
                    format!(
                        "hl.dsp.window.move({{ workspace = {id}, silent = true, window = \"address:{addr}\" }})"
                    )
                } else {
                    format!(
                        "hl.dsp.window.move({{ workspace = {id}, window = \"address:{addr}\" }})"
                    )
                };
                hyprland_socket::hypr_dispatch(&expr, hypr_mode)
            } else {
                if !hyprland_socket::is_safe_hypr_address(addr) {
                    return Err("Invalid window address".to_string());
                }
                let expr = format!("hl.dsp.window.close({{ window = \"address:{addr}\" }})");
                hyprland_socket::hypr_dispatch(&expr, hypr_mode)
            }
        }
        other => Err(format!("Unsupported hypr dispatch mode: '{other}'")),
    })
    .await;

    match res {
        Ok(Ok(reply)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "reply": reply }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

pub(super) async fn api_brightness_get() -> Response {
    match tokio::task::spawn_blocking(dbus::backlight::read_backlight).await {
        Ok(Ok(info)) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "device": info.device,
                "brightness": info.brightness,
                "maxBrightness": info.max_brightness,
                "percent": info.percent,
            })),
        )
            .into_response(),
        Ok(Err(e)) => (
            StatusCode::NOT_FOUND,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct BrightnessSetReq {
    #[serde(default)]
    percent: Option<u8>,
    #[serde(default)]
    raw: Option<u32>,
}

pub(super) async fn api_brightness_set(Json(req): Json<BrightnessSetReq>) -> Response {
    let res = if let Some(raw) = req.raw {
        dbus::backlight::set_brightness_raw(raw).await
    } else if let Some(pct) = req.percent {
        dbus::backlight::set_brightness_percent(pct).await
    } else {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "Provide percent or raw" })),
        )
            .into_response();
    };
    match res {
        Ok(info) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "device": info.device,
                "brightness": info.brightness,
                "maxBrightness": info.max_brightness,
                "percent": info.percent,
            })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

pub(super) async fn api_power_saver_get() -> Response {
    let st = dbus::power::power_saver_status().await;
    (StatusCode::OK, Json(st)).into_response()
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct PowerSaverReq {
    #[serde(default)]
    action: Option<String>,
    #[serde(default)]
    enabled: Option<bool>,
    #[serde(default)]
    internal_monitor: Option<String>,
    #[serde(default)]
    mode_saver: Option<String>,
    #[serde(default)]
    mode_normal: Option<String>,
    #[serde(default)]
    scale: Option<f64>,
}

pub(super) async fn api_power_saver_set(Json(req): Json<PowerSaverReq>) -> Response {
    let cur = dbus::power::power_saver_status().await;
    let want = match req.action.as_deref().map(str::trim) {
        Some("toggle") => !cur.active,
        Some("on") => true,
        Some("off") => false,
        _ => req.enabled.unwrap_or(!cur.active),
    };
    let mut cfg = PowerSaverConfig::default();
    if let Some(m) = req.internal_monitor.filter(|s| !s.trim().is_empty()) {
        cfg.internal_monitor = m;
    }
    if let Some(m) = req.mode_saver.filter(|s| !s.trim().is_empty()) {
        cfg.mode_saver = m;
    }
    if let Some(m) = req.mode_normal.filter(|s| !s.trim().is_empty()) {
        cfg.mode_normal = m;
    }
    if let Some(sc) = req.scale {
        cfg.scale = sc;
    }
    match dbus::power::set_power_saver(want, &cfg).await {
        Ok(st) => (StatusCode::OK, Json(st)).into_response(),
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

pub(super) async fn api_inhibit_get(State(core): State<AppCore>) -> Response {
    let active = core.idle_inhibitor.is_active();
    let holders = core.idle_inhibitor.active_holders();
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "active": active, "holders": holders })),
    )
        .into_response()
}

#[derive(Deserialize)]
pub(super) struct InhibitReq {
    source: String,
    enabled: bool,
    #[serde(default)]
    reason: Option<String>,
}

pub(super) async fn api_inhibit_set(
    State(core): State<AppCore>,
    Json(req): Json<InhibitReq>,
) -> Response {
    let src = req.source.trim();
    if src.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "Missing source" })),
        )
            .into_response();
    }
    let reason = req.reason.as_deref().unwrap_or("Stay Awake");
    match core
        .idle_inhibitor
        .set_holder(src, req.enabled, reason)
        .await
    {
        Ok(active) => {
            if src == "stay_awake" {
                core.save_stay_awake_pref(req.enabled);
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "active": active,
                    "holders": core.idle_inhibitor.active_holders(),
                })),
            )
                .into_response()
        }
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct NotifyReq {
    #[serde(default)]
    app_name: Option<String>,
    #[serde(default)]
    icon: Option<String>,
    summary: String,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    timeout_ms: Option<i32>,
}

pub(super) async fn api_notify(Json(req): Json<NotifyReq>) -> Response {
    let app = req.app_name.as_deref().unwrap_or("NOVA");
    let icon = req.icon.as_deref().unwrap_or("");
    let body = req.body.as_deref().unwrap_or("");
    let timeout = req.timeout_ms.unwrap_or(-1);
    match dbus::notifications::send_notification(app, icon, &req.summary, body, timeout).await {
        Ok(id) => (StatusCode::OK, Json(json!({ "ok": true, "id": id }))).into_response(),
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

pub(super) async fn api_wifi_rescan() -> Response {
    match dbus::network::wifi_rescan().await {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))).into_response(),
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct WifiConnectReq {
    ssid: String,
    #[serde(default)]
    psk: Option<String>,
}

pub(super) async fn api_wifi_connect(Json(req): Json<WifiConnectReq>) -> Response {
    let res = match req.psk.as_deref().filter(|s| !s.is_empty()) {
        Some(psk) => dbus::network::wifi_connect_psk(&req.ssid, psk).await,
        None => dbus::network::wifi_connect(&req.ssid).await,
    };
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Deserialize)]
pub(super) struct WifiDisconnectReq {
    #[serde(default)]
    iface: Option<String>,
}

pub(super) async fn api_wifi_disconnect(Json(req): Json<WifiDisconnectReq>) -> Response {
    let res = dbus::network::wifi_disconnect(req.iface.as_deref()).await;
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Deserialize)]
pub(super) struct WifiForgetReq {
    ssid: String,
}

pub(super) async fn api_wifi_forget(Json(req): Json<WifiForgetReq>) -> Response {
    let res = dbus::network::wifi_forget(&req.ssid).await;
    (StatusCode::OK, Json(res)).into_response()
}

#[derive(Deserialize)]
pub(super) struct BtActionReq {
    action: String,
    address: String,
}

pub(super) async fn api_bluetooth_action(Json(req): Json<BtActionReq>) -> Response {
    let res = dbus::bluetooth::bt_action(&req.action, &req.address).await;
    (StatusCode::OK, Json(res)).into_response()
}

pub(super) async fn api_nvme_smart() -> Response {
    let val: Value = dbus::udisks::nvme_smart().await;
    (StatusCode::OK, Json(val)).into_response()
}

pub(super) async fn api_night_light_get(State(core): State<AppCore>) -> Response {
    let st = tokio::task::spawn_blocking(move || core.night_light.status())
        .await
        .unwrap_or(nova_platform::wayland::gamma::NightLightStatus {
            enabled: false,
            temperature: nova_platform::wayland::gamma::DEFAULT_TEMP_K,
            supported: false,
            active_outputs: 0,
        });
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "enabled": st.enabled,
            "temperature": st.temperature,
            "supported": st.supported,
            "activeOutputs": st.active_outputs,
        })),
    )
        .into_response()
}

#[derive(Deserialize)]
pub(super) struct NightLightSetReq {
    #[serde(default)]
    enabled: Option<bool>,
    #[serde(default)]
    temperature: Option<u32>,
    #[serde(default)]
    toggle: bool,
}

pub(super) async fn api_night_light_set(
    State(core): State<AppCore>,
    Json(req): Json<NightLightSetReq>,
) -> Response {
    let persist_core = core.clone();
    let res = tokio::task::spawn_blocking(move || {
        core.night_light
            .set_state(req.enabled, req.temperature, req.toggle)
    })
    .await;
    match res {
        Ok(Ok(st)) => {
            persist_core.save_night_light_pref(st.enabled, st.temperature);
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "enabled": st.enabled,
                    "temperature": st.temperature,
                    "supported": st.supported,
                    "activeOutputs": st.active_outputs,
                })),
            )
                .into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct ClipboardListQuery {
    #[serde(default)]
    limit: Option<usize>,
}

pub(super) async fn api_clipboard_list(
    State(core): State<AppCore>,
    Query(q): Query<ClipboardListQuery>,
) -> Response {
    let limit = q.limit.unwrap_or(50).clamp(1, 200);
    let items = core.clipboard.list(limit);
    (StatusCode::OK, Json(json!({ "ok": true, "items": items }))).into_response()
}

#[derive(Deserialize)]
pub(super) struct ClipboardCopyNativeReq {
    #[serde(default)]
    id: Option<String>,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    path: Option<String>,
}

pub(super) async fn api_clipboard_copy_native(
    State(core): State<AppCore>,
    Json(req): Json<ClipboardCopyNativeReq>,
) -> Response {
    let res = if let Some(id) = req.id.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        core.clipboard.copy_item(id)
    } else if let Some(raw_path) = req.path.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        let owned_path = raw_path.to_string();
        let cb = core.clipboard.clone();
        match tokio::task::spawn_blocking(move || -> Result<(), String> {
            let home = crate::fs_utils::user_home_dir()
                .ok_or_else(|| "Could not determine user home directory.".to_string())?;
            let (canon, mime) = super::capture::validate_image_attachment_path(&owned_path, &home)?;
            let bytes =
                std::fs::read(&canon).map_err(|e| format!("Failed reading image file: {e}"))?;
            cb.copy_bytes(mime, bytes, true)
        })
        .await
        {
            Ok(inner) => inner,
            Err(e) => Err(e.to_string()),
        }
    } else if let Some(text) = req.text {
        core.clipboard.copy_text(&text, true)
    } else {
        Err("Provide id, text, or path.".to_string())
    };
    match res {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))).into_response(),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct ClipboardPinReq {
    id: String,
    #[serde(default)]
    pinned: Option<bool>,
}

pub(super) async fn api_clipboard_pin(
    State(core): State<AppCore>,
    Json(req): Json<ClipboardPinReq>,
) -> Response {
    match core.clipboard.toggle_pin(req.id.trim(), req.pinned) {
        Ok(item) => (StatusCode::OK, Json(json!({ "ok": true, "item": item }))).into_response(),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct ClipboardDeleteReq {
    id: String,
}

pub(super) async fn api_clipboard_delete(
    State(core): State<AppCore>,
    Json(req): Json<ClipboardDeleteReq>,
) -> Response {
    let deleted = core.clipboard.delete(req.id.trim());
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "deleted": deleted })),
    )
        .into_response()
}

pub(super) async fn api_clipboard_clear(State(core): State<AppCore>) -> Response {
    let removed = core.clipboard.clear_history();
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "removed": removed })),
    )
        .into_response()
}

pub(super) async fn api_shortcuts_list() -> Response {
    let res = tokio::task::spawn_blocking(|| {
        let cfg = nova_platform::hypr_binds::resolve_hypr_config_path()?;
        Ok::<_, String>(nova_platform::hypr_binds::list_binds(&cfg))
    })
    .await;
    match res {
        Ok(Ok(items)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "items": items }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShortcutRebindReq {
    line_no: usize,
    old_raw_key: String,
    combo: String,
}

pub(super) async fn api_shortcuts_rebind(Json(req): Json<ShortcutRebindReq>) -> Response {
    let res = tokio::task::spawn_blocking(move || {
        let cfg = nova_platform::hypr_binds::resolve_hypr_config_path()?;
        nova_platform::hypr_binds::rebind(&cfg, req.line_no, &req.old_raw_key, &req.combo)
    })
    .await;
    match res {
        Ok(Ok(msg)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct ShortcutAddReq {
    label: String,
    combo: String,
    command: String,
}

pub(super) async fn api_shortcuts_add(Json(req): Json<ShortcutAddReq>) -> Response {
    let res = tokio::task::spawn_blocking(move || {
        let cfg = nova_platform::hypr_binds::resolve_hypr_config_path()?;
        nova_platform::hypr_binds::add_bind(&cfg, &req.label, &req.combo, &req.command)
    })
    .await;
    match res {
        Ok(Ok(msg)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShortcutDeleteReq {
    line_no: usize,
    old_raw_key: String,
}

pub(super) async fn api_shortcuts_delete(Json(req): Json<ShortcutDeleteReq>) -> Response {
    let res = tokio::task::spawn_blocking(move || {
        let cfg = nova_platform::hypr_binds::resolve_hypr_config_path()?;
        nova_platform::hypr_binds::delete_bind(&cfg, req.line_no, &req.old_raw_key)
    })
    .await;
    match res {
        Ok(Ok(msg)) => {
            (StatusCode::OK, Json(json!({ "ok": true, "message": msg }))).into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct CropArtReq {
    url: String,
}

pub(super) async fn api_media_crop_art(Json(req): Json<CropArtReq>) -> Response {
    let res = tokio::task::spawn_blocking(move || {
        nova_platform::imaging::crop_album_art_border(&req.url)
    })
    .await;
    match res {
        Ok(Ok(url)) => (StatusCode::OK, Json(json!({ "ok": true, "url": url }))).into_response(),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

fn is_valid_accent_preset(preset: &str) -> bool {
    matches!(
        preset,
        "blue"
            | "mauve"
            | "lavender"
            | "teal"
            | "cyan"
            | "green"
            | "peach"
            | "pink"
            | "yellow"
            | "red"
    )
}

pub(super) async fn api_wallpaper_get(State(core): State<AppCore>) -> Response {
    let mut state = core.wallpaper_prefs();
    let folders = state.folders.clone();
    let res = tokio::task::spawn_blocking(move || {
        if !state.solid_black && !state.path.is_empty() && state.dynamic_accent.is_empty() {
            let p = std::path::PathBuf::from(&state.path);
            if let Ok(pal) = nova_platform::wallpaper::extract_wallpaper_palette(&p) {
                state.dynamic_accent = pal.accent;
                state.swatches = pal.swatches;
            }
        }
        let items = nova_platform::wallpaper::list_wallpapers(&folders);
        (state, items)
    })
    .await;
    match res {
        Ok((next_state, items)) => {
            if next_state != core.wallpaper_prefs() {
                core.update_wallpaper_prefs(next_state.clone());
            }
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "state": next_state, "items": items })),
            )
                .into_response()
        }
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WallpaperSetReq {
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    solid_black: Option<bool>,
    #[serde(default)]
    fit_mode: Option<String>,
    #[serde(default)]
    accent_mode: Option<String>,
    #[serde(default)]
    accent_preset: Option<String>,
}

pub(super) async fn api_wallpaper_set(
    State(core): State<AppCore>,
    Json(req): Json<WallpaperSetReq>,
) -> Response {
    let mut next = core.wallpaper_prefs();
    let mut path_changed = false;

    if req.solid_black == Some(true) {
        next.solid_black = true;
        next.path.clear();
        path_changed = true;
    } else if let Some(raw_path) = req.path {
        let p_res = tokio::task::spawn_blocking(move || {
            let canon = nova_platform::wallpaper::validate_wallpaper_path(&raw_path)?;
            let pal = nova_platform::wallpaper::extract_wallpaper_palette(&canon)?;
            Ok::<_, String>((canon.to_string_lossy().to_string(), pal))
        })
        .await;
        match p_res {
            Ok(Ok((canon_str, pal))) => {
                next.path = canon_str;
                next.solid_black = false;
                next.dynamic_accent = pal.accent;
                next.swatches = pal.swatches;
                path_changed = true;
            }
            Ok(Err(e)) => {
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "ok": false, "error": e })),
                )
                    .into_response();
            }
            Err(e) => {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e.to_string() })),
                )
                    .into_response();
            }
        }
    } else if req.solid_black == Some(false) {
        next.solid_black = false;
    }

    if let Some(fit) = req.fit_mode.as_deref().map(str::trim) {
        let low = fit.to_ascii_lowercase();
        if !matches!(low.as_str(), "cover" | "contain" | "fill") {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": "Invalid fitMode. Use cover, contain, or fill." })),
            )
                .into_response();
        }
        next.fit_mode = low;
    }

    if let Some(mode) = req.accent_mode.as_deref().map(str::trim) {
        let low = mode.to_ascii_lowercase();
        if !matches!(low.as_str(), "preset" | "auto") {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": "Invalid accentMode. Use preset or auto." })),
            )
                .into_response();
        }
        next.accent_mode = low;
    }

    if let Some(preset) = req.accent_preset.as_deref().map(str::trim) {
        let low = preset.to_ascii_lowercase();
        if !is_valid_accent_preset(&low) {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": "Unknown accentPreset." })),
            )
                .into_response();
        }
        next.accent_preset = low;
    }

    if !next.solid_black && !path_changed && !next.path.is_empty() && next.dynamic_accent.is_empty()
    {
        let p = std::path::PathBuf::from(&next.path);
        if let Ok(Ok(pal)) = tokio::task::spawn_blocking(move || {
            nova_platform::wallpaper::extract_wallpaper_palette(&p)
        })
        .await
        {
            next.dynamic_accent = pal.accent;
            next.swatches = pal.swatches;
        }
    }

    core.update_wallpaper_prefs(next.clone());
    (StatusCode::OK, Json(json!({ "ok": true, "state": next }))).into_response()
}

pub(super) async fn api_wallpaper_rescan(State(core): State<AppCore>) -> Response {
    let state = core.wallpaper_prefs();
    let folders = state.folders.clone();
    let res =
        tokio::task::spawn_blocking(move || nova_platform::wallpaper::list_wallpapers(&folders))
            .await;
    match res {
        Ok(items) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "state": state, "items": items })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct WallpaperImportReq {
    #[serde(default)]
    path: Option<String>,
}

pub(super) async fn api_wallpaper_import(
    State(core): State<AppCore>,
    payload: Option<Json<WallpaperImportReq>>,
) -> Response {
    let raw_opt = payload
        .and_then(|Json(req)| req.path)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    let src_path = if let Some(raw) = raw_opt {
        if let Some(rest) = raw.strip_prefix("~/") {
            match nova_core::fs_utils::user_home_dir() {
                Some(h) => h.join(rest),
                None => {
                    return (
                        StatusCode::BAD_REQUEST,
                        Json(json!({ "ok": false, "error": "Could not determine user home directory." })),
                    )
                        .into_response();
                }
            }
        } else {
            std::path::PathBuf::from(raw)
        }
    } else {
        match nova_platform::dbus::portal::pick_wallpaper_file().await {
            Ok(Some(p)) => p,
            Ok(None) => {
                return (
                    StatusCode::OK,
                    Json(json!({ "ok": true, "cancelled": true, "state": core.wallpaper_prefs() })),
                )
                    .into_response();
            }
            Err(e) => {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e })),
                )
                    .into_response();
            }
        }
    };

    let folders = core.wallpaper_prefs().folders;
    let res = tokio::task::spawn_blocking(move || {
        let dest = nova_platform::wallpaper::import_wallpaper_file(&src_path)?;
        let pal = nova_platform::wallpaper::extract_wallpaper_palette(&dest)?;
        let items = nova_platform::wallpaper::list_wallpapers(&folders);
        Ok::<_, String>((dest.to_string_lossy().to_string(), pal, items))
    })
    .await;

    match res {
        Ok(Ok((dest_str, pal, items))) => {
            let mut next = core.wallpaper_prefs();
            next.path = dest_str;
            next.solid_black = false;
            next.dynamic_accent = pal.accent;
            next.swatches = pal.swatches;
            core.update_wallpaper_prefs(next.clone());
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "cancelled": false,
                    "importedPath": next.path,
                    "state": next,
                    "items": items
                })),
            )
                .into_response()
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

pub(super) async fn api_audio_devices_get() -> Response {
    let res = tokio::task::spawn_blocking(nova_voice::pipewire::list_audio_devices).await;
    match res {
        Ok(Ok(devs)) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "defaultSink": devs.default_sink,
                "defaultSource": devs.default_source,
                "sinks": devs.sinks,
                "sources": devs.sources,
            })),
        )
            .into_response(),
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

#[derive(Deserialize)]
pub(super) struct AudioDefaultRequest {
    kind: String,
    name: String,
}

pub(super) async fn api_audio_default_set(Json(req): Json<AudioDefaultRequest>) -> Response {
    let kind = req.kind.trim().to_ascii_lowercase();
    let name = req.name.trim().to_string();
    if name.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "Device name cannot be empty." })),
        )
            .into_response();
    }
    let is_sink = match kind.as_str() {
        "sink" => true,
        "source" => false,
        other => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": format!("Invalid audio kind '{other}'. Use sink or source.") })),
            )
                .into_response();
        }
    };
    let name_for_task = name.clone();
    let res = tokio::task::spawn_blocking(move || {
        if is_sink {
            nova_voice::pipewire::set_default_sink(&name_for_task)
        } else {
            nova_voice::pipewire::set_default_source(&name_for_task)
        }
    })
    .await;
    match res {
        Ok(Ok(())) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "kind": kind, "name": name })),
        )
            .into_response(),
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}

fn viz_runner_slot() -> &'static Mutex<Option<nova_voice::fft_viz::NativeVizRunner>> {
    static VIZ: OnceLock<Mutex<Option<nova_voice::fft_viz::NativeVizRunner>>> = OnceLock::new();
    VIZ.get_or_init(|| Mutex::new(None))
}

pub(crate) fn shutdown_viz() {
    if let Some(mut runner) = crate::lock_unpoisoned(viz_runner_slot()).take() {
        runner.stop();
    }
}

pub(crate) fn set_viz_active(core: &AppCore, active: bool) -> Result<bool, String> {
    let mut slot = crate::lock_unpoisoned(viz_runner_slot());
    if !active {
        if let Some(mut runner) = slot.take() {
            runner.stop();
        }
        return Ok(false);
    }
    if slot.is_some() {
        return Ok(true);
    }
    let tx = core.events_tx.clone();
    let idle_no_rx = std::sync::atomic::AtomicU32::new(0);
    let runner = nova_voice::fft_viz::NativeVizRunner::start(move |bars| {
        if tx.receiver_count() == 0 {
            let n = idle_no_rx.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
            if n > 60 {
                return false;
            }
            return true;
        }
        idle_no_rx.store(0, std::sync::atomic::Ordering::Relaxed);
        let _ = tx.send(json!({
            "type": "viz_bars",
            "bars": bars.as_slice(),
        }));
        true
    })?;
    *slot = Some(runner);
    Ok(true)
}

pub(super) async fn api_viz_status() -> Response {
    let active = crate::lock_unpoisoned(viz_runner_slot()).is_some();
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "active": active,
            "backend": "native-pipewire-rustfft",
        })),
    )
        .into_response()
}

#[derive(Deserialize)]
pub(super) struct VizSetRequest {
    active: bool,
}

pub(super) async fn api_viz_set(
    State(core): State<AppCore>,
    Json(req): Json<VizSetRequest>,
) -> Response {
    let active = req.active;
    let res = tokio::task::spawn_blocking(move || set_viz_active(&core, active)).await;
    match res {
        Ok(Ok(is_active)) => (
            StatusCode::OK,
            Json(json!({
                "ok": true,
                "active": is_active,
                "backend": "native-pipewire-rustfft",
            })),
        )
            .into_response(),
        Ok(Err(e)) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": e })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        )
            .into_response(),
    }
}
