use crate::shelf::{
    add_shelf_item, clear_unpinned_shelf_items, copy_many_shelf_items_to_clipboard,
    copy_shelf_item_to_clipboard, delete_shelf_item, load_shelf_items, reveal_shelf_item,
    set_shelf_item_pinned, AddShelfParams,
};
use crate::state::AppCore;
use axum::extract::State;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

pub(super) async fn api_get_shelf() -> Json<Value> {
    let items = tokio::task::spawn_blocking(load_shelf_items)
        .await
        .unwrap_or_default();
    Json(json!({ "ok": true, "items": items }))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShelfAddReq {
    section: String,
    kind: String,
    title: Option<String>,
    text_content: Option<String>,
    mime_type: Option<String>,
    data_url: Option<String>,
    source: Option<String>,
    #[serde(default)]
    pinned: bool,
}

pub(super) async fn api_shelf_add(
    State(core): State<AppCore>,
    Json(req): Json<ShelfAddReq>,
) -> impl IntoResponse {
    let params = AddShelfParams {
        section: req.section,
        kind: req.kind,
        title: req.title,
        text_content: req.text_content,
        mime_type: req.mime_type,
        data_url: req.data_url,
        source: req.source,
        pinned: req.pinned,
    };
    match tokio::task::spawn_blocking(move || add_shelf_item(params)).await {
        Ok(Ok(item)) => {
            let _ = core.events_tx.send(json!({ "type": "shelf_updated" }));
            (StatusCode::OK, Json(json!({ "ok": true, "item": item })))
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": format!("Shelf add failed: {e}") })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShelfPinReq {
    id: String,
    pinned: bool,
}

pub(super) async fn api_shelf_pin(
    State(core): State<AppCore>,
    Json(req): Json<ShelfPinReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || set_shelf_item_pinned(&req.id, req.pinned)).await {
        Ok(Ok(items)) => {
            let _ = core.events_tx.send(json!({ "type": "shelf_updated" }));
            (StatusCode::OK, Json(json!({ "ok": true, "items": items })))
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShelfIdReq {
    id: String,
}

pub(super) async fn api_shelf_delete(
    State(core): State<AppCore>,
    Json(req): Json<ShelfIdReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || delete_shelf_item(&req.id)).await {
        Ok(Ok(items)) => {
            let _ = core.events_tx.send(json!({ "type": "shelf_updated" }));
            (StatusCode::OK, Json(json!({ "ok": true, "items": items })))
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShelfClearReq {
    section: Option<String>,
}

pub(super) async fn api_shelf_clear(
    State(core): State<AppCore>,
    Json(req): Json<ShelfClearReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || clear_unpinned_shelf_items(req.section.as_deref()))
        .await
    {
        Ok(Ok(items)) => {
            let _ = core.events_tx.send(json!({ "type": "shelf_updated" }));
            (StatusCode::OK, Json(json!({ "ok": true, "items": items })))
        }
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

pub(super) async fn api_shelf_copy(Json(req): Json<ShelfIdReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || copy_shelf_item_to_clipboard(&req.id)).await {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ShelfCopyManyReq {
    ids: Vec<String>,
}

pub(super) async fn api_shelf_copy_many(
    Json(req): Json<ShelfCopyManyReq>,
) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || copy_many_shelf_items_to_clipboard(&req.ids)).await {
        Ok(Ok(count)) => (StatusCode::OK, Json(json!({ "ok": true, "count": count }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}

pub(super) async fn api_shelf_reveal(Json(req): Json<ShelfIdReq>) -> impl IntoResponse {
    match tokio::task::spawn_blocking(move || reveal_shelf_item(&req.id)).await {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(e)) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": e })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": e.to_string() })),
        ),
    }
}
