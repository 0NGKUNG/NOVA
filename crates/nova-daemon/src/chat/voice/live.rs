use super::audio_io::{
    resolve_echo_cancel_sink, resolve_live_mic_target, spawn_live_pcm_player_with_sink,
    spawn_live_pcm_recorder_with_target, write_markdown_note,
};
use super::gemini_audio::{
    build_live_setup_object, gemini_api_key_candidates, is_gemini_quota_error,
};
use super::live_tools::{execute_live_tool, LiveFunctionCall, LivePostAction};
use super::modes::{VoiceModeKind, VoiceModePreset};
use crate::state::AppCore;
use base64::Engine;
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;

const LIVE_WS_BASE: &str = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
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

pub const LIVE_BAND_COUNT: usize = 18;

/// Computes normalized RMS amplitude (`0.0..=1.0`) for s16le mono PCM.
pub fn compute_pcm16_rms(pcm: &[u8]) -> f64 {
    let mut sum_sq = 0.0f64;
    let mut count = 0usize;
    for chunk in pcm.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
        count += 1;
    }
    if count == 0 {
        0.0
    } else {
        (sum_sq / count as f64).sqrt()
    }
}

/// Splits PCM chunks captured during the Live WebSocket handshake into speech chunks to flush
/// immediately on connect (including `preroll_chunks` before onset) or a primed silence pre-roll.
pub fn extract_startup_speech_chunks(
    chunks: &VecDeque<Vec<u8>>,
    speech_rms: f64,
    preroll_chunks: usize,
) -> (Vec<Vec<u8>>, VecDeque<Vec<u8>>) {
    if let Some(first_speech) = chunks
        .iter()
        .position(|c| compute_pcm16_rms(c) >= speech_rms)
    {
        let start = first_speech.saturating_sub(preroll_chunks);
        let to_send = chunks.iter().skip(start).cloned().collect();
        (to_send, VecDeque::new())
    } else {
        let keep_from = chunks.len().saturating_sub(preroll_chunks);
        let preroll = chunks.iter().skip(keep_from).cloned().collect();
        (Vec::new(), preroll)
    }
}

/// Computes 18 real frequency-band magnitudes (`0..=1000`) from s16le mono PCM using a
/// Hann-windowed Goertzel filter bank across human speech frequencies (110 Hz - 5.5 kHz).
/// Returns all zeros on silence or quiet room hiss so bars stay completely still when idle.
pub fn compute_pcm16_bands(pcm: &[u8], sample_rate_hz: f64) -> [u16; LIVE_BAND_COUNT] {
    let mut out = [0u16; LIVE_BAND_COUNT];
    let total_samples = pcm.len() / 2;
    if total_samples < 64 || sample_rate_hz <= 0.0 {
        return out;
    }

    // Use up to the latest 512 samples for snappy frequency resolution & tiny CPU cost.
    let win_len = total_samples.min(512);
    let start_byte = (total_samples - win_len) * 2;
    let slice = &pcm[start_byte..start_byte + win_len * 2];

    let mut samples = Vec::with_capacity(win_len);
    let mut sum_sq = 0.0f64;
    for chunk in slice.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
        samples.push(s);
    }

    let rms = (sum_sq / win_len as f64).sqrt();
    // Echo-cancelled 16 kHz mic input is much quieter than 24 kHz NOVA TTS; give mic calibrated gain.
    let is_mic = sample_rate_hz <= 17000.0;
    let noise_floor_rms = if is_mic { 0.010 } else { 0.022 };
    let input_gain = if is_mic { 4.2 } else { 1.0 };
    let curve_scale = if is_mic { 1.65 } else { 1.30 };
    if rms <= noise_floor_rms {
        return out;
    }

    // Apply Hann window to eliminate spectral leakage between speech harmonics.
    let denom = (win_len - 1).max(1) as f64;
    for (i, s) in samples.iter_mut().enumerate() {
        let w = 0.5 * (1.0 - (2.0 * std::f64::consts::PI * i as f64 / denom).cos());
        *s *= w;
    }

    // Log-spaced speech center frequencies (symmetric center-out: lowest warm tones in center).
    const HALF: usize = LIVE_BAND_COUNT / 2;
    let f_min = 120.0f64;
    let f_max = 4200.0f64.min(sample_rate_hz * 0.45);
    let ratio = f_max / f_min;
    let mut half_vals = [0u16; HALF];

    for (b, slot) in half_vals.iter_mut().enumerate() {
        let frac = b as f64 / (HALF - 1).max(1) as f64;
        let freq = f_min * ratio.powf(frac);
        let omega = 2.0 * std::f64::consts::PI * freq / sample_rate_hz;
        let coeff = 2.0 * omega.cos();
        let mut s_prev = 0.0f64;
        let mut s_prev2 = 0.0f64;
        for &x in &samples {
            let s = x + coeff * s_prev - s_prev2;
            s_prev2 = s_prev;
            s_prev = s;
        }
        let power = (s_prev2 * s_prev2 + s_prev * s_prev - coeff * s_prev * s_prev2).max(0.0);
        let mag = power.sqrt() / (win_len as f64 * 0.20);
        // Gentle tilt + soft-knee compression so both user mic and NOVA wave smoothly without clipping.
        let tilt = 1.0 + frac * 0.45;
        let x = (mag * input_gain * tilt).powf(0.68) * curve_scale;
        let soft = x / (1.0 + 0.50 * x);
        let gated = if soft < 0.04 {
            0.0
        } else {
            ((soft - 0.04) / 0.96).clamp(0.0, 1.0)
        };
        *slot = (gated * 1000.0).round() as u16;
    }

    // Place bass/vowel energy at the center and treble/consonants toward both outer edges.
    for i in 0..HALF {
        out[HALF - 1 - i] = half_vals[i];
        out[HALF + i] = half_vals[i];
    }
    out
}

/// Wraps raw s16le mono PCM bytes in a standard 44-byte RIFF/WAVE header.
pub fn wrap_pcm16_as_wav(pcm: &[u8], sample_rate_hz: u32) -> Vec<u8> {
    let data_len = pcm.len() as u32;
    let byte_rate = sample_rate_hz * 2; // mono, 16-bit
    let riff_len = 36u32.saturating_add(data_len);
    let mut wav = Vec::with_capacity(44 + pcm.len());
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&riff_len.to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes()); // PCM fmt chunk size
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM format
    wav.extend_from_slice(&1u16.to_le_bytes()); // mono
    wav.extend_from_slice(&sample_rate_hz.to_le_bytes());
    wav.extend_from_slice(&byte_rate.to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes()); // block align
    wav.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_len.to_le_bytes());
    wav.extend_from_slice(pcm);
    wav
}

/// Connects to `BidiGenerateContent` and completes setup, trying `gemini_free` first and
/// falling back to Paid `gemini` only on quota / rate-limit errors.
async fn connect_live_ws_with_setup(
    setup: &Value,
    label: &str,
) -> Result<
    (
        String,
        String,
        futures_util::stream::SplitSink<
            tokio_tungstenite::WebSocketStream<
                tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
            >,
            Message,
        >,
        futures_util::stream::SplitStream<
            tokio_tungstenite::WebSocketStream<
                tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
            >,
        >,
    ),
    String,
> {
    let candidates = gemini_api_key_candidates()?;
    let setup_msg = json!({ "setup": setup }).to_string();
    let mut last_err = String::new();
    for (idx, (tier, api_key)) in candidates.iter().enumerate() {
        let has_fallback = idx + 1 < candidates.len();
        let ws_url = format!("{LIVE_WS_BASE}?key={api_key}");
        let attempt: Result<_, String> = async {
            let (ws_stream, _) = tokio::time::timeout(
                Duration::from_secs(15),
                tokio_tungstenite::connect_async(&ws_url),
            )
            .await
            .map_err(|_| format!("{label} connect timed out."))?
            .map_err(|e| format!("{label} connect failed: {e}"))?;
            let (mut ws_write, mut ws_read) = ws_stream.split();
            ws_write
                .send(Message::Text(setup_msg.clone()))
                .await
                .map_err(|e| format!("{label} setup send failed: {e}"))?;
            let setup_res = tokio::time::timeout(Duration::from_secs(15), async {
                while let Some(frame) = ws_read.next().await {
                    match frame {
                        Ok(Message::Text(t)) => {
                            if parse_live_server_message(&t)
                                .iter()
                                .any(|e| matches!(e, ParsedLiveEvent::SetupComplete))
                            {
                                return Ok(());
                            }
                        }
                        Ok(Message::Binary(b)) => {
                            if let Ok(t) = String::from_utf8(b) {
                                if parse_live_server_message(&t)
                                    .iter()
                                    .any(|e| matches!(e, ParsedLiveEvent::SetupComplete))
                                {
                                    return Ok(());
                                }
                            }
                        }
                        Ok(Message::Close(cf)) => {
                            let reason = cf
                                .map(|c| format!("WS {} {}", c.code, c.reason))
                                .unwrap_or_else(|| "closed by server".to_string());
                            return Err(format!("{label} rejected during setup: {reason}"));
                        }
                        Err(e) => return Err(format!("{label} setup error: {e}")),
                        _ => {}
                    }
                }
                Err(format!("{label} closed before setupComplete."))
            })
            .await
            .map_err(|_| format!("{label} timed out waiting for setupComplete."))?;
            setup_res?;
            Ok((ws_write, ws_read))
        }
        .await;

        match attempt {
            Ok((ws_write, ws_read)) => {
                crate::chat::pool::clear_gemini_key_state(api_key);
                return Ok((tier.clone(), api_key.clone(), ws_write, ws_read));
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
    let (_tier, _api_key, mut ws_write, mut ws_read) =
        connect_live_ws_with_setup(&setup, "Live preview").await?;

    // Ask Gemini Live to read the exact preview sentence verbatim.
    let prompt = format!("พูดประโยคนี้ประโยคเดียวให้ฟังหน่อยค่ะ ไม่ต้องเติมอะไรเพิ่ม: \"{text}\"");
    let text_msg = json!({ "realtimeInput": { "text": prompt } }).to_string();
    ws_write
        .send(Message::Text(text_msg))
        .await
        .map_err(|e| format!("Live preview text send failed: {e}"))?;

    let mut pcm_out = Vec::<u8>::new();
    let mut transcript = String::new();
    let _ = tokio::time::timeout(Duration::from_secs(20), async {
        while let Some(frame) = ws_read.next().await {
            let txt_opt = match frame {
                Ok(Message::Text(t)) => Some(t),
                Ok(Message::Binary(b)) => String::from_utf8(b).ok(),
                Ok(Message::Close(_)) | Err(_) => break,
                _ => None,
            };
            if let Some(txt) = txt_opt {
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
        }
    })
    .await;

    let _ = ws_write.close().await;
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

/// Computes normalized RMS loudness (`0.0..=1.0`) from little-endian s16 mono PCM bytes,
/// applying a small noise-floor gate so quiet room hiss doesn't jitter the notch visualizer.
#[allow(dead_code)] // Utility for scalar notch visualizer level calculation
pub fn compute_pcm16_level(pcm: &[u8]) -> f32 {
    let samples = pcm.len() / 2;
    if samples == 0 {
        return 0.0;
    }
    let mut sum_sq = 0.0f64;
    for chunk in pcm.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
    }
    let rms = (sum_sq / samples as f64).sqrt();
    // Gate out quiet background floor (~ -36 dBFS) before perceptual boost.
    const NOISE_FLOOR_RMS: f64 = 0.015;
    if rms <= NOISE_FLOOR_RMS {
        return 0.0;
    }
    let gated = ((rms - NOISE_FLOOR_RMS) / (1.0 - NOISE_FLOOR_RMS)).clamp(0.0, 1.0);
    let boosted = (gated.sqrt() * 2.1).clamp(0.0, 1.0);
    (boosted * 1000.0).round() as f32 / 1000.0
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
    let _ = gemini_api_key_candidates()?;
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

        let voice_cfg = crate::chat::pool::load_voice_runtime_config();
        let barge_in_rms = voice_cfg.barge_in_rms;
        let barge_in_frames_needed = voice_cfg.barge_in_frames;
        const ECHO_TAIL_MS: u64 = 350;
        const SPEECH_SEND_RMS: f64 = 0.012;
        const SILENCE_HANGOVER_MS: u64 = 650;
        const SILENCE_PREROLL_CHUNKS: usize = 3; // 300 ms pre-roll so word starts aren't clipped
        const STARTUP_MAX_CHUNKS: usize = 50; // max 5 s buffered during WS handshake
        const BARGE_PREROLL_MAX_FRAMES: usize = 10; // ~200 ms pre-roll so first syllable isn't clipped
        const POST_START_GUARD_MS: u64 = 200;
        const USER_VIS_BYTES: usize = 1056; // 33 ms at 16 kHz s16 mono
        const NOVA_VIS_BYTES: usize = 1584; // 33 ms at 24 kHz s16 mono

        // Resolve PipeWire targets once on the blocking pool so neither startup nor
        // mid-sentence barge-in shells out to `pactl` on a Tokio worker thread.
        let (live_mic_target, echo_cancel_sink) =
            tokio::task::spawn_blocking(|| (resolve_live_mic_target(), resolve_echo_cancel_sink()))
                .await
                .unwrap_or((None, None));
        let echo_cancel_active = live_mic_target.as_deref() == Some("nova_voice_clean");

        // Start PipeWire mic/speaker in parallel with the Gemini WebSocket handshake so audio
        // hardware wakes up immediately and early speech isn't lost during the ~1.5-2.5s connect.
        let mut recorder = match spawn_live_pcm_recorder_with_target(live_mic_target.as_deref()) {
            Ok(c) => c,
            Err(e) => {
                on_finish(session_id, None, None, Some(e), None);
                return;
            }
        };
        let mut rec_stdout = recorder.stdout.take();

        let mut player = match spawn_live_pcm_player_with_sink(echo_cancel_sink.as_deref()) {
            Ok(c) => Some(c),
            Err(e) => {
                let _ = recorder.kill().await;
                on_finish(session_id, None, None, Some(e), None);
                return;
            }
        };
        let mut play_stdin = player.as_mut().and_then(|c| c.stdin.take());

        let mut pcm_buf = vec![0u8; 640]; // 20 ms reads at 16 kHz s16 mono
        let mut pcm_accum = Vec::<u8>::with_capacity(PCM_CHUNK_BYTES * 2);
        let mut user_vis_accum = Vec::<u8>::with_capacity(2112);
        let mut user_band_queue = VecDeque::<[u16; LIVE_BAND_COUNT]>::new();
        // ~33 ms (30 Hz) band queues paced evenly so BOTH your mic and NOVA's voice stay smooth at low GPU cost.
        let mut nova_band_queue = VecDeque::<[u16; LIVE_BAND_COUNT]>::new();
        let mut nova_vis_accum = Vec::<u8>::with_capacity(6336);
        let mut vis_tick = tokio::time::interval(Duration::from_millis(33));
        vis_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut smoothed_bands = [0.0f32; LIVE_BAND_COUNT];
        let mut last_emitted_nonzero = false;
        let mut user_active_sent = false;
        let mut startup_chunks = VecDeque::<Vec<u8>>::with_capacity(STARTUP_MAX_CHUNKS);

        let live_model = setup["model"]
            .as_str()
            .unwrap_or("gemini-live-1")
            .trim_start_matches("models/")
            .to_string();
        let connect_fut = connect_live_ws_with_setup(&setup, "Live session");
        tokio::pin!(connect_fut);
        let (key_tier, mut active_api_key, mut ws_write, mut ws_read) = loop {
            tokio::select! {
                conn_res = &mut connect_fut => {
                    match conn_res {
                        Ok(res) => break res,
                        Err(msg) => {
                            drop(rec_stdout);
                            let _ = recorder.kill().await;
                            drop(play_stdin);
                            if let Some(mut p) = player.take() {
                                let _ = p.kill().await;
                            }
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
                        drop(rec_stdout);
                        let _ = recorder.kill().await;
                        drop(play_stdin);
                        if let Some(mut p) = player.take() {
                            let _ = p.kill().await;
                        }
                        on_finish(session_id, None, None, None, None);
                        return;
                    }
                }
                _ = vis_tick.tick() => {
                    if let Some(raw_bands) = user_band_queue.pop_front() {
                        let mut out = [0u16; LIVE_BAND_COUNT];
                        for i in 0..LIVE_BAND_COUNT {
                            let t = raw_bands[i] as f32;
                            let prev = smoothed_bands[i];
                            let next = if t >= prev {
                                prev * 0.35 + t * 0.65
                            } else {
                                prev * 0.58 + t * 0.42
                            };
                            let clamped = if next < 8.0 { 0.0 } else { next.min(1000.0) };
                            smoothed_bands[i] = clamped;
                            out[i] = clamped.round() as u16;
                        }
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
                read_res = async {
                    match rec_stdout.as_mut() {
                        Some(out) => out.read(&mut pcm_buf).await,
                        None => std::future::pending().await,
                    }
                } => {
                    if let Ok(n) = read_res {
                        if n == 0 {
                            rec_stdout = None;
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

        let mut nova_speaking_until = std::time::Instant::now();
        let mut nova_turn_started_at = std::time::Instant::now();
        let mut was_nova_speaking = false;
        let mut pending_post_action: Option<LivePostAction> = None;
        let mut post_action_deadline: Option<std::time::Instant> = None;
        let mut post_action_turn_done = false;
        // Full-duplex voice barge-in enabled whenever `nova_voice_clean` is active (already computed above).
        let mut barge_preroll = VecDeque::<Vec<u8>>::new();
        let mut barge_loud_frames: u8 = 0;
        let mut barge_cooldown_until = std::time::Instant::now();
        let mut barge_ignore_audio_until: Option<std::time::Instant> = None;
        // Silence gating for LiveTalk/Quiz (skips dead-air billing + context bloat; LiveTranslate stays continuous).
        let silence_gate_enabled = mode.kind != VoiceModeKind::LiveTranslate;
        let mut mic_stream_open = !silence_gate_enabled;
        let mut last_voice_at = std::time::Instant::now()
            .checked_sub(Duration::from_secs(10))
            .unwrap_or_else(std::time::Instant::now);
        let mut silence_preroll = VecDeque::<Vec<u8>>::new();
        let mut gated_silence_chunks: u64 = 0;
        let mut sent_audio_chunks: u64 = 0;
        // Token usage tracking from server usageMetadata frames.
        let mut usage_turns: u64 = 0;
        let mut usage_prompt_sum: u64 = 0;
        let mut usage_cached_sum: u64 = 0;
        let mut usage_response_sum: u64 = 0;
        let mut last_usage: Option<Value> = None;
        // Seamless auto-reconnect state (keeps pw-record & pw-play alive across GoAway / drops).
        const MAX_AUTO_RECONNECTS: u8 = 6;
        let mut resumption_handle: Option<String> = None;
        let mut pending_go_away_reconnect = false;
        let mut reconnect_count: u8 = 0;
        let mut should_reconnect_now = false;

        // Flush any speech captured during the WebSocket handshake immediately so the first words aren't clipped.
        if !startup_chunks.is_empty() {
            let to_flush = if !silence_gate_enabled {
                startup_chunks.drain(..).collect::<Vec<_>>()
            } else {
                let (speech, preroll) = extract_startup_speech_chunks(
                    &startup_chunks,
                    SPEECH_SEND_RMS,
                    SILENCE_PREROLL_CHUNKS,
                );
                let skipped = startup_chunks.len().saturating_sub(speech.len());
                gated_silence_chunks += skipped as u64;
                if speech.is_empty() {
                    silence_preroll = preroll;
                } else {
                    mic_stream_open = true;
                    last_voice_at = std::time::Instant::now();
                }
                startup_chunks.clear();
                speech
            };
            for chunk in to_flush {
                let b64 = base64::engine::general_purpose::STANDARD.encode(&chunk);
                let payload = json!({
                    "realtimeInput": {
                        "audio": {
                            "data": b64,
                            "mimeType": "audio/pcm;rate=16000"
                        }
                    }
                })
                .to_string();
                sent_audio_chunks += 1;
                if let Err(e) = ws_write.send(Message::Text(payload)).await {
                    end_error = Some(format!("Live startup audio flush failed: {e}"));
                    break;
                }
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
                        if let Err(e) = ws_write.send(Message::Text(resp_msg)).await {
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
                                    let _ = ws_write.send(Message::Text(msg)).await;
                                    transcript_log.push(format!("**You (text):** {}", text.trim()));
                                }
                            }
                            Some(LiveControlMsg::Stop) | None => {
                                let end_msg = json!({
                                    "realtimeInput": { "audioStreamEnd": true }
                                }).to_string();
                                let _ = ws_write.send(Message::Text(end_msg)).await;
                                let _ = ws_write.close().await;
                                break;
                            }
                        }
                    }
                    _ = vis_tick.tick() => {
                        let apply_smooth = |target: &[u16; LIVE_BAND_COUNT], state: &mut [f32; LIVE_BAND_COUNT]| -> [u16; LIVE_BAND_COUNT] {
                            let mut out = [0u16; LIVE_BAND_COUNT];
                            for i in 0..LIVE_BAND_COUNT {
                                let t = target[i] as f32;
                                let prev = state[i];
                                let next = if t >= prev {
                                    prev * 0.35 + t * 0.65
                                } else {
                                    prev * 0.58 + t * 0.42
                                };
                                let clamped = if next < 8.0 { 0.0 } else { next.min(1000.0) };
                                state[i] = clamped;
                                out[i] = clamped.round() as u16;
                            }
                            out
                        };

                        if let Some(raw_bands) = nova_band_queue.pop_front() {
                            let bands = apply_smooth(&raw_bands, &mut smoothed_bands);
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
                            let bands = apply_smooth(&raw_bands, &mut smoothed_bands);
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
                            let zeros_raw = [0u16; LIVE_BAND_COUNT];
                            let bands = apply_smooth(&zeros_raw, &mut smoothed_bands);
                            let peak = bands.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                            last_emitted_nonzero = peak > 0.0;
                            let speaker = if was_nova_speaking && std::time::Instant::now() < (nova_speaking_until + Duration::from_millis(ECHO_TAIL_MS)) {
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
                            let timed_out = post_action_deadline
                                .map(|dl| now >= dl)
                                .unwrap_or(false);
                            if speech_done || timed_out {
                                let end_msg = json!({
                                    "realtimeInput": { "audioStreamEnd": true }
                                }).to_string();
                                let _ = ws_write.send(Message::Text(end_msg)).await;
                                let _ = ws_write.close().await;
                                break;
                            }
                        }
                    }
                    read_res = async {
                        match rec_stdout.as_mut() {
                            Some(out) => out.read(&mut pcm_buf).await,
                            None => std::future::pending().await,
                        }
                    } => {
                        match read_res {
                            Ok(0) => {
                                let end_msg = json!({
                                    "realtimeInput": { "audioStreamEnd": true }
                                }).to_string();
                                let _ = ws_write.send(Message::Text(end_msg)).await;
                                break;
                            }
                            Ok(n) => {
                                let now = std::time::Instant::now();
                                let is_nova_playing = now < (nova_speaking_until + Duration::from_millis(ECHO_TAIL_MS));

                                // During goodbye/recording handoff, keep mic suppressed so handoff finishes cleanly.
                                if pending_post_action.is_some() {
                                    user_vis_accum.clear();
                                    user_band_queue.clear();
                                    pcm_accum.clear();
                                    barge_preroll.clear();
                                    barge_loud_frames = 0;
                                    continue;
                                }

                                // While NOVA is speaking, allow natural mid-sentence barge-in / steering when
                                // PipeWire WebRTC echo-cancel (`nova_voice_clean` + `nova_voice_echo_ref`) is active.
                                if is_nova_playing {
                                    if !echo_cancel_active {
                                        user_vis_accum.clear();
                                        user_band_queue.clear();
                                        pcm_accum.clear();
                                        continue;
                                    }
                                    let effective_barge_rms = barge_in_rms;
                                    let effective_barge_frames = barge_in_frames_needed;
                                    let can_barge = now >= (nova_turn_started_at + Duration::from_millis(POST_START_GUARD_MS))
                                        && now >= barge_cooldown_until;
                                    if can_barge {
                                        let rms = compute_pcm16_rms(&pcm_buf[..n]);
                                        if rms >= effective_barge_rms {
                                            barge_loud_frames = barge_loud_frames.saturating_add(1);
                                        } else {
                                            barge_loud_frames = barge_loud_frames.saturating_sub(1);
                                        }
                                    } else {
                                        barge_loud_frames = 0;
                                    }

                                    if barge_loud_frames < effective_barge_frames {
                                        if barge_preroll.len() >= BARGE_PREROLL_MAX_FRAMES {
                                            barge_preroll.pop_front();
                                        }
                                        barge_preroll.push_back(pcm_buf[..n].to_vec());
                                        user_vis_accum.clear();
                                        user_band_queue.clear();
                                        pcm_accum.clear();
                                        continue;
                                    }

                                    // Barge-in triggered: flush speaker playback immediately and forward
                                    // buffered pre-roll + current frame right away so Gemini hears syllable 0.
                                    drop(play_stdin.take());
                                    if let Some(mut old_p) = player.take() {
                                        let _ = old_p.kill().await;
                                    }
                                    if let Ok(mut new_p) = spawn_live_pcm_player_with_sink(echo_cancel_sink.as_deref()) {
                                        play_stdin = new_p.stdin.take();
                                        player = Some(new_p);
                                    }
                                    nova_speaking_until = now
                                        .checked_sub(Duration::from_secs(1))
                                        .unwrap_or(now);
                                    nova_band_queue.clear();
                                    nova_vis_accum.clear();
                                    was_nova_speaking = false;
                                    barge_loud_frames = 0;
                                    barge_cooldown_until = now + Duration::from_millis(400);
                                    barge_ignore_audio_until = Some(now + Duration::from_millis(1500));
                                    let mut barge_burst = Vec::with_capacity(barge_preroll.len() * n + n);
                                    while let Some(prev) = barge_preroll.pop_front() {
                                        barge_burst.extend_from_slice(&prev);
                                        user_vis_accum.extend_from_slice(&prev);
                                    }
                                    barge_burst.extend_from_slice(&pcm_buf[..n]);
                                    if !barge_burst.is_empty() {
                                        let b64 = base64::engine::general_purpose::STANDARD.encode(&barge_burst);
                                        let payload = json!({
                                            "realtimeInput": {
                                                "audio": {
                                                    "data": b64,
                                                    "mimeType": "audio/pcm;rate=16000"
                                                }
                                            }
                                        }).to_string();
                                        sent_audio_chunks += 1;
                                        let _ = ws_write.send(Message::Text(payload)).await;
                                    }
                                    mic_stream_open = true;
                                    last_voice_at = now;
                                    emit_live_event(&core, json!({
                                        "type": "voice_live",
                                        "event": "interrupted",
                                        "sessionId": session_id,
                                    }));
                                } else {
                                    barge_preroll.clear();
                                    barge_loud_frames = 0;
                                }

                                // Slice mic bytes into 20 ms frames and pace evenly on vis_tick (cap at 4 frames
                                // so PipeWire bursts stay smooth without adding noticeable visual delay).
                                user_vis_accum.extend_from_slice(&pcm_buf[..n]);
                                while user_vis_accum.len() >= USER_VIS_BYTES {
                                    let slice: Vec<u8> = user_vis_accum.drain(..USER_VIS_BYTES).collect();
                                    if user_band_queue.len() >= 4 {
                                        user_band_queue.pop_front();
                                    }
                                    user_band_queue.push_back(compute_pcm16_bands(&slice, 16000.0));
                                }

                                // Batch 100 ms chunks for Gemini Live WebSocket sends (silence-gated on LiveTalk/Quiz).
                                pcm_accum.extend_from_slice(&pcm_buf[..n]);
                                while pcm_accum.len() >= PCM_CHUNK_BYTES {
                                    let chunk: Vec<u8> = pcm_accum.drain(..PCM_CHUNK_BYTES).collect();
                                    if silence_gate_enabled {
                                        let chunk_rms = compute_pcm16_rms(&chunk);
                                        let is_speech = chunk_rms >= SPEECH_SEND_RMS;
                                        if is_speech {
                                            last_voice_at = now;
                                            if !mic_stream_open {
                                                mic_stream_open = true;
                                                while let Some(pre) = silence_preroll.pop_front() {
                                                    let pre_b64 = base64::engine::general_purpose::STANDARD.encode(&pre);
                                                    let pre_payload = json!({
                                                        "realtimeInput": {
                                                            "audio": {
                                                                "data": pre_b64,
                                                                "mimeType": "audio/pcm;rate=16000"
                                                            }
                                                        }
                                                    }).to_string();
                                                    sent_audio_chunks += 1;
                                                    if let Err(e) = ws_write.send(Message::Text(pre_payload)).await {
                                                        end_error = Some(format!("Live audio send failed: {e}"));
                                                        break;
                                                    }
                                                }
                                                if end_error.is_some() {
                                                    break;
                                                }
                                            }
                                        } else if mic_stream_open
                                            && now.duration_since(last_voice_at)
                                                >= Duration::from_millis(SILENCE_HANGOVER_MS)
                                        {
                                            mic_stream_open = false;
                                            silence_preroll.clear();
                                            let end_msg = json!({
                                                "realtimeInput": { "audioStreamEnd": true }
                                            }).to_string();
                                            let _ = ws_write.send(Message::Text(end_msg)).await;
                                            gated_silence_chunks += 1;
                                            continue;
                                        } else if !mic_stream_open {
                                            if silence_preroll.len() >= SILENCE_PREROLL_CHUNKS {
                                                silence_preroll.pop_front();
                                            }
                                            silence_preroll.push_back(chunk);
                                            gated_silence_chunks += 1;
                                            continue;
                                        }
                                    }
                                    let b64 = base64::engine::general_purpose::STANDARD.encode(&chunk);
                                    let payload = json!({
                                        "realtimeInput": {
                                            "audio": {
                                                "data": b64,
                                                "mimeType": "audio/pcm;rate=16000"
                                            }
                                        }
                                    }).to_string();
                                    sent_audio_chunks += 1;
                                    if let Err(e) = ws_write.send(Message::Text(payload)).await {
                                        end_error = Some(format!("Live audio send failed: {e}"));
                                        break;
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
                    ws_msg = ws_read.next() => {
                        let frame_text = match ws_msg {
                            Some(Ok(Message::Text(txt))) => Some(txt),
                            Some(Ok(Message::Binary(bin))) => String::from_utf8(bin).ok(),
                            Some(Ok(Message::Close(cf))) => {
                                let (code_u16, reason) = match cf {
                                    Some(frame) => {
                                        let c: u16 = frame.code.into();
                                        (c, frame.reason.to_string())
                                    }
                                    None => (0, String::new()),
                                };
                                eprintln!(
                                    "[nova-live] ws closed code={code_u16} reason={reason} has_handle={}",
                                    resumption_handle.is_some()
                                );
                                if pending_post_action.is_none()
                                    && resumption_handle.is_some()
                                    && reconnect_count < MAX_AUTO_RECONNECTS
                                {
                                    should_reconnect_now = true;
                                    None
                                } else {
                                    if code_u16 != 1000 && !reason.is_empty() {
                                        end_error = Some(format!("Live closed ({code_u16}): {reason}"));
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
                            _ => None,
                        };

                        if let Some(txt) = frame_text {
                            for ev in parse_live_server_message(&txt) {
                                match ev {
                                    ParsedLiveEvent::AudioChunk(pcm) => {
                                        let now = std::time::Instant::now();
                                        if barge_ignore_audio_until.map(|t| now < t).unwrap_or(false) {
                                            continue;
                                        }
                                        barge_ignore_audio_until = None;
                                        if let Some(stdin) = play_stdin.as_mut() {
                                            let _ = stdin.write_all(&pcm).await;
                                        }
                                        // 24 kHz s16 mono => 48 bytes/ms; accumulate queued playback duration
                                        // because Gemini sends audio chunks faster than real time.
                                        let dur_ms = (pcm.len() as u64).div_ceil(48);
                                        if !was_nova_speaking {
                                            nova_turn_started_at = now;
                                        }
                                        let queue_base = nova_speaking_until.max(now);
                                        nova_speaking_until = queue_base + Duration::from_millis(dur_ms);
                                        was_nova_speaking = true;

                                        // Slice into 20 ms frames and queue for paced real-time visualizer playback.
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
                                        // Flush buffered playback immediately on barge-in.
                                        barge_ignore_audio_until = None;
                                        drop(play_stdin.take());
                                        if let Some(mut old_p) = player.take() {
                                            let _ = old_p.kill().await;
                                        }
                                        if let Ok(mut new_p) = spawn_live_pcm_player_with_sink(echo_cancel_sink.as_deref()) {
                                            play_stdin = new_p.stdin.take();
                                            player = Some(new_p);
                                        }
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
                                                    super::live_tools::LiveToolOutcome {
                                                        response: json!({ "ok": false, "error": format!("Tool task panicked: {e}") }),
                                                        post_action: None,
                                                        summary: format!("Tool execution failed: {e}"),
                                                        inline_image: None,
                                                    }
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
                                        // Only drop back to listening immediately if queued playback already finished.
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
                        let _ = ws_write.close().await;
                        let resume_res = {
                            let resume_fut =
                                connect_live_ws_with_setup(&resume_setup, "Live resume");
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
                            Ok((new_tier, new_api_key, new_write, new_read)) => {
                                active_api_key = new_api_key;
                                ws_write = new_write;
                                ws_read = new_read;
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
        } // if end_error.is_none()

        // Abort any in-flight background tool calls so stopped sessions never leak work.
        for tool_jh in in_flight_tools.drain(..) {
            tool_jh.abort();
        }

        // Always close local audio processes cleanly.
        drop(rec_stdout);
        let _ = recorder.kill().await;
        drop(play_stdin);
        if let Some(mut p) = player.take() {
            let _ = p.kill().await;
        }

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

        let elapsed_secs = started_at.elapsed().as_secs_f64();
        eprintln!(
            "[nova-live] session summary mode={} tier={key_tier} dur={elapsed_secs:.1}s turns={usage_turns} prompt_sum={usage_prompt_sum} cached_sum={usage_cached_sum} response_sum={usage_response_sum} audio_sent={sent_audio_chunks} silence_skipped={gated_silence_chunks}",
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
                    "silenceChunksSkipped": gated_silence_chunks,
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
