use super::http::err_response;
use crate::chat::voice::{
    cancel_active, create_live_ephemeral_token, delete_custom_voice_mode, execute_jarvis_command,
    find_voice_mode, gemini_api_key_candidates, get_voice_status, is_gemini_quota_error,
    jarvis_help_text, list_voice_modes, process_audio_file, send_live_text, set_active_voice_mode,
    set_auto_speak, speak_text, start_live_session, start_recording, stop_and_process_recording,
    stop_live_session, stop_tts, synthesize_live_preview_wav, toggle_live_session,
    toggle_recording, tts_dir, upsert_custom_voice_mode, LiveStartRequest, TtsRequest,
    VoiceModePreset, VoiceProcessFileRequest, VoiceRecordStartRequest, VoiceRecordStopRequest,
};
use crate::state::AppCore;
use axum::extract::State;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

pub(super) async fn api_voice_status() -> Json<Value> {
    Json(json!({ "ok": true, "status": get_voice_status() }))
}

pub(super) async fn api_voice_modes_list() -> Json<Value> {
    Json(json!({ "ok": true, "modes": list_voice_modes(), "help": jarvis_help_text() }))
}

pub(super) async fn api_voice_modes_upsert(Json(mode): Json<VoiceModePreset>) -> impl IntoResponse {
    match upsert_custom_voice_mode(mode) {
        Ok(modes) => (StatusCode::OK, Json(json!({ "ok": true, "modes": modes }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct VoiceModeIdReq {
    mode_id: String,
}

pub(super) async fn api_voice_modes_delete(Json(req): Json<VoiceModeIdReq>) -> impl IntoResponse {
    match delete_custom_voice_mode(&req.mode_id) {
        Ok(modes) => (StatusCode::OK, Json(json!({ "ok": true, "modes": modes }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_voice_set_mode(
    State(core): State<AppCore>,
    Json(req): Json<VoiceModeIdReq>,
) -> impl IntoResponse {
    match set_active_voice_mode(&core, &req.mode_id) {
        Ok(mode) => (
            StatusCode::OK,
            Json(json!({ "ok": true, "mode": mode, "status": get_voice_status() })),
        ),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct VoiceAutoSpeakReq {
    enabled: bool,
}

pub(super) async fn api_voice_auto_speak(
    State(core): State<AppCore>,
    Json(req): Json<VoiceAutoSpeakReq>,
) -> Json<Value> {
    Json(json!({ "ok": true, "status": set_auto_speak(&core, req.enabled) }))
}

pub(super) async fn api_voice_record_start(
    State(core): State<AppCore>,
    body: Option<Json<VoiceRecordStartRequest>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    match start_recording(&core, req) {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_voice_record_stop(
    State(core): State<AppCore>,
    body: Option<Json<VoiceRecordStopRequest>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    match stop_and_process_recording(core, req).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct VoiceToggleReq {
    #[serde(default)]
    mode_id: Option<String>,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    wait: bool,
}

pub(super) async fn api_voice_record_toggle(
    State(core): State<AppCore>,
    body: Option<Json<VoiceToggleReq>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    match toggle_recording(core, req.mode_id, req.title, req.wait).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_voice_cancel(State(core): State<AppCore>) -> Json<Value> {
    Json(cancel_active(&core))
}

pub(super) async fn api_voice_process(
    State(core): State<AppCore>,
    Json(req): Json<VoiceProcessFileRequest>,
) -> impl IntoResponse {
    match process_audio_file(core, req).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_tts(
    State(core): State<AppCore>,
    Json(req): Json<TtsRequest>,
) -> impl IntoResponse {
    match speak_text(&core, req).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_tts_stop(State(core): State<AppCore>) -> Json<Value> {
    Json(json!({ "ok": true, "stopped": stop_tts(&core) }))
}

pub(super) async fn api_chat_live_start(
    State(core): State<AppCore>,
    body: Option<Json<LiveStartRequest>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    match start_live_session(&core, req) {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct LiveTextReq {
    text: String,
}

pub(super) async fn api_chat_live_send_text(Json(req): Json<LiveTextReq>) -> impl IntoResponse {
    match send_live_text(&req.text).await {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_live_stop(State(core): State<AppCore>) -> Json<Value> {
    Json(json!({ "ok": true, "stopped": stop_live_session(&core) }))
}

pub(super) async fn api_chat_live_toggle(
    State(core): State<AppCore>,
    body: Option<Json<LiveStartRequest>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    match toggle_live_session(core, req).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct LiveTokenReq {
    #[serde(default)]
    mode_id: Option<String>,
    #[serde(default)]
    topic: Option<String>,
    #[serde(default)]
    target_language_code: Option<String>,
    #[serde(default)]
    voice: Option<String>,
    #[serde(default = "default_expire_mins")]
    expire_minutes: i64,
}

fn default_expire_mins() -> i64 {
    30
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct LivePreviewReq {
    voice: String,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    mode_id: Option<String>,
}

pub(super) async fn api_chat_live_preview(Json(req): Json<LivePreviewReq>) -> impl IntoResponse {
    let voice = req.voice.trim();
    if voice.is_empty()
        || voice.len() > 64
        || !voice
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        return err_response(StatusCode::BAD_REQUEST, "Invalid voice name.");
    }
    let mode_id = req.mode_id.as_deref().unwrap_or("live");
    let Some(mode) = find_voice_mode(mode_id) else {
        return err_response(
            StatusCode::BAD_REQUEST,
            format!("Unknown voice mode '{mode_id}'."),
        );
    };
    let line = req
        .text
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| format!("อ้าว สวัสดีนะ นี่เสียง {voice} ค่ะ พร้อมคุยเสมอเลย"));
    match synthesize_live_preview_wav(&mode, voice, &line).await {
        Ok((wav, transcript)) => {
            let path = tts_dir().join(format!("preview-live-{}.wav", voice.to_ascii_lowercase()));
            if let Err(e) = tokio::fs::write(&path, &wav).await {
                return err_response(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    format!("Save failed: {e}"),
                );
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "voice": voice,
                    "audioPath": path.to_string_lossy().to_string(),
                    "transcript": transcript,
                    "bytes": wav.len(),
                })),
            )
        }
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_live_token(body: Option<Json<LiveTokenReq>>) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    let mode_id = req.mode_id.as_deref().unwrap_or("quiz");
    let Some(mode) = find_voice_mode(mode_id) else {
        return err_response(
            StatusCode::BAD_REQUEST,
            format!("Unknown voice mode '{mode_id}'."),
        );
    };
    let candidates = match gemini_api_key_candidates() {
        Ok(k) => k,
        Err(e) => return err_response(StatusCode::BAD_REQUEST, e),
    };
    let client = match reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
    {
        Ok(c) => c,
        Err(e) => return err_response(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()),
    };
    let mut last_err = String::new();
    for (ci, (tier, api_key)) in candidates.iter().enumerate() {
        let has_fb = ci + 1 < candidates.len();
        match create_live_ephemeral_token(
            &client,
            api_key,
            &mode,
            req.topic.as_deref(),
            req.target_language_code.as_deref(),
            req.voice.as_deref(),
            req.expire_minutes,
        )
        .await
        {
            Ok(tok) => {
                return (
                    StatusCode::OK,
                    Json(json!({ "ok": true, "tier": tier, "session": tok })),
                );
            }
            Err(e) if has_fb && is_gemini_quota_error(&e) => {
                eprintln!(
                    "[nova-live] {tier} key quota hit on ephemeral token, falling back to paid"
                );
                last_err = e;
            }
            Err(e) => return err_response(StatusCode::BAD_REQUEST, e),
        }
    }
    err_response(StatusCode::BAD_REQUEST, last_err)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct JarvisCommandReq {
    input: String,
    #[serde(default)]
    thread_id: Option<String>,
}

pub(super) async fn api_chat_command(
    State(core): State<AppCore>,
    Json(req): Json<JarvisCommandReq>,
) -> impl IntoResponse {
    match execute_jarvis_command(core, &req.input, req.thread_id).await {
        Ok(v) => (StatusCode::OK, Json(v)),
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_memory_get() -> Json<Value> {
    Json(crate::chat::memory::memory_snapshot_json())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct MemoryRememberReq {
    fact: String,
}

pub(super) async fn api_chat_memory_remember(
    State(core): State<AppCore>,
    Json(req): Json<MemoryRememberReq>,
) -> impl IntoResponse {
    match crate::chat::memory::add_memory_fact(&req.fact) {
        Ok(_) => {
            let _ = core.events_tx.send(json!({
                "type": "memory_updated",
                "addedFacts": [req.fact.trim()],
            }));
            (
                StatusCode::OK,
                Json(crate::chat::memory::memory_snapshot_json()),
            )
        }
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct MemoryForgetReq {
    keyword: String,
}

pub(super) async fn api_chat_memory_forget(
    State(core): State<AppCore>,
    Json(req): Json<MemoryForgetReq>,
) -> impl IntoResponse {
    match crate::chat::memory::forget_memory_matching(&req.keyword) {
        Ok((_, removed)) => {
            if removed > 0 {
                let _ = core.events_tx.send(json!({
                    "type": "memory_updated",
                    "removed": removed,
                }));
            }
            let mut snap = crate::chat::memory::memory_snapshot_json();
            snap["removed"] = json!(removed);
            (StatusCode::OK, Json(snap))
        }
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

pub(super) async fn api_chat_memory_clear(State(core): State<AppCore>) -> impl IntoResponse {
    match crate::chat::memory::clear_memory() {
        Ok(_) => {
            let _ = core
                .events_tx
                .send(json!({ "type": "memory_updated", "cleared": true }));
            (
                StatusCode::OK,
                Json(crate::chat::memory::memory_snapshot_json()),
            )
        }
        Err(e) => err_response(StatusCode::INTERNAL_SERVER_ERROR, e),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct NotchContextReq {
    open: bool,
    #[serde(default)]
    active_tab: String,
    #[serde(default)]
    system_sub_tab: String,
}

pub(super) async fn api_notch_context(Json(req): Json<NotchContextReq>) -> Json<Value> {
    crate::chat::voice::update_notch_context(req.open, &req.active_tab, &req.system_sub_tab);
    Json(json!({ "ok": true }))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct MemoryExtractReq {
    #[serde(default)]
    label: Option<String>,
    transcript: String,
}

pub(super) async fn api_chat_memory_extract(
    State(core): State<AppCore>,
    Json(req): Json<MemoryExtractReq>,
) -> impl IntoResponse {
    let label = req.label.as_deref().unwrap_or("Chat");
    match crate::chat::memory::extract_and_merge_session_memory(label, &req.transcript).await {
        Ok(Some(res)) => {
            let _ = core.events_tx.send(json!({
                "type": "memory_updated",
                "addedFacts": res.added_facts,
                "recap": res.recap,
            }));
            let mut snap = crate::chat::memory::memory_snapshot_json();
            snap["addedFacts"] = json!(res.added_facts);
            snap["recap"] = json!(res.recap);
            (StatusCode::OK, Json(snap))
        }
        Ok(None) => {
            let mut snap = crate::chat::memory::memory_snapshot_json();
            snap["addedFacts"] = json!([]);
            snap["recap"] = Value::Null;
            (StatusCode::OK, Json(snap))
        }
        Err(e) => err_response(StatusCode::BAD_REQUEST, e),
    }
}

// ---- Native In-Process ONNX Wake Word Controller ----

#[derive(Default)]
struct WakeWordState {
    generation: u64,
    active: bool,
    ready: bool,
    model: String,
    verifier: bool,
    vad_threshold: f32,
    threshold: f32,
    cooldown_sec: f64,
    last_error: Option<String>,
}

impl WakeWordState {
    fn to_json(&self) -> Value {
        json!({
            "ok": true,
            "active": self.active,
            "ready": self.ready,
            "model": self.model,
            "verifier": self.verifier,
            "vadThreshold": self.vad_threshold,
            "threshold": self.threshold,
            "cooldownSec": self.cooldown_sec,
            "lastError": self.last_error,
        })
    }
}

struct WakeWordController {
    runner: Option<nova_voice::wakeword::NativeWakeWordRunner>,
    state: Arc<Mutex<WakeWordState>>,
}

impl WakeWordController {
    fn new() -> Self {
        let cfg = nova_voice::wakeword::WakeWordConfig::default();
        Self {
            runner: None,
            state: Arc::new(Mutex::new(WakeWordState {
                threshold: cfg.threshold,
                cooldown_sec: cfg.cooldown_sec,
                vad_threshold: cfg.vad_threshold,
                ..Default::default()
            })),
        }
    }
}

fn wakeword_controller() -> &'static Mutex<WakeWordController> {
    static WW: OnceLock<Mutex<WakeWordController>> = OnceLock::new();
    WW.get_or_init(|| Mutex::new(WakeWordController::new()))
}

pub(crate) fn shutdown_wakeword() {
    let runner = {
        let mut ctrl = crate::lock_unpoisoned(wakeword_controller());
        let mut st = crate::lock_unpoisoned(&ctrl.state);
        st.generation = st.generation.wrapping_add(1);
        st.active = false;
        st.ready = false;
        drop(st);
        ctrl.runner.take()
    };
    if let Some(mut r) = runner {
        r.stop();
    }
}

pub(super) async fn api_wakeword_status() -> Json<Value> {
    let state_arc = {
        let ctrl = crate::lock_unpoisoned(wakeword_controller());
        Arc::clone(&ctrl.state)
    };
    let snap = crate::lock_unpoisoned(&state_arc).to_json();
    Json(snap)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct WakeWordSetReq {
    enabled: bool,
    #[serde(default)]
    restart: bool,
}

pub(super) async fn api_wakeword_set(
    State(core): State<AppCore>,
    Json(req): Json<WakeWordSetReq>,
) -> impl IntoResponse {
    if !req.enabled {
        let old_runner = {
            let mut ctrl = crate::lock_unpoisoned(wakeword_controller());
            let mut st = crate::lock_unpoisoned(&ctrl.state);
            let was_active = st.active || ctrl.runner.is_some();
            st.generation = st.generation.wrapping_add(1);
            st.active = false;
            st.ready = false;
            st.last_error = None;
            let snap = st.to_json();
            drop(st);
            let old = ctrl.runner.take();
            (old, was_active, snap)
        };
        if let Some(mut r) = old_runner.0 {
            let _ = tokio::task::spawn_blocking(move || r.stop()).await;
        }
        if old_runner.1 {
            let _ = core.events_tx.send(json!({
                "type": "wake_word",
                "event": "stopped",
            }));
        }
        return (StatusCode::OK, Json(old_runner.2));
    }

    let (old_runner, state_arc, my_gen) = {
        let mut ctrl = crate::lock_unpoisoned(wakeword_controller());
        let state_arc = Arc::clone(&ctrl.state);
        let my_gen = {
            let mut st = crate::lock_unpoisoned(&state_arc);
            if st.active && !req.restart {
                let snap = st.to_json();
                return (StatusCode::OK, Json(snap));
            }
            st.generation = st.generation.wrapping_add(1);
            st.active = true;
            st.ready = false;
            st.last_error = None;
            st.generation
        };
        let old = ctrl.runner.take();
        (old, state_arc, my_gen)
    };

    if let Some(mut r) = old_runner {
        let _ = tokio::task::spawn_blocking(move || r.stop()).await;
    }

    let vcfg = crate::chat::pool::load_voice_runtime_config();
    let model_override = if vcfg.wake_word_model.trim().is_empty() {
        None
    } else {
        Some(vcfg.wake_word_model.clone())
    };
    let ww_cfg = nova_voice::wakeword::WakeWordConfig {
        threshold: vcfg.wake_word_threshold as f32,
        cooldown_sec: vcfg.wake_word_cooldown_sec,
        model_override,
        ..Default::default()
    }
    .with_env_overrides();

    {
        let mut st = crate::lock_unpoisoned(&state_arc);
        if st.generation != my_gen {
            return (StatusCode::OK, Json(st.to_json()));
        }
        st.threshold = ww_cfg.threshold;
        st.cooldown_sec = ww_cfg.cooldown_sec;
        st.vad_threshold = ww_cfg.vad_threshold;
    }

    let cb_state = Arc::clone(&state_arc);
    let cb_tx = core.events_tx.clone();
    match nova_voice::wakeword::NativeWakeWordRunner::start(ww_cfg, None, move |ev| {
        let mut st = crate::lock_unpoisoned(&cb_state);
        if st.generation != my_gen {
            return;
        }
        match ev {
            nova_voice::wakeword::WakeWordEvent::Ready {
                model,
                verifier,
                vad,
            } => {
                st.ready = true;
                st.model = model.clone();
                st.verifier = verifier;
                st.vad_threshold = vad;
                st.last_error = None;
                let _ = cb_tx.send(json!({
                    "type": "wake_word",
                    "event": "ready",
                    "model": model,
                    "verifier": verifier,
                    "vad": vad,
                }));
            }
            nova_voice::wakeword::WakeWordEvent::Wake { model, score } => {
                let rounded = (f64::from(score) * 1000.0).round() / 1000.0;
                let _ = cb_tx.send(json!({
                    "type": "wake_word",
                    "event": "wake",
                    "model": model,
                    "score": rounded,
                }));
            }
            nova_voice::wakeword::WakeWordEvent::Error { message } => {
                st.active = false;
                st.ready = false;
                st.last_error = Some(message.clone());
                let _ = cb_tx.send(json!({
                    "type": "wake_word",
                    "event": "error",
                    "message": message,
                }));
            }
            nova_voice::wakeword::WakeWordEvent::Stopped => {
                st.ready = false;
                let _ = cb_tx.send(json!({
                    "type": "wake_word",
                    "event": "stopped",
                }));
            }
        }
    }) {
        Ok(mut runner) => {
            let mut ctrl = crate::lock_unpoisoned(wakeword_controller());
            let st_gen = crate::lock_unpoisoned(&state_arc).generation;
            if st_gen == my_gen {
                ctrl.runner = Some(runner);
                let snap = crate::lock_unpoisoned(&state_arc).to_json();
                (StatusCode::OK, Json(snap))
            } else {
                drop(ctrl);
                let _ = tokio::task::spawn_blocking(move || runner.stop()).await;
                let snap = crate::lock_unpoisoned(&state_arc).to_json();
                (StatusCode::OK, Json(snap))
            }
        }
        Err(err) => {
            let mut st = crate::lock_unpoisoned(&state_arc);
            if st.generation == my_gen {
                st.active = false;
                st.ready = false;
                st.last_error = Some(err.clone());
            }
            err_response(StatusCode::INTERNAL_SERVER_ERROR, err)
        }
    }
}
