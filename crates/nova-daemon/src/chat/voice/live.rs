use super::audio_io::write_markdown_note;
use super::gemini_audio::{
    build_live_setup_object, gemini_api_key_candidates, is_gemini_quota_error,
};
use super::live_tools::{execute_live_tool, LiveFunctionCall, LivePostAction};
use super::modes::{VoiceModeKind, VoiceModePreset};
use crate::state::AppCore;
use base64::Engine;
pub use nova_voice::dsp::{
    compute_pcm16_bands, wrap_pcm16_as_wav, BandSmoother, BargeInDetector, SilenceGate,
    SilenceGateAction, LIVE_BAND_COUNT,
};
#[cfg(test)]
pub use nova_voice::dsp::{compute_pcm16_level, compute_pcm16_rms, extract_startup_speech_chunks};
use nova_voice::transport::{AudioBridge, LiveFrame, WsLiveConnection, DEFAULT_LIVE_WS_URL};
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::time::Duration;
use tokio::sync::mpsc;

/// 100 ms of 16 kHz, 16-bit LE mono PCM = 1600 samples * 2 bytes.
const PCM_CHUNK_BYTES: usize = 3200;

#[derive(Debug)]
pub enum LiveControlMsg {
    SendText(String),
    Stop,
}

#[derive(Debug, Clone)]
pub struct LiveSessionHandle {
    pub session_id: String,
    pub mode_id: String,
    pub mode_kind: VoiceModeKind,
    pub tx: mpsc::Sender<LiveControlMsg>,
    pub abort_handle: tokio::task::AbortHandle,
}

#[derive(Debug, PartialEq)]
pub enum ParsedLiveEvent {
    SetupComplete,
    AudioChunk(Vec<u8>),
    InputTranscript(String),
    OutputTranscript(String),
    ToolCall(Vec<LiveFunctionCall>),
    Interrupted,
    TurnComplete,
    Usage(Value),
    GoAway(Option<String>),
    SessionResumption {
        handle: Option<String>,
        resumable: bool,
    },
}

/// Pure parser for `BidiGenerateContentServerMessage` JSON frames.
pub fn parse_live_server_message(raw: &str) -> Vec<ParsedLiveEvent> {
    let Ok(val) = serde_json::from_str::<Value>(raw) else {
        return Vec::new();
    };
    let mut events = Vec::new();

    if val.get("setupComplete").is_some() {
        events.push(ParsedLiveEvent::SetupComplete);
    }

    if let Some(go_away) = val.get("goAway") {
        let time_left = go_away
            .get("timeLeft")
            .and_then(Value::as_str)
            .map(str::to_string);
        events.push(ParsedLiveEvent::GoAway(time_left));
    }

    if let Some(sr) = val.get("sessionResumptionUpdate") {
        let resumable = sr
            .get("resumable")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let handle = sr
            .get("newHandle")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        events.push(ParsedLiveEvent::SessionResumption { handle, resumable });
    }

    if let Some(usage) = val.get("usageMetadata") {
        events.push(ParsedLiveEvent::Usage(usage.clone()));
    }

    if let Some(calls) = val
        .get("toolCall")
        .and_then(|tc| tc.get("functionCalls"))
        .and_then(Value::as_array)
    {
        let mut parsed_calls = Vec::new();
        for fc in calls {
            let Some(name) = fc
                .get("name")
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
            else {
                continue;
            };
            let id = fc
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let args = fc.get("args").cloned().unwrap_or_else(|| json!({}));
            parsed_calls.push(LiveFunctionCall {
                id,
                name: name.to_string(),
                args,
            });
        }
        if !parsed_calls.is_empty() {
            events.push(ParsedLiveEvent::ToolCall(parsed_calls));
        }
    }

    if let Some(sc) = val.get("serverContent") {
        if sc.get("interrupted").and_then(Value::as_bool) == Some(true) {
            events.push(ParsedLiveEvent::Interrupted);
        }
        if let Some(parts) = sc
            .get("modelTurn")
            .and_then(|mt| mt.get("parts"))
            .and_then(Value::as_array)
        {
            for part in parts {
                if let Some(data_b64) = part
                    .get("inlineData")
                    .and_then(|d| d.get("data"))
                    .and_then(Value::as_str)
                {
                    if let Ok(pcm) = base64::engine::general_purpose::STANDARD.decode(data_b64) {
                        if !pcm.is_empty() {
                            events.push(ParsedLiveEvent::AudioChunk(pcm));
                        }
                    }
                }
            }
        }
        if let Some(txt) = sc
            .get("inputTranscription")
            .and_then(|t| t.get("text"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        {
            events.push(ParsedLiveEvent::InputTranscript(txt.to_string()));
        }
        if let Some(txt) = sc
            .get("outputTranscription")
            .and_then(|t| t.get("text"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        {
            events.push(ParsedLiveEvent::OutputTranscript(txt.to_string()));
        }
        if sc.get("turnComplete").and_then(Value::as_bool) == Some(true) {
            events.push(ParsedLiveEvent::TurnComplete);
        }
    }

    events
}

fn audio_payload_json(pcm: &[u8]) -> String {
    let b64 = base64::engine::general_purpose::STANDARD.encode(pcm);
    json!({
        "realtimeInput": {
            "audio": {
                "data": b64,
                "mimeType": "audio/pcm;rate=16000"
            }
        }
    })
    .to_string()
}

fn audio_stream_end_json() -> String {
    json!({ "realtimeInput": { "audioStreamEnd": true } }).to_string()
}

/// Connects to `BidiGenerateContent` using `x-goog-api-key` header auth and completes setup,
/// trying ready pool candidates in order and falling back only on quota/rate-limit errors.
async fn connect_live_ws_with_setup(
    ws_url: &str,
    candidates: &[(String, String)],
    setup: &Value,
    label: &str,
) -> Result<(String, String, WsLiveConnection), String> {
    let setup_msg = json!({ "setup": setup }).to_string();
    let mut last_err = String::new();
    for (idx, (tier, api_key)) in candidates.iter().enumerate() {
        let has_fallback = idx + 1 < candidates.len();
        let attempt: Result<WsLiveConnection, String> = async {
            let mut conn = WsLiveConnection::connect_with_header_auth(
                ws_url,
                api_key,
                Duration::from_secs(15),
            )
            .await
            .map_err(|e| format!("{label} {e}"))?;
            conn.send_text(setup_msg.clone())
                .await
                .map_err(|e| format!("{label} setup send failed: {e}"))?;
            tokio::time::timeout(Duration::from_secs(15), async {
                while let Some(frame) = conn.recv_frame().await {
                    match frame {
                        Ok(LiveFrame::Text(t)) => {
                            if parse_live_server_message(&t)
                                .iter()
                                .any(|e| matches!(e, ParsedLiveEvent::SetupComplete))
                            {
                                return Ok(());
                            }
                        }
                        Ok(LiveFrame::Close { code, reason }) => {
                            let desc = if code == 0 && reason.is_empty() {
                                "closed by server".to_string()
                            } else {
                                format!("WS {code} {reason}")
                            };
                            return Err(format!("{label} rejected during setup: {desc}"));
                        }
                        Err(e) => return Err(format!("{label} setup error: {e}")),
                    }
                }
                Err(format!("{label} closed before setupComplete."))
            })
            .await
            .map_err(|_| format!("{label} timed out waiting for setupComplete."))??;
            Ok(conn)
        }
        .await;

        match attempt {
            Ok(conn) => {
                crate::chat::pool::clear_gemini_key_state(api_key);
                return Ok((tier.clone(), api_key.clone(), conn));
            }
            Err(e) => {
                if is_gemini_quota_error(&e) {
                    crate::chat::pool::mark_gemini_key_quota_hit(api_key, &e);
                }
                if has_fallback && is_gemini_quota_error(&e) {
                    eprintln!(
                        "[nova-live] {tier} key quota/limit hit ({e}), falling back to next pool key"
                    );
                    last_err = e;
                    continue;
                }
                return Err(e);
            }
        }
    }
    Err(if last_err.is_empty() {
        format!("{label} failed: no usable Gemini API key.")
    } else {
        last_err
    })
}

/// Captures a short voice preview straight from `gemini-live-1` using the exact same setup
/// as `Super + Space`, so previews match real live conversations accurately.
pub async fn synthesize_live_preview_wav(
    mode: &VoiceModePreset,
    voice: &str,
    text: &str,
) -> Result<(Vec<u8>, String), String> {
    let setup = build_live_setup_object(mode, None, None, Some(voice))?;
    let candidates = gemini_api_key_candidates()?;
    let (_tier, _api_key, mut conn) =
        connect_live_ws_with_setup(DEFAULT_LIVE_WS_URL, &candidates, &setup, "Live preview")
            .await?;

    let prompt = format!("พูดประโยคนี้ประโยคเดียวให้ฟังหน่อยค่ะ ไม่ต้องเติมอะไรเพิ่ม: \"{text}\"");
    let text_msg = json!({ "realtimeInput": { "text": prompt } }).to_string();
    conn.send_text(text_msg)
        .await
        .map_err(|e| format!("Live preview text send failed: {e}"))?;

    let mut pcm_out = Vec::<u8>::new();
    let mut transcript = String::new();
    let _ = tokio::time::timeout(Duration::from_secs(20), async {
        while let Some(frame) = conn.recv_frame().await {
            let txt = match frame {
                Ok(LiveFrame::Text(t)) => t,
                Ok(LiveFrame::Close { .. }) | Err(_) => break,
            };
            let mut done = false;
            for ev in parse_live_server_message(&txt) {
                match ev {
                    ParsedLiveEvent::AudioChunk(chunk) => pcm_out.extend_from_slice(&chunk),
                    ParsedLiveEvent::OutputTranscript(t) => transcript.push_str(&t),
                    ParsedLiveEvent::TurnComplete => {
                        done = true;
                        break;
                    }
                    _ => {}
                }
            }
            if done {
                break;
            }
        }
    })
    .await;

    conn.close().await;
    if pcm_out.is_empty() {
        return Err(format!(
            "Gemini Live 1 returned no preview audio for voice '{voice}'."
        ));
    }
    Ok((
        wrap_pcm16_as_wav(&pcm_out, 24000),
        transcript.trim().to_string(),
    ))
}

fn emit_live_event(core: &AppCore, payload: Value) {
    let _ = core.events_tx.send(payload);
}

type LiveFinishCallback = Box<
    dyn FnOnce(String, Option<String>, Option<String>, Option<String>, Option<LivePostAction>)
        + Send
        + 'static,
>;

/// Spawns a native Live API WebSocket session bridged directly to PipeWire mic/speakers.
pub fn spawn_live_session(
    core: AppCore,
    mode: VoiceModePreset,
    topic: Option<String>,
    target_language_code: Option<String>,
    voice: Option<String>,
    on_finish: LiveFinishCallback,
) -> Result<LiveSessionHandle, String> {
    let candidates = gemini_api_key_candidates()?;
    spawn_live_session_with_runtime(
        core,
        mode,
        topic,
        target_language_code,
        voice,
        DEFAULT_LIVE_WS_URL.to_string(),
        candidates,
        None,
        None,
        on_finish,
    )
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn spawn_live_session_with_runtime(
    core: AppCore,
    mode: VoiceModePreset,
    topic: Option<String>,
    target_language_code: Option<String>,
    voice: Option<String>,
    ws_url: String,
    api_candidates: Vec<(String, String)>,
    audio_override: Option<AudioBridge>,
    barge_override: Option<(f64, u8)>,
    on_finish: LiveFinishCallback,
) -> Result<LiveSessionHandle, String> {
    let setup = build_live_setup_object(
        &mode,
        topic.as_deref(),
        target_language_code.as_deref(),
        voice.as_deref(),
    )?;
    let session_id = format!("live-{}", uuid::Uuid::new_v4().simple());
    let handle_session_id = session_id.clone();
    let handle_mode_id = mode.id.clone();
    let handle_mode_kind = mode.kind;
    let (tx, mut rx) = mpsc::channel::<LiveControlMsg>(32);

    let join = tokio::spawn(async move {
        let mut transcript_log = Vec::<String>::new();
        let mut cur_user_buf = String::new();
        let mut cur_model_buf = String::new();
        let mut end_error: Option<String> = None;
        let started_at = std::time::Instant::now();

        let (barge_in_rms, barge_in_frames_needed) = barge_override.unwrap_or_else(|| {
            let cfg = crate::chat::pool::load_voice_runtime_config();
            (cfg.barge_in_rms, cfg.barge_in_frames)
        });
        const ECHO_TAIL_MS: u64 = 450;
        const SPEECH_SEND_RMS: f64 = 0.012;
        const SILENCE_HANGOVER_MS: u64 = 650;
        const SILENCE_PREROLL_CHUNKS: usize = 3;
        const STARTUP_MAX_CHUNKS: usize = 50;
        const BARGE_PREROLL_MAX_FRAMES: usize = 10;
        const BARGE_FRAME_BYTES: usize = 640; // exact 20 ms frame at 16 kHz mono s16le
        const POST_START_GUARD_MS: u64 = 320;
        const USER_VIS_BYTES: usize = 1056; // 33 ms at 16 kHz s16 mono
        const NOVA_VIS_BYTES: usize = 1584; // 33 ms at 24 kHz s16 mono

        let mut audio = match audio_override {
            Some(a) => a,
            None => match AudioBridge::open_pipewire().await {
                Ok(a) => a,
                Err(e) => {
                    on_finish(session_id, None, None, Some(e), None);
                    return;
                }
            },
        };
        let echo_cancel_active = audio.echo_cancel_active();

        let mut pcm_buf = vec![0u8; 640]; // 20 ms reads at 16 kHz s16 mono
        let mut pcm_accum = Vec::<u8>::with_capacity(PCM_CHUNK_BYTES * 2);
        let mut barge_accum = Vec::<u8>::with_capacity(BARGE_FRAME_BYTES * 2);
        let mut user_vis_accum = Vec::<u8>::with_capacity(2112);
        let mut user_band_queue = VecDeque::<[u16; LIVE_BAND_COUNT]>::new();
        let mut nova_band_queue = VecDeque::<[u16; LIVE_BAND_COUNT]>::new();
        let mut nova_vis_accum = Vec::<u8>::with_capacity(6336);
        let mut vis_tick = tokio::time::interval(Duration::from_millis(33));
        vis_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut band_smoother = BandSmoother::new();
        let mut last_emitted_nonzero = false;
        let mut user_active_sent = false;
        let mut startup_chunks = VecDeque::<Vec<u8>>::with_capacity(STARTUP_MAX_CHUNKS);

        let live_model = setup["model"]
            .as_str()
            .unwrap_or("gemini-live-1")
            .trim_start_matches("models/")
            .to_string();

        // Connect WebSocket while capturing early mic speech in parallel.
        let connect_fut =
            connect_live_ws_with_setup(&ws_url, &api_candidates, &setup, "Live session");
        tokio::pin!(connect_fut);
        let (key_tier, mut active_api_key, mut conn) = loop {
            tokio::select! {
                conn_res = &mut connect_fut => {
                    match conn_res {
                        Ok(res) => break res,
                        Err(msg) => {
                            audio.shutdown().await;
                            eprintln!("[nova-live] setup failed mode={}: {msg}", mode.id);
                            emit_live_event(
                                &core,
                                json!({
                                    "type": "voice_live",
                                    "event": "error",
                                    "sessionId": session_id,
                                    "modeId": mode.id,
                                    "error": msg,
                                }),
                            );
                            on_finish(session_id, None, None, Some(msg), None);
                            return;
                        }
                    }
                }
                ctrl = rx.recv() => {
                    if matches!(ctrl, Some(LiveControlMsg::Stop) | None) {
                        audio.shutdown().await;
                        on_finish(session_id, None, None, None, None);
                        return;
                    }
                }
                _ = vis_tick.tick() => {
                    if let Some(raw_bands) = user_band_queue.pop_front() {
                        let out = band_smoother.smooth(&raw_bands);
                        let peak = out.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                        if peak > 0.0 || user_active_sent || last_emitted_nonzero {
                            user_active_sent = peak > 0.0;
                            last_emitted_nonzero = peak > 0.0;
                            emit_live_event(&core, json!({
                                "type": "voice_live",
                                "event": "level",
                                "sessionId": session_id,
                                "speaker": if peak > 0.08 { "user" } else { "listening" },
                                "level": peak,
                                "bands": out,
                            }));
                        }
                    }
                }
                read_res = audio.read_mic(&mut pcm_buf) => {
                    if let Ok(n) = read_res {
                        if n == 0 {
                            audio.disable_mic();
                            continue;
                        }
                        user_vis_accum.extend_from_slice(&pcm_buf[..n]);
                        while user_vis_accum.len() >= USER_VIS_BYTES {
                            let slice: Vec<u8> = user_vis_accum.drain(..USER_VIS_BYTES).collect();
                            if user_band_queue.len() >= 4 {
                                user_band_queue.pop_front();
                            }
                            user_band_queue.push_back(compute_pcm16_bands(&slice, 16000.0));
                        }
                        pcm_accum.extend_from_slice(&pcm_buf[..n]);
                        while pcm_accum.len() >= PCM_CHUNK_BYTES {
                            let chunk: Vec<u8> = pcm_accum.drain(..PCM_CHUNK_BYTES).collect();
                            if startup_chunks.len() >= STARTUP_MAX_CHUNKS {
                                startup_chunks.pop_front();
                            }
                            startup_chunks.push_back(chunk);
                        }
                    }
                }
            }
        };

        let connect_ms = started_at.elapsed().as_millis();
        let buffered_count = startup_chunks.len();
        eprintln!(
            "[nova-live] session started mode={} tier={key_tier} connect_ms={connect_ms} buffered_chunks={buffered_count} echo_cancel={echo_cancel_active} barge_rms={barge_in_rms:.3} barge_frames={barge_in_frames_needed}",
            mode.id
        );

        emit_live_event(
            &core,
            json!({
                "type": "voice_live",
                "event": "ready",
                "sessionId": session_id,
                "modeId": mode.id,
                "modeKind": mode.kind,
                "tier": key_tier,
            }),
        );

        let now_init = std::time::Instant::now();
        let mut nova_speaking_until = now_init;
        let mut nova_turn_started_at = now_init;
        let mut was_nova_speaking = false;
        let mut pending_post_action: Option<LivePostAction> = None;
        let mut post_action_deadline: Option<std::time::Instant> = None;
        let mut post_action_turn_done = false;
        let mut barge_ignore_audio_until: Option<std::time::Instant> = None;
        let mut peak_barge_rms: f64 = 0.0;
        let mut barge_loud_frames_seen: u32 = 0;
        let mut barge_detector = BargeInDetector::new(
            barge_in_rms,
            barge_in_frames_needed,
            Duration::from_millis(POST_START_GUARD_MS),
            Duration::from_millis(400),
            BARGE_PREROLL_MAX_FRAMES,
            now_init,
        );
        let silence_gate_enabled = mode.kind != VoiceModeKind::LiveTranslate;
        let mut silence_gate = SilenceGate::new(
            silence_gate_enabled,
            SPEECH_SEND_RMS,
            Duration::from_millis(SILENCE_HANGOVER_MS),
            SILENCE_PREROLL_CHUNKS,
            now_init,
        );
        let mut sent_audio_chunks: u64 = 0;
        let mut usage_turns: u64 = 0;
        let mut usage_prompt_sum: u64 = 0;
        let mut usage_cached_sum: u64 = 0;
        let mut usage_response_sum: u64 = 0;
        let mut last_usage: Option<Value> = None;
        const MAX_AUTO_RECONNECTS: u8 = 6;
        let mut resumption_handle: Option<String> = None;
        let mut pending_go_away_reconnect = false;
        let mut reconnect_count: u8 = 0;
        let mut should_reconnect_now = false;

        // Flush speech buffered during WebSocket handshake immediately so first words aren't clipped.
        for chunk in silence_gate.seed_from_startup(&mut startup_chunks, std::time::Instant::now())
        {
            sent_audio_chunks += 1;
            if let Err(e) = conn.send_text(audio_payload_json(&chunk)).await {
                end_error = Some(format!("Live startup audio flush failed: {e}"));
                break;
            }
        }

        let flush_buffers = |u: &mut String, m: &mut String, log: &mut Vec<String>| {
            let ut = u.trim();
            if !ut.is_empty() {
                log.push(format!("**You:** {ut}"));
                u.clear();
            }
            let mt = m.trim();
            if !mt.is_empty() {
                log.push(format!("**NOVA:** {mt}"));
                m.clear();
            }
        };

        let (tool_done_tx, mut tool_done_rx) =
            mpsc::unbounded_channel::<(Vec<Value>, Option<LivePostAction>)>();
        let mut in_flight_tools: Vec<tokio::task::JoinHandle<()>> = Vec::new();

        if end_error.is_none() {
            loop {
                tokio::select! {
                    Some((function_responses, batch_post_action)) = tool_done_rx.recv() => {
                        if let Some(pa) = batch_post_action {
                            pending_post_action = Some(pa);
                            post_action_turn_done = false;
                            post_action_deadline = Some(
                                std::time::Instant::now() + Duration::from_millis(4500),
                            );
                        }
                        let resp_msg = json!({
                            "toolResponse": {
                                "functionResponses": function_responses
                            }
                        })
                        .to_string();
                        if let Err(e) = conn.send_text(resp_msg).await {
                            end_error = Some(format!("Failed sending toolResponse: {e}"));
                            break;
                        }
                    }
                    ctrl = rx.recv() => {
                        match ctrl {
                            Some(LiveControlMsg::SendText(text)) => {
                                if mode.kind != VoiceModeKind::LiveTranslate {
                                    let msg = json!({
                                        "realtimeInput": { "text": text }
                                    }).to_string();
                                    let _ = conn.send_text(msg).await;
                                    transcript_log.push(format!("**You (text):** {}", text.trim()));
                                }
                            }
                            Some(LiveControlMsg::Stop) | None => {
                                let _ = conn.send_text(audio_stream_end_json()).await;
                                conn.close().await;
                                break;
                            }
                        }
                    }
                    _ = vis_tick.tick() => {
                        if let Some(raw_bands) = nova_band_queue.pop_front() {
                            let bands = band_smoother.smooth(&raw_bands);
                            let peak = bands.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                            last_emitted_nonzero = peak > 0.0;
                            emit_live_event(&core, json!({
                                "type": "voice_live",
                                "event": "level",
                                "sessionId": session_id,
                                "speaker": "nova",
                                "level": peak,
                                "bands": bands,
                            }));
                        } else if let Some(raw_bands) = user_band_queue.pop_front() {
                            let bands = band_smoother.smooth(&raw_bands);
                            let peak = bands.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                            if peak > 0.0 || user_active_sent || last_emitted_nonzero {
                                user_active_sent = peak > 0.0;
                                last_emitted_nonzero = peak > 0.0;
                                emit_live_event(&core, json!({
                                    "type": "voice_live",
                                    "event": "level",
                                    "sessionId": session_id,
                                    "speaker": if peak > 0.08 { "user" } else { "listening" },
                                    "level": peak,
                                    "bands": bands,
                                }));
                            }
                        } else if last_emitted_nonzero {
                            let bands = band_smoother.decay_to_zero();
                            let peak = bands.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                            last_emitted_nonzero = peak > 0.0;
                            let speaker = if was_nova_speaking
                                && std::time::Instant::now() < (nova_speaking_until + Duration::from_millis(ECHO_TAIL_MS))
                            {
                                "nova"
                            } else {
                                if was_nova_speaking {
                                    was_nova_speaking = false;
                                    nova_vis_accum.clear();
                                }
                                "listening"
                            };
                            emit_live_event(&core, json!({
                                "type": "voice_live",
                                "event": "level",
                                "sessionId": session_id,
                                "speaker": speaker,
                                "level": peak,
                                "bands": bands,
                            }));
                        } else if was_nova_speaking
                            && std::time::Instant::now() >= (nova_speaking_until + Duration::from_millis(ECHO_TAIL_MS))
                        {
                            was_nova_speaking = false;
                            nova_vis_accum.clear();
                            let zeros = [0u16; LIVE_BAND_COUNT];
                            emit_live_event(&core, json!({
                                "type": "voice_live",
                                "event": "level",
                                "sessionId": session_id,
                                "speaker": "listening",
                                "level": 0.0,
                                "bands": zeros,
                            }));
                        }

                        if pending_post_action.is_some() {
                            let now = std::time::Instant::now();
                            let speech_done = post_action_turn_done
                                && nova_band_queue.is_empty()
                                && now >= (nova_speaking_until + Duration::from_millis(120));
                            let timed_out = post_action_deadline.is_some_and(|dl| now >= dl);
                            if speech_done || timed_out {
                                let _ = conn.send_text(audio_stream_end_json()).await;
                                conn.close().await;
                                break;
                            }
                        }
                    }
                    read_res = audio.read_mic(&mut pcm_buf) => {
                        match read_res {
                            Ok(0) => {
                                let _ = conn.send_text(audio_stream_end_json()).await;
                                break;
                            }
                            Ok(n) => {
                                let now = std::time::Instant::now();
                                let queued_ms = audio.playback_queued_ms();
                                if queued_ms > 0 {
                                    nova_speaking_until =
                                        nova_speaking_until.max(now + Duration::from_millis(queued_ms));
                                }
                                let is_nova_playing = now < (nova_speaking_until + Duration::from_millis(ECHO_TAIL_MS));

                                if pending_post_action.is_some() {
                                    user_vis_accum.clear();
                                    user_band_queue.clear();
                                    pcm_accum.clear();
                                    barge_accum.clear();
                                    barge_detector.clear();
                                    continue;
                                }

                                if is_nova_playing {
                                    if !echo_cancel_active {
                                        user_vis_accum.clear();
                                        user_band_queue.clear();
                                        pcm_accum.clear();
                                        barge_accum.clear();
                                        continue;
                                    }
                                    barge_accum.extend_from_slice(&pcm_buf[..n]);
                                    let mut triggered_burst: Option<Vec<u8>> = None;
                                    while barge_accum.len() >= BARGE_FRAME_BYTES {
                                        let frame: Vec<u8> =
                                            barge_accum.drain(..BARGE_FRAME_BYTES).collect();
                                        let f_rms = nova_voice::dsp::compute_pcm16_rms(&frame);
                                        if f_rms > peak_barge_rms {
                                            peak_barge_rms = f_rms;
                                        }
                                        if f_rms >= barge_in_rms {
                                            barge_loud_frames_seen =
                                                barge_loud_frames_seen.saturating_add(1);
                                        }
                                        if let Some(burst) = barge_detector.feed_frame(
                                            &frame,
                                            now,
                                            nova_turn_started_at,
                                        ) {
                                            triggered_burst = Some(burst);
                                            break;
                                        }
                                    }
                                    let Some(barge_burst) = triggered_burst else {
                                        user_vis_accum.clear();
                                        user_band_queue.clear();
                                        pcm_accum.clear();
                                        continue;
                                    };

                                    eprintln!(
                                        "[nova-live] barge-in triggered peak_rms={peak_barge_rms:.4} thr={barge_in_rms:.3} frames={barge_in_frames_needed} loud_seen={barge_loud_frames_seen}"
                                    );
                                    peak_barge_rms = 0.0;
                                    barge_loud_frames_seen = 0;

                                    // Barge-in triggered: flush speaker and send pre-roll + current frame immediately.
                                    audio.flush_speaker_restart().await;
                                    nova_speaking_until = now.checked_sub(Duration::from_secs(1)).unwrap_or(now);
                                    nova_band_queue.clear();
                                    nova_vis_accum.clear();
                                    barge_accum.clear();
                                    was_nova_speaking = false;
                                    barge_ignore_audio_until = Some(now + Duration::from_millis(1500));
                                    if !barge_burst.is_empty() {
                                        user_vis_accum.extend_from_slice(&barge_burst);
                                        sent_audio_chunks += 1;
                                        let _ = conn.send_text(audio_payload_json(&barge_burst)).await;
                                    }
                                    silence_gate.mark_speech(now);
                                    emit_live_event(&core, json!({
                                        "type": "voice_live",
                                        "event": "interrupted",
                                        "sessionId": session_id,
                                    }));
                                } else {
                                    barge_accum.clear();
                                    barge_detector.clear();
                                }

                                user_vis_accum.extend_from_slice(&pcm_buf[..n]);
                                while user_vis_accum.len() >= USER_VIS_BYTES {
                                    let slice: Vec<u8> = user_vis_accum.drain(..USER_VIS_BYTES).collect();
                                    if user_band_queue.len() >= 4 {
                                        user_band_queue.pop_front();
                                    }
                                    user_band_queue.push_back(compute_pcm16_bands(&slice, 16000.0));
                                }

                                pcm_accum.extend_from_slice(&pcm_buf[..n]);
                                while pcm_accum.len() >= PCM_CHUNK_BYTES {
                                    let chunk: Vec<u8> = pcm_accum.drain(..PCM_CHUNK_BYTES).collect();
                                    match silence_gate.process_chunk(chunk, now) {
                                        SilenceGateAction::Send { preroll, chunk } => {
                                            for pre in preroll {
                                                sent_audio_chunks += 1;
                                                if let Err(e) = conn.send_text(audio_payload_json(&pre)).await {
                                                    end_error = Some(format!("Live audio send failed: {e}"));
                                                    break;
                                                }
                                            }
                                            if end_error.is_some() {
                                                break;
                                            }
                                            sent_audio_chunks += 1;
                                            if let Err(e) = conn.send_text(audio_payload_json(&chunk)).await {
                                                end_error = Some(format!("Live audio send failed: {e}"));
                                                break;
                                            }
                                        }
                                        SilenceGateAction::CloseStream => {
                                            let _ = conn.send_text(audio_stream_end_json()).await;
                                        }
                                        SilenceGateAction::BufferSilence => {}
                                    }
                                }
                                if end_error.is_some() {
                                    break;
                                }
                            }
                            Err(e) => {
                                end_error = Some(format!("Microphone read error: {e}"));
                                break;
                            }
                        }
                    }
                    ws_msg = conn.recv_frame() => {
                        let frame_text = match ws_msg {
                            Some(Ok(LiveFrame::Text(txt))) => Some(txt),
                            Some(Ok(LiveFrame::Close { code, reason })) => {
                                eprintln!(
                                    "[nova-live] ws closed code={code} reason={reason} has_handle={}",
                                    resumption_handle.is_some()
                                );
                                if pending_post_action.is_none()
                                    && resumption_handle.is_some()
                                    && reconnect_count < MAX_AUTO_RECONNECTS
                                {
                                    should_reconnect_now = true;
                                    None
                                } else {
                                    if code != 1000 && !reason.is_empty() {
                                        end_error = Some(format!("Live closed ({code}): {reason}"));
                                    }
                                    break;
                                }
                            }
                            Some(Err(e)) => {
                                eprintln!(
                                    "[nova-live] ws error={e} has_handle={}",
                                    resumption_handle.is_some()
                                );
                                if pending_post_action.is_none()
                                    && resumption_handle.is_some()
                                    && reconnect_count < MAX_AUTO_RECONNECTS
                                {
                                    should_reconnect_now = true;
                                    None
                                } else {
                                    end_error = Some(format!("Live WebSocket error: {e}"));
                                    break;
                                }
                            }
                            None => {
                                eprintln!(
                                    "[nova-live] ws stream ended has_handle={}",
                                    resumption_handle.is_some()
                                );
                                if pending_post_action.is_none()
                                    && resumption_handle.is_some()
                                    && reconnect_count < MAX_AUTO_RECONNECTS
                                {
                                    should_reconnect_now = true;
                                    None
                                } else {
                                    break;
                                }
                            }
                        };

                        if let Some(txt) = frame_text {
                            for ev in parse_live_server_message(&txt) {
                                match ev {
                                    ParsedLiveEvent::AudioChunk(pcm) => {
                                        let now = std::time::Instant::now();
                                        if barge_ignore_audio_until.is_some_and(|t| now < t) {
                                            continue;
                                        }
                                        barge_ignore_audio_until = None;
                                        audio.write_speaker(&pcm).await;
                                        let dur_ms = (pcm.len() as u64).div_ceil(48);
                                        if !was_nova_speaking {
                                            nova_turn_started_at = now;
                                        }
                                        let queue_base = nova_speaking_until.max(now);
                                        nova_speaking_until = queue_base + Duration::from_millis(dur_ms);
                                        was_nova_speaking = true;

                                        nova_vis_accum.extend_from_slice(&pcm);
                                        while nova_vis_accum.len() >= NOVA_VIS_BYTES {
                                            let slice: Vec<u8> = nova_vis_accum.drain(..NOVA_VIS_BYTES).collect();
                                            nova_band_queue.push_back(compute_pcm16_bands(&slice, 24000.0));
                                        }
                                    }
                                    ParsedLiveEvent::InputTranscript(t) => {
                                        cur_user_buf.push_str(&t);
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "input_transcript",
                                            "sessionId": session_id,
                                            "text": t,
                                        }));
                                    }
                                    ParsedLiveEvent::OutputTranscript(t) => {
                                        cur_model_buf.push_str(&t);
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "output_transcript",
                                            "sessionId": session_id,
                                            "text": t,
                                        }));
                                    }
                                    ParsedLiveEvent::Interrupted => {
                                        barge_ignore_audio_until = None;
                                        audio.flush_speaker_restart().await;
                                        nova_speaking_until = std::time::Instant::now()
                                            .checked_sub(Duration::from_secs(1))
                                            .unwrap_or_else(std::time::Instant::now);
                                        nova_band_queue.clear();
                                        nova_vis_accum.clear();
                                        was_nova_speaking = false;
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "level",
                                            "sessionId": session_id,
                                            "speaker": "listening",
                                            "level": 0.0,
                                        }));
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "interrupted",
                                            "sessionId": session_id,
                                        }));
                                    }
                                    ParsedLiveEvent::ToolCall(calls) => {
                                        in_flight_tools.retain(|h| !h.is_finished());
                                        let tx_done = tool_done_tx.clone();
                                        let core_batch = core.clone();
                                        let sid_batch = session_id.clone();
                                        let tool_jh = tokio::spawn(async move {
                                            let mut function_responses = Vec::new();
                                            let mut batch_post_action = None;
                                            for call in calls {
                                                let core_cl = core_batch.clone();
                                                let call_cl = call.clone();
                                                let outcome = tokio::task::spawn_blocking(move || {
                                                    execute_live_tool(&core_cl, &call_cl)
                                                })
                                                .await
                                                .unwrap_or_else(|e| {
                                                    super::live_tools::LiveToolOutcome::err(
                                                        format!("Tool task panicked: {e}"),
                                                        format!("Tool execution failed: {e}"),
                                                    )
                                                });
                                                let ok = outcome
                                                    .response
                                                    .get("ok")
                                                    .and_then(Value::as_bool)
                                                    .unwrap_or(false);
                                                eprintln!(
                                                    "[nova-live] tool name={} ok={} summary={}",
                                                    call.name, ok, outcome.summary
                                                );
                                                emit_live_event(&core_batch, json!({
                                                    "type": "voice_live",
                                                    "event": "tool_call",
                                                    "sessionId": sid_batch,
                                                    "name": call.name,
                                                    "summary": outcome.summary,
                                                }));
                                                if let Some(pa) = outcome.post_action {
                                                    batch_post_action = Some(pa);
                                                }
                                                let mut fr = if let Some(img) = outcome.inline_image {
                                                    let mut resp_obj = outcome.response;
                                                    if let Some(map) = resp_obj.as_object_mut() {
                                                        map.insert(
                                                            "image".to_string(),
                                                            json!({ "$ref": "screen.jpg" }),
                                                        );
                                                    }
                                                    json!({
                                                        "id": call.id,
                                                        "name": call.name,
                                                        "response": resp_obj,
                                                        "parts": [{
                                                            "inlineData": {
                                                                "mimeType": img.mime_type,
                                                                "data": img.base64_data,
                                                                "displayName": "screen.jpg",
                                                            }
                                                        }],
                                                    })
                                                } else {
                                                    json!({
                                                        "id": call.id,
                                                        "name": call.name,
                                                        "response": outcome.response,
                                                    })
                                                };
                                                if fr.get("id").and_then(Value::as_str).unwrap_or("").is_empty() {
                                                    if let Some(map) = fr.as_object_mut() {
                                                        map.remove("id");
                                                    }
                                                }
                                                function_responses.push(fr);
                                            }
                                            let _ = tx_done.send((function_responses, batch_post_action));
                                        });
                                        in_flight_tools.push(tool_jh);
                                    }
                                    ParsedLiveEvent::TurnComplete => {
                                        barge_ignore_audio_until = None;
                                        if peak_barge_rms > 0.0 {
                                            eprintln!(
                                                "[nova-live] turn_complete peak_mic_rms_while_speaking={peak_barge_rms:.4} thr={barge_in_rms:.3} loud_frames={barge_loud_frames_seen}"
                                            );
                                            peak_barge_rms = 0.0;
                                            barge_loud_frames_seen = 0;
                                        }
                                        flush_buffers(&mut cur_user_buf, &mut cur_model_buf, &mut transcript_log);
                                        if pending_post_action.is_some() {
                                            post_action_turn_done = true;
                                        } else if pending_go_away_reconnect
                                            && resumption_handle.is_some()
                                            && reconnect_count < MAX_AUTO_RECONNECTS
                                        {
                                            should_reconnect_now = true;
                                        }
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "turn_complete",
                                            "sessionId": session_id,
                                        }));
                                        if std::time::Instant::now() >= nova_speaking_until {
                                            was_nova_speaking = false;
                                            emit_live_event(&core, json!({
                                                "type": "voice_live",
                                                "event": "level",
                                                "sessionId": session_id,
                                                "speaker": "listening",
                                                "level": 0.0,
                                            }));
                                        }
                                    }
                                    ParsedLiveEvent::Usage(u) => {
                                        let p = u.get("promptTokenCount").and_then(Value::as_u64).unwrap_or(0);
                                        let c = u.get("cachedContentTokenCount").and_then(Value::as_u64).unwrap_or(0);
                                        let r = u.get("responseTokenCount").and_then(Value::as_u64).unwrap_or(0);
                                        let tot = u.get("totalTokenCount").and_then(Value::as_u64).unwrap_or(p + r);
                                        usage_turns += 1;
                                        usage_prompt_sum += p;
                                        usage_cached_sum += c;
                                        usage_response_sum += r;
                                        last_usage = Some(u.clone());
                                        crate::chat::pool::record_gemini_usage(
                                            &active_api_key,
                                            "live",
                                            &live_model,
                                            p,
                                            c,
                                            r,
                                        );
                                        eprintln!(
                                            "[nova-live] usage turn={usage_turns} prompt={p} cached={c} response={r} total={tot}"
                                        );
                                    }
                                    ParsedLiveEvent::GoAway(left) => {
                                        eprintln!(
                                            "[nova-live] goAway timeLeft={left:?} has_handle={}",
                                            resumption_handle.is_some()
                                        );
                                        pending_go_away_reconnect = true;
                                        emit_live_event(&core, json!({
                                            "type": "voice_live",
                                            "event": "go_away",
                                            "sessionId": session_id,
                                            "timeLeft": left,
                                        }));
                                    }
                                    ParsedLiveEvent::SessionResumption { handle, resumable } => {
                                        if resumable {
                                            if let Some(h) = handle {
                                                resumption_handle = Some(h);
                                            }
                                        }
                                    }
                                    ParsedLiveEvent::SetupComplete => {}
                                }
                            }
                        }
                    }
                }

                if should_reconnect_now {
                    should_reconnect_now = false;
                    if let Some(handle) = resumption_handle.clone() {
                        reconnect_count = reconnect_count.saturating_add(1);
                        let mut resume_setup = setup.clone();
                        resume_setup["sessionResumption"] = json!({ "handle": handle });
                        conn.close().await;
                        let resume_res = {
                            let resume_fut = connect_live_ws_with_setup(
                                &ws_url,
                                &api_candidates,
                                &resume_setup,
                                "Live resume",
                            );
                            tokio::pin!(resume_fut);
                            let mut stopped_during_resume = false;
                            let out = loop {
                                tokio::select! {
                                    res = &mut resume_fut => break Some(res),
                                    ctrl = rx.recv() => {
                                        match ctrl {
                                            Some(LiveControlMsg::Stop) | None => {
                                                stopped_during_resume = true;
                                                break None;
                                            }
                                            _ => {}
                                        }
                                    }
                                }
                            };
                            if stopped_during_resume {
                                break;
                            }
                            out.expect("resume result")
                        };
                        match resume_res {
                            Ok((new_tier, new_api_key, new_conn)) => {
                                active_api_key = new_api_key;
                                conn = new_conn;
                                pending_go_away_reconnect = false;
                                eprintln!(
                                    "[nova-live] session resumed attempt={reconnect_count} tier={new_tier}"
                                );
                                emit_live_event(
                                    &core,
                                    json!({
                                        "type": "voice_live",
                                        "event": "reconnected",
                                        "sessionId": session_id,
                                        "attempt": reconnect_count,
                                    }),
                                );
                                continue;
                            }
                            Err(e) => {
                                eprintln!("[nova-live] session resume failed: {e}");
                                end_error = Some(format!("Live session reconnect failed: {e}"));
                                break;
                            }
                        }
                    } else {
                        break;
                    }
                }
            }
        }

        for tool_jh in in_flight_tools.drain(..) {
            tool_jh.abort();
        }
        audio.shutdown().await;

        flush_buffers(&mut cur_user_buf, &mut cur_model_buf, &mut transcript_log);
        let full_transcript = (!transcript_log.is_empty()).then(|| transcript_log.join("\n\n"));
        let note_path = match full_transcript.clone() {
            Some(t) => {
                let mode_id_note = mode.id.clone();
                let title = match topic.as_deref().filter(|s| !s.trim().is_empty()) {
                    Some(tp) => format!("{} — {tp}", mode.name),
                    None => mode.name.clone(),
                };
                let dur = started_at.elapsed().as_secs_f64();
                tokio::task::spawn_blocking(move || {
                    write_markdown_note(&mode_id_note, &title, Some(dur), None, &t, None)
                        .ok()
                        .map(|p| p.to_string_lossy().to_string())
                })
                .await
                .unwrap_or(None)
            }
            None => None,
        };

        let silence_skipped = silence_gate.gated_silence_chunks();
        let elapsed_secs = started_at.elapsed().as_secs_f64();
        eprintln!(
            "[nova-live] session summary mode={} tier={key_tier} dur={elapsed_secs:.1}s turns={usage_turns} prompt_sum={usage_prompt_sum} cached_sum={usage_cached_sum} response_sum={usage_response_sum} audio_sent={sent_audio_chunks} silence_skipped={silence_skipped}",
            mode.id
        );
        emit_live_event(
            &core,
            json!({
                "type": "voice_live",
                "event": "closed",
                "sessionId": session_id,
                "modeId": mode.id,
                "tier": key_tier,
                "notePath": note_path,
                "error": end_error,
                "usage": {
                    "turns": usage_turns,
                    "promptTokensSum": usage_prompt_sum,
                    "cachedTokensSum": usage_cached_sum,
                    "responseTokensSum": usage_response_sum,
                    "audioChunksSent": sent_audio_chunks,
                    "silenceChunksSkipped": silence_skipped,
                    "last": last_usage,
                },
            }),
        );

        on_finish(
            session_id,
            full_transcript,
            note_path,
            end_error,
            pending_post_action,
        );
    });

    Ok(LiveSessionHandle {
        session_id: handle_session_id,
        mode_id: handle_mode_id,
        mode_kind: handle_mode_kind,
        tx,
        abort_handle: join.abort_handle(),
    })
}

#[cfg(test)]
mod live_session_tests {
    use super::*;
    use crate::chat::voice::modes::find_voice_mode;
    use futures_util::{SinkExt, StreamExt};
    use tokio::io::AsyncWriteExt;
    use tokio::net::TcpListener;
    use tokio::sync::oneshot;
    use tokio_tungstenite::tungstenite::handshake::server::{Request, Response};
    use tokio_tungstenite::tungstenite::Message;

    fn loud_pcm(samples: usize) -> Vec<u8> {
        let mut out = Vec::with_capacity(samples * 2);
        for _ in 0..samples {
            out.extend_from_slice(&4000i16.to_le_bytes());
        }
        out
    }

    fn make_duplex_audio(echo_cancel: bool) -> (AudioBridge, tokio::io::DuplexStream) {
        let (mic_tx, mic_rx) = tokio::io::duplex(64 * 1024);
        let (spk_tx, _spk_rx) = tokio::io::duplex(64 * 1024);
        let bridge = AudioBridge::from_streams(Box::new(mic_rx), Box::new(spk_tx), echo_cancel);
        (bridge, mic_tx)
    }

    #[tokio::test]
    async fn live_session_flushes_startup_speech_and_records_transcript() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let ws_url = format!("ws://{addr}/live");
        let (done_tx, done_rx) = oneshot::channel();

        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut got_header = None;
            #[allow(clippy::result_large_err)]
            let ws =
                tokio_tungstenite::accept_hdr_async(stream, |req: &Request, resp: Response| {
                    got_header = req
                        .headers()
                        .get("x-goog-api-key")
                        .and_then(|v| v.to_str().ok())
                        .map(str::to_string);
                    Ok(resp)
                })
                .await
                .unwrap();
            let (mut write, mut read) = ws.split();
            let setup = read.next().await.unwrap().unwrap().into_text().unwrap();
            assert!(setup.contains("\"setup\""));
            tokio::time::sleep(Duration::from_millis(80)).await;
            write
                .send(Message::Text(json!({ "setupComplete": {} }).to_string()))
                .await
                .unwrap();

            let mut saw_startup_audio = false;
            for _ in 0..5 {
                if let Ok(Some(Ok(Message::Text(t)))) =
                    tokio::time::timeout(Duration::from_millis(500), read.next()).await
                {
                    if t.contains("\"audio\"") {
                        saw_startup_audio = true;
                        break;
                    }
                }
            }
            let reply = json!({
                "serverContent": {
                    "outputTranscription": { "text": "Hello from mock!" },
                    "turnComplete": true
                }
            });
            write.send(Message::Text(reply.to_string())).await.unwrap();
            let _ = tokio::time::timeout(Duration::from_secs(2), read.next()).await;
            (got_header, saw_startup_audio)
        });

        let (audio, mut mic_tx) = make_duplex_audio(true);
        mic_tx.write_all(&loud_pcm(1600)).await.unwrap();

        let core = AppCore::new();
        let mode = find_voice_mode("live").unwrap();
        let handle = spawn_live_session_with_runtime(
            core,
            mode,
            Some("test".into()),
            None,
            None,
            ws_url,
            vec![("free:mock".into(), "mock-key-123".into())],
            Some(audio),
            Some((0.028, 3)),
            Box::new(move |_sid, transcript, _note, err, _pa| {
                let _ = done_tx.send((transcript, err));
            }),
        )
        .unwrap();

        tokio::time::sleep(Duration::from_millis(250)).await;
        handle.tx.send(LiveControlMsg::Stop).await.unwrap();

        let (transcript, err) = tokio::time::timeout(Duration::from_secs(3), done_rx)
            .await
            .unwrap()
            .unwrap();
        let (got_header, saw_startup_audio) = server.await.unwrap();
        assert_eq!(got_header.as_deref(), Some("mock-key-123"));
        assert!(saw_startup_audio);
        assert!(err.is_none());
        assert!(transcript.unwrap_or_default().contains("Hello from mock!"));
    }

    #[tokio::test]
    async fn live_session_triggers_barge_in_with_configured_thresholds() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let ws_url = format!("ws://{addr}/live");
        let (done_tx, done_rx) = oneshot::channel();

        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let ws = tokio_tungstenite::accept_async(stream).await.unwrap();
            let (mut write, mut read) = ws.split();
            let _ = read.next().await;
            write
                .send(Message::Text(json!({ "setupComplete": {} }).to_string()))
                .await
                .unwrap();

            // Send 2 seconds of 24 kHz audio (96,000 bytes) so NOVA stays in speaking state
            let fake_tts = base64::engine::general_purpose::STANDARD.encode(vec![0u8; 96_000]);
            let tts_msg = json!({
                "serverContent": {
                    "modelTurn": {
                        "parts": [{ "inlineData": { "data": fake_tts } }]
                    }
                }
            });
            write
                .send(Message::Text(tts_msg.to_string()))
                .await
                .unwrap();

            let mut saw_barge_audio = false;
            let deadline = tokio::time::Instant::now() + Duration::from_secs(2);
            while tokio::time::Instant::now() < deadline {
                if let Ok(Some(Ok(Message::Text(t)))) =
                    tokio::time::timeout(Duration::from_millis(400), read.next()).await
                {
                    if t.contains("\"audio\"") {
                        saw_barge_audio = true;
                        break;
                    }
                }
            }
            // Keep connection alive until client stops so barge-in test finishes cleanly.
            let _ = tokio::time::timeout(Duration::from_secs(1), read.next()).await;
            saw_barge_audio
        });

        let core = AppCore::new();
        let mut ev_rx = core.events_tx.subscribe();
        let (audio, mut mic_tx) = make_duplex_audio(true);
        let mode = find_voice_mode("live").unwrap();
        let handle = spawn_live_session_with_runtime(
            core,
            mode,
            None,
            None,
            None,
            ws_url,
            vec![("free:mock".into(), "mock-key".into())],
            Some(audio),
            Some((0.028, 3)),
            Box::new(move |_sid, _tr, _note, err, _pa| {
                let _ = done_tx.send(err);
            }),
        )
        .unwrap();

        // Wait past post-start guard (320 ms), then feed 4 loud 20 ms frames
        tokio::time::sleep(Duration::from_millis(380)).await;
        for _ in 0..4 {
            mic_tx.write_all(&loud_pcm(320)).await.unwrap();
            tokio::time::sleep(Duration::from_millis(25)).await;
        }

        let mut saw_interrupted = false;
        let deadline = tokio::time::Instant::now() + Duration::from_secs(2);
        while tokio::time::Instant::now() < deadline {
            if let Ok(Ok(ev)) = tokio::time::timeout(Duration::from_millis(300), ev_rx.recv()).await
            {
                if ev.get("event").and_then(Value::as_str) == Some("interrupted") {
                    saw_interrupted = true;
                    break;
                }
            }
        }
        handle.tx.send(LiveControlMsg::Stop).await.unwrap();
        let _ = tokio::time::timeout(Duration::from_secs(2), done_rx).await;
        let saw_barge_audio = server.await.unwrap();
        assert!(saw_interrupted, "expected voice_live interrupted event");
        assert!(saw_barge_audio, "expected barge-in audio burst sent to WS");
    }

    #[tokio::test]
    async fn live_session_resumes_seamlessly_on_go_away() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let ws_url = format!("ws://{addr}/live");
        let (done_tx, done_rx) = oneshot::channel();

        let server = tokio::spawn(async move {
            // Connection #1
            let (s1, _) = listener.accept().await.unwrap();
            let ws1 = tokio_tungstenite::accept_async(s1).await.unwrap();
            let (mut w1, mut r1) = ws1.split();
            let _ = r1.next().await;
            w1.send(Message::Text(json!({ "setupComplete": {} }).to_string()))
                .await
                .unwrap();
            w1.send(Message::Text(
                json!({
                    "sessionResumptionUpdate": {
                        "resumable": true,
                        "newHandle": "resume-tok-42"
                    }
                })
                .to_string(),
            ))
            .await
            .unwrap();
            w1.send(Message::Text(
                json!({ "goAway": { "timeLeft": "5s" } }).to_string(),
            ))
            .await
            .unwrap();
            w1.send(Message::Text(
                json!({ "serverContent": { "turnComplete": true } }).to_string(),
            ))
            .await
            .unwrap();

            // Connection #2 must present the resumption handle
            let (s2, _) = tokio::time::timeout(Duration::from_secs(3), listener.accept())
                .await
                .unwrap()
                .unwrap();
            let ws2 = tokio_tungstenite::accept_async(s2).await.unwrap();
            let (mut w2, mut r2) = ws2.split();
            let setup2 = r2.next().await.unwrap().unwrap().into_text().unwrap();
            w2.send(Message::Text(json!({ "setupComplete": {} }).to_string()))
                .await
                .unwrap();
            setup2
        });

        let core = AppCore::new();
        let mut ev_rx = core.events_tx.subscribe();
        let (audio, _mic_tx) = make_duplex_audio(true);
        let mode = find_voice_mode("live").unwrap();
        let handle = spawn_live_session_with_runtime(
            core,
            mode,
            None,
            None,
            None,
            ws_url,
            vec![("free:mock".into(), "mock-key".into())],
            Some(audio),
            Some((0.028, 3)),
            Box::new(move |_sid, _tr, _note, err, _pa| {
                let _ = done_tx.send(err);
            }),
        )
        .unwrap();

        let mut saw_reconnected = false;
        let deadline = tokio::time::Instant::now() + Duration::from_secs(3);
        while tokio::time::Instant::now() < deadline {
            if let Ok(Ok(ev)) = tokio::time::timeout(Duration::from_millis(300), ev_rx.recv()).await
            {
                if ev.get("event").and_then(Value::as_str) == Some("reconnected") {
                    saw_reconnected = true;
                    break;
                }
            }
        }
        handle.tx.send(LiveControlMsg::Stop).await.unwrap();
        let _ = tokio::time::timeout(Duration::from_secs(2), done_rx).await;
        let setup2 = server.await.unwrap();
        assert!(setup2.contains("resume-tok-42"));
        assert!(saw_reconnected);
    }

    #[tokio::test]
    async fn live_session_stop_terminates_cleanly_without_hanging() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let ws_url = format!("ws://{addr}/live");
        let (done_tx, done_rx) = oneshot::channel();

        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let ws = tokio_tungstenite::accept_async(stream).await.unwrap();
            let (mut write, mut read) = ws.split();
            let _ = read.next().await;
            write
                .send(Message::Text(json!({ "setupComplete": {} }).to_string()))
                .await
                .unwrap();
            let _ = tokio::time::timeout(Duration::from_secs(2), read.next()).await;
        });

        let core = AppCore::new();
        let (audio, _mic_tx) = make_duplex_audio(true);
        let mode = find_voice_mode("live").unwrap();
        let handle = spawn_live_session_with_runtime(
            core,
            mode,
            None,
            None,
            None,
            ws_url,
            vec![("free:mock".into(), "mock-key".into())],
            Some(audio),
            Some((0.028, 3)),
            Box::new(move |_sid, _tr, _note, err, _pa| {
                let _ = done_tx.send(err);
            }),
        )
        .unwrap();

        tokio::time::sleep(Duration::from_millis(80)).await;
        handle.tx.send(LiveControlMsg::Stop).await.unwrap();

        let err = tokio::time::timeout(Duration::from_secs(1), done_rx)
            .await
            .expect("session should stop within 1s")
            .unwrap();
        assert!(err.is_none());
        let _ = server.await;
    }
}
