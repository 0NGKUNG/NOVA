mod apps;
mod computer_use;
mod files;
mod hypr;
mod notch;
mod notch_actions;
mod schema;
mod screen;
mod system;

#[allow(unused_imports)]
pub use apps::{
    build_playerctl_seek_args, build_zen_shortcut_lua, decompress_mozlz4,
    extract_zen_tabs_from_session, parse_playerctl_metadata,
};
#[allow(unused_imports)]
pub use computer_use::{
    build_computer_use_hotkey_lua, build_cursor_move_lua, build_ydotool_click_args,
    build_ydotool_scroll_args, classify_computer_use_risk, computer_use_status_json,
    is_blocked_window_target, is_computer_use_armed, set_computer_use_armed,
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
pub use screen::{build_grim_args, build_grim_geometry, GrimTarget};
#[allow(unused_imports)]
pub use system::{build_open_target_url, resolve_project_dir_in_home, resolve_safe_app_binary};

use serde_json::json;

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
