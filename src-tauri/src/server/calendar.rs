use crate::models::CalendarItem;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

fn calendar_store_path() -> std::path::PathBuf {
    crate::agy_hooks::nova_data_dir().join("calendar.json")
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SaveCalendarReq {
    items: Vec<CalendarItem>,
}

pub(super) async fn api_get_calendar() -> Json<Value> {
    let path = calendar_store_path();
    let items: Vec<CalendarItem> = std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<CalendarItem>>(&raw).ok())
        .unwrap_or_default();
    Json(json!({ "ok": true, "items": items }))
}

pub(super) async fn api_save_calendar(Json(req): Json<SaveCalendarReq>) -> impl IntoResponse {
    let path = calendar_store_path();
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let tmp = path.with_extension("json.tmp");
    match serde_json::to_string_pretty(&req.items) {
        Ok(serialized) => {
            if let Err(e) = std::fs::write(&tmp, serialized) {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e.to_string() })),
                );
            }
            let _ = std::fs::remove_file(&path);
            if let Err(e) = std::fs::rename(&tmp, &path) {
                return (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    Json(json!({ "ok": false, "error": e.to_string() })),
                );
            }
            (StatusCode::OK, Json(json!({ "ok": true })))
        }
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}
