pub(crate) mod agents;
pub(crate) mod agy_admin;
pub(crate) mod agy_hooks;
pub(crate) mod chat;
pub(crate) mod fs_utils;
pub(crate) mod knowledge;
pub(crate) mod models;
pub(crate) mod monitor_store;
pub(crate) mod risk;
pub(crate) mod server;
pub(crate) mod state;
pub(crate) mod system_tools;

use state::AppCore;

pub fn run_headless() {
    let rt = tokio::runtime::Runtime::new().expect("tokio runtime");
    rt.block_on(async {
        let core = AppCore::new();
        let _ = agy_hooks::sync_hook_binary();
        core.start_background_loops();
        println!(
            "NOVA Core Engine listening on http://127.0.0.1:{}",
            state::CORE_PORT
        );
        server::start_core_http_server(core, None).await;
    });
}
