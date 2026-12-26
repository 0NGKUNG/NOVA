//! Persistent warm CLI worker pool.

use super::{normalize_path_key, AppCore};
use crate::agents::{agy, AgentProvider};
use std::sync::{Arc, Mutex};

pub struct WarmAgyWorker {
    pub pid: u32,
    pub stdin: Arc<Mutex<std::process::ChildStdin>>,
    pub provider: AgentProvider,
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
        && same_ws
        && w.permission_preset == effective_preset
        && model_ok
        && effort_ok
}

impl AppCore {}
