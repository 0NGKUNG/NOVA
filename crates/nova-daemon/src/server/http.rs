//! Shared HTTP response helpers for the local axum API.

use axum::http::StatusCode;
use axum::Json;
use serde_json::{json, Value};

pub type ApiResponse = (StatusCode, Json<Value>);

/// `{ "ok": false, "error": <message> }` with the given status.
pub fn err_response(status: StatusCode, message: impl ToString) -> ApiResponse {
    (
        status,
        Json(json!({ "ok": false, "error": message.to_string() })),
    )
}
