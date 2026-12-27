use super::http::err_response;
use crate::models::CalendarItem;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

fn calendar_store_path() -> std::path::PathBuf {
    crate::fs_utils::nova_data_dir().join("calendar.json")
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SaveCalendarReq {
    items: Vec<CalendarItem>,
}

pub(crate) fn load_calendar_from_path(path: &std::path::Path) -> Vec<CalendarItem> {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<CalendarItem>>(&raw).ok())
        .unwrap_or_default()
}

pub(crate) fn save_calendar_to_path(
    path: &std::path::Path,
    items: &[CalendarItem],
) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("json.tmp");
    let serialized = serde_json::to_string_pretty(items).map_err(|e| e.to_string())?;
    std::fs::write(&tmp, serialized).map_err(|e| e.to_string())?;
    let _ = std::fs::remove_file(path);
    std::fs::rename(&tmp, path).map_err(|e| e.to_string())
}

pub(super) async fn api_get_calendar() -> Json<Value> {
    let path = calendar_store_path();
    let items = load_calendar_from_path(&path);
    Json(json!({ "ok": true, "items": items }))
}

pub(super) async fn api_save_calendar(Json(req): Json<SaveCalendarReq>) -> impl IntoResponse {
    let path = calendar_store_path();
    match save_calendar_to_path(&path, &req.items) {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::INTERNAL_SERVER_ERROR, e),
    }
}
