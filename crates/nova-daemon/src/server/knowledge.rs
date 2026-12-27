use axum::extract::Query;
use axum::Json;
use serde::Deserialize;
use serde_json::Value;

#[derive(Deserialize)]
pub(super) struct KnowledgeQuery {
    topic: Option<String>,
    q: Option<String>,
    limit: Option<usize>,
    refresh: Option<u8>,
}

pub(super) async fn api_knowledge(Query(params): Query<KnowledgeQuery>) -> Json<Value> {
    let force_refresh = params.refresh == Some(1);
    let commit_limit = params.limit.unwrap_or(10).clamp(1, 20);
    Json(crate::knowledge::query_knowledge(
        params.topic.as_deref(),
        params.q.as_deref(),
        commit_limit,
        force_refresh,
    ))
}
