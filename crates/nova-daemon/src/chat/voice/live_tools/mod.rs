mod hypr;
mod notch;
mod schema;
mod system;

#[allow(unused_imports)]
pub use hypr::{
    build_hypr_close_lua, build_hypr_close_tab_lua, build_hypr_workspace_lua,
    compute_free_workspaces, resolve_workspace_target,
};
#[allow(unused_imports)]
pub use notch::{normalize_notch_page, notch_context_snapshot, update_notch_context};
pub use schema::{
    live_function_declarations, live_tool_system_hint, LiveFunctionCall, LivePostAction,
    LiveToolOutcome,
};
#[allow(unused_imports)]
pub use system::{build_open_target_url, resolve_project_dir_in_home, resolve_safe_app_binary};

use serde_json::json;

pub fn execute_live_tool(core: &crate::state::AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "control_notch" => notch::exec_control_notch(call),
        "get_notch_state" => notch::exec_get_notch_state(call),
        "list_workspaces" | "switch_workspace" | "close_window" | "close_tab" => {
            hypr::exec_hypr_tool(core, call)
        }
        "start_recording" | "remember_fact" | "forget_memory" | "set_volume" | "open_app"
        | "open_url" | "open_agy_terminal" | "send_agy_prompt" | "media_control"
        | "stop_session" => system::exec_system_tool(core, call),
        other => LiveToolOutcome {
            response: json!({ "ok": false, "error": format!("Unknown tool '{other}'.") }),
            post_action: None,
            summary: format!("Unknown tool {other}"),
        },
    }
}
