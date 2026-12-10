//! Persistent warm CLI worker pool and graceful shutdown.

use super::{normalize_path_key, AppCore};
use crate::agents::{agy, AgentProvider};
use crate::system_tools::kill_owned_child_tree;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

pub struct WarmAgyWorker {
    pub pid: u32,
    pub stdin: Arc<Mutex<std::process::ChildStdin>>,
    pub provider: AgentProvider,
    pub account_home: Option<PathBuf>,
    pub permission_preset: String,
    pub model: Option<String>,
    pub effort: Option<String>,
    pub workspace_path: String,
    pub turn_active: bool,
    pub last_used_at: std::time::Instant,
}

pub(crate) fn is_warm_worker_compatible(
    w: &WarmAgyWorker,
    provider: AgentProvider,
    account_home: Option<&std::path::Path>,
    workspace_path: &str,
    effective_preset: &str,
    req_model: Option<&str>,
    req_effort: Option<&str>,
) -> bool {
    let same_ws = normalize_path_key(&w.workspace_path) == normalize_path_key(workspace_path);
    let model_ok = match req_model {
        None => true,
        Some(rm) => w.model.as_deref() == Some(rm),
    };
    let effort_ok = match req_effort {
        None => true,
        Some(re) => {
            w.model
                .as_deref()
                .is_some_and(agy::model_slug_has_effort_suffix)
                || w.effort.as_deref() == Some(re)
        }
    };
    !w.turn_active
        && w.provider == provider
        && w.account_home.as_deref() == account_home
        && same_ws
        && w.permission_preset == effective_preset
        && model_ok
        && effort_ok
}

impl AppCore {
    /// Gracefully terminates all warm persistent worker processes, ACP workers, and background PIDs.
    pub fn shutdown_warm_workers(&self) {
        let mut pids: Vec<u32> = Vec::new();
        {
            let mut g = self.inner.lock().unwrap();
            for (_, w) in g.warm_workers.drain() {
                if !pids.contains(&w.pid) {
                    pids.push(w.pid);
                }
            }
            for (_, w) in g.acp_workers.drain() {
                let p = w.client.pid();
                if !pids.contains(&p) {
                    pids.push(p);
                }
            }
            for (_, p) in g.bg_pids.drain() {
                if !pids.contains(&p) {
                    pids.push(p);
                }
            }
        }
        {
            let mut tasks = self.dev_tasks.lock().unwrap();
            for (_, t) in tasks.drain() {
                if let Some(p) = t.lock().unwrap().info.pid {
                    if !pids.contains(&p) {
                        pids.push(p);
                    }
                }
            }
        }
        crate::system_tools::set_process_keep_awake(false);
        for pid in pids {
            let _ = kill_owned_child_tree(pid);
        }
        let _ = crate::agy_admin::stop_agy_mic_serve();
    }
}
