use crate::monitor_store::MonitorSample;
use crate::state::AppCore;
use axum::extract::{Query, State};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

#[derive(Deserialize)]
pub(super) struct MonitorHistoryQuery {
    range: Option<String>,
}

pub(super) async fn api_monitor_ingest(
    State(core): State<AppCore>,
    Json(sample): Json<MonitorSample>,
) -> Json<Value> {
    if let Ok(mut store) = core.monitor_store.lock() {
        store.ingest(sample);
    }
    Json(json!({ "ok": true }))
}

pub(super) async fn api_monitor_history(
    State(core): State<AppCore>,
    Query(q): Query<MonitorHistoryQuery>,
) -> Json<Value> {
    let range_raw = q.range.as_deref().unwrap_or("3m");
    let canonical = match range_raw {
        "15m" | "1h" | "24h" => range_raw,
        _ => "3m",
    };
    let (max_pts, samples) = core
        .monitor_store
        .lock()
        .map(|s| s.query_range(canonical))
        .unwrap_or((60, Vec::new()));
    Json(json!({
        "ok": true,
        "range": canonical,
        "maxPts": max_pts,
        "samples": samples,
    }))
}
