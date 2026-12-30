pub(crate) mod agents;
pub(crate) mod agy_admin;
pub(crate) mod agy_hooks;
pub(crate) mod chat;
pub(crate) mod server;
pub(crate) mod state;
pub(crate) mod system_tools;

pub(crate) use nova_core::{fs_utils, knowledge, models, monitor_store, risk};

use state::AppCore;

pub(crate) fn lock_unpoisoned<T>(m: &std::sync::Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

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
        server::start_core_http_server(core.clone(), None).await;
        server::shutdown_viz();
        server::shutdown_wakeword();
        server::shutdown_recorder();
        core.night_light.shutdown();
        core.clipboard.shutdown();
        chat::voice::shutdown_cleanup(&core);
    });
}
