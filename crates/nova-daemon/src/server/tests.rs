use super::*;
use crate::models::{AgentSession, CalendarItem, CalendarRepeatSlot, FileDiffPreview, SessionTurn};
use std::collections::BTreeMap;
use std::time::Duration;

fn synthetic_session(id: &str, created_by_nova: bool) -> AgentSession {
    let diff = FileDiffPreview {
        file_path: "/tmp/demo/main.rs".to_string(),
        added_lines: 2,
        removed_lines: 1,
        unified_diff: "--- a/main.rs\n+++ b/main.rs\n@@ -1 +1,2 @@\n-old\n+new\n+line\n"
            .to_string(),
        timestamp: "2026-12-27T05:00:00Z".to_string(),
        start_line: Some(1),
        undo_target: None,
        undo_replacement: None,
        reverted: false,
    };
    let turn = SessionTurn {
        id: format!("{id}-t1"),
        user_prompt: "hello".to_string(),
        assistant_output: Some("world".to_string()),
        thinking: None,
        model_name: Some("Gemini Neon".to_string()),
        tool_calls_count: 1,
        files_touched_count: 1,
        focus_groups: Vec::new(),
        diffs: vec![diff.clone()],
        question_exchanges: Vec::new(),
        artifacts: Vec::new(),
        started_at: Some("2026-12-27T05:00:00Z".to_string()),
        completed_at: Some("2026-12-27T05:00:02Z".to_string()),
        is_active: false,
        checkpoint: None,
    };
    AgentSession {
        conversation_id: id.to_string(),
        agent: "agy".to_string(),
        created_by_nova,
        runtime_provider: None,
        runtime_sandbox: None,
        runtime_approval: None,
        runtime_model: None,
        runtime_effort: None,
        runtime_permission_preset: None,
        workspace_path: "/tmp/demo".to_string(),
        workspace_name: "demo".to_string(),
        git_branch: Some("main".to_string()),
        model_name: Some("Gemini Neon".to_string()),
        custom_title: None,
        last_user_input: Some("hello".to_string()),
        status: "completed".to_string(),
        phase: "done".to_string(),
        current_focus: None,
        mid_process_note: None,
        latest_thinking: None,
        latest_output: Some("world".to_string()),
        plan_steps: Vec::new(),
        focus_groups: Vec::new(),
        question_exchanges: Vec::new(),
        artifacts: Vec::new(),
        turns: vec![turn],
        transcript_path: None,
        queued_messages: Vec::new(),
        stop_requested: false,
        bg_running: false,
        cli_conversation_id: None,
        last_error: None,
        active_tool: None,
        steps: Vec::new(),
        diffs: vec![diff],
        subagents: Vec::new(),
        process_chain: Vec::new(),
        started_at: "2026-12-27T05:00:00Z".to_string(),
        updated_at: "2026-12-27T05:00:02Z".to_string(),
        commands_count: 1,
        files_touched_count: 1,
        context_used_tokens: Some(1200),
        context_window_tokens: Some(100000),
        session_cost_usd: None,
        available_commands: Vec::new(),
        runtime_sandbox_enabled: false,
        runtime_extra_dirs: Vec::new(),
        runtime_custom_agent: None,
        runtime_service_tier: None,
        runtime_orchestrator_planner: None,
        runtime_orchestrator_executor: None,
        rewind_context_prompt: None,
        fork_on_next_turn: false,
        worktree: None,
    }
}

async fn spawn_test_server(core: AppCore) -> (SocketAddr, tokio::task::JoinHandle<()>) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind ephemeral port");
    let addr = listener.local_addr().expect("local_addr");
    let router = build_http_router(core);
    let handle = tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    (addr, handle)
}

async fn read_next_ndjson_line(resp: &mut reqwest::Response, buf: &mut Vec<u8>) -> Value {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        if let Some(pos) = buf.iter().position(|&b| b == b'\n') {
            let line = buf.drain(..=pos).collect::<Vec<u8>>();
            let text = String::from_utf8(line).expect("valid utf8 ndjson line");
            return serde_json::from_str(text.trim()).expect("valid json ndjson line");
        }
        let chunk = tokio::time::timeout_at(deadline, resp.chunk())
            .await
            .expect("timed out waiting for NDJSON line")
            .expect("stream error")
            .expect("unexpected EOF on NDJSON stream");
        buf.extend_from_slice(&chunk);
    }
}

#[tokio::test]
async fn http_health_auth_and_origin_enforcement() {
    let token = "test-secret-token";
    let core = AppCore::new_for_test(token);
    let (addr, server) = spawn_test_server(core).await;
    let client = reqwest::Client::new();
    let base = format!("http://{addr}");

    // Public unauthenticated health probe
    let health = client
        .get(format!("{base}/api/health"))
        .send()
        .await
        .expect("health request");
    assert_eq!(health.status(), reqwest::StatusCode::OK);
    let health_json: Value = health.json().await.expect("health json");
    assert_eq!(health_json["ok"], true);

    // Missing token -> 401
    let no_tok = client
        .get(format!("{base}/api/snapshot"))
        .send()
        .await
        .expect("snapshot without token");
    assert_eq!(no_tok.status(), reqwest::StatusCode::UNAUTHORIZED);

    // Wrong token -> 401
    let bad_tok = client
        .get(format!("{base}/api/snapshot"))
        .header("X-Nova-Token", "wrong-token")
        .send()
        .await
        .expect("snapshot with bad token");
    assert_eq!(bad_tok.status(), reqwest::StatusCode::UNAUTHORIZED);

    // Hook endpoint without token -> 401 with fail-open allow decision
    let hook = client
        .post(format!("{base}/api/hook"))
        .json(&json!({}))
        .send()
        .await
        .expect("hook without token");
    assert_eq!(hook.status(), reqwest::StatusCode::UNAUTHORIZED);
    let hook_json: Value = hook.json().await.expect("hook json");
    assert_eq!(hook_json["decision"], "allow");

    // Untrusted browser Origin -> 403 even with valid token
    let bad_origin = client
        .get(format!("{base}/api/snapshot"))
        .header("X-Nova-Token", token)
        .header("Origin", "https://evil.example")
        .send()
        .await
        .expect("snapshot with untrusted origin");
    assert_eq!(bad_origin.status(), reqwest::StatusCode::FORBIDDEN);

    // Valid X-Nova-Token -> 200
    let ok_header = client
        .get(format!("{base}/api/snapshot"))
        .header("X-Nova-Token", token)
        .send()
        .await
        .expect("snapshot with x-nova-token");
    assert_eq!(ok_header.status(), reqwest::StatusCode::OK);

    // Valid Authorization: Bearer -> 200
    let ok_bearer = client
        .get(format!("{base}/api/snapshot"))
        .header("Authorization", format!("Bearer {token}"))
        .send()
        .await
        .expect("snapshot with bearer");
    assert_eq!(ok_bearer.status(), reqwest::StatusCode::OK);

    server.abort();
}

#[tokio::test]
async fn ndjson_events_stream_compacts_and_pushes_live_snapshots() {
    let token = "stream-test-token";
    let core = AppCore::new_for_test(token);
    {
        let mut g = core.inner.lock().unwrap();
        g.sessions.push(synthetic_session("nova-chat-1", true));
        g.sessions.push(synthetic_session("external-chat-1", false));
    }

    let (addr, server) = spawn_test_server(core.clone()).await;
    let client = reqwest::Client::new();
    let mut resp = client
        .get(format!("http://{addr}/api/events?compact=1"))
        .header("X-Nova-Token", token)
        .send()
        .await
        .expect("events request");

    assert_eq!(resp.status(), reqwest::StatusCode::OK);
    let ctype = resp
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or_default();
    assert!(ctype.contains("application/x-ndjson"), "got {ctype}");

    let mut buf = Vec::new();
    let first = read_next_ndjson_line(&mut resp, &mut buf).await;
    assert_eq!(first["type"], "snapshot");
    let sessions = first["data"]["sessions"]
        .as_array()
        .expect("sessions array");
    let nova_sess = sessions
        .iter()
        .find(|s| s["conversationId"] == "nova-chat-1")
        .expect("nova session present");
    let ext_sess = sessions
        .iter()
        .find(|s| s["conversationId"] == "external-chat-1")
        .expect("external session present");

    assert_eq!(nova_sess["turns"].as_array().unwrap().len(), 1);
    assert_eq!(nova_sess["diffs"].as_array().unwrap().len(), 1);
    assert_eq!(ext_sess["turns"].as_array().unwrap().len(), 0);
    assert_eq!(ext_sess["diffs"].as_array().unwrap().len(), 0);

    // Live broadcast emits an `approvals` event followed by the updated `snapshot`
    core.broadcast_snapshot(None);
    let second = {
        let ev1 = read_next_ndjson_line(&mut resp, &mut buf).await;
        if ev1["type"] == "approvals" {
            read_next_ndjson_line(&mut resp, &mut buf).await
        } else {
            ev1
        }
    };
    assert_eq!(second["type"], "snapshot");
    assert_eq!(second["data"]["sessions"].as_array().unwrap().len(), 2);

    // Broadcasting `_shutdown` terminates the active NDJSON stream promptly.
    let _ = core.events_tx.send(json!({ "type": "_shutdown" }));
    let eof = tokio::time::timeout(std::time::Duration::from_secs(1), resp.chunk())
        .await
        .expect("events stream should terminate promptly on _shutdown")
        .expect("chunk read ok");
    assert!(eof.is_none(), "expected EOF after _shutdown broadcast");

    server.abort();
}

#[test]
fn calendar_recurrence_serialization_and_atomic_persistence() {
    let mut done_dates = BTreeMap::new();
    done_dates.insert("2026-12-27".to_string(), true);

    let items = vec![CalendarItem {
        id: "ev-lecture-1".to_string(),
        title: "Software Engineering Lecture".to_string(),
        color: "blue".to_string(),
        gcal: false,
        date: None,
        start: "09:00".to_string(),
        end: "11:00".to_string(),
        note: "Room 302".to_string(),
        tag: Some("study".to_string()),
        slots: vec![
            CalendarRepeatSlot {
                days: vec![1, 3],
                start: "09:00".to_string(),
                end: "11:00".to_string(),
                note: "Mon/Wed".to_string(),
            },
            CalendarRepeatSlot {
                days: vec![5],
                start: "13:00".to_string(),
                end: "14:30".to_string(),
                note: "Lab".to_string(),
            },
        ],
        done_dates,
    }];

    // Verify camelCase schema contract expected by QML
    let val = serde_json::to_value(&items[0]).expect("serialize CalendarItem");
    assert_eq!(val["doneDates"]["2026-12-27"], true);
    assert_eq!(val["slots"].as_array().unwrap().len(), 2);
    assert!(val.get("done_dates").is_none());

    // Missing optional fields deserialize with clean defaults
    let minimal: CalendarItem =
        serde_json::from_str(r#"{"id":"min-1","title":"Quick Task"}"#).expect("minimal parse");
    assert!(minimal.slots.is_empty());
    assert!(minimal.done_dates.is_empty());
    assert!(!minimal.gcal);

    // Atomic save/load round-trip in isolated temp dir
    let dir = std::env::temp_dir().join(format!("nova-cal-test-{}", uuid::Uuid::new_v4()));
    let path = dir.join("calendar.json");
    calendar::save_calendar_to_path(&path, &items).expect("save calendar");
    assert!(path.is_file());
    assert!(!path.with_extension("json.tmp").exists());

    let loaded = calendar::load_calendar_from_path(&path);
    assert_eq!(loaded.len(), 1);
    assert_eq!(loaded[0].id, "ev-lecture-1");
    assert_eq!(loaded[0].slots.len(), 2);
    assert_eq!(loaded[0].slots[1].days, vec![5]);
    assert_eq!(loaded[0].done_dates.get("2026-12-27"), Some(&true));

    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn compact_event_strips_undo_fields_and_caps_historical_diffs() {
    let huge_diff = "x".repeat(9000);
    let huge_detail = "d".repeat(3000);
    let ev = json!({
        "type": "snapshot",
        "data": {
            "sessions": [{
                "conversationId": "nova-1",
                "createdByNova": true,
                "diffs": [{
                    "filePath": "/tmp/a.rs",
                    "unifiedDiff": "short",
                    "undoTarget": "old",
                    "undoReplacement": "new"
                }],
                "turns": [
                    {
                        "id": "t1",
                        "diffs": [{
                            "filePath": "/tmp/a.rs",
                            "unifiedDiff": huge_diff,
                            "undoTarget": "secret-old",
                            "undoReplacement": "secret-new"
                        }],
                        "focusGroups": [{
                            "steps": [{
                                "unifiedDiff": huge_diff,
                                "detail": huge_detail
                            }]
                        }]
                    },
                    {
                        "id": "t2",
                        "diffs": [{
                            "filePath": "/tmp/b.rs",
                            "unifiedDiff": huge_diff,
                            "undoTarget": "latest-old",
                            "undoReplacement": "latest-new"
                        }]
                    }
                ]
            }]
        }
    });

    let out = compact_event_value(ev);
    let s = &out["data"]["sessions"][0];
    assert!(s["diffs"][0].get("undoTarget").is_none());
    assert!(s["diffs"][0].get("undoReplacement").is_none());

    // Historical turn 0: undo fields stripped, diff & detail capped
    let t0 = &s["turns"][0];
    assert!(t0["diffs"][0].get("undoTarget").is_none());
    assert!(t0["diffs"][0].get("undoReplacement").is_none());
    let t0_diff = t0["diffs"][0]["unifiedDiff"].as_str().unwrap();
    assert!(t0_diff.len() < 4200 && t0_diff.contains("truncated in compact stream"));
    let t0_step_diff = t0["focusGroups"][0]["steps"][0]["unifiedDiff"]
        .as_str()
        .unwrap();
    assert!(t0_step_diff.len() < 4200 && t0_step_diff.contains("truncated in compact stream"));
    let t0_step_detail = t0["focusGroups"][0]["steps"][0]["detail"].as_str().unwrap();
    assert!(t0_step_detail.len() < 1600 && t0_step_detail.contains("truncated in compact stream"));

    // Latest turn 1: undo fields stripped, live diff preserved untruncated
    let t1 = &s["turns"][1];
    assert!(t1["diffs"][0].get("undoTarget").is_none());
    assert_eq!(t1["diffs"][0]["unifiedDiff"].as_str().unwrap().len(), 9000);
}

#[tokio::test]
async fn monitor_ingest_and_history_endpoints_require_auth_and_rollup() {
    let token = "monitor-test-token";
    let core = AppCore::new_for_test(token);
    let (addr, server) = spawn_test_server(core).await;
    let client = reqwest::Client::new();
    let base = format!("http://{addr}");

    let unauth = client
        .get(format!("{base}/api/monitor/history?range=15m"))
        .send()
        .await
        .expect("unauth history");
    assert_eq!(unauth.status(), reqwest::StatusCode::UNAUTHORIZED);

    let payload = json!({
        "tsMs": 1_700_000_010_000_i64,
        "timeLabel": "12:00:10",
        "cpu": 42.5,
        "ram": 35.0,
        "ramGb": 10.5,
        "diskMb": 4.2,
        "diskReadMb": 3.0,
        "diskWriteMb": 1.2,
        "netKb": 512.0,
        "netRxKb": 400.0,
        "netTxKb": 112.0,
        "gpu": 28.0,
        "gpuMhz": 1200,
        "hasTop": true,
        "top": { "cpu": [{ "pid": 123, "comm": "rustc" }] }
    });
    let ing = client
        .post(format!("{base}/api/monitor/ingest"))
        .header("X-Nova-Token", token)
        .json(&payload)
        .send()
        .await
        .expect("ingest request");
    assert_eq!(ing.status(), reqwest::StatusCode::OK);

    let hist = client
        .get(format!("{base}/api/monitor/history?range=15m"))
        .header("X-Nova-Token", token)
        .send()
        .await
        .expect("history request");
    assert_eq!(hist.status(), reqwest::StatusCode::OK);
    let body: Value = hist.json().await.expect("history json");
    assert_eq!(body["ok"], true);
    assert_eq!(body["range"], "15m");
    assert_eq!(body["maxPts"], 90);
    let samples = body["samples"].as_array().expect("samples array");
    assert_eq!(samples.len(), 1);
    assert_eq!(samples[0]["cpu"], 42.5);

    server.abort();
}

#[tokio::test]
async fn knowledge_endpoint_requires_auth_and_lists_wiki() {
    let token = "knowledge-test-token";
    let core = AppCore::new_for_test(token);
    let (addr, server) = spawn_test_server(core).await;
    let client = reqwest::Client::new();
    let base = format!("http://{addr}");

    let unauth = client
        .get(format!("{base}/api/knowledge?topic=list"))
        .send()
        .await
        .expect("unauth knowledge");
    assert_eq!(unauth.status(), reqwest::StatusCode::UNAUTHORIZED);

    let res = client
        .get(format!("{base}/api/knowledge?topic=list"))
        .header("X-Nova-Token", token)
        .send()
        .await
        .expect("knowledge list");
    assert_eq!(res.status(), reqwest::StatusCode::OK);
    let body: Value = res.json().await.expect("knowledge json");
    assert_eq!(body["ok"], true);
    assert_eq!(body["topic"], "list");
    assert!(body["pages"].is_array());

    server.abort();
}
