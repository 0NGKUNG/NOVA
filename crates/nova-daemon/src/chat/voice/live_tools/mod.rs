mod apps;
mod computer_use;
mod files;
mod hypr;
mod notch;
mod notch_actions;
mod schema;
mod screen;
mod system;
mod vision_grounder;

#[cfg(test)]
pub use apps::{build_browser_switch_tab_lua, build_zen_switch_tab_lua};
#[allow(unused_imports)]
pub use apps::{
    build_playerctl_seek_args, build_zen_shortcut_lua, decompress_mozlz4,
    extract_zen_tabs_from_session, parse_playerctl_metadata,
};
#[allow(unused_imports)]
pub use computer_use::{
    build_computer_use_hotkey_lua, build_cursor_move_lua, build_ydotool_click_args,
    build_ydotool_scroll_args, clamp_settle_ms, classify_computer_use_risk,
    classify_computer_use_risk_smart, computer_use_status_json, is_blocked_window_target,
    is_computer_use_armed, is_destructive_target_label, map_normalized_coords,
    resolve_pointer_coords, set_computer_use_armed,
};
#[allow(unused_imports)]
pub use files::{is_safe_note_filename, is_sensitive_path};
#[allow(unused_imports)]
pub use hypr::{
    build_hypr_close_lua, build_hypr_close_tab_lua, build_hypr_float_lua,
    build_hypr_focus_direction_lua, build_hypr_focus_monitor_lua, build_hypr_focus_window_lua,
    build_hypr_move_window_lua, build_hypr_move_workspace_to_monitor_lua, build_hypr_swap_lua,
    build_hypr_workspace_lua, compute_free_workspaces, is_safe_monitor_name, normalize_direction,
    resolve_workspace_target, summarize_monitors_json,
};
#[allow(unused_imports)]
pub use notch::{normalize_notch_page, notch_context_snapshot, update_notch_context};
#[allow(unused_imports)]
pub use schema::{
    live_function_declarations, live_tool_system_hint, LiveFunctionCall, LivePostAction,
    LiveToolOutcome, ToolInlineImage,
};
#[allow(unused_imports)]
pub use screen::{
    build_grim_args, build_grim_geometry, compute_zoom_region, find_last_mark, last_capture_region,
    monitor_logical_region, overlay_annotated_jpeg, overlay_coordinate_grid_jpeg,
    parse_jpeg_dimensions, record_capture_context, record_capture_region,
    validate_capture_freshness, CaptureContext, CaptureRegion, GrimTarget, ScreenMark,
};
#[allow(unused_imports)]
pub use system::{build_open_target_url, resolve_project_dir_in_home, resolve_safe_app_binary};
#[allow(unused_imports)]
pub use vision_grounder::{
    compute_ppm_diff_pct, parse_grounded_box_json, parse_json_object_tolerant, GroundedTarget,
    ScreenAnalysis, ScreenItem,
};

use serde_json::json;
use std::path::{Path, PathBuf};

fn current_uid_from_proc() -> Option<String> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            return rest.split_whitespace().next().map(str::to_string);
        }
    }
    None
}

/// Discovers the newest live Wayland socket inside `runtime_dir` (skips `.lock` files).
pub fn discover_wayland_socket(runtime_dir: &Path) -> Option<String> {
    let entries = std::fs::read_dir(runtime_dir).ok()?;
    let mut best: Option<(String, std::time::SystemTime)> = None;
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.starts_with("wayland-") || name.ends_with(".lock") {
            continue;
        }
        let mtime = entry
            .metadata()
            .and_then(|m| m.modified())
            .unwrap_or(std::time::UNIX_EPOCH);
        let replace = match &best {
            None => true,
            Some((_, bm)) => mtime >= *bm,
        };
        if replace {
            best = Some((name, mtime));
        }
    }
    best.map(|(n, _)| n)
}

/// Discovers the newest live Hyprland instance signature directory containing `.socket.sock`.
pub fn discover_hyprland_signature(runtime_dir: &Path) -> Option<String> {
    let hypr_dir = runtime_dir.join("hypr");
    let entries = std::fs::read_dir(hypr_dir).ok()?;
    let mut best: Option<(String, std::time::SystemTime)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let sock = path.join(".socket.sock");
        if !sock.exists() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        let mtime = std::fs::metadata(&sock)
            .and_then(|m| m.modified())
            .unwrap_or(std::time::UNIX_EPOCH);
        let replace = match &best {
            None => true,
            Some((_, bm)) => mtime >= *bm,
        };
        if replace {
            best = Some((name, mtime));
        }
    }
    best.map(|(n, _)| n)
}

/// Self-heals `XDG_RUNTIME_DIR`, `WAYLAND_DISPLAY`, and `HYPRLAND_INSTANCE_SIGNATURE` on child
/// processes so tools work seamlessly even if `nova-daemon` started before Hyprland on boot.
pub(super) fn apply_session_env(cmd: &mut std::process::Command) {
    let runtime_dir = std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| current_uid_from_proc().map(|u| PathBuf::from(format!("/run/user/{u}"))));

    let Some(rt) = runtime_dir else {
        return;
    };
    if std::env::var_os("XDG_RUNTIME_DIR").is_none_or(|v| v.is_empty()) {
        cmd.env("XDG_RUNTIME_DIR", &rt);
    }

    let wayland_valid = std::env::var("WAYLAND_DISPLAY")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .is_some_and(|sock| rt.join(sock.trim()).exists());
    if !wayland_valid {
        if let Some(sock) = discover_wayland_socket(&rt) {
            cmd.env("WAYLAND_DISPLAY", sock);
        }
    }

    let hypr_valid = std::env::var("HYPRLAND_INSTANCE_SIGNATURE")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .is_some_and(|sig| {
            rt.join("hypr")
                .join(sig.trim())
                .join(".socket.sock")
                .exists()
        });
    if !hypr_valid {
        if let Some(sig) = discover_hyprland_signature(&rt) {
            cmd.env("HYPRLAND_INSTANCE_SIGNATURE", sig);
        }
    }
}

pub fn execute_live_tool(core: &crate::state::AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "nova_knowledge" => {
            let topic = call.args.get("topic").and_then(|v| v.as_str());
            let query = call.args.get("query").and_then(|v| v.as_str());
            let response = crate::knowledge::query_knowledge(topic, query, 10, false);
            let ok = response
                .get("ok")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let summary = if ok {
                if let Some(q) = query.filter(|s| !s.trim().is_empty()) {
                    format!("Looked up NOVA wiki for '{q}'")
                } else {
                    format!(
                        "Loaded NOVA wiki topic '{}'",
                        topic.unwrap_or("list").trim()
                    )
                }
            } else {
                response
                    .get("error")
                    .and_then(|v| v.as_str())
                    .unwrap_or("Knowledge lookup failed")
                    .to_string()
            };
            LiveToolOutcome {
                response,
                post_action: None,
                summary,
                inline_image: None,
            }
        }
        "control_notch" => notch::exec_control_notch(call),
        "get_notch_state" => notch::exec_get_notch_state(call),
        "notch_system" | "notch_focus" | "notch_calendar" | "notch_monitor" | "notch_utility" => {
            notch_actions::exec_notch_action_tool(call)
        }
        "list_workspaces" | "switch_workspace" | "close_window" | "close_tab" | "hypr_window"
        | "hypr_monitor" => hypr::exec_hypr_tool(core, call),
        "see_screen" => screen::exec_see_screen(call),
        "desktop_files" | "voice_notes" => files::exec_files_tool(call),
        "zen_browser" | "dev_apps" => apps::exec_apps_tool(call),
        "computer_use" => computer_use::exec_computer_use(core, call),
        "start_recording" | "remember_fact" | "forget_memory" | "set_volume" | "open_app"
        | "open_url" | "open_agy_terminal" | "send_agy_prompt" | "media_control"
        | "stop_session" => system::exec_system_tool(core, call),
        other => LiveToolOutcome {
            response: json!({ "ok": false, "error": format!("Unknown tool '{other}'.") }),
            post_action: None,
            summary: format!("Unknown tool {other}"),
            inline_image: None,
        },
    }
}
